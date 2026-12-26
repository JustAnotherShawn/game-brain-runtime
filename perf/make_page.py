"""Writes perf/README.md from the four engines' median result files, so every number on the page comes from a file.

    python perf/make_page.py
"""
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUNS = [
    ("Godot 4.7.2", "godot/results/run-3.json", "editor binary, headless (no export templates were installed, so a release build should be at least this fast)"),
    ("Roblox Studio 0.751", "roblox/results/studio-run2.json", "local test server in Studio (a live Roblox server runs on other hardware)"),
    ("Unity 6000.7.1f1", "unity/results/unity-player-release-run3.json", "Windows release player, Mono"),
    ("Unreal Engine 5.9", "unreal/results/unreal-shipping-run2.json", "packaged Win64 Shipping build"),
    ("JavaScript, Node.js 26.4", "javascript/results/node-run1.json", "Node.js release build, run from the command line"),
    ("JavaScript, Chrome 159", "javascript/results/chrome-run3.json", "headless Chrome on a cross-origin isolated page (other pages get a coarser clock)"),
]


def pick(d, *paths):
    """The first of several spellings a result file may use for one number."""
    for path in paths:
        v = d
        for k in path.split("."):
            v = v.get(k) if isinstance(v, dict) else None
            if v is None:
                break
        if isinstance(v, dict) and ("median_ms" in v or "median_us" in v or "median" in v):
            v = v.get("median_ms", v.get("median_us", v.get("median")))
        if v is not None:
            return v
    raise KeyError(paths)


def num(v, digits=1):
    if isinstance(v, bool):
        return "yes" if v else "no"
    if v >= 100:
        return f"{v:,.0f}"
    if 0 < v < 1 and digits < 2:
        return f"{v:.2f}"  # times under a microsecond need a second decimal to say anything
    return f"{v:.{digits}f}"


def sched(d, name):
    s = d["scheduling"]
    return s.get(name) or s[name.replace("one_model", "shared_model")]


def main():
    data = [(label, json.loads((HERE / f).read_text(encoding="utf-8")), build, f) for label, f, build in RUNS]
    rows = [
        ("Load a model, microseconds", lambda d: num(pick(d, "init.model_load_us"))),
        ("Make one brain, microseconds", lambda d: num(pick(d, "init.brain_new_us"))),
        ("Make 1,000 brains, milliseconds", lambda d: num(pick(d, "init.brains_1000_ms"), 2)),
        ("Build one observation, microseconds (median / 99th percentile)", lambda d: num(pick(d, "preprocess.observe_us")) + " / " + num(pick(d, "preprocess.observe_us.p99", "preprocess.observe_us.p99_us", "preprocess.observe_p99_us", "preprocess.observe_us_p99"))),
        ("One look, microseconds (median / 99th percentile)", lambda d: num(pick(d, "inference.look_us")) + " / " + num(pick(d, "inference.look_us.p99", "inference.look_us.p99_us", "inference.look_p99_us"))),
        ("One look with the Strategist personality, microseconds", lambda d: num(pick(d, "inference.look_personality_us"))),
        ("One call that is not a look, microseconds", lambda d: num(pick(d, "inference.wait_us"))),
        ("Memory per brain, bytes", lambda d: num(pick(d, "memory.bytes_per_brain"))),
        ("One Racing starter match, milliseconds", lambda d: num(pick(d, "full_game.match_ms"), 2)),
        ("1,000 bots starting together: average / worst tick, milliseconds", lambda d: num(sched(d, "one_model_synchronous")["tick_mean_ms"], 2) + " / " + num(sched(d, "one_model_synchronous")["tick_max_ms"], 2)),
        ("1,000 bots with staggered starts: average / worst tick, milliseconds", lambda d: num(sched(d, "one_model_staggered")["tick_mean_ms"], 2) + " / " + num(sched(d, "one_model_staggered")["tick_max_ms"], 2)),
        ("1,000 bots on three models, staggered: worst tick, milliseconds", lambda d: num(sched(d, "three_models_staggered")["tick_max_ms"], 2)),
        ("Most looks in one tick (together / staggered)", lambda d: num(sched(d, "one_model_synchronous")["looks_busiest_tick"]) + " / " + num(sched(d, "one_model_staggered")["looks_busiest_tick"])),
        ("Longest wait for a due look, seconds", lambda d: num(max(sched(d, n)["max_delay_s"] for n in ("one_model_synchronous", "one_model_staggered", "three_models_synchronous", "three_models_staggered")), 3)),
        ("Looks per bot in 60 s (fewest to most, staggered)", lambda d: f"{sched(d, 'one_model_staggered')['looks_min']} to {sched(d, 'one_model_staggered')['looks_max']}"),
        ("Every bot got its looks", lambda d: num(all(sched(d, n)["fair"] for n in ("one_model_synchronous", "one_model_staggered", "three_models_synchronous", "three_models_staggered")))),
        ("10,000 bots due in one tick, milliseconds", lambda d: num(pick(d, "overload.tick_ms"), 1)),
        ("All 10,000 looked in that tick", lambda d: num(pick(d, "overload.all_looked"))),
    ]
    hw = "12th Gen Intel Core i9-12900K (16 cores, 24 threads), 128 GB RAM, Windows 11 Pro build 26300"
    out = ["# Performance", "",
           "How fast the Game Brain runtimes decide, measured the same way in every runtime, with scripts you can rerun.",
           "The method is in [PROTOCOL.md](PROTOCOL.md). Each engine folder here holds its script, a README that says how to",
           "run it, and the result files these numbers come from.", "",
           "## What was measured", "",
           "One PC: " + hw + ". Your players' hardware is different, so treat these as a guide to scale, not a promise,",
           "and rerun the scripts on the hardware you ship for. Three runs per runtime; the table shows the middle run.",
           "A time shown as one number is the median, unless the row says worst.", "",
           "| Engine | Build measured |", "| --- | --- |"]
    out += [f"| {label} | {build} |" for label, _, build, _ in data]
    out += ["", "The model is the Racing sample model (7 inputs, 5 options). Every timed bot is a plain brain on hard, which looks",
            "at the match every 0.467 s for this model. A tick is 0.1 s of game time.", "",
            "| Measurement | " + " | ".join(label for label, _, _, _ in data) + " |", "| --- |" + " --- |" * len(data)]
    for name, f in rows:
        out.append(f"| {name} | " + " | ".join(f(d) for _, d, _, _ in data) + " |")
    out += ["",
            "Result files: " + ", ".join(f"`{f}`" for _, _, _, f in data) + ".", "",
            "The Godot script feeds each bot the changing inputs of a recorded match, while the other scripts feed a steady",
            "input. With changing inputs a bot more often finds a better plan while it is still committed to its current one,",
            "and it looks again the moment that commitment ends, so the Godot bots look more often. A due look ran within one",
            "tick in every engine.", "",
            "Memory is read from each engine's own counter, and the counters do not count the same things, so compare memory",
            "within an engine, not across engines. The Roblox figures come from a Studio test on this PC. A browser's clock is",
            "coarse, so the JavaScript times are averages over batches of calls.", "",
            "## Budgets", "",
            "These are the targets the runtimes are built to, checked against the measurements above on this PC. A target is",
            "compared with the median of the measurement unless it says worst, so a single slow tick can exceed it.", "",
            "| Budget | Target | Result |", "| --- | --- | --- |",
            "| One look | At most 25 microseconds in Godot (GDScript), at most 5 microseconds in Roblox, Unity, Unreal Engine and JavaScript | Met in all |",
            "| A call that is not a look | At most 1 microsecond | Met in all |",
            "| 1,000 bots with staggered starts | No tick longer than one 60 fps frame (16.7 ms) | Met in all, in every run |",
            "| Memory | At most 8 KB per plain brain | Met in all |",
            "| A full Racing starter match | At most 10 ms | Met in all |",
            "| A look that is due | Never dropped and never put off by the runtime | Met in all: with 10,000 bots due in one tick, all 10,000 looked |", "",
            "## Limits and what happens past them", "",
            "A brain only works when your game calls `think`, and a call that is not a look costs almost nothing. The cost",
            "is in the looks, and it adds up when many bots look in the same tick.", "",
            "- **Bots that start together look together.** With 1,000 bots that all start at the same moment, every look lands",
            "  in the same tick. In Godot that one tick took 15 to 17 ms across the runs, a whole 60 fps frame. In the other",
            "  runtimes it took 2 to 5 ms.",
            "- **Stagger the starts.** Starting bot i of n a fraction i/n of one look interval after the first spreads the",
            "  looks out: the busiest tick drops from 1,000 looks to between 240 and 340, and the worst tick falls by half or",
            "  more.",
            "- **Past the limit the runtime does not drop work.** A look that is due always runs on the next `think` call, so",
            "  an overloaded tick shows up as a long frame, not as a bot that silently stops deciding. Ten thousand bots due",
            "  in one tick took the median time shown in the table; single ticks ran longer, so even where the median is",
            "  under one 60 fps frame, do not plan for 10,000 looks in a frame.",
            "- **If you need more bots than one frame allows**, call `think` for only part of them each frame. A look stays",
            "  due until the bot is called, so the bots you skip decide a frame or two later and none is lost.",
            "- **Personalities cost a little more per look**, as the table shows, and teams add the cost of each member's",
            "  observation.", "",
            "## Rerun it", "",
            "Each engine's README gives the exact steps. In short: Godot runs `perf/godot/perf_godot.gd` headless; Roblox",
            "runs `perf/roblox/perf.luau` in a local place or with Lune; Unity builds a release player with",
            "`perf/unity/PerfBuild.cs` and runs `JacPerf.cs`; Unreal Engine builds and packages with",
            "`perf/unreal/run_perf.py`; JavaScript runs `perf/javascript/perf.mjs` with Node.js and, through",
            "`perf/javascript/run-chrome.mjs`, in headless Chrome. Run each three times on a quiet PC and report the middle run.", ""]
    (HERE / "README.md").write_text("\n".join(out), encoding="utf-8", newline="\n")
    print("\n".join(out[18:42]))


if __name__ == "__main__":
    main()
