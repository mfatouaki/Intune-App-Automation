using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace IntuneAppAutomation.UserPrompt
{
    internal sealed class PromptConfiguration
    {
        public int schemaVersion { get; set; }
        public string applicationId { get; set; }
        public string applicationName { get; set; }
        public string version { get; set; }
        public string theme { get; set; }
        public string logoFile { get; set; }
        public string[] processes { get; set; }
        public int timeoutSeconds { get; set; }
        public Dictionary<string, string> texts { get; set; }
        public string organizationName { get; set; }
        public ConflictPolicy policy { get; set; }
        public string LogoPath { get; private set; }
        public PromptConfiguration() { processes = new string[0]; texts = new Dictionary<string, string>(); organizationName=""; policy=new ConflictPolicy(); }

        internal static PromptConfiguration Load(string path, bool preview)
        {
            path = Path.GetFullPath(path);
            string ownDirectory = Path.GetDirectoryName(Native.ExecutablePath);
            if (!preview && !String.Equals(Path.GetDirectoryName(path), ownDirectory, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Deployment configuration must be next to the prompt component.");
            EnsurePlainPath(path);
            if (!File.Exists(path) || new FileInfo(path).Length > 32768)
                throw new InvalidDataException("Prompt configuration is missing or exceeds 32 KB.");
            var serializer = Wire.Serializer();
            string json = File.ReadAllText(path, Encoding.UTF8);
            var fields = serializer.Deserialize<Dictionary<string, object>>(json);
            // Recognized legacy restart fields are ignored, never acted upon.
            string[] allowed = { "schemaVersion", "applicationId", "applicationName", "version", "theme",
                                 "logoFile", "processes", "timeoutSeconds", "organizationName", "policy", "restartNotice", "restartReminderMinutes", "texts" };
            if (fields == null || fields.Keys.Any(k => !allowed.Contains(k)))
                throw new InvalidDataException("Unknown prompt setting.");
            var c = serializer.Deserialize<PromptConfiguration>(json);
            if (c == null || (c.schemaVersion != 1 && c.schemaVersion != 2 && c.schemaVersion != 3) || !Regex.IsMatch(c.applicationId ?? "", @"^[A-Za-z0-9_-]{1,80}$") ||
                String.IsNullOrWhiteSpace(c.applicationName) || c.applicationName.Length > 500 ||
                !Regex.IsMatch(c.version ?? "", @"^[0-9][A-Za-z0-9._+-]{0,79}$") ||
                !new[] { "Windows", "Light", "Dark" }.Contains(c.theme) ||
                c.timeoutSeconds < 60 || c.timeoutSeconds > 85500 || c.processes == null || c.processes.Length > 10 ||
                c.organizationName == null || c.organizationName.Length > 200 || Regex.IsMatch(c.organizationName,@"[\x00-\x1F]") ||
                c.processes.Any(p => p == null || !Regex.IsMatch(p, @"^[A-Za-z0-9][A-Za-z0-9 ._+-]{0,63}\.exe$")))
                throw new InvalidDataException("Invalid prompt configuration.");
            object rawPolicy;
            if(c.policy == null || (c.schemaVersion == 3 && !fields.ContainsKey("policy"))) throw new InvalidDataException("Prompt policy is missing.");
            c.policy.Validate(fields.TryGetValue("policy",out rawPolicy) ? rawPolicy as Dictionary<string,object> : new Dictionary<string,object>());
            object textField;
            if(fields.TryGetValue("texts",out textField)) {
                var rawTexts=textField as Dictionary<string,object>;
                if(rawTexts == null || rawTexts.Values.Any(v=>!(v is string))) throw new InvalidDataException("texts must contain strings only.");
            }
            PromptTexts.Validate(c.texts);
            PromptTexts.Resolve(c,false); PromptTexts.Resolve(c,true);
            c.processes = c.processes.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            c.LogoPath = "";
            if (!String.IsNullOrEmpty(c.logoFile))
            {
                if (!Regex.IsMatch(c.logoFile, @"^Logo\.(png|jpg|jpeg)$"))
                    throw new InvalidDataException("Logo must be a packaged PNG/JPEG file.");
                c.LogoPath = Path.Combine(Path.GetDirectoryName(path), c.logoFile);
                EnsurePlainPath(c.LogoPath);
                if (!File.Exists(c.LogoPath) || new FileInfo(c.LogoPath).Length > 1048576)
                    throw new InvalidDataException("Logo is missing or exceeds 1 MB.");
            }
            return c;
        }

        internal static void EnsurePlainPath(string path)
        {
            for (string p = Path.GetFullPath(path); !String.IsNullOrEmpty(p); p = Path.GetDirectoryName(p))
                if ((File.Exists(p) || Directory.Exists(p)) && (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("Links and junctions are not accepted.");
        }
    }

    internal sealed class Snapshot
    {
        public string kind { get; set; }
        public string applicationName { get; set; }
        public string version { get; set; }
        public string theme { get; set; }
        public string logoPath { get; set; }
        public string[] processNames { get; set; }
        public bool canContinue { get; set; }
        public bool finished { get; set; }
        public int timeoutSeconds { get; set; }
        public int remainingSeconds { get; set; }
        public string organizationName { get; set; }
        public bool canDefer { get; set; }
        public string deferralStatus { get; set; }
        public string message { get; set; }
        public Blocker[] blockers { get; set; }
        public Dictionary<string, string> texts { get; set; }
        public bool blockedByOtherSession { get; set; }
        public bool preview { get; set; }
        public int resultCode { get; set; }
        public Snapshot() { processNames = new string[0]; blockers = new Blocker[0]; texts = new Dictionary<string,string>(); }

        internal static Snapshot Create(PromptConfiguration c, int sessionId, string userSid)
        {
            var blocked = Native.Blockers(c.processes);
            bool foreign = blocked.Any(p => p.SessionId != sessionId || p.UserSid != userSid);
            return new Snapshot {
                kind = "closeApps", applicationName = c.applicationName, version = c.version,
                theme = c.theme, logoPath = c.LogoPath, timeoutSeconds = c.timeoutSeconds, organizationName=c.organizationName,
                processNames = blocked.Select(p => p.Name).Distinct(StringComparer.OrdinalIgnoreCase).ToArray(),
                blockers = blocked.ToArray(), resultCode = 1618,
                texts = PromptTexts.Resolve(c, false),
                blockedByOtherSession = foreign,
                canContinue = blocked.Count == 0,
                message = foreign ? "Another session is using this application. Installation will wait for an Intune retry." : ""
            };
        }
    }

    internal static class Wire
    {
        internal static JavaScriptSerializer Serializer()
        { return new JavaScriptSerializer { MaxJsonLength = 131072, RecursionLimit = 8 }; }

        internal static string ReadLine(TextReader reader)
        {
            var b = new StringBuilder();
            for (int i = 0; i < 131072; i++)
            {
                int c = reader.Read();
                if (c == -1) throw new EndOfStreamException();
                if (c == '\n') return b.ToString().TrimEnd('\r');
                b.Append((char)c);
            }
            throw new InvalidDataException("Pipe message exceeds 128 KB.");
        }

        internal static void Write(TextWriter writer, Snapshot value)
        { writer.WriteLine(Serializer().Serialize(value)); writer.Flush(); }
    }
}

