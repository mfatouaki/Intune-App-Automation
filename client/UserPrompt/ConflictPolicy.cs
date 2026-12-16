using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace IntuneAppAutomation.UserPrompt
{
    // Packaging policy, not a scheduler. Intune owns the next evaluation cycle.
    internal sealed class ConflictPolicy
    {
        public string mode { get; set; }
        public bool allowDeferral { get; set; }
        public string deferType { get; set; }
        public int deferLimit { get; set; }
        public string timeoutAction { get; set; }
        public string focusAssist { get; set; }
        public ConflictPolicy()
        { mode="notify"; allowDeferral=true; deferType="unlimited"; deferLimit=5; timeoutAction="defer"; focusAssist="defer"; }

        internal void Validate(Dictionary<string,object> raw)
        {
            string[] names={"mode","allowDeferral","deferType","deferLimit","timeoutAction","focusAssist"};
            if(raw == null || raw.Keys.Any(k=>!names.Contains(k)) ||
                raw.Any(p=>p.Key == "allowDeferral" ? !(p.Value is bool) :
                    p.Key == "deferLimit" ? !(p.Value is int || p.Value is long) : !(p.Value is string)) ||
                !new[] {"notify","perform","skip","close"}.Contains(mode) ||
                !new[] {"unlimited","count","days"}.Contains(deferType) ||
                !new[] {"defer","close"}.Contains(timeoutAction) ||
                !new[] {"defer","always","afterLimit"}.Contains(focusAssist) ||
                deferLimit < 1 || deferLimit > (deferType == "days" ? 15 : 999))
                throw new InvalidDataException("Invalid conflicting-process policy.");
        }

        internal bool CanDefer(ConflictState state, DateTime now)
        {
            if(!allowDeferral) return false;
            if(deferType == "count") return state.Count < deferLimit;
            if(deferType == "days") return state.FirstShownTicks == 0 || now.Ticks < Deadline(state).Ticks;
            return true;
        }
        internal DateTime Deadline(ConflictState state)
        { return new DateTime(state.FirstShownTicks,DateTimeKind.Utc).AddDays(deferLimit); }
        internal string Remaining(ConflictState state)
        { return deferType == "count" ? Math.Max(0,deferLimit-state.Count).ToString(System.Globalization.CultureInfo.InvariantCulture) : deferType == "days" ? "Not count-based" : "Unlimited"; }
        internal string Until(ConflictState state)
        { return deferType == "days" && state.FirstShownTicks != 0 ? Deadline(state).ToString("yyyy-MM-dd HH:mm 'UTC'",System.Globalization.CultureInfo.InvariantCulture) : "Not date-based"; }
        internal string Status(ConflictState state)
        { return !allowDeferral ? "Deferral is disabled by your organization." : deferType == "count" ? Remaining(state)+" deferral(s) remaining." : deferType == "days" ? "Deferral deadline: "+Until(state)+"." : "Deferrals are unlimited."; }
    }

    internal sealed class ConflictState
    {
        internal int Count;
        internal long FirstShownTicks;
    }
}
