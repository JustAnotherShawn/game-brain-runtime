// Just Another Classifier: Game Brain for Unity. Loading models, profiles, starters and saves.
using System;
using System.IO;
using UnityEngine;

namespace NeuraFrame.JacGameBrain.Unity
{
    /// <summary>Loads Game Brain files from a TextAsset, StreamingAssets, Resources or a path on disk.</summary>
    public static class JacAssets
    {
        /// <summary>The text of a TextAsset, or of a file under StreamingAssets (relative path), or of an absolute
        /// path. Desktop and editor read StreamingAssets directly; on Android and WebGL use a TextAsset instead.</summary>
        public static string ReadText(TextAsset asset, string streamingAssetsPath = null)
        {
            if (asset != null) return asset.text;
            if (string.IsNullOrEmpty(streamingAssetsPath)) throw new ArgumentException("no TextAsset and no StreamingAssets path given");
            string path = Path.IsPathRooted(streamingAssetsPath) ? streamingAssetsPath : Path.Combine(Application.streamingAssetsPath, streamingAssetsPath);
            if (!File.Exists(path)) throw new FileNotFoundException("Game Brain file not found: " + path, path);
            return JacFiles.ReadText(path);
        }

        /// <summary>A model from a TextAsset or StreamingAssets (jac-game-brain/1, or the jac-game-brain/2 envelope).</summary>
        public static LoadedModel LoadModel(TextAsset asset, string streamingAssetsPath = null)
        {
            return JacModel.FromJson(ReadText(asset, streamingAssetsPath));
        }

        /// <summary>A personality profile (jac-game-profile/1) from a TextAsset or StreamingAssets.</summary>
        public static JsonObject LoadProfile(TextAsset asset, string streamingAssetsPath = null)
        {
            var p = Json.ParseObject(ReadText(asset, streamingAssetsPath));
            var problems = Personality.CheckProfile(p);
            if (problems.Count > 0) throw new JacModelException("unusable profile: " + string.Join("; ", problems), problems);
            return p;
        }

        /// <summary>A starter specification and its sample model by id. Looks in, in order: the folder given with
        /// -jacStarterDir, Resources (JacGameBrain/Starters/&lt;id&gt; and JacGameBrain/Models/&lt;id&gt;), then
        /// StreamingAssets/JacGameBrain (the layout an exported package uses). In a folder, the specification is
        /// &lt;id&gt;.json or games/&lt;id&gt;.json, the model models/&lt;id&gt;.json or models/starter-&lt;id&gt;.json.</summary>
        public static bool TryLoadStarter(string id, out JsonObject spec, out LoadedModel model, out string where)
        {
            spec = null;
            model = null;
            where = null;
            string dir = JacCommandLine.Value("-jacStarterDir");
            if (!string.IsNullOrEmpty(dir) && TryFolder(dir, id, out spec, out model))
            {
                where = dir;
                return true;
            }
            var sa = Resources.Load<TextAsset>("JacGameBrain/Starters/" + id);
            if (sa != null)
            {
                spec = Json.ParseObject(sa.text);
                var ma = Resources.Load<TextAsset>("JacGameBrain/Models/" + id);
                if (ma != null) model = JacModel.FromJson(ma.text);
                where = "Resources/JacGameBrain";
                return true;
            }
            string sp = Path.Combine(Application.streamingAssetsPath, "JacGameBrain");
            if (Directory.Exists(sp) && TryFolder(sp, id, out spec, out model))
            {
                where = "StreamingAssets/JacGameBrain";
                return true;
            }
            return false;
        }

        static bool TryFolder(string dir, string id, out JsonObject spec, out LoadedModel model)
        {
            spec = null;
            model = null;
            foreach (var p in new[] { Path.Combine(dir, id + ".json"), Path.Combine(Path.Combine(dir, "games"), id + ".json") })
            {
                if (!File.Exists(p)) continue;
                spec = Json.ParseObject(JacFiles.ReadText(p));
                break;
            }
            if (spec == null) return false;
            string models = Path.Combine(dir, "models");
            foreach (var p in new[] { Path.Combine(models, id + ".json"), Path.Combine(models, "starter-" + id + ".json") })
            {
                if (!File.Exists(p)) continue;
                model = JacModel.FromFile(p);
                break;
            }
            return true;
        }

        /// <summary>The folder the package keeps saves in: persistentDataPath/JacGameBrain.</summary>
        public static string SaveFolder
        {
            get { return Path.Combine(Application.persistentDataPath, "JacGameBrain"); }
        }

        static string Safe(string key)
        {
            foreach (char c in Path.GetInvalidFileNameChars()) key = key.Replace(c, '_');
            return key;
        }

        /// <summary>The player's memory (rolling traits) saved under a key; a new empty memory if none.</summary>
        public static Memory LoadMemory(string key)
        {
            string p = Path.Combine(SaveFolder, "memory-" + Safe(key) + ".json");
            return File.Exists(p) ? Memory.FromJson(JacFiles.ReadText(p)) : new Memory();
        }

        public static void SaveMemory(string key, Memory memory)
        {
            JacFiles.WriteText(Path.Combine(SaveFolder, "memory-" + Safe(key) + ".json"), Json.Write(memory.ToJson()) + "\n");
        }

        /// <summary>Saves a running team (jac-game-team-state/1) under a key.</summary>
        public static void SaveTeam(string key, Team team)
        {
            JacFiles.WriteText(Path.Combine(SaveFolder, "team-" + Safe(key) + ".json"), Json.Write(team.State()) + "\n");
        }

        /// <summary>Restores a team saved with SaveTeam. Returns false when there is no save; throws
        /// ArgumentException ("incompatible save: ...") when the save belongs to a different team.</summary>
        public static bool LoadTeam(string key, Team team)
        {
            string p = Path.Combine(SaveFolder, "team-" + Safe(key) + ".json");
            if (!File.Exists(p)) return false;
            team.Restore(Json.ParseObject(JacFiles.ReadText(p)));
            return true;
        }
    }
}
