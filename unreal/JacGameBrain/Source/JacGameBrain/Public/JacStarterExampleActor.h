// Just Another Classifier Game Brain for Unreal Engine: the example. A starter game played live by two brains with
// personalities (shown on a text render and in the log), then self-play that writes a training log and a replay.
#pragma once

#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "JacGameBrainObjects.h"

#include "JacStarterExampleActor.generated.h"

class UTextRenderComponent;

UCLASS(BlueprintType)
class JACGAMEBRAIN_API AJacStarterExampleActor : public AActor
{
	GENERATED_BODY()

public:
	AJacStarterExampleActor();

	/** A built-in starter id (racing, strategy, ...), a path to a specification, or its JSON. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	FString Starter = TEXT("racing");

	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	int64 Seed = 3;

	/** A model file for the bots (relative to the project folder); empty uses the starter's sample model. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	FString ModelFile;

	/** Personalities of the bots, one per seat (side-major); empty entries play without a personality. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	TArray<FString> Personalities = {TEXT("aggressor"), TEXT("survivor")};

	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	TArray<FString> Difficulties = {TEXT("hard"), TEXT("normal")};

	/** Real seconds between ticks of the live match. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	float SecondsPerTick = 0.25f;

	/** Self-play matches after the live one (explorer against brain), written to the training log. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	int32 SelfPlayMatches = 20;

	/** Where the training log, replay and summary go (empty: <Saved>/JacGameBrain). -JacExampleOut=<dir> overrides. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	FString OutputDir;

	/** Leave the game when done (also -JacExampleQuit on the command line). */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain Example")
	bool bQuitWhenDone = false;

	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, Category = "Game Brain Example")
	TObjectPtr<UTextRenderComponent> Text;

	UPROPERTY(BlueprintReadOnly, Category = "Game Brain Example")
	TObjectPtr<UJacStarterMatch> Match;

	UPROPERTY(BlueprintReadOnly, Category = "Game Brain Example")
	TArray<TObjectPtr<UJacBrain>> Brains;

	/** Plays the remaining self-play and writes the files; called when the live match ends. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain Example")
	bool RunSelfPlay(FString& Summary);

protected:
	virtual void BeginPlay() override;
	virtual void Tick(float DeltaSeconds) override;

private:
	void TickMatch();
	void Finish();
	void Fail(const FString& Why);

	float Accumulated = 0.0f;
	bool bDone = false;
	TArray<FString> Lines;
	TArray<FString> Receipts;
};
