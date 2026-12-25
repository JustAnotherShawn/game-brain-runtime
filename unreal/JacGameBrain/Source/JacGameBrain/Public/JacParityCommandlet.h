// Just Another Classifier Game Brain for Unreal Engine: the parity check as a commandlet.
//   UnrealEditor-Cmd.exe Project.uproject -run=JacParity -Fixtures="<tests/fixtures>" [-JacOut="<file>"] -unattended -nullrhi
#pragma once

#include "CoreMinimal.h"
#include "Commandlets/Commandlet.h"

#include "JacParityCommandlet.generated.h"

UCLASS()
class JACGAMEBRAIN_API UJacParityCommandlet : public UCommandlet
{
	GENERATED_BODY()

public:
	UJacParityCommandlet();
	virtual int32 Main(const FString& Params) override;
};
