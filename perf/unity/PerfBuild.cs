// Editor helper for perf/unity: copies the racing sample model and starter into StreamingAssets/JacPerf and builds the Windows player
// as a release (non-development) build with an empty scene. Unity.exe -batchmode -nographics -projectPath <p> -quit
// -executeMethod PerfBuild.Build -perfOut <folder>\JacPerf.exe
using System;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEditor.SceneManagement;
using UnityEngine;

public static class PerfBuild
{
    static string Arg(string flag)
    {
        var a = Environment.GetCommandLineArgs();
        for (int i = 0; i < a.Length - 1; i++) if (a[i] == flag) return a[i + 1];
        return null;
    }

    public static void Build()
    {
        var info = UnityEditor.PackageManager.PackageInfo.FindForAssetPath("Packages/com.neuraframe.jac-game-brain");
        if (info == null) throw new Exception("package com.neuraframe.jac-game-brain not installed");
        string src = Path.Combine(info.resolvedPath, "Samples~", "StarterArena", "Resources", "JacGameBrain");
        string dst = Path.Combine(Application.dataPath, "StreamingAssets", "JacPerf");
        foreach (var sub in new[] { "models", "starters" }) Directory.CreateDirectory(Path.Combine(dst, sub));
        foreach (var g in new[] { "racing" })
        {
            File.Copy(Path.Combine(src, "Models", g + ".json"), Path.Combine(dst, "models", g + ".json"), true);
            File.Copy(Path.Combine(src, "Starters", g + ".json"), Path.Combine(dst, "starters", g + ".json"), true);
        }
        AssetDatabase.Refresh();
        string scene = "Assets/PerfEmpty.unity";
        if (!File.Exists(scene))
        {
            var s = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
            EditorSceneManager.SaveScene(s, scene);
        }
        string output = Arg("-perfOut") ?? Path.GetFullPath("Build/JacPerf.exe");
        PlayerSettings.productName = "JacPerf";
        PlayerSettings.SetScriptingBackend(UnityEditor.Build.NamedBuildTarget.Standalone, ScriptingImplementation.Mono2x);
        var r = BuildPipeline.BuildPlayer(new BuildPlayerOptions { scenes = new[] { scene }, locationPathName = output, target = BuildTarget.StandaloneWindows64, targetGroup = BuildTargetGroup.Standalone, options = BuildOptions.None });
        File.WriteAllText(Path.ChangeExtension(output, ".build.txt"), "Unity " + Application.unityVersion + "\nresult " + r.summary.result + "\nerrors " + r.summary.totalErrors +
            "\nwarnings " + r.summary.totalWarnings + "\noptions " + r.summary.options + " (no Development flag: release build)\nbackend Mono2x\nbytes " + r.summary.totalSize + "\n");
        if (r.summary.result != BuildResult.Succeeded) throw new Exception("build failed");
    }
}
