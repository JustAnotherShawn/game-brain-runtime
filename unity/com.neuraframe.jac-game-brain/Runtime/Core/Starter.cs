// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// Portable starter games (jac-game-starter/1): one JSON specification plays the same game in every runtime.
// A port of python/jac_game_brain/starter.py (expressions, effects, phases, rounds, events, missed turns and
// per-seat dice streams).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>One match of a starter specification. Sides are seats 0..n-1; agents are (side, index) pairs.</summary>
    // only read-only tables: nothing to reset between play sessions (the core has no engine reference, so
    // Unity's static-cleanup attribute is not available here)
#pragma warning disable UAL0010, UAL0013
    public sealed class StarterMatch
    {
        public const string StarterFormat = "jac-game-starter/1";

        public readonly JsonObject Spec;
        readonly Dictionary<string, Rng[]> streams = new Dictionary<string, Rng[]>();
        string kind = "world";
        Rng rng;
        double roundShare, roundWinners;
        public readonly int N;
        public readonly int AgentsPerSide;
        public readonly double Tick;
        public readonly double Length;
        public double T;
        /// <summary>Per side state, in the specification's declared order.</summary>
        public readonly List<JsonObject> Side = new List<JsonObject>();
        public readonly JsonObject Shared = new JsonObject();
        readonly List<Dictionary<string, int>>[] cooldown;
        readonly string[][] choice;
        readonly Dictionary<string, int> events = new Dictionary<string, int>();
        public bool Over;
        public int? Winner;
        public int Turn;
        /// <summary>Refused, fizzled, missed-turn and round entries, in order.</summary>
        public readonly List<object> Log = new List<object>();
        readonly List<string> optionIds;
        // each agent's option submitted the last time its side acted (null: none), for mate_<option> features
        readonly string[][] lastSubmitted;

        public StarterMatch(JsonObject spec, long seed)
        {
            Spec = spec;
            int n = (int)spec.GetDouble("sides", 2);
            foreach (var k in new[] { "action", "world", "event" })
            {
                var arr = new Rng[n + 1];
                for (int i = 0; i < n; i++) arr[i] = new Rng(Rng.SlotSeed(seed, k + ":" + i.ToString(CultureInfo.InvariantCulture)));
                arr[n] = new Rng(Rng.SlotSeed(seed, k + ":shared"));
                streams[k] = arr;
            }
            rng = streams["world"][n];
            N = n;
            AgentsPerSide = (int)spec.GetDouble("agents_per_side", 1);
            Tick = spec.GetDouble("tick", 1.0);
            Length = spec.GetDouble("length", 60.0);
            T = 0.0;
            var state = spec.GetObject("state") ?? new JsonObject();
            for (int i = 0; i < N; i++)
            {
                var s = new JsonObject();
                foreach (var kv in state) s[kv.Key] = InitOf(kv.Value);
                Side.Add(s);
            }
            var sh = spec.GetObject("shared") ?? new JsonObject();
            foreach (var kv in sh) Shared[kv.Key] = InitOf(kv.Value);
            cooldown = new List<Dictionary<string, int>>[N];
            choice = new string[N][];
            for (int i = 0; i < N; i++)
            {
                cooldown[i] = new List<Dictionary<string, int>>();
                for (int k = 0; k < AgentsPerSide; k++) cooldown[i].Add(new Dictionary<string, int>());
                choice[i] = new string[AgentsPerSide];
            }
            optionIds = new List<string>(spec.GetObject("options").Keys);
            optionIds.Sort(string.CompareOrdinal);
            lastSubmitted = new string[N][];
            for (int i = 0; i < N; i++) lastSubmitted[i] = new string[AgentsPerSide];
            Apply(spec.GetList("setup_shared"), 0, true);
            for (int i = 0; i < N; i++) Apply(spec.GetList("setup"), i, false);
        }

        static double InitOf(object def)
        {
            var d = def as JsonObject;
            return d != null ? d.GetDouble("init", 0.0) : 0.0;
        }

        /// <summary>The option ids, in sorted order.</summary>
        public IList<string> OptionIds { get { return optionIds.AsReadOnly(); } }

        // -- expressions ------------------------------------------------------------------------------------------

        public int OtherOf(int i)
        {
            if (N == 2) return 1 - i;
            string key = Spec.GetString("leader_var");
            int best = -1;
            for (int j = 0; j < N; j++)
                if (j != i && (best < 0 || Side[j].GetDouble(key, 0.0) > Side[best].GetDouble(key, 0.0))) best = j;
            return best;
        }

        static double Get(JsonObject store, string name)
        {
            object v = store[name];
            return v == null ? 0.0 : Json.ToDouble(v);
        }

        public double Ev(object e, int i)
        {
            if (e is bool) return (bool)e ? 1.0 : 0.0;
            if (Json.IsNumber(e)) return Json.ToDouble(e);
            var o = e as JsonObject;
            if (o == null || o.Count != 1) throw new ArgumentException("bad expression " + Json.Write(e));
            string op = o.Keys[0];
            object a = o[op];
            switch (op)
            {
                case "var": return Get(Side[i], (string)a);
                case "other": return Get(Side[OtherOf(i)], (string)a);
                case "shared": return Get(Shared, (string)a);
                case "time": return T;
                case "seat": return i;
                case "round_share": return roundShare;
                case "round_winners": return roundWinners;
                case "add":
                {
                    double v = 0.0;
                    foreach (var x in (List<object>)a) v += Ev(x, i);
                    return v;
                }
                case "mul":
                {
                    double v = 1.0;
                    foreach (var x in (List<object>)a) v *= Ev(x, i);
                    return v;
                }
                case "sub":
                {
                    var l = (List<object>)a;
                    double x = Ev(l[0], i);
                    return x - Ev(l[1], i);
                }
                case "div":
                {
                    var l = (List<object>)a;
                    double d = Ev(l[1], i);
                    return d == 0.0 ? 0.0 : Ev(l[0], i) / d;
                }
                case "min":
                case "max":
                {
                    var l = (List<object>)a;
                    var vals = new double[l.Count];
                    for (int k = 0; k < l.Count; k++) vals[k] = Ev(l[k], i);
                    double m = vals[0];
                    for (int k = 1; k < vals.Length; k++)
                        if (op == "min" ? vals[k] < m : vals[k] > m) m = vals[k];
                    return m;
                }
                case "clamp":
                {
                    var l = (List<object>)a;
                    double v = Ev(l[0], i), lo = Ev(l[1], i), hi = Ev(l[2], i);
                    return v < lo ? lo : v > hi ? hi : v;
                }
                case "gte":
                case "lte":
                case "gt":
                case "lt":
                case "eq":
                {
                    var l = (List<object>)a;
                    double x = Ev(l[0], i), y = Ev(l[1], i);
                    bool r = op == "gte" ? x >= y : op == "lte" ? x <= y : op == "gt" ? x > y : op == "lt" ? x < y : x == y;
                    return r ? 1.0 : 0.0;
                }
                case "if":
                {
                    var l = (List<object>)a;
                    return Ev(l[0], i) != 0.0 ? Ev(l[1], i) : Ev(l[2], i);
                }
                case "rand":
                {
                    var l = (List<object>)a;
                    double lo = Ev(l[0], i), hi = Ev(l[1], i);
                    return lo + (hi - lo) * rng.Randf();
                }
            }
            throw new ArgumentException("unknown expression " + op);
        }

        bool AnyZero(List<object> requires, int i)
        {
            if (requires == null) return false;
            foreach (var r in requires) if (Ev(r, i) == 0.0) return true;
            return false;
        }

        // -- what a brain sees and may do -------------------------------------------------------------------------

        /// <summary>Features for agent k of side i: {name: value}, in the specification's order.</summary>
        public JsonObject Observe(int i, int k = 0)
        {
            var o = new JsonObject();
            var obs = Spec.GetList("observations");
            if (obs != null)
                foreach (var ob in obs)
                {
                    var d = (JsonObject)ob;
                    o[(string)d["feature"]] = Ev(d["expr"], i);
                }
            return o;
        }

        /// <summary>True when every agent also sees mate_&lt;option&gt; features (team_features and more than one agent
        /// per side).</summary>
        public bool TeamFeatures { get { return Json.Truthy(Spec.Get("team_features", false)) && AgentsPerSide > 1; } }

        /// <summary>Everything agent k of side i sees this tick, exactly as the app's match runner builds it: the side's
        /// observations (Observe) and, for team starters (TeamFeatures), one mate_&lt;option&gt; feature per option,
        /// in option order, counting the teammates on that option. A teammate who acts earlier in this tick (j &lt; k)
        /// counts with its choice this tick, taken from chosenThisTick (the choices you are collecting for Step;
        /// absent or null: none); a teammate who acts later (j &gt; k) counts with the option it submitted the last
        /// time its side acted (Step remembers it; none before the first). Agents choose in order k = 0, 1, ...</summary>
        public JsonObject ObserveAgent(int i, int k, IDictionary<KeyValuePair<int, int>, string> chosenThisTick = null)
        {
            var o = Observe(i, k);
            if (!TeamFeatures) return o;
            foreach (var oid in optionIds)
            {
                int c = 0;
                for (int j = 0; j < AgentsPerSide; j++)
                {
                    if (j == k) continue;
                    string role = null;
                    if (j < k) { if (chosenThisTick != null) chosenThisTick.TryGetValue(new KeyValuePair<int, int>(i, j), out role); }
                    else role = lastSubmitted[i][j];
                    if (role == oid) c++;
                }
                o["mate_" + oid] = (double)c;
            }
            return o;
        }

        /// <summary>The options agent k of side i may choose now (sorted). taken: exclusive options teammates
        /// already took this tick.</summary>
        public List<string> Allowed(int i, int k = 0, ICollection<string> taken = null)
        {
            var output = new List<string>();
            if (!Acting().Contains(i)) return output;
            var opts = Spec.GetObject("options");
            foreach (var oid in optionIds)
            {
                var o = (JsonObject)opts[oid];
                int cd;
                if (cooldown[i][k].TryGetValue(oid, out cd) && cd > 0) continue;
                if (AnyZero(o.GetList("requires"), i)) continue;
                if (Json.Truthy(o.Get("exclusive", false)) && taken != null && taken.Contains(oid)) continue;
                output.Add(oid);
            }
            return output;
        }

        static int RoundHalfUp(double x) { return (int)Math.Floor(x + 0.5); }

        /// <summary>Which sides act this tick, in the order their choices resolve.</summary>
        public List<int> Acting()
        {
            var output = new List<int>();
            if (Json.Truthy(Spec.Get("turn_based", false)))
            {
                output.Add(Turn % N);
                return output;
            }
            int first = RoundHalfUp(T / Tick) % N;
            for (int j = 0; j < N; j++) output.Add((first + j) % N);
            return output;
        }

        // -- one tick ---------------------------------------------------------------------------------------------

        void Apply(List<object> effects, int i, bool shared)
        {
            rng = streams[kind][shared ? N : i];
            if (effects == null) return;
            foreach (var fo in effects)
            {
                var f = (JsonObject)fo;
                string tgt = f.GetString("target") ?? "self";
                var targets = new List<int>(); // -1: shared
                if (tgt == "self") targets.Add(i);
                else if (tgt == "other") targets.Add(OtherOf(i));
                else if (tgt == "all_others") { for (int j = 0; j < N; j++) if (j != i) targets.Add(j); }
                else if (tgt == "shared") targets.Add(-1);
                else throw new ArgumentException("bad target " + tgt);
                foreach (int j in targets)
                {
                    var store = j < 0 ? Shared : Side[j];
                    string var = (string)f["var"];
                    double old = Get(store, var);
                    double nv;
                    if (f.ContainsKey("set")) nv = Ev(f["set"], i);
                    else if (f.ContainsKey("add")) nv = old + Ev(f["add"], i);
                    else if (f.ContainsKey("mul")) nv = old * Ev(f["mul"], i);
                    else throw new ArgumentException("an effect needs set, add or mul");
                    var defs = Spec.Get(j < 0 ? "shared" : "state", null) as JsonObject;
                    var rd = defs != null ? defs.Get(var, null) as JsonObject : null;
                    if (rd != null)
                    {
                        if (rd.ContainsKey("min")) nv = Math.Max(nv, Json.ToDouble(rd["min"]));
                        if (rd.ContainsKey("max")) nv = Math.Min(nv, Json.ToDouble(rd["max"]));
                    }
                    store[var] = nv;
                }
            }
        }

        static string Seat(int i, int k)
        {
            return i.ToString(CultureInfo.InvariantCulture) + ":" + k.ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>Plays one tick. choices: {(side, agent): option} for this tick only. Refused choices do nothing
        /// and are logged. Returns true when the match is over.</summary>
        public bool Step(IDictionary<KeyValuePair<int, int>, string> choices)
        {
            if (Over) return true;
            var acting = Acting();
            foreach (int i in acting)
                for (int k = 0; k < AgentsPerSide; k++)
                {
                    string sub = null;
                    if (choices != null) choices.TryGetValue(new KeyValuePair<int, int>(i, k), out sub);
                    lastSubmitted[i][k] = sub;
                }
            for (int i = 0; i < N; i++) for (int k = 0; k < AgentsPerSide; k++) choice[i][k] = null;
            var opts = Spec.GetObject("options");
            for (int i = 0; i < N; i++)
            {
                var taken = new List<string>();
                for (int k = 0; k < AgentsPerSide; k++)
                {
                    string oid;
                    if (choices == null || !choices.TryGetValue(new KeyValuePair<int, int>(i, k), out oid)) continue;
                    if (!acting.Contains(i) || oid == null || !Allowed(i, k, taken).Contains(oid))
                    {
                        var e = new JsonObject();
                        e["t"] = T;
                        e["refused"] = Seat(i, k);
                        e["option"] = oid;
                        Log.Add(e);
                        continue;
                    }
                    choice[i][k] = oid;
                    if (Json.Truthy(((JsonObject)opts[oid]).Get("exclusive", false))) taken.Add(oid);
                }
            }
            kind = "action";
            foreach (int i in acting)
            {
                for (int k = 0; k < AgentsPerSide; k++)
                {
                    string oid = choice[i][k];
                    if (oid == null) continue;
                    var o = (JsonObject)opts[oid];
                    if (AnyZero(o.GetList("requires"), i))
                    {
                        choice[i][k] = null;
                        var e = new JsonObject();
                        e["t"] = T;
                        e["fizzled"] = Seat(i, k);
                        e["option"] = oid;
                        Log.Add(e);
                        continue;
                    }
                    Apply(o.GetList("effects"), i, false);
                    if (Json.Truthy(o.Get("cooldown", null))) cooldown[i][k][oid] = (int)Json.ToDouble(o["cooldown"]) + 1;
                }
            }
            var missed = Spec.GetList("missed_turn");
            if (missed != null && missed.Count > 0)
            {
                foreach (int i in acting)
                    for (int k = 0; k < AgentsPerSide; k++)
                        if (choice[i][k] == null)
                        {
                            Apply(missed, i, false);
                            var e = new JsonObject();
                            e["t"] = T;
                            e["missed_turn"] = Seat(i, k);
                            Log.Add(e);
                        }
            }
            var inter = Spec.GetList("interactions");
            if (inter != null)
            {
                foreach (var ro in inter)
                {
                    var rule = (JsonObject)ro;
                    var when = rule.GetList("when");
                    string a = (string)when[0], b = (string)when[1];
                    foreach (int i in acting)
                        for (int j = 0; j < N; j++)
                        {
                            if (i == j) continue;
                            if (Array.IndexOf(choice[i], a) >= 0 && Array.IndexOf(choice[j], b) >= 0)
                                Apply(rule.GetList("effects"), i, false);
                        }
                }
            }
            kind = "world";
            foreach (var phase in UpkeepPhases(Spec))
                for (int i = 0; i < N; i++) Apply(phase, i, false);
            var rnd = Spec.GetObject("round");
            if (rnd != null && rnd.Count > 0 && (RoundHalfUp(T / Tick) + 1) % (int)Json.ToDouble(rnd["every"]) == 0) Showdown(rnd);
            kind = "event";
            var dice = streams["event"][N];
            var evs = Spec.GetList("events");
            if (evs != null)
            {
                foreach (var eo in evs)
                {
                    var ev = (JsonObject)eo;
                    string eid = (string)ev["id"];
                    int left;
                    events.TryGetValue(eid, out left);
                    if (left > 0)
                    {
                        events[eid] = left - 1;
                        if (left - 1 == 0) Apply(ev.GetList("end"), 0, true);
                    }
                    else if (dice.Randf() < Json.ToDouble(ev["chance"]))
                    {
                        events[eid] = (int)ev.GetDouble("duration", 1);
                        Apply(ev.GetList("start"), 0, true);
                    }
                }
            }
            kind = "world";
            for (int i = 0; i < N; i++)
                for (int k = 0; k < AgentsPerSide; k++)
                {
                    var cd = cooldown[i][k];
                    foreach (var oid in new List<string>(cd.Keys))
                    {
                        cd[oid] -= 1;
                        if (cd[oid] <= 0) cd.Remove(oid);
                    }
                }
            if (Json.Truthy(Spec.Get("turn_based", false))) Turn++;
            T += Tick;
            CheckEnd();
            return Over;
        }

        /// <summary>Convenience: choices keyed "i:k".</summary>
        public bool Step(IDictionary<string, string> choices)
        {
            var d = new Dictionary<KeyValuePair<int, int>, string>();
            if (choices != null)
                foreach (var kv in choices)
                {
                    int i, k;
                    if (TryParseSeat(kv.Key, out i, out k)) d[new KeyValuePair<int, int>(i, k)] = kv.Value;
                }
            return Step(d);
        }

        public static bool TryParseSeat(string key, out int i, out int k)
        {
            i = k = -1;
            if (key == null) return false;
            int c = key.IndexOf(':');
            if (c <= 0) return false;
            return int.TryParse(key.Substring(0, c), NumberStyles.None, CultureInfo.InvariantCulture, out i) &&
                   int.TryParse(key.Substring(c + 1), NumberStyles.None, CultureInfo.InvariantCulture, out k);
        }

        void Showdown(JsonObject rnd)
        {
            var ranks = new List<KeyValuePair<double, int>>();
            for (int i = 0; i < N; i++)
                if (Ev(rnd.Get("eligible", 1L), i) != 0.0) ranks.Add(new KeyValuePair<double, int>(Ev(rnd["rank"], i), i));
            var top = new List<int>();
            if (ranks.Count > 0)
            {
                double best = double.NegativeInfinity;
                foreach (var r in ranks) if (r.Key > best) best = r.Key;
                foreach (var r in ranks) if (r.Key == best) top.Add(r.Value);
            }
            roundWinners = top.Count;
            roundShare = top.Count > 0 ? 1.0 / top.Count : 0.0;
            foreach (int w in top) Apply(rnd.GetList("award"), w, false);
            var e = new JsonObject();
            e["t"] = T;
            var tl = new List<object>();
            foreach (int w in top) tl.Add((long)w);
            e["round_winners"] = tl;
            Log.Add(e);
            for (int i = 0; i < N; i++) Apply(rnd.GetList("reset"), i, false);
            Apply(rnd.GetList("reset_shared"), 0, true);
            roundShare = 0.0;
            roundWinners = 0.0;
        }

        bool AnyTrue(List<object> conds, int i)
        {
            if (conds == null) return false;
            foreach (var c in conds) if (Ev(c, i) != 0.0) return true;
            return false;
        }

        void CheckEnd()
        {
            var end = Spec.GetObject("end") ?? new JsonObject();
            var won = new List<int>();
            var lost = new List<int>();
            for (int i = 0; i < N; i++) if (AnyTrue(end.GetList("win_if"), i)) won.Add(i);
            for (int i = 0; i < N; i++) if (AnyTrue(end.GetList("lose_if"), i)) lost.Add(i);
            if (won.Count > 0)
            {
                Over = true;
                Winner = won.Count == 1 ? won[0] : Best(won);
                return;
            }
            if (lost.Count > 0)
            {
                var alive = new List<int>();
                for (int i = 0; i < N; i++) if (!lost.Contains(i)) alive.Add(i);
                if (alive.Count <= 1)
                {
                    Over = true;
                    Winner = alive.Count > 0 ? alive[0] : (int?)null;
                    return;
                }
            }
            if (T >= Length)
            {
                Over = true;
                object score = end.Get("score", null);
                if (score != null)
                {
                    var vals = new double[N];
                    for (int i = 0; i < N; i++) vals[i] = Ev(score, i);
                    double best = double.NegativeInfinity;
                    foreach (var v in vals) if (v > best) best = v;
                    var leaders = new List<int>();
                    for (int i = 0; i < N; i++) if (vals[i] == best) leaders.Add(i);
                    Winner = leaders.Count == 1 ? leaders[0] : (int?)null;
                }
                else Winner = null;
            }
        }

        int? Best(List<int> seats)
        {
            var end = Spec.GetObject("end") ?? new JsonObject();
            object score = end.Get("score", null);
            if (score == null) return null;
            var vals = new List<KeyValuePair<double, int>>();
            foreach (int i in seats) vals.Add(new KeyValuePair<double, int>(Ev(score, i), i));
            double best = double.NegativeInfinity;
            foreach (var v in vals) if (v.Key > best) best = v.Key;
            var top = new List<int>();
            foreach (var v in vals) if (v.Key == best) top.Add(v.Value);
            return top.Count == 1 ? top[0] : (int?)null;
        }

        /// <summary>{winner, length, scores, state, shared}.</summary>
        public JsonObject Result()
        {
            var end = Spec.GetObject("end") ?? new JsonObject();
            object score = end.Get("score", null);
            var o = new JsonObject();
            o["winner"] = Winner.HasValue ? (object)(long)Winner.Value : null;
            o["length"] = T;
            var scores = new List<object>();
            for (int i = 0; i < N; i++) scores.Add(score != null ? (object)Ev(score, i) : null);
            o["scores"] = scores;
            o["state"] = StateCopy();
            o["shared"] = new JsonObject(Shared);
            return o;
        }

        public List<object> StateCopy()
        {
            var l = new List<object>();
            foreach (var s in Side) l.Add(new JsonObject(s));
            return l;
        }

        public static List<List<object>> UpkeepPhases(JsonObject spec)
        {
            var u = spec.GetList("upkeep");
            var output = new List<List<object>>();
            if (u == null || u.Count == 0) return output;
            if (u[0] is List<object>)
            {
                foreach (var p in u) output.Add((List<object>)p);
                return output;
            }
            output.Add(u);
            return output;
        }

        // -- checking a specification -----------------------------------------------------------------------------

        static readonly Regex IdPattern = new Regex("^[a-z0-9][a-z0-9_-]{0,63}$");

        static readonly Dictionary<string, int[]> Arity = new Dictionary<string, int[]>
        {
            { "add", new[] { 1, -1 } }, { "mul", new[] { 1, -1 } }, { "min", new[] { 1, -1 } }, { "max", new[] { 1, -1 } },
            { "sub", new[] { 2, 2 } }, { "div", new[] { 2, 2 } }, { "gte", new[] { 2, 2 } }, { "lte", new[] { 2, 2 } },
            { "gt", new[] { 2, 2 } }, { "lt", new[] { 2, 2 } }, { "eq", new[] { 2, 2 } }, { "clamp", new[] { 3, 3 } },
            { "if", new[] { 3, 3 } }, { "rand", new[] { 2, 2 } },
        };

        static bool HasRand(object e)
        {
            var o = e as JsonObject;
            if (o != null)
            {
                if (o.ContainsKey("rand")) return true;
                foreach (var kv in o) if (HasRand(kv.Value)) return true;
                return false;
            }
            var l = e as List<object>;
            if (l != null) foreach (var x in l) if (HasRand(x)) return true;
            return false;
        }

        /// <summary>Problems as sentences; an empty list means the specification can be played.</summary>
        public static List<string> CheckStarter(object specValue)
        {
            var output = new List<string>();
            var spec = specValue as JsonObject;
            if (spec == null) return new List<string> { "the specification is not an object" };
            if (spec.GetString("format") != StarterFormat) output.Add("format is not " + StarterFormat);
            var options = spec.Get("options", null) as JsonObject;
            if (options == null || options.Count == 0) output.Add("options must hold at least one option");
            if (!Json.Truthy(spec.Get("observations", null))) output.Add("observations must name at least one feature");
            object n = spec.Get("sides", 2L);
            if (!Json.IsInteger(n) || Json.ToDouble(n) < 2 || Json.ToDouble(n) > 8) output.Add("sides must be 2 to 8");
            if (options != null)
                foreach (var oid in options.Keys)
                    if (!IdPattern.IsMatch(oid)) output.Add("option id " + Json.Repr(oid) + " must be lower-case letters, digits, - or _ (up to 64)");
            var fix = new List<KeyValuePair<string, object>>();
            if (options != null)
                foreach (var kv in options)
                {
                    var o = kv.Value as JsonObject;
                    if (o != null) fix.Add(new KeyValuePair<string, object>("requires", o.Get("requires", new List<object>())));
                }
            var obsExprs = new List<object>();
            var obsL = spec.Get("observations", null) as List<object>;
            if (obsL != null) foreach (var o in obsL) if (o is JsonObject) obsExprs.Add(((JsonObject)o).Get("expr", null));
            fix.Add(new KeyValuePair<string, object>("observations", obsExprs));
            var end = spec.Get("end", null) as JsonObject ?? new JsonObject();
            fix.Add(new KeyValuePair<string, object>("end", Json.List(end.Get("win_if", new List<object>()), end.Get("lose_if", new List<object>()), end.Get("score", null))));
            var rnd = spec.Get("round", null) as JsonObject ?? new JsonObject();
            fix.Add(new KeyValuePair<string, object>("round rank and eligible", Json.List(rnd.Get("rank", null), rnd.Get("eligible", null))));
            foreach (var kv in fix)
                if (HasRand(kv.Value)) output.Add(kv.Key + " must not draw random numbers (only effects, events and rounds may)");
            output.AddRange(CheckNames(spec));
            if (Json.IsInteger(n) && Json.ToDouble(n) > 2 && !spec.ContainsKey("leader_var"))
                output.Add("leader_var is required with more than two sides");
            foreach (var k in new[] { "tick", "length" })
            {
                object v = spec.Get(k, 1L);
                if (!Json.IsNumber(v) || v is bool || Json.ToDouble(v) <= 0) output.Add(k + " must be a positive number");
            }
            return output;
        }

        static void CheckExpr(object e, JsonObject state, JsonObject shared, string where, List<string> output)
        {
            if (e is bool || Json.IsNumber(e)) return;
            var o = e as JsonObject;
            if (o == null || o.Count != 1)
            {
                output.Add(where + ": an expression is a number or an object with one operation");
                return;
            }
            string op = o.Keys[0];
            object a = o[op];
            if (op == "var" || op == "other")
            {
                if (!(a is string) || !state.ContainsKey((string)a)) output.Add(where + ": " + op + " " + Json.Repr(a) + " is not in state");
            }
            else if (op == "shared")
            {
                if (!(a is string) || !shared.ContainsKey((string)a)) output.Add(where + ": shared " + Json.Repr(a) + " is not in shared");
            }
            else if (op == "time" || op == "seat" || op == "round_share" || op == "round_winners")
            {
                if (!(a is bool) || !(bool)a) output.Add(where + ": " + op + " takes true");
            }
            else if (Arity.ContainsKey(op))
            {
                int lo = Arity[op][0], hi = Arity[op][1];
                var l = a as List<object>;
                if (l == null || l.Count < lo || (hi >= 0 && l.Count > hi))
                {
                    output.Add(where + ": " + op + " takes " + (lo == hi ? lo.ToString(CultureInfo.InvariantCulture) : lo + " or more") + " arguments");
                    return;
                }
                foreach (var x in l) CheckExpr(x, state, shared, where, output);
            }
            else output.Add(where + ": unknown operation " + Json.Repr(op));
        }

        static void CheckEffects(object effectsV, JsonObject state, JsonObject shared, string where, List<string> output)
        {
            var effects = effectsV as List<object>;
            if (effects == null)
            {
                output.Add(where + ": effects must be a list");
                return;
            }
            foreach (var fo in effects)
            {
                var f = fo as JsonObject;
                if (f == null)
                {
                    output.Add(where + ": an effect must be an object");
                    continue;
                }
                object tgt = f.Get("target", "self");
                if (!(tgt is string) || Array.IndexOf(new[] { "self", "other", "shared", "all_others" }, (string)tgt) < 0)
                {
                    output.Add(where + ": target " + Json.Repr(tgt) + " is not self, other, shared or all_others");
                    continue;
                }
                var names = (string)tgt == "shared" ? shared : state;
                object var = f.Get("var", null);
                if (!(var is string) || !names.ContainsKey((string)var))
                    output.Add(where + ": var " + Json.Repr(var) + " is not in " + ((string)tgt == "shared" ? "shared" : "state"));
                var ops = new List<string>();
                foreach (var k in new[] { "set", "add", "mul" }) if (f.ContainsKey(k)) ops.Add(k);
                if (ops.Count != 1)
                {
                    output.Add(where + ": an effect needs exactly one of set, add or mul");
                    continue;
                }
                CheckExpr(f[ops[0]], state, shared, where, output);
            }
        }

        static List<string> CheckNames(JsonObject spec)
        {
            var output = new List<string>();
            var state = spec.Get("state", null) as JsonObject ?? new JsonObject();
            var shared = spec.Get("shared", null) as JsonObject ?? new JsonObject();
            var all = new List<KeyValuePair<string, object>>();
            all.AddRange(state);
            all.AddRange(shared);
            foreach (var kv in all)
            {
                var d = kv.Value as JsonObject;
                if (d == null)
                {
                    output.Add("state " + Json.Repr(kv.Key) + " must be an object");
                    continue;
                }
                foreach (var k in new[] { "init", "min", "max" })
                    if (d.ContainsKey(k) && (d[k] is bool || !Json.IsNumber(d[k]))) output.Add("state " + Json.Repr(kv.Key) + ": " + k + " must be a number");
            }
            if (spec.ContainsKey("leader_var") && !(spec["leader_var"] is string && state.ContainsKey((string)spec["leader_var"])))
                output.Add("leader_var " + Json.Repr(spec["leader_var"]) + " is not in state");
            var options = spec.Get("options", null) as JsonObject;
            if (options != null)
                foreach (var kv in options)
                {
                    var o = kv.Value as JsonObject;
                    if (o == null)
                    {
                        output.Add("option " + Json.Repr(kv.Key) + " must be an object");
                        continue;
                    }
                    var req = o.Get("requires", new List<object>()) as List<object>;
                    if (req != null) foreach (var r in req) CheckExpr(r, state, shared, "option " + kv.Key + " requires", output);
                    CheckEffects(o.Get("effects", new List<object>()), state, shared, "option " + kv.Key, output);
                    if (o.ContainsKey("cooldown") && (!Json.IsInteger(o["cooldown"]) || Json.ToDouble(o["cooldown"]) < 0))
                        output.Add("option " + kv.Key + ": cooldown must be a whole number of ticks");
                }
            var opts = options ?? new JsonObject();
            var inter = spec.Get("interactions", null) as List<object>;
            if (inter != null)
                foreach (var ro in inter)
                {
                    var r = ro as JsonObject;
                    var w = r != null ? r.Get("when", null) as List<object> : null;
                    if (w == null || w.Count != 2 || !(w[0] is string) || !(w[1] is string) || !opts.ContainsKey((string)w[0]) || !opts.ContainsKey((string)w[1]))
                    {
                        output.Add("an interaction's when must name two options");
                        continue;
                    }
                    CheckEffects(r.Get("effects", new List<object>()), state, shared, "interaction " + w[0] + "/" + w[1], output);
                }
            var u = spec.Get("upkeep", new List<object>()) as List<object>;
            if (u != null && u.Count > 0 && u[0] is List<object>)
            {
                for (int i = 0; i < u.Count; i++) CheckEffects(u[i], state, shared, "upkeep phase " + (i + 1), output);
            }
            else CheckEffects(spec.Get("upkeep", new List<object>()), state, shared, "upkeep", output);
            CheckEffects(spec.Get("setup", new List<object>()), state, shared, "setup", output);
            CheckEffects(spec.Get("missed_turn", new List<object>()), state, shared, "missed_turn", output);
            CheckEffects(spec.Get("setup_shared", new List<object>()), state, shared, "setup_shared", output);
            var evs = spec.Get("events", null) as List<object>;
            if (evs != null)
                foreach (var eo in evs)
                {
                    var ev = eo as JsonObject;
                    if (ev == null || !(ev["id"] is string))
                    {
                        output.Add("an event needs an id");
                        continue;
                    }
                    string id = (string)ev["id"];
                    object c = ev.Get("chance", null);
                    if (c is bool || !Json.IsNumber(c) || Json.ToDouble(c) < 0 || Json.ToDouble(c) > 1)
                        output.Add("event " + id + ": chance must be 0 to 1");
                    object d = ev.Get("duration", 1L);
                    if (!Json.IsInteger(d) || Json.ToDouble(d) < 1)
                        output.Add("event " + id + ": duration must be a whole number of ticks, at least 1");
                    foreach (var k in new[] { "start", "end" })
                        CheckEffects(ev.Get(k, new List<object>()), state, shared, "event " + id + " " + k, output);
                }
            if (spec.ContainsKey("round") && spec["round"] != null)
            {
                var rnd = spec["round"] as JsonObject;
                if (rnd == null || !Json.IsInteger(rnd.Get("every", null)) || Json.ToDouble(rnd["every"]) < 1)
                    output.Add("round.every must be a whole number of ticks, at least 1");
                else
                {
                    CheckExpr(rnd.Get("rank", null), state, shared, "round rank", output);
                    CheckExpr(rnd.Get("eligible", 1L), state, shared, "round eligible", output);
                    foreach (var k in new[] { "award", "reset", "reset_shared" })
                        CheckEffects(rnd.Get(k, new List<object>()), state, shared, "round " + k, output);
                }
            }
            var obsL = spec.Get("observations", null) as List<object>;
            if (obsL != null)
                foreach (var oo in obsL)
                {
                    var o = oo as JsonObject;
                    if (o == null || !(o["feature"] is string))
                    {
                        output.Add("an observation needs a feature name");
                        continue;
                    }
                    CheckExpr(o.Get("expr", null), state, shared, "observation " + o["feature"], output);
                }
            var end = spec.Get("end", null) as JsonObject ?? new JsonObject();
            foreach (var k in new[] { "win_if", "lose_if" })
            {
                var l = end.Get(k, null) as List<object>;
                if (l != null) foreach (var c in l) CheckExpr(c, state, shared, "end " + k, output);
            }
            if (end.Get("score", null) != null) CheckExpr(end["score"], state, shared, "end score", output);
            return output;
        }
    }
}
