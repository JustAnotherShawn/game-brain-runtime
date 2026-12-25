// Just Another Classifier: Game Brain runtime for Unity (plain C#, no engine dependency).
using System;
using System.Collections.Generic;
using System.IO;

namespace NeuraFrame.JacGameBrain
{
    /// <summary>A model as loaded: the jac-game-brain/1 object, and option tags if the file carried them.</summary>
    public sealed class LoadedModel
    {
        public JsonObject Model;
        public JsonObject Tags;
        /// <summary>The whole file (the envelope for jac-game-brain/2 files).</summary>
        public JsonObject Document;
    }

    public static class JacModel
    {
        public const string Format = "jac-game-brain/1";
        public const string EnvelopeFormat = "jac-game-brain/2";

        /// <summary>Reads model JSON text: a jac-game-brain/1 model, or the jac-game-brain/2 envelope
        /// {format, model, provenance: {tags}}. Throws JacModelException with every problem found.</summary>
        public static LoadedModel FromJson(string text)
        {
            JsonObject doc;
            try { doc = Json.ParseObject(text); }
            catch (JsonException e) { throw new JacModelException("the model file is not valid JSON: " + e.Message, new List<string> { e.Message }); }
            return FromDocument(doc);
        }

        public static LoadedModel FromFile(string path)
        {
            return FromJson(File.ReadAllText(path));
        }

        public static LoadedModel FromDocument(JsonObject doc)
        {
            var output = new LoadedModel { Document = doc, Model = doc };
            var inner = doc.Get("model", null) as JsonObject;
            if (inner != null && doc.GetString("format") != Format)
            {
                output.Model = inner;
                var prov = doc.GetObject("provenance");
                output.Tags = (prov != null ? prov.GetObject("tags") : null) ?? doc.GetObject("tags") ?? inner.GetObject("tags");
            }
            else output.Tags = doc.GetObject("tags");
            var problems = Check(output.Model);
            if (problems.Count > 0) throw new JacModelException("unusable model: " + string.Join("; ", problems), problems);
            return output;
        }

        /// <summary>Problems that make a model unusable, as plain sentences; an empty list means it is fine.</summary>
        public static List<string> Check(object modelValue)
        {
            var output = new List<string>();
            var model = modelValue as JsonObject;
            if (model == null) return new List<string> { "the model is not an object" };
            if (model.GetString("format") != Format || !(model["format"] is string)) output.Add("format is not " + Format);
            object kind = model.Get("kind", "win");
            if (!(kind is string) || ((string)kind != "win" && (string)kind != "advantage")) output.Add("kind must be win or advantage");
            var feats = model.Get("features", null) as List<object>;
            bool featsOk = feats != null && feats.Count > 0;
            if (featsOk) foreach (var f in feats) if (!(f is string)) featsOk = false;
            if (!featsOk)
            {
                output.Add("features must be a list of names");
                return output;
            }
            int n = feats.Count;
            var opts = model.Get("options", null) as JsonObject;
            if (opts == null || opts.Count == 0)
            {
                output.Add("options must hold at least one option");
                return output;
            }
            foreach (var kv in opts)
            {
                var w = kv.Value as List<object>;
                bool ok = w != null && w.Count == n;
                if (ok) foreach (var v in w) if (!Finite(v)) ok = false;
                if (!ok) output.Add("option " + kv.Key + " needs " + n + " finite weights");
            }
            if (kind as string == "advantage")
            {
                var v = model.Get("value", null) as List<object>;
                bool ok = v != null && v.Count == n;
                if (ok) foreach (var q in v) if (!Finite(q)) ok = false;
                if (!ok) output.Add("an advantage model needs " + n + " finite value weights");
            }
            foreach (var key in new[] { "prior", "offset" })
            {
                var d = model.Get(key, new JsonObject()) as JsonObject;
                bool ok = d != null;
                if (ok) foreach (var kv in d) if (!Finite(kv.Value)) ok = false;
                if (!ok) output.Add(key + " must map options to numbers");
            }
            if (model.ContainsKey("pace") && !(Finite(model["pace"]) && Json.ToDouble(model["pace"]) > 0))
                output.Add("pace must be a positive number of seconds");
            return output;
        }

        internal static bool Finite(object v) { return !(v is bool) && Json.IsFinite(v); }
    }

    /// <summary>A model (or profile) that cannot be used; Problems lists every reason as a sentence.</summary>
    public sealed class JacModelException : ArgumentException
    {
        public readonly List<string> Problems;
        public JacModelException(string message, List<string> problems) : base(message) { Problems = problems; }
    }

    /// <summary>What the player did in recent matches: a rolling average per trait (0..1), kept by the game.</summary>
    public sealed class Memory
    {
        public int Matches;
        public JsonObject Traits = new JsonObject();

        public Memory() { }

        public Memory(JsonObject data)
        {
            if (data == null) return;
            Matches = (int)data.GetDouble("matches", 0);
            var t = data.GetObject("traits");
            if (t != null) Traits = new JsonObject(t);
        }

        public double Trait(string name)
        {
            object v = Traits[name];
            return v == null ? 0.0 : Json.ToDouble(v);
        }

        /// <summary>Folds one match into the averages: new = old + (value - old) * weight.</summary>
        public void Remember(IDictionary<string, double> traits, double weight = 0.35)
        {
            var keys = new List<string>(traits.Keys);
            keys.Sort(string.CompareOrdinal);
            foreach (var k in keys)
            {
                double old = Trait(k);
                Traits[k] = old + (traits[k] - old) * weight;
            }
            Matches++;
        }

        public JsonObject ToJson()
        {
            var o = new JsonObject();
            o["matches"] = (long)Matches;
            o["traits"] = new JsonObject(Traits);
            return o;
        }

        public static Memory FromJson(string text) { return new Memory(Json.ParseObject(text)); }
    }
}
