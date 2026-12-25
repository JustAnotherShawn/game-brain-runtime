// The tutorial race (docs/tutorials/unity.md): a tiny two-car race written as ordinary game code, with a Game Brain
// from Just Another Classifier choosing the bot car's option every tick. Plain C# with no scene, so it also runs in
// batch mode. MIT licensed, like the runtime.
using System.Collections.Generic;
using System.Globalization;
using NeuraFrame.JacGameBrain;

namespace TutorialBot
{
    public sealed class TwoCarRace
    {
        public const int Length = 36;  // the race ends after 36 one-second ticks if nobody finishes

        // --vary cycles these by seed, so a training log holds varied play
        public static readonly string[] Presets = { "aggressor", "strategist", "survivor", "gambler", "rival", "general" };

        public sealed class Car
        {
            public double Progress;
            public double Speed = 0.5;
            public double Tyre = 1.0;
            public string Option = "cruise";

            public Car(double progress) { Progress = progress; }
        }

        public readonly Brain Brain;
        public readonly Car Bot = new Car(0.0);
        public readonly Car Rival = new Car(0.02);  // the rival starts a little ahead
        public readonly int Seed;
        public readonly string Personality;
        public readonly string Difficulty;
        public int T;
        public bool Over;
        readonly JacMatchLog log;

        // Your own reading of each option. Kept in code, so a model without tags still gives personalities a lean.
        public static JsonObject Tags()
        {
            var tags = new JsonObject();
            tags["push"] = Tag(0.8, 0.9);
            tags["cruise"] = Tag(-0.3, -0.7);
            tags["defend"] = Tag(-0.4, -0.3);
            tags["overtake"] = Tag(1.0, 0.6);
            tags["pit"] = Tag(-0.8, -0.5);
            return tags;
        }

        static JsonObject Tag(double aggression, double risk)
        {
            var t = new JsonObject();
            t["aggression"] = aggression;
            t["risk"] = risk;
            return t;
        }

        public TwoCarRace(JsonObject model, string personality, string difficulty, int seed)
        {
            Seed = seed;
            Personality = personality;
            Difficulty = difficulty;
            Brain = new Brain(model, difficulty, seed, profile: NeuraFrame.JacGameBrain.Personality.Preset(personality),
                tags: Tags(), fallback: "cruise");
            log = new JacMatchLog("tutorial-race-s" + seed.ToString(CultureInfo.InvariantCulture), new[] { "bot", "rival" });
            log.SetTags("bot", new Dictionary<string, object> { { "personality", personality }, { "difficulty", difficulty } });
            log.Labels["push"] = "Push";
            log.Labels["cruise"] = "Cruise";
            log.Labels["defend"] = "Defend";
            log.Labels["overtake"] = "Overtake";
            log.Labels["pit"] = "Pit stop";
        }

        public static double WetAt(int t) { return t >= 12 && t < 20 ? 1.0 : 0.0; }

        static double Clamp01(double v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }

        // What one car can see, by the feature names the model uses.
        public static Dictionary<string, double> Features(Car me, Car other, int t)
        {
            return new Dictionary<string, double>
            {
                { "gap", me.Progress - other.Progress },
                { "speed", me.Speed },
                { "tyre", me.Tyre },
                { "wet", WetAt(t) },
                { "time", t / (double)Length },
                { "leading", me.Progress >= other.Progress ? 1.0 : 0.0 },
            };
        }

        // The options that are possible right now.
        public static List<string> Allowed(Car me, Car other)
        {
            var allowed = new List<string> { "cruise", "push" };
            allowed.Add(me.Progress >= other.Progress ? "defend" : "overtake");
            if (me.Tyre < 0.6) allowed.Add("pit");
            return allowed;
        }

        // The rival's simple rules.
        public static string RivalChoice(Car me, Car other, int t, int seed)
        {
            if (me.Tyre < 0.3 + 0.05 * (seed % 4)) return "pit";
            if (WetAt(t) > 0.0) return "cruise";
            if (me.Progress < other.Progress) return "push";
            return "cruise";
        }

        // Your game carries out the option: here, speed, tire wear and progress.
        public static void Drive(Car car, string option, int t)
        {
            double wet = WetAt(t);
            if (option == "push")
            {
                car.Speed += 0.12;
                car.Tyre -= 0.05;
                if (wet > 0.0) car.Speed -= 0.2;
            }
            else if (option == "cruise")
            {
                car.Speed += (0.6 - car.Speed) * 0.5;
                car.Tyre -= 0.01;
            }
            else if (option == "defend")
            {
                car.Speed -= 0.03;
                car.Tyre -= 0.02;
            }
            else if (option == "overtake")
            {
                car.Speed += 0.08;
                car.Tyre -= 0.04;
            }
            else if (option == "pit")
            {
                car.Tyre = 1.0;
                car.Speed = 0.3;
                car.Progress -= 0.06;
            }
            car.Speed = Clamp01(car.Speed);
            car.Tyre = Clamp01(car.Tyre);
            car.Progress += car.Speed * 0.068 * (0.55 + 0.45 * car.Tyre) * (1.0 - 0.25 * wet);
            car.Speed = Clamp01(car.Speed - 0.02);
        }

        /// <summary>Plays one tick. Returns the brain's receipt when it opened or changed plan, else null.</summary>
        public Receipt Tick()
        {
            if (Over) return null;
            Receipt receipt = Brain.Think(Features(Bot, Rival, T), T, Allowed(Bot, Rival));
            Bot.Option = Brain.Current;
            Rival.Option = RivalChoice(Rival, Bot, T, Seed);
            if (T % 2 == 0)
            {
                log.Row("bot", T, Bot.Option, Features(Bot, Rival, T));
                log.Row("rival", T, Rival.Option, Features(Rival, Bot, T));
            }
            Drive(Bot, Bot.Option, T);
            Drive(Rival, Rival.Option, T);
            T += 1;
            if (Bot.Progress >= 1.0 || Rival.Progress >= 1.0 || T >= Length) Over = true;
            return receipt;
        }

        /// <summary>"bot", "rival", or null for a draw.</summary>
        public string Winner
        {
            get
            {
                if (Bot.Progress == Rival.Progress) return null;
                return Bot.Progress > Rival.Progress ? "bot" : "rival";
            }
        }

        public static string ReceiptLine(Receipt r)
        {
            return "RECEIPT t=" + ((int)r.T).ToString(CultureInfo.InvariantCulture) + " " + r.Text;
        }

        public string ResultLine()
        {
            var c = CultureInfo.InvariantCulture;
            return "RESULT seed=" + Seed.ToString(c) + " winner=" + (Winner ?? "draw") + " length=" + T.ToString(c) +
                   " bot=" + Bot.Progress.ToString("F3", c) + " rival=" + Rival.Progress.ToString("F3", c);
        }

        /// <summary>Adds the finished race to a match log file (one JSON line per race) for training.</summary>
        public void AppendLog(string path)
        {
            log.AppendTo(path, Winner, T);
        }
    }
}
