// Just Another Classifier Game Brain for Unreal Engine: the runtime module.
#pragma once

#include "CoreMinimal.h"
#include "Modules/ModuleInterface.h"

DECLARE_LOG_CATEGORY_EXTERN(LogJacGameBrain, Log, All);

class FJacGameBrainModule : public IModuleInterface
{
public:
	virtual void StartupModule() override;
	virtual void ShutdownModule() override;

	/**
	 * Command line modes of a game build (handled once the engine has started):
	 *   -JacParity=<fixtures folder> [-JacOut=<file>]   writes the PARITY lines and exits 0 (all passed) or 1
	 *   -JacAdapter=<starter id, file or JSON>           plays one tournament match (jac-game-adapter/1) over stdin
	 *                                                   and stdout, or stderr with -JacAdapterOut=stderr, and exits
	 */
	static bool RunCommandLineModes();

	/** Writes the PARITY lines (and failures) to the log and, when OutFile is set, to that file. Returns the exit code. */
	static int32 RunParityTo(const FString& FixturesDir, const FString& OutFile, TArray<FString>& Lines);

private:
	FDelegateHandle InitHandle;
};
