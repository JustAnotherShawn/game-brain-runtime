// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// Rosters (jac-game-roster/1) and the General: many brains in one game, directives, budgets and resources.
// A port of python/jac_game_brain/roster.py.
using System;
using System.Collections.Generic;
using System.Linq;

namespace NeuraFrame.JacGameBrain
{
    public sealed class Team
    {
        public const string RosterFormat = "jac-game-roster/1";
        public const string StateFormat = "jac-game-team-state/1";
        public const long Units = 1000000;
        /// <summary>The largest amount, per-step limit and budget: every runtime counts it exactly.</summary>
        public const long Limit = 1000000000;
        public const double DirectiveMax = 0.25;

        sealed class Slot
        {
            public JsonObject Spec;
            public Brain Brain;
            public double Next;
            public double? DueSince;
        }

        public readonly JsonObject Roster;
        public object Budget; // null or a whole number
        readonly bool budgetGiven;
        readonly SortedDictionary<string, Slot> slots = new SortedDictionary<string, Slot>(StringComparer.Ordinal);
        readonly Dictionary<string, string> parent = new Dictionary<string, string>();
        readonly Dictionary<string, JsonObject> groupOf = new Dictionary<string, JsonObject>();
        readonly Dictionary<string, JsonObject> directive = new Dictionary<string, JsonObject>();
        /// <summary>Set by the host: the resolved versions this team was built from (models, personalities,
        /// memories). A save made under another binding is refused.</summary>
        public object Binding;
        public double T;
        JsonObject obs = new JsonObject();

        /// <summary>models, profiles, tags and memories map slot id to that slot's inputs. budget overrides the
        /// roster's: a whole number from 0 to 1000000000 (0 means no limit); anything else is refused with a
        /// JacModelException and no team is made.</summary>
        public Team(JsonObject roster, IDictionary<string, JsonObject> models, IDictionary<string, JsonObject> profiles = null,
            IDictionary<string, JsonObject> tags = null, IDictionary<string, JsonObject> memories = null,
            IDictionary<string, List<object>> counters = null, double? budget = null)
        {
            var problems = CheckRoster(roster);
            if (problems.Count > 0) throw new JacModelException("unusable roster: " + string.Join("; ", problems), problems);
            if (budget.HasValue && !(Whole(budget.Value) && budget.Value >= 0 && budget.Value <= Limit))
            {
                const string why = "budget must be a whole number from 0 to 1000000000 (0 means no limit)";
                throw new JacModelException(why, new List<string> { why });
            }
            Roster = roster;
            Budget = budget.HasValue ? (object)(long)budget.Value : roster.Get("budget", null);
            if (budget.HasValue && budget.Value == 0) Budget = null; // an explicit 0 means no limit, here as in a save
            budgetGiven = budget.HasValue;
            long seed = roster.ContainsKey("seed") ? (long)Json.ToDouble(roster["seed"]) : 1;
            foreach (var so in (List<object>)roster["slots"])
            {
                var s = (JsonObject)so;
                string sid = (string)s["slot"];
                JsonObject model;
                if (models == null || !models.TryGetValue(sid, out model) || model == null)
                    throw new ArgumentException("no model for slot " + sid);
                JsonObject prof = null;
                if (profiles != null) profiles.TryGetValue(sid, out prof);
                if (prof == null)
                {
                    prof = new JsonObject();
                    prof["format"] = Personality.ProfileFormat;
                    prof["id"] = "neutral";
                    prof["traits"] = new JsonObject();
                }
                JsonObject mem = null;
                if (memories != null) memories.TryGetValue(sid, out mem);
                JsonObject tg = null;
                if (tags != null) tags.TryGetValue(sid, out tg);
                List<object> ct = null;
                if (counters != null) counters.TryGetValue(sid, out ct);
                long slotSeed = s.ContainsKey("seed") ? (long)Json.ToDouble(s["seed"]) : Rng.SlotSeed(seed, sid);
                var b = new Brain(model, (object)(s.GetString("difficulty") ?? "normal"), slotSeed,
                    mem != null && mem.Count > 0 ? new Memory(mem) : null, ct, prof, tg, s.GetString("fallback"), true);
                slots[sid] = new Slot { Spec = s, Brain = b, Next = 0.0, DueSince = null };
            }
            var groups = roster.GetList("groups");
            if (groups != null)
            {
                foreach (var go in groups)
                {
                    var g = (JsonObject)go;
                    var members = g.GetList("members");
                    if (members == null) continue;
                    foreach (var m in members)
                    {
                        parent[(string)m] = (string)g["commander"];
                        groupOf[(string)m] = g;
                    }
                }
            }
        }

        public IEnumerable<string> SlotIds { get { return slots.Keys; } }
        public Brain BrainOf(string slot) { return slots[slot].Brain; }

        public int Depth(string sid)
        {
            int d = 0;
            string p;
            while (parent.TryGetValue(sid, out p)) { sid = p; d++; }
            return d;
        }

        double Priority(string sid) { return slots[sid].Spec.GetDouble("priority", 0); }

        void ApplyDirective(string member)
        {
            var b = slots[member].Brain;
            var extra = new Dictionary<string, double>();
            var parts = new Dictionary<string, JsonObject>();
            foreach (var o in b.Ids) { extra[o] = 0.0; parts[o] = new JsonObject(); }
            JsonObject info = null;
            string c;
            if (parent.TryGetValue(member, out c))
            {
                string cur = slots[c].Brain.Current;
                var g = groupOf[member];
                var co = obs.GetObject(c);
                string expired = null;
                if (co == null) expired = "commander_not_observed";
                else if (cur == null) expired = "commander_has_no_plan";
                else
                {
                    var allowed = co.GetList("allowed");
                    if (allowed != null && !allowed.Contains(cur)) expired = "commander_option_not_allowed";
                }
                JsonObject d = null;
                if (expired == null)
                {
                    var dirs = g.GetObject("directives");
                    var per = dirs != null ? dirs.GetObject(cur) : null;
                    d = per != null ? per.GetObject(member) : null;
                }
                if (expired != null)
                {
                    info = new JsonObject();
                    info["from"] = c;
                    info["expired"] = expired;
                }
                if (d != null && d.Count > 0)
                {
                    var pref = d.GetObject("prefer");
                    if (pref != null)
                        foreach (var kv in pref)
                            if (extra.ContainsKey(kv.Key))
                            {
                                double v = DirectiveMax * Json.ToDouble(kv.Value);
                                extra[kv.Key] += v;
                                parts[kv.Key]["directive"] = parts[kv.Key].GetDouble("directive", 0.0) + v;
                            }
                    var av = d.GetObject("avoid");
                    if (av != null)
                        foreach (var kv in av)
                            if (extra.ContainsKey(kv.Key))
                            {
                                double v = DirectiveMax * Json.ToDouble(kv.Value);
                                extra[kv.Key] -= v;
                                parts[kv.Key]["directive"] = parts[kv.Key].GetDouble("directive", 0.0) - v;
                            }
                    info = new JsonObject();
                    info["from"] = c;
                    info["directive"] = cur;
                }
            }
            b.SetExtra(extra, parts);
            directive[member] = info;
        }

        /// <summary>One team step. obs: {slot: {"features": {...}, "allowed": [...], "can_switch": bool}}; slots
        /// missing from obs are skipped (reported). requests: resource requests {slot, resource, amount, priority}.
        /// Returns {t, decisions, overdue, skipped, grants, refused}.</summary>
        public JsonObject Step(double now, JsonObject observations, List<object> requests = null)
        {
            T = now;
            obs = observations ?? new JsonObject();
            var output = new JsonObject();
            output["t"] = now;
            var decisions = new List<object>();
            var overdue = new List<object>();
            var skipped = new List<object>();
            output["decisions"] = decisions;
            output["overdue"] = overdue;
            output["skipped"] = skipped;
            var forced = new List<string>();
            var due = new List<string>();
            foreach (var kv in slots)
            {
                string sid = kv.Key;
                var st = kv.Value;
                var o = obs.GetObject(sid);
                if (o == null)
                {
                    skipped.Add(sid);
                    continue;
                }
                var b = st.Brain;
                var allowed = o.GetList("allowed");
                if (b.Current != null && allowed != null && !allowed.Contains(b.Current)) forced.Add(sid);
                else if (now + Brain.TimeEps >= st.Next)
                {
                    if (st.DueSince == null) st.DueSince = now;
                    due.Add(sid);
                }
            }
            forced.Sort((a, b) =>
            {
                int c = Depth(a).CompareTo(Depth(b));
                if (c != 0) return c;
                c = (-Priority(a)).CompareTo(-Priority(b));
                return c != 0 ? c : string.CompareOrdinal(a, b);
            });
            due.Sort((a, b) =>
            {
                int c = slots[a].DueSince.Value.CompareTo(slots[b].DueSince.Value);
                if (c != 0) return c;
                c = Depth(a).CompareTo(Depth(b));
                if (c != 0) return c;
                c = (-Priority(a)).CompareTo(-Priority(b));
                return c != 0 ? c : string.CompareOrdinal(a, b);
            });
            int limit = Budget != null ? (int)Json.ToDouble(Budget) : due.Count;
            if (limit > due.Count) limit = due.Count;
            if (limit < 0) limit = 0;
            var run = new List<string>(forced);
            run.AddRange(due.GetRange(0, limit));
            for (int i = limit; i < due.Count; i++)
            {
                var od = new JsonObject();
                od["slot"] = due[i];
                od["due_since"] = slots[due[i]].DueSince;
                overdue.Add(od);
            }
            foreach (var sid in run)
            {
                var st = slots[sid];
                var o = obs.GetObject(sid);
                if (parent.ContainsKey(sid)) ApplyDirective(sid);
                var b = st.Brain;
                var allowedList = o.GetList("allowed");
                List<string> allowed = null;
                if (allowedList != null)
                {
                    allowed = new List<string>();
                    foreach (var x in allowedList) if (x is string) allowed.Add((string)x);
                }
                object cs = o.Get("can_switch", true);
                var r = b.Think(o.Get("features", null), now, allowed, Json.Truthy(cs));
                st.Next = now + st.Spec.GetDouble("every", 0.0);
                st.DueSince = null;
                var entry = new JsonObject();
                entry["slot"] = sid;
                entry["receipt"] = r;
                entry["check"] = b.LastCheck;
                entry["current"] = b.Current;
                entry["forced"] = forced.Contains(sid);
                JsonObject dinfo;
                entry["directive"] = directive.TryGetValue(sid, out dinfo) ? dinfo : null;
                decisions.Add(entry);
            }
            List<object> grants, refused;
            Grant(requests ?? new List<object>(), out grants, out refused);
            output["grants"] = grants;
            output["refused"] = refused;
            return output;
        }

        void Grant(List<object> requests, out List<object> grants, out List<object> refused)
        {
            var left = new Dictionary<string, long>();
            var res = Roster.GetObject("resources");
            if (res != null)
                foreach (var kv in res)
                {
                    var spec = kv.Value as JsonObject;
                    left[kv.Key] = ToUnits(spec != null ? spec.GetDouble("per_step", 0.0) : 0.0);
                }
            grants = new List<object>();
            refused = new List<object>();
            var valid = new List<KeyValuePair<int, JsonObject>>();
            for (int i = 0; i < requests.Count; i++)
            {
                var rq = requests[i];
                string bad = RequestProblem(rq);
                if (bad != null)
                {
                    JsonObject rj;
                    if (rq is JsonObject) rj = new JsonObject((JsonObject)rq);
                    else
                    {
                        rj = new JsonObject();
                        rj["request"] = rq;
                    }
                    rj["reason"] = bad;
                    refused.Add(rj);
                }
                else valid.Add(new KeyValuePair<int, JsonObject>(i, (JsonObject)rq));
            }
            valid.Sort((x, y) =>
            {
                var a = x.Value;
                var b = y.Value;
                int c = (-a.GetDouble("priority", 0)).CompareTo(-b.GetDouble("priority", 0));
                if (c != 0) return c;
                c = string.CompareOrdinal((string)a["slot"], (string)b["slot"]);
                if (c != 0) return c;
                c = string.CompareOrdinal((string)a["resource"], (string)b["resource"]);
                if (c != 0) return c;
                c = ToUnits(Json.ToDouble(a["amount"])).CompareTo(ToUnits(Json.ToDouble(b["amount"])));
                if (c != 0) return c;
                return x.Key.CompareTo(y.Key);
            });
            foreach (var kv in valid)
            {
                var rq = kv.Value;
                string r = (string)rq["resource"];
                long amt = ToUnits(Json.ToDouble(rq["amount"]));
                if (!left.ContainsKey(r))
                {
                    var x = new JsonObject(rq);
                    x["reason"] = "unknown_resource";
                    refused.Add(x);
                }
                else if (!slots.ContainsKey((string)rq["slot"]))
                {
                    var x = new JsonObject(rq);
                    x["reason"] = "unknown_slot";
                    refused.Add(x);
                }
                else if (amt <= left[r])
                {
                    left[r] -= amt;
                    var g = new JsonObject(rq);
                    g["amount"] = amt / (double)Units; // the counted amount: what was taken from the budget
                    grants.Add(g);
                }
                else
                {
                    var x = new JsonObject(rq);
                    x["reason"] = "budget_spent";
                    x["left"] = left[r] / (double)Units;
                    refused.Add(x);
                }
            }
        }

        /// <summary>A resource amount in millionths (half rounds up), so sums are exact in every runtime.</summary>
        public static long ToUnits(double v) { return (long)Math.Floor(v * Units + 0.5); }

        /// <summary>An amount as it is counted: the nearest whole number of millionths. A grant reports this value,
        /// so what is granted and what is taken from the budget are the same number.</summary>
        public static double Counted(double v) { return Math.Floor(v * Units + 0.5) / 1000000.0; }

        /// <summary>Whether an amount is a whole number of millionths, allowing one step of floating-point noise
        /// (0.1 + 0.2 counts as 0.3). Anything finer is refused: it could not be granted as asked.</summary>
        public static bool WholeUnits(double v)
        {
            return Math.Abs(v - Counted(v)) <= Math.Abs(v) * 2.5e-16;
        }

        /// <summary>Why a resource request is refused before ordering, or null.</summary>
        public static string RequestProblem(object rqv)
        {
            var rq = rqv as JsonObject;
            if (rq == null || !(rq["slot"] is string) || !(rq["resource"] is string)) return "invalid_request";
            object a = rq["amount"];
            if (!JacModel.Finite(a) || Json.ToDouble(a) < 0 || Json.ToDouble(a) > 1e9) return "invalid_amount";
            if (!WholeUnits(Json.ToDouble(a))) return "invalid_amount";
            object p = rq.Get("priority", 0L);
            if (!JacModel.Finite(p) || Json.ToDouble(p) < 0) return "invalid_priority";
            return null;
        }

        /// <summary>The team's state (jac-game-team-state/1), bound to this roster and Binding.</summary>
        public JsonObject State()
        {
            var o = new JsonObject();
            o["format"] = StateFormat;
            o["t"] = T;
            // budget is always written: 0 means no limit, so a save that lost the field is refused, never uncapped
            o["budget"] = Budget != null ? (long)Json.ToDouble(Budget) : 0L;
            o["binding"] = Binding;
            var ss = new JsonObject();
            foreach (var kv in slots)
            {
                var s = new JsonObject();
                s["brain"] = kv.Value.Brain.State();
                s["next"] = kv.Value.Next;
                s["due_since"] = kv.Value.DueSince;
                s["memory"] = kv.Value.Brain.Memory != null ? kv.Value.Brain.Memory.ToJson() : null;
                ss[kv.Key] = s;
            }
            o["slots"] = ss;
            return o;
        }

        /// <summary>Restores a save from State(). Refuses a save from a different team (other slots, or another
        /// binding) with an ArgumentException that says why.</summary>
        public void Restore(JsonObject d)
        {
            string problem = RestoreProblem(d);
            if (problem != null) throw new ArgumentException("incompatible save: " + problem);
            T = d.GetDouble("t", 0.0);
            if (!budgetGiven)
            {
                long b = (long)Json.ToDouble(d["budget"]);
                Budget = b == 0 ? null : (object)b;
            }
            foreach (var kv in d.GetObject("slots"))
            {
                var st = slots[kv.Key];
                var s = (JsonObject)kv.Value;
                st.Brain.Restore(s.GetObject("brain"));
                st.Next = s.GetDouble("next", 0.0);
                object ds = s.Get("due_since", null);
                st.DueSince = ds == null ? (double?)null : Json.ToDouble(ds);
                var mem = s.Get("memory", null) as JsonObject;
                st.Brain.Memory = mem != null ? new Memory(mem) : null;
            }
        }

        public string RestoreProblem(object dv)
        {
            var d = dv as JsonObject;
            if (d == null || d.GetString("format") != StateFormat) return "not a " + StateFormat + " save";
            var saved = new List<string>();
            var ss = d.GetObject("slots");
            if (ss != null) saved.AddRange(ss.Keys);
            saved.Sort(string.CompareOrdinal);
            var mine = slots.Keys.ToList();
            if (!saved.SequenceEqual(mine))
            {
                var missing = mine.Where(s => !saved.Contains(s)).ToList();
                var extra = saved.Where(s => !slots.ContainsKey(s)).ToList();
                return "the save has different slots (missing: " + (missing.Count > 0 ? string.Join(", ", missing) : "none") +
                       "; not in this roster: " + (extra.Count > 0 ? string.Join(", ", extra) : "none") + ")";
            }
            if (Binding != null && !JsonEquals(d.Get("binding", null), Binding))
                return "the save was made with other versions of this team's models, personalities or memories";
            // every field a restore reads is checked first, so a bad save is refused whole and changes nothing
            if (!Finite(d.Get("t", null))) return "the save's time is not a number";
            object bv = d.Get("budget", null);
            if (!(Whole(bv) && Json.ToDouble(bv) >= 0 && Json.ToDouble(bv) <= Limit)) return "the save's budget is not a whole number from 0 to 1000000000 (0 means no limit)";
            foreach (var sid in saved)
            {
                string why = SlotProblem(ss.Get(sid, null));
                if (why != null) return "slot " + sid + ": " + why;
                string cur = ((JsonObject)((JsonObject)ss.Get(sid, null)).Get("brain", null)).GetString("current");
                if (cur != null && !slots[sid].Brain.Ids.Contains(cur)) return "slot " + sid + ": the saved current option " + cur + " is not an option of this slot's model";
            }
            return null;
        }

        static bool Finite(object v) { return IsNum(v) && !double.IsNaN(Json.ToDouble(v)) && !double.IsInfinity(Json.ToDouble(v)); }
        static bool Whole(object v) { return Finite(v) && Math.Floor(Json.ToDouble(v)) == Json.ToDouble(v); }

        /// <summary>What is wrong with one slot's saved record, or null (the same checks, in the same order, in every
        /// runtime). A save always has next and the brain's last_switch, next_think, rng and story; current,
        /// due_since and memory may be absent or null.</summary>
        static string SlotProblem(object sv)
        {
            var s = sv as JsonObject;
            if (s == null) return "the record is not an object";
            if (!Finite(s.Get("next", null))) return "next is not a number";
            object due = s.Get("due_since", null);
            if (due != null && !Finite(due)) return "due_since is not a number";
            var b = s.Get("brain", null) as JsonObject;
            if (b == null) return "there is no brain state";
            object cur = b.Get("current", null);
            if (cur != null && !(cur is string)) return "the brain's current option is not text";
            foreach (var k in new[] { "last_switch", "next_think" })
                if (!Finite(b.Get(k, null))) return "the brain's " + k + " is not a number";
            object rng = b.Get("rng", null);
            if (!(Whole(rng) && Json.ToDouble(rng) >= 1 && Json.ToDouble(rng) < Rng.M)) return "the brain's rng is not a whole number from 1 to 2147483646";
            var lst = b.Get("story", null) as List<object>;
            if (lst == null) return "the brain's story is not a list";
            foreach (var e in lst) if (!(e is JsonObject)) return "the brain's story has an entry that is not an object";
            object mv = s.Get("memory", null);
            if (mv != null)
            {
                var m = mv as JsonObject;
                if (m == null) return "memory is not an object";
                object n = m.Get("matches", null);
                if (n != null && !(Whole(n) && Json.ToDouble(n) >= 0)) return "memory matches is not a whole number";
                object tr = m.Get("traits", null);
                if (tr != null)
                {
                    var to = tr as JsonObject;
                    if (to == null) return "memory traits is not an object";
                    foreach (var kv in to)
                        if (!(Finite(kv.Value) && Json.ToDouble(kv.Value) >= 0 && Json.ToDouble(kv.Value) <= 1)) return "a memory trait is not a number from 0 to 1";
                }
            }
            return null;
        }

        static bool JsonEquals(object a, object b)
        {
            return Parity.Equal(a, b, 0.0);
        }

        // -- checking a roster ------------------------------------------------------------------------------------

        static bool IsNum(object v) { return Json.IsNumber(v) && !(v is bool); }

        /// <summary>Problems as sentences: unknown fields, duplicate slots, groups naming missing slots, cycles.</summary>
        public static List<string> CheckRoster(object rosterValue)
        {
            var output = new List<string>();
            var roster = rosterValue as JsonObject;
            if (roster == null) return new List<string> { "the roster is not an object" };
            if (roster.GetString("format") != RosterFormat) output.Add("format is not " + RosterFormat);
            var slotsL = roster.Get("slots", new List<object>()) as List<object>;
            if (slotsL == null || slotsL.Count == 0)
            {
                output.Add("slots must list at least one slot");
                return output;
            }
            var ids = new List<string>();
            foreach (var so in slotsL)
            {
                var s = so as JsonObject;
                if (s == null || !(s["slot"] is string) || ((string)s["slot"]).Length == 0)
                {
                    output.Add("every slot needs a slot id");
                    continue;
                }
                string sid = (string)s["slot"];
                if (ids.Contains(sid)) output.Add("slot " + sid + " appears twice");
                ids.Add(sid);
                object d = s.Get("difficulty", "normal");
                if (!(d is string) || ((string)d != "easy" && (string)d != "normal" && (string)d != "hard"))
                    output.Add("slot " + sid + ": difficulty must be easy, normal or hard");
                foreach (var k in new[] { "every", "priority" })
                    if (s.ContainsKey(k) && (!IsNum(s[k]) || Json.ToDouble(s[k]) < 0))
                        output.Add("slot " + sid + ": " + k + " must be a number, 0 or more");
                if (s.ContainsKey("seed") && !Json.IsInteger(s["seed"]))
                    output.Add("slot " + sid + ": seed must be a whole number");
            }
            if (roster.ContainsKey("budget") && roster["budget"] != null &&
                (!Json.IsInteger(roster["budget"]) || Json.ToDouble(roster["budget"]) < 1 || Json.ToDouble(roster["budget"]) > Limit))
                output.Add("budget must be a whole number from 1 to 1000000000");
            object resV = roster.Get("resources", new JsonObject());
            if (resV != null && !(resV is JsonObject)) output.Add("resources must map names to {per_step}");
            else if (resV != null)
            {
                var keys = new List<string>(((JsonObject)resV).Keys);
                keys.Sort(string.CompareOrdinal);
                foreach (var k in keys)
                {
                    var v = ((JsonObject)resV)[k] as JsonObject;
                    object ps = v != null ? v.Get("per_step", null) : null;
                    if (!IsNum(ps) || !Json.IsFinite(ps) || Json.ToDouble(ps) < 0 || Json.ToDouble(ps) > Limit)
                        output.Add("resource " + k + ": per_step must be a number from 0 to 1000000000");
                    else if (!WholeUnits(Json.ToDouble(ps)))
                        output.Add("resource " + k + ": per_step must be a whole number of millionths");
                }
            }
            var parentM = new Dictionary<string, string>();
            var inGroup = new Dictionary<string, string>();
            var names = new List<object>();
            var groups = roster.Get("groups", null) as List<object> ?? new List<object>();
            foreach (var go in groups)
            {
                var g = go as JsonObject ?? new JsonObject();
                object gname = g.Get("group", null);
                if (!(gname is string) || ((string)gname).Length == 0) output.Add("every group needs a name");
                else if (names.Contains(gname)) output.Add("group " + gname + " appears twice");
                names.Add(gname);
                object c = g.Get("commander", null);
                string gdesc = Json.Describe(g.Get("group", null));
                if (!(c is string) || !ids.Contains((string)c))
                {
                    output.Add("group " + gdesc + ": commander " + Json.Describe(c) + " is not a slot");
                    continue;
                }
                string cs = (string)c;
                var members = g.Get("members", new List<object>()) as List<object> ?? new List<object>();
                foreach (var mo in members)
                {
                    string m = mo as string;
                    if (m == null || !ids.Contains(m)) output.Add("group " + gdesc + ": member " + Json.Describe(mo) + " is not a slot");
                    else if (m == cs) output.Add("group " + gdesc + ": " + m + " cannot command itself");
                    else if (parentM.ContainsKey(m) && parentM[m] != cs) output.Add(m + " has two commanders (" + parentM[m] + " and " + cs + ")");
                    else if (inGroup.ContainsKey(m)) output.Add(m + " is in two groups (" + inGroup[m] + " and " + Json.Describe(gname) + ")");
                    else
                    {
                        parentM[m] = cs;
                        inGroup[m] = Json.Describe(gname);
                    }
                }
                var dirs = g.Get("directives", null) as JsonObject;
                if (dirs != null)
                {
                    foreach (var dkv in dirs)
                    {
                        var per = dkv.Value as JsonObject;
                        if (per == null) continue;
                        foreach (var mkv in per)
                        {
                            if (!members.Contains(mkv.Key))
                                output.Add("group " + gdesc + ": directive " + dkv.Key + " names " + mkv.Key + ", who is not a member");
                            var dd = mkv.Value as JsonObject ?? new JsonObject();
                            foreach (var k in new[] { "prefer", "avoid" })
                            {
                                var lean = dd.Get(k, null) as JsonObject;
                                if (lean == null) continue;
                                foreach (var okv in lean)
                                    if (!IsNum(okv.Value) || Json.ToDouble(okv.Value) < 0 || Json.ToDouble(okv.Value) > 1)
                                        output.Add("group " + gdesc + ": " + k + " " + okv.Key + " for " + mkv.Key + " must be 0 to 1");
                            }
                        }
                    }
                }
            }
            var starts = new List<string>(parentM.Keys);
            starts.Sort(string.CompareOrdinal);
            foreach (var start in starts)
            {
                var seen = new List<string> { start };
                string cur = start;
                while (parentM.ContainsKey(cur))
                {
                    cur = parentM[cur];
                    if (seen.Contains(cur))
                    {
                        output.Add("command cycle: " + string.Join(" -> ", seen) + " -> " + cur);
                        break;
                    }
                    seen.Add(cur);
                }
            }
            return output;
        }
    }
}
