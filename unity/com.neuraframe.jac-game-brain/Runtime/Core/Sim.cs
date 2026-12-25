// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// The match runner: brains, fixed, random and explorer agents playing a starter, with replays (jac-game-replay/1)
// and training records (the trainer's match-log format). A port of python/jac_game_brain/sim.py.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>One seat's agent: a brain (model, profile, difficulty, seed, tags, fallback), a fixed option, a
    /// seeded random pick, or a seeded explorer (training data).</summary>
    public sealed class Agent
    {
        public string Kind = "brain";
        public JsonObject Model;
        public JsonObject Tags;
        public JsonObject Profile;
        public string Difficulty = "normal";
        public long Seed = 1;
        public string Fallback;
        public string Option;
        public double Switch = 0.25;
        public int Every = 1;

        public static Agent Bot(JsonObject model, string difficulty = "normal", long seed = 1, JsonObject profile = null,
            JsonObject tags = null, string fallback = null)
        {
            return new Agent { Kind = "brain", Model = model, Difficulty = difficulty, Seed = seed, Profile = profile, Tags = tags, Fallback = fallback };
        }

        public static Agent Fixed(string option) { return new Agent { Kind = "fixed", Option = option }; }
        public static Agent Random(long seed) { return new Agent { Kind = "random", Seed = seed }; }
        public static Agent Explorer(long seed, double switchChance = 0.25, int every = 1)
        {
            return new Agent { Kind = "explorer", Seed = seed, Switch = switchChance, Every = every };
        }

        /// <summary>An agent from its JSON form {kind, difficulty, seed, profile, option, switch, every, fallback};
        /// model and tags are supplied by the caller (they are not in the seat JSON).</summary>
        public static Agent FromJson(JsonObject j, JsonObject model = null, JsonObject tags = null)
        {
            var a = new Agent { Kind = j.GetString("kind") ?? "brain", Model = model, Tags = tags };
            if (j.ContainsKey("model") && j["model"] is JsonObject) a.Model = (JsonObject)j["model"];
            if (j.ContainsKey("tags") && j["tags"] is JsonObject) a.Tags = (JsonObject)j["tags"];
            a.Profile = j.Get("profile", null) as JsonObject;
            a.Difficulty = j.GetString("difficulty") ?? "normal";
            if (j.ContainsKey("seed")) a.Seed = (long)j.GetDouble("seed", 1);
            a.Fallback = j.GetString("fallback");
            a.Option = j.GetString("option");
            a.Switch = j.GetDouble("switch", 0.25);
            a.Every = (int)j.GetDouble("every", 1);
            return a;
        }

        /// <summary>A portable label of everything that shapes this agent's play, used for default match ids (the
        /// same text in every runtime, numbers as %.6f): a revised personality, model or setting gets a different id.</summary>
        public string Label()
        {
            switch (Kind)
            {
                case "brain":
                    return "b:" + Difficulty + ":" + Seed.ToString(CultureInfo.InvariantCulture) + ":" + (string.IsNullOrEmpty(Fallback) ? "-" : Fallback) +
                           ":" + ProfileSig(Profile) + ":" + ModelSig(Model);
                case "fixed": return "f:" + Option;
                case "random": return "r:" + Seed.ToString(CultureInfo.InvariantCulture);
                default:
                    return "e:" + Seed.ToString(CultureInfo.InvariantCulture) + ":" + Json.FormatFixed6(Switch) + ":" + Every.ToString(CultureInfo.InvariantCulture);
            }
        }

        static string Pairs(JsonObject d)
        {
            if (d == null) return "";
            var keys = new List<string>(d.Keys);
            keys.Sort(string.CompareOrdinal);
            var parts = new List<string>();
            foreach (var k in keys) parts.Add(k + "=" + Json.FormatFixed6(Json.ToDouble(d[k])));
            return string.Join(",", parts);
        }

        /// <summary>id/traits/prefer/avoid/timing/memory_mode, or "none" without a profile.</summary>
        public static string ProfileSig(JsonObject p)
        {
            if (p == null || p.Count == 0) return "none";
            object id = p.Get("id", "");
            object mm = p.Get("memory_mode", "auto");
            return Json.Describe(id) + "/" + Pairs(p.Get("traits", null) as JsonObject) + "/" + Pairs(p.Get("prefer", null) as JsonObject) + "/" +
                   Pairs(p.Get("avoid", null) as JsonObject) + "/" + Pairs(p.Get("timing", null) as JsonObject) + "/" + Json.Describe(mm);
        }

        /// <summary>&lt;options&gt;x&lt;features&gt;:&lt;sum of weights, option ids sorted, then weight order&gt;.</summary>
        public static string ModelSig(JsonObject m)
        {
            var opts = (JsonObject)m["options"];
            var ids = new List<string>(opts.Keys);
            ids.Sort(string.CompareOrdinal);
            double total = 0.0;
            foreach (var o in ids) foreach (var w in (List<object>)opts[o]) total += Json.ToDouble(w);
            return opts.Count.ToString(CultureInfo.InvariantCulture) + "x" + ((List<object>)m["features"]).Count.ToString(CultureInfo.InvariantCulture) +
                   ":" + Json.FormatFixed6(total);
        }
    }

    public static class Sim
    {
        public const string ReplayFormat = "jac-game-replay/1";

        public static string TeamName(int i) { return "seat" + i.ToString(CultureInfo.InvariantCulture); }

        public static string DefaultMatchId(string gameId, long seed, IList<IList<Agent>> seats)
        {
            var labels = new List<string>();
            foreach (var side in seats) foreach (var a in side) labels.Add(a.Label());
            return gameId + "-s" + seed.ToString(CultureInfo.InvariantCulture) + "-" +
                   Rng.SlotSeed(seed, string.Join("|", labels)).ToString(CultureInfo.InvariantCulture);
        }

        sealed class Runner
        {
            public string Kind;
            public Brain Brain;
            public string Option;
            public Rng Rng;
            public double Switch;
            public int Every;
            public string Cur;
        }

        sealed class PendingRow
        {
            public int Slot, I, K;
            public JsonObject Row;
        }

        static string Seat(int i, int k)
        {
            return i.ToString(CultureInfo.InvariantCulture) + ":" + k.ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>Plays one match. seats[i][k] is agent k of side i. record: keep every tick and receipt (the
        /// replay). logEvery: training rows every N turns per agent (0: no training record). Returns the record
        /// (jac-game-replay/1, with "training" when logEvery &gt; 0).</summary>
        public static JsonObject Play(JsonObject spec, long seed, IList<IList<Agent>> seats, bool record = false, int logEvery = 0,
            int maxTicks = 100000, string matchId = null, string pair = null)
        {
            int nSides = (int)spec.GetDouble("sides", 2);
            int aps = (int)spec.GetDouble("agents_per_side", 1);
            var optsSpec = spec.GetObject("options");
            var ids = new List<string>(optsSpec.Keys);
            ids.Sort(string.CompareOrdinal);
            var exclusive = new HashSet<string>(ids.Where(o => Json.Truthy(((JsonObject)optsSpec[o]).Get("exclusive", false))));
            var runners = new List<List<Runner>>();
            for (int i = 0; i < seats.Count; i++)
            {
                var row = new List<Runner>();
                for (int k = 0; k < seats[i].Count; k++)
                {
                    var a = seats[i][k];
                    if (a.Kind == "brain")
                    {
                        if (a.Model == null) throw new ArgumentException("seat " + Seat(i, k) + ": a brain needs a model");
                        foreach (var o in ((JsonObject)a.Model["options"]).Keys)
                            if (!ids.Contains(o))
                                throw new ArgumentException("seat " + Seat(i, k) + ": the model's option " + o + " is not an option of " + spec.GetString("id"));
                        var b = new Brain(a.Model, (object)a.Difficulty, a.Seed, null, null, a.Profile, a.Tags, a.Fallback, record);
                        row.Add(new Runner { Kind = "brain", Brain = b });
                    }
                    else if (a.Kind == "fixed") row.Add(new Runner { Kind = "fixed", Option = a.Option });
                    else if (a.Kind == "random") row.Add(new Runner { Kind = "random", Rng = new Rng(a.Seed) });
                    else row.Add(new Runner { Kind = "explorer", Rng = new Rng(a.Seed), Switch = a.Switch, Every = Math.Max(1, a.Every) });
                }
                runners.Add(row);
            }
            var m = new StarterMatch(spec, seed);
            int nSlots = nSides * aps;
            var ticks = new List<object>();
            var decisions = new List<object>();
            var rows = new List<JsonObject>[nSlots];
            var switches = new int[nSlots];
            var reversals = new int[nSlots];
            var usage = new Dictionary<string, int>[nSlots];
            var history = new List<string>[nSlots];
            for (int s = 0; s < nSlots; s++)
            {
                rows[s] = new List<JsonObject>();
                usage[s] = new Dictionary<string, int>();
                history[s] = new List<string>();
            }
            bool teamFeatures = Json.Truthy(spec.Get("team_features", false)) && aps > 1;
            var last = new string[nSlots];
            var turns = new int[nSlots];
            var fizzled = new int[nSlots];
            int n = 0;
            while (true)
            {
                if (n >= maxTicks) throw new InvalidOperationException("the match passed " + maxTicks + " ticks");
                var pending = new List<PendingRow>();
                var acting = m.Acting();
                var choices = new SortedDictionary<KeyValuePair<int, int>, string>(SeatComparer.Instance);
                var inputs = new JsonObject();
                foreach (int i in acting)
                {
                    var sideFeats = m.Observe(i);
                    var taken = new List<string>();
                    var nowRoles = new string[aps];
                    for (int k = 0; k < aps; k++)
                    {
                        var allowed = m.Allowed(i, k, taken);
                        int slot = i * aps + k;
                        var feats = new JsonObject(sideFeats);
                        if (teamFeatures)
                        {
                            foreach (var o in ids)
                            {
                                int c = 0;
                                for (int j = 0; j < aps; j++)
                                {
                                    if (j == k) continue;
                                    string role = j < k ? nowRoles[j] : last[i * aps + j];
                                    if (role == o) c++;
                                }
                                feats["mate_" + o] = (double)c;
                            }
                        }
                        if (record)
                        {
                            var inp = new JsonObject();
                            inp["features"] = new JsonObject(feats);
                            inp["allowed"] = new List<object>(allowed);
                            inputs[Seat(i, k)] = inp;
                        }
                        var r = runners[i][k];
                        string pick = null;
                        if (r.Kind == "brain")
                        {
                            var b = r.Brain;
                            double now = m.T;
                            Receipt rec = b.Current == null ? b.Open(feats, now, allowed) : b.Think(feats, now, allowed, true);
                            if (record && rec != null)
                            {
                                var unscored = new List<object>();
                                foreach (var o in allowed) if (!b.Ids.Contains(o)) unscored.Add(o);
                                var d = new JsonObject();
                                d["tick"] = (long)n;
                                d["t"] = now;
                                d["seat"] = Seat(i, k);
                                d["receipt"] = rec;
                                d["check"] = b.LastCheck;
                                d["features"] = new JsonObject(feats);
                                d["allowed"] = new List<object>(allowed);
                                d["unscored"] = unscored;
                                decisions.Add(d);
                            }
                            pick = b.Current != null && allowed.Contains(b.Current) ? b.Current : null;
                        }
                        else if (r.Kind == "fixed") pick = allowed.Contains(r.Option) ? r.Option : null;
                        else if (r.Kind == "random") pick = allowed.Count > 0 ? allowed[r.Rng.Randi(allowed.Count)] : null;
                        else
                        {
                            if (allowed.Count > 0)
                            {
                                bool keep = r.Cur != null && allowed.Contains(r.Cur);
                                if (!keep || (n % r.Every == 0 && r.Rng.Randf() < r.Switch)) r.Cur = allowed[r.Rng.Randi(allowed.Count)];
                                pick = r.Cur;
                            }
                        }
                        if (pick != null)
                        {
                            var h = history[slot];
                            if (h.Count == 0 || h[h.Count - 1] != pick)
                            {
                                if (h.Count > 0)
                                {
                                    switches[slot]++;
                                    if (h.Count >= 2 && h[h.Count - 2] == pick) reversals[slot]++;
                                }
                                h.Add(pick);
                            }
                            int u;
                            usage[slot].TryGetValue(pick, out u);
                            usage[slot][pick] = u + 1;
                            nowRoles[k] = pick;
                            if (exclusive.Contains(pick)) taken.Add(pick);
                            choices[new KeyValuePair<int, int>(i, k)] = pick;
                        }
                        if (logEvery > 0 && turns[slot] % logEvery == 0 && pick != null)
                        {
                            var x = new JsonObject(feats);
                            x["bias"] = 1.0;
                            var row = new JsonObject();
                            row["t"] = m.T;
                            row["option"] = pick;
                            row["x"] = x;
                            row["actor"] = (long)k;
                            pending.Add(new PendingRow { Slot = slot, I = i, K = k, Row = row });
                        }
                        turns[slot]++;
                    }
                    for (int k = 0; k < aps; k++)
                    {
                        string c;
                        last[i * aps + k] = choices.TryGetValue(new KeyValuePair<int, int>(i, k), out c) ? c : null;
                    }
                }
                double tChoice = m.T;
                int logBefore = m.Log.Count;
                bool done = m.Step(choices);
                var fizz = new List<object>();
                for (int e = logBefore; e < m.Log.Count; e++)
                {
                    var entry = m.Log[e] as JsonObject;
                    if (entry != null && entry.ContainsKey("fizzled")) fizz.Add(entry["fizzled"]);
                }
                foreach (var p in pending)
                    if (!fizz.Contains(Seat(p.I, p.K))) rows[p.Slot].Add(p.Row);
                foreach (string f in fizz)
                {
                    int a, b;
                    StarterMatch.TryParseSeat(f, out a, out b);
                    fizzled[a * aps + b]++;
                }
                if (record)
                {
                    var tk = new JsonObject();
                    tk["tick"] = (long)n;
                    tk["t"] = tChoice;
                    tk["inputs"] = inputs;
                    var ch = new JsonObject();
                    foreach (var kv in choices) ch[Seat(kv.Key.Key, kv.Key.Value)] = kv.Value;
                    tk["choices"] = ch;
                    tk["fizzled"] = fizz;
                    tk["state"] = m.StateCopy();
                    tk["shared"] = new JsonObject(m.Shared);
                    ticks.Add(tk);
                }
                n++;
                if (done) break;
            }
            var result = m.Result();
            var agents = new List<object>();
            for (int i = 0; i < nSides; i++)
                for (int k = 0; k < aps; k++)
                {
                    int slot = i * aps + k;
                    var a = new JsonObject();
                    a["seat"] = Seat(i, k);
                    a["switches"] = (long)switches[slot];
                    a["reversals"] = (long)reversals[slot];
                    var us = new JsonObject();
                    var keys = new List<string>(usage[slot].Keys);
                    keys.Sort(string.CompareOrdinal);
                    long total = 0;
                    foreach (var key in keys) { us[key] = (long)usage[slot][key]; total += usage[slot][key]; }
                    a["usage"] = us;
                    a["ticks_with_choice"] = total;
                    a["fizzled"] = (long)fizzled[slot];
                    agents.Add(a);
                }
            var output = new JsonObject();
            output["format"] = ReplayFormat;
            var game = new JsonObject();
            game["id"] = spec.GetString("id");
            game["name"] = spec.GetString("name") ?? "";
            output["game"] = game;
            output["seed"] = seed;
            output["sides"] = (long)nSides;
            output["agents_per_side"] = (long)aps;
            output["ticks_played"] = (long)n;
            output["result"] = result;
            output["agents"] = agents;
            output["log"] = m.Log;
            if (record)
            {
                output["ticks"] = ticks;
                output["decisions"] = decisions;
            }
            if (logEvery > 0)
            {
                var sides = new List<object>();
                for (int i = 0; i < nSides; i++)
                {
                    var teamRows = new List<JsonObject>();
                    var fixedOpts = new List<string>();
                    for (int k = 0; k < aps; k++)
                    {
                        if (runners[i][k].Kind == "fixed") fixedOpts.Add(runners[i][k].Option);
                        else teamRows.AddRange(rows[i * aps + k]);
                    }
                    teamRows = teamRows.Select((r, idx) => new { r, idx })
                        .OrderBy(x => Json.ToDouble(x.r["t"])).ThenBy(x => Json.ToDouble(x.r["actor"])).ThenBy(x => x.idx)
                        .Select(x => x.r).ToList();
                    var rowList = new List<object>();
                    foreach (var r in teamRows)
                    {
                        if (aps == 1)
                        {
                            var c = new JsonObject(r);
                            c.Remove("actor");
                            rowList.Add(c);
                        }
                        else rowList.Add(r);
                    }
                    var s = new JsonObject();
                    s["team"] = TeamName(i);
                    s["rows"] = rowList;
                    if (fixedOpts.Count == aps)
                    {
                        s["learn"] = false;
                        var distinct = new HashSet<string>(fixedOpts);
                        if (distinct.Count == 1) s["fixed"] = fixedOpts[0];
                        else
                        {
                            // different fixed options: no single fixed plan to report
                            var sorted = new List<string>(fixedOpts);
                            sorted.Sort(string.CompareOrdinal);
                            s["fixed_team"] = new List<object>(sorted);
                        }
                    }
                    sides.Add(s);
                }
                var training = new JsonObject();
                training["match"] = matchId ?? DefaultMatchId(spec.GetString("id"), seed, seats);
                training["winner"] = m.Winner.HasValue ? TeamName(m.Winner.Value) : null;
                training["length"] = Math.Max(m.T, spec.GetDouble("tick", 1.0));
                training["sides"] = sides;
                var tags = new JsonObject();
                tags["pair"] = pair ?? spec.GetString("id") + "-s" + seed.ToString(CultureInfo.InvariantCulture);
                training["tags"] = tags;
                output["training"] = training;
            }
            return output;
        }

        // only read-only tables: nothing to reset between play sessions (the core has no engine reference, so
        // Unity's static-cleanup attribute is not available here)
#pragma warning disable UAL0010, UAL0013
        sealed class SeatComparer : IComparer<KeyValuePair<int, int>>
        {
            public static readonly SeatComparer Instance = new SeatComparer();
            public int Compare(KeyValuePair<int, int> a, KeyValuePair<int, int> b)
            {
                int c = a.Key.CompareTo(b.Key);
                return c != 0 ? c : a.Value.CompareTo(b.Value);
            }
        }
    }
}
