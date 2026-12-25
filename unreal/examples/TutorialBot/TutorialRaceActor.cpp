// The tutorial race for the Game Brain from Just Another Classifier (docs/tutorials/unreal.md). MIT licensed.
#include "TutorialRaceActor.h"

#include "Components/TextRenderComponent.h"
#include "Dom/JsonObject.h"
#include "Engine/Engine.h"
#include "JacGameBrainLibrary.h"
#include "Misc/CommandLine.h"
#include "Misc/FileHelper.h"
#include "Misc/Parse.h"
#include "Misc/Paths.h"
#include "Serialization/JsonReader.h"
#include "Serialization/JsonSerializer.h"

// Plain IEEE arithmetic (no fused multiply-adds), so the race moves exactly as it does in the other engines.
#if defined(__clang__)
#pragma clang fp contract(off) reassociate(off)
#elif defined(_MSC_VER)
#pragma float_control(precise, on)
#pragma fp_contract(off)
#endif

DEFINE_LOG_CATEGORY_STATIC(LogTutorialRace, Log, All);

namespace
{
const int32 RaceLength = 36;  // ticks of one second

// Your own reading of each option: how aggressive and how risky it is (-1 to 1). Personalities lean on these.
const TCHAR* const OptionTags = TEXT("{\"push\": {\"aggression\": 0.8, \"risk\": 0.9}, \"cruise\": {\"aggression\": -0.3, \"risk\": -0.7}, ")
	TEXT("\"defend\": {\"aggression\": -0.4, \"risk\": -0.3}, \"overtake\": {\"aggression\": 1.0, \"risk\": 0.6}, ")
	TEXT("\"pit\": {\"aggression\": -0.8, \"risk\": -0.5}}");

// Used by the batch mode (-TutorialVary) to give each race a different personality.
const TCHAR* const Presets[] = {TEXT("aggressor"), TEXT("strategist"), TEXT("survivor"), TEXT("gambler"), TEXT("rival"), TEXT("general")};

double WetAt(int32 T)
{
	return (T >= 12 && T < 20) ? 1.0 : 0.0;
}

double Clamp01(double V)
{
	return FMath::Min(1.0, FMath::Max(0.0, V));
}
}  // namespace

ATutorialRaceActor::ATutorialRaceActor()
{
	PrimaryActorTick.bCanEverTick = true;
	Board = CreateDefaultSubobject<UTextRenderComponent>(TEXT("Board"));
	RootComponent = Board;
	Board->SetHorizontalAlignment(EHTA_Center);
	Board->SetVerticalAlignment(EVRTA_TextCenter);
	Board->SetWorldSize(16.0f);
	Board->SetTextRenderColor(FColor(255, 220, 120));
	Board->SetText(FText::FromString(TEXT("Tutorial race")));
}

// Loads a model file. A plain model without tags (the Games screen's "Model (.json)") gets the tags above, so
// personalities can lean on its options; a file that carries its own tags keeps them.
bool ATutorialRaceActor::LoadModel(const FString& Path)
{
	FString Text;
	const FString Full = FPaths::IsRelative(Path) ? FPaths::Combine(FPaths::ProjectDir(), Path) : Path;
	if (!FFileHelper::LoadFileToString(Text, *Full))
	{
		UE_LOG(LogTutorialRace, Error, TEXT("cannot read the model %s"), *Full);
		return false;
	}
	TSharedPtr<FJsonObject> Json;
	FString Format;
	if (FJsonSerializer::Deserialize(TJsonReaderFactory<>::Create(Text), Json) && Json.IsValid() &&
		Json->TryGetStringField(TEXT("format"), Format) && Format == TEXT("jac-game-brain/1") && !Json->HasField(TEXT("tags")))
	{
		Text = FString::Printf(TEXT("{\"format\": \"jac-game-brain/2\", \"model\": %s, \"provenance\": {\"tags\": %s}}"), *Text.TrimStartAndEnd(),
			OptionTags);
	}
	FString Error;
	Model = UJacGameBrainLibrary::LoadModelFromString(Text, Error);
	if (!Model)
	{
		UE_LOG(LogTutorialRace, Error, TEXT("%s"), *Error);
		return false;
	}
	return true;
}

bool ATutorialRaceActor::StartRace(int64 RaceSeed, const FString& RaceProfile)
{
	FString Error;
	Brain = UJacGameBrainLibrary::CreateBrain(Model, Difficulty, RaceSeed, RaceProfile, FString(), TEXT("cruise"), false, Error);
	if (!Brain)
	{
		UE_LOG(LogTutorialRace, Error, TEXT("%s"), *Error);
		return false;
	}
	Log = UJacGameBrainLibrary::CreateMatchLog(FString::Printf(TEXT("tutorial-race-s%lld"), RaceSeed), {TEXT("bot"), TEXT("rival")});
	TMap<FString, FString> BotTags;
	BotTags.Add(TEXT("personality"), RaceProfile);
	BotTags.Add(TEXT("difficulty"), Difficulty);
	Log->SetTeamTags(TEXT("bot"), BotTags, Error);
	Bot = FCar();
	Rival = FCar();
	Rival.Progress = 0.02;  // the rival starts a little ahead
	T = 0;
	CurrentSeed = RaceSeed;
	CurrentProfile = RaceProfile;
	LastHold.Reset();
	Receipts.Reset();
	bRacing = true;
	return true;
}

// What one car can see (features, by name) and which options it may play now.
static TMap<FString, double> Features(double MyProgress, double OtherProgress, double Speed, double Tyre, int32 T)
{
	TMap<FString, double> F;
	F.Add(TEXT("gap"), MyProgress - OtherProgress);
	F.Add(TEXT("speed"), Speed);
	F.Add(TEXT("tyre"), Tyre);
	F.Add(TEXT("wet"), WetAt(T));
	F.Add(TEXT("time"), T / 36.0);
	F.Add(TEXT("leading"), MyProgress >= OtherProgress ? 1.0 : 0.0);
	return F;
}

void ATutorialRaceActor::StepRace()
{
	// 1. The bot: features, the options it may play now, then the brain.
	const TMap<FString, double> BotSees = Features(Bot.Progress, Rival.Progress, Bot.Speed, Bot.Tyre, T);
	TArray<FString> Allowed = {TEXT("cruise"), TEXT("push")};
	Allowed.Add(Bot.Progress >= Rival.Progress ? TEXT("defend") : TEXT("overtake"));
	if (Bot.Tyre < 0.6)
	{
		Allowed.Add(TEXT("pit"));
	}
	const FJacReceipt R = Brain->Think(BotSees, T, Allowed, true);
	if (R.bValid)
	{
		const FString Line = FString::Printf(TEXT("RECEIPT t=%d %s"), T, *R.Text);
		UE_LOG(LogTutorialRace, Display, TEXT("%s"), *Line);
		Receipts.Add(FString::Printf(TEXT("t=%d %s"), T, *R.Text));
		LastHold.Reset();
	}
	else
	{
		// Why it kept its plan: waiting, current_is_best, margin_not_met, commitment_lock, ...
		TSharedPtr<FJsonObject> Check;
		FString Why;
		if (FJsonSerializer::Deserialize(TJsonReaderFactory<>::Create(Brain->GetLastCheckJson()), Check) && Check.IsValid() &&
			Check->TryGetStringField(TEXT("why"), Why))
		{
			LastHold = Why;
		}
	}
	Bot.Option = Brain->GetCurrentOption();

	// 2. The rival follows simple rules.
	if (Rival.Tyre < 0.3 + 0.05 * (CurrentSeed % 4))
	{
		Rival.Option = TEXT("pit");
	}
	else if (WetAt(T) > 0.0)
	{
		Rival.Option = TEXT("cruise");
	}
	else if (Rival.Progress < Bot.Progress)
	{
		Rival.Option = TEXT("push");
	}
	else
	{
		Rival.Option = TEXT("cruise");
	}

	// 3. Every two seconds, a log row for each car (what it saw and what it plays).
	FString Error;
	if (T % 2 == 0)
	{
		Log->Row(TEXT("bot"), T, Bot.Option, BotSees, Error);
		Log->Row(TEXT("rival"), T, Rival.Option, Features(Rival.Progress, Bot.Progress, Rival.Speed, Rival.Tyre, T), Error);
	}

	// 4. Both cars drive one second.
	for (FCar* Car : {&Bot, &Rival})
	{
		const double Wet = WetAt(T);
		if (Car->Option == TEXT("push"))
		{
			Car->Speed += 0.12;
			Car->Tyre -= 0.05;
			if (Wet > 0.0)
			{
				Car->Speed -= 0.2;  // sliding in the rain
			}
		}
		else if (Car->Option == TEXT("cruise"))
		{
			Car->Speed += (0.6 - Car->Speed) * 0.5;
			Car->Tyre -= 0.01;
		}
		else if (Car->Option == TEXT("defend"))
		{
			Car->Speed -= 0.03;
			Car->Tyre -= 0.02;
		}
		else if (Car->Option == TEXT("overtake"))
		{
			Car->Speed += 0.08;
			Car->Tyre -= 0.04;
		}
		else if (Car->Option == TEXT("pit"))
		{
			Car->Tyre = 1.0;
			Car->Speed = 0.3;
			Car->Progress -= 0.06;
		}
		Car->Speed = Clamp01(Car->Speed);
		Car->Tyre = Clamp01(Car->Tyre);
		Car->Progress += Car->Speed * 0.068 * (0.55 + 0.45 * Car->Tyre) * (1.0 - 0.25 * Wet);
		Car->Speed = Clamp01(Car->Speed - 0.02);
	}
	T += 1;
	if (Bot.Progress >= 1.0 || Rival.Progress >= 1.0 || T >= RaceLength)
	{
		FinishRace();
	}
}

void ATutorialRaceActor::FinishRace()
{
	bRacing = false;
	const FString Winner = Bot.Progress == Rival.Progress ? FString() : (Bot.Progress > Rival.Progress ? TEXT("bot") : TEXT("rival"));
	UE_LOG(LogTutorialRace, Display, TEXT("RESULT seed=%lld winner=%s length=%d bot=%.3f rival=%.3f"), CurrentSeed,
		Winner.IsEmpty() ? TEXT("draw") : *Winner, T, Bot.Progress, Rival.Progress);
	FString Error;
	if (!LogFile.IsEmpty() && !Log->AppendTo(LogFile, Winner, T, Error))
	{
		UE_LOG(LogTutorialRace, Error, TEXT("match log: %s"), *Error);
	}
}

void ATutorialRaceActor::ShowBoard()
{
	FString Text = FString::Printf(TEXT("t=%d  %s %s\nbot %.2f (%s)   rival %.2f (%s)%s\n"), T, *CurrentProfile, *Difficulty, Bot.Progress,
		*Bot.Option, Rival.Progress, *Rival.Option, WetAt(T) > 0.0 ? TEXT("   rain") : TEXT(""));
	for (int32 I = FMath::Max(0, Receipts.Num() - 4); I < Receipts.Num(); ++I)
	{
		Text += Receipts[I] + TEXT("\n");
	}
	if (!LastHold.IsEmpty())
	{
		Text += TEXT("keeps its plan: ") + LastHold;
	}
	Board->SetText(FText::FromString(Text));
}

// -TutorialRaces=N plays N races at once, writes the log and (with -TutorialQuit) leaves the game.
void ATutorialRaceActor::RunBatch()
{
	const TCHAR* Cmd = FCommandLine::Get();
	int32 Races = 1;
	FParse::Value(Cmd, TEXT("TutorialRaces="), Races);
	const bool bVary = FParse::Param(Cmd, TEXT("TutorialVary"));
	bool bOk = true;
	for (int32 I = 0; I < Races && bOk; ++I)
	{
		const int64 RaceSeed = Seed + I;
		bOk = StartRace(RaceSeed, bVary ? FString(Presets[(RaceSeed - 1) % 6]) : Personality);
		while (bOk && bRacing)
		{
			StepRace();
		}
	}
	if (FParse::Param(Cmd, TEXT("TutorialQuit")))
	{
		if (GLog)
		{
			GLog->Flush();
		}
		FPlatformMisc::RequestExitWithStatus(true, bOk ? 0 : 1);
	}
}

void ATutorialRaceActor::BeginPlay()
{
	Super::BeginPlay();
	const TCHAR* Cmd = FCommandLine::Get();
	FParse::Value(Cmd, TEXT("TutorialModel="), ModelFile);
	FParse::Value(Cmd, TEXT("TutorialProfile="), Personality);
	FParse::Value(Cmd, TEXT("TutorialDifficulty="), Difficulty);
	FParse::Value(Cmd, TEXT("TutorialSeed="), Seed);
	FParse::Value(Cmd, TEXT("TutorialLog="), LogFile);
	if (!LoadModel(ModelFile))
	{
		Board->SetText(FText::FromString(TEXT("Tutorial race: the model did not load (see the Output Log)")));
		return;
	}
	int32 Races = 0;
	if (FParse::Value(Cmd, TEXT("TutorialRaces="), Races))
	{
		RunBatch();
		return;
	}
	if (StartRace(Seed, Personality))
	{
		ShowBoard();
	}
}

void ATutorialRaceActor::Tick(float DeltaSeconds)
{
	Super::Tick(DeltaSeconds);
	if (!bRacing)
	{
		return;
	}
	Accumulated += DeltaSeconds;
	if (Accumulated < SecondsPerTick)
	{
		return;
	}
	Accumulated = 0.0f;
	StepRace();
	ShowBoard();
	if (!bRacing && GEngine)
	{
		GEngine->AddOnScreenDebugMessage(-1, 30.0f, FColor::Green, FString::Printf(TEXT("Race over: bot %.3f, rival %.3f"), Bot.Progress, Rival.Progress));
	}
}
