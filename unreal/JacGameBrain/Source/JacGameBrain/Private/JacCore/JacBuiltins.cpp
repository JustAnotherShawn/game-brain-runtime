// Just Another Classifier Game Brain: the seven sample starters and their sample models, compiled in.
#include "JacCore/JacCore.h"

#include <cstddef>

namespace jacgb
{

#include "JacBuiltinData.inl"

const StringList& BuiltinStarterIds()
{
	static const StringList Ids = [] {
		StringList Out;
		for (const FJacBuiltin& B : JacBuiltins)
		{
			Out.push_back(B.Id);
		}
		return Out;
	}();
	return Ids;
}

bool BuiltinStarterText(const std::string& Id, std::string& Out)
{
	for (const FJacBuiltin& B : JacBuiltins)
	{
		if (Id == B.Id)
		{
			Out.assign(reinterpret_cast<const char*>(B.Spec), B.SpecLen);
			return true;
		}
	}
	return false;
}

bool BuiltinModelText(const std::string& Id, std::string& Out)
{
	for (const FJacBuiltin& B : JacBuiltins)
	{
		if (Id == B.Id)
		{
			Out.assign(reinterpret_cast<const char*>(B.Model), B.ModelLen);
			return true;
		}
	}
	return false;
}

} // namespace jacgb
