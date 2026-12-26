// Just Another Classifier Game Brain for Unreal Engine: models, brains, starter matches, teams and match logs.
#include "JacGameBrainObjects.h"
#include "JacGameBrainConvert.h"
#include "JacGameBrainModule.h"

using namespace JacUE;

FJacReceipt FJacReceipt::FromValue(const jacgb::Value& V)
{
	FJacReceipt R;
	if (!V.IsObject())
	{
		return R;
	}
	R.bValid = true;
	R.Kind = V["kind"].IsString() ? ToF(V["kind"].Str()) : FString();
	R.Option = V["option"].IsString() ? ToF(V["option"].Str()) : FString();
	R.From = V["from"].IsString() ? ToF(V["from"].Str()) : FString();
	R.Score = V["score"].Num();
	R.Time = V["t"].Num();
	R.Text = V["text"].IsString() ? ToF(V["text"].Str()) : FString();
	R.Why = V["why"].IsString() ? ToF(V["why"].Str()) : FString();
	R.Fallback = V["fallback"].IsString() ? ToF(V["fallback"].Str()) : FString();
	R.Json = Dump(V);
	return R;
}

// -- model ------------------------------------------------------------------------------------------------------

TArray<FString> UJacModel::GetOptions() const
{
	return Core ? ToArray(Core->Ids) : TArray<FString>();
}

TArray<FString> UJacModel::GetFeatures() const
{
	return Core ? ToArray(Core->Features) : TArray<FString>();
}

FString UJacModel::GetLabel(const FString& Option) const
{
	return Core ? ToF(Core->Label(ToStd(Option))) : Option;
}

FString UJacModel::ToJson() const
{
	return Core ? Dump(Core->Raw) : FString(TEXT("null"));
}

// -- brain ------------------------------------------------------------------------------------------------------

FJacReceipt UJacBrain::Open(const TMap<FString, double>& Features, double Now, const TArray<FString>& Allowed, bool bRestrictToAllowed)
{
	if (!Core)
	{
		return FJacReceipt();
	}
	try
	{
		jacgb::StringList A = ToList(Allowed);
		return FJacReceipt::FromValue(Core->Open(FeaturesValue(Features), Now, bRestrictToAllowed ? &A : nullptr));
	}
	catch (const std::exception& E)
	{
		UE_LOG(LogJacGameBrain, Warning, TEXT("Open: %s"), *ToF(E.what()));
		return FJacReceipt();
	}
}

FJacReceipt UJacBrain::Think(const TMap<FString, double>& Features, double Now, const TArray<FString>& Allowed, bool bRestrictToAllowed,
	bool bCanSwitch)
{
	if (!Core)
	{
		return FJacReceipt();
	}
	try
	{
		jacgb::StringList A = ToList(Allowed);
		return FJacReceipt::FromValue(Core->Think(FeaturesValue(Features), Now, bRestrictToAllowed ? &A : nullptr, bCanSwitch));
	}
	catch (const std::exception& E)
	{
		UE_LOG(LogJacGameBrain, Warning, TEXT("Think: %s"), *ToF(E.what()));
		return FJacReceipt();
	}
}

FJacReceipt UJacBrain::ThinkJson(const FString& FeaturesJson, double Now, const FString& AllowedJson, bool bCanSwitch, FString& Error)
{
	if (!Core)
	{
		Error = TEXT("no brain");
		return FJacReceipt();
	}
	jacgb::Value F, A;
	if (!Parse(FeaturesJson, F, Error) || !Parse(AllowedJson.IsEmpty() ? FString(TEXT("null")) : AllowedJson, A, Error))
	{
		return FJacReceipt();
	}
	try
	{
		jacgb::StringList List;
		for (const jacgb::Value& X : A.Elements())
		{
			List.push_back(X.Str());
		}
		return FJacReceipt::FromValue(Core->Think(F, Now, A.IsNull() ? nullptr : &List, bCanSwitch));
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return FJacReceipt();
	}
}

TMap<FString, double> UJacBrain::Score(const TMap<FString, double>& Features, const TArray<FString>& Allowed, bool bRestrictToAllowed) const
{
	TMap<FString, double> Out;
	if (!Core)
	{
		return Out;
	}
	try
	{
		jacgb::StringList A = ToList(Allowed);
		for (const auto& Kv : Core->Score(FeaturesValue(Features), bRestrictToAllowed ? &A : nullptr))
		{
			Out.Add(ToF(Kv.first), Kv.second);
		}
	}
	catch (const std::exception& E)
	{
		UE_LOG(LogJacGameBrain, Warning, TEXT("Score: %s"), *ToF(E.what()));
	}
	return Out;
}

FString UJacBrain::GetCurrentOption() const
{
	return Core && Core->HasCurrent ? ToF(Core->Current) : FString();
}

bool UJacBrain::HasPlan() const
{
	return Core && Core->HasCurrent;
}

FString UJacBrain::GetLastCheckJson() const
{
	return Core ? Dump(Core->LastCheck) : FString(TEXT("null"));
}

FString UJacBrain::GetStoryJson() const
{
	jacgb::Value A = jacgb::Value::MakeArray();
	if (Core)
	{
		for (const jacgb::Value& R : Core->Story)
		{
			A.Push(R);
		}
	}
	return Dump(A);
}

FString UJacBrain::GetTraceJson() const
{
	jacgb::Value A = jacgb::Value::MakeArray();
	if (Core)
	{
		for (const jacgb::Value& R : Core->TraceLog)
		{
			A.Push(R);
		}
	}
	return Dump(A);
}

FString UJacBrain::GetStyleJson() const
{
	return Core ? Dump(Core->St.ToJson()) : FString(TEXT("null"));
}

FString UJacBrain::SaveState() const
{
	return Core ? Dump(Core->State()) : FString(TEXT("null"));
}

bool UJacBrain::RestoreState(const FString& StateJson, FString& Error)
{
	jacgb::Value V;
	if (!Core)
	{
		Error = TEXT("no brain");
		return false;
	}
	if (!Parse(StateJson, V, Error))
	{
		return false;
	}
	if (!V.IsObject() || !V.Has("rng"))
	{
		Error = TEXT("not a saved brain (it needs current, last_switch, next_think, rng and story)");
		return false;
	}
	Core->Restore(V);
	return true;
}

FString UJacBrain::GetMemoryJson() const
{
	return Core && Core->HasMemory ? Dump(Core->Mem.ToJson()) : FString(TEXT("null"));
}

void UJacBrain::RememberMatch(const TMap<FString, double>& Traits)
{
	if (Core)
	{
		Core->HasMemory = true;
		Core->Mem.Remember(FeaturesValue(Traits));
	}
}

// -- starter ----------------------------------------------------------------------------------------------------

FString UJacStarterGame::GetId() const
{
	return Core ? ToF(Core->Id) : FString();
}

FString UJacStarterGame::GetDisplayName() const
{
	return Core ? ToF(Core->Name) : FString();
}

int32 UJacStarterGame::GetSides() const
{
	return Core ? Core->Sides : 0;
}

int32 UJacStarterGame::GetAgentsPerSide() const
{
	return Core ? Core->AgentsPerSide : 0;
}

TArray<FString> UJacStarterGame::GetOptions() const
{
	return Core ? ToArray(Core->OptionIds) : TArray<FString>();
}

TArray<FString> UJacStarterGame::GetFeatureNames() const
{
	return Core ? ToArray(Core->FeatureNames) : TArray<FString>();
}

FString UJacStarterGame::ToJson() const
{
	return Core ? Dump(Core->Spec) : FString(TEXT("null"));
}

TArray<int32> UJacStarterMatch::GetActingSides() const
{
	TArray<int32> Out;
	if (Core)
	{
		for (int I : Core->Acting())
		{
			Out.Add(I);
		}
	}
	return Out;
}

TArray<FString> UJacStarterMatch::GetAllowed(int32 Side, int32 Agent, const TArray<FString>& Taken) const
{
	if (!Core || Side < 0 || Side >= Core->N || Agent < 0 || Agent >= Core->Aps)
	{
		return TArray<FString>();
	}
	return ToArray(Core->Allowed(Side, Agent, ToList(Taken)));
}

TMap<FString, double> UJacStarterMatch::Observe(int32 Side) const
{
	if (!Core || Side < 0 || Side >= Core->N)
	{
		return TMap<FString, double>();
	}
	return NumMap(Core->Observe(Side));
}

static jacgb::Choices ToChoices(const TMap<FString, FString>& Choices)
{
	jacgb::Choices Ch;
	for (const TPair<FString, FString>& Kv : Choices)
	{
		FString L, R;
		if (Kv.Key.Split(TEXT(":"), &L, &R) && L.IsNumeric() && R.IsNumeric())
		{
			Ch[jacgb::Seat(FCString::Atoi(*L), FCString::Atoi(*R))] = ToStd(Kv.Value);
		}
	}
	return Ch;
}

TMap<FString, double> UJacStarterMatch::ObserveAgent(int32 Side, int32 Agent, const TMap<FString, FString>& ChosenThisTick) const
{
	if (!Core || Side < 0 || Side >= Core->N || Agent < 0 || Agent >= Core->Aps)
	{
		return TMap<FString, double>();
	}
	return NumMap(Core->ObserveAgent(Side, Agent, ToChoices(ChosenThisTick)));
}

bool UJacStarterMatch::Step(const TMap<FString, FString>& Choices)
{
	if (!Core)
	{
		return true;
	}
	jacgb::Choices Ch = ToChoices(Choices);
	try
	{
		return Core->Step(Ch);
	}
	catch (const std::exception& E)
	{
		UE_LOG(LogJacGameBrain, Error, TEXT("Step: %s"), *ToF(E.what()));
		return true;
	}
}

bool UJacStarterMatch::IsOver() const
{
	return !Core || Core->Over;
}

double UJacStarterMatch::GetTime() const
{
	return Core ? Core->T : 0.0;
}

int32 UJacStarterMatch::GetWinner() const
{
	return Core ? Core->Winner : -1;
}

FString UJacStarterMatch::GetResultJson() const
{
	return Core ? Dump(Core->Result()) : FString(TEXT("null"));
}

TMap<FString, double> UJacStarterMatch::GetSideState(int32 Side) const
{
	if (!Core || Side < 0 || Side >= Core->N)
	{
		return TMap<FString, double>();
	}
	return NumMap(Core->SideState(Side));
}

TMap<FString, double> UJacStarterMatch::GetSharedState() const
{
	return Core ? NumMap(Core->SharedState()) : TMap<FString, double>();
}

FString UJacStarterMatch::GetLogJson() const
{
	jacgb::Value A = jacgb::Value::MakeArray();
	if (Core)
	{
		for (const jacgb::Value& L : Core->Log)
		{
			A.Push(L);
		}
	}
	return Dump(A);
}

// -- team -------------------------------------------------------------------------------------------------------

FString UJacTeam::Step(double Now, const FString& ObservationsJson, const FString& RequestsJson, FString& Error)
{
	if (!Core)
	{
		Error = TEXT("no team");
		return FString();
	}
	jacgb::Value Obs, Rq;
	if (!Parse(ObservationsJson, Obs, Error) || !Parse(RequestsJson.IsEmpty() ? FString(TEXT("[]")) : RequestsJson, Rq, Error))
	{
		return FString();
	}
	try
	{
		return Dump(Core->Step(Now, Obs, Rq));
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return FString();
	}
}

FString UJacTeam::GetSlotOption(const FString& Slot) const
{
	if (!Core)
	{
		return FString();
	}
	jacgb::Brain* B = Core->Find(ToStd(Slot));
	return B && B->HasCurrent ? ToF(B->Current) : FString();
}

FString UJacTeam::SaveState() const
{
	return Core ? Dump(Core->State()) : FString(TEXT("null"));
}

bool UJacTeam::RestoreState(const FString& StateJson, FString& Error)
{
	jacgb::Value V;
	if (!Core)
	{
		Error = TEXT("no team");
		return false;
	}
	if (!Parse(StateJson, V, Error))
	{
		return false;
	}
	try
	{
		Core->Restore(V);
		return true;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return false;
	}
}

bool UJacTeam::SetBinding(const FString& BindingJson, FString& Error)
{
	jacgb::Value V;
	if (!Core || !Parse(BindingJson, V, Error))
	{
		return false;
	}
	Core->Binding = V;
	return true;
}

// -- match log --------------------------------------------------------------------------------------------------

bool UJacMatchLog::Row(const FString& Team, double Time, const FString& Option, const TMap<FString, double>& Features, FString& Error)
{
	std::string Why;
	bool bOk = Core && Core->Row(ToStd(Team), Time, ToStd(Option), FeaturesValue(Features), &Why);
	Error = ToF(Why);
	return bOk;
}

bool UJacMatchLog::SetTeamTags(const FString& Team, const TMap<FString, FString>& Tags, FString& Error)
{
	jacgb::Value T = jacgb::Value::MakeObject();
	for (const TPair<FString, FString>& Kv : Tags)
	{
		T.Set(ToStd(Kv.Key), jacgb::Value(ToStd(Kv.Value)));
	}
	std::string Why;
	bool bOk = Core && Core->SetTags(ToStd(Team), T, &Why);
	Error = ToF(Why);
	return bOk;
}

void UJacMatchLog::SetMatchTag(const FString& Key, const FString& Value)
{
	if (Core)
	{
		Core->SetMatchTag(ToStd(Key), jacgb::Value(ToStd(Value)));
	}
}

void UJacMatchLog::SetOptionLabel(const FString& Option, const FString& Label)
{
	if (Core && !Option.IsEmpty() && !Label.IsEmpty())
	{
		Core->Labels.Set(ToStd(Option), jacgb::Value(ToStd(Label)));
	}
}

void UJacMatchLog::SetFixed(const FString& Team, const FString& Option)
{
	if (Core)
	{
		Core->SetFixed(ToStd(Team), ToStd(Option));
	}
}

bool UJacMatchLog::AppendTo(const FString& Path, const FString& Winner, double Length, FString& Error)
{
	std::string Why;
	bool bOk = Core && Core->AppendTo(ToStd(ResolvePath(Path)), Winner.IsEmpty() ? jacgb::Value() : jacgb::Value(ToStd(Winner)), Length, &Why);
	Error = ToF(Why);
	return bOk;
}
