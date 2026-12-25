// Just Another Classifier Game Brain for Unreal Engine: a brain as an actor component.
#include "JacBrainComponent.h"
#include "JacGameBrainLibrary.h"
#include "JacGameBrainModule.h"

#include "Engine/World.h"

UJacBrainComponent::UJacBrainComponent()
{
	PrimaryComponentTick.bCanEverTick = false;
}

void UJacBrainComponent::BeginPlay()
{
	Super::BeginPlay();
	FString Error;
	if (!Brain && !InitializeBrain(Error))
	{
		UE_LOG(LogJacGameBrain, Error, TEXT("%s: %s"), *GetNameSafe(GetOwner()), *Error);
	}
}

bool UJacBrainComponent::InitializeBrain(FString& Error)
{
	UJacModel* Model = ModelFile.IsEmpty() ? UJacGameBrainLibrary::LoadBuiltinModel(BuiltinModel, Error)
		: UJacGameBrainLibrary::LoadModelFromFile(ModelFile, Error);
	if (!Model)
	{
		return false;
	}
	Brain = UJacGameBrainLibrary::CreateBrain(Model, Difficulty, Seed, Personality, FString(), Fallback, false, Error);
	CurrentOption.Reset();
	return Brain != nullptr;
}

FJacReceipt UJacBrainComponent::Think(const TMap<FString, double>& Features, const TArray<FString>& Allowed, bool bRestrictToAllowed, bool bCanSwitch)
{
	if (!Brain)
	{
		return FJacReceipt();
	}
	const UWorld* World = GetWorld();
	const double Now = World ? World->GetTimeSeconds() : 0.0;
	FJacReceipt R = Brain->Think(Features, Now, Allowed, bRestrictToAllowed, bCanSwitch);
	CurrentOption = Brain->GetCurrentOption();
	if (R.bValid)
	{
		OnDecision.Broadcast(R);
	}
	return R;
}
