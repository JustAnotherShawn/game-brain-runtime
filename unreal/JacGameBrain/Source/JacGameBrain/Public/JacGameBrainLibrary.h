// Just Another Classifier Game Brain for Unreal Engine: the Blueprint entry points.
#pragma once

#include "CoreMinimal.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "JacGameBrainObjects.h"

#include "JacGameBrainLibrary.generated.h"

UCLASS()
class JACGAMEBRAIN_API UJacGameBrainLibrary : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()

public:
	// -- models and personalities ---------------------------------------------------------------------------

	/** Loads a model file (jac-game-brain/1, or the /2 envelope exported by the Games screen). Null and Error on a problem. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Model")
	static UJacModel* LoadModelFromFile(const FString& Path, FString& Error);

	/** Loads a model from JSON text. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Model")
	static UJacModel* LoadModelFromString(const FString& Json, FString& Error);

	/** The sample model of a built-in starter (strategy, racing, rpg, sports, survival, trading, cards). */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Model")
	static UJacModel* LoadBuiltinModel(const FString& StarterId, FString& Error);

	/** Problems that make a model unusable, as sentences; empty means it is fine. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Model")
	static TArray<FString> CheckModel(const FString& Json);

	/** aggressor, strategist, survivor, gambler, rival and general. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Personality")
	static TArray<FString> GetPersonalityPresets();

	/** A fresh, editable profile (jac-game-profile/1) from a preset, as JSON. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Personality")
	static FString GetPersonalityPreset(const FString& PresetId, FString& Error);

	/** Reads a profile file (jac-game-profile/1) as JSON text, for Create Brain. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Personality")
	static FString LoadProfileFromFile(const FString& Path, FString& Error);

	// -- brains ---------------------------------------------------------------------------------------------

	/**
	 * A brain for one bot. Difficulty: easy, normal or hard. Personality: empty (no personality, the 1.x behavior),
	 * a preset name, or a jac-game-profile/1 JSON. MemoryJson: {"matches": n, "traits": {...}} kept by the game, or
	 * empty. Fallback: the game's safe option when nothing is allowed, or empty. Trace keeps every receipt.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain", meta = (AdvancedDisplay = "MemoryJson,Fallback,bTrace"))
	static UJacBrain* CreateBrain(UJacModel* Model, const FString& Difficulty, int64 Seed, const FString& Personality, const FString& MemoryJson,
		const FString& Fallback, bool bTrace, FString& Error);

	/**
	 * CreateBrain with option tags: TagsJson is {"option": {"aggression": 0.8, "risk": 0.9}, ...}, your reading of
	 * each option, used by personalities. Empty uses the model's own tags.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain", meta = (AdvancedDisplay = "MemoryJson,Fallback,bTrace"))
	static UJacBrain* CreateBrainWithTags(UJacModel* Model, const FString& Difficulty, int64 Seed, const FString& Personality,
		const FString& TagsJson, const FString& MemoryJson, const FString& Fallback, bool bTrace, FString& Error);

	/** A brain with a legacy style table (jac-game-brain/1 style keys; no personality). */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	static UJacBrain* CreateBrainWithStyle(UJacModel* Model, const FString& StyleJson, int64 Seed, FString& Error);

	// -- starters, self-play, logs and replays -------------------------------------------------------------

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	static TArray<FString> GetBuiltinStarters();

	/** A built-in starter id, a path to a jac-game-starter/1 file, or the specification itself. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	static UJacStarterGame* LoadStarter(const FString& IdPathOrJson, FString& Error);

	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	static UJacStarterMatch* CreateStarterMatch(UJacStarterGame* Game, int64 Seed, FString& Error);

	/**
	 * Plays a whole match. SeatsJson lists each side's agents, for example
	 * [[{"kind":"brain","difficulty":"hard","seed":11,"profile":"aggressor"}],[{"kind":"explorer","seed":7}]];
	 * a brain uses Model (or the starter's sample model when Model is null). bRecord keeps every tick and decision;
	 * LogEvery above 0 adds a training log. Returns the jac-game-replay/1 record as JSON.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Self-play")
	static bool PlayMatch(UJacStarterGame* Game, UJacModel* Model, int64 Seed, const FString& SeatsJson, bool bRecord, int32 LogEvery,
		FString& RecordJson, FString& Error);

	/** Appends a played match's training log (trainer format, one JSON line) to a JSONL file. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Self-play")
	static bool AppendTrainingLog(const FString& RecordJson, const FString& Path, FString& Error);

	/** Writes a played match as a replay file (jac-game-replay/1) with its seats, so it can be checked again. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Self-play")
	static bool WriteReplay(const FString& RecordJson, const FString& SeatsJson, const FString& Path, FString& Error);

	/** Plays a replay file's match again from its seed and seats; true when every tick and decision agrees. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Self-play")
	static bool CheckReplay(const FString& Path, UJacStarterGame* Game, UJacModel* Model, FString& Error);

	/** A match log for a game that runs its own loop (one line per match in the trainer's format). */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	static UJacMatchLog* CreateMatchLog(const FString& MatchId, const TArray<FString>& Teams);

	// -- rosters --------------------------------------------------------------------------------------------

	/**
	 * A team from a roster (jac-game-roster/1). ModelsJson maps each slot to a model (or envelope); ProfilesJson maps
	 * slots to a profile or a preset name (a slot without one gets a neutral personality).
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Team")
	static UJacTeam* CreateTeam(const FString& RosterJson, const FString& ModelsJson, const FString& ProfilesJson, FString& Error);

	// -- checks ---------------------------------------------------------------------------------------------

	/** Replays the reference fixtures (tests/fixtures) and returns one "PARITY <fixture>: n checked, f failed" line each. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Checks")
	static bool RunParity(const FString& FixturesDir, TArray<FString>& Lines);

	/** The runtime version. */
	UFUNCTION(BlueprintPure, Category = "Game Brain")
	static FString GetRuntimeVersion();
};
