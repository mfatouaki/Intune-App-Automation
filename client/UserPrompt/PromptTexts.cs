using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;

namespace IntuneAppAutomation.UserPrompt
{
    internal static class PromptTexts
    {
        internal static Dictionary<string,string> Defaults()
        {
            return new Dictionary<string,string> {
                {"closeTitle", "An update is ready"},
                {"closeMessage", "Save your work before updating {appName}. Close All and Install closes the listed apps; unsaved changes may be lost."},
                {"closePrimaryButton", "Close All and Install"}, {"closeLaterButton", "Snooze Install"},
                {"deferralMessage", "You can postpone this installation. Intune controls the next attempt."},
                {"enforcedMessage", "This installation can no longer be postponed. Save your work. The listed apps will close when the countdown ends."},
                {"countdownMessage", "Time remaining: {minutes} minute(s)."}
            };
        }
        private static Dictionary<string,string> OldDefaults()
        {
            return new Dictionary<string,string> {
                {"closeTitle", "Close apps to update"},
                {"closeMessage", "Save your work. Unsaved changes may be lost. Close the apps below to update {appName}, or choose Update later."},
                {"closePrimaryButton", "Close apps and update"}, {"closeLaterButton", "Update later"}
            };
        }
        internal static void Validate(Dictionary<string,string> values)
        {
            if(values == null) throw new InvalidDataException("texts must be an object.");
            var defaults=Defaults();
            var legacy=new HashSet<string>(new[] {"restartTitle","restartMessage","restartNowButton","restartLaterButton","reminderMessage","forceTitle","forceMessage","forcePrimaryButton"},StringComparer.Ordinal);
            var variables=new HashSet<string>(new[] {"{appName}","{version}","{minutes}","{organizationName}","{remainingDeferrals}","{deferUntil}"},StringComparer.Ordinal);
            foreach(var pair in values) {
                int limit=pair.Key.EndsWith("Button",StringComparison.Ordinal) ? 120 : pair.Key.EndsWith("Title",StringComparison.Ordinal) ? 200 : 2000;
                if((!defaults.ContainsKey(pair.Key) && !legacy.Contains(pair.Key)) || pair.Value == null || pair.Value.Length > limit ||
                    Regex.IsMatch(pair.Value,@"[\x00-\x08\x0B\x0C\x0E-\x1F]") ||
                    (pair.Key.EndsWith("Button",StringComparison.Ordinal) && Regex.IsMatch(pair.Value,@"[\r\n\t]")))
                    throw new InvalidDataException("Invalid dialog text: "+pair.Key);
                foreach(Match m in Regex.Matches(pair.Value,@"\{[^{}]+\}"))
                    if(!variables.Contains(m.Value)) throw new InvalidDataException("Unknown dialog text variable.");
            }
        }
        internal static Dictionary<string,string> Resolve(PromptConfiguration config,bool uninstall)
        { return Resolve(config,uninstall,new ConflictState(),config.timeoutSeconds); }
        internal static Dictionary<string,string> Resolve(PromptConfiguration config,bool uninstall,ConflictState state,int remainingSeconds)
        {
            var defaults=Defaults(); var values=Defaults(); var old=OldDefaults();
            foreach(var pair in config.texts)
                if(values.ContainsKey(pair.Key) && !String.IsNullOrWhiteSpace(pair.Value) && !(old.ContainsKey(pair.Key) && old[pair.Key] == pair.Value)) values[pair.Key]=pair.Value;
            foreach(string key in new List<string>(values.Keys)) {
                string value=values[key];
                if(uninstall && value == defaults[key]) {
                    if(key == "closeTitle") value="Ready to uninstall";
                    else value=value.Replace("updating","uninstalling").Replace("Install","Uninstall").Replace("installation","uninstallation").Replace("update","uninstall");
                }
                value=Regex.Replace(value,@"\{(appName|version|minutes|organizationName|remainingDeferrals|deferUntil)\}",delegate(Match match) {
                    switch(match.Groups[1].Value) {
                        case "appName": return config.applicationName;
                        case "version": return config.version;
                        case "organizationName": return config.organizationName;
                        case "remainingDeferrals": return config.policy.Remaining(state);
                        case "deferUntil": return config.policy.Until(state);
                        default: return ((int)Math.Ceiling(remainingSeconds/60.0)).ToString(System.Globalization.CultureInfo.InvariantCulture);
                    }
                });
                int limit=key.EndsWith("Button",StringComparison.Ordinal) ? 240 : key.EndsWith("Title",StringComparison.Ordinal) ? 500 : 4000;
                if(value.Length > limit) throw new InvalidDataException("Expanded dialog text is too long: "+key);
                values[key]=value;
            }
            return values;
        }
    }
}
