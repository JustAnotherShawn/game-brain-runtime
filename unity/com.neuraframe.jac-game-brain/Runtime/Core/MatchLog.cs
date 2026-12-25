// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// Match logs in the trainer's format (one JSON line per match) and replays (jac-game-replay/1).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>Writes match logs the Games screen of Just Another Classifier and its trainer read: one JSON line
    /// per match. Every team is listed even if it records no rows, so the winner is always one of them.</summary>
    /// <example>
    /// var log = new JacMatchLog("match-17", new[] { "red", "blue" });
    /// log.Row("red", matchTime, brain.Current, features);   // whenever a side decides
    /// log.AppendTo(path, "red", matchLength);              // winner null for a draw
    /// </example>
    public sealed class JacMatchLog
    {
        static readonly Regex OptionId = new Regex("^[A-Za-z0-9_]+$");

        public readonly string MatchId;
        readonly List<string> teams = new List<string>();
        readonly Dictionary<string, List<JsonObject>> rows = new Dictionary<string, List<JsonObject>>();
        readonly Dictionary<string, string> fixedOption = new Dictionary<string, string>();
        readonly Dictionary<string, JsonObject> sideTags = new Dictionary<string, JsonObject>();
        public readonly JsonObject MatchTags = new JsonObject();
        public readonly JsonObject Labels = new JsonObject();

        public JacMatchLog(string matchId, IEnumerable<string> teamNames)
        {
            MatchId = matchId;
            foreach (var t in teamNames)
            {
                teams.Add(t);
                rows[t] = new List<JsonObject>();
            }
        }

        /// <summary>A match id unique per game, seed and seats: &lt;game&gt;-s&lt;seed&gt;-&lt;hash of the labels&gt;.</summary>
        public static string UniqueId(string gameId, long seed, IEnumerable<string> labels)
        {
            return gameId + "-s" + seed.ToString(CultureInfo.InvariantCulture) + "-" +
                   Rng.SlotSeed(seed, string.Join("|", labels)).ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>One decision: the option this side plays from now on and the features it could see. Returns
        /// the reason it was refused (nothing is logged), or null when it was recorded. In a team of more than one
        /// agent, pass actor (the agent's index within the side, from 0) so the trainer can tell teammates apart.</summary>
        public string Row(string team, double t, string option, IDictionary<string, double> features, int actor = -1)
        {
            List<JsonObject> list;
            if (team == null || !rows.TryGetValue(team, out list)) return "unknown team " + team;
            if (option == null || !OptionId.IsMatch(option)) return "option " + option + ": use letters, digits and _";
            if (double.IsNaN(t) || double.IsInfinity(t) || t < 0 || (list.Count > 0 && t < Json.ToDouble(list[list.Count - 1]["t"])))
                return "row time must be a number of seconds, not before the side's last row";
            var x = new JsonObject();
            foreach (var kv in features)
            {
                if (double.IsNaN(kv.Value) || double.IsInfinity(kv.Value)) return "feature " + kv.Key + " is not a finite number";
                x[kv.Key] = kv.Value;
            }
            var row = new JsonObject();
            row["t"] = t;
            row["option"] = option;
            row["x"] = x;
            if (actor >= 0) row["actor"] = (long)actor;
            list.Add(row);
            return null;
        }

        /// <summary>Labels a side for the balance report, e.g. {"start": "north"}. Values are non-empty text or
        /// whole numbers below 1e15.</summary>
        public string SetTags(string team, IDictionary<string, object> tags)
        {
            if (team == null || !rows.ContainsKey(team)) return "unknown team " + team;
            var clean = new JsonObject();
            foreach (var kv in tags)
            {
                string v = TagText(kv.Value);
                if (v == "") return "tag " + kv.Key + " needs a non-empty text or number value";
                clean[kv.Key] = v;
            }
            sideTags[team] = clean;
            return null;
        }

        public static string TagText(object v)
        {
            var s = v as string;
            if (s != null) return s.Trim().Length == 0 ? "" : s;
            if (v is long || v is int)
            {
                long l = Convert.ToInt64(v, CultureInfo.InvariantCulture);
                return l > -1000000000000000L && l < 1000000000000000L ? l.ToString(CultureInfo.InvariantCulture) : "";
            }
            if (v is double || v is float)
            {
                double d = Convert.ToDouble(v, CultureInfo.InvariantCulture);
                if (!double.IsNaN(d) && !double.IsInfinity(d) && d == Math.Floor(d) && Math.Abs(d) < 1e15)
                    return ((long)d).ToString(CultureInfo.InvariantCulture);
            }
            return "";
        }

        /// <summary>Marks a side that played one option all match long (a ladder match). Its rows are not learned.</summary>
        public void SetFixed(string team, string option) { fixedOption[team] = option; }

        public void SetPair(string pair) { MatchTags["pair"] = pair; }

        /// <summary>Why Finish would refuse this winner and length, or null when they are fine.</summary>
        public string Problem(string winner, double length)
        {
            if (!string.IsNullOrEmpty(winner) && !teams.Contains(winner)) return "winner " + winner + " is not one of the teams";
            double lastT = 0;
            foreach (var t in teams)
                if (rows[t].Count > 0) lastT = Math.Max(lastT, Json.ToDouble(rows[t][rows[t].Count - 1]["t"]));
            if (double.IsNaN(length) || double.IsInfinity(length) || length <= 0 || length < lastT)
                return "length must be a positive number of seconds, at least the last row's time";
            return null;
        }

        /// <summary>The match record (throws ArgumentException with the reason when refused).</summary>
        public JsonObject Finish(string winner, double length)
        {
            string why = Problem(winner, length);
            if (why != null) throw new ArgumentException("match log: " + why);
            var sides = new List<object>();
            foreach (var t in teams)
            {
                var side = new JsonObject();
                side["team"] = t;
                side["rows"] = new List<object>(rows[t]);
                if (fixedOption.ContainsKey(t))
                {
                    side["fixed"] = fixedOption[t];
                    side["learn"] = false;
                }
                if (sideTags.ContainsKey(t)) side["tags"] = sideTags[t];
                sides.Add(side);
            }
            var rec = new JsonObject();
            rec["match"] = MatchId;
            rec["winner"] = string.IsNullOrEmpty(winner) ? null : winner;
            rec["length"] = length;
            rec["sides"] = sides;
            if (Labels.Count > 0) rec["labels"] = Labels;
            if (MatchTags.Count > 0)
            {
                var mt = new JsonObject();
                foreach (var kv in MatchTags)
                {
                    string v = TagText(kv.Value);
                    if (v != "") mt[kv.Key] = v;
                }
                rec["tags"] = mt;
            }
            return rec;
        }

        /// <summary>Appends the finished match to a JSONL file (created if missing).</summary>
        public void AppendTo(string path, string winner, double length)
        {
            JacFiles.AppendLine(path, Json.Write(Finish(winner, length)));
        }

        /// <summary>Appends a runner's training record (Sim.Play(...)["training"]) to a JSONL file.</summary>
        public static void AppendTraining(string path, JsonObject training)
        {
            if (training == null || !(training["match"] is string) || !(training["sides"] is List<object>) || !Json.IsNumber(training["length"]))
                throw new ArgumentException("not a training record (match, sides and length are needed)");
            JacFiles.AppendLine(path, Json.Write(training));
        }
    }

    /// <summary>Replays (jac-game-replay/1): every tick's inputs, choices, fizzles and state, and every decision
    /// with its receipt, as written by Sim.Play(record: true).</summary>
    public static class JacReplay
    {
        public static void Write(string path, JsonObject record)
        {
            if (record == null || record.GetString("format") != Sim.ReplayFormat)
                throw new ArgumentException("not a " + Sim.ReplayFormat + " record");
            var copy = new JsonObject(record);
            copy.Remove("training");
            JacFiles.WriteText(path, Json.Write(copy) + "\n");
        }

        public static JsonObject Read(string path)
        {
            var r = Json.ParseObject(File.ReadAllText(path, Encoding.UTF8));
            if (r.GetString("format") != Sim.ReplayFormat) throw new ArgumentException(path + " is not a " + Sim.ReplayFormat + " replay");
            return r;
        }
    }

    /// <summary>Plain UTF-8 (no byte order mark), "\n" line endings.</summary>
    // only read-only tables: nothing to reset between play sessions (the core has no engine reference, so
    // Unity's static-cleanup attribute is not available here)
#pragma warning disable UAL0010, UAL0013
    public static class JacFiles
    {
        static readonly Encoding Utf8 = new UTF8Encoding(false);

        public static void AppendLine(string path, string line)
        {
            string dir = Path.GetDirectoryName(Path.GetFullPath(path));
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(path, line + "\n", Utf8);
        }

        public static void WriteText(string path, string text)
        {
            string dir = Path.GetDirectoryName(Path.GetFullPath(path));
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(path, text, Utf8);
        }

        public static string ReadText(string path) { return File.ReadAllText(path, Utf8); }
    }
}
