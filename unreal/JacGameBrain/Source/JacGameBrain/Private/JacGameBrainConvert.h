// Just Another Classifier Game Brain for Unreal Engine: conversions between engine types and the plain C++ core.
#pragma once

#include "CoreMinimal.h"
#include "JacCore/JacCore.h"

namespace JacUE
{
std::string ToStd(const FString& S);
FString ToF(const std::string& S);
jacgb::Value FeaturesValue(const TMap<FString, double>& Features);
jacgb::StringList ToList(const TArray<FString>& Items);
TArray<FString> ToArray(const jacgb::StringList& Items);
TMap<FString, double> NumMap(const jacgb::Value& Object);
FString Dump(const jacgb::Value& V, int Indent = -1);
bool Parse(const FString& Text, jacgb::Value& Out, FString& Error);
// Installs engine file access in the core (UTF-8 paths, engine file system).
void InstallFileAccess();
// An absolute path: a relative one is taken from the project folder.
FString ResolvePath(const FString& Path);
}
