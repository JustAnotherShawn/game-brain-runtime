// Just Another Classifier Game Brain for Unreal Engine: the parity check as a commandlet.
#include "JacParityCommandlet.h"
#include "JacGameBrainModule.h"

#include "Misc/Parse.h"

UJacParityCommandlet::UJacParityCommandlet()
{
	LogToConsole = true;
}

int32 UJacParityCommandlet::Main(const FString& Params)
{
	FString Fixtures, OutFile;
	if (!FParse::Value(*Params, TEXT("Fixtures="), Fixtures))
	{
		UE_LOG(LogJacGameBrain, Error, TEXT("JacParity: pass -Fixtures=<folder with parity.json, profiles.json, rosters.json, starters.json, sims.json>"));
		return 2;
	}
	FParse::Value(*Params, TEXT("JacOut="), OutFile);
	TArray<FString> Lines;
	return FJacGameBrainModule::RunParityTo(Fixtures, OutFile, Lines);
}
