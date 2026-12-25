// Just Another Classifier Game Brain for Unreal Engine.
using UnrealBuildTool;

public class JacGameBrain : ModuleRules
{
	public JacGameBrain(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		// The core (Private/JacCore) is plain C++17 shared with the other runtimes' design: it reports problems with
		// exceptions, which the Unreal layer turns into Error strings and log lines.
		bEnableExceptions = true;
		// Each core file keeps its own small helpers; compile them separately.
		bUseUnity = false;
		// Decisions must match every other runtime to the last bit: no fast-math contractions, even in game targets
		// (which default to /fp:fast). The core sources also say so with pragmas.
		FPSemantics = FPSemanticsMode.Precise;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine" });
	}
}
