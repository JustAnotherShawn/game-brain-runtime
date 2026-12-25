// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// Self-play: bots play a starter against each other and write a training log (JSONL) and replays.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;

namespace NeuraFrame.JacGameBrain
{
    public sealed class SelfPlayResult
    {
        public int Matches;
        public int[] Wins;
        public int Draws;
        public string TrainingLog;
        public string FirstReplay;
        public long TrainingRows;
    }

    public static class SelfPlay
    {
        /// <summary>Plays `matches` matches of a starter. Seat i is a bot with presets[i % presets.Length] (null or
        /// "none": no personality) and difficulty, its seed derived from the match. Writes every match's training
        /// record to &lt;outDir&gt;/&lt;game&gt;-selfplay.jsonl and the first match's replay to
        /// &lt;outDir&gt;/&lt;game&gt;-s&lt;seed&gt;.replay.json. explorerSeats: seats played by a seeded explorer instead
        /// (wider training data).</summary>
        public static SelfPlayResult Run(JsonObject spec, JsonObject model, JsonObject tags, int matches, long seed, string outDir,
            string[] presets = null, string difficulty = "normal", int logEvery = 2, ICollection<int> explorerSeats = null)
        {
            var problems = StarterMatch.CheckStarter(spec);
            if (problems.Count > 0) throw new JacModelException("unusable starter: " + string.Join("; ", problems), problems);
            presets = presets ?? new[] { "aggressor", "survivor" };
            int sides = (int)spec.GetDouble("sides", 2);
            int aps = (int)spec.GetDouble("agents_per_side", 1);
            string gid = spec.GetString("id");
            Directory.CreateDirectory(outDir);
            var res = new SelfPlayResult { Wins = new int[sides] };
            res.TrainingLog = Path.Combine(outDir, gid + "-selfplay.jsonl");
            for (int mi = 0; mi < matches; mi++)
            {
                long ms = seed + mi;
                var seats = new List<IList<Agent>>();
                for (int i = 0; i < sides; i++)
                {
                    var side = new List<Agent>();
                    for (int k = 0; k < aps; k++)
                    {
                        long s = Rng.SlotSeed(ms, "seat" + i.ToString(CultureInfo.InvariantCulture) + ":" + k.ToString(CultureInfo.InvariantCulture));
                        if (explorerSeats != null && explorerSeats.Contains(i)) side.Add(Agent.Explorer(s, 0.25, 3));
                        else
                        {
                            string p = presets[i % presets.Length];
                            var prof = string.IsNullOrEmpty(p) || p == "none" ? null : Personality.Preset(p);
                            side.Add(Agent.Bot(model, difficulty, s, prof, tags));
                        }
                    }
                    seats.Add(side);
                }
                var rec = Sim.Play(spec, ms, seats, mi == 0, logEvery);
                JacMatchLog.AppendTraining(res.TrainingLog, (JsonObject)rec["training"]);
                foreach (var sv in ((JsonObject)rec["training"]).GetList("sides")) res.TrainingRows += ((JsonObject)sv).GetList("rows").Count;
                object w = ((JsonObject)rec["result"])["winner"];
                if (w == null) res.Draws++;
                else res.Wins[(int)Json.ToDouble(w)]++;
                if (mi == 0)
                {
                    res.FirstReplay = Path.Combine(outDir, gid + "-s" + ms.ToString(CultureInfo.InvariantCulture) + ".replay.json");
                    JacReplay.Write(res.FirstReplay, rec);
                }
                res.Matches++;
            }
            return res;
        }
    }
}
