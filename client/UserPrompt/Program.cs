using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;

namespace IntuneAppAutomation.UserPrompt
{
    internal interface IChannel : IDisposable { Snapshot Request(string action); }

    internal sealed class LocalChannel : IChannel
    {
        private readonly PromptSession session;
        internal LocalChannel(PromptConfiguration c, bool preview, bool uninstall=false)
        { session=new PromptSession(c,preview,uninstall,Native.CurrentSession,Native.CurrentSid); }
        public Snapshot Request(string action) { return session.Request(action); }
        public void Dispose() { session.Dispose(); }
    }

    internal sealed class RemoteChannel : IChannel
    {
        private readonly NamedPipeClientStream pipe;
        private readonly StreamReader reader;
        private readonly StreamWriter writer;
        private Snapshot initial;
        private readonly object sync = new object();
        internal RemoteChannel(string name, int session)
        {
            if (!Regex.IsMatch(name, "^IAA-UX-[a-f0-9]{32}$") || session <= 0 || session != Native.CurrentSession || Native.IsSystem)
                throw new InvalidDataException("Invalid user-session channel.");
            pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
            try
            {
                pipe.Connect(15000);
                uint server;
                if (!Native.GetNamedPipeServerProcessId(pipe.SafePipeHandle.DangerousGetHandle(), out server) ||
                    !new SecurityIdentifier("S-1-5-18").Equals(pipe.GetAccessControl().GetOwner(typeof(SecurityIdentifier))) ||
                    !Native.OwnExecutable(server, 0)) throw new InvalidDataException("Untrusted dialog broker.");
                reader = new StreamReader(pipe, new UTF8Encoding(false), false, 1024, true);
                writer = new StreamWriter(pipe, new UTF8Encoding(false), 1024, true);
                initial = Wire.Serializer().Deserialize<Snapshot>(Wire.ReadLine(reader));
                Validate(initial);
            }
            catch { pipe.Dispose(); throw; }
        }
        private static void Validate(Snapshot s)
        {
            if (s == null || s.kind != "closeApps" ||
                !new[] { "Windows", "Light", "Dark" }.Contains(s.theme) || s.timeoutSeconds < 1 ||
                s.timeoutSeconds > 85500 || s.remainingSeconds < 0 || s.remainingSeconds > s.timeoutSeconds || s.processNames == null || s.processNames.Length > 10 ||
                s.organizationName == null || s.organizationName.Length > 200 || s.deferralStatus == null || s.deferralStatus.Length > 200 ||
                String.IsNullOrEmpty(s.applicationName) || s.applicationName.Length > 500 || s.blockers == null || s.blockers.Length > 256 ||
                s.texts == null || s.texts.Count != PromptTexts.Defaults().Count ||
                s.texts.Any(p=>!PromptTexts.Defaults().ContainsKey(p.Key) || p.Value == null || p.Value.Length > 8192) ||
                (s.resultCode != 0 && s.resultCode != 1618))
                throw new InvalidDataException("Invalid dialog message.");
        }
        public Snapshot Request(string action)
        {
            lock (sync)
            {
                if (initial != null) { var first = initial; initial = null; if (action == "refresh") return first; }
                writer.WriteLine(action); writer.Flush();
                var value = Wire.Serializer().Deserialize<Snapshot>(Wire.ReadLine(reader));
                Validate(value); return value;
            }
        }
        public void Dispose() { pipe.Dispose(); }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                if (args.Length == 5 && args[0] == "--ui" && args[1] == "--pipe" && args[3] == "--session")
                {
                    int targetSession;
                    if (!Int32.TryParse(args[4], out targetSession)) return 1618;
                    using (var channel = new RemoteChannel(args[2], targetSession)) return Display(channel);
                }
                // Read-only compatibility for an older native wrapper. Intune
                // handles 3010; no custom restart window or task is created.
                if(args.Length == 3 && args[0] == "--restart" && args[1] == "--config") return 0;
                bool preview = args.Contains("--preview");
                if (args.Length != 3 && args.Length != 4) throw new InvalidDataException("Invalid command line.");
                string mode = args[0];
                if (mode != "--gate" && mode != "--preview" && mode != "--complete") throw new InvalidDataException("Invalid mode.");
                bool uninstall=args.Length == 4 && args[1] == "--uninstall";
                int offset = uninstall ? 2 : 1;
                if (args.Length != offset + 2 || args[offset] != "--config") throw new InvalidDataException("Use --config with a JSON file.");
                var config = PromptConfiguration.Load(args[offset + 1], preview);
                if(mode == "--complete") { using(var state=new DeferralStore(config.applicationId,uninstall)) state.Complete(); return 0; }
                if (preview) {
                    if (Native.IsSystem || Native.CurrentSession <= 0) return 1618;
                    using (var channel = new LocalChannel(config, true,uninstall)) return Display(channel);
                }
                if(config.policy.mode == "perform") return 0;
                var blocked = Native.Blockers(config.processes);
                if (blocked.Count == 0) return 0;
                if(config.policy.mode == "skip") return 1618;
                int session = Native.IsSystem ? Native.InteractiveSession() : Native.CurrentSession;
                if (session <= 0 || !Native.Unlocked(session)) return 1618;
                string sid = Native.IsSystem ? Native.SessionSid(session) : Native.CurrentSid;
                if (String.IsNullOrEmpty(sid) || blocked.Any(p => p.SessionId != session || p.UserSid != sid)) return 1618;
                if(config.policy.mode == "close") {
                    using(var gate=new PromptSession(config,false,uninstall,session,sid)) return gate.Request("closeApps").resultCode;
                }
                if (Native.IsSystem) return Broker(config, session, sid,uninstall);
                using (var channel = new LocalChannel(config, false,uninstall)) return Display(channel);
            }
            catch (Exception e) { Log(e.GetType().Name + ": " + e.Message); return 1618; }
        }

        private static int Display(IChannel channel)
        {
            var first=channel.Request("refresh");
            if(first.finished) return first.resultCode;
            if(!first.preview && Native.NotificationSuppressed()) first=channel.Request("focusSuppressed");
            if(first.finished) return first.resultCode;
            var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
            var window = new PromptWindow(channel,first);
            app.Run(window.View);
            return window.Result;
        }

        private static int Broker(PromptConfiguration config, int session, string sid, bool uninstall)
        {
            string name = "IAA-UX-" + Guid.NewGuid().ToString("N");
            var security = new PipeSecurity();
            security.SetAccessRuleProtection(true, false);
            security.SetOwner(new SecurityIdentifier("S-1-5-18"));
            security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier("S-1-5-18"), PipeAccessRights.FullControl, AccessControlType.Allow));
            security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(sid), PipeAccessRights.ReadWrite, AccessControlType.Allow));
            using (var pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                                                       PipeOptions.Asynchronous, 32768, 32768, security))
            {
                Native.StartUserWindow(session, name);
                IAsyncResult connect = pipe.BeginWaitForConnection(null, null);
                using (connect.AsyncWaitHandle)
                    if (!connect.AsyncWaitHandle.WaitOne(30000)) return 1618;
                pipe.EndWaitForConnection(connect);
                uint client;
                if (!Native.GetNamedPipeClientProcessId(pipe.SafePipeHandle.DangerousGetHandle(), out client) ||
                    !Native.OwnComponent(client, session, sid)) return 1618;
                int wait = config.timeoutSeconds + 60;
                var conversation = Task.Factory.StartNew(delegate {
                    using(var handler=new PromptSession(config,false,uninstall,session,sid))
                    using (var reader = new StreamReader(pipe, new UTF8Encoding(false), false, 1024, true))
                    using (var writer = new StreamWriter(pipe, new UTF8Encoding(false), 1024, true))
                    {
                        var first=handler.Request("refresh");
                        Wire.Write(writer, first);
                        if(first.finished) return first.resultCode;
                        while (true)
                        {
                            string action = Wire.ReadLine(reader);
                            var snapshot=handler.Request(action);
                            Wire.Write(writer, snapshot);
                            if(snapshot.finished) return snapshot.resultCode;
                        }
                    }
                }, TaskCreationOptions.LongRunning);
                if (!conversation.Wait(TimeSpan.FromSeconds(wait))) return 1618;
                return conversation.Result;
            }
        }

        internal static void Log(string message)
        {
            try
            {
                string path = Path.Combine(Path.GetDirectoryName(Native.ExecutablePath), "prompt.log");
                PromptConfiguration.EnsurePlainPath(path);
                if (!File.Exists(path) || new FileInfo(path).Length < 1048576)
                    File.AppendAllText(path, DateTime.UtcNow.ToString("o") + " " + message.Replace("\r", " ").Replace("\n", " ") + Environment.NewLine);
            }
            catch { }
        }
    }
}

