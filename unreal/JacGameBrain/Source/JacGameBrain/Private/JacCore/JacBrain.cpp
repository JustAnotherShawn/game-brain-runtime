// Just Another Classifier Game Brain: generator, memory, models, styles, personalities and brains.
// Port of python/jac_game_brain/brain.py and personality.py.
#include "JacCore/JacCore.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdarg>
#include <cstdio>

namespace jacgb
{

const char* const BrainFormat = "jac-game-brain/1";
const char* const BrainFormatV2 = "jac-game-brain/2";
const char* const ProfileFormat = "jac-game-profile/1";
const char* const RosterFormat = "jac-game-roster/1";
const char* const TeamStateFormat = "jac-game-team-state/1";
const char* const StarterFormat = "jac-game-starter/1";
const char* const ReplayFormat = "jac-game-replay/1";
const char* const AdapterProtocol = "jac-game-adapter/1";
const char* const RuntimeVersion = "2.0.0";

std::string JoinStrings(const StringList& Items, const std::string& Sep)
{
	std::string Out;
	for (size_t I = 0; I < Items.size(); ++I)
	{
		if (I)
		{
			Out += Sep;
		}
		Out += Items[I];
	}
	return Out;
}

bool Contains(const StringList& Items, const std::string& Item)
{
	return std::find(Items.begin(), Items.end(), Item) != Items.end();
}

static std::string PyNumber(const Value& V)
{
	if (V.IsIntLiteral())
	{
		return FormatNumber(V.Num(), true);
	}
	double D = V.Num();
	if (std::isinf(D))
	{
		return D > 0 ? "inf" : "-inf";
	}
	if (std::isnan(D))
	{
		return "nan";
	}
	// Python's repr of a float: shortest round trip, exponent past 1e16 or below 1e-4
	std::string S = FormatNumber(D, false);
	return S;
}

std::string PyRepr(const Value& V)
{
	switch (V.GetKind())
	{
	case Value::Kind::Null: return "None";
	case Value::Kind::Bool: return V.AsBool() ? "True" : "False";
	case Value::Kind::Number: return PyNumber(V);
	case Value::Kind::String:
	{
		std::string Out = "'";
		for (char C : V.Str())
		{
			if (C == '\\' || C == '\'')
			{
				Out.push_back('\\');
			}
			Out.push_back(C);
		}
		return Out + "'";
	}
	case Value::Kind::Array:
	{
		std::string Out = "[";
		for (size_t I = 0; I < V.Size(); ++I)
		{
			Out += (I ? ", " : "") + PyRepr(V.At(I));
		}
		return Out + "]";
	}
	case Value::Kind::Object:
	{
		std::string Out = "{";
		for (size_t I = 0; I < V.Size(); ++I)
		{
			Out += (I ? ", '" : "'") + V.Keys()[I] + "': " + PyRepr(V.At(I));
		}
		return Out + "}";
	}
	}
	return "";
}

std::string PyStr(const Value& V)
{
	return V.IsString() ? V.Str() : PyRepr(V);
}

static double Clamp(double V, double Lo, double Hi)
{
	return V < Lo ? Lo : (V > Hi ? Hi : V);
}

static double Sigmoid(double Z)
{
	if (Z >= 0)
	{
		return 1.0 / (1.0 + std::exp(-Z));
	}
	double E = std::exp(Z);
	return E / (1.0 + E);
}

static long long Pct(double V)
{
	return static_cast<long long>(100.0 * V);
}

static std::string Fmt(const char* F, ...)
{
	char Buf[1024];
	va_list Args;
	va_start(Args, F);
	std::vsnprintf(Buf, sizeof(Buf), F, Args);
	va_end(Args);
	return Buf;
}

// -- generator --------------------------------------------------------------------------------------------------

uint64_t SeedState(long long Seed)
{
	unsigned long long A = Seed < 0 ? static_cast<unsigned long long>(-(Seed + 1)) + 1ULL : static_cast<unsigned long long>(Seed);
	uint32_t X = static_cast<uint32_t>(A & 0xFFFFFFFFULL);
	if (X == 0)
	{
		X = 0x9E3779B9u;
	}
	for (int I = 0; I < 4; ++I)
	{
		X ^= X << 13;
		X ^= X >> 17;
		X ^= X << 5;
	}
	return static_cast<uint64_t>(X) % (RngM - 1) + 1;
}

long long SlotSeed(long long RosterSeed, const std::string& Slot)
{
	std::string Text = std::to_string(RosterSeed) + ":" + Slot;
	unsigned long long H = 7;
	for (unsigned char B : Text)
	{
		H = (H * 131ULL + B) % 2147483647ULL;
	}
	return static_cast<long long>(H % 2000000000ULL) + 1;
}

// -- memory -----------------------------------------------------------------------------------------------------

Memory::Memory(const Value& Data)
{
	if (!Data.IsObject())
	{
		return;
	}
	Matches = static_cast<long long>(Data.Get("matches", Value(0)).Num());
	const Value& T = Data["traits"];
	if (T.IsObject())
	{
		for (size_t I = 0; I < T.Keys().size(); ++I)
		{
			Traits[T.Keys()[I]] = T.At(I).Num();
		}
	}
}

void Memory::Remember(const Value& TraitValues, double Weight)
{
	if (TraitValues.IsObject())
	{
		StringList Keys = TraitValues.Keys();
		std::sort(Keys.begin(), Keys.end());
		for (const std::string& K : Keys)
		{
			double Old = Trait(K);
			Traits[K] = Old + (TraitValues[K].Num() - Old) * Weight;
		}
	}
	++Matches;
}

double Memory::Trait(const std::string& Name) const
{
	auto It = Traits.find(Name);
	return It == Traits.end() ? 0.0 : It->second;
}

Value Memory::ToJson() const
{
	Value T = Value::MakeObject();
	for (const auto& Kv : Traits)
	{
		T.Set(Kv.first, Value(Kv.second));
	}
	Value O = Value::MakeObject();
	O.Set("matches", Value(Matches));
	O.Set("traits", T);
	return O;
}

// -- models -----------------------------------------------------------------------------------------------------

StringList Model::Problems(const Value& Mo)
{
	StringList Out;
	if (!Mo.IsObject())
	{
		return {"the model is not an object"};
	}
	const Value& Fm = Mo["format"];
	if (!(Fm.IsString() && Fm.Str() == BrainFormat))
	{
		Out.push_back(std::string("format is not ") + BrainFormat);
	}
	const Value& KindV = Mo.Get("kind", Value("win"));
	std::string Kind = KindV.IsString() ? KindV.Str() : std::string("?");
	if (Kind != "win" && Kind != "advantage")
	{
		Out.push_back("kind must be win or advantage");
	}
	const Value& Feats = Mo["features"];
	bool FeatsOk = Feats.IsArray() && Feats.Size() > 0;
	if (FeatsOk)
	{
		for (const Value& F : Feats.Elements())
		{
			FeatsOk = FeatsOk && F.IsString();
		}
	}
	if (!FeatsOk)
	{
		Out.push_back("features must be a list of names");
		return Out;
	}
	size_t N = Feats.Size();
	const Value& Opts = Mo["options"];
	if (!Opts.IsObject() || Opts.Size() == 0)
	{
		Out.push_back("options must hold at least one option");
		return Out;
	}
	for (size_t I = 0; I < Opts.Keys().size(); ++I)
	{
		const Value& W = Opts.At(I);
		bool Ok = W.IsArray() && W.Size() == N;
		if (Ok)
		{
			for (const Value& X : W.Elements())
			{
				Ok = Ok && X.IsFinite();
			}
		}
		if (!Ok)
		{
			Out.push_back(Fmt("option %s needs %d finite weights", Opts.Keys()[I].c_str(), static_cast<int>(N)));
		}
	}
	if (Kind == "advantage")
	{
		const Value& V = Mo["value"];
		bool Ok = V.IsArray() && V.Size() == N;
		if (Ok)
		{
			for (const Value& X : V.Elements())
			{
				Ok = Ok && X.IsFinite();
			}
		}
		if (!Ok)
		{
			Out.push_back(Fmt("an advantage model needs %d finite value weights", static_cast<int>(N)));
		}
	}
	for (const char* Key : {"prior", "offset"})
	{
		const Value& D = Mo.Get(Key, Value::MakeObject());
		bool Ok = D.IsObject();
		if (Ok)
		{
			for (const Value& X : D.Elements())
			{
				Ok = Ok && X.IsFinite();
			}
		}
		if (!Ok)
		{
			Out.push_back(std::string(Key) + " must map options to numbers");
		}
	}
	if (Mo.Has("pace") && !(Mo["pace"].IsFinite() && Mo["pace"].Num() > 0))
	{
		Out.push_back("pace must be a positive number of seconds");
	}
	return Out;
}

std::shared_ptr<const Model> Model::Load(const Value& Json)
{
	auto Out = std::make_shared<Model>();
	const Value* Mo = &Json;
	if (Json.IsObject() && Json["format"].IsString() && Json["format"].Str() == BrainFormatV2 && Json["model"].IsObject())
	{
		Out->Envelope = Json;
		Mo = &Json["model"];
	}
	StringList Problems = Model::Problems(*Mo);
	if (!Problems.empty())
	{
		throw Error("unusable model: " + JoinStrings(Problems, "; "));
	}
	Out->Raw = *Mo;
	for (const Value& F : (*Mo)["features"].Elements())
	{
		Out->Features.push_back(F.Str());
	}
	const Value& Opts = (*Mo)["options"];
	for (size_t I = 0; I < Opts.Keys().size(); ++I)
	{
		std::vector<double> W;
		for (const Value& X : Opts.At(I).Elements())
		{
			W.push_back(X.Num());
		}
		Out->Weights[Opts.Keys()[I]] = W;
	}
	for (const auto& Kv : Out->Weights)
	{
		Out->Ids.push_back(Kv.first);
	}
	const Value& Labels = (*Mo)["labels"];
	if (Labels.IsObject())
	{
		for (size_t I = 0; I < Labels.Keys().size(); ++I)
		{
			if (Labels.At(I).IsString())
			{
				Out->Labels[Labels.Keys()[I]] = Labels.At(I).Str();
			}
		}
	}
	for (int Which = 0; Which < 2; ++Which)
	{
		const Value& D = (*Mo)[Which == 0 ? "prior" : "offset"];
		if (D.IsObject())
		{
			for (size_t I = 0; I < D.Keys().size(); ++I)
			{
				(Which == 0 ? Out->Prior : Out->Offset)[D.Keys()[I]] = D.At(I).Num();
			}
		}
	}
	if ((*Mo)["value"].IsArray())
	{
		for (const Value& X : (*Mo)["value"].Elements())
		{
			Out->ValueWeights.push_back(X.Num());
		}
	}
	Out->Advantage = (*Mo)["kind"].IsString() && (*Mo)["kind"].Str() == "advantage";
	Out->Pace = Mo->Has("pace") ? (*Mo)["pace"].Num() : PaceBase;
	if ((*Mo)["tags"].IsObject())
	{
		Out->Tags = (*Mo)["tags"];
	}
	else if (Json["provenance"]["tags"].IsObject())
	{
		Out->Tags = Json["provenance"]["tags"];
	}
	else
	{
		Out->Tags = Value::MakeObject();
	}
	Out->Counters = (*Mo)["counters"].IsArray() ? (*Mo)["counters"] : Value::MakeArray();
	return Out;
}

std::shared_ptr<const Model> Model::LoadText(const std::string& Text)
{
	return Load(ParseJson(Text));
}

std::shared_ptr<const Model> Model::LoadFile(const std::string& Path)
{
	return Load(ParseJsonFile(Path));
}

const std::string& Model::Label(const std::string& Oid) const
{
	auto It = Labels.find(Oid);
	return It == Labels.end() ? Oid : It->second;
}

// -- styles -----------------------------------------------------------------------------------------------------

bool Style::IsPreset(const std::string& Name)
{
	return Name == "easy" || Name == "normal" || Name == "hard";
}

Style Style::Preset(const std::string& Name)
{
	Style S;
	if (Name == "easy")
	{
		S.RethinkEvery = 0.0; S.Commit = 0.0; S.Margin = 0.05; S.Opening = "variety"; S.FairFloor = 0.3;
		S.Wildcard = 0.5; S.Reach = 0.45; S.Temperature = 0.10; S.UseMemory = false;
	}
	else if (Name == "hard")
	{
		S.RethinkEvery = 20.0; S.Commit = 90.0; S.Margin = 0.03; S.Opening = "best"; S.FairFloor = 0.3;
		S.Wildcard = 0.15; S.Reach = 0.25; S.Temperature = 0.04; S.UseMemory = true;
	}
	return S;  // normal
}

void Style::Update(const Value& Table)
{
	if (!Table.IsObject())
	{
		return;
	}
	for (size_t I = 0; I < Table.Keys().size(); ++I)
	{
		const std::string& K = Table.Keys()[I];
		const Value& V = Table.At(I);
		if (K == "rethink_every") RethinkEvery = V.Num();
		else if (K == "commit") Commit = V.Num();
		else if (K == "margin") Margin = V.Num();
		else if (K == "fair_floor") FairFloor = V.Num();
		else if (K == "wildcard") Wildcard = V.Num();
		else if (K == "reach") Reach = V.Num();
		else if (K == "temperature") Temperature = V.Num();
		else if (K == "memory") UseMemory = V.Truthy();
		else if (K == "opening") Opening = V.IsString() ? V.Str() : std::string();
	}
}

Value Style::ToJson() const
{
	Value O = Value::MakeObject();
	O.Set("rethink_every", Value(RethinkEvery));
	O.Set("commit", Value(Commit));
	O.Set("margin", Value(Margin));
	O.Set("opening", Value(Opening));
	O.Set("fair_floor", Value(FairFloor));
	O.Set("wildcard", Value(Wildcard));
	O.Set("reach", Value(Reach));
	O.Set("temperature", Value(Temperature));
	O.Set("memory", Value(UseMemory));
	return O;
}

// -- parts ------------------------------------------------------------------------------------------------------

void Parts::Set(const std::string& Key, double V)
{
	for (auto& Kv : Items)
	{
		if (Kv.first == Key)
		{
			Kv.second = V;
			return;
		}
	}
	Items.emplace_back(Key, V);
}

const double* Parts::Get(const std::string& Key) const
{
	for (const auto& Kv : Items)
	{
		if (Kv.first == Key)
		{
			return &Kv.second;
		}
	}
	return nullptr;
}

double Parts::Sum() const
{
	double S = 0.0;
	for (const auto& Kv : Items)
	{
		S += Kv.second;
	}
	return S;
}

Value Parts::ToJson() const
{
	Value O = Value::MakeObject();
	for (const auto& Kv : Items)
	{
		O.Set(Kv.first, Value(Kv.second));
	}
	return O;
}

// -- personalities ----------------------------------------------------------------------------------------------

namespace Personality
{
const StringList& TraitNames()
{
	static const StringList Names = {"aggression", "risk", "patience", "adaptability", "switching", "variety", "memory",
		"counter_strength"};
	return Names;
}

const StringList& PresetIds()
{
	static const StringList Ids = {"aggressor", "strategist", "survivor", "gambler", "rival", "general"};
	return Ids;
}

static std::map<std::string, double> Neutral()
{
	return {{"aggression", 0.5}, {"risk", 0.5}, {"patience", 0.5}, {"adaptability", 0.5}, {"switching", 0.5},
		{"variety", 0.5}, {"memory", 0.0}, {"counter_strength", 0.5}};
}

Value Preset(const std::string& Id)
{
	struct P
	{
		const char* Id;
		const char* Name;
		double T[8];
		bool Coordinates;
	};
	static const P Table[] = {
		{"aggressor", "Aggressor", {0.9, 0.65, 0.3, 0.5, 0.6, 0.4, 0.0, 0.5}, false},
		{"strategist", "Strategist", {0.5, 0.35, 0.8, 0.7, 0.3, 0.3, 0.3, 0.5}, false},
		{"survivor", "Survivor", {0.15, 0.1, 0.65, 0.55, 0.5, 0.3, 0.0, 0.5}, false},
		{"gambler", "Gambler", {0.6, 0.95, 0.25, 0.4, 0.75, 0.95, 0.0, 0.5}, false},
		{"rival", "Rival", {0.55, 0.5, 0.5, 0.85, 0.6, 0.5, 1.0, 0.85}, false},
		{"general", "General", {0.5, 0.45, 0.6, 0.6, 0.45, 0.35, 0.2, 0.5}, true},
	};
	for (const P& Row : Table)
	{
		if (Id != Row.Id)
		{
			continue;
		}
		Value Traits = Value::MakeObject();
		for (size_t I = 0; I < 8; ++I)
		{
			Traits.Set(TraitNames()[I], Value(Row.T[I]));
		}
		Value O = Value::MakeObject();
		O.Set("format", Value(ProfileFormat));
		O.Set("id", Value(Row.Id));
		O.Set("name", Value(Row.Name));
		O.Set("base", Value(Row.Id));
		O.Set("traits", Traits);
		O.Set("prefer", Value::MakeObject());
		O.Set("avoid", Value::MakeObject());
		O.Set("timing", Value::MakeObject());
		if (Row.Coordinates)
		{
			O.Set("coordinates", Value(true));
		}
		return O;
	}
	throw Error("unknown personality '" + Id + "': use " + JoinStrings(PresetIds(), ", "));
}

StringList Problems(const Value& Profile, const std::set<std::string>* OptionIds)
{
	StringList Out;
	if (!Profile.IsObject())
	{
		return {"the profile is not an object"};
	}
	if (!(Profile["format"].IsString() && Profile["format"].Str() == ProfileFormat))
	{
		Out.push_back(std::string("format is not ") + ProfileFormat);
	}
	const Value& Traits = Profile.Get("traits", Value::MakeObject());
	if (!Traits.IsObject())
	{
		Out.push_back("traits must be an object");
		return Out;
	}
	for (size_t I = 0; I < Traits.Keys().size(); ++I)
	{
		const std::string& K = Traits.Keys()[I];
		const Value& V = Traits.At(I);
		if (!Contains(TraitNames(), K))
		{
			Out.push_back("unknown trait " + K);
		}
		else if (!V.IsFinite() || V.Num() < 0 || V.Num() > 1)
		{
			Out.push_back("trait " + K + " must be a number from 0 to 1");
		}
	}
	for (const char* Key : {"prefer", "avoid"})
	{
		const Value& D = Profile.Get(Key, Value::MakeObject());
		if (!D.IsObject())
		{
			Out.push_back(std::string(Key) + " must map options to strengths from 0 to 1");
			continue;
		}
		for (size_t I = 0; I < D.Keys().size(); ++I)
		{
			const std::string& Oid = D.Keys()[I];
			const Value& V = D.At(I);
			if (!V.IsFinite() || V.Num() < 0 || V.Num() > 1)
			{
				Out.push_back(std::string(Key) + " strength for " + Oid + " must be a number from 0 to 1");
			}
			else if (OptionIds && OptionIds->find(Oid) == OptionIds->end())
			{
				Out.push_back(std::string(Key) + " names " + Oid + ", which the model does not have");
			}
		}
	}
	const Value& Pr = Profile["prefer"];
	const Value& Av = Profile["avoid"];
	if (Pr.IsObject() && Av.IsObject())
	{
		StringList Both;
		for (const std::string& K : Pr.Keys())
		{
			if (Av.Has(K))
			{
				Both.push_back(K);
			}
		}
		std::sort(Both.begin(), Both.end());
		for (const std::string& K : Both)
		{
			Out.push_back(K + " is both preferred and avoided: keep it in one list");
		}
	}
	const Value& Mode = Profile.Get("memory_mode", Value("auto"));
	if (!(Mode.IsString() && (Mode.Str() == "auto" || Mode.Str() == "on" || Mode.Str() == "off")))
	{
		Out.push_back("memory_mode must be auto, on or off");
	}
	const Value& Timing = Profile.Get("timing", Value::MakeObject());
	if (!Timing.IsObject())
	{
		Out.push_back("timing must be an object");
	}
	else
	{
		for (size_t I = 0; I < Timing.Keys().size(); ++I)
		{
			const std::string& K = Timing.Keys()[I];
			const Value& V = Timing.At(I);
			if (K != "rethink_every" && K != "commit")
			{
				Out.push_back("unknown timing " + K + ": use rethink_every or commit");
			}
			else if (!V.IsNull() && (!V.IsFinite() || V.Num() < 0))
			{
				Out.push_back("timing " + K + " must be a number of seconds, 0 or more");
			}
		}
	}
	return Out;
}

std::map<std::string, double> TraitsOf(const Value& Profile)
{
	std::map<std::string, double> T = Neutral();
	const Value& Traits = Profile["traits"];
	if (Traits.IsObject())
	{
		for (size_t I = 0; I < Traits.Keys().size(); ++I)
		{
			if (Contains(TraitNames(), Traits.Keys()[I]))
			{
				T[Traits.Keys()[I]] = Traits.At(I).Num();
			}
		}
	}
	return T;
}

Style Apply(const Style& Base, const Value& Profile, bool DifficultyMemory)
{
	std::map<std::string, double> T = TraitsOf(Profile);
	Style St = Base;
	St.RethinkEvery = St.RethinkEvery * (1.5 - T["adaptability"]);
	St.Commit = St.Commit * (0.25 + 1.5 * T["patience"]);
	St.Margin = St.Margin * (0.2 + 1.6 * (1.0 - T["switching"]));
	St.Wildcard = std::min(0.9, St.Wildcard * 2.0 * T["variety"]);
	St.Temperature = St.Temperature * (0.5 + T["variety"]);
	const Value& ModeV = Profile.Get("memory_mode", Value("auto"));
	std::string Mode = ModeV.IsString() ? ModeV.Str() : std::string("auto");
	if (Mode == "off")
	{
		St.UseMemory = false;
	}
	else if (Mode == "on")
	{
		St.UseMemory = true;
	}
	else
	{
		St.UseMemory = DifficultyMemory || T["memory"] > 0.0;
	}
	const Value& Timing = Profile["timing"];
	if (Timing.IsObject())
	{
		if (Timing.Has("rethink_every") && !Timing["rethink_every"].IsNull())
		{
			St.RethinkEvery = Timing["rethink_every"].Num();
		}
		if (Timing.Has("commit") && !Timing["commit"].IsNull())
		{
			St.Commit = Timing["commit"].Num();
		}
	}
	St.RethinkEvery = std::max(0.0, St.RethinkEvery);
	St.Commit = std::max(0.0, St.Commit);
	St.Margin = std::max(0.0, St.Margin);
	St.Temperature = std::max(1e-4, St.Temperature);
	return St;
}

std::map<std::string, Adjust> Adjustments(const Value& Profile, const Value& Tags, const StringList& Pool)
{
	std::map<std::string, double> T = TraitsOf(Profile);
	const Value& Prefer = Profile["prefer"];
	const Value& Avoid = Profile["avoid"];
	std::map<std::string, Adjust> Out;
	for (const std::string& Oid : Pool)
	{
		const Value& Tg = Tags[Oid];
		Parts P;
		const double Lean[2] = {0.2, 0.15};
		const char* Names[2] = {"aggression", "risk"};
		for (int I = 0; I < 2; ++I)
		{
			double L = Tg.Get(Names[I], Value(0.0)).Num();
			double V = Lean[I] * (T[Names[I]] - 0.5) * 2.0 * L;
			if (V != 0.0)
			{
				P.Set(Names[I], V);
			}
		}
		if (Prefer.IsObject() && Prefer.Has(Oid))
		{
			P.Set("prefer", 0.15 * Prefer[Oid].Num());
		}
		if (Avoid.IsObject() && Avoid.Has(Oid))
		{
			P.Set("avoid", -0.15 * Avoid[Oid].Num());
		}
		Adjust A;
		A.Total = P.Sum();
		A.PartsOf = P;
		Out[Oid] = A;
	}
	return Out;
}

Value Resolve(const std::string& TextOrPreset)
{
	std::string S = TextOrPreset;
	size_t A = S.find_first_not_of(" \t\r\n");
	if (A == std::string::npos)
	{
		return Value();
	}
	if (S[A] == '{')
	{
		Value V = ParseJson(S);
		if (V["format"].IsString() && V["format"].Str() != ProfileFormat && V["profile"].IsObject())
		{
			return V["profile"];
		}
		return V;
	}
	size_t B = S.find_last_not_of(" \t\r\n");
	std::string Name = S.substr(A, B - A + 1);
	for (char& C : Name)
	{
		C = static_cast<char>(std::tolower(static_cast<unsigned char>(C)));
	}
	if (Name == "none")
	{
		return Value();
	}
	return Preset(Name);
}
} // namespace Personality

// -- brains -----------------------------------------------------------------------------------------------------

Brain::Brain(std::shared_ptr<const Model> InModel, const BrainConfig& Config)
	: M(std::move(InModel)), R(Config.Seed)
{
	if (!M)
	{
		throw Error("unusable model: no model");
	}
	Ids = M->Ids;
	bool CustomStyle = Config.StyleTable.IsObject();
	if (!Config.Profile.IsNull())
	{
		std::set<std::string> OptionSet(M->Ids.begin(), M->Ids.end());
		StringList Problems = Personality::Problems(Config.Profile, &OptionSet);
		if (!Problems.empty())
		{
			throw Error("unusable profile: " + JoinStrings(Problems, "; "));
		}
		if (CustomStyle)
		{
			throw Error("with a profile, style is the difficulty: easy, normal or hard");
		}
	}
	Style Base = Style::Preset("normal");
	if (!CustomStyle)
	{
		if (!Style::IsPreset(Config.Difficulty))
		{
			throw Error("unknown style '" + Config.Difficulty + "': use easy, normal, hard or a style dict");
		}
		Base = Style::Preset(Config.Difficulty);
		double Scale = Clamp(M->Pace / PaceBase, 0.02, 4.0);
		Base.RethinkEvery = Base.RethinkEvery * Scale;
		Base.Commit = Base.Commit * Scale;
	}
	else
	{
		Base.Update(Config.StyleTable);
	}
	Profile = Config.Profile;
	Difficulty = CustomStyle ? std::string("custom") : Config.Difficulty;
	Tags = Config.Tags.IsNull() ? M->Tags : Config.Tags;
	if (!Profile.IsNull())
	{
		Base = Personality::Apply(Base, Profile, Style::Preset(Config.Difficulty).UseMemory);
		HasAdjust = true;
		Adj = Personality::Adjustments(Profile, Tags, Ids);
	}
	St = Base;
	Fallback = Config.Fallback;
	Tracing = Config.Trace;
	HasMemory = Config.HasMemory;
	Mem = Config.MemoryData;
	Counters = Config.Counters.IsNull() ? M->Counters : Config.Counters;
}

std::vector<double> Brain::FeatureVector(const Value& Features) const
{
	const StringList& Names = M->Features;
	std::vector<double> Out;
	Out.reserve(Names.size());
	if (Features.IsArray())
	{
		if (Features.Size() != Names.size())
		{
			throw Error(Fmt("features: %d values for %d names", static_cast<int>(Features.Size()), static_cast<int>(Names.size())));
		}
		for (size_t I = 0; I < Names.size(); ++I)
		{
			if (!Features.At(I).IsFinite())
			{
				throw Error("feature " + Names[I] + " is not a finite number (check for a division by zero)");
			}
			Out.push_back(Features.At(I).Num());
		}
		return Out;
	}
	for (const std::string& Name : Names)
	{
		const Value* V = Features.Find(Name);
		if (!V)
		{
			Out.push_back(Name == "bias" ? 1.0 : 0.0);
			continue;
		}
		if (!V->IsFinite())
		{
			throw Error("feature " + Name + " is not a finite number (check for a division by zero)");
		}
		Out.push_back(V->Num());
	}
	return Out;
}

static double Dot(const std::vector<double>& W, const std::vector<double>& X)
{
	double Z = 0.0;
	size_t N = std::min(W.size(), X.size());
	for (size_t I = 0; I < N; ++I)
	{
		Z += W[I] * X[I];
	}
	return Z;
}

std::map<std::string, double> Brain::Score(const Value& Features, const StringList* Allowed) const
{
	std::vector<double> X = FeatureVector(Features);
	double Base = M->Advantage ? Sigmoid(Dot(M->ValueWeights, X)) : 0.0;
	std::map<std::string, double> Out;
	for (const std::string& Oid : Ids)
	{
		if (Allowed && !Contains(*Allowed, Oid))
		{
			continue;
		}
		double Z = Dot(M->Weights.at(Oid), X);
		double Sc = M->Advantage ? Clamp(Base + Z, 0.01, 0.99) : Sigmoid(Z);
		auto P = M->Prior.find(Oid);
		if (P != M->Prior.end())
		{
			auto O = M->Offset.find(Oid);
			double Off = O == M->Offset.end() ? 0.0 : O->second;
			Sc = Clamp(Sc - Off + P->second, 0.01, 0.99);
		}
		Out[Oid] = Sc;
	}
	return Out;
}

static StringList KeysOf(const std::map<std::string, double>& M)
{
	StringList Out;
	for (const auto& Kv : M)
	{
		Out.push_back(Kv.first);
	}
	return Out;
}

static Value NumMap(const std::map<std::string, double>& M)
{
	Value O = Value::MakeObject();
	for (const auto& Kv : M)
	{
		O.Set(Kv.first, Value(Kv.second));
	}
	return O;
}

Value Brain::Open(const Value& Features, double Now, const StringList* Allowed)
{
	if (HasAdjust)
	{
		return OpenP(Features, Now, Allowed);
	}
	LastCheck = Value();
	std::map<std::string, double> Scores = Score(Features, Allowed);
	StringList Pool = KeysOf(Scores);
	if (Pool.empty())
	{
		throw Error("no options allowed");
	}
	std::string Pick = PickOpening(Scores, Pool);
	Value Rec = Value::MakeObject();
	Rec.Set("t", Value(Now));
	Rec.Set("kind", Value("open"));
	Rec.Set("option", Value(Pick));
	Rec.Set("score", Value(Scores[Pick]));
	Rec.Set("text", Value(Fmt("opens with %s (rates its chances at %lld%%)", Label(Pick).c_str(), Pct(Scores[Pick]))));
	std::string COpt, CNote;
	if (MemoryCounter(Pool, false, COpt, CNote) && Scores[COpt] >= Scores[Pick] - 0.08)
	{
		Pick = COpt;
		Rec = Value::MakeObject();
		Rec.Set("t", Value(Now));
		Rec.Set("kind", Value("counter"));
		Rec.Set("option", Value(Pick));
		Rec.Set("score", Value(Scores[Pick]));
		Rec.Set("note", Value(CNote));
		Rec.Set("text", Value("opens with " + Label(Pick) + ": you " + CNote));
	}
	SetCurrent(Pick);
	LastSwitch = Now;
	NextThink = Now + St.RethinkEvery;
	Keep(Rec);
	return Rec;
}

Value Brain::Think(const Value& Features, double Now, const StringList* Allowed, bool CanSwitch)
{
	if (HasAdjust)
	{
		return ThinkP(Features, Now, Allowed, CanSwitch);
	}
	LastCheck = Value();
	if (!HasCurrent)
	{
		return Open(Features, Now, Allowed);
	}
	if (Allowed && !Contains(*Allowed, Current))
	{
		return Forced(Features, Now, Allowed);
	}
	if (St.RethinkEvery <= 0.0 || Now + TimeEps < NextThink)
	{
		return Value();
	}
	std::map<std::string, double> Scores = Score(Features, Allowed);
	NextThink = Now + St.RethinkEvery;
	auto CurIt = Scores.find(Current);
	double Cur = CurIt == Scores.end() ? 0.0 : CurIt->second;
	std::string Best = Current;
	double Bs = Cur;
	for (const std::string& Oid : Ids)
	{
		auto It = Scores.find(Oid);
		if (It != Scores.end() && It->second > Bs)
		{
			Best = Oid;
			Bs = It->second;
		}
	}
	if (Best != Current && Bs - Cur >= St.Margin && CanSwitch && Now - LastSwitch + TimeEps >= St.Commit)
	{
		Value Rec = Value::MakeObject();
		Rec.Set("t", Value(Now));
		Rec.Set("kind", Value("switch"));
		Rec.Set("option", Value(Best));
		Rec.Set("score", Value(Bs));
		Rec.Set("from", Value(Current));
		Rec.Set("from_score", Value(Cur));
		Rec.Set("text", Value(Fmt("changes to %s (rates it %lld%% against %lld%% for %s)", Label(Best).c_str(), Pct(Bs), Pct(Cur),
			Label(Current).c_str())));
		SetCurrent(Best);
		LastSwitch = Now;
		Keep(Rec);
		return Rec;
	}
	if (Best != Current && Bs - Cur >= St.Margin && CanSwitch)
	{
		LookAtUnlock();  // only the commitment held it
	}
	return Value();
}

// A better plan was held only by the commitment: look again when the commitment ends, if that is before the next
// scheduled look. Otherwise a bot polled more often could find the plan locked just before the unlock, schedule its next
// look a whole interval later and decide after a bot polled less often.
void Brain::LookAtUnlock()
{
	NextThink = std::min(NextThink, LastSwitch + St.Commit);
}

Value Brain::Forced(const Value& Features, double Now, const StringList* Allowed)
{
	std::map<std::string, double> Scores = Score(Features, Allowed);
	std::string Best;
	bool Found = false;
	for (const std::string& Oid : Ids)
	{
		auto It = Scores.find(Oid);
		if (It != Scores.end() && (!Found || It->second > Scores[Best]))
		{
			Best = Oid;
			Found = true;
		}
	}
	if (!Found)
	{
		return Value();
	}
	Value Rec = Value::MakeObject();
	Rec.Set("t", Value(Now));
	Rec.Set("kind", Value("forced"));
	Rec.Set("option", Value(Best));
	Rec.Set("score", Value(Scores[Best]));
	Rec.Set("from", Value(Current));
	Rec.Set("text", Value(Fmt("changes to %s: %s is not available now (rates %s at %lld%%)", Label(Best).c_str(), Label(Current).c_str(),
		Label(Best).c_str(), Pct(Scores[Best]))));
	SetCurrent(Best);
	LastSwitch = Now;
	NextThink = Now + St.RethinkEvery;
	Keep(Rec);
	return Rec;
}

static double MaxOf(const std::map<std::string, double>& Scores, const StringList& Pool)
{
	double Best = Scores.at(Pool[0]);
	for (const std::string& I : Pool)
	{
		if (Scores.at(I) > Best)
		{
			Best = Scores.at(I);
		}
	}
	return Best;
}

std::string Brain::PickOpening(const std::map<std::string, double>& Scores, const StringList& Pool)
{
	double Best = MaxOf(Scores, Pool);
	if (St.Opening == "variety")
	{
		StringList Fair;
		for (const std::string& I : Pool)
		{
			if (Scores.at(I) >= St.FairFloor)
			{
				Fair.push_back(I);
			}
		}
		if (!Fair.empty())
		{
			return Fair[R.Randi(Fair.size())];
		}
	}
	if (R.Randf() < St.Wildcard)
	{
		StringList Near;
		for (const std::string& I : Pool)
		{
			if (Scores.at(I) >= Best - St.Reach)
			{
				Near.push_back(I);
			}
		}
		if (!Near.empty())
		{
			return Near[R.Randi(Near.size())];
		}
	}
	return Sample(Scores, Pool, St.Temperature);
}

std::string Brain::Sample(const std::map<std::string, double>& Scores, const StringList& Pool, double Temp)
{
	double Best = MaxOf(Scores, Pool);
	std::vector<double> Ws;
	double Sum = 0.0;
	for (const std::string& I : Pool)
	{
		double W = std::exp((Scores.at(I) - Best) / std::max(Temp, 1e-4));
		Ws.push_back(W);
		Sum += W;
	}
	double Rv = R.Randf() * Sum;
	for (size_t I = 0; I < Pool.size(); ++I)
	{
		Rv -= Ws[I];
		if (Rv <= 0.0)
		{
			return Pool[I];
		}
	}
	return Pool.back();
}

std::string Brain::Weighted(const StringList& Pool, const std::map<std::string, double>& Util, double Temp)
{
	double Best = MaxOf(Util, Pool);
	std::vector<double> Ws;
	double Sum = 0.0;
	for (const std::string& I : Pool)
	{
		double W = std::exp((Util.at(I) - Best) / Temp);
		Ws.push_back(W);
		Sum += W;
	}
	double Rv = R.Randf() * Sum;
	for (size_t I = 0; I < Pool.size(); ++I)
	{
		Rv -= Ws[I];
		if (Rv <= 0.0)
		{
			return Pool[I];
		}
	}
	return Pool.back();
}

bool Brain::MemoryCounter(const StringList& Pool, bool WithProfile, std::string& OutOption, std::string& OutNote)
{
	if (!St.UseMemory || !HasMemory || Mem.Matches < 2 || !Counters.Truthy())
	{
		return false;
	}
	double Skip = WithProfile ? 0.35 * (1.5 - TraitValue("counter_strength")) : 0.35;
	if (R.Randf() < Skip)
	{
		return false;  // not every time: it should stay unpredictable
	}
	for (const Value& Rule : Counters.Elements())
	{
		if (Mem.Trait(Rule["trait"].IsString() ? Rule["trait"].Str() : std::string()) > Rule.Get("above", Value(0.5)).Num())
		{
			StringList Opts;
			for (const Value& O : Rule["options"].Elements())
			{
				if (O.IsString() && Contains(Pool, O.Str()))
				{
					Opts.push_back(O.Str());
				}
			}
			if (!Opts.empty())
			{
				OutOption = Opts[R.Randi(Opts.size())];
				const Value& Note = Rule.Get("note", Value("played this way before"));
				OutNote = Note.IsString() ? Note.Str() : std::string("played this way before");
				return true;
			}
		}
	}
	return false;
}

void Brain::Keep(const Value& Rec)
{
	if (Tracing)
	{
		TraceLog.push_back(Rec);
	}
	Story.push_back(Rec);
	if (Story.size() > StoryMax)
	{
		Story.erase(Story.begin());
	}
}

std::map<std::string, double> Brain::Utility(const std::map<std::string, double>& Scores) const
{
	std::map<std::string, double> Out;
	for (const auto& Kv : Scores)
	{
		double U = Kv.second + Adj.at(Kv.first).Total;
		if (HasExtra)
		{
			auto It = Extra.find(Kv.first);
			U = U + (It == Extra.end() ? 0.0 : It->second);
		}
		Out[Kv.first] = U;
	}
	return Out;
}

void Brain::SetExtra(const std::map<std::string, double>* InExtra, const std::map<std::string, Parts>* InParts)
{
	HasExtra = InExtra != nullptr;
	Extra = InExtra ? *InExtra : std::map<std::string, double>();
	HasExtraParts = InParts != nullptr;
	ExtraParts = InParts ? *InParts : std::map<std::string, Parts>();
}

double Brain::TraitValue(const std::string& Name) const
{
	return Personality::TraitsOf(Profile)[Name];
}

Value& Brain::Explain(Value& Rec, const std::map<std::string, double>& Scores, const std::map<std::string, double>& Util,
	const std::string& Why)
{
	Rec.Set("why", Value(Why));
	Rec.Set("raw", NumMap(Scores));
	Rec.Set("utility", NumMap(Util));
	Value AdjV = Value::MakeObject();
	for (const std::string& O : Ids)
	{
		if (Scores.find(O) == Scores.end())
		{
			continue;
		}
		Parts P = Adj.at(O).PartsOf;
		if (HasExtraParts && !ExtraParts.empty())
		{
			auto It = ExtraParts.find(O);
			if (It != ExtraParts.end() && !It->second.Empty())
			{
				for (const auto& Kv : It->second.Items)
				{
					P.Set(Kv.first, Kv.second);
				}
			}
		}
		if (!P.Empty())
		{
			AdjV.Set(O, P.ToJson());
		}
	}
	Rec.Set("adjust", AdjV);
	std::string BestRaw;
	bool Found = false;
	for (const std::string& O : Ids)
	{
		auto It = Scores.find(O);
		if (It != Scores.end() && (!Found || It->second > Scores.at(BestRaw)))
		{
			BestRaw = O;
			Found = true;
		}
	}
	Rec.Set("best_raw", Found ? Value(BestRaw) : Value());
	const Value& Opt = Rec["option"];
	StringList Ranked;
	for (const std::string& O : Ids)
	{
		if (Util.find(O) != Util.end() && !(Opt.IsString() && Opt.Str() == O))
		{
			Ranked.push_back(O);
		}
	}
	std::sort(Ranked.begin(), Ranked.end(), [&Util](const std::string& A, const std::string& B) {
		double Ua = Util.at(A), Ub = Util.at(B);
		if (-Ua != -Ub)
		{
			return -Ua < -Ub;
		}
		return A < B;
	});
	Value Alts = Value::MakeArray();
	for (size_t I = 0; I < Ranked.size() && I < 3; ++I)
	{
		Value A = Value::MakeObject();
		A.Set("option", Value(Ranked[I]));
		A.Set("raw", Value(Scores.at(Ranked[I])));
		A.Set("utility", Value(Util.at(Ranked[I])));
		Alts.Push(A);
	}
	Rec.Set("alternatives", Alts);
	Rec.Set("profile", Profile["id"]);
	Rec.Set("difficulty", Value(Difficulty));
	return Rec;
}

Value Brain::NoOption(double Now, const std::map<std::string, double>& Scores)
{
	Value Rec = Value::MakeObject();
	Rec.Set("t", Value(Now));
	Rec.Set("kind", Value("no_option"));
	Rec.Set("option", Value());
	Rec.Set("fallback", Fallback);
	Rec.Set("retained", CurrentValue());
	Rec.Set("score", Value());
	std::string Text = Fallback.IsNull() ? std::string("nothing is allowed: waits for the game")
		: "nothing is allowed: the game uses its safe action " + Label(Fallback.IsString() ? Fallback.Str() : Fallback.Dump());
	if (HasCurrent)
	{
		Text += "; keeps " + Label(Current) + " for when options return";
	}
	Rec.Set("text", Value(Text));
	Explain(Rec, Scores, {}, "no_legal_option");
	Value Ck = Value::MakeObject();
	Ck.Set("t", Value(Now));
	Ck.Set("kind", Value("no_option"));
	Ck.Set("why", Value("no_legal_option"));
	LastCheck = Ck;
	Keep(Rec);
	return Rec;
}

Value Brain::OpenP(const Value& Features, double Now, const StringList* Allowed)
{
	std::map<std::string, double> Scores = Score(Features, Allowed);
	StringList Pool = KeysOf(Scores);
	if (Pool.empty())
	{
		return NoOption(Now, Scores);
	}
	std::map<std::string, double> Util = Utility(Scores);
	std::string Why = "best_utility";
	std::string Pick;
	bool Picked = false;
	if (St.Opening == "variety")
	{
		StringList Fair;
		for (const std::string& I : Pool)
		{
			if (Scores[I] >= St.FairFloor)
			{
				Fair.push_back(I);
			}
		}
		if (!Fair.empty())
		{
			Pick = Weighted(Fair, Util, 0.08);
			Picked = true;
			Why = "variety";
		}
	}
	if (!Picked)
	{
		double Best = MaxOf(Util, Pool);
		if (R.Randf() < St.Wildcard)
		{
			StringList Near;
			for (const std::string& I : Pool)
			{
				if (Util[I] >= Best - St.Reach)
				{
					Near.push_back(I);
				}
			}
			Pick = Near[R.Randi(Near.size())];
			Why = "wildcard";
		}
		else
		{
			Pick = Sample(Util, Pool, St.Temperature);
		}
	}
	Value Rec = Value::MakeObject();
	Rec.Set("t", Value(Now));
	Rec.Set("kind", Value("open"));
	Rec.Set("option", Value(Pick));
	Rec.Set("score", Value(Scores[Pick]));
	Rec.Set("text", Value(Fmt("opens with %s (rates its chances at %lld%%)", Label(Pick).c_str(), Pct(Scores[Pick]))));
	std::string COpt, CNote;
	bool HasCounter = MemoryCounter(Pool, true, COpt, CNote);
	double Window = 0.08 * (0.5 + TraitValue("counter_strength"));
	if (HasCounter && Util[COpt] >= Util[Pick] - Window)
	{
		Pick = COpt;
		Rec = Value::MakeObject();
		Rec.Set("t", Value(Now));
		Rec.Set("kind", Value("counter"));
		Rec.Set("option", Value(Pick));
		Rec.Set("score", Value(Scores[Pick]));
		Rec.Set("note", Value(CNote));
		Rec.Set("text", Value("opens with " + Label(Pick) + ": you " + CNote));
		Why = "counter";
	}
	Explain(Rec, Scores, Util, Why);
	SetCurrent(Pick);
	LastSwitch = Now;
	NextThink = Now + St.RethinkEvery;
	Value Ck = Value::MakeObject();
	Ck.Set("t", Value(Now));
	Ck.Set("kind", Rec["kind"]);
	Ck.Set("why", Value(Why));
	LastCheck = Ck;
	Keep(Rec);
	return Rec;
}

Value Brain::ThinkP(const Value& Features, double Now, const StringList* Allowed, bool CanSwitch)
{
	if (!HasCurrent)
	{
		return OpenP(Features, Now, Allowed);
	}
	if (Allowed && !Contains(*Allowed, Current))
	{
		std::map<std::string, double> Scores = Score(Features, Allowed);
		if (Scores.empty())
		{
			return NoOption(Now, Scores);
		}
		std::map<std::string, double> Util = Utility(Scores);
		std::string Best;
		bool Found = false;
		for (const std::string& Oid : Ids)
		{
			auto It = Util.find(Oid);
			if (It != Util.end() && (!Found || It->second > Util[Best]))
			{
				Best = Oid;
				Found = true;
			}
		}
		Value Rec = Value::MakeObject();
		Rec.Set("t", Value(Now));
		Rec.Set("kind", Value("forced"));
		Rec.Set("option", Value(Best));
		Rec.Set("score", Value(Scores[Best]));
		Rec.Set("from", Value(Current));
		Rec.Set("text", Value(Fmt("changes to %s: %s is not available now (rates %s at %lld%%)", Label(Best).c_str(),
			Label(Current).c_str(), Label(Best).c_str(), Pct(Scores[Best]))));
		Explain(Rec, Scores, Util, "forced");
		SetCurrent(Best);
		LastSwitch = Now;
		NextThink = Now + St.RethinkEvery;
		Value Ck = Value::MakeObject();
		Ck.Set("t", Value(Now));
		Ck.Set("kind", Value("forced"));
		Ck.Set("why", Value("forced"));
		LastCheck = Ck;
		Keep(Rec);
		return Rec;
	}
	if (St.RethinkEvery <= 0.0)
	{
		Value Ck = Value::MakeObject();
		Ck.Set("t", Value(Now));
		Ck.Set("kind", Value("hold"));
		Ck.Set("why", Value("never_rethinks"));
		LastCheck = Ck;
		return Value();
	}
	if (Now + TimeEps < NextThink)
	{
		Value Ck = Value::MakeObject();
		Ck.Set("t", Value(Now));
		Ck.Set("kind", Value("hold"));
		Ck.Set("why", Value("waiting"));
		Ck.Set("next_think", Value(NextThink));
		LastCheck = Ck;
		return Value();
	}
	std::map<std::string, double> Scores = Score(Features, Allowed);
	NextThink = Now + St.RethinkEvery;
	std::map<std::string, double> Util = Utility(Scores);
	auto CurIt = Util.find(Current);
	double Cur = CurIt == Util.end() ? 0.0 : CurIt->second;
	std::string Best = Current;
	double Bu = Cur;
	for (const std::string& Oid : Ids)
	{
		auto It = Util.find(Oid);
		if (It != Util.end() && It->second > Bu)
		{
			Best = Oid;
			Bu = It->second;
		}
	}
	std::string Why;
	if (Best == Current)
	{
		Why = "current_is_best";
	}
	else if (Bu - Cur < St.Margin)
	{
		Why = "margin_not_met";
	}
	else if (!CanSwitch)
	{
		Why = "game_blocked_switch";
	}
	else if (Now - LastSwitch + TimeEps < St.Commit)
	{
		Why = "commitment_lock";
	}
	if (Why.empty())
	{
		Value Rec = Value::MakeObject();
		Rec.Set("t", Value(Now));
		Rec.Set("kind", Value("switch"));
		Rec.Set("option", Value(Best));
		Rec.Set("score", Value(Scores[Best]));
		Rec.Set("from", Value(Current));
		Rec.Set("from_score", Value(Scores[Current]));
		Rec.Set("text", Value(Fmt("changes to %s (rates it %lld%% against %lld%% for %s)", Label(Best).c_str(), Pct(Scores[Best]),
			Pct(Scores[Current]), Label(Current).c_str())));
		Explain(Rec, Scores, Util, "better_utility");
		SetCurrent(Best);
		LastSwitch = Now;
		Value Ck = Value::MakeObject();
		Ck.Set("t", Value(Now));
		Ck.Set("kind", Value("switch"));
		Ck.Set("why", Value("better_utility"));
		LastCheck = Ck;
		Keep(Rec);
		return Rec;
	}
	if (Why == "commitment_lock")
	{
		LookAtUnlock();
	}
	Value Ck = Value::MakeObject();
	Ck.Set("t", Value(Now));
	Ck.Set("kind", Value("hold"));
	Ck.Set("why", Value(Why));
	Ck.Set("best", Value(Best));
	Ck.Set("gap", Value(Bu - Cur));
	Ck.Set("commit_until", Value(LastSwitch + St.Commit));
	LastCheck = Ck;
	return Value();
}

Value Brain::State() const
{
	Value O = Value::MakeObject();
	O.Set("current", CurrentValue());
	O.Set("last_switch", Value(LastSwitch));
	O.Set("next_think", Value(NextThink));
	O.Set("rng", Value(static_cast<long long>(R.S)));
	Value S = Value::MakeArray();
	for (const Value& Rec : Story)
	{
		S.Push(Rec);
	}
	O.Set("story", S);
	return O;
}

void Brain::Restore(const Value& D)
{
	// a save from a different model may name an option this one lacks: open afresh at the next think
	const Value& C = D["current"];
	if (C.IsString() && Contains(Ids, C.Str()))
	{
		SetCurrent(C.Str());
	}
	else
	{
		HasCurrent = false;
		Current.clear();
	}
	LastSwitch = D.Get("last_switch", Value(-1e9)).Num();
	NextThink = D.Get("next_think", Value(0.0)).Num();
	if (D.Has("rng"))
	{
		R.S = static_cast<uint64_t>(D["rng"].Num());
	}
	Story.clear();
	const Value& S = D["story"];
	size_t Start = S.Size() > StoryMax ? S.Size() - StoryMax : 0;
	for (size_t I = Start; I < S.Size(); ++I)
	{
		Story.push_back(S.At(I));
	}
}

} // namespace jacgb
