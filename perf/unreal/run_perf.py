"""Runs the common performance protocol (perf/PROTOCOL.md) on the Unreal Engine runtime.

    python run_perf.py [--work DIR] [--engine DIR] [--runs 3] [--skip-build] [--no-editor] [--max-load 20]

It writes a small C++ host project in DIR (default C:\\b\\jac\\perf-unreal, outside the repository), with the
reference plugin unreal/JacGameBrain copied into Plugins/, the sample model starters/models/racing.json as
Content/GameBrain/racing.model.json and the measurement module JacPerf.cpp (this folder). It builds a packaged Win64
Shipping game with BuildCookRun, then runs the protocol --runs times in it (and once in the editor in game mode),
waiting before each run until the PC's CPU load is low. Each run writes one JSON file into results/ here, with the
hardware and the CPU load seen before the run added. A summary of the run with the median look_us is printed.
"""
import tempfile
import argparse
import json
import os
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
RESULTS = HERE / "results"

UPROJECT = """{
	"FileVersion": 3,
	"EngineAssociation": "5.9",
	"Description": "Performance host for the Just Another Classifier Game Brain plugin",
	"DisableEnginePluginsByDefault": true,
	"Modules": [{ "Name": "JacPerf", "Type": "Runtime", "LoadingPhase": "Default" }],
	"Plugins": [
		{ "Name": "JacGameBrain", "Enabled": true },
		{ "Name": "ACLPlugin", "Enabled": true },
		{ "Name": "Cascade", "Enabled": true },
		{ "Name": "PythonScriptPlugin", "Enabled": false }
	]
}
"""
DEFAULT_ENGINE = """[/Script/EngineSettings.GameMapsSettings]
GameDefaultMap=/Engine/Maps/Entry.Entry
EditorStartupMap=/Engine/Maps/Entry.Entry
"""
DEFAULT_GAME = """[/Script/EngineSettings.GeneralProjectSettings]
ProjectID=3C1A5E7B9D2F4A6C8E0B1D3F5A7C9E1B
ProjectName=JacPerf

[/Script/UnrealEd.ProjectPackagingSettings]
Build=IfProjectHasCode
BuildConfiguration=PPBC_Shipping
UsePakFile=True
bUseIoStore=True
+MapsToCook=(FilePath="/Engine/Maps/Entry")
+DirectoriesToAlwaysStageAsUFS=(Path="GameBrain")
"""
TARGET = """using UnrealBuildTool;

public class {name}Target : TargetRules
{{
	public {name}Target(TargetInfo Target) : base(Target)
	{{
		Type = TargetType.{kind};
		DefaultBuildSettings = BuildSettingsVersion.Latest;
		IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
		ExtraModuleNames.Add("JacPerf");
	}}
}}
"""
BUILD_CS = """using UnrealBuildTool;

public class JacPerf : ModuleRules
{
	public JacPerf(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		bEnableExceptions = true;
		PrivateDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "Json", "JacGameBrain" });
	}
}
"""
QUIET = ["-nullrhi", "-unattended", "-NoSound", "-NoSplash", "-nop4", "-NoLiveCoding", "-NoCrashDialog"]


def put(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(body, encoding="utf-8", newline="\n")


def env_for(work, engine):
    tmp = work / "Temp"
    tmp.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env.update(TEMP=str(tmp), TMP=str(tmp), DOTNET_CLI_TELEMETRY_OPTOUT="1", DOTNET_NOLOGO="1")
    env["DOTNET_ROOT"] = str(engine / "Binaries/ThirdParty/DotNet/10.0/win-x64")
    return env


def run(cmd, log, env, cwd, timeout=7200):
    t0 = time.monotonic()
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("wb") as out:
        out.write(("> " + subprocess.list2cmdline([str(c) for c in cmd]) + "\n").encode("utf-8"))
        out.flush()
        r = subprocess.run([str(c) for c in cmd], env=env, cwd=cwd, stdout=out, stderr=subprocess.STDOUT, timeout=timeout,
                           creationflags=subprocess.CREATE_NO_WINDOW)
    print("%s exit %d in %.1f s" % (log.stem, r.returncode, time.monotonic() - t0), flush=True)
    return r.returncode


def setup(work):
    host = work / "JacPerf"
    put(host / "JacPerf.uproject", UPROJECT)
    put(host / "Config" / "DefaultEngine.ini", DEFAULT_ENGINE)
    put(host / "Config" / "DefaultGame.ini", DEFAULT_GAME)
    put(host / "Source" / "JacPerf.Target.cs", TARGET.format(name="JacPerf", kind="Game"))
    put(host / "Source" / "JacPerfEditor.Target.cs", TARGET.format(name="JacPerfEditor", kind="Editor"))
    put(host / "Source" / "JacPerf" / "JacPerf.Build.cs", BUILD_CS)
    shutil.copy2(HERE / "JacPerf.cpp", host / "Source" / "JacPerf" / "JacPerf.cpp")
    (host / "Content" / "GameBrain").mkdir(parents=True, exist_ok=True)
    shutil.copy2(REPO / "starters" / "models" / "racing.json", host / "Content" / "GameBrain" / "racing.model.json")
    dest = host / "Plugins" / "JacGameBrain"
    for sub in ("Source", "JacGameBrain.uplugin"):
        p = dest / sub
        if p.is_dir():
            shutil.rmtree(p)
        elif p.exists():
            p.unlink()
    dest.mkdir(parents=True, exist_ok=True)
    shutil.copytree(REPO / "unreal" / "JacGameBrain" / "Source", dest / "Source")
    shutil.copy2(REPO / "unreal" / "JacGameBrain" / "JacGameBrain.uplugin", dest / "JacGameBrain.uplugin")
    return host


def cpu_load(samples=5):
    """The PC's CPU load in percent, sampled once a second (Windows Win32_Processor.LoadPercentage)."""
    out = []
    for _ in range(samples):
        r = subprocess.run(["powershell", "-NoProfile", "-Command", "(Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average"],
                           capture_output=True, text=True)
        try:
            out.append(float(r.stdout.strip()))
        except ValueError:
            pass
        time.sleep(1)
    return out


def wait_for_quiet(max_load, max_wait_s):
    t0 = time.monotonic()
    while True:
        s = cpu_load()
        avg = sum(s) / len(s) if s else 100.0
        if avg <= max_load or time.monotonic() - t0 > max_wait_s:
            return {"samples_percent": s, "average_percent": round(avg, 1), "waited_s": round(time.monotonic() - t0, 1),
                    "threshold_percent": max_load, "quiet": avg <= max_load}
        print("CPU load %.0f%% is above %d%%, waiting" % (avg, max_load), flush=True)
        time.sleep(30)


def hardware():
    ps = ("$c=Get-CimInstance Win32_Processor; $o=Get-CimInstance Win32_OperatingSystem; $m=Get-CimInstance Win32_ComputerSystem;"
          "[pscustomobject]@{cpu=$c.Name.Trim(); cores=$c.NumberOfCores; logical=$c.NumberOfLogicalProcessors; max_mhz=$c.MaxClockSpeed;"
          "ram_bytes=$m.TotalPhysicalMemory; os=$o.Caption; os_version=$o.Version; os_build=$o.BuildNumber} | ConvertTo-Json -Compress")
    r = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True)
    return json.loads(r.stdout)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=os.path.join(tempfile.gettempdir(), "jac-perf-unreal"))
    ap.add_argument("--engine", default=str(Path(os.environ.get("USERPROFILE", "C:/")) / "Epic Games" / "UE_5.9" / "Engine"))
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--no-editor", action="store_true")
    ap.add_argument("--max-load", type=int, default=20, help="wait until the average CPU load is at most this percent")
    ap.add_argument("--max-wait", type=int, default=1800, help="seconds to wait for a quiet PC before running anyway")
    a = ap.parse_args()
    work, engine = Path(a.work), Path(a.engine)
    env = env_for(work, engine)
    logs = work / "logs"
    host = work / "JacPerf"
    uproject = host / "JacPerf.uproject"
    if not a.skip_build:
        host = setup(work)
        dotnet = engine / "Binaries/ThirdParty/DotNet/10.0/win-x64/dotnet.exe"
        ubt = engine / "Binaries/DotNET/UnrealBuildTool/UnrealBuildTool.dll"
        if not a.no_editor and run([dotnet, ubt, "JacPerfEditor", "Win64", "Development", "-Project=%s" % uproject, "-NoHotReloadFromIDE", "-NoUBA",
                                    "-NoXGE"], logs / "build-editor.log", env, host):
            return 1
        if run(["cmd", "/c", engine / "Build/BatchFiles/RunUAT.bat", "BuildCookRun", "-project=%s" % uproject, "-noP4", "-platform=Win64",
                "-clientconfig=Shipping", "-build", "-cook", "-stage", "-pak", "-iostore", "-archive", "-archivedirectory=%s" % (work / "Packaged"),
                "-utf8output", "-unattended", "-nocompileeditor", "-NoUBA"], logs / "package-shipping.log", env, host):
            return 1
    game = work / "Packaged" / "Windows" / "JacPerf" / "Binaries" / "Win64" / "JacPerf-Win64-Shipping.exe"
    RESULTS.mkdir(parents=True, exist_ok=True)
    hw = hardware()
    jobs = [("shipping-run%d" % (i + 1), [game], "packaged Win64 Shipping (BuildCookRun -clientconfig=Shipping, UE 5.9)") for i in range(a.runs)]
    if not a.no_editor:
        jobs.append(("editor-game", [engine / "Binaries/Win64/UnrealEditor-Cmd.exe", uproject, "-game"],
                     "editor in game mode (UnrealEditor-Cmd -game, Development editor build, UE 5.9)"))
    done = []
    for name, exe, label in jobs:
        load = wait_for_quiet(a.max_load, a.max_wait)
        out = RESULTS / ("unreal-%s.json" % name)
        if out.exists():
            out.unlink()
        code = run(exe + ["-JacPerf=%s" % out, "-JacPerfBuild=%s" % label] + QUIET, logs / ("%s.log" % name), env, work, 3600)
        if code != 0 or not out.exists():
            print("FAILED", name)
            return 1
        d = json.loads(out.read_text(encoding="utf-8"))
        d["hardware_detail"] = hw
        d["cpu_load_before"] = load
        d["cpu_load_after"] = {"samples_percent": cpu_load(3)}
        out.write_text(json.dumps(d, indent=1), encoding="utf-8", newline="\n")
        done.append((name, d))
    ship = [(n, d) for n, d in done if n.startswith("shipping")]
    looks = sorted(ship, key=lambda nd: nd[1]["inference"]["look_us"])
    median = looks[len(looks) // 2]
    print("run with the median look_us:", median[0])
    print(json.dumps({k: median[1][k] for k in ("init", "preprocess", "inference", "memory", "full_game", "overload")}, indent=1))
    for k, v in median[1]["scheduling"].items():
        if isinstance(v, dict):
            print(k, {f: v[f] for f in ("tick_mean_ms", "tick_max_ms", "looks_busiest_tick", "max_delay_s", "fair")})
    return 0


if __name__ == "__main__":
    sys.exit(main())
