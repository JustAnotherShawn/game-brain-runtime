// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// The parity runner: replays the five reference fixtures (tests/fixtures) and compares every value. Numbers match
// within 1e-9 (absolute or relative), objects by key set and values, strings, booleans and nulls exactly.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace NeuraFrame.JacGameBrain
{
    public sealed class ParityResult
    {
        public string Fixture;
        public long Checked;
        public long Failed;
        public double Seconds;
        public readonly List<string> Failures = new List<string>();

        public string Line
        {
            get
            {
                return "PARITY " + Fixture + ": " + Checked.ToString(CultureInfo.InvariantCulture) + " checked, " +
                       Failed.ToString(CultureInfo.InvariantCulture) + " failed";
            }
        }
    }

    public static class Parity
    {
        public const double Tolerance = 1e-9;
        public static readonly string[] Fixtures = { "parity", "profiles", "rosters", "starters", "sims" };

        static bool NumEq(double a, double b, double tol)
        {
            if (double.IsNaN(a) || double.IsNaN(b)) return double.IsNaN(a) && double.IsNaN(b);
            if (a == b) return true;
            double d = Math.Abs(a - b);
            return d <= tol || d <= tol * Math.Max(Math.Abs(a), Math.Abs(b));
        }

        /// <summary>Deep equality with the fixture rules (tol 0: exact numbers).</summary>
        public static bool Equal(object a, object b, double tol)
        {
            var c = new Checker(tol, 0);
            c.Compare(a, b, "");
            return c.Failed == 0;
        }

        sealed class Checker
        {
            readonly double tol;
            readonly int keep;
            public long Checked, Failed;
            public readonly List<string> Failures = new List<string>();

            public Checker(double tol, int keep)
            {
                this.tol = tol;
                this.keep = keep;
            }

            public void Fail(string path, string what)
            {
                Failed++;
                if (Failures.Count < keep) Failures.Add(path + ": " + what);
            }

            public void Ok(bool cond, string path, string what)
            {
                Checked++;
                if (!cond) Fail(path, what);
            }

            static string Show(object v)
            {
                string s = v == null ? "null" : Json.Write(v);
                return s.Length > 160 ? s.Substring(0, 160) + "..." : s;
            }

            /// <summary>expected (fixture) against actual (this runtime).</summary>
            public void Compare(object want, object got, string path)
            {
                if (want is JsonObject && got is JsonObject)
                {
                    var w = (JsonObject)want;
                    var g = (JsonObject)got;
                    bool sameKeys = w.Count == g.Count;
                    if (sameKeys) foreach (var k in w.Keys) if (!g.ContainsKey(k)) { sameKeys = false; break; }
                    if (!sameKeys)
                    {
                        Checked++;
                        var missing = new List<string>();
                        var extra = new List<string>();
                        foreach (var k in w.Keys) if (!g.ContainsKey(k)) missing.Add(k);
                        foreach (var k in g.Keys) if (!w.ContainsKey(k)) extra.Add(k);
                        Fail(path, "keys differ (missing: " + string.Join(",", missing) + "; extra: " + string.Join(",", extra) + ")");
                    }
                    foreach (var kv in w)
                        if (g.ContainsKey(kv.Key)) Compare(kv.Value, g[kv.Key], path + "." + kv.Key);
                    return;
                }
                if (want is List<object> && got is List<object>)
                {
                    var w = (List<object>)want;
                    var g = (List<object>)got;
                    if (w.Count != g.Count)
                    {
                        Checked++;
                        Fail(path, "length " + g.Count + ", want " + w.Count);
                    }
                    int n = Math.Min(w.Count, g.Count);
                    for (int i = 0; i < n; i++) Compare(w[i], g[i], path + "[" + i + "]");
                    return;
                }
                bool wn = Json.IsNumber(want) && !(want is bool), gn = Json.IsNumber(got) && !(got is bool);
                if (wn && gn)
                {
                    Ok(NumEq(Json.ToDouble(want), Json.ToDouble(got), tol), path, Show(got) + ", want " + Show(want));
                    return;
                }
                if (want == null || got == null)
                {
                    Ok(want == null && got == null, path, Show(got) + ", want " + Show(want));
                    return;
                }
                if (want is string && got is string)
                {
                    Ok((string)want == (string)got, path, Show(got) + ", want " + Show(want));
                    return;
                }
                if (want is bool && got is bool)
                {
                    Ok((bool)want == (bool)got, path, Show(got) + ", want " + Show(want));
                    return;
                }
                Ok(false, path, "type differs: " + Show(got) + ", want " + Show(want));
            }
        }

        /// <summary>Runs all five fixtures found in dir. Each result's Line is "PARITY &lt;fixture&gt;: n checked,
        /// f failed".</summary>
        public static List<ParityResult> RunAll(string dir, Action<string> progress = null, int keepFailures = 25)
        {
            var output = new List<ParityResult>();
            foreach (var f in Fixtures)
            {
                var r = Run(f, dir, keepFailures);
                output.Add(r);
                if (progress != null) progress(r.Line);
            }
            return output;
        }

        public static ParityResult Run(string fixture, string dir, int keepFailures = 25)
        {
            var res = new ParityResult { Fixture = fixture };
            var c = new Checker(Tolerance, keepFailures);
            var sw = Stopwatch.StartNew();
            try
            {
                string path = Path.Combine(dir, fixture + ".json");
                var d = Json.ParseObject(File.ReadAllText(path, Encoding.UTF8));
                switch (fixture)
                {
                    case "parity": RunBrainV1(d, c); break;
                    case "profiles": RunProfiles(d, c); break;
                    case "rosters": RunRosters(d, c); break;
                    case "starters": RunStarters(d, c); break;
                    case "sims": RunSims(d, c); break;
                    default: throw new ArgumentException("unknown fixture " + fixture);
                }
            }
            catch (Exception e)
            {
                c.Checked++;
                c.Fail(fixture, "stopped: " + e.GetType().Name + ": " + e.Message);
            }
            res.Checked = c.Checked;
            res.Failed = c.Failed;
            res.Failures.AddRange(c.Failures);
            res.Seconds = sw.Elapsed.TotalSeconds;
            return res;
        }

        static JsonObject ToJson(Dictionary<string, double> d)
        {
            var o = new JsonObject();
            foreach (var kv in d) o[kv.Key] = kv.Value;
            return o;
        }

        static List<string> Strings(object v)
        {
            var l = v as List<object>;
            if (l == null) return null;
            var s = new List<string>();
            foreach (var x in l) s.Add(x as string);
            return s;
        }

        // -- brain v1 ---------------------------------------------------------------------------------------------

        static void RunBrainV1(JsonObject d, Checker c)
        {
            var rngSpec = d.GetObject("rng");
            var r = new Rng((long)rngSpec.GetDouble("seed", 0));
            var first = rngSpec.GetList("first");
            for (int i = 0; i < first.Count; i++) c.Compare(first[i], r.Next(), "rng[" + i + "]");
            var cases = d.GetList("cases");
            for (int k = 0; k < cases.Count; k++) RunV1Case(d.GetObject("model"), (JsonObject)cases[k], "case " + k, c);
            RunV1Case(d.GetObject("model"), d.GetObject("advantage_case"), "advantage", c);
        }

        static void RunV1Case(JsonObject defaultModel, JsonObject cs, string name, Checker c)
        {
            var model = cs.GetObject("model") ?? defaultModel;
            var memJ = cs.Get("memory", null) as JsonObject;
            var b = new Brain(model, cs["style"], (long)cs.GetDouble("seed", 1), memJ != null && memJ.Count > 0 ? new Memory(memJ) : null,
                null, null, null, null, false);
            var steps = cs.GetList("steps");
            var expect = cs.GetList("expect");
            for (int i = 0; i < steps.Count; i++)
            {
                var st = (JsonObject)steps[i];
                var allowed = Strings(st.Get("allowed", null));
                var al = allowed == null ? null : new HashSet<string>(allowed);
                var e = (JsonObject)expect[i];
                c.Compare(e["scores"], ToJson(b.Score(st["x"], al)), name + " step " + i + " scores");
                var rec = b.Think(st["x"], st.GetDouble("t", 0), allowed, Json.Truthy(st.Get("can_switch", true)));
                c.Compare(e["receipt"], rec, name + " step " + i + " receipt");
            }
            var fs = cs.GetObject("final_state");
            c.Compare(fs["current"], b.Current, name + " final current");
            c.Compare(fs["rng"], b.Rng.S, name + " final rng");
            c.Compare(fs["story_len"], (long)b.Story.Count, name + " story length");
            c.Compare(fs["last_text"], b.Story.Count > 0 ? b.Story[b.Story.Count - 1].Text : null, name + " last text");
        }

        // -- personality and brain v2 -----------------------------------------------------------------------------

        static readonly string[] Keep = { "t", "kind", "option", "from", "fallback", "retained", "why", "best_raw", "profile", "difficulty", "text" };

        static JsonObject SlimV2(Receipt r)
        {
            if (r == null) return null;
            var o = new JsonObject();
            foreach (var k in Keep) if (r.ContainsKey(k)) o[k] = r[k];
            o["raw"] = r.Get("raw", new JsonObject());
            o["utility"] = r.Get("utility", new JsonObject());
            var alts = new List<object>();
            var al = r.GetList("alternatives");
            if (al != null) foreach (var a in al) alts.Add(((JsonObject)a)["option"]);
            o["alternatives"] = alts;
            return o;
        }

        static void RunProfiles(JsonObject d, Checker c)
        {
            var model = d.GetObject("model");
            var tags = d.GetObject("tags");
            var counters = d.GetList("counters");
            var cases = d.GetList("cases");
            for (int k = 0; k < cases.Count; k++)
            {
                var cs = (JsonObject)cases[k];
                string name = "case " + k + " (" + cs.GetString("preset") + "/" + cs.GetString("difficulty") + ")";
                var memJ = cs.Get("memory", null) as JsonObject;
                var b = new Brain(model, (object)cs.GetString("difficulty"), (long)cs.GetDouble("seed", 1),
                    memJ != null && memJ.Count > 0 ? new Memory(memJ) : null, counters, cs.GetObject("profile"), tags, cs.GetString("fallback"), true);
                c.Compare(cs["style"], b.Style, name + " style");
                var steps = cs.GetList("steps");
                var expect = cs.GetList("expect");
                for (int i = 0; i < steps.Count; i++)
                {
                    var st = (JsonObject)steps[i];
                    var rec = b.Think(st["x"], st.GetDouble("t", 0), Strings(st.Get("allowed", null)), Json.Truthy(st.Get("can_switch", true)));
                    var e = (JsonObject)expect[i];
                    c.Compare(e["receipt"], SlimV2(rec), name + " step " + i + " receipt");
                    c.Compare(e["check"], b.LastCheck, name + " step " + i + " check");
                }
                var fin = cs.GetObject("final");
                c.Compare(fin["current"], b.Current, name + " final current");
                c.Compare(fin["rng"], b.Rng.S, name + " final rng");
                c.Compare(fin["trace_len"], (long)b.Trace.Count, name + " trace length");
            }
        }

        // -- rosters and the General ------------------------------------------------------------------------------

        static Dictionary<string, JsonObject> Dict(JsonObject o)
        {
            var d = new Dictionary<string, JsonObject>();
            if (o != null) foreach (var kv in o) d[kv.Key] = kv.Value as JsonObject;
            return d;
        }

        /// <summary>The roster fixture's slim view of one step (see tests/make_roster_fixture.py slim).</summary>
        public static JsonObject SlimRoster(JsonObject output)
        {
            var o = new JsonObject();
            o["t"] = output["t"];
            o["skipped"] = output["skipped"];
            var od = new List<object>();
            foreach (var x in (List<object>)output["overdue"]) od.Add(((JsonObject)x)["slot"]);
            o["overdue"] = od;
            var gr = new List<object>();
            foreach (var x in (List<object>)output["grants"])
            {
                var g = (JsonObject)x;
                gr.Add(Json.List(g["slot"], g["resource"], g["amount"]));
            }
            o["grants"] = gr;
            var rf = new List<object>();
            foreach (var x in (List<object>)output["refused"])
            {
                var g = (JsonObject)x;
                rf.Add(Json.List(g.Get("slot", null), g.Get("resource", null), g["reason"]));
            }
            o["refused"] = rf;
            var ds = new List<object>();
            foreach (var x in (List<object>)output["decisions"])
            {
                var e = (JsonObject)x;
                var rec = e["receipt"] as JsonObject;
                var chk = e["check"] as JsonObject;
                var dir = e["directive"] as JsonObject;
                var s = new JsonObject();
                s["slot"] = e["slot"];
                s["current"] = e["current"];
                s["forced"] = e["forced"];
                s["kind"] = rec != null ? rec["kind"] : null;
                object why = rec != null ? rec.Get("why", null) : null;
                if (!Json.Truthy(why)) why = chk != null ? chk.Get("why", null) : null;
                s["why"] = why;
                if (dir == null) s["directive"] = null;
                else
                {
                    object dv = dir.Get("directive", null);
                    s["directive"] = Json.Truthy(dv) ? dv : "expired:" + Json.Describe(dir.Get("expired", null));
                }
                s["adjust"] = rec != null ? rec.Get("adjust", null) : null;
                s["utility"] = rec != null ? rec.Get("utility", null) : null;
                ds.Add(s);
            }
            o["decisions"] = ds;
            return o;
        }

        static void RunRosters(JsonObject d, Checker c)
        {
            var roster = d.GetObject("roster");
            var models = Dict(d.GetObject("models"));
            var profiles = Dict(d.GetObject("profiles"));
            var steps = d.GetList("steps");
            var expect = d.GetList("expect");
            int saveAt = (int)d.GetDouble("save_at", 99);
            foreach (var iv in d.GetList("invalid"))
            {
                var inv = (JsonObject)iv;
                c.Compare(inv["problems"], new List<object>(Team.CheckRoster(inv["roster"])), "invalid roster");
            }
            var team = new Team(roster, models, profiles);
            JsonObject mySave = null;
            for (int k = 0; k < steps.Count; k++)
            {
                var st = (JsonObject)steps[k];
                var output = team.Step(st.GetDouble("t", 0), st.GetObject("obs"), st.GetList("requests"));
                c.Compare(expect[k], Json.Parse(Json.Write(SlimRoster(output))), "step " + k);
                if (k == saveAt)
                {
                    mySave = (JsonObject)Json.Parse(Json.Write(team.State()));
                    c.Compare(d["save"], mySave, "save at step " + k);
                }
            }
            // the same roster with its slots registered in reverse decides identically
            var rev = (JsonObject)Json.Clone(roster);
            ((List<object>)rev["slots"]).Reverse();
            var teamRev = new Team(rev, models, profiles);
            for (int k = 0; k < steps.Count; k++)
            {
                var st = (JsonObject)steps[k];
                var output = teamRev.Step(st.GetDouble("t", 0), st.GetObject("obs"), st.GetList("requests"));
                c.Compare(expect[k], Json.Parse(Json.Write(SlimRoster(output))), "reversed step " + k);
            }
            // resume from the reference save (and from this runtime's own save) in a fresh team
            foreach (var pair in new[] { new KeyValuePair<string, JsonObject>("reference", d.GetObject("save")), new KeyValuePair<string, JsonObject>("own", mySave) })
            {
                if (pair.Value == null) continue;
                var fresh = new Team(roster, models, profiles);
                fresh.Restore((JsonObject)Json.Clone(pair.Value));
                for (int k = saveAt + 1; k < steps.Count; k++)
                {
                    var st = (JsonObject)steps[k];
                    var output = fresh.Step(st.GetDouble("t", 0), st.GetObject("obs"), st.GetList("requests"));
                    c.Compare(expect[k], Json.Parse(Json.Write(SlimRoster(output))), "resume (" + pair.Key + " save) step " + k);
                }
            }
            // a save never enters a different team
            var rr = d.GetObject("restore_refused");
            string got = null;
            try
            {
                var other = new Team(rr.GetObject("roster"), models, profiles);
                other.Restore((JsonObject)Json.Clone(d.GetObject("save")));
            }
            catch (ArgumentException e) { got = e.Message; }
            c.Compare(rr["problem"], got, "restore refused");
            // every malformed save is refused with the reference's words and leaves the team exactly as it was
            var bads = d.GetList("restore_bad");
            if (bads != null)
            {
                foreach (var bv in bads)
                {
                    var bad = (JsonObject)bv;
                    string name = "restore_bad " + bad.GetString("name");
                    var save = (JsonObject)Json.Clone(d.GetObject("save"));
                    var path = bad.GetList("path");
                    object node = save;
                    for (int i = 0; i < path.Count - 1; i++) node = ((JsonObject)node)[(string)path[i]];
                    string leaf = (string)path[path.Count - 1];
                    if (Json.Truthy(bad.Get("remove", false))) ((JsonObject)node).Remove(leaf);
                    else ((JsonObject)node)[leaf] = Json.Clone(bad.Get("value", null));
                    var fresh = new Team(roster, models, profiles);
                    string before = Json.Write(fresh.State());
                    string why = null;
                    try { fresh.Restore(save); }
                    catch (ArgumentException e) { why = e.Message; }
                    c.Compare(bad["problem"], why, name);
                    c.Ok(Json.Write(fresh.State()) == before, name, "a refused save changed the team");
                }
            }
            // absent or null current, due_since and memory stay valid (the budget is always written: 0 means no limit)
            string firstSlot = null;
            foreach (var kv in d.GetObject("save").GetObject("slots")) { firstSlot = kv.Key; break; }
            foreach (var pathOk in new[] { new[] { "slots", firstSlot, "brain", "current" }, new[] { "slots", firstSlot, "due_since" }, new[] { "slots", firstSlot, "memory" } })
            {
                foreach (bool remove in new[] { true, false })
                {
                    var save = (JsonObject)Json.Clone(d.GetObject("save"));
                    object node = save;
                    for (int i = 0; i < pathOk.Length - 1; i++) node = ((JsonObject)node)[pathOk[i]];
                    if (remove) ((JsonObject)node).Remove(pathOk[pathOk.Length - 1]);
                    else ((JsonObject)node)[pathOk[pathOk.Length - 1]] = null;
                    var fresh = new Team(roster, models, profiles);
                    c.Compare(null, fresh.RestoreProblem(save), "restore with " + string.Join(".", pathOk) + (remove ? " absent" : " null"));
                }
            }
            // one exact amount rule: whole_units and the counted amount for every listed amount (counted compared exactly)
            var amounts = d.GetList("amounts");
            if (amounts != null)
                foreach (var av in amounts)
                {
                    var a = (JsonObject)av;
                    double v = Json.ToDouble(a["amount"]);
                    string nm = "amount " + Json.Write(a["amount"]);
                    c.Ok(Team.WholeUnits(v) == Json.Truthy(a["whole"]), nm, "whole_units is " + Team.WholeUnits(v) + ", want " + Json.Write(a["whole"]));
                    double cnt = Team.Counted(v);
                    c.Ok(cnt == Json.ToDouble(a["counted"]), nm, "counted is " + Json.FormatDouble(cnt) + ", want " + Json.Write(a["counted"]));
                }
            // a bad budget given at creation is refused with the reference's words, and no team is made
            var bb = d.GetList("budget_bad");
            if (bb != null)
                foreach (var bv in bb)
                {
                    var e = (JsonObject)bv;
                    string refusal = null;
                    try { new Team(roster, models, profiles, null, null, null, Json.ToDouble(e["budget"])); }
                    catch (JacModelException ex) { refusal = ex.Message; }
                    c.Compare(e["problem"], refusal, "budget_bad " + Json.Write(e["budget"]));
                }
            {
                string refusalAtLimit = null;
                Team tl = null;
                try { tl = new Team(roster, models, profiles, null, null, null, (double)Team.Limit); }
                catch (JacModelException ex) { refusalAtLimit = ex.Message; }
                c.Compare(null, refusalAtLimit, "budget 1000000000 is accepted");
                if (tl != null) c.Compare(Team.Limit, tl.State()["budget"], "budget 1000000000 is written");
            }
            // a team created with an explicit budget of 0 has no limit and writes 0
            var bz = d.GetObject("budget_zero");
            if (bz != null)
            {
                var tz = new Team(roster, models, profiles, null, null, null, 0L);
                var st0 = (JsonObject)steps[0];
                var oz = tz.Step(st0.GetDouble("t", 0), st0.GetObject("obs"), st0.GetList("requests"));
                c.Compare(bz["decisions"], (long)oz.GetList("decisions").Count, "budget_zero decisions");
                c.Compare(bz["overdue"], (long)oz.GetList("overdue").Count, "budget_zero overdue");
                c.Compare(bz["state_budget"], tz.State()["budget"], "budget_zero state budget");
            }
            // a saved budget of 0 restores as no limit, and the restored team writes 0 again
            {
                var save0 = (JsonObject)Json.Clone(d.GetObject("save"));
                save0["budget"] = 0L;
                var t0 = new Team(roster, models, profiles);
                string why0 = null;
                try { t0.Restore(save0); }
                catch (ArgumentException e) { why0 = e.Message; }
                c.Compare(null, why0, "restore with budget 0");
                c.Ok(t0.Budget == null, "restore with budget 0", "the budget did not become no limit");
                c.Compare(0L, t0.State()["budget"], "state() after restoring budget 0");
                var dueAll = t0.Step(((JsonObject)steps[saveAt + 1]).GetDouble("t", 0), ((JsonObject)steps[saveAt + 1]).GetObject("obs"), null);
                c.Compare(0L, (long)dueAll.GetList("overdue").Count, "no slot overdue with no limit after restoring budget 0");
                c.Compare(4L, (long)Json.ToDouble(team.State()["budget"]), "state() writes the roster's budget");
            }
            // scheduling at a due time that is a sum of fractions: every 0.1 s, the fourth step at 0.3 is due (0.1 + 0.2)
            var fine = (JsonObject)Json.Clone(roster);
            fine.Remove("budget");
            foreach (var sv in fine.GetList("slots")) ((JsonObject)sv)["every"] = 0.1;
            var tf = new Team(fine, models, profiles);
            var obs0 = ((JsonObject)steps[0]).GetObject("obs");
            int nSlots = fine.GetList("slots").Count;
            foreach (double at in new[] { 0.0, 0.1, 0.2, 0.3 })
            {
                var output = tf.Step(at, obs0, null);
                if (at == 0.3) c.Compare((long)nSlots, (long)output.GetList("decisions").Count, "every slot decides at 0.3 (due 0.1 + 0.2)");
            }
        }

        // -- starter interpreter ----------------------------------------------------------------------------------

        static void RunStarters(JsonObject d, Checker c)
        {
            foreach (var gv in d.GetList("games"))
            {
                var g = (JsonObject)gv;
                var spec = g.GetObject("spec");
                string gid = spec.GetString("id");
                c.Compare(new List<object>(), new List<object>(StarterMatch.CheckStarter(spec)), gid + " check");
                foreach (var mv in g.GetList("matches"))
                {
                    var mj = (JsonObject)mv;
                    long seed = (long)mj.GetDouble("seed", 0);
                    string name = gid + " seed " + seed;
                    var m = new StarterMatch(spec, seed);
                    var ticks = mj.GetList("ticks");
                    var opts = spec.GetObject("options");
                    int ti = 0;
                    for (; ti < ticks.Count; ti++)
                    {
                        if (m.Over)
                        {
                            c.Ok(false, name, "ended after " + ti + " ticks, want " + ticks.Count);
                            break;
                        }
                        var tk = (JsonObject)ticks[ti];
                        var chJ = tk.GetObject("choices");
                        var choices = new Dictionary<KeyValuePair<int, int>, string>();
                        foreach (var kv in chJ)
                        {
                            int i, k;
                            StarterMatch.TryParseSeat(kv.Key, out i, out k);
                            choices[new KeyValuePair<int, int>(i, k)] = kv.Value as string;
                        }
                        var allowedLog = new JsonObject();
                        foreach (int i in m.Acting())
                        {
                            var taken = new List<string>();
                            for (int k = 0; k < m.AgentsPerSide; k++)
                            {
                                var a = m.Allowed(i, k, taken);
                                allowedLog[i + ":" + k] = new List<object>(a);
                                if (a.Count == 0) continue;
                                string o;
                                if (choices.TryGetValue(new KeyValuePair<int, int>(i, k), out o) && o != null && a.Contains(o) &&
                                    Json.Truthy(((JsonObject)opts[o]).Get("exclusive", false)))
                                    taken.Add(o);
                            }
                        }
                        c.Compare(tk["allowed"], allowedLog, name + " tick " + ti + " allowed");
                        var obs = new JsonObject();
                        for (int i = 0; i < m.N; i++) obs[i.ToString(CultureInfo.InvariantCulture)] = m.Observe(i);
                        c.Compare(tk["obs"], obs, name + " tick " + ti + " obs");
                        m.Step(choices);
                        c.Compare(tk["t"], m.T, name + " tick " + ti + " t");
                        c.Compare(tk["state"], m.StateCopy(), name + " tick " + ti + " state");
                        c.Compare(tk["shared"], new JsonObject(m.Shared), name + " tick " + ti + " shared");
                    }
                    c.Ok(m.Over, name, "not over after " + ticks.Count + " ticks");
                    c.Compare(mj["result"], m.Result(), name + " result");
                    c.Compare(mj["log"], m.Log, name + " log");
                }
            }
        }

        // -- match runner -----------------------------------------------------------------------------------------

        static void RunSims(JsonObject d, Checker c)
        {
            foreach (var gv in d.GetList("games"))
            {
                var g = (JsonObject)gv;
                var spec = g.GetObject("spec");
                var model = g.GetObject("model");
                var tags = g.GetObject("tags");
                var matches = g.GetList("matches");
                for (int mi = 0; mi < matches.Count; mi++)
                {
                    var mj = (JsonObject)matches[mi];
                    var seats = new List<IList<Agent>>();
                    foreach (var sv in mj.GetList("seats"))
                    {
                        var side = new List<Agent>();
                        foreach (var av in (List<object>)sv) side.Add(Agent.FromJson((JsonObject)av, model, tags));
                        seats.Add(side);
                    }
                    long seed = (long)mj.GetDouble("seed", 0);
                    var rec = Sim.Play(spec, seed, seats, true, 2);
                    // compare as written and read back, so receipts shared by reference compare as plain JSON
                    c.Compare(mj["record"], Json.Parse(Json.Write(rec)), g.GetString("id") + " match " + mi);
                }
            }
        }

        /// <summary>Writes the PARITY lines to a file (one per line) and returns 0 when nothing failed, else 1.</summary>
        public static int WriteReport(List<ParityResult> results, string outFile, string header = null)
        {
            var sb = new StringBuilder();
            if (header != null) sb.Append(header).Append('\n');
            long failed = 0;
            foreach (var r in results)
            {
                sb.Append(r.Line).Append('\n');
                failed += r.Failed;
            }
            foreach (var r in results)
                foreach (var f in r.Failures) sb.Append("FAIL ").Append(r.Fixture).Append(' ').Append(f).Append('\n');
            sb.Append(failed == 0 ? "PARITY ALL PASSED" : "PARITY FAILED").Append('\n');
            JacFiles.WriteText(outFile, sb.ToString());
            return failed == 0 ? 0 : 1;
        }
    }
}
