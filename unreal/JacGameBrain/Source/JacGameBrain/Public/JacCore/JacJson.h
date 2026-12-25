// Just Another Classifier Game Brain: a small JSON value, parser and serializer (plain C++17, no engine types).
// Numbers are doubles; a number written without a fraction or exponent remembers that it was an integer, so checks
// that the reference makes on whole numbers (seeds, budgets, cooldowns) behave the same. Objects keep insertion order.
#pragma once

#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

// Exported from the plugin module so other modules can use the core; empty in a build outside Unreal Engine.
#ifndef JACGAMEBRAIN_API
#define JACGAMEBRAIN_API
#endif

namespace jacgb
{

class JACGAMEBRAIN_API Value
{
public:
	enum class Kind : uint8_t { Null, Bool, Number, String, Array, Object };

	Value() = default;
	Value(std::nullptr_t) {}
	Value(bool V) : K(Kind::Bool), B(V) {}
	Value(double V) : K(Kind::Number), N(V) {}
	Value(int V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(long V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(long long V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(unsigned V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(unsigned long V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(unsigned long long V) : K(Kind::Number), IntLit(true), N(static_cast<double>(V)) {}
	Value(const char* V) : K(Kind::String), S(V) {}
	Value(std::string V) : K(Kind::String), S(std::move(V)) {}

	static Value MakeArray() { Value V; V.K = Kind::Array; return V; }
	static Value MakeObject() { Value V; V.K = Kind::Object; return V; }
	static Value Integer(long long V) { return Value(V); }
	static Value StringList(const std::vector<std::string>& Items);

	Kind GetKind() const { return K; }
	bool IsNull() const { return K == Kind::Null; }
	bool IsBool() const { return K == Kind::Bool; }
	bool IsNumber() const { return K == Kind::Number; }
	bool IsString() const { return K == Kind::String; }
	bool IsArray() const { return K == Kind::Array; }
	bool IsObject() const { return K == Kind::Object; }
	// A number written as a whole number (Python's int): not a bool, no fraction or exponent in the text.
	bool IsIntLiteral() const { return K == Kind::Number && IntLit; }
	// A finite number that is not a bool (the reference's _finite / _num).
	bool IsFinite() const;

	bool AsBool() const { return B; }
	double Num() const { return K == Kind::Number ? N : (K == Kind::Bool ? (B ? 1.0 : 0.0) : 0.0); }
	const std::string& Str() const { return S; }
	// Python truthiness: null, false, 0, "", [] and {} are false.
	bool Truthy() const;

	// arrays and objects
	size_t Size() const { return Items.size(); }
	const Value& At(size_t I) const { return Items[I]; }
	Value& At(size_t I) { return Items[I]; }
	void Push(Value V) { Items.push_back(std::move(V)); }
	const std::vector<Value>& Elements() const { return Items; }
	std::vector<Value>& Elements() { return Items; }

	// objects
	const std::vector<std::string>& Keys() const { return ObjKeys; }
	const Value* Find(const std::string& Key) const;
	Value* Find(const std::string& Key);
	bool Has(const std::string& Key) const { return Find(Key) != nullptr; }
	// The value at Key, or null when it is missing (or this is not an object).
	const Value& operator[](const std::string& Key) const;
	// Python dict.get(Key, Default): a key that is present (even with null) wins. Returns a copy, so a temporary
	// default is safe to bind to a const reference.
	Value Get(const std::string& Key, const Value& Default) const;
	Value& Set(const std::string& Key, Value V);
	bool Erase(const std::string& Key);

	std::string Dump(int Indent = -1) const;

	static const Value& NullValue();

private:
	void DumpTo(std::string& Out, int Indent, int Depth) const;

	Kind K = Kind::Null;
	bool B = false;
	bool IntLit = false;
	double N = 0.0;
	std::string S;
	std::vector<Value> Items;          // array elements, or object values
	std::vector<std::string> ObjKeys;  // object keys, parallel to Items
};

struct JsonError : std::runtime_error
{
	using std::runtime_error::runtime_error;
};

// Parses one JSON document (throws JsonError with a position on bad input).
JACGAMEBRAIN_API Value ParseJson(const std::string& Text);
// Reads and parses a UTF-8 file (an optional byte order mark is skipped).
JACGAMEBRAIN_API Value ParseJsonFile(const std::string& Path);
JACGAMEBRAIN_API bool ReadTextFile(const std::string& Path, std::string& Out);
JACGAMEBRAIN_API bool WriteTextFile(const std::string& Path, const std::string& Text, bool Append = false);
// The engine layer installs its own file access (UTF-8 paths on every platform); plain C++ streams otherwise.
using FileReader = bool (*)(const std::string& Path, std::string& Out);
using FileWriter = bool (*)(const std::string& Path, const std::string& Text, bool Append);
JACGAMEBRAIN_API void SetFileAccess(FileReader Reader, FileWriter Writer);

// Number text that parses back to the same double (shortest round trip).
JACGAMEBRAIN_API std::string FormatNumber(double V, bool IntLiteral = false);

// Deep equality with Python's rules (1 == 1.0, objects by key set).
JACGAMEBRAIN_API bool JsonEquals(const Value& A, const Value& B);

} // namespace jacgb
