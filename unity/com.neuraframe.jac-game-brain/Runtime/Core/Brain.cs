// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// A faithful port of python/jac_game_brain/brain.py: the same math and the same random numbers, so one model makes
// the same decisions in every runtime. The parity fixtures prove it.
using System;
using System.Collections.Generic;
using System.Globalization;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>A decision's receipt. It is a JsonObject (t, kind, option, score, text, and in personality mode why,
    /// raw, utility, adjust, best_raw, alternatives, profile, difficulty), with typed accessors.</summary>
    public sealed class Receipt : JsonObject
    {
        public Receipt() { }
        public Receipt(JsonObject other) : base(other) { }

        /// <summary>open, counter, switch, forced or no_option.</summary>
        public string Kind { get { return GetString("kind"); } }
        /// <summary>The option chosen (null for no_option).</summary>
        public string Option { get { return GetString("option"); } }
        /// <summary>A sentence a player can read.</summary>
        public string Text { get { return GetString("text"); } }
        public double T { get { return GetDouble("t", 0); } }
        /// <summary>The model's chance of winning with the option (null for no_option).</summary>
        public double? Score { get { object v = this["score"]; return v == null ? (double?)null : Json.ToDouble(v); } }
        /// <summary>Personality mode: why it chose (best_utility, variety, wildcard, counter, forced, better_utility,
        /// no_legal_option).</summary>
        public string Why { get { return GetString("why"); } }
    }

    public sealed class Brain
    {
        public const string Format = "jac-game-brain/1";
        public const double PaceBase = 1200.0;
        public const int StoryMax = 64;
        /// <summary>Times are compared with this tolerance (one billionth of a second), in every runtime, so a due
        /// time that is a sum of fractions (0.1 + 0.2) does not slip one step past the moment it was meant for.</summary>
        public const double TimeEps = 1e-9;

        public static JsonObject StyleOf(string name)
        {
            var s = new JsonObject();
            switch (name)
            {
                case "easy":
                    s["rethink_every"] = 0.0; s["commit"] = 0.0; s["margin"] = 0.05; s["opening"] = "variety"; s["fair_floor"] = 0.3;
                    s["wildcard"] = 0.5; s["reach"] = 0.45; s["temperature"] = 0.10; s["memory"] = false;
                    return s;
                case "normal":
                    s["rethink_every"] = 40.0; s["commit"] = 150.0; s["margin"] = 0.05; s["opening"] = "best"; s["fair_floor"] = 0.3;
                    s["wildcard"] = 0.3; s["reach"] = 0.3; s["temperature"] = 0.06; s["memory"] = false;
                    return s;
                case "hard":
                    s["rethink_every"] = 20.0; s["commit"] = 90.0; s["margin"] = 0.03; s["opening"] = "best"; s["fair_floor"] = 0.3;
                    s["wildcard"] = 0.15; s["reach"] = 0.25; s["temperature"] = 0.04; s["memory"] = true;
                    return s;
            }
            return null;
        }

        public readonly JsonObject Model;
        public readonly List<string> Features;
        public readonly List<string> Ids;
        public readonly JsonObject Labels;
        public readonly JsonObject Profile;
        public readonly string Difficulty;
        public readonly JsonObject Tags;
        public readonly JsonObject Style;
        public string Fallback;
        public readonly List<Receipt> Trace;
        public JsonObject LastCheck;
        public readonly Rng Rng;
        public Memory Memory;
        public List<object> Counters;
        public string Current;
        public double LastSwitch = -1e9;
        public double NextThink;
        public List<Receipt> Story = new List<Receipt>();

        readonly Dictionary<string, Personality.Lean> adjust;
        Dictionary<string, double> extra;
        Dictionary<string, JsonObject> extraParts;
        readonly Dictionary<string, double[]> weights = new Dictionary<string, double[]>();
        readonly double[] valueWeights;
        readonly bool advantage;
        readonly Dictionary<string, double> prior = new Dictionary<string, double>();
        readonly Dictionary<string, double> offset = new Dictionary<string, double>();

        /// <summary>A brain with a difficulty preset (easy, normal, hard) or, with a profile, that difficulty plus a
        /// personality. tags: {option: {aggression, risk}} (default: the model's). fallback: the game's safe action
        /// when nothing is allowed. trace: keep every receipt (the story keeps the last 64).</summary>
        public Brain(JsonObject model, string difficulty = "normal", long seed = 1, Memory memory = null, List<object> counters = null,
            JsonObject profile = null, JsonObject tags = null, string fallback = null, bool trace = false)
            : this(model, (object)difficulty, seed, memory, counters, profile, tags, fallback, trace) { }

        /// <summary>A brain with a custom style table (jac-game-brain/1 style dict). No personality.</summary>
        public Brain(JsonObject model, JsonObject style, long seed = 1, Memory memory = null, List<object> counters = null,
            JsonObject tags = null, string fallback = null, bool trace = false)
            : this(model, (object)style, seed, memory, counters, null, tags, fallback, trace) { }

        /// <summary>style: a difficulty name (string) or a style table (JsonObject).</summary>
        public Brain(JsonObject model, object style, long seed, Memory memory, List<object> counters, JsonObject profile,
            JsonObject tags, string fallback, bool trace)
        {
            var problems = JacModel.Check(model);
            if (problems.Count > 0) throw new JacModelException("unusable model: " + string.Join("; ", problems), problems);
            Model = model;
            Features = new List<string>();
            foreach (var f in (List<object>)model["features"]) Features.Add((string)f);
            var opts = (JsonObject)model["options"];
            Ids = new List<string>(opts.Keys);
            Ids.Sort(string.CompareOrdinal);
            Labels = model.Get("labels", null) as JsonObject ?? new JsonObject();
            if (profile != null)
            {
                var pp = Personality.CheckProfile(profile, new HashSet<string>(opts.Keys));
                if (pp.Count > 0) throw new JacModelException("unusable profile: " + string.Join("; ", pp), pp);
                if (!(style is string)) throw new ArgumentException("with a profile, style is the difficulty: easy, normal or hard");
            }
            var b = StyleOf("normal");
            var styleName = style as string;
            if (styleName != null)
            {
                var preset = StyleOf(styleName);
                if (preset == null) throw new ArgumentException("unknown style " + Json.Repr(styleName) + ": use easy, normal, hard or a style dict");
                foreach (var kv in preset) b[kv.Key] = kv.Value;
                double pace = model.ContainsKey("pace") ? Json.ToDouble(model["pace"]) : PaceBase;
                double scale = Clamp(pace / PaceBase, 0.02, 4.0);
                b["rethink_every"] = Json.ToDouble(b["rethink_every"]) * scale;
                b["commit"] = Json.ToDouble(b["commit"]) * scale;
            }
            else if (style is JsonObject)
            {
                foreach (var kv in (JsonObject)style) b[kv.Key] = kv.Value;
            }
            else throw new ArgumentException("style must be easy, normal, hard or a style dict");
            Profile = profile;
            Difficulty = styleName ?? "custom";
            Tags = tags ?? (model.Get("tags", null) as JsonObject) ?? new JsonObject();
            if (profile != null)
            {
                b = Personality.ApplyProfile(b, profile, (bool)StyleOf(styleName)["memory"]);
                adjust = Personality.Adjustments(profile, Tags, Ids);
            }
            Style = b;
            Fallback = fallback;
            Trace = trace ? new List<Receipt>() : null;
            Rng = new Rng(seed);
            Memory = memory;
            Counters = counters ?? (model.Get("counters", null) as List<object>) ?? new List<object>();
            NextThink = 0.0;

            foreach (var oid in Ids)
            {
                var w = (List<object>)opts[oid];
                var arr = new double[w.Count];
                for (int i = 0; i < w.Count; i++) arr[i] = Json.ToDouble(w[i]);
                weights[oid] = arr;
            }
            advantage = model.Get("kind", "win") as string == "advantage";
            var vw = model.Get("value", null) as List<object>;
            valueWeights = new double[vw == null ? 0 : vw.Count];
            for (int i = 0; i < valueWeights.Length; i++) valueWeights[i] = Json.ToDouble(vw[i]);
            var pr = model.Get("prior", null) as JsonObject;
            if (pr != null) foreach (var kv in pr) prior[kv.Key] = Json.ToDouble(kv.Value);
            var of = model.Get("offset", null) as JsonObject;
            if (of != null) foreach (var kv in of) offset[kv.Key] = Json.ToDouble(kv.Value);
        }

        /// <summary>True when a personality profile is in use (brain v2 path, receipts with explanations).</summary>
        public bool HasPersonality { get { return adjust != null; } }

        public string Label(string oid)
        {
            if (oid == null) return "None";
            object v = Labels[oid];
            return v is string ? (string)v : oid;
        }

        static double Clamp(double v, double lo, double hi) { return v < lo ? lo : v > hi ? hi : v; }

        static double Sigmoid(double z)
        {
            if (z >= 0) return 1.0 / (1.0 + Math.Exp(-z));
            double e = Math.Exp(z);
            return e / (1.0 + e);
        }

        static int Pct(double v) { return (int)(100.0 * v); }

        static string P(int v) { return v.ToString(CultureInfo.InvariantCulture); }

        double St(string k) { return Json.ToDouble(Style[k]); }

        // -- scoring ----------------------------------------------------------------------------------------------

        /// <summary>Feature values in model order. A dictionary is read by name (missing names count as 0, "bias" as
        /// 1); a list is taken as already in model order.</summary>
        public double[] Vector(object features)
        {
            var output = new double[Features.Count];
            if (features is double[] || features is IList<double> || features is List<object>)
            {
                int count = features is double[] ? ((double[])features).Length
                    : features is IList<double> ? ((IList<double>)features).Count : ((List<object>)features).Count;
                if (count != Features.Count)
                    throw new ArgumentException("features: " + count + " values for " + Features.Count + " names");
                for (int i = 0; i < Features.Count; i++)
                {
                    object v = features is double[] ? ((double[])features)[i]
                        : features is IList<double> ? ((IList<double>)features)[i] : ((List<object>)features)[i];
                    output[i] = Finite(Features[i], v);
                }
                return output;
            }
            var jo = features as JsonObject;
            var dd = features as IDictionary<string, double>;
            if (jo == null && dd == null && features != null)
                throw new ArgumentException("features must be a dictionary of name to number or a list in model order");
            for (int i = 0; i < Features.Count; i++)
            {
                string n = Features[i];
                object v;
                if (jo != null) v = jo.ContainsKey(n) ? jo[n] : (n == "bias" ? 1.0 : 0.0);
                else if (dd != null) { double x; v = dd.TryGetValue(n, out x) ? x : (n == "bias" ? 1.0 : 0.0); }
                else v = n == "bias" ? 1.0 : 0.0;
                output[i] = Finite(n, v);
            }
            return output;
        }

        static double Finite(string name, object v)
        {
            if (!JacModel.Finite(v)) throw new ArgumentException("feature " + name + " is not a finite number (check for a division by zero)");
            return Json.ToDouble(v);
        }

        static double Dot(double[] w, double[] x)
        {
            double z = 0.0;
            int n = Math.Min(w.Length, x.Length);
            for (int i = 0; i < n; i++) z += w[i] * x[i];
            return z;
        }

        /// <summary>Chance of winning from here for every allowed option, {id: 0.01..0.99}, in id order.</summary>
        public Dictionary<string, double> Score(object features, ICollection<string> allowed = null)
        {
            var x = Vector(features);
            double bas = advantage ? Sigmoid(Dot(valueWeights, x)) : 0.0;
            var output = new Dictionary<string, double>();
            foreach (var oid in Ids)
            {
                if (allowed != null && !allowed.Contains(oid)) continue;
                double z = Dot(weights[oid], x);
                double sc = advantage ? Clamp(bas + z, 0.01, 0.99) : Sigmoid(z);
                double pv;
                if (prior.TryGetValue(oid, out pv))
                {
                    double off;
                    if (!offset.TryGetValue(oid, out off)) off = 0.0;
                    sc = Clamp(sc - off + pv, 0.01, 0.99);
                }
                output[oid] = sc;
            }
            return output;
        }

        static ICollection<string> AsSet(IEnumerable<string> allowed)
        {
            if (allowed == null) return null;
            return allowed as HashSet<string> ?? new HashSet<string>(allowed);
        }

        // -- decisions --------------------------------------------------------------------------------------------

        /// <summary>The opening choice. Returns its receipt; the option is receipt.Option.</summary>
        public Receipt Open(object features, double now = 0.0, IEnumerable<string> allowed = null)
        {
            var al = AsSet(allowed);
            if (adjust != null) return OpenP(features, now, al);
            LastCheck = null;
            var scores = Score(features, al);
            var ids = Ids.FindAll(scores.ContainsKey);
            if (ids.Count == 0) throw new InvalidOperationException("no options allowed");
            string pick = PickOpening(scores, ids);
            var rec = NewRec(now, "open", pick, scores[pick]);
            rec["text"] = "opens with " + Label(pick) + " (rates its chances at " + P(Pct(scores[pick])) + "%)";
            var counter = MemoryCounter(ids, false);
            if (counter != null && scores[counter[0]] >= scores[pick] - 0.08)
            {
                pick = counter[0];
                rec = NewRec(now, "counter", pick, scores[pick]);
                rec["note"] = counter[1];
                rec["text"] = "opens with " + Label(pick) + ": you " + counter[1];
            }
            Current = pick;
            LastSwitch = now;
            NextThink = now + St("rethink_every");
            Keep(rec);
            return rec;
        }

        static Receipt NewRec(double now, string kind, string option, double score)
        {
            var r = new Receipt();
            r["t"] = now;
            r["kind"] = kind;
            r["option"] = option;
            r["score"] = score;
            return r;
        }

        /// <summary>Call often (every frame is fine); it re-reads only every rethink_every seconds. Returns a receipt
        /// when it changes option, else null. Pass canSwitch false while a change would be wasteful.</summary>
        public Receipt Think(object features, double now, IEnumerable<string> allowed = null, bool canSwitch = true)
        {
            var al = AsSet(allowed);
            if (adjust != null) return ThinkP(features, now, al, canSwitch);
            LastCheck = null;
            if (Current == null) return Open(features, now, al);
            if (al != null && !al.Contains(Current)) return Forced(features, now, al);
            if (St("rethink_every") <= 0.0 || now + TimeEps < NextThink) return null;
            var scores = Score(features, al);
            NextThink = now + St("rethink_every");
            double cur;
            if (!scores.TryGetValue(Current, out cur)) cur = 0.0;
            string best = Current;
            double bs = cur;
            foreach (var oid in Ids)
            {
                double v;
                if (scores.TryGetValue(oid, out v) && v > bs) { best = oid; bs = v; }
            }
            if (best != Current && bs - cur >= St("margin") && canSwitch && now - LastSwitch + TimeEps >= St("commit"))
            {
                var rec = NewRec(now, "switch", best, bs);
                rec["from"] = Current;
                rec["from_score"] = cur;
                rec["text"] = "changes to " + Label(best) + " (rates it " + P(Pct(bs)) + "% against " + P(Pct(cur)) + "% for " + Label(Current) + ")";
                Current = best;
                LastSwitch = now;
                Keep(rec);
                return rec;
            }
            if (best != Current && bs - cur >= St("margin") && canSwitch) LookAtUnlock(); // only the commitment held it
            return null;
        }

        /// <summary>A better plan was held only by the commitment: look again when the commitment ends, if that is
        /// before the next scheduled look. Otherwise a bot polled more often could find the plan locked just before the
        /// unlock, schedule its next look a whole interval later and decide after a bot polled less often.</summary>
        void LookAtUnlock()
        {
            NextThink = Math.Min(NextThink, LastSwitch + St("commit"));
        }

        Receipt Forced(object features, double now, ICollection<string> allowed)
        {
            var scores = Score(features, allowed);
            string best = null;
            foreach (var oid in Ids)
                if (scores.ContainsKey(oid) && (best == null || scores[oid] > scores[best])) best = oid;
            if (best == null) return null;
            var rec = NewRec(now, "forced", best, scores[best]);
            rec["from"] = Current;
            rec["text"] = "changes to " + Label(best) + ": " + Label(Current) + " is not available now (rates " + Label(best) + " at " + P(Pct(scores[best])) + "%)";
            Current = best;
            LastSwitch = now;
            NextThink = now + St("rethink_every");
            Keep(rec);
            return rec;
        }

        string PickOpening(Dictionary<string, double> scores, List<string> ids)
        {
            double best = double.NegativeInfinity;
            foreach (var i in ids) if (scores[i] > best) best = scores[i];
            if (Style["opening"] as string == "variety")
            {
                var fair = ids.FindAll(i => scores[i] >= St("fair_floor"));
                if (fair.Count > 0) return fair[Rng.Randi(fair.Count)];
            }
            if (Rng.Randf() < St("wildcard"))
            {
                double reach = St("reach");
                var pool = ids.FindAll(i => scores[i] >= best - reach);
                if (pool.Count > 0) return pool[Rng.Randi(pool.Count)];
            }
            return Sample(scores, ids, St("temperature"));
        }

        string Sample(Dictionary<string, double> scores, List<string> ids, double temp)
        {
            double best = double.NegativeInfinity;
            foreach (var i in ids) if (scores[i] > best) best = scores[i];
            var ws = new double[ids.Count];
            double total = 0;
            double t = Math.Max(temp, 1e-4);
            for (int k = 0; k < ids.Count; k++) ws[k] = Math.Exp((scores[ids[k]] - best) / t);
            for (int k = 0; k < ids.Count; k++) total += ws[k];
            double r = Rng.Randf() * total;
            for (int k = 0; k < ids.Count; k++)
            {
                r -= ws[k];
                if (r <= 0.0) return ids[k];
            }
            return ids[ids.Count - 1];
        }

        string[] MemoryCounter(List<string> ids, bool personality)
        {
            if (!(Style["memory"] is bool && (bool)Style["memory"]) || Memory == null || Memory.Matches < 2 || Counters.Count == 0)
                return null;
            double gate = personality ? 0.35 * (1.5 - TraitValue("counter_strength")) : 0.35;
            if (Rng.Randf() < gate) return null;
            foreach (var ro in Counters)
            {
                var rule = ro as JsonObject;
                if (rule == null) continue;
                double above = rule.ContainsKey("above") ? Json.ToDouble(rule["above"]) : 0.5;
                if (Memory.Trait(rule.GetString("trait")) > above)
                {
                    var opts = new List<string>();
                    var lst = rule.GetList("options");
                    if (lst != null) foreach (var o in lst) if (o is string && ids.Contains((string)o)) opts.Add((string)o);
                    if (opts.Count > 0)
                    {
                        string pick = opts[Rng.Randi(opts.Count)];
                        object note = rule.Get("note", "played this way before");
                        return new[] { pick, note as string ?? Json.Describe(note) };
                    }
                }
            }
            return null;
        }

        void Keep(Receipt rec)
        {
            if (Trace != null) Trace.Add(rec);
            Story.Add(rec);
            if (Story.Count > StoryMax) Story.RemoveAt(0);
        }

        // -- personality mode -------------------------------------------------------------------------------------

        double TraitValue(string name) { return Personality.TraitsOf(Profile)[name]; }

        /// <summary>The personality's ranking: raw chance plus its lean (and any directive).</summary>
        public Dictionary<string, double> Utility(Dictionary<string, double> scores)
        {
            var u = new Dictionary<string, double>();
            foreach (var kv in scores)
            {
                if (extra == null) u[kv.Key] = kv.Value + adjust[kv.Key].Total;
                else
                {
                    double e;
                    if (!extra.TryGetValue(kv.Key, out e)) e = 0.0;
                    u[kv.Key] = kv.Value + adjust[kv.Key].Total + e;
                }
            }
            return u;
        }

        /// <summary>A lean from outside the personality, such as a commander's directive; null clears it.</summary>
        public void SetExtra(Dictionary<string, double> leans, Dictionary<string, JsonObject> parts = null)
        {
            extra = leans;
            extraParts = parts;
        }

        static JsonObject Map(Dictionary<string, double> d, List<string> order)
        {
            var o = new JsonObject();
            foreach (var k in order) { double v; if (d.TryGetValue(k, out v)) o[k] = v; }
            return o;
        }

        Receipt Explain(Receipt rec, Dictionary<string, double> scores, Dictionary<string, double> util, string why)
        {
            rec["why"] = why;
            rec["raw"] = Map(scores, Ids);
            rec["utility"] = Map(util, Ids);
            var adj = new JsonObject();
            foreach (var o in Ids)
            {
                if (!scores.ContainsKey(o)) continue;
                var parts = new JsonObject(adjust[o].Parts);
                JsonObject ep;
                if (extraParts != null && extraParts.Count > 0 && extraParts.TryGetValue(o, out ep) && ep != null && ep.Count > 0)
                    foreach (var kv in ep) parts[kv.Key] = kv.Value;
                if (parts.Count > 0) adj[o] = parts;
            }
            rec["adjust"] = adj;
            string bestRaw = null;
            foreach (var o in Ids)
                if (scores.ContainsKey(o) && (bestRaw == null || scores[o] > scores[bestRaw])) bestRaw = o;
            rec["best_raw"] = bestRaw;
            string chosen = rec.GetString("option");
            var ranked = Ids.FindAll(o => util.ContainsKey(o) && o != chosen);
            ranked.Sort((a, b) =>
            {
                int c = util[b].CompareTo(util[a]);
                return c != 0 ? c : string.CompareOrdinal(a, b);
            });
            var alts = new List<object>();
            for (int k = 0; k < ranked.Count && k < 3; k++)
            {
                var a = new JsonObject();
                a["option"] = ranked[k];
                a["raw"] = scores[ranked[k]];
                a["utility"] = util[ranked[k]];
                alts.Add(a);
            }
            rec["alternatives"] = alts;
            rec["profile"] = Profile.Get("id", null);
            rec["difficulty"] = Difficulty;
            return rec;
        }

        static JsonObject Check(double now, string kind, string why)
        {
            var c = new JsonObject();
            c["t"] = now;
            c["kind"] = kind;
            c["why"] = why;
            return c;
        }

        Receipt NoOption(double now, Dictionary<string, double> scores)
        {
            var rec = new Receipt();
            rec["t"] = now;
            rec["kind"] = "no_option";
            rec["option"] = null;
            rec["fallback"] = Fallback;
            rec["retained"] = Current;
            rec["score"] = null;
            string text = Fallback != null ? "nothing is allowed: the game uses its safe action " + Label(Fallback) : "nothing is allowed: waits for the game";
            if (Current != null) text += "; keeps " + Label(Current) + " for when options return";
            rec["text"] = text;
            Explain(rec, scores, new Dictionary<string, double>(), "no_legal_option");
            LastCheck = Check(now, "no_option", "no_legal_option");
            Keep(rec);
            return rec;
        }

        Receipt OpenP(object features, double now, ICollection<string> allowed)
        {
            var scores = Score(features, allowed);
            var ids = Ids.FindAll(scores.ContainsKey);
            if (ids.Count == 0) return NoOption(now, scores);
            var util = Utility(scores);
            string why = "best_utility";
            string pick = null;
            if (Style["opening"] as string == "variety")
            {
                var fair = ids.FindAll(i => scores[i] >= St("fair_floor"));
                if (fair.Count > 0)
                {
                    pick = Weighted(fair, util, 0.08);
                    why = "variety";
                }
            }
            if (pick == null)
            {
                double best = double.NegativeInfinity;
                foreach (var i in ids) if (util[i] > best) best = util[i];
                if (Rng.Randf() < St("wildcard"))
                {
                    double reach = St("reach");
                    var pool = ids.FindAll(i => util[i] >= best - reach);
                    pick = pool[Rng.Randi(pool.Count)];
                    why = "wildcard";
                }
                else pick = Sample(util, ids, St("temperature"));
            }
            var rec = NewRec(now, "open", pick, scores[pick]);
            rec["text"] = "opens with " + Label(pick) + " (rates its chances at " + P(Pct(scores[pick])) + "%)";
            var counter = MemoryCounter(ids, true);
            double window = 0.08 * (0.5 + TraitValue("counter_strength"));
            if (counter != null && util[counter[0]] >= util[pick] - window)
            {
                pick = counter[0];
                rec = NewRec(now, "counter", pick, scores[pick]);
                rec["note"] = counter[1];
                rec["text"] = "opens with " + Label(pick) + ": you " + counter[1];
                why = "counter";
            }
            Explain(rec, scores, util, why);
            Current = pick;
            LastSwitch = now;
            NextThink = now + St("rethink_every");
            LastCheck = Check(now, rec.Kind, why);
            Keep(rec);
            return rec;
        }

        Receipt ThinkP(object features, double now, ICollection<string> allowed, bool canSwitch)
        {
            if (Current == null) return OpenP(features, now, allowed);
            if (allowed != null && !allowed.Contains(Current))
            {
                var sc = Score(features, allowed);
                if (sc.Count == 0) return NoOption(now, sc);
                var ut = Utility(sc);
                string bestF = null;
                foreach (var oid in Ids)
                    if (ut.ContainsKey(oid) && (bestF == null || ut[oid] > ut[bestF])) bestF = oid;
                var recF = NewRec(now, "forced", bestF, sc[bestF]);
                recF["from"] = Current;
                recF["text"] = "changes to " + Label(bestF) + ": " + Label(Current) + " is not available now (rates " + Label(bestF) + " at " + P(Pct(sc[bestF])) + "%)";
                Explain(recF, sc, ut, "forced");
                Current = bestF;
                LastSwitch = now;
                NextThink = now + St("rethink_every");
                LastCheck = Check(now, "forced", "forced");
                Keep(recF);
                return recF;
            }
            if (St("rethink_every") <= 0.0)
            {
                LastCheck = Check(now, "hold", "never_rethinks");
                return null;
            }
            if (now + TimeEps < NextThink)
            {
                LastCheck = Check(now, "hold", "waiting");
                LastCheck["next_think"] = NextThink;
                return null;
            }
            var scores = Score(features, allowed);
            NextThink = now + St("rethink_every");
            var util = Utility(scores);
            double cur;
            if (!util.TryGetValue(Current, out cur)) cur = 0.0;
            string best = Current;
            double bu = cur;
            foreach (var oid in Ids)
            {
                double v;
                if (util.TryGetValue(oid, out v) && v > bu) { best = oid; bu = v; }
            }
            string why;
            if (best == Current) why = "current_is_best";
            else if (bu - cur < St("margin")) why = "margin_not_met";
            else if (!canSwitch) why = "game_blocked_switch";
            else if (now - LastSwitch + TimeEps < St("commit")) why = "commitment_lock";
            else why = null;
            if (why == null)
            {
                var rec = NewRec(now, "switch", best, scores[best]);
                rec["from"] = Current;
                rec["from_score"] = scores[Current];
                rec["text"] = "changes to " + Label(best) + " (rates it " + P(Pct(scores[best])) + "% against " + P(Pct(scores[Current])) + "% for " + Label(Current) + ")";
                Explain(rec, scores, util, "better_utility");
                Current = best;
                LastSwitch = now;
                LastCheck = Check(now, "switch", "better_utility");
                Keep(rec);
                return rec;
            }
            if (why == "commitment_lock") LookAtUnlock();
            LastCheck = Check(now, "hold", why);
            LastCheck["best"] = best;
            LastCheck["gap"] = bu - cur;
            LastCheck["commit_until"] = LastSwitch + St("commit");
            return null;
        }

        string Weighted(List<string> ids, Dictionary<string, double> util, double temp)
        {
            double best = double.NegativeInfinity;
            foreach (var i in ids) if (util[i] > best) best = util[i];
            var ws = new double[ids.Count];
            double total = 0;
            for (int k = 0; k < ids.Count; k++) ws[k] = Math.Exp((util[ids[k]] - best) / temp);
            for (int k = 0; k < ids.Count; k++) total += ws[k];
            double r = Rng.Randf() * total;
            for (int k = 0; k < ids.Count; k++)
            {
                r -= ws[k];
                if (r <= 0.0) return ids[k];
            }
            return ids[ids.Count - 1];
        }

        // -- saving a match in progress ---------------------------------------------------------------------------

        /// <summary>The brain's state mid-match: current option, clocks, generator and story.</summary>
        public JsonObject State()
        {
            var o = new JsonObject();
            o["current"] = Current;
            o["last_switch"] = LastSwitch;
            o["next_think"] = NextThink;
            o["rng"] = Rng.S;
            var story = new List<object>();
            foreach (var r in Story) story.Add(new Receipt(r));
            o["story"] = story;
            return o;
        }

        /// <summary>Restores State(). A save naming an option this model lacks opens afresh at the next think.</summary>
        public void Restore(JsonObject d)
        {
            string cur = d.GetString("current");
            Current = cur != null && Ids.Contains(cur) ? cur : null;
            LastSwitch = d.GetDouble("last_switch", -1e9);
            NextThink = d.GetDouble("next_think", 0.0);
            if (Json.IsNumber(d["rng"])) Rng.S = (long)Json.ToDouble(d["rng"]);
            var story = new List<Receipt>();
            var lst = d.GetList("story");
            if (lst != null) foreach (var r in lst) if (r is JsonObject) story.Add(new Receipt((JsonObject)r));
            if (story.Count > StoryMax) story.RemoveRange(0, story.Count - StoryMax);
            Story = story;
        }
    }
}
