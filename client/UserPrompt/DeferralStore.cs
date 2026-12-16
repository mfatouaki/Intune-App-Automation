using System;
using System.IO;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace IntuneAppAutomation.UserPrompt
{
    // Only the package gate writes state. The unprivileged UI has no storage API.
    // App ID + intent is stable across vendor versions; completion resets it.
    internal sealed class DeferralStore : IDisposable
    {
        private readonly bool system=Native.IsSystem;
        private readonly string keyName;
        private readonly Mutex mutex;
        private static readonly SecurityIdentifier SystemSid=new SecurityIdentifier("S-1-5-18");
        private static readonly SecurityIdentifier AdminSid=new SecurityIdentifier("S-1-5-32-544");
        internal DeferralStore(string appId,bool uninstall)
        {
            keyName=Hash(appId.ToLowerInvariant()+"|"+(uninstall ? "uninstall" : "install"));
            var security=new MutexSecurity();
            security.SetAccessRuleProtection(true,false);
            var owner=new SecurityIdentifier(Native.CurrentSid);
            security.SetOwner(owner);
            security.AddAccessRule(new MutexAccessRule(owner,MutexRights.FullControl,AccessControlType.Allow));
            security.AddAccessRule(new MutexAccessRule(system ? AdminSid : SystemSid,MutexRights.FullControl,AccessControlType.Allow));
            bool created;
            mutex=new Mutex(false,@"Global\IAA-Deferrals-"+Hash(Native.CurrentSid+"|"+keyName),out created,security);
            // An existing object must not grant another user mutation rights.
            foreach(MutexAccessRule rule in mutex.GetAccessControl().GetAccessRules(true,true,typeof(SecurityIdentifier)))
                if(rule.AccessControlType == AccessControlType.Allow && !rule.IdentityReference.Equals(owner) &&
                    !rule.IdentityReference.Equals(system ? AdminSid : SystemSid))
                    throw new UnauthorizedAccessException("Unexpected deferral lock permissions.");
        }
        private static string Hash(string value)
        { using(var sha=SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(value))).Replace("-","").ToLowerInvariant(); }
        private T Locked<T>(Func<T> action)
        {
            bool held=false;
            try {
                try { held=mutex.WaitOne(5000); } catch(AbandonedMutexException) { held=true; }
                if(!held) throw new IOException("Another package is updating deferral state.");
                return action();
            } finally { if(held) mutex.ReleaseMutex(); }
        }
        private RegistrySecurity SystemSecurity()
        {
            var security=new RegistrySecurity();
            security.SetAccessRuleProtection(true,false); security.SetOwner(SystemSid);
            foreach(var sid in new[] {SystemSid,AdminSid})
                security.AddAccessRule(new RegistryAccessRule(sid,RegistryRights.FullControl,
                    InheritanceFlags.ContainerInherit,PropagationFlags.None,AccessControlType.Allow));
            return security;
        }
        private void Check(RegistryKey key)
        {
            if(!system) return;
            var security=key.GetAccessControl();
            var owner=security.GetOwner(typeof(SecurityIdentifier));
            if(!owner.Equals(SystemSid) && !owner.Equals(AdminSid)) throw new UnauthorizedAccessException("Unexpected deferral state owner.");
            var write=RegistryRights.SetValue|RegistryRights.CreateSubKey|RegistryRights.ChangePermissions|RegistryRights.TakeOwnership|RegistryRights.Delete;
            foreach(RegistryAccessRule rule in security.GetAccessRules(true,true,typeof(SecurityIdentifier)))
                if(rule.AccessControlType == AccessControlType.Allow && (rule.RegistryRights & write) != 0 &&
                    !rule.IdentityReference.Equals(SystemSid) && !rule.IdentityReference.Equals(AdminSid))
                    throw new UnauthorizedAccessException("Deferral state must be writable only by SYSTEM and administrators.");
        }
        private RegistryKey Child(RegistryKey parent,string name)
        {
            var existing=parent.OpenSubKey(name,true);
            if(existing != null) { try { Check(existing); return existing; } catch { existing.Dispose(); throw; } }
            var created=system ? parent.CreateSubKey(name,RegistryKeyPermissionCheck.ReadWriteSubTree,RegistryOptions.None,SystemSecurity()) : parent.CreateSubKey(name);
            if(created == null) throw new IOException("Cannot open deferral state.");
            try { Check(created); return created; } catch { created.Dispose(); throw; }
        }
        private RegistryKey Container()
        {
            using(var hive=RegistryKey.OpenBaseKey(system ? RegistryHive.LocalMachine : RegistryHive.CurrentUser,
                    Environment.Is64BitOperatingSystem ? RegistryView.Registry64 : RegistryView.Registry32))
            using(var software=hive.OpenSubKey("Software",true)) {
                if(software == null) throw new IOException("Software registry hive is unavailable.");
                using(var app=Child(software,"IntuneAppAutomation")) return Child(app,"PromptDeferrals");
            }
        }
        private ConflictState ReadKey(RegistryKey key)
        {
            if(key == null) return new ConflictState();
            Check(key);
            object count=key.GetValue("Count"), first=key.GetValue("FirstShownUtcTicks"), version=key.GetValue("SchemaVersion");
            if(!(count is int) || (int)count < 0 || !(first is long) || (long)first <= 0 ||
                (long)first > DateTime.UtcNow.AddMinutes(5).Ticks || !(version is int) || (int)version != 1 ||
                (long)first > DateTime.MaxValue.AddDays(-15).Ticks)
                throw new InvalidDataException("Invalid deferral state. No automatic process closure was attempted.");
            return new ConflictState {Count=(int)count,FirstShownTicks=(long)first};
        }
        internal ConflictState Read()
        { return Locked(delegate { using(var parent=Container()) using(var key=parent.OpenSubKey(keyName)) return ReadKey(key); }); }
        internal ConflictState Record(bool increment,ConflictPolicy requireAllowance=null)
        {
            return Locked(delegate {
                using(var parent=Container()) {
                    ConflictState state;
                    using(var existing=parent.OpenSubKey(keyName)) state=ReadKey(existing);
                    if(requireAllowance != null && !requireAllowance.CanDefer(state,DateTime.UtcNow)) return null;
                    if(state.FirstShownTicks == 0) state.FirstShownTicks=DateTime.UtcNow.Ticks;
                    if(increment && state.Count < Int32.MaxValue) state.Count++;
                    using(var key=Child(parent,keyName)) {
                        key.SetValue("SchemaVersion",1,RegistryValueKind.DWord);
                        key.SetValue("Count",state.Count,RegistryValueKind.DWord);
                        key.SetValue("FirstShownUtcTicks",state.FirstShownTicks,RegistryValueKind.QWord);
                        key.Flush();
                    }
                    return state;
                }
            });
        }
        internal void Complete()
        {
            Locked(delegate {
                using(var parent=Container()) {
                    using(var key=parent.OpenSubKey(keyName)) { if(key != null) Check(key); }
                    parent.DeleteSubKey(keyName,false);
                }
                return true;
            });
        }
        public void Dispose() { mutex.Dispose(); }
    }
}
