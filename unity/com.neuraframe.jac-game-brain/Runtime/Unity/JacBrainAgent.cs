// Just Another Classifier: Game Brain for Unity. A component that runs one brain for one bot.
using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Events;

namespace NeuraFrame.JacGameBrain.Unity
{
    public enum JacDifficulty { Easy, Normal, Hard }

    public enum JacPreset { None, Aggressor, Strategist, Survivor, Gambler, Rival, General }

    /// <summary>What a bot can see and do this frame. Put it on the same GameObject as JacBrainAgent and the
    /// agent asks for features and allowed options every frame.</summary>
    public interface IJacFeatureSource
    {
        /// <summary>Fill the features by name (the model's feature names; missing ones count as 0, bias as 1).</summary>
        void GetFeatures(IDictionary<string, double> features);

        /// <summary>Fill the options the game allows now. Leave it empty and return false to allow every option.</summary>
        bool GetAllowed(IList<string> allowed);
    }

    [Serializable]
    public sealed class JacReceiptEvent : UnityEvent<string, string> { }

    /// <summary>Loads a model (and optionally a personality) and asks the brain for a decision every frame. The game
    /// still does the work; the brain only picks the plan (Current) and keeps a receipt for every change.</summary>
    [AddComponentMenu("Just Another Classifier/Game Brain Agent")]
    public sealed class JacBrainAgent : MonoBehaviour
    {
        [Header("Model")]
        [Tooltip("A jac-game-brain/1 model or the jac-game-brain/2 envelope (a .json file imported as a TextAsset).")]
        public TextAsset model;
        [Tooltip("Instead of a TextAsset: a path under StreamingAssets, e.g. JacGameBrain/models/racing.json.")]
        public string modelStreamingAssetsPath;

        [Header("Personality and difficulty")]
        public JacPreset personality = JacPreset.Strategist;
        [Tooltip("Optional: a jac-game-profile/1 file; it replaces the preset.")]
        public TextAsset profile;
        public JacDifficulty difficulty = JacDifficulty.Normal;
        public long seed = 1;
        [Tooltip("The game's safe action when nothing is allowed (optional).")]
        public string fallback;

        [Header("Memory (Rival and Hard use it)")]
        [Tooltip("Key the player's memory is saved under (persistentDataPath/JacGameBrain). Empty: no memory.")]
        public string memoryKey;

        [Header("Running")]
        [Tooltip("Ask the brain every frame using an IJacFeatureSource on this GameObject.")]
        public bool thinkEveryFrame = true;

        [Tooltip("Raised when the brain changes plan: (option, receipt text).")]
        public JacReceiptEvent onDecision = new JacReceiptEvent();

        public Brain Brain { get; private set; }
        public JsonObject Tags { get; private set; }
        public Memory Memory { get; private set; }
        public Receipt LastReceipt { get; private set; }
        public string Current { get { return Brain != null ? Brain.Current : null; } }

        /// <summary>Match time in seconds since the brain started (what the brain's clocks count).</summary>
        public double MatchTime { get { return Time.timeAsDouble - startTime; } }

        public event Action<Receipt> Decided;

        double startTime;
        IJacFeatureSource source;
        readonly Dictionary<string, double> features = new Dictionary<string, double>();
        readonly List<string> allowed = new List<string>();

        static string PresetId(JacPreset p) { return p == JacPreset.None ? null : p.ToString().ToLowerInvariant(); }
        static string DifficultyId(JacDifficulty d) { return d.ToString().ToLowerInvariant(); }

        void Awake()
        {
            if (Brain == null && (model != null || !string.IsNullOrEmpty(modelStreamingAssetsPath))) Build();
            source = GetComponent<IJacFeatureSource>();
        }

        /// <summary>(Re)builds the brain from the inspector fields. Throws JacModelException with every problem when
        /// the model or profile cannot be used.</summary>
        public void Build()
        {
            var m = JacAssets.LoadModel(model, modelStreamingAssetsPath);
            JsonObject prof = profile != null ? JacAssets.LoadProfile(profile) : (PresetId(personality) != null ? Personality.Preset(PresetId(personality)) : null);
            Use(m, prof, DifficultyId(difficulty), seed);
        }

        /// <summary>Uses a model and profile you loaded yourself.</summary>
        public void Use(LoadedModel m, JsonObject prof, string difficultyId, long brainSeed)
        {
            Tags = m.Tags;
            Memory = string.IsNullOrEmpty(memoryKey) ? null : JacAssets.LoadMemory(memoryKey);
            Brain = new Brain(m.Model, (object)difficultyId, brainSeed, Memory, null, prof, m.Tags, string.IsNullOrEmpty(fallback) ? null : fallback, false);
            startTime = Time.timeAsDouble;
            LastReceipt = null;
        }

        void Update()
        {
            if (!thinkEveryFrame || Brain == null || source == null) return;
            features.Clear();
            allowed.Clear();
            source.GetFeatures(features);
            bool limited = source.GetAllowed(allowed);
            Think(features, limited ? allowed : null);
        }

        /// <summary>Asks the brain (call as often as you like; it re-reads on its own clock). Returns a receipt when
        /// the plan changes, else null.</summary>
        public Receipt Think(IDictionary<string, double> feats, IList<string> allowedNow = null, bool canSwitch = true)
        {
            if (Brain == null) throw new InvalidOperationException("JacBrainAgent: no model loaded (assign a model TextAsset or call Use)");
            var r = Brain.Think(feats, MatchTime, allowedNow, canSwitch);
            if (r != null)
            {
                LastReceipt = r;
                if (Decided != null) Decided(r);
                onDecision.Invoke(r.Option, r.Text);
            }
            return r;
        }

        /// <summary>At the end of a match: fold what the player did into the saved memory (traits 0..1).</summary>
        public void RememberPlayer(IDictionary<string, double> traits)
        {
            if (string.IsNullOrEmpty(memoryKey)) return;
            if (Memory == null) Memory = JacAssets.LoadMemory(memoryKey);
            Memory.Remember(traits);
            JacAssets.SaveMemory(memoryKey, Memory);
        }
    }
}
