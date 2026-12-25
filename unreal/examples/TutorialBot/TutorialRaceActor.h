// The tutorial race for the Game Brain from Just Another Classifier (docs/tutorials/unreal.md).
// Two cars race; a brain chooses the bot's plan every second and the actor shows each receipt. Add these two files
// to your own game module (not the plugin) and add "JacGameBrain" and "Json" to that module's .Build.cs.
// MIT licensed, like the runtime.
#pragma once

#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "JacGameBrainObjects.h"

#include "TutorialRaceActor.generated.h"

class UTextRenderComponent;

UCLASS()
class ATutorialRaceActor : public AActor
{
	GENERATED_BODY()

public:
	ATutorialRaceActor();

	/** The model file, relative to the project folder (or a full path). */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	FString ModelFile = TEXT("Content/GameBrain/racing.model.json");

	/** aggressor, strategist, survivor, gambler, rival or general. */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	FString Personality = TEXT("aggressor");

	/** easy, normal or hard. */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	FString Difficulty = TEXT("normal");

	/** The same seed, model, personality and difficulty give the same race every time. */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	int64 Seed = 1;

	/** Real seconds per race tick (one tick is one second of race time). */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	float SecondsPerTick = 1.0f;

	/** Each finished race is added to this match log (one JSON line per race), relative to the project folder. */
	UPROPERTY(EditAnywhere, Category = "Tutorial Race")
	FString LogFile = TEXT("Saved/GameBrain/tutorial-race.jsonl");

	UPROPERTY(VisibleAnywhere, Category = "Tutorial Race")
	TObjectPtr<UTextRenderComponent> Board;

protected:
	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

private:
	struct FCar
	{
		double Progress = 0.0;
		double Speed = 0.5;
		double Tyre = 1.0;
		FString Option = TEXT("cruise");
	};

	bool LoadModel(const FString& Path);
	bool StartRace(int64 RaceSeed, const FString& RaceProfile);
	void StepRace();
	void FinishRace();
	void RunBatch();
	void ShowBoard();

	UPROPERTY()
	TObjectPtr<UJacModel> Model;

	UPROPERTY()
	TObjectPtr<UJacBrain> Brain;

	UPROPERTY()
	TObjectPtr<UJacMatchLog> Log;

	FCar Bot;
	FCar Rival;
	int32 T = 0;
	int64 CurrentSeed = 1;
	FString CurrentProfile;
	bool bRacing = false;
	float Accumulated = 0.0f;
	FString LastHold;
	TArray<FString> Receipts;
};
