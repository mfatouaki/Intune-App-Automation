using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;

namespace IntuneAppAutomation.UserPrompt
{
    internal sealed class Blocker
    {
        public string Name { get; set; }
        public string UserSid { get; set; }
        public int SessionId { get; set; }
        public int Pid { get; set; }
        public long Started { get; set; }
    }

    internal static class Native
    {
        internal static string ExecutablePath { get { return Path.GetFullPath(Process.GetCurrentProcess().MainModule.FileName); } }
        internal static string CurrentSid { get { using (var i = WindowsIdentity.GetCurrent()) return i.User.Value; } }
        internal static bool IsSystem { get { using (var i = WindowsIdentity.GetCurrent()) return i.IsSystem; } }
        internal static int CurrentSession { get { using (var p = Process.GetCurrentProcess()) return p.SessionId; } }

        [StructLayout(LayoutKind.Sequential)]
        private struct SessionInfo { internal int Id; internal IntPtr Name; internal int State; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct StartupInfo
        {
            internal int cb; internal string reserved, desktop, title;
            internal int x, y, xSize, ySize, xCount, yCount, fill, flags;
            internal short show, reservedBytes; internal IntPtr reservedPointer, stdIn, stdOut, stdErr;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessInfo { internal IntPtr process, thread; internal int processId, threadId; }

        [DllImport("wtsapi32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool WTSEnumerateSessionsW(IntPtr server, int reserved, int version, out IntPtr buffer, out int count);
        [DllImport("wtsapi32.dll")] private static extern void WTSFreeMemory(IntPtr buffer);
        [DllImport("wtsapi32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool WTSQuerySessionInformationW(IntPtr server, int id, int infoClass, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll", SetLastError = true)] private static extern bool WTSQueryUserToken(uint id, out IntPtr token);
        [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint rights, bool inherit, uint pid);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetProcessTimes(IntPtr process, out long creation, out long exit, out long kernel, out long user);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ProcessIdToSessionId(uint pid, out uint session);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool TerminateProcess(IntPtr process, uint code);
        [DllImport("shell32.dll")] private static extern int SHQueryUserNotificationState(out int state);
        [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr process, uint rights, out IntPtr token);
        [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder name, ref int length);
        [DllImport("userenv.dll", SetLastError = true)] private static extern bool CreateEnvironmentBlock(out IntPtr environment, IntPtr token, bool inherit);
        [DllImport("userenv.dll")] private static extern bool DestroyEnvironmentBlock(IntPtr environment);
        [DllImport("advapi32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcessAsUserW(IntPtr token, string application, StringBuilder command, IntPtr processAttributes, IntPtr threadAttributes, bool inheritHandles, uint flags, IntPtr environment, string directory, ref StartupInfo startup, out ProcessInfo process);
        [DllImport("kernel32.dll", SetLastError = true)] internal static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);
        [DllImport("kernel32.dll", SetLastError = true)] internal static extern bool GetNamedPipeServerProcessId(IntPtr pipe, out uint pid);
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int length);

        internal static bool Unlocked(int id)
        {
            IntPtr buffer = IntPtr.Zero; int bytes;
            try
            {
                // WTSINFOEX: DWORD Level, then an 8-byte-aligned level-1 union.
                if (!WTSQuerySessionInformationW(IntPtr.Zero, id, 25, out buffer, out bytes) || bytes < 20) return false;
                return Marshal.ReadInt32(buffer, 0) == 1 && Marshal.ReadInt32(buffer, 16) == 1;
            }
            finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
        }

        internal static int InteractiveSession()
        {
            IntPtr buffer = IntPtr.Zero; int count;
            try
            {
                if (!WTSEnumerateSessionsW(IntPtr.Zero, 0, 1, out buffer, out count)) return -1;
                if (count < 0 || count > 1024) return -1;
                var ids = new List<int>(); int size = Marshal.SizeOf(typeof(SessionInfo));
                for (int n = 0; n < count; n++)
                {
                    var s = (SessionInfo)Marshal.PtrToStructure(IntPtr.Add(buffer, n * size), typeof(SessionInfo));
                    if (s.Id > 0 && s.State == 0 && Unlocked(s.Id)) ids.Add(s.Id);
                }
                int console = unchecked((int)WTSGetActiveConsoleSessionId());
                if (ids.Contains(console)) return console;
                return ids.Count == 1 ? ids[0] : -1;
            }
            finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
        }

        internal static string SessionSid(int id)
        {
            IntPtr token;
            if (!WTSQueryUserToken((uint)id, out token)) return "";
            try { using (var identity = new WindowsIdentity(token)) return identity.User.Value; }
            finally { CloseHandle(token); }
        }

        internal static string ProcessSid(uint pid)
        {
            IntPtr process = OpenProcess(0x1000, false, pid), token = IntPtr.Zero;
            if (process == IntPtr.Zero) return "";
            try
            {
                if (!OpenProcessToken(process, 0x0008, out token)) return "";
                using (var identity = new WindowsIdentity(token)) return identity.User.Value;
            }
            catch { return ""; }
            finally { if (token != IntPtr.Zero) CloseHandle(token); CloseHandle(process); }
        }

        internal static bool OwnComponent(uint pid, int expectedSession, string expectedSid)
        {
            if (ProcessSid(pid) != expectedSid) return false;
            return OwnExecutable(pid, expectedSession);
        }

        // Standard users need not read a SYSTEM process token. The dialog checks
        // the SYSTEM-owned pipe plus this executable/session; the broker can
        // additionally verify the user process token with OwnComponent.
        internal static bool OwnExecutable(uint pid, int expectedSession)
        {
            IntPtr handle = OpenProcess(0x1000, false, pid);
            if (handle == IntPtr.Zero) return false;
            try
            {
                var name = new StringBuilder(32768); int length = name.Capacity;
                if (!QueryFullProcessImageNameW(handle, 0, name, ref length) ||
                    !String.Equals(Path.GetFullPath(name.ToString()), ExecutablePath, StringComparison.OrdinalIgnoreCase)) return false;
                using (var p = Process.GetProcessById((int)pid)) return p.SessionId == expectedSession;
            }
            catch { return false; }
            finally { CloseHandle(handle); }
        }

        internal static List<Blocker> Blockers(string[] names)
        {
            var result = new List<Blocker>();
            foreach (string name in names)
            {
                foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(name)))
                {
                    using (p)
                    {
                        try
                        {
                            if (p.HasExited) continue;
                            IntPtr handle=OpenProcess(0x1000, false, (uint)p.Id);
                            try {
                                long started, exit, kernel, user;
                                if(handle == IntPtr.Zero || !GetProcessTimes(handle,out started,out exit,out kernel,out user))
                                    throw new InvalidOperationException("Cannot identify running process.");
                                result.Add(new Blocker { Name = name, SessionId = p.SessionId, UserSid = SidFromHandle(handle), Pid=p.Id, Started=started });
                            } finally { if(handle != IntPtr.Zero) CloseHandle(handle); }
                        }
                        catch { result.Add(new Blocker { Name = name, SessionId = -1, UserSid = "" }); }
                    }
                }
                if(result.Count > 256) throw new InvalidOperationException("Too many running application processes. Close them manually and retry.");
            }
            return result;
        }

        private static string SidFromHandle(IntPtr handle)
        {
            IntPtr token;
            if(!OpenProcessToken(handle,0x0008,out token)) return "";
            try { using(var identity=new WindowsIdentity(token)) return identity.User.Value; }
            finally { CloseHandle(token); }
        }

        private static bool KnownProcess(Blocker value, string[] allowed, int session, string sid, uint rights, out IntPtr handle)
        {
            handle=IntPtr.Zero;
            if(value.Pid <= 0 || value.Pid == Process.GetCurrentProcess().Id || value.SessionId != session || value.UserSid != sid ||
                !allowed.Contains(value.Name,StringComparer.OrdinalIgnoreCase)) return false;
            handle=OpenProcess(rights | 0x1000, false, (uint)value.Pid);
            if(handle == IntPtr.Zero) return false;
            long started, exit, kernel, user; uint actualSession;
            var image=new StringBuilder(32768); int length=image.Capacity;
            bool valid=GetProcessTimes(handle,out started,out exit,out kernel,out user) && started == value.Started && exit == 0 &&
                ProcessIdToSessionId((uint)value.Pid,out actualSession) && actualSession == session && SidFromHandle(handle) == sid &&
                QueryFullProcessImageNameW(handle,0,image,ref length) &&
                String.Equals(Path.GetFileName(image.ToString()),value.Name,StringComparison.OrdinalIgnoreCase) &&
                !String.Equals(Path.GetFullPath(image.ToString()),ExecutablePath,StringComparison.OrdinalIgnoreCase);
            if(!valid) { CloseHandle(handle); handle=IntPtr.Zero; }
            return valid;
        }

        internal static bool NotificationSuppressed()
        {
            // Read the current user's Windows notification availability. Failure
            // to read it is not permission to close applications or hide the UI.
            try { int state; return !IsSystem && SHQueryUserNotificationState(out state) == 0 && (state == 1 || state == 2 || state == 3 || state == 4 || state == 6); }
            catch(DllNotFoundException) { return false; }
            catch(EntryPointNotFoundException) { return false; }
        }

        // Explicit Close All, the configured close policy, or an expired policy
        // timer reaches here. Every target still needs a pinned identity check.
        internal static void ForceClose(Blocker[] values, string[] allowed, int session, string sid)
        {
            if(!Unlocked(session) || (IsSystem ? SessionSid(session) : CurrentSid) != sid) return;
            foreach(var value in values)
            {
                if(!Unlocked(session) || (IsSystem ? SessionSid(session) : CurrentSid) != sid) return;
                IntPtr handle;
                if(!KnownProcess(value,allowed,session,sid,0x0001,out handle)) continue;
                try { TerminateProcess(handle,0); } finally { CloseHandle(handle); }
            }
            var wait=Stopwatch.StartNew();
            while(wait.Elapsed.TotalSeconds < 2 && Blockers(allowed).Count != 0) System.Threading.Thread.Sleep(100);
        }

        internal static void StartUserWindow(int session, string pipe)
        {
            IntPtr token = IntPtr.Zero, environment = IntPtr.Zero;
            ProcessInfo process = new ProcessInfo();
            if (!WTSQueryUserToken((uint)session, out token)) throw new InvalidOperationException("No user token.");
            try
            {
                if (!CreateEnvironmentBlock(out environment, token, false)) throw new InvalidOperationException("No user environment.");
                var startup = new StartupInfo { cb = Marshal.SizeOf(typeof(StartupInfo)), desktop = @"winsta0\default" };
                var command = new StringBuilder("\"" + ExecutablePath + "\" --ui --pipe " + pipe + " --session " + session);
                if (!CreateProcessAsUserW(token, ExecutablePath, command, IntPtr.Zero, IntPtr.Zero, false,
                                         0x00000400, environment, Path.GetDirectoryName(ExecutablePath), ref startup, out process))
                    throw new InvalidOperationException("Cannot start user dialog: " + Marshal.GetLastWin32Error());
            }
            finally
            {
                if (process.thread != IntPtr.Zero) CloseHandle(process.thread);
                if (process.process != IntPtr.Zero) CloseHandle(process.process);
                if (environment != IntPtr.Zero) DestroyEnvironmentBlock(environment);
                CloseHandle(token);
            }
        }

        internal static void WindowAppearance(IntPtr window, bool dark)
        {
            try
            {
                int d = dark ? 1 : 0, corners = 2;
                DwmSetWindowAttribute(window, 20, ref d, 4);
                DwmSetWindowAttribute(window, 33, ref corners, 4);
            }
            catch (DllNotFoundException) { }
            catch (EntryPointNotFoundException) { }
        }
    }
}

