// Just Another Classifier Game Brain for Unreal Engine: the example actor.
#include "JacStarterExampleActor.h"
#include "JacGameBrainConvert.h"
#include "JacGameBrainLibrary.h"
#include "JacGameBrainModule.h"

#include "Components/TextRenderComponent.h"
#include "Engine/Engine.h"
#include "HAL/FileManager.h"
#include "HAL/PlatformMisc.h"
#include "Misc/CommandLine.h"
#include "Misc/FileHelper.h"
#include "Misc/OutputDeviceRedirector.h"
#include "Misc/Parse.h"
#include "Misc/Paths.h"

AJacStarterExampleActor::AJacStarterExampleActor()
{
	PrimaryActorTick.bCanEverTick = true;
	Text = CreateDefaultSubobject<UTextRenderComponent>(TEXT("Text"));
	RootComponent = Text;
	Text->SetHorizontalAlignment(EHTA_Center);
	Text->SetVerticalAlignment(EVRTA_TextCenter);
	Text->SetWorldSize(18.0f);
	Text->SetTextRenderColor(FColor(255, 220, 120));
	Text->SetText(FText::FromString(TEXT("Just Another Classifier Game Brain")));
}

void AJacStarterExampleActor::Fail(const FString& Why)
{
	UE_LOG(LogJacGameBrain, Error, TEXT("example: %s"), *Why);
	Text->SetText(FText::FromString(TEXT("Game Brain example: ") + Why));
	bDone = true;
	if (bQuitWhenDone)
	{
		if (GLog)
		{
			GLog->Flush();
		}
		FPlatformMisc::RequestExitWithStatus(true, 1);
	}
}

void AJacStarterExampleActor::BeginPlay()
{
	Super::BeginPlay();
	const TCHAR* Cmd = FCommandLine::Get();
	FString Ignored;
	if (FParse::Value(Cmd, TEXT("JacParity="), Ignored) || FParse::Value(Cmd, TEXT("JacAdapter="), Ignored))
	{
		bDone = true;  // the command line modes own this run
		return;
	}
	FParse::Value(Cmd, TEXT("JacExampleOut="), OutputDir);
	if (FParse::Param(Cmd, TEXT("JacExampleQuit")))
	{
		bQuitWhenDone = true;
		SecondsPerTick = 0.0f;  // as fast as frames come
	}
	if (OutputDir.IsEmpty())
	{
		OutputDir = FPaths::Combine(FPaths::ProjectSavedDir(), TEXT("JacGameBrain"));
	}
	OutputDir = JacUE::ResolvePath(OutputDir);
	FString Error;
	UJacStarterGame* Game = UJacGameBrainLibrary::LoadStarter(Starter, Error);
	if (!Game)
	{
		Fail(Error);
		return;
	}
	UJacModel* Model = ModelFile.IsEmpty() ? UJacGameBrainLibrary::LoadBuiltinModel(Game->GetId(), Error)
		: UJacGameBrainLibrary::LoadModelFromFile(ModelFile, Error);
	if (!Model)
	{
		Fail(Error);
		return;
	}
	Match = UJacGameBrainLibrary::CreateStarterMatch(Game, Seed, Error);
	if (!Match)
	{
		Fail(Error);
		return;
	}
	const int32 Seats = Game->GetSides() * Game->GetAgentsPerSide();
	for (int32 I = 0; I < Seats; ++I)
	{
		const FString Prof = Personalities.IsValidIndex(I) ? Personalities[I] : FString();
		const FString Diff = Difficulties.IsValidIndex(I) ? Difficulties[I] : FString(TEXT("normal"));
		UJacBrain* B = UJacGameBrainLibrary::CreateBrain(Model, Diff, Seed * 100 + I + 1, Prof, FString(), FString(), true, Error);
		if (!B)
		{
			Fail(Error);
			return;
		}
		Brains.Add(B);
	}
	Lines.Add(FString::Printf(TEXT("%s: %d bots (%s), model %s"), *Game->GetDisplayName(), Seats, *FString::Join(Personalities, TEXT(", ")),
		ModelFile.IsEmpty() ? TEXT("built-in sample") : *ModelFile));
	UE_LOG(LogJacGameBrain, Display, TEXT("example: %s"), *Lines.Last());
}

void AJacStarterExampleActor::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	if (bDone || !Match)
	{
		return;
	}
	Accumulated += DeltaSeconds;
	if (Accumulated < SecondsPerTick)
	{
		return;
	}
	Accumulated = 0.0f;
	TickMatch();
}

void AJacStarterExampleActor::TickMatch()
{
	UJacStarterGame* Game = Match->Game;
	const int32 Aps = Game->GetAgentsPerSide();
	TMap<FString, FString> Choices;
	for (int32 Side : Match->GetActingSides())
	{
		TArray<FString> Taken;
		for (int32 K = 0; K < Aps; ++K)
		{
			// each agent's own view: in a team starter it includes its teammates' plans (mate_<option>)
			TMap<FString, double> Features = Match->ObserveAgent(Side, K, Choices);
			TArray<FString> Allowed = Match->GetAllowed(Side, K, Taken);
			UJacBrain* B = Brains[Side * Aps + K];
			FJacReceipt R = B->Think(Features, Match->GetTime(), Allowed, true, true);
			if (R.bValid)
			{
				const FString Line = FString::Printf(TEXT("t=%.0f seat %d:%d %s"), R.Time, Side, K, *R.Text);
				Receipts.Add(Line);
				UE_LOG(LogJacGameBrain, Display, TEXT("example: %s"), *Line);
			}
			const FString Pick = B->GetCurrentOption();
			if (!Pick.IsEmpty() && Allowed.Contains(Pick))
			{
				Choices.Add(FString::Printf(TEXT("%d:%d"), Side, K), Pick);
				Taken.Add(Pick);
			}
		}
	}
	const bool bOver = Match->Step(Choices);
	FString Board = FString::Printf(TEXT("%s  t=%.0f\n"), *Game->GetDisplayName(), Match->GetTime());
	for (int32 Side = 0; Side < Game->GetSides(); ++Side)
	{
		TArray<FString> Parts;
		for (const TPair<FString, double>& Kv : Match->GetSideState(Side))
		{
			Parts.Add(FString::Printf(TEXT("%s %.1f"), *Kv.Key, Kv.Value));
		}
		Board += FString::Printf(TEXT("seat %d [%s]: %s\n"), Side, *Brains[Side * Aps]->GetCurrentOption(), *FString::Join(Parts, TEXT("  ")));
	}
	if (Receipts.Num() > 0)
	{
		Board += Receipts.Last();
	}
	Text->SetText(FText::FromString(Board));
	if (bOver)
	{
		Finish();
	}
}

bool AJacStarterExampleActor::RunSelfPlay(FString& Summary)
{
	FString Error;
	UJacStarterGame* Game = Match ? Match->Game.Get() : UJacGameBrainLibrary::LoadStarter(Starter, Error);
	if (!Game)
	{
		Summary = Error;
		return false;
	}
	const FString Id = Game->GetId();
	const FString TrainingLogPath = FPaths::Combine(OutputDir, Id + TEXT("-selfplay.jsonl"));
	const FString ReplayPath = FPaths::Combine(OutputDir, Id + TEXT("-replay.json"));
	IFileManager::Get().Delete(*TrainingLogPath, false, true, true);
	const int32 Aps = Game->GetAgentsPerSide();
	int32 Wins[2] = {0, 0};
	int32 Draws = 0;
	for (int32 K = 0; K < SelfPlayMatches; ++K)
	{
		// an explorer (varied plans, good training data) against a brain with a personality, seats swapped each match
		auto Explorer = [Aps, K](int32 Base) {
			TArray<FString> A;
			for (int32 J = 0; J < Aps; ++J)
			{
				A.Add(FString::Printf(TEXT("{\"kind\":\"explorer\",\"seed\":%d,\"switch\":0.25,\"every\":3}"), Base + K * 10 + J));
			}
			return TEXT("[") + FString::Join(A, TEXT(",")) + TEXT("]");
		};
		auto Bot = [Aps, K](int32 Base) {
			TArray<FString> A;
			for (int32 J = 0; J < Aps; ++J)
			{
				A.Add(FString::Printf(TEXT("{\"kind\":\"brain\",\"difficulty\":\"hard\",\"seed\":%d,\"profile\":\"strategist\"}"), Base + K * 10 + J));
			}
			return TEXT("[") + FString::Join(A, TEXT(",")) + TEXT("]");
		};
		TArray<FString> SidesJson;
		const bool bSwap = (K % 2) == 1;
		for (int32 S = 0; S < Game->GetSides(); ++S)
		{
			SidesJson.Add((S == 0) != bSwap ? Explorer(1000) : Bot(5000 + S));
		}
		const FString Seats = TEXT("[") + FString::Join(SidesJson, TEXT(",")) + TEXT("]");
		FString Record;
		if (!UJacGameBrainLibrary::PlayMatch(Game, nullptr, Seed + K, Seats, K == 0, 2, Record, Error) ||
			!UJacGameBrainLibrary::AppendTrainingLog(Record, TrainingLogPath, Error))
		{
			Summary = Error;
			return false;
		}
		jacgb::Value Rec;
		JacUE::Parse(Record, Rec, Error);
		const jacgb::Value& W = Rec["result"]["winner"];
		if (W.IsNull())
		{
			++Draws;
		}
		else
		{
			const int32 Wi = static_cast<int32>(W.Num());
			const bool bExplorerWon = (Wi == 0) != bSwap;
			++Wins[bExplorerWon ? 0 : 1];
		}
	}
	// a recorded match between two bots with personalities, kept as a replay the app can play again
	{
		FString Record;
		const FString Seats = FString::Printf(TEXT("[[{\"kind\":\"brain\",\"difficulty\":\"hard\",\"seed\":%lld,\"profile\":\"aggressor\"}],")
			TEXT("[{\"kind\":\"brain\",\"difficulty\":\"normal\",\"seed\":%lld,\"profile\":\"survivor\"}]]"), Seed * 100 + 1, Seed * 100 + 2);
		if (Game->GetSides() != 2 || Aps != 1)
		{
			Summary = TEXT("the replay match needs a two-sided starter with one agent per side");
			return false;
		}
		if (!UJacGameBrainLibrary::PlayMatch(Game, nullptr, Seed, Seats, true, 0, Record, Error) ||
			!UJacGameBrainLibrary::WriteReplay(Record, FString(), ReplayPath, Error))
		{
			Summary = Error;
			return false;
		}
	}
	FString ReplayError;
	const bool bReplayOk = UJacGameBrainLibrary::CheckReplay(ReplayPath, Game, nullptr, ReplayError);
	Summary = FString::Printf(TEXT("self-play: %d matches (explorer %d, strategist bot %d, draws %d); training log %s; replay %s %s"),
		SelfPlayMatches, Wins[0], Wins[1], Draws, *TrainingLogPath, *ReplayPath, bReplayOk ? TEXT("(replay check: agrees)") : *(TEXT("(replay check failed: ") + ReplayError + TEXT(")")));
	return bReplayOk;
}

void AJacStarterExampleActor::Finish()
{
	bDone = true;
	const FString Result = Match->GetResultJson();
	Lines.Add(TEXT("live match result: ") + Result);
	Lines.Append(Receipts);
	FString Summary;
	const bool bOk = RunSelfPlay(Summary);
	Lines.Add(Summary);
	Lines.Add(bOk ? TEXT("EXAMPLE DONE") : TEXT("EXAMPLE FAILED"));
	for (const FString& L : Lines)
	{
		UE_LOG(LogJacGameBrain, Display, TEXT("example: %s"), *L);
	}
	FFileHelper::SaveStringArrayToFile(Lines, *FPaths::Combine(OutputDir, TEXT("example-summary.txt")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	const int32 Winner = Match->GetWinner();
	const FString WinnerText = Winner >= 0 ? FString::Printf(TEXT("seat %d"), Winner) : FString(TEXT("draw"));
	Text->SetText(FText::FromString(FString::Printf(TEXT("%s  t=%.0f\nwinner: %s\n%s"), *Match->Game->GetDisplayName(), Match->GetTime(), *WinnerText,
		bOk ? TEXT("self-play written: training log and replay") : *Summary)));
	if (GEngine)
	{
		GEngine->AddOnScreenDebugMessage(-1, 30.0f, FColor::Green, Summary);
	}
	if (bQuitWhenDone)
	{
		if (GLog)
		{
			GLog->Flush();
		}
		FPlatformMisc::RequestExitWithStatus(true, bOk ? 0 : 1);
	}
}
