// Just Another Classifier Game Brain for Unreal Engine: conversions between engine types and the plain C++ core.
#include "JacGameBrainConvert.h"

#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "HAL/FileManager.h"

namespace JacUE
{
std::string ToStd(const FString& S)
{
	FTCHARToUTF8 Conv(*S);
	return std::string(Conv.Get(), static_cast<size_t>(Conv.Length()));
}

FString ToF(const std::string& S)
{
	FUTF8ToTCHAR Conv(S.data(), static_cast<int32>(S.size()));
	return FString(Conv.Length(), Conv.Get());
}

jacgb::Value FeaturesValue(const TMap<FString, double>& Features)
{
	jacgb::Value O = jacgb::Value::MakeObject();
	for (const TPair<FString, double>& Kv : Features)
	{
		O.Set(ToStd(Kv.Key), jacgb::Value(Kv.Value));
	}
	return O;
}

jacgb::StringList ToList(const TArray<FString>& Items)
{
	jacgb::StringList Out;
	for (const FString& S : Items)
	{
		Out.push_back(ToStd(S));
	}
	return Out;
}

TArray<FString> ToArray(const jacgb::StringList& Items)
{
	TArray<FString> Out;
	for (const std::string& S : Items)
	{
		Out.Add(ToF(S));
	}
	return Out;
}

TMap<FString, double> NumMap(const jacgb::Value& Object)
{
	TMap<FString, double> Out;
	for (size_t I = 0; I < Object.Keys().size(); ++I)
	{
		Out.Add(ToF(Object.Keys()[I]), Object.At(I).Num());
	}
	return Out;
}

FString Dump(const jacgb::Value& V, int Indent)
{
	return ToF(V.Dump(Indent));
}

bool Parse(const FString& Text, jacgb::Value& Out, FString& Error)
{
	try
	{
		Out = jacgb::ParseJson(ToStd(Text));
		return true;
	}
	catch (const std::exception& E)
	{
		Error = ToF(E.what());
		return false;
	}
}

FString ResolvePath(const FString& Path)
{
	if (Path.IsEmpty() || !FPaths::IsRelative(Path))
	{
		return Path;
	}
	// kept relative to the project folder (not made absolute), so packaged files inside a pak are found too
	return FPaths::Combine(FPaths::ProjectDir(), Path);
}

static bool EngineRead(const std::string& Path, std::string& Out)
{
	TArray<uint8> Bytes;
	if (!FFileHelper::LoadFileToArray(Bytes, *ToF(Path), FILEREAD_Silent))
	{
		return false;
	}
	Out.assign(reinterpret_cast<const char*>(Bytes.GetData()), static_cast<size_t>(Bytes.Num()));
	return true;
}

static bool EngineWrite(const std::string& Path, const std::string& Text, bool bAppend)
{
	const FString P = ToF(Path);
	IFileManager::Get().MakeDirectory(*FPaths::GetPath(P), true);
	TArrayView<const uint8> View(reinterpret_cast<const uint8*>(Text.data()), static_cast<int32>(Text.size()));
	return FFileHelper::SaveArrayToFile(View, *P, &IFileManager::Get(), bAppend ? FILEWRITE_Append : FILEWRITE_None);
}

void InstallFileAccess()
{
	jacgb::SetFileAccess(&EngineRead, &EngineWrite);
}
}
