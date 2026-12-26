// Just Another Classifier Game Brain: performance protocol for Unity (perf/PROTOCOL.md).
// One script, public API only, compiled in the game's own assembly (Assembly-CSharp), outside the package.
//   Windows player:  JacPerf.exe -batchmode -nographics -jacPerf <out.json> [-jacPerfData <folder>]
//   Editor:          Unity.exe -batchmode -nographics -projectPath <p> -quit -executeMethod JacPerf.EditorEntry -jacPerf <out.json>
// Data: the racing sample model (starters/models/racing.json, byte-identical to the Starter Arena sample's copy) and the
// racing starter, copied unchanged into StreamingAssets/JacPerf by PerfBuild.cs (or read from -jacPerfData).
// Clock: System.Diagnostics.Stopwatch.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using UnityEngine;
using NeuraFrame.JacGameBrain;
using Debug = UnityEngine.Debug;

public static class JacPerf
{
    [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
    static void PlayerEntry()
    {
        if (Application.isEditor || Arg("-jacPerf") == null) return;
        int code = 1;
        try { Run(Arg("-jacPerf"), Debug.isDebugBuild ? "Windows player, development build" : "Windows player, release (non-development) build"); code = 0; }
        catch (Exception e) { Debug.LogError("[JacPerf] " + e); }
        Application.Quit(code);
    }

    public static void EditorEntry() { Run(Arg("-jacPerf"), "Unity editor (batchmode), for comparison only"); }

    static string Arg(string flag)
    {
        var a = Environment.GetCommandLineArgs();
        for (int i = 0; i < a.Length - 1; i++) if (a[i] == flag) return a[i + 1];
        return null;
    }

    static double Us(long ticks) { return ticks * 1e6 / Stopwatch.Frequency; }
    static double Ms(long ticks) { return ticks * 1e3 / Stopwatch.Frequency; }

    static JsonObject Stats(List<double> xs, string unit)
    {
        var s = new List<double>(xs); s.Sort();
        var o = new JsonObject();
        o["median_" + unit] = s[s.Count / 2];
        o["p99_" + unit] = s[Math.Min(s.Count - 1, (int)Math.Ceiling(s.Count * 0.99) - 1)];
        o["n"] = (long)s.Count;
        return o;
    }

    static string Sha(string path)
    {
        using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(File.ReadAllBytes(path))).Replace("-", "").ToLowerInvariant();
    }

    // one agent of the racing starter, observed the way the starter does it (StarterMatch.ObserveAgent)
    sealed class Probe { public JsonObject Features; public List<string> Allowed; }

    static Probe ProbeOf(JsonObject spec, long seed, int ticks)
    {
        var m = new StarterMatch(spec, seed);
        var empty = new Dictionary<KeyValuePair<int, int>, string>();
        for (int t = 0; t < ticks && !m.Over; t++)
        {
            var ch = new Dictionary<KeyValuePair<int, int>, string>();
            foreach (int i in m.Acting()) { var al = m.Allowed(i, 0); if (al.Count > 0) ch[new KeyValuePair<int, int>(i, 0)] = al[0]; }
            m.Step(ch);
        }
        int side = m.Acting()[0];
        return new Probe { Features = m.ObserveAgent(side, 0, empty), Allowed = m.Allowed(side, 0) };
    }

    static bool Looked(Brain b, double nextBefore, string curBefore, bool opened) { return !opened || b.NextThink != nextBefore || b.Current != curBefore; }

    // ---- scheduling: n agents (models assigned round robin by counts), ticks of dt seconds
    static JsonObject Schedule(List<JsonObject> models, int[] counts, Probe probe, bool staggered, int ticks, double dt)
    {
        var brains = new List<Brain>(); var probeOf = new List<Probe>();
        for (int mi = 0; mi < models.Count; mi++)
            for (int j = 0; j < counts[mi]; j++) { brains.Add(new Brain(models[mi], "hard", 1000 + brains.Count)); probeOf.Add(probe); }
        int n = brains.Count;
        var startTick = new int[n];
        for (int j = 0; j < n; j++)
        {
            double interval = Json.ToDouble(brains[j].Style["rethink_every"]);
            startTick[j] = staggered ? (int)Math.Ceiling((interval * j / n) / dt - 1e-9) : 0; // first tick at or after i/n of the interval
        }
        var looks = new int[n]; var opened = new bool[n];
        var tickMs = new List<double>(); int busiest = 0; double maxDelay = 0;
        // warm up on a copy of the work: one untimed pass over every brain type
        for (int mi = 0; mi < models.Count; mi++) { var w = new Brain(models[mi], "hard", 1); w.Open(probe.Features, 0, probe.Allowed); w.Think(probe.Features, 1e6, probe.Allowed); }
        for (int t = 0; t < ticks; t++)
        {
            double now = t * dt;
            int looksNow = 0;
            long t0 = Stopwatch.GetTimestamp();
            for (int j = 0; j < n; j++)
            {
                if (t < startTick[j]) continue;
                var b = brains[j]; var p = probeOf[j];
                if (!opened[j]) { b.Open(p.Features, now, p.Allowed); opened[j] = true; looks[j]++; looksNow++; continue; }
                double due = b.NextThink; string cur = b.Current;
                b.Think(p.Features, now, p.Allowed);
                if (b.NextThink != due || b.Current != cur) { looks[j]++; looksNow++; if (now - due > maxDelay) maxDelay = now - due; }
            }
            tickMs.Add(Ms(Stopwatch.GetTimestamp() - t0));
            if (looksNow > busiest) busiest = looksNow;
        }
        var o = new JsonObject();
        o["agents"] = (long)n; o["ticks"] = (long)ticks; o["tick_s"] = dt;
        o["tick_mean_ms"] = tickMs.Average(); o["tick_max_ms"] = tickMs.Max();
        o["looks_busiest_tick"] = (long)busiest; o["max_delay_s"] = Math.Round(maxDelay, 9);
        // fair: no agent got fewer looks than the run length divided by its look interval rounded up to whole ticks,
        // rounded down, less one for a staggered start (perf/PROTOCOL.md)
        double runS = ticks * dt; bool fair = true; var groups = new List<object>(); int at = 0;
        for (int mi = 0; mi < models.Count; mi++)
        {
            var g = looks.Skip(at).Take(counts[mi]).ToList();
            double interval = Json.ToDouble(brains[at].Style["rethink_every"]);
            double tickInterval = Math.Ceiling(interval / dt - 1e-9) * dt;
            long owed = (long)Math.Floor(runS / tickInterval + 1e-9) - (staggered ? 1 : 0);
            var gj = new JsonObject();
            gj["agents"] = (long)counts[mi]; gj["look_interval_s"] = interval; gj["interval_on_ticks_s"] = tickInterval; gj["looks_owed"] = owed;
            gj["looks_min"] = (long)g.Min(); gj["looks_max"] = (long)g.Max();
            groups.Add(gj);
            if (g.Min() < owed) fair = false;
            at += counts[mi];
        }
        o["looks_min"] = (long)looks.Min(); o["looks_max"] = (long)looks.Max();
        o["models"] = groups; o["fair"] = fair;
        o["fair_note"] = "true when no agent got fewer looks than the run length divided by its look interval rounded up to whole ticks, rounded down, less one for a staggered start (looks_owed)";
        int over = tickMs.Count(x => x > 1000.0 / 60.0);
        o["ticks_over_16_7_ms"] = (long)over;
        return o;
    }

    // a copy of a model with every weight multiplied by f (the protocol's second and third model)
    static JsonObject Scaled(JsonObject model, double f)
    {
        var c = (JsonObject)Json.Clone(model);
        var opts = c.GetObject("options");
        foreach (var k in new List<string>(opts.Keys))
        {
            var ws = (List<object>)opts[k]; var nw = new List<object>();
            foreach (var x in ws) nw.Add(Json.ToDouble(x) * f);
            opts[k] = nw;
        }
        return c;
    }

    public static void Run(string outPath, string build)
    {
        if (string.IsNullOrEmpty(outPath)) throw new ArgumentException("give -jacPerf <out.json>");
        string data = Arg("-jacPerfData") ?? Path.Combine(Application.streamingAssetsPath, "JacPerf");
        string racingPath = Path.Combine(data, "models", "racing.json"), specPath = Path.Combine(data, "starters", "racing.json");
        var report = new JsonObject();
        report["engine"] = "Unity";
        report["engine_version"] = Application.unityVersion;
        report["runtime_version"] = "com.neuraframe.jac-game-brain 2.0.0";
        report["build"] = build + ", scripting backend " + (Type.GetType("Mono.Runtime") != null ? "Mono" : "IL2CPP");
        var hw = new JsonObject();
        hw["cpu"] = SystemInfo.processorType; hw["logical_processors"] = (long)SystemInfo.processorCount;
        hw["ram_mb"] = (long)SystemInfo.systemMemorySize; hw["os"] = SystemInfo.operatingSystem;
        report["hardware"] = hw;
        report["date"] = DateTime.Now.ToString("yyyy-MM-ddTHH:mm:sszzz");
        report["clock"] = "System.Diagnostics.Stopwatch, " + Stopwatch.Frequency + " ticks per second, high resolution " + Stopwatch.IsHighResolution;
        var inputs = new JsonObject();
        inputs["model_file"] = "starters/models/racing.json (the same bytes as the Starter Arena sample's Models/racing.json) sha256 " + Sha(racingPath);
        inputs["starter_file"] = "Samples~/StarterArena/Resources/JacGameBrain/Starters/racing.json sha256 " + Sha(specPath);
        report["inputs"] = inputs;

        string text = File.ReadAllText(racingPath);
        var spec = Json.ParseObject(File.ReadAllText(specPath));
        // warm up the parser and the brain
        for (int i = 0; i < 20; i++) JacModel.FromJson(text);
        var loaded = JacModel.FromJson(text);
        var mjo = new JsonObject();
        mjo["features"] = (long)loaded.Model.GetList("features").Count;
        mjo["options"] = (long)loaded.Model.GetObject("options").Count;
        mjo["note"] = "feature count includes the bias term";
        report["model"] = mjo;

        // 1. init
        var loadTimes = new List<double>();
        for (int i = 0; i < 600; i++) { long a = Stopwatch.GetTimestamp(); JacModel.FromJson(text); loadTimes.Add(Us(Stopwatch.GetTimestamp() - a)); }
        for (int i = 0; i < 200; i++) new Brain(loaded.Model, "hard", i);
        var newTimes = new List<double>();
        for (int i = 0; i < 1000; i++) { long a = Stopwatch.GetTimestamp(); new Brain(loaded.Model, "hard", i); newTimes.Add(Us(Stopwatch.GetTimestamp() - a)); }
        var thousand = new List<double>();
        for (int r = 0; r < 7; r++)
        {
            long a = Stopwatch.GetTimestamp(); var keep = new Brain[1000];
            for (int i = 0; i < 1000; i++) keep[i] = new Brain(loaded.Model, "hard", i);
            thousand.Add(Ms(Stopwatch.GetTimestamp() - a)); GC.KeepAlive(keep);
        }
        var init = new JsonObject();
        init["model_load_us"] = Stats(loadTimes, "us")["median_us"]; init["model_load_note"] = "JacModel.FromJson on the file's text, median of 600 after 20 warm-up loads";
        init["brain_new_us"] = Stats(newTimes, "us")["median_us"];
        init["brains_1000_ms"] = Stats(thousand, "ms")["median_ms"]; init["brains_1000_note"] = "median of 7 batches";
        report["init"] = init;

        // 2. preprocess
        var m = new StarterMatch(spec, 7);
        for (int t = 0; t < 5; t++)
        {
            var ch = new Dictionary<KeyValuePair<int, int>, string>();
            foreach (int i in m.Acting()) { var al = m.Allowed(i, 0); if (al.Count > 0) ch[new KeyValuePair<int, int>(i, 0)] = al[0]; }
            m.Step(ch);
        }
        var none = new Dictionary<KeyValuePair<int, int>, string>();
        for (int i = 0; i < 2000; i++) m.ObserveAgent(0, 0, none);
        var obs = new List<double>();
        for (int i = 0; i < 20000; i++) { long a = Stopwatch.GetTimestamp(); m.ObserveAgent(0, 0, none); obs.Add(Us(Stopwatch.GetTimestamp() - a)); }
        var pre = Stats(obs, "us"); var preO = new JsonObject();
        preO["observe_us"] = pre; preO["note"] = "StarterMatch.ObserveAgent(side 0, agent 0) on the racing starter, seed 7, after 5 ticks; 20,000 calls";
        report["preprocess"] = preO;

        // 3. inference
        var probe = ProbeOf(spec, 7, 5);
        var lb = new Brain(loaded.Model, "hard", 7);
        lb.Open(probe.Features, 0.0, probe.Allowed);
        for (int i = 0; i < 5000; i++) lb.Think(probe.Features, lb.NextThink, probe.Allowed);
        var look = new List<double>(); int looked = 0;
        for (int i = 0; i < 100000; i++)
        {
            double now = lb.NextThink; // move the clock to the next look: Think must really look
            long a = Stopwatch.GetTimestamp(); lb.Think(probe.Features, now, probe.Allowed); look.Add(Us(Stopwatch.GetTimestamp() - a));
            if (lb.NextThink != now) looked++;
        }
        var wb = new Brain(loaded.Model, "hard", 8);
        wb.Open(probe.Features, 0.0, probe.Allowed);
        double waitAt = wb.NextThink * 0.5;
        for (int i = 0; i < 5000; i++) wb.Think(probe.Features, waitAt, probe.Allowed);
        var wait = new List<double>(); int waited = 0;
        for (int i = 0; i < 100000; i++)
        {
            double before = wb.NextThink;
            long a = Stopwatch.GetTimestamp(); var r = wb.Think(probe.Features, waitAt, probe.Allowed); wait.Add(Us(Stopwatch.GetTimestamp() - a));
            if (r == null && wb.NextThink == before) waited++;
        }
        var pb = new Brain(loaded.Model, "hard", 9, null, null, Personality.Preset("strategist"), loaded.Tags);
        pb.Open(probe.Features, 0.0, probe.Allowed);
        for (int i = 0; i < 5000; i++) pb.Think(probe.Features, pb.NextThink, probe.Allowed);
        var plook = new List<double>(); int plooked = 0;
        for (int i = 0; i < 100000; i++)
        {
            double now = pb.NextThink; string cur = pb.Current;
            long a = Stopwatch.GetTimestamp(); pb.Think(probe.Features, now, probe.Allowed); plook.Add(Us(Stopwatch.GetTimestamp() - a));
            if (pb.NextThink != now || pb.Current != cur) plooked++;
        }
        var inf = new JsonObject();
        inf["look_us"] = Stats(look, "us"); inf["wait_us"] = Stats(wait, "us");
        inf["look_personality_us"] = Stats(plook, "us"); inf["personality_looks_confirmed"] = (long)plooked;
        inf["looks_confirmed"] = (long)looked; inf["waits_confirmed"] = (long)waited;
        inf["note"] = "plain brain, difficulty hard (look_personality_us: the strategist preset with the model's option tags, same method). A look is forced by calling Think with the clock set to the brain's NextThink (each look moves NextThink on); a wait calls Think halfway to the next look. 100,000 calls each after 5,000 warm-up calls.";
        report["inference"] = inf;

        // 4. memory
        GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect();
        long m0 = GC.GetTotalMemory(true);
        var held = new Brain[1000];
        for (int i = 0; i < 1000; i++) held[i] = new Brain(loaded.Model, "hard", i);
        long m1 = GC.GetTotalMemory(true);
        GC.KeepAlive(held);
        var models = new LoadedModel[10];
        long m2 = GC.GetTotalMemory(true);
        for (int i = 0; i < 10; i++) models[i] = JacModel.FromJson(text);
        long m3 = GC.GetTotalMemory(true);
        GC.KeepAlive(models);
        var mem = new JsonObject();
        mem["bytes_per_brain"] = (m1 - m0) / 1000.0;
        mem["model_bytes"] = (m3 - m2) / 10.0;
        mem["counter"] = "System.GC.GetTotalMemory(forceFullCollection: true), the Mono managed heap; 1,000 brains kept alive; model bytes averaged over 10 loaded copies";
        report["memory"] = mem;
        held = null; models = null;

        // 5. scheduling
        var three = new List<JsonObject> { loaded.Model, Scaled(loaded.Model, 0.9), Scaled(loaded.Model, 1.1) };
        var sch = new JsonObject();
        sch["shared_model_synchronous"] = Schedule(new List<JsonObject> { loaded.Model }, new[] { 1000 }, probe, false, 600, 0.1);
        sch["shared_model_staggered"] = Schedule(new List<JsonObject> { loaded.Model }, new[] { 1000 }, probe, true, 600, 0.1);
        sch["three_models_synchronous"] = Schedule(three, new[] { 334, 333, 333 }, probe, false, 600, 0.1);
        sch["three_models_staggered"] = Schedule(three, new[] { 334, 333, 333 }, probe, true, 600, 0.1);
        sch["note"] = "plain brains, difficulty hard; every agent's Think is called every tick (a game loop calling every frame), all fed the racing observation. Three models: the sample model and two copies with every weight multiplied by 0.9 and by 1.1. Staggered: brain i of n makes its first call (Open) at the first tick at or after i/n of one look interval. A look is a Think that moved NextThink or changed the plan; delay = tick time minus the due time.";
        report["scheduling"] = sch;

        // 6. full game
        Func<List<IList<Agent>>> seats = () => new List<IList<Agent>> {
            new List<Agent> { Agent.Bot(loaded.Model, "hard", 11, null, loaded.Tags) },
            new List<Agent> { Agent.Bot(loaded.Model, "hard", 12, null, loaded.Tags) } };
        for (int i = 0; i < 5; i++) Sim.Play(spec, 7, seats());
        var games = new List<double>(); long ticksPlayed = 0;
        for (int i = 0; i < 30; i++)
        {
            var s = seats();
            long a = Stopwatch.GetTimestamp(); var rec = Sim.Play(spec, 7, s); games.Add(Ms(Stopwatch.GetTimestamp() - a));
            ticksPlayed = (long)Json.ToDouble(rec["ticks_played"]);
        }
        var fg = new JsonObject();
        double med = (double)Stats(games, "ms")["median_ms"];
        fg["match_ms"] = Stats(games, "ms"); fg["ticks"] = ticksPlayed; fg["ticks_per_second"] = ticksPlayed / (med / 1000.0);
        fg["note"] = "Sim.Play(racing, seed 7), both seats Agent.Bot(sample model, hard, seeds 11 and 12, the model's tags), no recording; 30 plays after 5 warm-up plays";
        report["full_game"] = fg;

        // 7. overload
        var overTimes = new List<double>(); bool allLooked = true; int minLooked = int.MaxValue;
        for (int rep = 0; rep < 22; rep++)
        {
            var many = new Brain[10000];
            for (int i = 0; i < 10000; i++) { many[i] = new Brain(loaded.Model, "hard", i); many[i].Open(probe.Features, 0.0, probe.Allowed); }
            double dueAt = many.Max(b => b.NextThink);
            var dueBefore = many.Select(b => b.NextThink).ToArray();
            long o0 = Stopwatch.GetTimestamp();
            for (int i = 0; i < 10000; i++) many[i].Think(probe.Features, dueAt, probe.Allowed);
            double overMs = Ms(Stopwatch.GetTimestamp() - o0);
            int lookedAll = 0;
            for (int i = 0; i < 10000; i++) if (many[i].NextThink != dueBefore[i]) lookedAll++;
            if (lookedAll != 10000) allLooked = false;
            minLooked = Math.Min(minLooked, lookedAll);
            if (rep > 0) overTimes.Add(overMs); // the first repetition is the warm-up
        }
        var ov = new JsonObject();
        ov["brains"] = 10000L; ov["tick_ms"] = Stats(overTimes, "ms"); ov["looked_min"] = (long)minLooked; ov["all_looked"] = allLooked;
        ov["note"] = "10,000 plain hard brains opened at t = 0, then one tick at the latest due time, so every brain is due; a brain looked if its NextThink moved. Repeated 22 times with fresh brains; the first is a warm-up, median and p99 of the other 21";
        report["overload"] = ov;

        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(outPath)));
        File.WriteAllText(outPath, Json.Write(report) + "\n");
        Debug.Log("[JacPerf] wrote " + outPath);
    }
}
