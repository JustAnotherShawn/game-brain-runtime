// Just Another Classifier Game Brain for Unreal Engine: the Blueprint entry points.
#include "JacGameBrainLibrary.h"
#include "JacGameBrainConvert.h"
#include "JacGameBrainModule.h"

#include "Misc/FileHelper.h"

using namespace JacUE;

static UJacModel* MakeModel(std::shared_ptr<const jacgb::Model> Core)
{
	UJacModel* M = NewObject<UJacModel>();
	M->Core = std::move(Core);
	return M;
}

UJacModel* UJacGameBrainLibrary::LoadModelFromFile(const FString& Path, FString& Error)
{
	FString Text;
	const FString Full = ResolvePath(Path);
	if (!FFileHelper::LoadFileToString(Text, *Full))
	{
		Error = FString::Printf(TEXT("cannot read %s"), *Full);
		return nullptr;
	}
	return LoadModelFromString(Text, Error);
}

UJacModel* UJacGameBrainLibrary::LoadModelFromString(const FString& Json, FString& Error)
{
	try
	{
		return MakeModel(jacgb::Model::LoadText(ToStd(Json)));
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

UJacModel* UJacGameBrainLibrary::LoadBuiltinModel(const FString& StarterId, FString& Error)
{
	std::string Text;
	if (!jacgb::BuiltinModelText(ToStd(StarterId), Text))
	{
		Error = FString::Printf(TEXT("no built-in model %s: use %s"), *StarterId, *ToF(jacgb::JoinStrings(jacgb::BuiltinStarterIds(), ", ")));
		return nullptr;
	}
	try
	{
		return MakeModel(jacgb::Model::LoadText(Text));
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

TArray<FString> UJacGameBrainLibrary::CheckModel(const FString& Json)
{
	jacgb::Value V;
	FString Error;
	if (!Parse(Json, V, Error))
	{
		return {Error};
	}
	if (V["format"].IsString() && V["format"].Str() == jacgb::BrainFormatV2 && V["model"].IsObject())
	{
		V = V["model"];
	}
	return ToArray(jacgb::Model::Problems(V));
}

TArray<FString> UJacGameBrainLibrary::GetPersonalityPresets()
{
	return ToArray(jacgb::Personality::PresetIds());
}

FString UJacGameBrainLibrary::GetPersonalityPreset(const FString& PresetId, FString& Error)
{
	try
	{
		return Dump(jacgb::Personality::Preset(ToStd(PresetId.ToLower())), 2);
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return FString();
	}
}

FString UJacGameBrainLibrary::LoadProfileFromFile(const FString& Path, FString& Error)
{
	FString Text;
	const FString Full = ResolvePath(Path);
	if (!FFileHelper::LoadFileToString(Text, *Full))
	{
		Error = FString::Printf(TEXT("cannot read %s"), *Full);
		return FString();
	}
	jacgb::Value V;
	if (!Parse(Text, V, Error))
	{
		return FString();
	}
	jacgb::StringList Problems = jacgb::Personality::Problems(V, nullptr);
	if (!Problems.empty())
	{
		Error = ToF("unusable profile: " + jacgb::JoinStrings(Problems, "; "));
		return FString();
	}
	return Text;
}

static UJacBrain* MakeBrain(UJacModel* Model, const jacgb::BrainConfig& Cfg, FString& Error)
{
	if (!Model || !Model->Core)
	{
		Error = TEXT("no model: load one first");
		return nullptr;
	}
	try
	{
		UJacBrain* B = NewObject<UJacBrain>();
		B->Core = std::make_shared<jacgb::Brain>(Model->Core, Cfg);
		return B;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

UJacBrain* UJacGameBrainLibrary::CreateBrain(UJacModel* Model, const FString& Difficulty, int64 Seed, const FString& Personality,
	const FString& MemoryJson, const FString& Fallback, bool bTrace, FString& Error)
{
	return CreateBrainWithTags(Model, Difficulty, Seed, Personality, FString(), MemoryJson, Fallback, bTrace, Error);
}

UJacBrain* UJacGameBrainLibrary::CreateBrainWithTags(UJacModel* Model, const FString& Difficulty, int64 Seed, const FString& Personality,
	const FString& TagsJson, const FString& MemoryJson, const FString& Fallback, bool bTrace, FString& Error)
{
	jacgb::BrainConfig Cfg;
	if (!TagsJson.IsEmpty())
	{
		if (!Parse(TagsJson, Cfg.Tags, Error))
		{
			return nullptr;
		}
		if (!Cfg.Tags.IsNull() && !Cfg.Tags.IsObject())
		{
			Error = TEXT("TagsJson must be an object of option tags");
			return nullptr;
		}
	}
	Cfg.Difficulty = Difficulty.IsEmpty() ? std::string("normal") : ToStd(Difficulty.ToLower());
	Cfg.Seed = Seed;
	try
	{
		Cfg.Profile = jacgb::Personality::Resolve(ToStd(Personality));
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
	if (!MemoryJson.IsEmpty())
	{
		jacgb::Value Mem;
		if (!Parse(MemoryJson, Mem, Error))
		{
			return nullptr;
		}
		if (!Mem.IsNull())
		{
			Cfg.HasMemory = true;
			Cfg.MemoryData = jacgb::Memory(Mem);
		}
	}
	if (!Fallback.IsEmpty())
	{
		Cfg.Fallback = jacgb::Value(ToStd(Fallback));
	}
	Cfg.Trace = bTrace;
	return MakeBrain(Model, Cfg, Error);
}

UJacBrain* UJacGameBrainLibrary::CreateBrainWithStyle(UJacModel* Model, const FString& StyleJson, int64 Seed, FString& Error)
{
	jacgb::BrainConfig Cfg;
	if (!Parse(StyleJson, Cfg.StyleTable, Error))
	{
		return nullptr;
	}
	if (!Cfg.StyleTable.IsObject())
	{
		Error = TEXT("a style table is a JSON object, for example {\"rethink_every\": 15, \"commit\": 30}");
		return nullptr;
	}
	Cfg.Seed = Seed;
	return MakeBrain(Model, Cfg, Error);
}

TArray<FString> UJacGameBrainLibrary::GetBuiltinStarters()
{
	return ToArray(jacgb::BuiltinStarterIds());
}

UJacStarterGame* UJacGameBrainLibrary::LoadStarter(const FString& IdPathOrJson, FString& Error)
{
	try
	{
		FString Arg = IdPathOrJson.TrimStartAndEnd();
		std::shared_ptr<const jacgb::Starter> Core;
		std::string Builtin;
		if (!Arg.StartsWith(TEXT("{")) && !jacgb::BuiltinStarterText(ToStd(Arg), Builtin))
		{
			FString Text;
			const FString Full = ResolvePath(Arg);
			if (!FFileHelper::LoadFileToString(Text, *Full))
			{
				Error = FString::Printf(TEXT("unknown starter %s: use %s, a path to a jac-game-starter/1 file or the specification itself"), *Arg,
					*ToF(jacgb::JoinStrings(jacgb::BuiltinStarterIds(), ", ")));
				return nullptr;
			}
			Core = jacgb::Starter::CompileText(ToStd(Text));
		}
		else
		{
			Core = jacgb::ResolveStarter(ToStd(Arg));
		}
		UJacStarterGame* G = NewObject<UJacStarterGame>();
		G->Core = Core;
		return G;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

UJacStarterMatch* UJacGameBrainLibrary::CreateStarterMatch(UJacStarterGame* Game, int64 Seed, FString& Error)
{
	if (!Game || !Game->Core)
	{
		Error = TEXT("no starter: load one first");
		return nullptr;
	}
	try
	{
		UJacStarterMatch* M = NewObject<UJacStarterMatch>();
		M->Game = Game;
		M->Core = std::make_shared<jacgb::StarterMatch>(Game->Core, Seed);
		return M;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

static bool ParseSeats(const FString& SeatsJson, UJacStarterGame* Game, UJacModel* Model, std::vector<std::vector<jacgb::Agent>>& Seats,
	FString& Error)
{
	jacgb::Value S;
	if (!Parse(SeatsJson, S, Error))
	{
		return false;
	}
	std::shared_ptr<const jacgb::Model> M = Model ? Model->Core : nullptr;
	jacgb::Value Tags;
	if (!M)
	{
		std::string Text;
		if (jacgb::BuiltinModelText(Game->Core->Id, Text))
		{
			M = jacgb::Model::LoadText(Text);
		}
	}
	if (!S.IsArray())
	{
		Error = TEXT("seats must list each side's agents, for example [[{\"kind\": \"random\", \"seed\": 1}], [{\"kind\": \"fixed\", \"option\": \"push\"}]]");
		return false;
	}
	for (const jacgb::Value& SideV : S.Elements())
	{
		std::vector<jacgb::Agent> Row;
		for (const jacgb::Value& A : SideV.Elements())
		{
			Row.push_back(jacgb::Agent::FromJson(A, M, Tags));
		}
		Seats.push_back(Row);
	}
	return true;
}

bool UJacGameBrainLibrary::PlayMatch(UJacStarterGame* Game, UJacModel* Model, int64 Seed, const FString& SeatsJson, bool bRecord, int32 LogEvery,
	FString& RecordJson, FString& Error)
{
	if (!Game || !Game->Core)
	{
		Error = TEXT("no starter: load one first");
		return false;
	}
	try
	{
		std::vector<std::vector<jacgb::Agent>> Seats;
		if (!ParseSeats(SeatsJson, Game, Model, Seats, Error))
		{
			return false;
		}
		jacgb::PlayOptions O;
		O.Record = bRecord;
		O.LogEvery = FMath::Max(0, LogEvery);
		jacgb::Value Rec = jacgb::Play(*Game->Core, Seed, Seats, O);
		jacgb::Value SeatsV = jacgb::Value::MakeArray();
		for (const auto& SideAgents : Seats)
		{
			jacgb::Value Row = jacgb::Value::MakeArray();
			for (const jacgb::Agent& A : SideAgents)
			{
				Row.Push(A.Describe());
			}
			SeatsV.Push(Row);
		}
		Rec.Set("seats", SeatsV);
		RecordJson = Dump(Rec);
		return true;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return false;
	}
}

bool UJacGameBrainLibrary::AppendTrainingLog(const FString& RecordJson, const FString& Path, FString& Error)
{
	jacgb::Value Rec;
	if (!Parse(RecordJson, Rec, Error))
	{
		return false;
	}
	std::string Why;
	bool bOk = jacgb::AppendTrainingRecord(ToStd(ResolvePath(Path)), Rec, &Why);
	Error = ToF(Why);
	return bOk;
}

bool UJacGameBrainLibrary::WriteReplay(const FString& RecordJson, const FString& SeatsJson, const FString& Path, FString& Error)
{
	jacgb::Value Rec;
	if (!Parse(RecordJson, Rec, Error))
	{
		return false;
	}
	if (!SeatsJson.IsEmpty())
	{
		jacgb::Value S;
		if (!Parse(SeatsJson, S, Error))
		{
			return false;
		}
		Rec.Set("seats", S);
	}
	std::string Why;
	bool bOk = jacgb::WriteReplay(ToStd(ResolvePath(Path)), Rec, nullptr, &Why);
	Error = ToF(Why);
	return bOk;
}

bool UJacGameBrainLibrary::CheckReplay(const FString& Path, UJacStarterGame* Game, UJacModel* Model, FString& Error)
{
	if (!Game || !Game->Core)
	{
		Error = TEXT("no starter: load one first");
		return false;
	}
	FString Text;
	if (!FFileHelper::LoadFileToString(Text, *ResolvePath(Path)))
	{
		Error = FString::Printf(TEXT("cannot read %s"), *Path);
		return false;
	}
	jacgb::Value Rep;
	if (!Parse(Text, Rep, Error))
	{
		return false;
	}
	try
	{
		std::shared_ptr<const jacgb::Model> M = Model ? Model->Core : nullptr;
		std::string MText;
		if (!M && jacgb::BuiltinModelText(Game->Core->Id, MText))
		{
			M = jacgb::Model::LoadText(MText);
		}
		std::string Why;
		bool bOk = jacgb::CheckReplay(Rep, *Game->Core, M, jacgb::Value(), &Why);
		Error = ToF(Why);
		return bOk;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return false;
	}
}

UJacMatchLog* UJacGameBrainLibrary::CreateMatchLog(const FString& MatchId, const TArray<FString>& Teams)
{
	UJacMatchLog* L = NewObject<UJacMatchLog>();
	L->Core = std::make_shared<jacgb::MatchLog>(ToStd(MatchId), ToList(Teams));
	return L;
}

UJacTeam* UJacGameBrainLibrary::CreateTeam(const FString& RosterJson, const FString& ModelsJson, const FString& ProfilesJson, FString& Error)
{
	jacgb::Value Roster, Models, Profiles;
	if (!Parse(RosterJson, Roster, Error) || !Parse(ModelsJson, Models, Error) ||
		!Parse(ProfilesJson.IsEmpty() ? FString(TEXT("{}")) : ProfilesJson, Profiles, Error))
	{
		return nullptr;
	}
	try
	{
		jacgb::TeamInputs In;
		for (size_t I = 0; I < Models.Keys().size(); ++I)
		{
			In.Models[Models.Keys()[I]] = jacgb::Model::Load(Models.At(I));
		}
		for (size_t I = 0; I < Profiles.Keys().size(); ++I)
		{
			const jacgb::Value& P = Profiles.At(I);
			In.Profiles[Profiles.Keys()[I]] = P.IsString() ? jacgb::Personality::Resolve(P.Str()) : P;
		}
		UJacTeam* T = NewObject<UJacTeam>();
		T->Core = std::make_shared<jacgb::Team>(Roster, In);
		return T;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return nullptr;
	}
}

bool UJacGameBrainLibrary::RunParity(const FString& FixturesDir, TArray<FString>& Lines)
{
	return FJacGameBrainModule::RunParityTo(FixturesDir, FString(), Lines) == 0;
}

FString UJacGameBrainLibrary::GetRuntimeVersion()
{
	return ToF(jacgb::RuntimeVersion);
}
