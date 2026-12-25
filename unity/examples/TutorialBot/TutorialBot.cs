// The tutorial bot (docs/tutorials/unity.md): plays the two-car race in real time and shows the brain's receipts on
// screen. Add it to an empty GameObject and assign the model. Started with -tutorialRaces in batch mode, it plays the
// races without a window, prints the receipts and quits. MIT licensed, like the runtime.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using NeuraFrame.JacGameBrain;
using UnityEngine;

namespace TutorialBot
{
    public sealed class TutorialBot : MonoBehaviour
    {
        [Tooltip("A model file: the racing starter's sample model, or one you trained in Just Another Classifier.")]
        public TextAsset model;

        [Tooltip("aggressor, strategist, survivor, gambler, rival or general")]
        public string personality = "aggressor";

        [Tooltip("easy, normal or hard")]
        public string difficulty = "normal";

        public int seed = 1;

        [Tooltip("Real seconds per race tick (the race runs in one-second ticks).")]
        public float tickSeconds = 1f;

        JsonObject loadedModel;
        TwoCarRace race;
        float untilTick;
        readonly List<string> receipts = new List<string>();
        string problem;

        string LogPath { get { return Path.Combine(Application.persistentDataPath, "TutorialBot", "tutorial-races.jsonl"); } }

        void Start()
        {
            if (Application.isBatchMode && Has("-tutorialRaces"))
            {
                RunBatch();
                return;
            }
            if (model == null)
            {
                problem = "assign a model file to the Model field of the Tutorial Bot component";
                Debug.LogError(problem);
                return;
            }
            try
            {
                loadedModel = JacModel.FromJson(model.text).Model;
                NewRace();
            }
            catch (Exception e)
            {
                problem = e.Message;
                Debug.LogError(problem);
            }
        }

        void NewRace()
        {
            race = new TwoCarRace(loadedModel, personality, difficulty, seed);
            receipts.Clear();
            untilTick = 0f;
        }

        void Update()
        {
            if (race == null || race.Over) return;
            untilTick -= Time.deltaTime;
            if (untilTick > 0f) return;
            untilTick = tickSeconds;
            Receipt r = race.Tick();
            if (r != null)
            {
                receipts.Add(TwoCarRace.ReceiptLine(r));
                Debug.Log(TwoCarRace.ReceiptLine(r));
            }
            if (race.Over)
            {
                race.AppendLog(LogPath);
                Debug.Log(race.ResultLine());
                Debug.Log("Match log: " + LogPath);
            }
        }

        void OnGUI()
        {
            if (problem != null)
            {
                GUI.Label(new Rect(20, 20, 900, 60), "Game Brain problem: " + problem);
                return;
            }
            if (race == null) return;
            float w = Screen.width - 220f;
            GUI.Label(new Rect(20, 20, 900, 24), string.Format(CultureInfo.InvariantCulture,
                "Tick {0}   {1}   {2} / {3}   seed {4}", race.T, TwoCarRace.WetAt(race.T) > 0 ? "RAIN" : "dry",
                personality, difficulty, seed));
            DrawCar(60, "Bot", race.Bot, w);
            DrawCar(100, "Rival", race.Rival, w);
            JsonObject check = race.Brain.LastCheck;
            string why = check == null ? "" : check.GetString("why", "");
            GUI.Label(new Rect(20, 140, 900, 24), "Bot plays " + race.Brain.Label(race.Brain.Current ?? "") +
                (why == "" ? "" : "   (last check: " + why + ")"));
            GUI.Label(new Rect(20, 170, 900, 24), "Receipts:");
            int start = Math.Max(0, receipts.Count - 8);
            for (int i = start; i < receipts.Count; i++)
                GUI.Label(new Rect(20, 194 + 22 * (i - start), 1200, 22), receipts[i]);
            if (race.Over)
            {
                GUI.Label(new Rect(20, 380, 900, 24), race.ResultLine());
                if (GUI.Button(new Rect(20, 410, 160, 30), "Race again"))
                {
                    seed += 1;
                    NewRace();
                }
            }
        }

        static void DrawCar(float y, string name, TwoCarRace.Car car, float width)
        {
            GUI.Label(new Rect(20, y, 60, 30), name);
            float x = 80f + (float)Math.Min(1.0, Math.Max(0.0, car.Progress)) * width;
            GUI.Box(new Rect(x, y, 90, 30), car.Option);
        }

        // --- batch mode: play races without a window ----------------------------------------------------------------

        static string[] args;

        static string Value(string flag)
        {
            args = args ?? Environment.GetCommandLineArgs();
            for (int i = 0; i < args.Length - 1; i++)
                if (string.Equals(args[i], flag, StringComparison.OrdinalIgnoreCase)) return args[i + 1];
            return null;
        }

        static bool Has(string flag)
        {
            args = args ?? Environment.GetCommandLineArgs();
            foreach (var a in args) if (string.Equals(a, flag, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        void RunBatch()
        {
            Application.SetStackTraceLogType(LogType.Log, StackTraceLogType.None);
            int code = 0;
            try
            {
                int races = int.Parse(Value("-tutorialRaces"), CultureInfo.InvariantCulture);
                int first = Value("-tutorialSeed") != null ? int.Parse(Value("-tutorialSeed"), CultureInfo.InvariantCulture) : seed;
                string pers = Value("-tutorialProfile") ?? personality;
                string diff = Value("-tutorialDifficulty") ?? difficulty;
                string logPath = Value("-tutorialLog");
                string modelPath = Value("-tutorialModel");
                if (modelPath == null && model == null) throw new ArgumentException("no model: assign one in the Inspector or pass -tutorialModel <file>");
                JsonObject m = (modelPath != null ? JacModel.FromFile(modelPath) : JacModel.FromJson(model.text)).Model;
                for (int i = 0; i < races; i++)
                {
                    int s = first + i;
                    var r = new TwoCarRace(m, Has("-tutorialVary") ? TwoCarRace.Presets[(s - 1) % 6] : pers, diff, s);
                    while (!r.Over)
                    {
                        Receipt rec = r.Tick();
                        if (rec != null) Debug.Log(TwoCarRace.ReceiptLine(rec));
                    }
                    Debug.Log(r.ResultLine());
                    if (logPath != null) r.AppendLog(logPath);
                }
                if (logPath != null) Debug.Log("Match log: " + Path.GetFullPath(logPath));
            }
            catch (Exception e)
            {
                Debug.LogError("TUTORIAL FAILED: " + e.Message);
                code = 1;
            }
            Application.Quit(code);
        }
    }
}
