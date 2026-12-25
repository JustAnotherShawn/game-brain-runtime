// Just Another Classifier: Game Brain for Unity. Editor menu items: parity check and file checks.
using System.Collections.Generic;
using System.Text;
using UnityEditor;
using UnityEngine;

namespace NeuraFrame.JacGameBrain.Editor
{
    public static class JacGameBrainMenu
    {
        [MenuItem("Tools/Just Another Classifier/Run Parity Fixtures...")]
        static void RunParity()
        {
            string dir = EditorUtility.OpenFolderPanel("Folder with parity.json, profiles.json, rosters.json, starters.json, sims.json", "", "");
            if (string.IsNullOrEmpty(dir)) return;
            var sb = new StringBuilder();
            long failed = 0;
            foreach (var r in Parity.RunAll(dir))
            {
                Debug.Log("[JacGameBrain] " + r.Line);
                foreach (var f in r.Failures) Debug.LogWarning("[JacGameBrain] FAIL " + r.Fixture + " " + f);
                sb.AppendLine(r.Line);
                failed += r.Failed;
            }
            EditorUtility.DisplayDialog(failed == 0 ? "Parity passed" : "Parity failed", sb.ToString(), "OK");
        }

        [MenuItem("Assets/Just Another Classifier/Check Game Brain File", true)]
        static bool CheckFileValid() { return Selection.activeObject is TextAsset; }

        /// <summary>Checks the selected JSON as a model, personality profile, roster or starter specification.</summary>
        [MenuItem("Assets/Just Another Classifier/Check Game Brain File")]
        static void CheckFile()
        {
            var asset = Selection.activeObject as TextAsset;
            if (asset == null) return;
            List<string> problems;
            string kind;
            try
            {
                var doc = Json.ParseObject(asset.text);
                string format = doc.GetString("format") ?? "";
                if (format.StartsWith("jac-game-profile")) { kind = "personality profile"; problems = Personality.CheckProfile(doc); }
                else if (format.StartsWith("jac-game-roster")) { kind = "roster"; problems = Team.CheckRoster(doc); }
                else if (format.StartsWith("jac-game-starter")) { kind = "starter specification"; problems = StarterMatch.CheckStarter(doc); }
                else
                {
                    kind = "model";
                    try
                    {
                        JacModel.FromDocument(doc);
                        problems = new List<string>();
                    }
                    catch (JacModelException e) { problems = e.Problems; }
                }
            }
            catch (JsonException e)
            {
                kind = "file";
                problems = new List<string> { e.Message };
            }
            string msg = problems.Count == 0 ? "This " + kind + " is fine." : "This " + kind + " cannot be used:\n- " + string.Join("\n- ", problems);
            Debug.Log("[JacGameBrain] " + asset.name + ": " + msg);
            EditorUtility.DisplayDialog("Game Brain check: " + asset.name, msg, "OK");
        }
    }
}
