// Just Another Classifier: Game Brain for Unity. Sample: Starter Arena.
//
// Plays one of the seven portable starters (racing by default) with bots: each bot is a brain built from the
// starter's sample model and a personality preset. Take seat 0 yourself with "You drive seat 0". Every match played
// here is logged for training (JacMatchLog), and "Self-play" runs a batch of bot matches that writes a training log
// and a replay (SelfPlay). Everything is drawn with IMGUI, so it works in any render pipeline.
//
// Command line (player build): -jacDemoShot <png> plays quickly, saves a screenshot and quits; add -jacDemoStarter <id>
// to pick a starter, -jacDemoHuman to show seat 0's controls, -jacDemoSelfPlay to press the self-play button first.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using NeuraFrame.JacGameBrain;
using NeuraFrame.JacGameBrain.Unity;
using UnityEngine;

namespace NeuraFrame.JacGameBrain.Samples
{
    [AddComponentMenu("Just Another Classifier/Samples/Starter Arena")]
    public sealed class JacStarterArenaDemo : MonoBehaviour
    {
        [Tooltip("racing, strategy, rpg, sports, survival, trading or cards (loaded from Resources/JacGameBrain).")]
        public string starterId = "racing";
        [Tooltip("Optional: your own starter specification instead of the id.")]
        public TextAsset starterSpec;
        [Tooltip("Optional: your own model (jac-game-brain/1 or the /2 envelope) instead of the starter's sample.")]
        public TextAsset model;
        public JacPreset[] botPersonalities = { JacPreset.Aggressor, JacPreset.Survivor, JacPreset.Gambler, JacPreset.Strategist };
        public JacDifficulty difficulty = JacDifficulty.Normal;
        public bool humanPlaysSeat0;
        [Range(0.05f, 3f)] public float secondsPerTick = 0.6f;
        public long seed = 1;
        public int selfPlayMatches = 20;

        static readonly string[] Starters = { "racing", "strategy", "rpg", "sports", "survival", "trading", "cards" };
        static readonly Color[] SeatColors =
        {
            new Color(0.95f, 0.35f, 0.3f), new Color(0.3f, 0.6f, 0.95f), new Color(0.4f, 0.85f, 0.45f), new Color(0.95f, 0.8f, 0.3f)
        };

        JsonObject spec;
        LoadedModel loaded;
        StarterMatch match;
        Brain[] brains;
        string[] lastPick;
        string[] humanChoice;
        JacMatchLog matchLog;
        readonly List<string> feed = new List<string>();
        float nextTick;
        bool paused;
        string status = "";
        string selfPlayReport = "";
        double leaderMax = 1;
        double[] shown;
        Vector2 feedScroll;
        string shotPath;
        int shotTicks;

        void Awake()
        {
            if (JacCommandLine.Headless) enabled = false;
        }

        void Start()
        {
            if (!enabled) return;
            shotPath = JacCommandLine.Value("-jacDemoShot");
            string s = JacCommandLine.Value("-jacDemoStarter");
            if (!string.IsNullOrEmpty(s)) starterId = s;
            if (shotPath != null) secondsPerTick = 0.08f;
            if (JacCommandLine.Has("-jacDemoHuman")) humanPlaysSeat0 = true;
            Load();
            NewMatch();
            if (shotPath != null && JacCommandLine.Has("-jacDemoSelfPlay")) RunSelfPlay();
        }

        void Load()
        {
            LoadedModel lm = null;
            string where = "inspector";
            if (starterSpec != null) spec = Json.ParseObject(starterSpec.text);
            else if (!JacAssets.TryLoadStarter(starterId, out spec, out lm, out where))
                throw new InvalidOperationException("Starter Arena: no starter named " + starterId + " in Resources/JacGameBrain/Starters");
            loaded = model != null ? JacModel.FromJson(model.text) : lm;
            if (loaded == null) throw new InvalidOperationException("Starter Arena: no model for " + starterId);
            var problems = StarterMatch.CheckStarter(spec);
            if (problems.Count > 0) throw new InvalidOperationException("Starter Arena: " + string.Join("; ", problems));
            status = "Loaded " + spec.GetString("name") + " from " + where;
        }

        int Sides { get { return (int)spec.GetDouble("sides", 2); } }
        int Aps { get { return (int)spec.GetDouble("agents_per_side", 1); } }

        string PresetOf(int slot)
        {
            var p = botPersonalities.Length > 0 ? botPersonalities[slot % botPersonalities.Length] : JacPreset.None;
            return p == JacPreset.None ? null : p.ToString().ToLowerInvariant();
        }

        void NewMatch()
        {
            match = new StarterMatch(spec, seed);
            int slots = Sides * Aps;
            brains = new Brain[slots];
            lastPick = new string[slots];
            humanChoice = new string[Aps];
            for (int slot = 0; slot < slots; slot++)
            {
                if (humanPlaysSeat0 && slot < Aps) continue;
                string preset = PresetOf(slot);
                brains[slot] = new Brain(loaded.Model, (object)difficulty.ToString().ToLowerInvariant(), Rng.SlotSeed(seed, "slot" + slot), null, null,
                    preset != null ? Personality.Preset(preset) : null, loaded.Tags, null, false);
            }
            var teams = new List<string>();
            for (int i = 0; i < Sides; i++) teams.Add(Sim.TeamName(i));
            var labels = new List<string>();
            for (int slot = 0; slot < slots; slot++) labels.Add(brains[slot] == null ? "human" : "b:" + PresetOf(slot));
            matchLog = new JacMatchLog(JacMatchLog.UniqueId(spec.GetString("id"), seed, labels), teams);
            matchLog.SetPair(spec.GetString("id") + "-s" + seed.ToString(CultureInfo.InvariantCulture));
            feed.Clear();
            Feed("Match " + seed + ": " + spec.GetString("name") + ". " + spec.GetString("summary"));
            leaderMax = 1;
            SetUpCamera();
            shown = new double[Sides];
            nextTick = Time.time + secondsPerTick;
        }

        void SetUpCamera()
        {
            var cam = Camera.main;
            if (cam == null) return;
            cam.backgroundColor = new Color(0.08f, 0.09f, 0.12f);
            cam.clearFlags = CameraClearFlags.SolidColor;
        }

        void Feed(string line)
        {
            feed.Add(line);
            if (feed.Count > 60) feed.RemoveAt(0);
            feedScroll.y = float.MaxValue;
        }

        void Update()
        {
            if (match == null) return;
            if (!paused && Time.time >= nextTick)
            {
                nextTick = Time.time + secondsPerTick;
                if (match.Over) { seed++; NewMatch(); }
                else Tick();
            }
            string leader = spec.GetString("leader_var");
            for (int i = 0; i < Sides && shown != null; i++)
            {
                double v = leader != null ? match.Side[i].GetDouble(leader, 0) : 0;
                leaderMax = Math.Max(leaderMax, Math.Abs(v));
                shown[i] += (v / leaderMax - shown[i]) * Math.Min(1.0, Time.deltaTime * 6.0);
            }
        }

        /// <summary>One tick: every acting agent picks (bots via their brain, seat 0 via your buttons), then the
        /// starter resolves the tick with its own rules and dice.</summary>
        void Tick()
        {
            var choices = new Dictionary<KeyValuePair<int, int>, string>();
            // rows wait until the tick settles: a choice that fizzles is not a decision the game played
            var pending = new List<KeyValuePair<string, Dictionary<string, double>>>();
            var pendingSeat = new List<KeyValuePair<int, int>>();
            double tChoice = match.T;
            foreach (int i in match.Acting())
            {
                var taken = new List<string>();
                for (int k = 0; k < Aps; k++)
                {
                    int slot = i * Aps + k;
                    var allowed = match.Allowed(i, k, taken);
                    // what this agent sees, as the app builds it: the side's observations plus, in team starters,
                    // mate_<option> counts (teammates earlier in this tick by this tick's choice, later ones by last tick's)
                    var f = match.ObserveAgent(i, k, choices);
                    string pick = null;
                    var b = brains[slot];
                    if (b != null)
                    {
                        var r = b.Current == null ? b.Open(f, match.T, allowed) : b.Think(f, match.T, allowed, true);
                        if (r != null) Feed("t=" + match.T.ToString("0") + " seat " + i + ":" + k + " (" + (PresetOf(slot) ?? "plain") + ") " + r.Text);
                        pick = b.Current != null && allowed.Contains(b.Current) ? b.Current : null;
                    }
                    else
                    {
                        string h = humanChoice[k];
                        pick = h != null && allowed.Contains(h) ? h : null;
                    }
                    if (pick != null)
                    {
                        choices[new KeyValuePair<int, int>(i, k)] = pick;
                        if (Json.Truthy(((JsonObject)spec.GetObject("options")[pick]).Get("exclusive", false))) taken.Add(pick);
                        var x = new Dictionary<string, double>();
                        foreach (var kv in f) x[kv.Key] = Json.ToDouble(kv.Value);
                        x["bias"] = 1.0;
                        pending.Add(new KeyValuePair<string, Dictionary<string, double>>(pick, x));
                        pendingSeat.Add(new KeyValuePair<int, int>(i, k));
                    }
                    lastPick[slot] = pick;
                }
            }
            int before = match.Log.Count;
            match.Step(choices);
            var fizz = new HashSet<string>();
            for (int e = before; e < match.Log.Count; e++)
            {
                var entry = (JsonObject)match.Log[e];
                if (entry.ContainsKey("fizzled")) { fizz.Add(entry["fizzled"].ToString()); Feed("seat " + entry["fizzled"] + ": " + entry["option"] + " fizzled"); }
                if (entry.ContainsKey("refused")) Feed("seat " + entry["refused"] + ": " + entry["option"] + " refused");
            }
            for (int p = 0; p < pending.Count; p++)
            {
                int si = pendingSeat[p].Key, sk = pendingSeat[p].Value;
                if (fizz.Contains(si + ":" + sk)) continue;
                matchLog.Row(Sim.TeamName(si), tChoice, pending[p].Key, pending[p].Value, Aps > 1 ? sk : -1);
            }
            shotTicks++;
            if (match.Over)
            {
                string w = match.Winner.HasValue ? Sim.TeamName(match.Winner.Value) : null;
                Feed("Match over at t=" + match.T.ToString("0") + ": " + (w ?? "draw"));
                try
                {
                    matchLog.AppendTo(Path.Combine(JacAssets.SaveFolder, "arena-matches.jsonl"), w, Math.Max(match.T, match.Tick));
                }
                catch (Exception ex) { Debug.LogWarning("[JacGameBrain] match log: " + ex.Message); }
            }
            if (shotPath != null && (shotTicks == 18 || match.Over)) StartCoroutine(Shot());
        }

        System.Collections.IEnumerator Shot()
        {
            string p = shotPath;
            shotPath = null;
            paused = true;
            yield return new WaitForSeconds(0.4f);
            yield return new WaitForEndOfFrame();
            ScreenCapture.CaptureScreenshot(p);
            Debug.Log("[JacGameBrain] demo screenshot " + p + " at t=" + match.T);
            // the screenshot is written asynchronously: wait for the file (up to 10 s) before quitting
            float deadline = Time.realtimeSinceStartup + 10f;
            while (!File.Exists(p) && Time.realtimeSinceStartup < deadline) yield return new WaitForSecondsRealtime(0.1f);
            if (File.Exists(p))
            {
                yield return new WaitForSecondsRealtime(0.2f); // let the writer finish and close the file
                Application.Quit(0);
            }
            else
            {
                Debug.LogError("[JacGameBrain] demo screenshot was not written within 10 s: " + p);
                Application.Quit(1);
            }
        }

        void RunSelfPlay()
        {
            var presets = new List<string>();
            for (int i = 0; i < Sides; i++) presets.Add(PresetOf(i * Aps) ?? "none");
            string dir = Path.Combine(JacAssets.SaveFolder, "selfplay");
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var r = SelfPlay.Run(spec, loaded.Model, loaded.Tags, selfPlayMatches, seed * 1000, dir, presets.ToArray(), difficulty.ToString().ToLowerInvariant());
            selfPlayReport = r.Matches + " matches in " + sw.Elapsed.TotalSeconds.ToString("0.00") + " s, wins " +
                             string.Join("/", Array.ConvertAll(r.Wins, x => x.ToString())) + ", draws " + r.Draws + ", " + r.TrainingRows +
                             " rows\nlog: " + r.TrainingLog + "\nreplay: " + r.FirstReplay;
            Debug.Log("[JacGameBrain] self-play: " + selfPlayReport);
        }

        void OnGUI()
        {
            if (match == null) return;
            GUI.color = Color.white;
            GUILayout.BeginArea(new Rect(10, 10, 430, Screen.height - 20), GUI.skin.box);
            GUILayout.Label("<b>Just Another Classifier: Starter Arena</b>", Rich());
            GUILayout.Label(spec.GetString("name") + ", match " + seed + ", t = " + match.T.ToString("0.#") + " / " + match.Length.ToString("0"));
            GUILayout.BeginHorizontal();
            foreach (var id in Starters)
                if (GUILayout.Toggle(starterId == id && starterSpec == null, id, "Button") && starterId != id)
                {
                    starterId = id;
                    starterSpec = null;
                    model = null;
                    Load();
                    NewMatch();
                }
            GUILayout.EndHorizontal();
            GUILayout.BeginHorizontal();
            bool human = GUILayout.Toggle(humanPlaysSeat0, "You drive seat 0");
            if (human != humanPlaysSeat0) { humanPlaysSeat0 = human; NewMatch(); }
            paused = GUILayout.Toggle(paused, "Pause");
            if (GUILayout.Button("Step")) Tick();
            if (GUILayout.Button("Restart")) NewMatch();
            GUILayout.EndHorizontal();
            GUILayout.BeginHorizontal();
            GUILayout.Label("Speed", GUILayout.Width(45));
            secondsPerTick = GUILayout.HorizontalSlider(secondsPerTick, 0.05f, 2f);
            GUILayout.EndHorizontal();
            string leader = spec.GetString("leader_var");
            for (int i = 0; i < Sides; i++)
            {
                GUI.color = SeatColors[i % SeatColors.Length];
                var sb = new System.Text.StringBuilder();
                sb.Append("Seat ").Append(i);
                for (int k = 0; k < Aps; k++)
                {
                    int slot = i * Aps + k;
                    var b = brains[slot];
                    sb.Append(k == 0 ? ": " : ", ");
                    sb.Append(b == null ? "you" : (PresetOf(slot) ?? "plain") + " bot").Append(" on ").Append(lastPick[slot] ?? "-");
                }
                GUILayout.Label(sb.ToString());
                GUI.color = Color.white;
                var st = new System.Text.StringBuilder();
                foreach (var kv in match.Side[i])
                    st.Append(kv.Key).Append(' ').Append(Json.ToDouble(kv.Value).ToString("0.##", CultureInfo.InvariantCulture)).Append("  ");
                GUILayout.Label(st.ToString(), Small());
                if (leader != null) DrawBar(match.Side[i].GetDouble(leader, 0) / leaderMax, SeatColors[i % SeatColors.Length]);
            }
            if (match.Shared.Count > 0)
            {
                var sh = new System.Text.StringBuilder("Shared: ");
                foreach (var kv in match.Shared) sh.Append(kv.Key).Append(' ').Append(Json.ToDouble(kv.Value).ToString("0.##", CultureInfo.InvariantCulture)).Append("  ");
                GUILayout.Label(sh.ToString(), Small());
            }
            if (humanPlaysSeat0)
            {
                GUILayout.Label("<b>Your choice for seat 0</b> (kept until you change it)", Rich());
                for (int k = 0; k < Aps; k++)
                {
                    var allowed = match.Allowed(0, k);
                    if (Aps > 1) GUILayout.Label("Agent " + k, Small());
                    var opts = match.OptionIds;
                    for (int start = 0; start < opts.Count; start += 3)
                    {
                        GUILayout.BeginHorizontal();
                        for (int j = start; j < opts.Count && j < start + 3; j++)
                        {
                            string o = opts[j];
                            GUI.enabled = allowed.Contains(o);
                            if (GUILayout.Toggle(humanChoice[k] == o, Label(o), "Button", GUILayout.Width(132))) humanChoice[k] = o;
                        }
                        GUI.enabled = true;
                        GUILayout.EndHorizontal();
                    }
                }
            }
            if (match.Over) GUILayout.Label("<b>Result:</b> " + (match.Winner.HasValue ? "seat " + match.Winner.Value + " wins" : "draw"), Rich());
            GUILayout.Space(6);
            if (GUILayout.Button("Self-play " + selfPlayMatches + " bot matches (training log + replay)")) RunSelfPlay();
            if (selfPlayReport.Length > 0) GUILayout.Label(selfPlayReport, Small());
            GUILayout.Label(status, Small());
            GUILayout.EndArea();

            GUILayout.BeginArea(new Rect(Screen.width - 470, 10, 460, Screen.height * 0.45f), GUI.skin.box);
            GUILayout.Label("<b>Receipts</b> (why each bot chose)", Rich());
            feedScroll = GUILayout.BeginScrollView(feedScroll);
            foreach (var l in feed) GUILayout.Label(l, Small());
            GUILayout.EndScrollView();
            GUILayout.EndArea();
            DrawTrack();
        }

        /// <summary>The track: one lane per seat, each car placed by the starter's leader variable (progress in
        /// racing, the score elsewhere), relative to the best value seen this match.</summary>
        void DrawTrack()
        {
            if (shown == null) return;
            float x0 = 460, w = Screen.width - x0 - 20, laneH = 34, gap = 14;
            float y0 = Screen.height * 0.5f + 10;
            GUI.Label(new Rect(x0, y0 - 26, w, 22), "<b>" + spec.GetString("name") + "</b>: " + (spec.GetString("leader_var") ?? "") + " by seat", Rich());
            for (int i = 0; i < Sides; i++)
            {
                var lane = new Rect(x0, y0 + i * (laneH + gap), w, laneH);
                GUI.color = new Color(0.17f, 0.18f, 0.22f);
                GUI.DrawTexture(lane, Texture2D.whiteTexture);
                GUI.color = new Color(0.9f, 0.9f, 0.9f, 0.5f);
                GUI.DrawTexture(new Rect(lane.xMax - 4, lane.y, 4, lane.height), Texture2D.whiteTexture);
                float carW = 54;
                float cx = lane.x + (lane.width - carW - 6) * Mathf.Clamp01((float)shown[i]);
                GUI.color = SeatColors[i % SeatColors.Length];
                GUI.DrawTexture(new Rect(cx, lane.y + 5, carW, lane.height - 10), Texture2D.whiteTexture);
                GUI.color = Color.black;
                int slot = i * Aps;
                GUI.Label(new Rect(cx + 4, lane.y + 7, carW, lane.height - 10), "S" + i + " " + (lastPick[slot] ?? ""), Small());
            }
            GUI.color = Color.white;
        }

        string Label(string o)
        {
            var labels = loaded.Model.GetObject("labels");
            return labels != null && labels.GetString(o) != null ? labels.GetString(o) : o;
        }

        static void DrawBar(double frac, Color c)
        {
            var r = GUILayoutUtility.GetRect(380, 10);
            GUI.color = new Color(0.25f, 0.25f, 0.28f);
            GUI.DrawTexture(r, Texture2D.whiteTexture);
            GUI.color = c;
            GUI.DrawTexture(new Rect(r.x, r.y, r.width * Mathf.Clamp01((float)frac), r.height), Texture2D.whiteTexture);
            GUI.color = Color.white;
        }

        // per component, not static: a cached style built from GUI.skin must not outlive the play session that made it
        GUIStyle rich, small;

        GUIStyle Rich()
        {
            if (rich == null) rich = new GUIStyle(GUI.skin.label) { richText = true };
            return rich;
        }

        GUIStyle Small()
        {
            if (small == null) small = new GUIStyle(GUI.skin.label) { fontSize = 11, wordWrap = true };
            return small;
        }
    }
}
