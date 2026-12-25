// Just Another Classifier Game Brain for Unreal Engine: Blueprint types.
#pragma once

#include "CoreMinimal.h"

#include "JacGameBrainTypes.generated.h"

namespace jacgb
{
class Value;
}

/** One decision the brain made, with the reasons a person needs to check it. */
USTRUCT(BlueprintType)
struct JACGAMEBRAIN_API FJacReceipt
{
	GENERATED_BODY()

	/** False when there was no decision (the brain kept its plan). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	bool bValid = false;

	/** open, counter, switch, forced or no_option. */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Kind;

	/** The option chosen (empty for no_option). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Option;

	/** The option it changed from (switch and forced). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString From;

	/** The model's chance of winning with the option (0.01 to 0.99). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	double Score = 0.0;

	/** Match time of the decision, in seconds. */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	double Time = 0.0;

	/** The receipt in plain words, for example "changes to Air power (rates it 86% against 43% for Infantry rush)". */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Text;

	/** With a personality: why (best_utility, variety, wildcard, counter, forced, better_utility, no_legal_option). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Why;

	/** With nothing allowed: the game's safe option, if it named one. */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Fallback;

	/** The whole receipt as JSON (raw estimates, utility, leans, alternatives). */
	UPROPERTY(BlueprintReadOnly, Category = "Game Brain")
	FString Json;

	static FJacReceipt FromValue(const jacgb::Value& V);
};
