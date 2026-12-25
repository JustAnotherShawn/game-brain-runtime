// Just Another Classifier Game Brain for Unreal Engine: the runtime module and the command line modes of a game build
// (-JacParity and -JacAdapter).
#include "JacGameBrainModule.h"
#include "JacGameBrainConvert.h"

#include "HAL/PlatformMisc.h"
#include "Misc/CommandLine.h"
#include "Misc/CoreDelegates.h"
#include "Misc/FileHelper.h"
#include "Misc/OutputDeviceRedirector.h"
#include "Misc/Parse.h"
#include "Misc/Paths.h"
#include "Modules/ModuleManager.h"

#if PLATFORM_WINDOWS
#include "Windows/AllowWindowsPlatformTypes.h"
#include "Windows/WindowsHWrapper.h"
#include <cstdio>
#include "Windows/HideWindowsPlatformTypes.h"
#else
#include <cstdio>
#endif

DEFINE_LOG_CATEGORY(LogJacGameBrain);

using namespace JacUE;

namespace
{
#if PLATFORM_WINDOWS
HANDLE GProtocolOut = INVALID_HANDLE_VALUE;
HANDLE GProtocolIn = INVALID_HANDLE_VALUE;
#endif
bool GStdoutProtected = false;
std::string GInBuffer;

// The adapter owns its output channel: keep a private copy of that handle (stdout, or stderr with
// -JacAdapterOut=stderr) and point the process's stdout and stderr at NUL from here on, so nothing the engine prints
// later can break the protocol (one JSON object per line). Lines the engine prints before plugins load go to the
// process's stdout; with -JacAdapterOut=stderr the runner sends that stdout to NUL (see the README).
#if PLATFORM_WINDOWS
HANDLE OpenNul()
{
	return ::CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
}
#endif

void ProtectStdout()
{
	if (GStdoutProtected)
	{
		return;
	}
	GStdoutProtected = true;
#if PLATFORM_WINDOWS
	FString Channel;
	FParse::Value(FCommandLine::Get(), TEXT("JacAdapterOut="), Channel);
	const bool bStderr = Channel.Equals(TEXT("stderr"), ESearchCase::IgnoreCase);
	HANDLE Proc = ::GetCurrentProcess();
	HANDLE Out = ::GetStdHandle(bStderr ? STD_ERROR_HANDLE : STD_OUTPUT_HANDLE);
	HANDLE In = ::GetStdHandle(STD_INPUT_HANDLE);
	if (Out != nullptr && Out != INVALID_HANDLE_VALUE)
	{
		::DuplicateHandle(Proc, Out, Proc, &GProtocolOut, 0, 0, DUPLICATE_SAME_ACCESS);
	}
	if (In != nullptr && In != INVALID_HANDLE_VALUE)
	{
		::DuplicateHandle(Proc, In, Proc, &GProtocolIn, 0, 0, DUPLICATE_SAME_ACCESS);
	}
	FILE* Ignored = nullptr;
	freopen_s(&Ignored, "NUL", "w", stdout);
	freopen_s(&Ignored, "NUL", "w", stderr);
	::SetStdHandle(STD_OUTPUT_HANDLE, OpenNul());
	::SetStdHandle(STD_ERROR_HANDLE, OpenNul());
#endif
}

bool ReadProtocolLine(std::string& Line)
{
	while (true)
	{
		size_t Nl = GInBuffer.find('\n');
		if (Nl != std::string::npos)
		{
			Line = GInBuffer.substr(0, Nl);
			GInBuffer.erase(0, Nl + 1);
			if (!Line.empty() && Line.back() == '\r')
			{
				Line.pop_back();
			}
			return true;
		}
		if (GInBuffer.size() > 4 * 1024 * 1024)
		{
			return false;
		}
#if PLATFORM_WINDOWS
		char Buf[4096];
		DWORD Got = 0;
		if (GProtocolIn == INVALID_HANDLE_VALUE || !::ReadFile(GProtocolIn, Buf, sizeof(Buf), &Got, nullptr) || Got == 0)
		{
			return false;
		}
		GInBuffer.append(Buf, Got);
#else
		int C = std::fgetc(stdin);
		if (C == EOF)
		{
			return false;
		}
		GInBuffer.push_back(static_cast<char>(C));
#endif
	}
}

void WriteProtocolLine(const std::string& Line)
{
	std::string L = Line + "\n";
#if PLATFORM_WINDOWS
	if (GProtocolOut == INVALID_HANDLE_VALUE)
	{
		return;
	}
	size_t Done = 0;
	while (Done < L.size())
	{
		DWORD Wrote = 0;
		if (!::WriteFile(GProtocolOut, L.data() + Done, static_cast<DWORD>(L.size() - Done), &Wrote, nullptr) || Wrote == 0)
		{
			return;
		}
		Done += Wrote;
	}
#else
	std::fwrite(L.data(), 1, L.size(), stdout);
	std::fflush(stdout);
#endif
}

void ExitWith(int32 Code)
{
	if (GLog)
	{
		GLog->Flush();
	}
	FPlatformMisc::RequestExitWithStatus(true, static_cast<uint8>(Code));
}
} // namespace

void FJacGameBrainModule::StartupModule()
{
	InstallFileAccess();
	FString Starter;
	if (FParse::Value(FCommandLine::Get(), TEXT("JacAdapter="), Starter))
	{
		ProtectStdout();
	}
	if (!IsRunningCommandlet())
	{
		InitHandle = FCoreDelegates::OnFEngineLoopInitComplete.AddLambda([]() { RunCommandLineModes(); });
	}
}

void FJacGameBrainModule::ShutdownModule()
{
	if (InitHandle.IsValid())
	{
		FCoreDelegates::OnFEngineLoopInitComplete.Remove(InitHandle);
	}
}

int32 FJacGameBrainModule::RunParityTo(const FString& FixturesDir, const FString& OutFile, TArray<FString>& Lines)
{
	const FString Dir = ResolvePath(FixturesDir);
	UE_LOG(LogJacGameBrain, Display, TEXT("Game Brain %s parity check: %s"), *ToF(jacgb::RuntimeVersion), *Dir);
	std::vector<jacgb::ParityResult> Results = jacgb::RunParity(ToStd(Dir), [&Lines](const std::string& Line) {
		FString L = ToF(Line);
		Lines.Add(L);
		if (L.StartsWith(TEXT("FAIL")))
		{
			UE_LOG(LogJacGameBrain, Error, TEXT("%s"), *L);
		}
		else
		{
			UE_LOG(LogJacGameBrain, Display, TEXT("%s"), *L);
		}
	});
	long long Failed = 0;
	for (const jacgb::ParityResult& R : Results)
	{
		Failed += R.Failed;
	}
	const FString Summary = Failed == 0 ? FString(TEXT("PARITY ALL PASSED")) : FString::Printf(TEXT("PARITY FAILED: %lld"), Failed);
	Lines.Add(Summary);
	UE_LOG(LogJacGameBrain, Display, TEXT("%s"), *Summary);
	if (!OutFile.IsEmpty())
	{
		FFileHelper::SaveStringArrayToFile(Lines, *ResolvePath(OutFile), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	}
	return Failed == 0 ? 0 : 1;
}

bool FJacGameBrainModule::RunCommandLineModes()
{
	const TCHAR* Cmd = FCommandLine::Get();
	FString Fixtures, OutFile, Starter;
	if (FParse::Value(Cmd, TEXT("JacParity="), Fixtures))
	{
		FParse::Value(Cmd, TEXT("JacOut="), OutFile);
		TArray<FString> Lines;
		ExitWith(RunParityTo(Fixtures, OutFile, Lines));
		return true;
	}
	if (FParse::Value(Cmd, TEXT("JacAdapter="), Starter))
	{
		ProtectStdout();
		int32 Code = 2;
		try
		{
			std::shared_ptr<const jacgb::Starter> G;
			FString Text;
			std::string Builtin;
			if (!Starter.StartsWith(TEXT("{")) && !jacgb::BuiltinStarterText(ToStd(Starter), Builtin) &&
				FFileHelper::LoadFileToString(Text, *ResolvePath(Starter)))
			{
				G = jacgb::Starter::CompileText(ToStd(Text));
			}
			else
			{
				G = jacgb::ResolveStarter(ToStd(Starter));
			}
			UE_LOG(LogJacGameBrain, Display, TEXT("adapter: %s over %s"), *ToF(G->Id), *ToF(jacgb::AdapterProtocol));
			std::string Why;
			Code = jacgb::RunAdapter(*G, &ReadProtocolLine, &WriteProtocolLine, &Why);
			if (Code != 0)
			{
				UE_LOG(LogJacGameBrain, Error, TEXT("adapter stopped: %s"), *ToF(Why));
			}
			else
			{
				UE_LOG(LogJacGameBrain, Display, TEXT("adapter: match ended"));
			}
		}
		catch (const std::exception& E)
		{
			UE_LOG(LogJacGameBrain, Error, TEXT("adapter: %s"), *ToF(E.what()));
		}
		ExitWith(Code);
		return true;
	}
	return false;
}

IMPLEMENT_MODULE(FJacGameBrainModule, JacGameBrain)
