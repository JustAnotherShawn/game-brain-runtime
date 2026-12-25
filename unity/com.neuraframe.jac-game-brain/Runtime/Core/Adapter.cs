// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// The tournament adapter (jac-game-adapter/1): the game plays a starter with its own rules and dice; Just Another
// Classifier sends only choices. One JSON object per line on the input and output streams.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;

namespace NeuraFrame.JacGameBrain
{
    public static class JacAdapter
    {
        public const string Protocol = "jac-game-adapter/1";

        /// <summary>The game description sent after hello: id, name, sides, agents per side, options, features,
        /// tick and length.</summary>
        public static JsonObject Describe(JsonObject spec)
        {
            var g = new JsonObject();
            g["type"] = "game";
            g["id"] = spec.GetString("id");
            g["name"] = spec.GetString("name") ?? spec.GetString("id");
            g["sides"] = (long)spec.GetDouble("sides", 2);
            g["agents_per_side"] = (long)spec.GetDouble("agents_per_side", 1);
            var ids = new List<string>(spec.GetObject("options").Keys);
            ids.Sort(string.CompareOrdinal);
            g["options"] = new List<object>(ids);
            g["features"] = new List<object>(FeatureNames(spec));
            g["tick"] = spec.GetDouble("tick", 1.0);
            g["length"] = spec.GetDouble("length", 60.0);
            // teammate rules the app applies inside a tick: options one agent per side may hold, and mate_ features
            var ex = new List<object>();
            foreach (var id in ids)
                if (Json.Truthy(((JsonObject)spec.GetObject("options")[id]).Get("exclusive", false))) ex.Add(id);
            g["exclusive"] = ex;
            g["team_features"] = TeamFeatures(spec);
            return g;
        }

        static bool TeamFeatures(JsonObject spec)
        {
            return Json.Truthy(spec.Get("team_features", false)) && spec.GetDouble("agents_per_side", 1) > 1;
        }

        /// <summary>The features every seat reports: the starter's observations, then mate_&lt;option&gt; counts
        /// (teammates on each option last tick) for team starters with team_features.</summary>
        public static List<string> FeatureNames(JsonObject spec)
        {
            var names = new List<string>();
            var obs = spec.GetList("observations");
            if (obs != null) foreach (var o in obs) names.Add(((JsonObject)o).GetString("feature"));
            if (TeamFeatures(spec))
            {
                var ids = new List<string>(spec.GetObject("options").Keys);
                ids.Sort(string.CompareOrdinal);
                foreach (var o in ids) names.Add("mate_" + o);
            }
            return names;
        }

        static string Seat(int i, int k)
        {
            return i.ToString(CultureInfo.InvariantCulture) + ":" + k.ToString(CultureInfo.InvariantCulture);
        }

        static JsonObject Observe(StarterMatch m, string[] last)
        {
            var o = new JsonObject();
            o["type"] = "observe";
            o["t"] = m.T;
            var acting = new List<object>();
            foreach (int i in m.Acting()) acting.Add((long)i);
            o["acting"] = acting;
            var seats = new JsonObject();
            bool team = TeamFeatures(m.Spec);
            for (int i = 0; i < m.N; i++)
            {
                var side = m.Observe(i);
                for (int k = 0; k < m.AgentsPerSide; k++)
                {
                    var feats = new JsonObject(side);
                    if (team)
                    {
                        foreach (var opt in m.OptionIds)
                        {
                            int c = 0;
                            for (int j = 0; j < m.AgentsPerSide; j++)
                                if (j != k && last[i * m.AgentsPerSide + j] == opt) c++;
                            feats["mate_" + opt] = (double)c;
                        }
                    }
                    var s = new JsonObject();
                    s["features"] = feats;
                    s["allowed"] = new List<object>(m.Allowed(i, k));
                    seats[Seat(i, k)] = s;
                }
            }
            o["seats"] = seats;
            return o;
        }

        static JsonObject End(StarterMatch m)
        {
            var r = m.Result();
            var o = new JsonObject();
            o["type"] = "end";
            o["t"] = m.T;
            o["winner"] = r["winner"];
            o["scores"] = r["scores"];
            o["log"] = m.Log;
            return o;
        }

        static void Send(TextWriter output, JsonObject v)
        {
            output.Write(Json.Write(v));
            output.Write('\n');
            output.Flush();
        }

        /// <summary>Plays one match over the protocol. Returns 0 when the match ended or the caller closed the
        /// input, 2 for a wrong protocol, 3 for input that is not JSON.</summary>
        public static int Serve(JsonObject spec, TextReader input, TextWriter output, Action<string> log = null)
        {
            Action<string> note = log ?? (s => { });
            try
            {
                string line = input.ReadLine();
                if (line == null) return 0;
                var hello = Json.ParseObject(line);
                if (hello.GetString("protocol") != Protocol)
                {
                    note("wrong protocol: " + line);
                    return 2;
                }
                Send(output, Describe(spec));
                line = input.ReadLine();
                if (line == null) return 0;
                var start = Json.ParseObject(line);
                long seed = Json.IsNumber(start["seed"]) ? (long)Json.ToDouble(start["seed"]) : 1;
                note("match seed " + seed);
                var m = new StarterMatch(spec, seed);
                var last = new string[m.N * m.AgentsPerSide];
                while (!m.Over)
                {
                    Send(output, Observe(m, last));
                    line = input.ReadLine();
                    if (line == null) return 0;
                    var act = Json.ParseObject(line);
                    var choices = new Dictionary<KeyValuePair<int, int>, string>();
                    var ch = act.GetObject("choices");
                    if (ch != null)
                        foreach (var kv in ch)
                        {
                            int i, k;
                            if (!StarterMatch.TryParseSeat(kv.Key, out i, out k) || i >= m.N || k >= m.AgentsPerSide)
                            {
                                var e = new JsonObject();
                                e["t"] = m.T;
                                e["refused"] = kv.Key;
                                e["option"] = kv.Value as string;
                                m.Log.Add(e);
                                continue;
                            }
                            choices[new KeyValuePair<int, int>(i, k)] = kv.Value as string;
                        }
                    var acting = m.Acting();
                    m.Step(choices);
                    for (int i = 0; i < m.N; i++)
                        for (int k = 0; k < m.AgentsPerSide; k++)
                        {
                            string c;
                            if (acting.Contains(i)) last[i * m.AgentsPerSide + k] = choices.TryGetValue(new KeyValuePair<int, int>(i, k), out c) ? c : null;
                        }
                }
                Send(output, End(m));
                note("match over: winner " + Json.Describe(m.Winner.HasValue ? (object)(long)m.Winner.Value : null) + " at t=" + Json.FormatDouble(m.T));
                return 0;
            }
            catch (JsonException e)
            {
                note("not JSON: " + e.Message);
                return 3;
            }
            catch (IOException e)
            {
                note("stream closed: " + e.Message);
                return 0;
            }
        }
    }
}
