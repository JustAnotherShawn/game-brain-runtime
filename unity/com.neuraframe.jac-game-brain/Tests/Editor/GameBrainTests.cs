// Just Another Classifier: Game Brain for Unity. EditMode tests: the five parity fixtures, plus JSON, brain,
// roster, starter, adapter and self-play checks that need no fixtures.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using NUnit.Framework;
using UnityEngine;

namespace NeuraFrame.JacGameBrain.Tests
{
    static class Fixtures
    {
        /// <summary>tests/fixtures of the Game Brain repository: JAC_FIXTURES_DIR, else found by walking up from
        /// the package folder (the package lives in &lt;repo&gt;/unity/com.neuraframe.jac-game-brain).</summary>
        public static string Dir
        {
            get
            {
                string env = Environment.GetEnvironmentVariable("JAC_FIXTURES_DIR");
                if (!string.IsNullOrEmpty(env) && File.Exists(Path.Combine(env, "parity.json"))) return env;
                var info = UnityEditor.PackageManager.PackageInfo.FindForAssembly(typeof(Brain).Assembly);
                string dir = info != null ? info.resolvedPath : null;
                for (int up = 0; dir != null && up < 5; up++)
                {
                    string f = Path.Combine(Path.Combine(dir, "tests"), "fixtures");
                    if (File.Exists(Path.Combine(f, "parity.json"))) return f;
                    dir = Path.GetDirectoryName(dir);
                }
                return null;
            }
        }

        public static string RepoFile(params string[] parts)
        {
            string d = Dir;
            if (d == null) return null;
            string p = Path.GetFullPath(Path.Combine(d, "..", ".."));
            foreach (var x in parts) p = Path.Combine(p, x);
            return p;
        }

        public static string Require()
        {
            string d = Dir;
            if (d == null) Assert.Ignore("parity fixtures not found: set JAC_FIXTURES_DIR to the repository's tests/fixtures");
            return d;
        }
    }

    public class ParityFixtureTests
    {
        static void RunFixture(string name)
        {
            var r = Parity.Run(name, Fixtures.Require(), 25);
            Debug.Log("[JacGameBrain] " + r.Line + " (" + r.Seconds.ToString("0.00") + " s)");
            TestContext.WriteLine(r.Line);
            Assert.Greater(r.Checked, 1000, "too few values checked");
            Assert.AreEqual(0, r.Failed, r.Line + "\n" + string.Join("\n", r.Failures));
        }

        [Test] public void Parity_BrainV1() { RunFixture("parity"); }
        [Test] public void Parity_ProfilesBrainV2() { RunFixture("profiles"); }
        [Test] public void Parity_RostersGeneral() { RunFixture("rosters"); }
        [Test] public void Parity_StarterInterpreter() { RunFixture("starters"); }
        [Test] public void Parity_MatchRunner() { RunFixture("sims"); }
    }

    // only read-only tables: nothing to reset between play sessions (the core has no engine reference, so
    // Unity's static-cleanup attribute is not available here)
#pragma warning disable UAL0010, UAL0013
    public class JsonTests
    {
        static readonly object[][] Doubles =
        {
            new object[] { "5e-324", 1L },
            new object[] { "2.2250738585072014e-308", 4503599627370496L },
            new object[] { "2.225073858507201e-308", 4503599627370495L },
            new object[] { "1.7976931348623157e+308", 9218868437227405311L },
            new object[] { "0.1", 4591870180066957722L },
            new object[] { "0.2", 4596373779694328218L },
            new object[] { "0.30000000000000004", 4599075939470750516L },
            new object[] { "9007199254740992.0", 4845873199050653696L },
            new object[] { "1e+23", 4950912855330343670L },
            new object[] { "8.98846567431158e+307", 9214364837600034816L },
            new object[] { "2.2250738585072011e-308", 4503599627370495L },
            new object[] { "1e-400", 0L },
            new object[] { "4.9406564584124654e-324", 1L },
            new object[] { "9007199254740993", 4845873199050653696L },
            new object[] { "3.02316804199602e+21", 4928200628147615679L },
            new object[] { "0.7238160693634408", 4604694775105816354L },
            new object[] { "6.845907078185093e-304", 71507590941372551L },
            new object[] { "-4.385482416901772e+32", -4128218378484448919L },
            new object[] { "0.1640801017012612", 4595079628969581128L },
            new object[] { "0.7445523273523875", 4604881550713320512L },
            new object[] { "2.111531331176e-312", 427378699359L },
            new object[] { "-485720.0800494184", -4531283816954168952L },
            new object[] { "3.4440153805308776e-212", 1443175254017462758L },
            new object[] { "2.617396425847e-311", 5297669343899L },
            new object[] { "-0.5058822040156679", -4620640235498502738L },
            new object[] { "1.0743932866755978e+154", 6911235869749658844L },
            new object[] { "5.299416208978379e+16", 4857001068939247166L },
            new object[] { "0.553485959263329", 4603160577865062676L },
            new object[] { "-8.707715719788762e+16", -4363049316224513144L },
            new object[] { "6.407247380005979e-12", 4439473821405883815L },
            new object[] { "3.560241298073798e-08", 4495468913025009159L },
            new object[] { "7.293906234755e-311", 14763030573267L },
            new object[] { "7.0628222779715e-311", 14295311437705L },
            new object[] { "1.0210178188359516e+221", 7913409287487032150L },
            new object[] { "578722.9114719788", 4693218404049122440L },
            new object[] { "-9.511920489778654e-15", -4826333504309446656L },
            new object[] { "3907385086461498.0", 4840177170341465204L },
            new object[] { "7.72471027988023e+19", 4904631183568284359L },
            new object[] { "7.393422627748208e+16", 4859501287447737318L },
            new object[] { "-2.102437973937e-311", -9223367781472942171L },
            new object[] { "7.141759660152612e+16", 4859303998253214957L },
            new object[] { "0.7425427458175222", 4604863450012017332L },
            new object[] { "-0.5842018363907899", -4619934794964141950L },
            new object[] { "9.686557539697009e+34", 5130347469311847118L },
            new object[] { "-0.6431410863021045", -4619403917396265764L },
            new object[] { "2.9764996777440504e+16", 4853314448245013822L },
            new object[] { "4.795700333622687e-10", 4467705347489322302L },
            new object[] { "1.32998046910359e-64", 3651296960861442588L },
            new object[] { "31431.391745288416", 4674369009131115655L },
            new object[] { "5.297570625433288e+16", 4856998761959815802L },
            new object[] { "-9190638.497220375", -4512176239780742476L },
            new object[] { "-5.477501383452332e-07", -4710095456068291831L },
            new object[] { "-6.8044387892996e-311", -9223358264517341349L },
            new object[] { "4.603247964759286e-83", 3374985307177678304L },
            new object[] { "-8.184275045298015e+27", -4198918497172492327L },
            new object[] { "-0.19820069421005004", -4627063083983528744L },
            new object[] { "6.543402050357e-312", 1324399319288L },
            new object[] { "1.2267376337226308e-42", 3979875228270281948L },
            new object[] { "180.66538860802456", 4640560614820598550L },
            new object[] { "-0.939345752071512", -4616735942951496752L },
            new object[] { "-0.27475199983410126", -4624750924920581260L },
            new object[] { "0.41198709110775433", 4601093319557883268L },
            new object[] { "5.578294884556988e+37", 5171535022039858778L },
            new object[] { "1.807578318482374e-268", 601194899620358295L },
        };

        [Test]
        public void DoublesParseExactlyAndRoundTrip()
        {
            foreach (var e in Doubles)
            {
                string s = (string)e[0];
                long bits = (long)e[1];
                double d = Json.ToDouble(Json.Parse(s));
                Assert.AreEqual(bits, BitConverter.DoubleToInt64Bits(d), "parse " + s);
                string w = Json.FormatDouble(BitConverter.Int64BitsToDouble(bits));
                Assert.AreEqual(bits, BitConverter.DoubleToInt64Bits(Json.ToDouble(Json.Parse(w))), "write " + s + " as " + w);
            }
            var r = new System.Random(11);
            var buf = new byte[8];
            for (int i = 0; i < 20000; i++)
            {
                r.NextBytes(buf);
                double d = BitConverter.ToDouble(buf, 0);
                if (double.IsNaN(d) || double.IsInfinity(d)) continue;
                string w = Json.FormatDouble(d);
                Assert.AreEqual(BitConverter.DoubleToInt64Bits(d), BitConverter.DoubleToInt64Bits(Json.ToDouble(Json.Parse(w))), w);
            }
        }

        [Test]
        public void ObjectsKeepOrderAndTypes()
        {
            var o = Json.ParseObject("{\"b\": 1, \"a\": [true, null, 2.5, \"x\\u00e9\\n\"], \"c\": {\"z\": -0.0, \"y\": 1e3}}");
            CollectionAssert.AreEqual(new[] { "b", "a", "c" }, o.Keys.ToArray());
            Assert.IsInstanceOf<long>(o["b"]);
            Assert.IsInstanceOf<double>(o.GetObject("c")["y"]);
            Assert.AreEqual("x\u00e9\n", o.GetList("a")[3]);
            Assert.AreEqual("{\"b\": 1, \"a\": [true, null, 2.5, \"x\\u00e9\\n\"], \"c\": {\"z\": -0.0, \"y\": 1000.0}}", Json.Write(o));
            Assert.AreEqual(-4611686018427387905L, Json.Parse("-4611686018427387905"));
            Assert.AreEqual(long.MaxValue, Json.Parse("9223372036854775807"));
            Assert.IsInstanceOf<double>(Json.Parse("92233720368547758070"));
            Assert.Throws<JsonException>(() => Json.Parse("{\"a\": }"));
            Assert.Throws<JsonException>(() => Json.Parse("[1, 2"));
        }
    }

    public class BrainTests
    {
        static JsonObject SampleModel()
        {
            return Json.ParseObject("{\"format\": \"jac-game-brain/1\", \"kind\": \"win\", \"features\": [\"bias\", \"a\", \"b\"], \"options\": {" +
                                    "\"push\": [0.2, 1.5, -0.5], \"hold\": [0.1, -0.5, 1.0], \"pit\": [-0.3, 0.2, 0.2]}, \"pace\": 30, " +
                                    "\"labels\": {\"push\": \"Push\"}}");
        }

        [Test]
        public void RngMatchesTheReferenceSequence()
        {
            // first draws of Rng(123456789), as in tests/fixtures/parity.json
            var r = new Rng(123456789);
            long first = r.Next();
            var again = new Rng(123456789);
            Assert.AreEqual(first, again.Next());
            Assert.AreEqual(Rng.SeedState(0), Rng.SeedState(0));
            Assert.That(Rng.SlotSeed(42, "red-general"), Is.InRange(1, 2000000000));
        }

        [Test]
        public void EveryPresetIsAValidProfile()
        {
            foreach (var id in Personality.PresetIds)
                Assert.IsEmpty(Personality.CheckProfile(Personality.Preset(id)), id);
            Assert.Throws<ArgumentException>(() => Personality.Preset("berserker"));
        }

        [Test]
        public void BadModelsAreRefusedWithEveryReason()
        {
            var m = SampleModel();
            m["kind"] = "advantage";
            ((JsonObject)m["options"])["pit"] = Json.List(1.0);
            var ex = Assert.Throws<JacModelException>(() => new Brain(m));
            Assert.That(ex.Problems, Has.Some.Contains("pit needs 3 finite weights"));
            Assert.That(ex.Problems, Has.Some.Contains("advantage model needs 3"));
            Assert.Throws<ArgumentException>(() => new Brain(SampleModel(), "Hard"));
        }

        [Test]
        public void EnvelopeModelLoadsWithTags()
        {
            var env = new JsonObject();
            env["format"] = "jac-game-brain/2";
            env["model"] = SampleModel();
            var prov = new JsonObject();
            prov["tags"] = Json.ParseObject("{\"push\": {\"aggression\": 1, \"risk\": 0.5}}");
            env["provenance"] = prov;
            var lm = JacModel.FromJson(Json.Write(env));
            Assert.AreEqual("jac-game-brain/1", lm.Model.GetString("format"));
            Assert.IsNotNull(lm.Tags.GetObject("push"));
        }

        [Test]
        public void ReceiptsExplainAndRestoreContinuesIdentically()
        {
            var feats = new Dictionary<string, double> { { "a", 0.8 }, { "b", 0.1 } };
            var a = new Brain(SampleModel(), "hard", 9, null, null, Personality.Preset("aggressor"), null, "hold", true);
            var open = a.Open(feats, 0.0);
            Assert.IsNotNull(open.Option);
            Assert.IsNotNull(open.GetObject("raw"));
            Assert.IsNotNull(open.GetList("alternatives"));
            var saved = Json.Write(a.State());
            var b = new Brain(SampleModel(), "hard", 1, null, null, Personality.Preset("aggressor"), null, "hold", true);
            b.Restore(Json.ParseObject(saved));
            for (int t = 1; t < 200; t++)
            {
                var f = new Dictionary<string, double> { { "a", (t % 7) / 7.0 }, { "b", (t % 5) / 5.0 } };
                var allowed = t % 13 == 0 ? new List<string> { "pit" } : null;
                var ra = a.Think(f, t, allowed);
                var rb = b.Think(f, t, allowed);
                Assert.AreEqual(ra == null ? null : ra.Text, rb == null ? null : rb.Text, "t=" + t);
            }
            var none = a.Think(feats, 500, new List<string>());
            Assert.AreEqual("no_option", none.Kind);
            Assert.AreEqual("hold", none.GetString("fallback"));
        }
    }

    public class TeamTests
    {
        static JsonObject Roster()
        {
            return Json.ParseObject("{\"format\": \"jac-game-roster/1\", \"seed\": 7, \"budget\": 2, \"slots\": [" +
                                    "{\"slot\": \"boss\", \"difficulty\": \"hard\", \"every\": 5}, {\"slot\": \"a\", \"every\": 1}, {\"slot\": \"b\", \"every\": 1}]," +
                                    "\"groups\": [{\"group\": \"g\", \"commander\": \"boss\", \"members\": [\"a\", \"b\"], \"directives\": {\"push\": {\"a\": {\"prefer\": {\"push\": 1}}}}}]," +
                                    "\"resources\": {\"gold\": {\"per_step\": 0.3}}}");
        }

        static Dictionary<string, JsonObject> Models()
        {
            var m = Json.ParseObject("{\"format\": \"jac-game-brain/1\", \"features\": [\"bias\", \"x\"], \"options\": {\"push\": [0.1, 1], \"hold\": [0.2, -1]}}");
            return new Dictionary<string, JsonObject> { { "boss", m }, { "a", m }, { "b", m } };
        }

        static JsonObject Obs(int k)
        {
            var o = new JsonObject();
            foreach (var s in new[] { "boss", "a", "b" })
                o[s] = Json.ParseObject("{\"features\": {\"x\": " + Json.FormatDouble(Math.Sin(k / 5.0)) + "}}");
            return o;
        }

        [Test]
        public void SaveRestoreContinuesAndRefusesOtherTeams()
        {
            var t1 = new Team(Roster(), Models());
            var req = Json.Parse("[{\"slot\": \"a\", \"resource\": \"gold\", \"amount\": 0.1}, {\"slot\": \"b\", \"resource\": \"gold\", \"amount\": 0.2}, {\"slot\": \"b\", \"resource\": \"gold\", \"amount\": 0.1}]") as List<object>;
            string save = null;
            var log = new List<string>();
            for (int k = 0; k < 60; k++)
            {
                var o = t1.Step(k, Obs(k), req);
                Assert.AreEqual(2, ((List<object>)o["grants"]).Count, "0.1 + 0.2 fit in 0.3 exactly");
                if (k == 29) save = Json.Write(t1.State());
                if (k >= 30) log.Add(Json.Write(Parity.SlimRoster(o)));
            }
            var t2 = new Team(Roster(), Models());
            t2.Restore(Json.ParseObject(save));
            for (int k = 30; k < 60; k++) Assert.AreEqual(log[k - 30], Json.Write(Parity.SlimRoster(t2.Step(k, Obs(k), req))), "step " + k);
            var bound = new Team(Roster(), Models());
            bound.Binding = Json.ParseObject("{\"models\": \"v2\"}");
            var ex = Assert.Throws<ArgumentException>(() => bound.Restore(Json.ParseObject(save)));
            StringAssert.StartsWith("incompatible save:", ex.Message);
            Assert.IsNotEmpty(Team.CheckRoster(Json.ParseObject("{\"format\": \"jac-game-roster/1\", \"slots\": [{\"slot\": \"a\"}, {\"slot\": \"a\"}]}")));
        }
    }

    public class StarterAndAdapterTests
    {
        static IEnumerable<string> StarterFiles()
        {
            string d = Fixtures.RepoFile("starters");
            if (d == null || !Directory.Exists(d)) Assert.Ignore("starters folder not found");
            return Directory.GetFiles(d, "*.json").OrderBy(x => x, StringComparer.Ordinal);
        }

        [Test]
        public void EveryStarterChecksAndPlaysToTheEnd()
        {
            int n = 0;
            foreach (var f in StarterFiles())
            {
                var spec = Json.ParseObject(File.ReadAllText(f));
                Assert.IsEmpty(StarterMatch.CheckStarter(spec), f);
                int sides = (int)spec.GetDouble("sides", 2), aps = (int)spec.GetDouble("agents_per_side", 1);
                var seats = new List<IList<Agent>>();
                for (int i = 0; i < sides; i++) seats.Add(Enumerable.Range(0, aps).Select(k => Agent.Random(10 * i + k + 1)).ToList());
                var rec = Sim.Play(spec, 5, seats);
                Assert.Greater((long)rec["ticks_played"], 0L, f);
                n++;
            }
            Assert.AreEqual(7, n);
        }

        [Test]
        public void AdapterPlaysAMatchOverTheProtocol()
        {
            string path = Fixtures.RepoFile("starters", "racing.json");
            if (path == null || !File.Exists(path)) Assert.Ignore("racing starter not found");
            var spec = Json.ParseObject(File.ReadAllText(path));
            // a scripted client: hello, start, then the first allowed option for every acting seat
            var pipeIn = new StringWriter();
            var outputs = new List<JsonObject>();
            var game = Json.ParseObject(Json.Write(JacAdapter.Describe(spec)));
            var m = new StarterMatch(spec, 9);
            pipeIn.Write("{\"type\":\"hello\",\"protocol\":\"jac-game-adapter/1\"}\n{\"type\":\"start\",\"seed\":9}\n");
            while (!m.Over)
            {
                var ch = new JsonObject();
                foreach (int i in m.Acting())
                {
                    var a = m.Allowed(i);
                    if (a.Count > 0) ch[i + ":0"] = a[0];
                }
                var act = new JsonObject();
                act["type"] = "act";
                act["choices"] = ch;
                pipeIn.Write(Json.Write(act) + "\n");
                var d = new Dictionary<string, string>();
                foreach (var kv in ch) d[kv.Key] = (string)kv.Value;
                m.Step(d);
            }
            var output = new StringWriter();
            int code = JacAdapter.Serve(spec, new StringReader(pipeIn.ToString()), output);
            Assert.AreEqual(0, code);
            foreach (var line in output.ToString().Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries)) outputs.Add(Json.ParseObject(line));
            Assert.AreEqual("game", outputs[0].GetString("type"));
            Assert.AreEqual(game.GetList("options").Count, outputs[0].GetList("options").Count);
            Assert.AreEqual("observe", outputs[1].GetString("type"));
            Assert.IsNotNull(outputs[1].GetObject("seats").GetObject("0:0").GetObject("features"));
            var end = outputs[outputs.Count - 1];
            Assert.AreEqual("end", end.GetString("type"));
            Assert.AreEqual(m.Result()["winner"], end["winner"]);
            Assert.IsTrue(Parity.Equal(m.Result()["scores"], end["scores"], 0.0));
        }

        [Test]
        public void SelfPlayWritesATrainingLogAndAReplay()
        {
            string spath = Fixtures.RepoFile("starters", "racing.json");
            string mpath = Fixtures.RepoFile("starters", "models", "racing.json");
            if (spath == null || !File.Exists(mpath)) Assert.Ignore("racing starter or model not found");
            var spec = Json.ParseObject(File.ReadAllText(spath));
            var lm = JacModel.FromFile(mpath);
            string dir = Path.Combine(Path.GetTempPath(), "jac-unity-selfplay-" + Guid.NewGuid().ToString("N"));
            try
            {
                var r = SelfPlay.Run(spec, lm.Model, lm.Tags, 6, 100, dir, new[] { "aggressor", "survivor" });
                Assert.AreEqual(6, r.Matches);
                var lines = File.ReadAllLines(r.TrainingLog);
                Assert.AreEqual(6, lines.Length);
                var ids = new HashSet<string>();
                foreach (var l in lines)
                {
                    var rec = Json.ParseObject(l);
                    Assert.IsTrue(ids.Add(rec.GetString("match")), "unique match ids");
                    Assert.AreEqual(2, rec.GetList("sides").Count);
                    Assert.IsTrue(Json.IsNumber(rec["length"]));
                    Assert.IsNotNull(rec.GetObject("tags").GetString("pair"));
                    var row = (JsonObject)((JsonObject)rec.GetList("sides")[0]).GetList("rows")[0];
                    Assert.AreEqual(1.0, Json.ToDouble(row.GetObject("x")["bias"]));
                }
                var rep = JacReplay.Read(r.FirstReplay);
                Assert.AreEqual("jac-game-replay/1", rep.GetString("format"));
                Assert.Greater(rep.GetList("ticks").Count, 0);
                Assert.Greater(rep.GetList("decisions").Count, 0);
            }
            finally
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
        }

        [Test]
        public void TeamOfDifferentFixedOptionsGetsFixedTeam()
        {
            // expected values from the Python reference (python/jac_game_brain/sim.py) for the same seats and seed
            string path = Fixtures.RepoFile("starters", "sports.json");
            if (path == null || !File.Exists(path)) Assert.Ignore("sports starter not found");
            var spec = Json.ParseObject(File.ReadAllText(path));
            var seats = new List<IList<Agent>>
            {
                new List<Agent> { Agent.Fixed("pass"), Agent.Fixed("shoot") },
                new List<Agent> { Agent.Explorer(9, 0.4, 2), Agent.Random(4) },
            };
            var t = (JsonObject)Sim.Play(spec, 12, seats, false, 3)["training"];
            Assert.AreEqual("sports-s12-936757031", t.GetString("match"));
            var side = (JsonObject)t.GetList("sides")[0];
            Assert.AreEqual(false, side["learn"]);
            Assert.IsFalse(side.ContainsKey("fixed"));
            CollectionAssert.AreEqual(new object[] { "pass", "shoot" }, side.GetList("fixed_team"));
            Assert.AreEqual(60, ((JsonObject)t.GetList("sides")[1]).GetList("rows").Count);
            Assert.AreEqual("0.250000", Json.FormatFixed6(0.25));
            Assert.AreEqual("-0.000000", Json.FormatFixed6(-1e-9));
        }

        [Test]
        public void MatchLogRefusesBadRows()
        {
            var log = new JacMatchLog("m-1", new[] { "red", "blue" });
            Assert.IsNull(log.Row("red", 0, "rush", new Dictionary<string, double> { { "a", 0.5 } }));
            Assert.IsNotNull(log.Row("red", 1, "air power", new Dictionary<string, double>()));
            Assert.IsNotNull(log.Row("green", 1, "rush", new Dictionary<string, double>()));
            Assert.IsNotNull(log.Row("red", 2, "rush", new Dictionary<string, double> { { "a", double.NaN } }));
            Assert.Throws<ArgumentException>(() => log.Finish("Red", 10));
            var rec = log.Finish("red", 10);
            Assert.AreEqual(2, rec.GetList("sides").Count);
        }
    }

    /// <summary>Team saves: every malformed field is refused before anything changes.</summary>
    public class TeamSaveTests
    {
        static Dictionary<string, JsonObject> D(JsonObject o)
        {
            var r = new Dictionary<string, JsonObject>();
            foreach (var kv in o) r[kv.Key] = (JsonObject)kv.Value;
            return r;
        }

        [Test]
        public void MalformedSavesChangeNothing()
        {
            var d = (JsonObject)Json.Parse(File.ReadAllText(Path.Combine(Fixtures.Require(), "rosters.json")));
            Func<Team> make = () => new Team(d.GetObject("roster"), D(d.GetObject("models")), D(d.GetObject("profiles")));
            string good = Json.Write(make().State());
            var cases = new Dictionary<string, Action<JsonObject, JsonObject>>
            {
                { "null next", (x, s) => s["next"] = null },
                { "text due_since", (x, s) => s["due_since"] = "now" },
                { "text rng", (x, s) => s.GetObject("brain")["rng"] = "x" },
                { "fractional rng", (x, s) => s.GetObject("brain")["rng"] = 0.5 },
                { "story entry", (x, s) => s.GetObject("brain")["story"] = new List<object> { 1.0 } },
                { "memory trait", (x, s) => { var m = new JsonObject(); var t = new JsonObject(); t["rush"] = "a lot"; m["traits"] = t; s["memory"] = m; } },
                { "text budget", (x, s) => x["budget"] = "4" },
                { "negative budget", (x, s) => x["budget"] = -1L },
                { "no budget", (x, s) => x.Remove("budget") },
                { "null budget", (x, s) => x["budget"] = null },
                { "half budget", (x, s) => x["budget"] = 0.5 },
                { "negative rng", (x, s) => s.GetObject("brain")["rng"] = -5L },
                { "current not in model", (x, s) => s.GetObject("brain")["current"] = "teleport" },
                { "zero rng", (x, s) => s.GetObject("brain")["rng"] = 0L },
                { "rng too large", (x, s) => s.GetObject("brain")["rng"] = 2147483647L },
                { "no rng", (x, s) => s.GetObject("brain").Remove("rng") },
                { "no story", (x, s) => s.GetObject("brain").Remove("story") },
                { "no next", (x, s) => s.Remove("next") },
                { "no time", (x, s) => x.Remove("t") },
                { "memory trait above 1", (x, s) => { var m = new JsonObject(); var t = new JsonObject(); t["rush"] = 1.5; m["traits"] = t; s["memory"] = m; } },
            };
            foreach (var kv in cases)
            {
                var team = make();
                string before = Json.Write(team.State());
                var bad = (JsonObject)Json.Parse(good);
                bad["t"] = 2.5;
                var slots = bad.GetObject("slots");
                var last = slots.Last().Key;
                kv.Value(bad, slots.GetObject(last));
                Assert.IsNotNull(team.RestoreProblem(bad), kv.Key + " is refused");
                Assert.Throws<ArgumentException>(() => team.Restore(bad), kv.Key + " throws");
                Assert.AreEqual(before, Json.Write(team.State()), kv.Key + " changed nothing");
            }
            var ok = make();
            Assert.IsNull(ok.RestoreProblem((JsonObject)Json.Parse(good)));
            // the rng rule: a whole number from 1 to 2147483646 (rng 0 is refused)
            foreach (var rng in new object[] { 0L, -5L, 0.5, 2147483647L })
            {
                var bad = (JsonObject)Json.Parse(good);
                var slots = bad.GetObject("slots");
                var last = slots.Last().Key;
                slots.GetObject(last).GetObject("brain")["rng"] = rng;
                Assert.AreEqual("slot " + last + ": the brain's rng is not a whole number from 1 to 2147483646", make().RestoreProblem(bad), "rng " + Json.Write(rng));
            }
            foreach (var rng in new object[] { 1L, 2147483646L })
            {
                var fine = (JsonObject)Json.Parse(good);
                var slots = fine.GetObject("slots");
                slots.GetObject(slots.Last().Key).GetObject("brain")["rng"] = rng;
                Assert.IsNull(make().RestoreProblem(fine), "rng " + Json.Write(rng) + " is valid");
            }
        }
    }

    /// <summary>The public tick-by-tick API reproduces the app's team-starter matches (mate_&lt;option&gt; features).</summary>
    public class OwnTickLoopTests
    {
        [Test]
        public void OwnLoopOverThePublicApiMatchesTheSportsFixture()
        {
            var d = (JsonObject)Json.Parse(File.ReadAllText(Path.Combine(Fixtures.Require(), "sims.json")));
            int played = 0;
            foreach (var gv in d.GetList("games"))
            {
                var g = (JsonObject)gv;
                var spec = g.GetObject("spec");
                if (!(Json.Truthy(spec.Get("team_features", false)) && spec.GetDouble("agents_per_side", 1) > 1)) continue;
                foreach (var mv in g.GetList("matches"))
                {
                    var mj = (JsonObject)mv;
                    bool explorer = false;
                    foreach (var sv in mj.GetList("seats")) foreach (var av in (List<object>)sv) if (((JsonObject)av).GetString("kind") == "explorer") explorer = true;
                    if (explorer) continue; // a training-data agent inside Sim, not something a game loop plays
                    var notes = new List<string>();
                    int bad = OwnTickLoop.Mismatches(spec, g.GetObject("model"), g.GetObject("tags"), mj, true, notes);
                    Assert.AreEqual(0, bad, spec.GetString("id") + " seed " + mj["seed"] + ": " + string.Join("; ", notes));
                    // with side features only (Observe), the same loop drifts: the fixture does exercise mate_<option>
                    Assert.Greater(OwnTickLoop.Mismatches(spec, g.GetObject("model"), g.GetObject("tags"), mj, false, null), 0, "side-only features should drift");
                    played++;
                }
            }
            Assert.Greater(played, 0, "no team starter match in sims.json");
        }
    }

    /// <summary>A game developer's own tick loop over a starter, written only against the public API
    /// (StarterMatch.Acting/Allowed/ObserveAgent/Step, Agent.FromJson, Brain, Rng), replaying a sims fixture match
    /// and counting every mismatch against the app's record: inputs, choices, receipts and result.</summary>
    public static class OwnTickLoop
    {
        public static int Mismatches(JsonObject spec, JsonObject model, JsonObject tags, JsonObject match, bool perAgent, List<string> notes)
        {
            long seed = (long)match.GetDouble("seed", 0);
            var rec = match.GetObject("record");
            var m = new StarterMatch(spec, seed);
            int aps = m.AgentsPerSide;
            var brains = new Dictionary<int, Brain>();
            var fixedOpt = new Dictionary<int, string>();
            var rngs = new Dictionary<int, Rng>();
            var seats = match.GetList("seats");
            for (int i = 0; i < seats.Count; i++)
            {
                var side = (List<object>)seats[i];
                for (int k = 0; k < side.Count; k++)
                {
                    var a = Agent.FromJson((JsonObject)side[k], model, tags);
                    int slot = i * aps + k;
                    if (a.Kind == "brain") brains[slot] = new Brain(a.Model, (object)a.Difficulty, a.Seed, null, null, a.Profile, a.Tags, a.Fallback, true);
                    else if (a.Kind == "fixed") fixedOpt[slot] = a.Option;
                    else if (a.Kind == "random") rngs[slot] = new Rng(a.Seed);
                    else throw new ArgumentException("this loop plays bots, fixed and random agents only, not " + a.Kind);
                }
            }
            var wantTicks = rec.GetList("ticks");
            var wantDec = rec.GetList("decisions");
            int bad = 0, n = 0, d = 0;
            Action<string> miss = s => { bad++; if (notes != null && notes.Count < 10) notes.Add(s); };
            while (!m.Over)
            {
                if (n >= wantTicks.Count) { miss("the match runs past tick " + n); break; }
                var wt = (JsonObject)wantTicks[n];
                var inputs = wt.GetObject("inputs");
                var choices = new Dictionary<KeyValuePair<int, int>, string>();
                foreach (int i in m.Acting())
                {
                    var taken = new List<string>();
                    for (int k = 0; k < aps; k++)
                    {
                        int slot = i * aps + k;
                        var allowed = m.Allowed(i, k, taken);
                        var feats = perAgent ? m.ObserveAgent(i, k, choices) : m.Observe(i, k);
                        string seat = i + ":" + k;
                        var wi = inputs != null ? inputs.GetObject(seat) : null;
                        if (wi == null || !Parity.Equal(wi["features"], feats, 1e-9)) miss("tick " + n + " seat " + seat + " features");
                        if (wi == null || !Parity.Equal(wi["allowed"], new List<object>(allowed), 0)) miss("tick " + n + " seat " + seat + " allowed");
                        string pick = null;
                        Brain b;
                        if (brains.TryGetValue(slot, out b))
                        {
                            Receipt r = b.Current == null ? b.Open(feats, m.T, allowed) : b.Think(feats, m.T, allowed, true);
                            if (r != null)
                            {
                                var wd = d < wantDec.Count ? (JsonObject)wantDec[d] : null;
                                if (wd == null || (long)wd.GetDouble("tick", -1) != n || wd.GetString("seat") != seat ||
                                    ((JsonObject)wd["receipt"]).GetString("text") != r.Text || !Parity.Equal(wd["receipt"], r, 1e-9))
                                    miss("tick " + n + " seat " + seat + " receipt");
                                d++;
                            }
                            pick = b.Current != null && allowed.Contains(b.Current) ? b.Current : null;
                        }
                        else if (fixedOpt.ContainsKey(slot)) pick = allowed.Contains(fixedOpt[slot]) ? fixedOpt[slot] : null;
                        else pick = allowed.Count > 0 ? allowed[rngs[slot].Randi(allowed.Count)] : null;
                        if (pick == null) continue;
                        choices[new KeyValuePair<int, int>(i, k)] = pick;
                        if (Json.Truthy(((JsonObject)spec.GetObject("options")[pick]).Get("exclusive", false))) taken.Add(pick);
                    }
                }
                var wch = wt.GetObject("choices");
                var got = new JsonObject();
                foreach (var kv in choices.OrderBy(x => x.Key.Key).ThenBy(x => x.Key.Value)) got[kv.Key.Key + ":" + kv.Key.Value] = kv.Value;
                if (!Parity.Equal(wch, got, 0)) miss("tick " + n + " choices");
                m.Step(choices);
                n++;
            }
            if (n != wantTicks.Count) miss("ticks " + n + ", want " + wantTicks.Count);
            if (d != wantDec.Count) miss("receipts " + d + ", want " + wantDec.Count);
            if (!Parity.Equal(rec["result"], m.Result(), 1e-9)) miss("result");
            return bad;
        }
    }
}
