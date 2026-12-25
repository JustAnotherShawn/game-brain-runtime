// Just Another Classifier Game Brain for Unreal Engine: a brain as an actor component.
#pragma once

#include "CoreMinimal.h"
#include "Components/ActorComponent.h"
#include "JacGameBrainObjects.h"

#include "JacBrainComponent.generated.h"

DECLARE_DYNAMIC_MULTICAST_DELEGATE_OneParam(FJacDecisionEvent, const FJacReceipt&, Receipt);

/**
 * Gives an actor (a bot, a commander) its own brain. Set a model (a file, or a built-in starter's sample model), a
 * personality and a difficulty; call Think with the features the bot can see whenever it is convenient (every frame
 * is fine). On Decision fires when it opens or changes plan.
 */
UCLASS(ClassGroup = (AI), meta = (BlueprintSpawnableComponent), BlueprintType)
class JACGAMEBRAIN_API UJacBrainComponent : public UActorComponent
{
	GENERATED_BODY()

public:
	UJacBrainComponent();

	/** A model file (absolute, or relative to the project folder). Leave empty to use BuiltinModel. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	FString ModelFile;

	/** A built-in starter's sample model (strategy, racing, rpg, sports, survival, trading, cards). */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	FString BuiltinModel = TEXT("strategy");

	/** Empty (no personality), a preset (aggressor, strategist, survivor, gambler, rival, general) or profile JSON. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	FString Personality = TEXT("strategist");

	/** easy, normal or hard. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	FString Difficulty = TEXT("normal");

	/** The brain's random seed: the same seed, model and features give the same decisions on every platform. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	int64 Seed = 1;

	/** The game's safe option when nothing is allowed (optional). */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "Game Brain")
	FString Fallback;

	/** The option in play (empty before the opening). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString CurrentOption;

	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	TObjectPtr<UJacBrain> Brain;

	UPROPERTY(BlueprintAssignable, Category = "Game Brain")
	FJacDecisionEvent OnDecision;

	/** Builds the brain from the settings above (BeginPlay does this). Returns false and the reason on a problem. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain")
	bool InitializeBrain(FString& Error);

	/** Think with the world's time in seconds. Returns the receipt when the plan changes. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain")
	FJacReceipt Think(const TMap<FString, double>& Features, const TArray<FString>& Allowed, bool bRestrictToAllowed = false, bool bCanSwitch = true);

protected:
	virtual void BeginPlay() override;
};
