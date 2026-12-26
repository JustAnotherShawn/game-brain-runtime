// Just Another Classifier Game Brain: the runtime core for Unreal Engine (plain C++17, no engine types).
//
// A line-for-line port of the Python reference (python/jac_game_brain/): the generator, memory, models, brains
// (jac-game-brain/1 and personality mode), personalities (jac-game-profile/1), rosters and the General
// (jac-game-roster/1, jac-game-team-state/1), the starter interpreter (jac-game-starter/1), the match runner with its
// replays (jac-game-replay/1) and training logs (trainer format). tests/fixtures/*.json must replay exactly.
#pragma once

#include "JacJson.h"

// Strict IEEE arithmetic for every core source (each includes this header first): the same model, seed and features
// must give the same decisions on every platform, so no fused multiply-adds or reassociation, whatever the compiler's
// floating point mode (game builds often use fast math).
#if defined(__clang__)
#pragma clang fp contract(off) reassociate(off)
#elif defined(_MSC_VER)
#pragma float_control(precise, on)
#pragma fp_contract(off)
#elif defined(__GNUC__)
#pragma GCC optimize("fp-contract=off")
#endif

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace jacgb
{

extern const char* const BrainFormat;        // jac-game-brain/1
extern const char* const BrainFormatV2;      // jac-game-brain/2 (an envelope: {format, model, provenance, ...})
extern const char* const ProfileFormat;      // jac-game-profile/1
extern const char* const RosterFormat;       // jac-game-roster/1
extern const char* const TeamStateFormat;    // jac-game-team-state/1
extern const char* const StarterFormat;      // jac-game-starter/1
extern const char* const ReplayFormat;       // jac-game-replay/1
extern const char* const AdapterProtocol;    // jac-game-adapter/1
extern const char* const RuntimeVersion;

constexpr uint64_t RngM = 2147483647ULL;  // 2^31 - 1
constexpr double PaceBase = 1200.0;
constexpr size_t StoryMax = 64;
constexpr long long ResourceUnits = 1000000;
// The largest amount, per-step limit and budget: every runtime counts it exactly.
constexpr double ResourceLimit = 1000000000.0;
// Times are compared with this tolerance (one billionth of a second), in every runtime, so a due time that is a sum
// of fractions (0.1 + 0.2) does not slip one step past the moment it was meant for.
constexpr double TimeEps = 1e-9;
constexpr double DirectiveMax = 0.25;

// Every problem the runtime reports (an unusable model, profile, roster or specification, bad features).
struct Error : std::runtime_error
{
	using std::runtime_error::runtime_error;
};

using StringList = std::vector<std::string>;

JACGAMEBRAIN_API std::string JoinStrings(const StringList& Items, const std::string& Sep);
JACGAMEBRAIN_API bool Contains(const StringList& Items, const std::string& Item);
// Python's str() and repr() of a JSON value, for messages worded exactly as the reference words them.
JACGAMEBRAIN_API std::string PyStr(const Value& V);
JACGAMEBRAIN_API std::string PyRepr(const Value& V);

// -- generator ------------------------------------------------------------------------------------------------

JACGAMEBRAIN_API uint64_t SeedState(long long Seed);
// A slot's own seed from a roster seed and its id: a polynomial hash over the UTF-8 bytes of "<seed>:<slot>".
JACGAMEBRAIN_API long long SlotSeed(long long RosterSeed, const std::string& Slot);

class JACGAMEBRAIN_API Rng
{
public:
	explicit Rng(long long Seed = 1) : S(SeedState(Seed)) {}
	uint64_t Next() { S = (S * 48271ULL) % RngM; return S; }
	double Randf() { return static_cast<double>(Next()) / static_cast<double>(RngM); }
	uint64_t Randi(uint64_t N) { return Next() % N; }
	uint64_t S;
};

// -- memory -----------------------------------------------------------------------------------------------------

// What the player did in recent matches: a rolling average per trait (0..1).
struct JACGAMEBRAIN_API Memory
{
	long long Matches = 0;
	std::map<std::string, double> Traits;

	Memory() = default;
	explicit Memory(const Value& Data);
	void Remember(const Value& TraitValues, double Weight = 0.35);
	Value ToJson() const;
	double Trait(const std::string& Name) const;
};

// -- models -----------------------------------------------------------------------------------------------------

struct JACGAMEBRAIN_API Model
{
	Value Raw;                                       // the jac-game-brain/1 object
	Value Envelope;                                  // the jac-game-brain/2 envelope it came in, or null
	StringList Features;
	StringList Ids;                                  // option ids, sorted by code point
	std::map<std::string, std::vector<double>> Weights;
	std::map<std::string, std::string> Labels;
	std::map<std::string, double> Prior;
	std::map<std::string, double> Offset;
	std::vector<double> ValueWeights;
	bool Advantage = false;
	double Pace = PaceBase;
	Value Tags;                                      // model["tags"], else the envelope's provenance tags, else {}
	Value Counters;                                  // model["counters"], else []

	// Problems that make a jac-game-brain/1 object unusable, as sentences (the reference's check_model).
	static StringList Problems(const Value& M);
	// Loads a model object or a jac-game-brain/2 envelope; throws Error("unusable model: ...").
	static std::shared_ptr<const Model> Load(const Value& Json);
	static std::shared_ptr<const Model> LoadText(const std::string& Text);
	static std::shared_ptr<const Model> LoadFile(const std::string& Path);

	const std::string& Label(const std::string& Oid) const;
};

// -- styles and personalities ------------------------------------------------------------------------------------

struct JACGAMEBRAIN_API Style
{
	double RethinkEvery = 40.0;
	double Commit = 150.0;
	double Margin = 0.05;
	std::string Opening = "best";
	double FairFloor = 0.3;
	double Wildcard = 0.3;
	double Reach = 0.3;
	double Temperature = 0.06;
	bool UseMemory = false;

	static bool IsPreset(const std::string& Name);
	static Style Preset(const std::string& Name);
	void Update(const Value& Table);   // a legacy style table: the keys it names replace these
	Value ToJson() const;
};

// Per option, a personality's lean and where it comes from ({"aggression": x, "risk": y, "prefer": z, ...}).
struct JACGAMEBRAIN_API Parts
{
	std::vector<std::pair<std::string, double>> Items;  // insertion order, like a Python dict
	void Set(const std::string& Key, double V);
	const double* Get(const std::string& Key) const;
	double Sum() const;
	bool Empty() const { return Items.empty(); }
	Value ToJson() const;
};

struct JACGAMEBRAIN_API Adjust
{
	double Total = 0.0;
	Parts PartsOf;
};

namespace Personality
{
JACGAMEBRAIN_API const StringList& TraitNames();
JACGAMEBRAIN_API const StringList& PresetIds();
JACGAMEBRAIN_API Value Preset(const std::string& Id);        // a fresh, editable profile
JACGAMEBRAIN_API StringList Problems(const Value& Profile, const std::set<std::string>* OptionIds);
JACGAMEBRAIN_API std::map<std::string, double> TraitsOf(const Value& Profile);
JACGAMEBRAIN_API Style Apply(const Style& Base, const Value& Profile, bool DifficultyMemory);
JACGAMEBRAIN_API std::map<std::string, Adjust> Adjustments(const Value& Profile, const Value& Tags, const StringList& Pool);
// A profile from JSON text, a preset name, or a jac-game-profile/1 object.
JACGAMEBRAIN_API Value Resolve(const std::string& TextOrPreset);
} // namespace Personality

// -- brains -----------------------------------------------------------------------------------------------------

struct JACGAMEBRAIN_API BrainConfig
{
	std::string Difficulty = "normal";   // easy, normal or hard (with a profile, this is the difficulty)
	Value StyleTable;                    // a legacy style table instead of Difficulty (no profile), or null
	long long Seed = 1;
	bool HasMemory = false;
	Memory MemoryData;
	Value Counters;                      // null: the model's counters
	Value Profile;                       // null: no personality (jac-game-brain/1 behavior)
	Value Tags;                          // null: the model's tags
	Value Fallback;                      // the game's safe option when nothing is allowed, or null
	bool Trace = false;                  // keep every receipt (the story keeps the last 64)
};

class JACGAMEBRAIN_API Brain
{
public:
	Brain(std::shared_ptr<const Model> InModel, const BrainConfig& Config);

	const std::string& Label(const std::string& Oid) const { return M->Label(Oid); }
	std::vector<double> FeatureVector(const Value& Features) const;
	// Chance of winning from here for every allowed option (sorted ids); Allowed null means every option.
	std::map<std::string, double> Score(const Value& Features, const StringList* Allowed) const;

	// The opening choice: returns its receipt (receipt["option"]).
	Value Open(const Value& Features, double Now, const StringList* Allowed);
	// Call often; it re-reads only every rethink_every seconds. Returns a receipt when it changes option, else null.
	Value Think(const Value& Features, double Now, const StringList* Allowed, bool CanSwitch = true);

	std::map<std::string, double> Utility(const std::map<std::string, double>& Scores) const;
	void SetExtra(const std::map<std::string, double>* InExtra, const std::map<std::string, Parts>* InParts);

	Value State() const;
	void Restore(const Value& D);

	std::shared_ptr<const Model> M;
	StringList Ids;
	Value Profile;
	std::string Difficulty;
	Style St;
	Value Tags;
	bool HasAdjust = false;
	std::map<std::string, Adjust> Adj;
	Value Fallback;
	bool Tracing = false;
	std::vector<Value> TraceLog;
	Value LastCheck;
	bool HasExtra = false;
	std::map<std::string, double> Extra;
	bool HasExtraParts = false;
	std::map<std::string, Parts> ExtraParts;
	Rng R;
	bool HasMemory = false;
	Memory Mem;
	Value Counters;
	bool HasCurrent = false;
	std::string Current;
	double LastSwitch = -1e9;
	double NextThink = 0.0;
	std::vector<Value> Story;

	Value CurrentValue() const { return HasCurrent ? Value(Current) : Value(); }

private:
	Value Forced(const Value& Features, double Now, const StringList* Allowed);
	void LookAtUnlock();
	std::string PickOpening(const std::map<std::string, double>& Scores, const StringList& Pool);
	std::string Sample(const std::map<std::string, double>& Scores, const StringList& Pool, double Temp);
	std::string Weighted(const StringList& Pool, const std::map<std::string, double>& Util, double Temp);
	bool MemoryCounter(const StringList& Pool, bool WithProfile, std::string& OutOption, std::string& OutNote);
	void Keep(const Value& Rec);
	Value& Explain(Value& Rec, const std::map<std::string, double>& Scores, const std::map<std::string, double>& Util,
		const std::string& Why);
	Value NoOption(double Now, const std::map<std::string, double>& Scores);
	Value OpenP(const Value& Features, double Now, const StringList* Allowed);
	Value ThinkP(const Value& Features, double Now, const StringList* Allowed, bool CanSwitch);
	double TraitValue(const std::string& Name) const;
	void SetCurrent(const std::string& Oid) { HasCurrent = true; Current = Oid; }
};

// -- rosters and the General ------------------------------------------------------------------------------------

JACGAMEBRAIN_API StringList CheckRoster(const Value& Roster);
JACGAMEBRAIN_API long long Units(double V);
// An amount as it is counted: the nearest whole number of millionths (what a grant reports and the budget spends).
JACGAMEBRAIN_API double Counted(double V);
// Whether an amount is a whole number of millionths, give or take one step of floating-point noise.
JACGAMEBRAIN_API bool WholeUnits(double V);
JACGAMEBRAIN_API std::string RequestProblem(const Value& Rq);

struct JACGAMEBRAIN_API TeamInputs
{
	std::map<std::string, std::shared_ptr<const Model>> Models;
	std::map<std::string, Value> Profiles;
	std::map<std::string, Value> Tags;
	std::map<std::string, Value> Memories;
	std::map<std::string, Value> Counters;
};

class JACGAMEBRAIN_API Team
{
public:
	// Budget: null uses the roster's budget.
	Team(const Value& Roster, const TeamInputs& Inputs, const Value& Budget = Value());
	// A team owns its brains: it can be moved but not copied (stated here because an exported class needs it).
	Team(const Team&) = delete;
	Team& operator=(const Team&) = delete;
	Team(Team&&) = default;
	Team& operator=(Team&&) = default;

	// obs: {slot: {"features": ..., "allowed": [...], "can_switch": bool}}; requests: [{slot, resource, amount, priority}].
	Value Step(double Now, const Value& Obs, const Value& Requests);
	Value State() const;
	void Restore(const Value& D);                    // throws Error("incompatible save: ...")
	std::string RestoreProblem(const Value& D) const;
	Brain* Find(const std::string& Slot);

	Value Binding;  // set by the host: the resolved versions this team was built from

	struct SlotState
	{
		Value Spec;
		std::unique_ptr<Brain> B;
		double Next = 0.0;
		bool HasDue = false;
		double DueSince = 0.0;
	};

	Value Roster;
	Value BudgetV;
	bool BudgetGiven = false;
	std::map<std::string, SlotState> Slots;
	std::map<std::string, std::string> Parent;      // member -> commander
	std::map<std::string, Value> GroupOf;           // member -> its group
	std::map<std::string, Value> Directive;         // member -> {"from", "directive"} or {"from", "expired"}, or null
	double T = 0.0;
	Value Obs;

private:
	int Depth(std::string Sid) const;
	double Priority(const std::string& Sid) const;
	void ApplyDirective(const std::string& Member);
	void Grant(const Value& Requests, Value& Grants, Value& Refused) const;
};

// -- starter games ----------------------------------------------------------------------------------------------

JACGAMEBRAIN_API StringList CheckStarter(const Value& Spec);

struct JACGAMEBRAIN_API Starter
{
	Value Spec;
	std::string Id;
	std::string Name;
	int Sides = 2;
	int AgentsPerSide = 1;
	double Tick = 1.0;
	double Length = 60.0;
	StringList OptionIds;      // sorted
	StringList FeatureNames;   // the observations' feature names, in order

	// Checks and keeps a specification; throws Error("unusable starter: ...").
	static std::shared_ptr<const Starter> Compile(const Value& Spec);
	static std::shared_ptr<const Starter> CompileText(const std::string& Text);
	static std::shared_ptr<const Starter> CompileFile(const std::string& Path);
};

using Seat = std::pair<int, int>;  // (side, agent)
using Choices = std::map<Seat, std::string>;

class JACGAMEBRAIN_API StarterMatch
{
public:
	StarterMatch(std::shared_ptr<const Starter> InGame, long long Seed);

	double Ev(const Value& E, int I);
	Value Observe(int I, int K = 0);
	// What agent K of side I sees, exactly as the match runner gives it: the side's observations (evaluated once per side
	// per tick) and, in a starter with team_features and more than one agent per side, mate_<option> for every option:
	// how many teammates hold it, counting this tick's choice (in ThisTick) for teammates before K and last tick's
	// submitted choice for teammates after K. ThisTick holds the choices made so far this tick (the map given to Step).
	Value ObserveAgent(int I, int K, const Choices& ThisTick);
	bool TeamFeatures() const;
	StringList Allowed(int I, int K, const StringList& Taken);
	std::vector<int> Acting() const;
	bool Step(const Choices& In);
	Value Result();
	Value SideState(int I) const;
	Value SharedState() const;
	int OtherOf(int I) const;

	std::shared_ptr<const Starter> G;
	int N = 2;
	int Aps = 1;
	double TickLen = 1.0;
	double Length = 60.0;
	double T = 0.0;
	bool Over = false;
	int Winner = -1;  // -1: none (a draw, or not over)
	int Turn = 0;
	std::vector<Value> Log;

private:
	void Apply(const Value& Effects, int I, bool Shared = false);
	void Showdown(const Value& Rnd);
	void CheckEnd();
	int Best(const std::vector<int>& Seats);
	std::vector<Value> UpkeepPhases() const;

	std::vector<Rng> Streams[3];  // action, world, event: one per seat plus the shared one
	int KindIdx = 1;
	Rng* Cur = nullptr;
	double RoundShare = 0.0;
	double RoundWinners = 0.0;
	std::vector<std::map<std::string, double>> Side;
	std::map<std::string, double> Shared;
	std::vector<std::vector<std::map<std::string, long long>>> Cooldown;
	std::vector<std::vector<std::string>> Choice;   // "" when none
	std::vector<std::pair<std::string, long long>> Events;
	std::vector<std::vector<std::string>> LastChoice;  // per seat, the choice submitted the last time its side acted ("" none)
	std::vector<Value> ObsCache;                       // per side, this tick's observations for ObserveAgent
	std::vector<long long> ObsCacheAt;                 // the step count ObsCache was taken at (-1 none)
	long long Steps = 0;
};

// Built-in starters (the seven sample specifications and their sample models, compiled into the plugin).
JACGAMEBRAIN_API const StringList& BuiltinStarterIds();
JACGAMEBRAIN_API bool BuiltinStarterText(const std::string& Id, std::string& Out);
JACGAMEBRAIN_API bool BuiltinModelText(const std::string& Id, std::string& Out);
// The built-in starter by id, or a specification read from a file path or JSON text.
JACGAMEBRAIN_API std::shared_ptr<const Starter> ResolveStarter(const std::string& IdPathOrJson);

// -- the match runner -------------------------------------------------------------------------------------------

struct JACGAMEBRAIN_API Agent
{
	std::string Kind = "random";  // brain, fixed, random or explorer
	std::shared_ptr<const Model> M;
	Value Profile;
	std::string Difficulty = "normal";
	long long Seed = 1;
	Value Tags;
	Value Fallback;
	std::string Option;
	double Switch = 0.25;
	long long Every = 1;

	std::string Label() const;
	Value Describe() const;
	// {"kind": "brain", "difficulty", "seed", "profile"} / {"kind": "fixed", "option"} / {"kind": "random", "seed"} /
	// {"kind": "explorer", "seed", "switch", "every"}; also the app's short forms {"fixed": o}, {"random": s}.
	static Agent FromJson(const Value& A, std::shared_ptr<const Model> DefaultModel, const Value& DefaultTags);
};

struct JACGAMEBRAIN_API PlayOptions
{
	bool Record = false;
	int LogEvery = 0;
	long long MaxTicks = 100000;
	std::string MatchId;
	std::string Pair;
};

JACGAMEBRAIN_API std::string TeamName(int I);
JACGAMEBRAIN_API std::string DefaultMatchId(const std::string& GameId, long long Seed, const std::vector<std::vector<Agent>>& Seats);
// Plays one match; returns the jac-game-replay/1 record (with training when LogEvery > 0).
JACGAMEBRAIN_API Value Play(const Starter& Game, long long Seed, const std::vector<std::vector<Agent>>& Seats, const PlayOptions& Options);

// -- logs and replays -------------------------------------------------------------------------------------------

// Trainer-format match records for a game that runs its own loop (one JSON line per match).
class JACGAMEBRAIN_API MatchLog
{
public:
	MatchLog(std::string MatchId, const StringList& Teams);
	bool Row(const std::string& Team, double T, const std::string& Option, const Value& Features, std::string* Why = nullptr);
	bool SetTags(const std::string& Team, const Value& Tags, std::string* Why = nullptr);
	void SetMatchTag(const std::string& Key, const Value& V);
	void SetFixed(const std::string& Team, const std::string& Option);
	std::string Problem(const Value& Winner, double Length) const;
	// The match as one JSON line, or "" when the winner or length is refused (Why says why).
	std::string Finish(const Value& Winner, double Length, std::string* Why = nullptr) const;
	bool AppendTo(const std::string& Path, const Value& Winner, double Length, std::string* Why = nullptr) const;

	std::string Id;
	StringList TeamList;
	std::map<std::string, std::vector<Value>> Rows;
	std::map<std::string, std::string> Fixed;
	std::map<std::string, Value> SideTags;
	Value MatchTags;
	Value Labels;
	static std::string TagText(const Value& V);
};

// Appends the training record of a played match (record["training"]) as one line of a JSONL file.
JACGAMEBRAIN_API bool AppendTrainingRecord(const std::string& Path, const Value& Record, std::string* Why = nullptr);
// Writes a jac-game-replay/1 file; seats (optional) are added as descriptions so the replay can be checked again.
JACGAMEBRAIN_API bool WriteReplay(const std::string& Path, const Value& Record, const std::vector<std::vector<Agent>>* Seats, std::string* Why = nullptr);
// Plays the replay's match again from its seed and seats and compares the result, ticks and decisions.
JACGAMEBRAIN_API bool CheckReplay(const Value& Replay, const Starter& Game, std::shared_ptr<const Model> M, const Value& Tags, std::string* Why = nullptr);

// -- parity runner and tournament adapter ---------------------------------------------------------------------

struct JACGAMEBRAIN_API ParityResult
{
	std::string Fixture;
	long long Checked = 0;
	long long Failed = 0;
	StringList FirstFailures;
	std::string Line() const;  // PARITY <fixture>: <n> checked, <failed> failed
};

// Replays parity.json, profiles.json, rosters.json, starters.json and sims.json from a fixtures folder.
JACGAMEBRAIN_API std::vector<ParityResult> RunParity(const std::string& FixturesDir, const std::function<void(const std::string&)>& Progress = nullptr);

// Speaks jac-game-adapter/1 for one match of a starter over line callbacks (stdin and stdout in a game build).
// Returns 0 when the match ended normally.
int RunAdapter(const Starter& Game, const std::function<bool(std::string&)>& ReadLine,
	const std::function<void(const std::string&)>& WriteLine, std::string* Why = nullptr);

} // namespace jacgb
