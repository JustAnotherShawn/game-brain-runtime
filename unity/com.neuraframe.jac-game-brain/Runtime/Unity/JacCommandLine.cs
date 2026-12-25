// Just Another Classifier: Game Brain for Unity. Headless modes of a player build, chosen on the command line:
//
//   -jacParity <fixtures dir> <out file>       replay the five parity fixtures, write the PARITY lines, exit 0 or 1
//   -jacAdapter <starter id>                   speak jac-game-adapter/1 on stdin and stdout for one match
//   -jacSelfPlay <starter id> <out dir> [n]    bots play n matches (default 20): training log and a replay
//   -jacStarterDir <dir>                       optional folder of starter specs (and models/) to load from
//
// Run -jacParity and -jacSelfPlay with -batchmode -nographics -logFile <path>. For -jacAdapter, a Windows player
// cannot keep stdout for the protocol while -logFile is given (the player re-opens stdout onto the log file), and
// without it the player's own log shares stdout. Run the adapter through Tools~/jac-unity-adapter.ps1 (called from a
// .cmd runner): it starts the player, forwards each request, passes only protocol lines back on stdout and writes
// the player's log to a file.
using System;
using System.IO;
using System.Text;
using UnityEngine;

namespace NeuraFrame.JacGameBrain.Unity
{
    // the statics are reset at the start of every play session (below), so the static-cleanup analyzer's attribute is
    // not needed
#pragma warning disable UAL0010, UAL0013
    public static class JacCommandLine
    {
        [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.SubsystemRegistration)]
        static void ResetForPlaySession()
        {
            Headless = false;
            args = null;
        }

        /// <summary>True when the player was started in one of the headless modes (scenes should stay idle).</summary>
        public static bool Headless { get; private set; }

        static string[] args;

        static string[] Args
        {
            get { return args ?? (args = Environment.GetCommandLineArgs()); }
        }

        /// <summary>The value after a flag, or null.</summary>
        public static string Value(string flag, int offset = 1)
        {
            var a = Args;
            for (int i = 0; i < a.Length; i++)
                if (string.Equals(a[i], flag, StringComparison.OrdinalIgnoreCase))
                    return i + offset < a.Length ? a[i + offset] : null;
            return null;
        }

        public static bool Has(string flag)
        {
            foreach (var x in Args) if (string.Equals(x, flag, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.BeforeSceneLoad)]
        static void Run()
        {
            if (Application.isEditor) return;
            int code;
            if (Has("-jacParity")) code = RunParity(Value("-jacParity"), Value("-jacParity", 2));
            else if (Has("-jacAdapter")) code = RunAdapter(Value("-jacAdapter"));
            else if (Has("-jacSelfPlay")) code = RunSelfPlay(Value("-jacSelfPlay"), Value("-jacSelfPlay", 2), Value("-jacSelfPlay", 3));
            else return;
            Headless = true;
            Debug.Log("[JacGameBrain] headless mode finished, exit code " + code);
            Application.Quit(code);
        }

        static int RunParity(string dir, string outFile)
        {
            if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(outFile))
            {
                Debug.LogError("[JacGameBrain] usage: -jacParity <fixtures dir> <out file>");
                return 2;
            }
            try
            {
                var sw = System.Diagnostics.Stopwatch.StartNew();
                var results = Parity.RunAll(dir, line => Debug.Log("[JacGameBrain] " + line));
                string header = "# Unity player " + Application.unityVersion + " (" + Application.platform + ", " +
                                (Type.GetType("Mono.Runtime") != null ? "Mono" : "IL2CPP") + "), fixtures " + dir + ", " +
                                sw.Elapsed.TotalSeconds.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture) + " s";
                return Parity.WriteReport(results, outFile, header);
            }
            catch (Exception e)
            {
                Debug.LogError("[JacGameBrain] parity stopped: " + e);
                try { JacFiles.WriteText(outFile, "PARITY FAILED: " + e.Message + "\n"); } catch (Exception) { }
                return 1;
            }
        }

        static int RunAdapter(string id)
        {
            JsonObject spec;
            LoadedModel model;
            string where;
            if (string.IsNullOrEmpty(id) || !JacAssets.TryLoadStarter(id, out spec, out model, out where))
            {
                Debug.LogError("[JacGameBrain] adapter: no starter named " + id);
                return 2;
            }
            var problems = StarterMatch.CheckStarter(spec);
            if (problems.Count > 0)
            {
                Debug.LogError("[JacGameBrain] adapter: unusable starter " + id + ": " + string.Join("; ", problems));
                return 2;
            }
            Debug.Log("[JacGameBrain] adapter: serving " + id + " from " + where);
            var enc = new UTF8Encoding(false);
            using (var input = new StreamReader(StdStream(StdInput, FileAccess.Read) ?? Console.OpenStandardInput(), enc))
            using (var output = new StreamWriter(StdStream(StdOutput, FileAccess.Write) ?? Console.OpenStandardOutput(), enc))
            {
                output.NewLine = "\n";
                output.AutoFlush = true;
                return JacAdapter.Serve(spec, input, output, s => Debug.Log("[JacGameBrain] adapter: " + s));
            }
        }

        const int StdInput = -10, StdOutput = -11;

#if UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr GetStdHandle(int nStdHandle);

        /// <summary>The process's standard handle, opened directly: in a Windows player, Mono's Console streams do
        /// not reach the pipes the caller passed in. Note that a Windows player started with -logFile &lt;file&gt;
        /// re-opens its stdout onto that file, so the adapter is run without -logFile behind the bridge script
        /// (Tools~/jac-unity-adapter.ps1), which keeps only protocol lines on stdout and writes the log to a file.</summary>
        static Stream StdStream(int which, FileAccess access)
        {
            try
            {
                IntPtr h = GetStdHandle(which);
                if (h == IntPtr.Zero || h == new IntPtr(-1)) return null;
                return new FileStream(new Microsoft.Win32.SafeHandles.SafeFileHandle(h, false), access, 4096);
            }
            catch (Exception e)
            {
                Debug.LogWarning("[JacGameBrain] adapter: standard handle " + which + " unavailable: " + e.Message);
                return null;
            }
        }
#else
        static Stream StdStream(int which, FileAccess access) { return null; }
#endif

        static int RunSelfPlay(string id, string outDir, string count)
        {
            JsonObject spec;
            LoadedModel model;
            string where;
            if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(outDir) || !JacAssets.TryLoadStarter(id, out spec, out model, out where) || model == null)
            {
                Debug.LogError("[JacGameBrain] usage: -jacSelfPlay <starter id> <out dir> [matches] (starter and its model must be found)");
                return 2;
            }
            int n;
            if (count == null || count.StartsWith("-") || !int.TryParse(count, out n)) n = 20;
            try
            {
                var r = SelfPlay.Run(spec, model.Model, model.Tags, n, 1, outDir);
                string summary = "self-play " + id + ": " + r.Matches + " matches, wins " + string.Join("/", Array.ConvertAll(r.Wins, w => w.ToString())) +
                                 ", draws " + r.Draws + ", " + r.TrainingRows + " training rows; log " + r.TrainingLog + "; replay " + r.FirstReplay;
                Debug.Log("[JacGameBrain] " + summary);
                JacFiles.WriteText(Path.Combine(outDir, id + "-selfplay-summary.txt"), summary + "\n");
                return 0;
            }
            catch (Exception e)
            {
                Debug.LogError("[JacGameBrain] self-play stopped: " + e);
                return 1;
            }
        }
    }
}
