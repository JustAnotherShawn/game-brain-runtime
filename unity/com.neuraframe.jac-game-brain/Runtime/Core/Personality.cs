// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
// Personalities (format jac-game-profile/1): traits change how a brain uses the model, never its estimates.
using System;
using System.Collections.Generic;
using System.Linq;

namespace NeuraFrame.JacGameBrain
{
    // only read-only tables: nothing to reset between play sessions (the core has no engine reference, so
    // Unity's static-cleanup attribute is not available here)
#pragma warning disable UAL0010, UAL0013
    public static class Personality
    {
        public const string ProfileFormat = "jac-game-profile/1";

        public static readonly string[] Traits =
            { "aggression", "risk", "patience", "adaptability", "switching", "variety", "memory", "counter_strength" };

        public static readonly string[] PresetIds = { "aggressor", "strategist", "survivor", "gambler", "rival", "general" };

        public const double PreferMax = 0.15;
        public static readonly double LeanAggression = 0.2;
        public static readonly double LeanRisk = 0.15;

        static JsonObject Neutral()
        {
            return T(0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.0, 0.5);
        }

        static JsonObject T(double aggression, double risk, double patience, double adaptability, double switching,
            double variety, double memory, double counterStrength)
        {
            var t = new JsonObject();
            t["aggression"] = aggression;
            t["risk"] = risk;
            t["patience"] = patience;
            t["adaptability"] = adaptability;
            t["switching"] = switching;
            t["variety"] = variety;
            t["memory"] = memory;
            t["counter_strength"] = counterStrength;
            return t;
        }

        sealed class PresetDef
        {
            public string Name, Summary;
            public JsonObject Traits;
            public bool Coordinates;
        }

        static readonly Dictionary<string, PresetDef> presets = new Dictionary<string, PresetDef>
        {
            { "aggressor", new PresetDef { Name = "Aggressor", Summary = "Commits early to attacking plans and presses its advantage.",
                Traits = T(0.9, 0.65, 0.3, 0.5, 0.6, 0.4, 0.0, 0.5) } },
            { "strategist", new PresetDef { Name = "Strategist", Summary = "Weighs the long game, holds a plan and changes only for a clear gain.",
                Traits = T(0.5, 0.35, 0.8, 0.7, 0.3, 0.3, 0.3, 0.5) } },
            { "survivor", new PresetDef { Name = "Survivor", Summary = "Plays safe, protects what it has and avoids risky plans.",
                Traits = T(0.15, 0.1, 0.65, 0.55, 0.5, 0.3, 0.0, 0.5) } },
            { "gambler", new PresetDef { Name = "Gambler", Summary = "Takes long shots, varies its openings and switches on a hunch.",
                Traits = T(0.6, 0.95, 0.25, 0.4, 0.75, 0.95, 0.0, 0.5) } },
            { "rival", new PresetDef { Name = "Rival", Summary = "Learns the player's habits (memory the game keeps) and opens with counters.",
                Traits = T(0.55, 0.5, 0.5, 0.85, 0.6, 0.5, 1.0, 0.85) } },
            { "general", new PresetDef { Name = "General", Summary = "Balanced commander that sets directives for specialist roles.",
                Traits = T(0.5, 0.45, 0.6, 0.6, 0.45, 0.35, 0.2, 0.5), Coordinates = true } },
        };

        /// <summary>A fresh, editable profile from a named preset.</summary>
        public static JsonObject Preset(string id)
        {
            PresetDef p;
            if (id == null || !presets.TryGetValue(id, out p))
                throw new ArgumentException("unknown personality " + Json.Repr(id) + ": use " + string.Join(", ", PresetIds));
            var o = new JsonObject();
            o["format"] = ProfileFormat;
            o["id"] = id;
            o["name"] = p.Name;
            o["base"] = id;
            o["traits"] = new JsonObject(p.Traits);
            o["prefer"] = new JsonObject();
            o["avoid"] = new JsonObject();
            o["timing"] = new JsonObject();
            if (p.Coordinates) o["coordinates"] = true;
            return o;
        }

        /// <summary>The preset's one-line summary.</summary>
        public static string Summary(string id)
        {
            PresetDef p;
            return presets.TryGetValue(id, out p) ? p.Summary : null;
        }

        static bool Num(object v) { return Json.IsFinite(v) && !(v is bool); }

        /// <summary>Problems that make a profile unusable, as plain sentences; an empty list means it is fine.</summary>
        public static List<string> CheckProfile(object profileValue, ICollection<string> optionIds = null)
        {
            var output = new List<string>();
            var profile = profileValue as JsonObject;
            if (profile == null) return new List<string> { "the profile is not an object" };
            if (!(profile["format"] is string) || (string)profile["format"] != ProfileFormat)
                output.Add("format is not " + ProfileFormat);
            object traitsV = profile.Get("traits", new JsonObject());
            var traits = traitsV as JsonObject;
            if (traits == null)
            {
                output.Add("traits must be an object");
                return output;
            }
            foreach (var kv in traits)
            {
                if (Array.IndexOf(Traits, kv.Key) < 0) output.Add("unknown trait " + kv.Key);
                else if (!Num(kv.Value) || Json.ToDouble(kv.Value) < 0 || Json.ToDouble(kv.Value) > 1)
                    output.Add("trait " + kv.Key + " must be a number from 0 to 1");
            }
            foreach (var key in new[] { "prefer", "avoid" })
            {
                var d = profile.Get(key, new JsonObject()) as JsonObject;
                if (d == null)
                {
                    output.Add(key + " must map options to strengths from 0 to 1");
                    continue;
                }
                foreach (var kv in d)
                {
                    if (!Num(kv.Value) || Json.ToDouble(kv.Value) < 0 || Json.ToDouble(kv.Value) > 1)
                        output.Add(key + " strength for " + kv.Key + " must be a number from 0 to 1");
                    else if (optionIds != null && !optionIds.Contains(kv.Key))
                        output.Add(key + " names " + kv.Key + ", which the model does not have");
                }
            }
            var pref = profile.Get("prefer", null) as JsonObject;
            var avoid = profile.Get("avoid", null) as JsonObject;
            if (pref != null && avoid != null)
            {
                var both = pref.Keys.Where(avoid.ContainsKey).ToList();
                both.Sort(string.CompareOrdinal);
                foreach (var oid in both) output.Add(oid + " is both preferred and avoided: keep it in one list");
            }
            object mode = profile.Get("memory_mode", "auto");
            if (!(mode is string) || ((string)mode != "auto" && (string)mode != "on" && (string)mode != "off"))
                output.Add("memory_mode must be auto, on or off");
            object timingV = profile.Get("timing", new JsonObject());
            var timing = timingV as JsonObject;
            if (timing == null) output.Add("timing must be an object");
            else
            {
                foreach (var kv in timing)
                {
                    if (kv.Key != "rethink_every" && kv.Key != "commit")
                        output.Add("unknown timing " + kv.Key + ": use rethink_every or commit");
                    else if (kv.Value != null && (!Num(kv.Value) || Json.ToDouble(kv.Value) < 0))
                        output.Add("timing " + kv.Key + " must be a number of seconds, 0 or more");
                }
            }
            return output;
        }

        /// <summary>Every trait with neutral defaults filled in.</summary>
        public static Dictionary<string, double> TraitsOf(JsonObject profile)
        {
            var t = new Dictionary<string, double>();
            foreach (var kv in Neutral()) t[kv.Key] = Json.ToDouble(kv.Value);
            var traits = profile == null ? null : profile.Get("traits", null) as JsonObject;
            if (traits != null)
                foreach (var kv in traits)
                    if (Array.IndexOf(Traits, kv.Key) >= 0) t[kv.Key] = Json.ToDouble(kv.Value);
            return t;
        }

        /// <summary>Difficulty style (already pace-scaled) plus the personality, in the documented precedence.</summary>
        public static JsonObject ApplyProfile(JsonObject baseStyle, JsonObject profile, bool difficultyMemory)
        {
            var t = TraitsOf(profile);
            var st = new JsonObject(baseStyle);
            st["rethink_every"] = Json.ToDouble(st["rethink_every"]) * (1.5 - t["adaptability"]);
            st["commit"] = Json.ToDouble(st["commit"]) * (0.25 + 1.5 * t["patience"]);
            st["margin"] = Json.ToDouble(st["margin"]) * (0.2 + 1.6 * (1.0 - t["switching"]));
            st["wildcard"] = Math.Min(0.9, Json.ToDouble(st["wildcard"]) * 2.0 * t["variety"]);
            st["temperature"] = Json.ToDouble(st["temperature"]) * (0.5 + t["variety"]);
            object mode = profile.Get("memory_mode", "auto");
            if (mode as string == "off") st["memory"] = false;
            else if (mode as string == "on") st["memory"] = true;
            else st["memory"] = difficultyMemory || t["memory"] > 0.0;
            var timing = profile.Get("timing", null) as JsonObject;
            if (timing != null)
            {
                foreach (var k in new[] { "rethink_every", "commit" })
                {
                    object v = timing.Get(k, null);
                    if (v != null) st[k] = Json.ToDouble(v);
                }
            }
            st["rethink_every"] = Math.Max(0.0, Json.ToDouble(st["rethink_every"]));
            st["commit"] = Math.Max(0.0, Json.ToDouble(st["commit"]));
            st["margin"] = Math.Max(0.0, Json.ToDouble(st["margin"]));
            st["temperature"] = Math.Max(1e-4, Json.ToDouble(st["temperature"]));
            return st;
        }

        /// <summary>One option's lean: the total and where it comes from.</summary>
        public sealed class Lean
        {
            public double Total;
            public JsonObject Parts = new JsonObject();
        }

        /// <summary>Per option, the personality's lean and its parts (aggression, risk, prefer, avoid).</summary>
        public static Dictionary<string, Lean> Adjustments(JsonObject profile, JsonObject tags, IList<string> ids)
        {
            var t = TraitsOf(profile);
            var prefer = profile.Get("prefer", null) as JsonObject ?? new JsonObject();
            var avoid = profile.Get("avoid", null) as JsonObject ?? new JsonObject();
            var output = new Dictionary<string, Lean>();
            foreach (var oid in ids)
            {
                var tg = (tags != null ? tags.Get(oid, null) as JsonObject : null) ?? new JsonObject();
                var lean = new Lean();
                foreach (var trait in new[] { "aggression", "risk" })
                {
                    double l = tg.ContainsKey(trait) ? Json.ToDouble(tg[trait]) : 0.0;
                    double factor = trait == "aggression" ? LeanAggression : LeanRisk;
                    double v = factor * (t[trait] - 0.5) * 2.0 * l;
                    if (v != 0.0) lean.Parts[trait] = v;
                }
                if (prefer.ContainsKey(oid)) lean.Parts["prefer"] = PreferMax * Json.ToDouble(prefer[oid]);
                if (avoid.ContainsKey(oid)) lean.Parts["avoid"] = -PreferMax * Json.ToDouble(avoid[oid]);
                double total = 0;
                foreach (var kv in lean.Parts) total += Json.ToDouble(kv.Value);
                lean.Total = total;
                output[oid] = lean;
            }
            return output;
        }
    }
}
