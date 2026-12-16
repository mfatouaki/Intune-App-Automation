using System;
using System.Diagnostics;
using System.Linq;

namespace IntuneAppAutomation.UserPrompt
{
    // Local and SYSTEM gates share this policy. The UI cannot select a PID,
    // change a counter, advance the timer or invoke arbitrary commands.
    internal sealed class PromptSession : IChannel
    {
        private readonly PromptConfiguration config;
        private readonly bool preview, uninstall;
        private readonly int session;
        private readonly string sid;
        private readonly DeferralStore store;
        private readonly Stopwatch elapsed=new Stopwatch();
        private bool shown;
        private Snapshot finished;
        internal PromptSession(PromptConfiguration c,bool p,bool u,int s,string user)
        { config=c; preview=p; uninstall=u; session=s; sid=user; if(!preview) store=new DeferralStore(c.applicationId,u); }

        public Snapshot Request(string action)
        {
            if(!new[] {"refresh","shown","continue","closeApps","defer","timeout","focusSuppressed"}.Contains(action))
                throw new InvalidOperationException("Unknown dialog action.");
            if(finished != null) return finished;
            var value=Current();
            if(preview) {
                if(action == "shown" && !shown) { shown=true; elapsed.Start(); }
                if(action != "refresh" && action != "shown" && action != "focusSuppressed") return Finish(value,action == "closeApps" || action == "continue" ? 0 : 1618);
                return Current();
            }
            if(!Eligible() || value.blockedByOtherSession) return Finish(value,1618);
            if(value.canContinue) return Finish(value,0);
            if(action == "focusSuppressed") {
                if(config.policy.focusAssist == "always" || (config.policy.focusAssist == "afterLimit" && !value.canDefer)) return value;
                // A day limit starts when a notification would have appeared.
                // An unseen notification does not consume a count-based snooze.
                store.Record(false); return Finish(Current(),1618);
            }
            if(action == "shown" && !shown) { store.Record(false); shown=true; elapsed.Start(); value=Current(); }
            // The fixed monotonic broker timer is never supplied by the UI.
            if(shown && elapsed.Elapsed.TotalSeconds >= config.timeoutSeconds) return OnTimeout(value);
            if(action == "closeApps") return CloseVerified(value);
            if(action == "defer" && value.canDefer && store.Record(true,config.policy) != null) return Finish(Current(),1618);
            return Current();
        }
        private Snapshot OnTimeout(Snapshot value)
        {
            if(value.canDefer && config.policy.timeoutAction == "defer") {
                var state=store.Record(true);
                // A missed notification consuming the last snooze closes apps
                // now. Explicitly using the last Snooze returns retry first.
                if(config.policy.CanDefer(state,DateTime.UtcNow)) return Finish(Current(),1618);
            }
            return CloseVerified(Current());
        }
        private Snapshot CloseVerified(Snapshot value)
        {
            if(!Eligible() || value.blockedByOtherSession) return Finish(value,1618);
            Native.ForceClose(value.blockers,config.processes,session,sid);
            value=Current();
            if(!value.canContinue) value.message="The listed programs could not all be closed. Intune will retry; the installer has not started.";
            return Finish(value,value.canContinue ? 0 : 1618);
        }
        private bool Eligible()
        { return Native.Unlocked(session) && (Native.IsSystem ? Native.SessionSid(session) == sid : Native.CurrentSid == sid); }
        private Snapshot Finish(Snapshot value,int code)
        { value.finished=true; value.resultCode=code; finished=value; return value; }
        private Snapshot Current()
        {
            var state=preview ? new ConflictState {FirstShownTicks=DateTime.UtcNow.Ticks} : store.Read();
            Snapshot value;
            if(preview) value=new Snapshot {kind="closeApps",applicationName=config.applicationName,version=config.version,
                theme=config.theme,logoPath=config.LogoPath,timeoutSeconds=config.timeoutSeconds,organizationName=config.organizationName,
                processNames=config.processes,canContinue=config.processes.Length == 0,preview=true,resultCode=1618};
            else value=Snapshot.Create(config,session,sid);
            if(!preview && !Eligible()) { value.blockedByOtherSession=true; value.message="The user session is unavailable. Intune will retry without closing another user's programs."; }
            value.remainingSeconds=Math.Max(0,config.timeoutSeconds-(int)elapsed.Elapsed.TotalSeconds);
            value.canDefer=config.policy.CanDefer(state,DateTime.UtcNow);
            value.deferralStatus=config.policy.Status(state);
            value.texts=PromptTexts.Resolve(config,uninstall,state,value.remainingSeconds);
            if(preview) value.message="Preview only. Buttons close this preview; no programs, installer or saved deferral state are affected.";
            return value;
        }
        public void Dispose() { if(store != null) store.Dispose(); }
    }
}
