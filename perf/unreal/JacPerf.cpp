// Just Another Classifier Game Brain for Unreal Engine: the common performance protocol (perf/PROTOCOL.md).
//
// A game module for a small host project (run_perf.py writes it). When the game starts with
//     -JacPerf=<output .json> [-JacPerfBuild=<label>]
// it runs every measurement through the plugin's public Unreal API (UJacGameBrainLibrary, UJacModel, UJacBrain,
// UJacStarterGame, UJacStarterMatch), writes one JSON object and quits. Nothing here reads a private field.
#include "Modules/ModuleManager.h"
#include "Misc/CoreDelegates.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"
#include "Misc/FileHelper.h"
#include "Misc/DateTime.h"
#include "Misc/EngineVersion.h"
#include "HAL/PlatformMisc.h"
#include "HAL/PlatformTime.h"
#include "HAL/PlatformMemory.h"
#include "Dom/JsonObject.h"
#include "Serialization/JsonReader.h"
#include "Serialization/JsonSerializer.h"
#include "Serialization/JsonWriter.h"
#include "Policies/CondensedJsonPrintPolicy.h"
#include "UObject/UObjectGlobals.h"
#include "JacGameBrainLibrary.h"
#include "JacGameBrainObjects.h"
#include "JacCore/JacJson.h"

namespace JacPerf
{
static double Now()
{
	return FPlatformTime::Cycles64() * FPlatformTime::GetSecondsPerCycle64();  // QueryPerformanceCounter on Windows
}

struct FStats
{
	double Median = 0.0;
	double P99 = 0.0;
};

static FStats Stats(TArray<double>& V)
{
	FStats S;
	if (V.Num() == 0)
	{
		return S;
	}
	V.Sort();
	S.Median = V[V.Num() / 2];
	S.P99 = V[FMath::Min(V.Num() - 1, static_cast<int32>(V.Num() * 0.99))];
	return S;
}

// Private bytes (commit charge) of the process: Windows PagefileUsage, which UE reports as UsedVirtual.
static double PrivateBytes()
{
	return static_cast<double>(FPlatformMemory::GetStats().UsedVirtual);
}

// The time of the brain's next look, read from its public save (Save State: {"next_think": ...}).
static double NextThink(UJacBrain* B)
{
	const FString S = B->SaveState();
	const int32 I = S.Find(TEXT("\"next_think\":"));
	return I < 0 ? 0.0 : FCString::Atod(*S.Mid(I + 13, 40));
}

// The brain's next look time and plan, from its public save.
static void NextAndPlan(UJacBrain* B, double& Next, FString& Plan)
{
	const FString S = B->SaveState();
	const int32 I = S.Find(TEXT("\"next_think\":"));
	Next = I < 0 ? 0.0 : FCString::Atod(*S.Mid(I + 13, 40));
	Plan = B->GetCurrentOption();
}

// Forced looks by the protocol: each call is made with the clock at the brain's next look time; a call counts as a
// look when the next look time moved or the plan changed. Warm-up calls first. Returns per-call microseconds.
static TArray<double> TimeLooks(UJacBrain* B, const TMap<FString, double>& Features, const TArray<FString>& NoAllowed, int32 Warm, int32 Calls,
	int32& Looked, double& EndTime)
{
	double Next = 0.0;
	FString Plan;
	TArray<double> V;
	Looked = 0;
	for (int32 I = 0; I < Warm + Calls; ++I)
	{
		NextAndPlan(B, Next, Plan);
		const double T0 = Now();
		B->Think(Features, Next, NoAllowed, false, true);
		const double Dt = Now() - T0;
		double Next2 = 0.0;
		FString Plan2;
		NextAndPlan(B, Next2, Plan2);
		if (I >= Warm)
		{
			V.Add(Dt * 1e6);
			Looked += (Next2 != Next || Plan2 != Plan) ? 1 : 0;
		}
		EndTime = Next;
	}
	return V;
}

static double RethinkEvery(UJacBrain* B)
{
	const FString S = B->GetStyleJson();
	const int32 I = S.Find(TEXT("\"rethink_every\":"));
	return I < 0 ? 0.0 : FCString::Atod(*S.Mid(I + 16, 40));
}

// A model whose option weights are the sample's times Scale (the second and third models of the scheduling runs),
// written with the plugin's public JSON core (JacCore/JacJson.h).
static FString ScaledModel(const FString& Text, double Scale)
{
	jacgb::Value Root = jacgb::ParseJson(std::string(TCHAR_TO_UTF8(*Text)));
	jacgb::Value* M = Root.Find("model") ? Root.Find("model") : &Root;
	jacgb::Value* Opts = M->Find("options");
	const std::vector<std::string> Keys = Opts->Keys();
	for (const std::string& K : Keys)
	{
		for (jacgb::Value& X : Opts->Find(K)->Elements())
		{
			X = jacgb::Value(X.Num() * Scale);
		}
	}
	return FString(UTF8_TO_TCHAR(Root.Dump().c_str()));
}

static UJacBrain* NewBrain(UJacModel* Model, int64 Seed)
{
	FString Error;
	UJacBrain* B = UJacGameBrainLibrary::CreateBrain(Model, TEXT("hard"), Seed, FString(), FString(), FString(), false, Error);
	if (B)
	{
		B->AddToRoot();
	}
	return B;
}

static void Release(TArray<UJacBrain*>& Brains)
{
	for (UJacBrain* B : Brains)
	{
		if (B)
		{
			B->RemoveFromRoot();
		}
	}
	Brains.Reset();
}

// Between measurements only (never inside a timed loop): free the objects released so far.
static void Collect()
{
	CollectGarbage(GARBAGE_COLLECTION_KEEPFLAGS, true);
}

// One scheduling run: N agents, the given models (agents split as evenly as possible, the first models taking the
// remainder), 600 ticks of 0.1 s, synchronous or staggered first looks.
static TSharedPtr<FJsonObject> Schedule(const TArray<UJacModel*>& Models, int32 N, bool bStaggered, const TMap<FString, double>& Features,
	const TArray<FString>& NoAllowed)
{
	TArray<UJacBrain*> Brains;
	for (int32 I = 0; I < N; ++I)
	{
		const int32 Mi = static_cast<int32>((static_cast<int64>(I) * Models.Num()) / N);
		Brains.Add(NewBrain(Models[Mi], 1000 + I));  // plain brains at hard
	}
	const double Every = RethinkEvery(Brains[0]);
	const double Tick = 0.1;
	const int32 Ticks = 600;
	TArray<double> Due;      // when each brain's next look is due (its start offset before it opens)
	TArray<bool> Started;
	TArray<int32> Looks;
	for (int32 I = 0; I < N; ++I)
	{
		Due.Add(bStaggered ? Every * static_cast<double>(I) / static_cast<double>(N) : 0.0);
		Started.Add(false);
		Looks.Add(0);
	}
	TArray<double> TickMs;
	int32 Busiest = 0;
	double MaxDelay = 0.0;
	int32 CacheChecks = 0, CacheMismatches = 0;
	TArray<int32> DueNow;
	for (int32 K = 0; K < Ticks; ++K)
	{
		const double T = K * Tick;
		DueNow.Reset();
		for (int32 I = 0; I < N; ++I)
		{
			if (T + 1e-9 >= Due[I])
			{
				DueNow.Add(I);
			}
		}
		// the timed tick: what a game does each frame, ask every started brain (a brain starts at its offset)
		const double T0 = Now();
		for (int32 I = 0; I < N; ++I)
		{
			if (!Started[I])
			{
				if (T + 1e-9 < Due[I])
				{
					continue;
				}
				Started[I] = true;
			}
			Brains[I]->Think(Features, T, NoAllowed, false, true);
		}
		TickMs.Add((Now() - T0) * 1000.0);
		// bookkeeping outside the timing: the due brains looked; read their next look from their saves
		Busiest = FMath::Max(Busiest, DueNow.Num());
		for (int32 I : DueNow)
		{
			MaxDelay = FMath::Max(MaxDelay, T - Due[I]);
			++Looks[I];
			Due[I] = NextThink(Brains[I]);
		}
		if (K % 50 == 49)  // every brain's save agrees with the times kept here
		{
			for (int32 I = 0; I < N; ++I)
			{
				if (Started[I])
				{
					++CacheChecks;
					if (FMath::Abs(NextThink(Brains[I]) - Due[I]) > 1e-12)
					{
						++CacheMismatches;
					}
				}
			}
		}
	}
	double Sum = 0.0, Max = 0.0;
	for (double X : TickMs)
	{
		Sum += X;
		Max = FMath::Max(Max, X);
	}
	int32 MinLooks = MAX_int32, MaxLooks = 0;
	for (int32 L : Looks)
	{
		MinLooks = FMath::Min(MinLooks, L);
		MaxLooks = FMath::Max(MaxLooks, L);
	}
	TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
	O->SetNumberField(TEXT("agents"), N);
	O->SetNumberField(TEXT("models"), Models.Num());
	O->SetNumberField(TEXT("ticks"), Ticks);
	O->SetNumberField(TEXT("look_interval_s"), Every);
	O->SetNumberField(TEXT("tick_mean_ms"), Sum / TickMs.Num());
	O->SetNumberField(TEXT("tick_max_ms"), Max);
	TArray<double> Sorted = TickMs;
	O->SetNumberField(TEXT("tick_p99_ms"), Stats(Sorted).P99);
	int32 Over = 0;
	for (double X : TickMs)
	{
		Over += X > 1000.0 / 60.0 ? 1 : 0;
	}
	O->SetNumberField(TEXT("ticks_over_16_7_ms"), Over);
	O->SetNumberField(TEXT("looks_busiest_tick"), Busiest);
	O->SetNumberField(TEXT("max_delay_s"), MaxDelay);
	O->SetNumberField(TEXT("looks_min"), MinLooks);
	O->SetNumberField(TEXT("looks_max"), MaxLooks);
	// a look runs in the first tick at or after it is due and the next is timed from there: the interval rounded up to
	// whole ticks, then the run length divided by that, rounded down, less one for a staggered start
	const double TickedEvery = FMath::CeilToDouble(Every / Tick - 1e-9) * Tick;
	const int32 Expected = FMath::FloorToInt(Ticks * Tick / TickedEvery + 1e-9) - (bStaggered ? 1 : 0);
	O->SetNumberField(TEXT("looks_expected_min"), Expected);
	O->SetBoolField(TEXT("fair"), MinLooks >= Expected);
	O->SetBoolField(TEXT("within_one"), MaxLooks - MinLooks <= 1);
	O->SetNumberField(TEXT("due_checks"), CacheChecks);
	O->SetNumberField(TEXT("due_check_mismatches"), CacheMismatches);
	Release(Brains);
	return O;
}

static int32 Run(const FString& OutPath, const FString& Build)
{
	TSharedPtr<FJsonObject> Root = MakeShared<FJsonObject>();
	Root->SetStringField(TEXT("engine"), TEXT("Unreal Engine"));
	Root->SetStringField(TEXT("engine_version"), FEngineVersion::Current().ToString());
	Root->SetStringField(TEXT("runtime_version"), UJacGameBrainLibrary::GetRuntimeVersion());
	Root->SetStringField(TEXT("build"), Build);
	Root->SetStringField(TEXT("date"), FDateTime::UtcNow().ToIso8601());
	TSharedPtr<FJsonObject> Hw = MakeShared<FJsonObject>();
	Hw->SetStringField(TEXT("cpu"), FPlatformMisc::GetCPUBrand().TrimStartAndEnd());
	Hw->SetNumberField(TEXT("cores"), FPlatformMisc::NumberOfCores());
	Hw->SetNumberField(TEXT("logical_processors"), FPlatformMisc::NumberOfCoresIncludingHyperthreads());
	Hw->SetNumberField(TEXT("ram_bytes"), static_cast<double>(FPlatformMemory::GetConstants().TotalPhysical));
	Hw->SetStringField(TEXT("os"), FPlatformMisc::GetOSVersion());
	Root->SetObjectField(TEXT("hardware"), Hw);
	Root->SetStringField(TEXT("clock"), TEXT("FPlatformTime::Cycles64 (QueryPerformanceCounter)"));
	Root->SetNumberField(TEXT("clock_resolution_us"), FPlatformTime::GetSecondsPerCycle64() * 1e6);

	// the sample model: the racing starter's, the file the examples load (read once; parsing is timed below)
	FString ModelText;
	FFileHelper::LoadFileToString(ModelText, *(FPaths::ProjectContentDir() / TEXT("GameBrain/racing.model.json")));
	FString Error;
	UJacModel* Model = UJacGameBrainLibrary::LoadModelFromString(ModelText, Error);
	if (!Model)
	{
		FFileHelper::SaveStringToFile(TEXT("{\"error\":\"model\"}"), *OutPath);
		return 1;
	}
	Model->AddToRoot();
	TSharedPtr<FJsonObject> Mo = MakeShared<FJsonObject>();
	Mo->SetStringField(TEXT("file"), TEXT("starters/models/racing.json (jac-game-brain/2)"));
	Mo->SetNumberField(TEXT("features"), Model->GetFeatures().Num());
	Mo->SetNumberField(TEXT("options"), Model->GetOptions().Num());
	Root->SetObjectField(TEXT("model"), Mo);

	// the observation every agent uses outside the starter itself: the racing starter's first observation
	UJacStarterGame* Game = UJacGameBrainLibrary::LoadStarter(TEXT("racing"), Error);
	Game->AddToRoot();
	UJacStarterMatch* Match = UJacGameBrainLibrary::CreateStarterMatch(Game, 7, Error);
	Match->AddToRoot();
	const TMap<FString, double> Features = Match->Observe(0);
	const TArray<FString> NoAllowed;

	// 1. init
	{
		TArray<double> Load;
		for (int32 I = 0; I < 1100; ++I)
		{
			const double T0 = Now();
			UJacModel* M = UJacGameBrainLibrary::LoadModelFromString(ModelText, Error);
			const double Dt = Now() - T0;
			if (I >= 100)  // the first 100 warm up
			{
				Load.Add(Dt * 1e6);
			}
			(void)M;
		}
		TArray<double> One;
		TArray<UJacBrain*> Keep;
		for (int32 I = 0; I < 1100; ++I)
		{
			const double T0 = Now();
			UJacBrain* B = NewBrain(Model, I + 1);
			const double Dt = Now() - T0;
			Keep.Add(B);
			if (I >= 100)
			{
				One.Add(Dt * 1e6);
			}
		}
		Release(Keep);
		TArray<double> Thousand;
		for (int32 Rep = 0; Rep < 7; ++Rep)
		{
			const double T0 = Now();
			for (int32 I = 0; I < 1000; ++I)
			{
				Keep.Add(NewBrain(Model, I + 1));
			}
			const double Dt = Now() - T0;
			Release(Keep);
			if (Rep >= 2)
			{
				Thousand.Add(Dt * 1000.0);
			}
		}
		const FStats L = Stats(Load), B1 = Stats(One), BT = Stats(Thousand);
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("model_load_us"), L.Median);
		O->SetNumberField(TEXT("model_load_p99_us"), L.P99);
		O->SetNumberField(TEXT("brain_new_us"), B1.Median);
		O->SetNumberField(TEXT("brain_new_p99_us"), B1.P99);
		O->SetNumberField(TEXT("brains_1000_ms"), BT.Median);
		O->SetStringField(TEXT("note"), TEXT("model_load_us: LoadModelFromString on the file's text, median of 1,000 after 100 warm-up loads; brains_1000_ms: median of 5 batches after 2 warm-up batches"));
		Root->SetObjectField(TEXT("init"), O);
	}

	Collect();
	// 2. preprocess: the racing starter's observation for one side (Observe evaluates the starter's expressions)
	{
		for (int32 I = 0; I < 2000; ++I)
		{
			Match->Observe(0);
		}
		TArray<double> V;
		int32 Sink = 0;
		for (int32 I = 0; I < 20000; ++I)
		{
			const double T0 = Now();
			const TMap<FString, double> F = Match->Observe(I & 1);
			Sink += F.Num();
			V.Add((Now() - T0) * 1e6);
		}
		const double B0 = Now();
		for (int32 I = 0; I < 20000; ++I)
		{
			Sink += Match->Observe(I & 1).Num();
		}
		const double BatchUs = (Now() - B0) * 1e6 / 20000.0;
		const FStats S = Stats(V);
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("observe_us"), S.Median);
		O->SetNumberField(TEXT("observe_batch_mean_us"), BatchUs);
		O->SetNumberField(TEXT("observe_p99_us"), S.P99);
		O->SetNumberField(TEXT("calls"), V.Num());
		O->SetNumberField(TEXT("features_per_observation"), Sink / (2 * V.Num()));
		O->SetStringField(TEXT("note"), TEXT("UJacStarterMatch::Observe(side) on the racing starter at seed 7, alternating sides"));
		Root->SetObjectField(TEXT("preprocess"), O);
	}

	Collect();
	// 3. inference
	{
		UJacBrain* B = NewBrain(Model, 7);
		const double Every = RethinkEvery(B);
		B->Think(Features, 0.0, NoAllowed, false, true);  // opens
		int32 Looked = 0;
		double T = 0.0;
		TArray<double> Look = TimeLooks(B, Features, NoAllowed, 10000, 100000, Looked, T);
		// a batch mean as well (the per-call times are only a few clock steps long): the clock moves one whole look
		// interval per call, which is at or past the next look time, so every call is a look
		double BT = T;
		const double LB0 = Now();
		for (int32 I = 0; I < 100000; ++I)
		{
			BT += Every;
			B->Think(Features, BT, NoAllowed, false, true);
		}
		const double LookBatchUs = (Now() - LB0) * 1e6 / 100000.0;
		double NextDue = 0.0;
		FString PlanBefore;
		NextAndPlan(B, NextDue, PlanBefore);
		const double WaitAt = BT;  // the moment of the last look: the next look is a whole interval away
		for (int32 I = 0; I < 10000; ++I)
		{
			B->Think(Features, WaitAt, NoAllowed, false, true);
		}
		TArray<double> Wait;
		for (int32 I = 0; I < 100000; ++I)
		{
			const double T0 = Now();
			B->Think(Features, WaitAt, NoAllowed, false, true);
			Wait.Add((Now() - T0) * 1e6);
		}
		const double WB0 = Now();
		for (int32 I = 0; I < 100000; ++I)
		{
			B->Think(Features, WaitAt, NoAllowed, false, true);
		}
		const double WaitBatchUs = (Now() - WB0) * 1e6 / 100000.0;
		double NextAfter = 0.0;
		FString PlanAfter;
		NextAndPlan(B, NextAfter, PlanAfter);
		const bool bNeverLooked = NextAfter == NextDue && PlanAfter == PlanBefore;
		B->RemoveFromRoot();
		// the same looks with the strategist preset (the only brain here with a personality)
		FString Error2;
		UJacBrain* P = UJacGameBrainLibrary::CreateBrain(Model, TEXT("hard"), 7, TEXT("strategist"), FString(), FString(), false, Error2);
		P->AddToRoot();
		P->Think(Features, 0.0, NoAllowed, false, true);
		int32 LookedP = 0;
		double TP = 0.0;
		TArray<double> LookP = TimeLooks(P, Features, NoAllowed, 10000, 100000, LookedP, TP);
		P->RemoveFromRoot();
		const FStats L = Stats(Look), W = Stats(Wait), LP = Stats(LookP);
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("look_us"), L.Median);
		O->SetNumberField(TEXT("look_p99_us"), L.P99);
		O->SetNumberField(TEXT("wait_us"), W.Median);
		O->SetNumberField(TEXT("wait_p99_us"), W.P99);
		O->SetNumberField(TEXT("look_personality_us"), LP.Median);
		O->SetNumberField(TEXT("look_personality_p99_us"), LP.P99);
		O->SetNumberField(TEXT("look_batch_mean_us"), LookBatchUs);
		O->SetNumberField(TEXT("wait_batch_mean_us"), WaitBatchUs);
		O->SetNumberField(TEXT("calls_each"), 100000);
		O->SetNumberField(TEXT("looks_counted"), Looked);
		O->SetNumberField(TEXT("looks_counted_personality"), LookedP);
		O->SetBoolField(TEXT("wait_calls_never_looked"), bNeverLooked);
		O->SetNumberField(TEXT("look_interval_s"), Every);
		O->SetStringField(TEXT("note"), TEXT("UJacBrain::Think, racing observation, no allowed list, plain brain at hard (look_personality_us: the strategist preset). A look is forced by calling Think with the clock at the brain's next look time (read from SaveState before each call); looks_counted is how many timed calls moved the next look time or changed the plan. A wait calls again at the moment of the last look. Per-call times use a clock of clock_resolution_us steps; the batch means time 100,000 calls in one loop (looks with the clock moved one interval per call)."));
		Root->SetObjectField(TEXT("inference"), O);
	}

	Collect();
	// 4. memory
	{
		TArray<UJacBrain*> Warm;
		for (int32 I = 0; I < 1000; ++I)
		{
			Warm.Add(NewBrain(Model, I + 1));
		}
		Release(Warm);
		const double B0 = PrivateBytes();
		TArray<UJacBrain*> Keep;
		for (int32 I = 0; I < 1000; ++I)
		{
			Keep.Add(NewBrain(Model, I + 1));
		}
		const double B1 = PrivateBytes();
		Release(Keep);
		const double M0 = PrivateBytes();
		TArray<UJacModel*> Models;
		for (int32 I = 0; I < 1000; ++I)
		{
			UJacModel* M = UJacGameBrainLibrary::LoadModelFromString(ModelText, Error);
			M->AddToRoot();
			Models.Add(M);
		}
		const double M1 = PrivateBytes();
		for (UJacModel* M : Models)
		{
			M->RemoveFromRoot();
		}
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("bytes_per_brain"), (B1 - B0) / 1000.0);
		O->SetNumberField(TEXT("model_bytes"), (M1 - M0) / 1000.0);
		O->SetStringField(TEXT("counter"), TEXT("FPlatformMemory::GetStats().UsedVirtual (process private bytes, Windows PagefileUsage), before and after 1,000 live brains (after a warm-up batch) and 1,000 live loaded copies of the model, divided by 1,000"));
		Root->SetObjectField(TEXT("memory"), O);
	}

	Collect();
	// 5. scheduling
	{
		TArray<UJacModel*> One = {Model};
		UJacModel* M2 = UJacGameBrainLibrary::LoadModelFromString(ScaledModel(ModelText, 0.9), Error);
		UJacModel* M3 = UJacGameBrainLibrary::LoadModelFromString(ScaledModel(ModelText, 1.1), Error);
		M2->AddToRoot();
		M3->AddToRoot();
		TArray<UJacModel*> Three = {Model, M2, M3};
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetObjectField(TEXT("one_model_synchronous"), Schedule(One, 1000, false, Features, NoAllowed));
		Collect();
		O->SetObjectField(TEXT("one_model_staggered"), Schedule(One, 1000, true, Features, NoAllowed));
		Collect();
		O->SetObjectField(TEXT("three_models_synchronous"), Schedule(Three, 1000, false, Features, NoAllowed));
		Collect();
		O->SetObjectField(TEXT("three_models_staggered"), Schedule(Three, 1000, true, Features, NoAllowed));
		O->SetStringField(TEXT("note"), TEXT("Each tick asks every started brain to Think (as a game does each frame) and only those calls are timed. Plain brains at hard. Three models: the sample and two copies with every weight times 0.9 and 1.1, agents 334/333/333. Staggered: brain i of n makes its first call at i/n of one look interval. Due times are read from each brain's SaveState; due_checks compares every brain's save with them every 50 ticks. fair: no agent got fewer looks than 60 s divided by its look interval rounded up to whole ticks, rounded down, less one for a staggered start (looks_expected_min)."));
		Root->SetObjectField(TEXT("scheduling"), O);
		M2->RemoveFromRoot();
		M3->RemoveFromRoot();
	}

	Collect();
	// 6. full_game: the runtime's own runner, the racing starter, seed 7, both seats on the sample model at hard
	{
		const FString Seats = TEXT("[[{\"kind\":\"brain\",\"difficulty\":\"hard\",\"seed\":1}],[{\"kind\":\"brain\",\"difficulty\":\"hard\",\"seed\":2}]]");
		FString Record;
		for (int32 I = 0; I < 5; ++I)
		{
			UJacGameBrainLibrary::PlayMatch(Game, Model, 7, Seats, false, 0, Record, Error);
		}
		TArray<double> V;
		for (int32 I = 0; I < 50; ++I)
		{
			const double T0 = Now();
			UJacGameBrainLibrary::PlayMatch(Game, Model, 7, Seats, false, 0, Record, Error);
			V.Add((Now() - T0) * 1000.0);
		}
		int32 TicksPlayed = 0;
		const int32 I = Record.Find(TEXT("\"ticks_played\":"));
		if (I >= 0)
		{
			TicksPlayed = FCString::Atoi(*Record.Mid(I + 15, 12));
		}
		const FStats S = Stats(V);
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("match_ms"), S.Median);
		O->SetNumberField(TEXT("match_p99_ms"), S.P99);
		O->SetNumberField(TEXT("plays"), V.Num());
		O->SetNumberField(TEXT("ticks"), TicksPlayed);
		O->SetNumberField(TEXT("ticks_per_second"), S.Median > 0.0 ? TicksPlayed / (S.Median / 1000.0) : 0.0);
		O->SetStringField(TEXT("note"), TEXT("UJacGameBrainLibrary::PlayMatch(racing, sample model, seed 7, two brains at hard, no recording), median of 50 after 5 warm-up plays"));
		Root->SetObjectField(TEXT("full_game"), O);
	}

	Collect();
	// 7. overload: 10,000 fresh brains all due in one tick; one warm-up and 21 timed repetitions
	{
		TArray<double> V;
		int32 AllLookedReps = 0, MinLooked = MAX_int32;
		for (int32 Rep = 0; Rep < 22; ++Rep)
		{
			TArray<UJacBrain*> Brains;
			for (int32 I = 0; I < 10000; ++I)
			{
				Brains.Add(NewBrain(Model, 50000 + Rep * 10000 + I));
			}
			for (UJacBrain* B : Brains)
			{
				B->Think(Features, 0.0, NoAllowed, false, true);  // every brain opens at 0
			}
			double T = 0.0;
			TArray<double> Before;
			TArray<FString> PlanBefore;
			for (UJacBrain* B : Brains)
			{
				double N1 = 0.0;
				FString P1;
				NextAndPlan(B, N1, P1);
				Before.Add(N1);
				PlanBefore.Add(P1);
				T = FMath::Max(T, N1);
			}
			int32 DueCount = 0;
			for (double N1 : Before)
			{
				DueCount += (T + 1e-9 >= N1) ? 1 : 0;
			}
			const double T0 = Now();
			for (UJacBrain* B : Brains)
			{
				B->Think(Features, T, NoAllowed, false, true);
			}
			const double Ms = (Now() - T0) * 1000.0;
			int32 Looked = 0;
			for (int32 I = 0; I < Brains.Num(); ++I)
			{
				double N2 = 0.0;
				FString P2;
				NextAndPlan(Brains[I], N2, P2);
				Looked += (N2 != Before[I] || P2 != PlanBefore[I]) ? 1 : 0;
			}
			Release(Brains);
			Collect();
			if (Rep == 0)
			{
				continue;  // warm-up
			}
			V.Add(Ms);
			MinLooked = FMath::Min(MinLooked, Looked);
			AllLookedReps += (DueCount == 10000 && Looked == 10000) ? 1 : 0;
		}
		const FStats S = Stats(V);
		TSharedPtr<FJsonObject> O = MakeShared<FJsonObject>();
		O->SetNumberField(TEXT("brains"), 10000);
		O->SetNumberField(TEXT("repetitions"), V.Num());
		O->SetNumberField(TEXT("tick_ms"), S.Median);
		O->SetNumberField(TEXT("tick_p99_ms"), S.P99);
		O->SetNumberField(TEXT("tick_max_ms"), V[V.Num() - 1]);
		O->SetNumberField(TEXT("fewest_looked"), MinLooked);
		O->SetBoolField(TEXT("all_looked"), AllLookedReps == V.Num());
		O->SetStringField(TEXT("note"), TEXT("Each repetition: 10,000 fresh plain brains at hard open at time 0, then one tick at their latest next look time calls Think on all of them; only those calls are timed. A brain looked when its next look time moved or its plan changed. One warm-up repetition, then 21 timed."));
		Root->SetObjectField(TEXT("overload"), O);
	}

	Match->RemoveFromRoot();
	Game->RemoveFromRoot();
	Model->RemoveFromRoot();
	FString Out;
	TSharedRef<TJsonWriter<>> W = TJsonWriterFactory<>::Create(&Out);
	FJsonSerializer::Serialize(Root.ToSharedRef(), W);
	return FFileHelper::SaveStringToFile(Out, *OutPath, FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM) ? 0 : 1;
}
}

class FJacPerfModule : public FDefaultGameModuleImpl
{
public:
	virtual void StartupModule() override
	{
		FCoreDelegates::OnFEngineLoopInitComplete.AddLambda([]()
		{
			FString Out, Build;
			if (FParse::Value(FCommandLine::Get(), TEXT("JacPerf="), Out))
			{
				FParse::Value(FCommandLine::Get(), TEXT("JacPerfBuild="), Build);
				const int32 Code = JacPerf::Run(Out, Build.IsEmpty() ? FString(TEXT("unlabeled")) : Build);
				FPlatformMisc::RequestExitWithStatus(false, Code);
			}
		});
	}
};

IMPLEMENT_PRIMARY_GAME_MODULE(FJacPerfModule, JacPerf, "JacPerf");
