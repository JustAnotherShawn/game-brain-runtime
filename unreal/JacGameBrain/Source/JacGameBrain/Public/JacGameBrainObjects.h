// Just Another Classifier Game Brain for Unreal Engine: models, brains, starter matches, teams and match logs as
// UObjects, usable from Blueprint and C++. Create them with UJacGameBrainLibrary (Load Model, Create Brain, ...).
#pragma once

#include "CoreMinimal.h"
#include "UObject/Object.h"
#include "JacGameBrainTypes.h"

#include <memory>

#include "JacGameBrainObjects.generated.h"

namespace jacgb
{
struct Model;
class Brain;
struct Starter;
class StarterMatch;
class Team;
class MatchLog;
}

/** A loaded model (jac-game-brain/1, or the jac-game-brain/2 envelope the Games screen exports). */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacModel : public UObject
{
	GENERATED_BODY()

public:
	/** Option ids, sorted. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Model")
	TArray<FString> GetOptions() const;

	/** Feature names in model order. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Model")
	TArray<FString> GetFeatures() const;

	/** The option's label (its id when the model has none). */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Model")
	FString GetLabel(const FString& Option) const;

	/** The model as JSON (jac-game-brain/1). */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Model")
	FString ToJson() const;

	std::shared_ptr<const jacgb::Model> Core;
};

/** One bot's decision layer: it chooses which option (a plan, a strategy, a stance) to play and keeps a receipt. */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacBrain : public UObject
{
	GENERATED_BODY()

public:
	/**
	 * The opening choice. Features are read by the model's names (a missing name counts as 0, "bias" as 1).
	 * With bRestrictToAllowed, only options in Allowed may be chosen (an empty list means nothing is allowed).
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	FJacReceipt Open(const TMap<FString, double>& Features, double Now, const TArray<FString>& Allowed, bool bRestrictToAllowed = false);

	/**
	 * Call often (every frame is fine): it re-reads only every few seconds. Returns a valid receipt when it changes
	 * option (or opens, when it has no plan yet). Pass bCanSwitch false while a change would be wasteful.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	FJacReceipt Think(const TMap<FString, double>& Features, double Now, const TArray<FString>& Allowed, bool bRestrictToAllowed = false,
		bool bCanSwitch = true);

	/** Chance of winning from here for every (allowed) option. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	TMap<FString, double> Score(const TMap<FString, double>& Features, const TArray<FString>& Allowed, bool bRestrictToAllowed = false) const;

	/** The option in play, or empty before the opening (and after a restore that named an unknown option). */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetCurrentOption() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	bool HasPlan() const;

	/** The last check as JSON (why it held, waited or changed), or "null". */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetLastCheckJson() const;

	/** The most recent receipts (at most 64) as a JSON array. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetStoryJson() const;

	/** Every receipt (when the brain was created with Trace on) as a JSON array. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetTraceJson() const;

	/** The play style in use (timings, margin, sampling, memory) as JSON. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetStyleJson() const;

	/** Saves a match in progress (plan, timers, random stream, story) as JSON. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	FString SaveState() const;

	/** Restores SaveState(). Returns false (and the reason) for text that is not a saved brain. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	bool RestoreState(const FString& StateJson, FString& Error);

	/** The player's memory (rolling traits per player) as JSON, or "null". */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Brain")
	FString GetMemoryJson() const;

	/** Adds what the player did this match to the memory (each trait 0 to 1), for example {"rushed": 1}. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Brain")
	void RememberMatch(const TMap<FString, double>& Traits);

	/** JSON forms for C++ and tools: Features is an object by name or a list in model order; Allowed "null" for all. */
	FJacReceipt ThinkJson(const FString& FeaturesJson, double Now, const FString& AllowedJson, bool bCanSwitch, FString& Error);

	std::shared_ptr<jacgb::Brain> Core;
};

/** A starter specification (jac-game-starter/1), checked and ready to play. */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacStarterGame : public UObject
{
	GENERATED_BODY()

public:
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	FString GetId() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	FString GetDisplayName() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	int32 GetSides() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	int32 GetAgentsPerSide() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	TArray<FString> GetOptions() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	TArray<FString> GetFeatureNames() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	FString ToJson() const;

	std::shared_ptr<const jacgb::Starter> Core;
};

/** One match of a starter game, played a tick at a time by the game (or by brains). */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacStarterMatch : public UObject
{
	GENERATED_BODY()

public:
	/** The sides that act this tick, in the order their choices resolve. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	TArray<int32> GetActingSides() const;

	/** The options agent Agent of side Side may choose now (Taken: exclusive options its teammates already chose). */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	TArray<FString> GetAllowed(int32 Side, int32 Agent, const TArray<FString>& Taken) const;

	/** What a brain of side Side sees: the starter's observations, by feature name. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	TMap<FString, double> Observe(int32 Side) const;

	/**
	 * What agent Agent of side Side sees, exactly as the match runner (and the app) gives it: the side's observations
	 * and, in a team starter (team_features, more than one agent per side), mate_<option> for every option, the number
	 * of teammates holding it: this tick's choice for teammates that act before Agent, the choice submitted last tick
	 * for teammates that act after it. ChosenThisTick is the map of "side:agent" to option built so far this tick (the
	 * map you then give to Step). Call it for each agent in order (agent 0 first), before GetAllowed. In a starter
	 * without team features it returns the same as Observe. The side's observations are evaluated once per tick.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	TMap<FString, double> ObserveAgent(int32 Side, int32 Agent, const TMap<FString, FString>& ChosenThisTick) const;

	/**
	 * One tick. Choices maps "side:agent" (for example "0:0") to an option. A choice that is not allowed is refused
	 * and logged. Returns true when the match is over.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Starter")
	bool Step(const TMap<FString, FString>& Choices);

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	bool IsOver() const;

	/** Match time in seconds. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	double GetTime() const;

	/** The winning side, or -1 (a draw, or not over yet). */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	int32 GetWinner() const;

	/** {"winner", "length", "scores", "state", "shared"} as JSON. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	FString GetResultJson() const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	TMap<FString, double> GetSideState(int32 Side) const;

	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	TMap<FString, double> GetSharedState() const;

	/** Refused choices, fizzles, missed turns and round winners so far, as a JSON array. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Starter")
	FString GetLogJson() const;

	UPROPERTY(BlueprintReadOnly, Category = "Game Brain|Starter")
	TObjectPtr<UJacStarterGame> Game;

	std::shared_ptr<jacgb::StarterMatch> Core;
};

/** A running roster (jac-game-roster/1): many brains, groups under commanders, directives and shared resources. */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacTeam : public UObject
{
	GENERATED_BODY()

public:
	/**
	 * One step. Observations: {slot: {"features": {...}, "allowed": [...], "can_switch": true}}; Requests:
	 * [{"slot", "resource", "amount", "priority"}]. Returns decisions, overdue and skipped slots, grants and refusals.
	 */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Team")
	FString Step(double Now, const FString& ObservationsJson, const FString& RequestsJson, FString& Error);

	/** The slot's option in play, or empty. */
	UFUNCTION(BlueprintPure, Category = "Game Brain|Team")
	FString GetSlotOption(const FString& Slot) const;

	/** A save (jac-game-team-state/1), bound to this roster and binding. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Team")
	FString SaveState() const;

	/** Restores a save; refuses one from another roster or another binding. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Team")
	bool RestoreState(const FString& StateJson, FString& Error);

	/** The resolved versions this team was built from (models, personalities, memories); saves carry it. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Team")
	bool SetBinding(const FString& BindingJson, FString& Error);

	std::shared_ptr<jacgb::Team> Core;
};

/** Match logs in the trainer's format for a game that runs its own loop: one JSON line per match. */
UCLASS(BlueprintType)
class JACGAMEBRAIN_API UJacMatchLog : public UObject
{
	GENERATED_BODY()

public:
	/** One decision: the option this team plays from now on and the features it could see. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	bool Row(const FString& Team, double Time, const FString& Option, const TMap<FString, double>& Features, FString& Error);

	/** Labels a team for the balance report, for example {"start": "north"}. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	bool SetTeamTags(const FString& Team, const TMap<FString, FString>& Tags, FString& Error);

	/** Labels the whole match, for example "map" = "islands". */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	void SetMatchTag(const FString& Key, const FString& Value);

	/** The readable name of an option, for example "push" = "Push", so a model trained on this log names it. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	void SetOptionLabel(const FString& Option, const FString& Label);

	/** Marks a team that played one option all match long (a ladder match). */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	void SetFixed(const FString& Team, const FString& Option);

	/** Appends the finished match to a JSONL file. Winner: one of the teams, or empty for a draw. */
	UFUNCTION(BlueprintCallable, Category = "Game Brain|Logs")
	bool AppendTo(const FString& Path, const FString& Winner, double Length, FString& Error);

	std::shared_ptr<jacgb::MatchLog> Core;
};
