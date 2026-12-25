// Just Another Classifier Game Brain: JSON value, parser and serializer.
#include "JacCore/JacJson.h"

#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>

namespace jacgb
{

Value Value::StringList(const std::vector<std::string>& List)
{
	Value V = MakeArray();
	for (const std::string& Item : List)
	{
		V.Push(Value(Item));
	}
	return V;
}

bool Value::IsFinite() const
{
	return K == Kind::Number && std::isfinite(N);
}

bool Value::Truthy() const
{
	switch (K)
	{
	case Kind::Null: return false;
	case Kind::Bool: return B;
	case Kind::Number: return N != 0.0;
	case Kind::String: return !S.empty();
	case Kind::Array:
	case Kind::Object: return !Items.empty();
	}
	return false;
}

const Value* Value::Find(const std::string& Key) const
{
	if (K != Kind::Object)
	{
		return nullptr;
	}
	for (size_t I = 0; I < ObjKeys.size(); ++I)
	{
		if (ObjKeys[I] == Key)
		{
			return &Items[I];
		}
	}
	return nullptr;
}

Value* Value::Find(const std::string& Key)
{
	if (K != Kind::Object)
	{
		return nullptr;
	}
	for (size_t I = 0; I < ObjKeys.size(); ++I)
	{
		if (ObjKeys[I] == Key)
		{
			return &Items[I];
		}
	}
	return nullptr;
}

const Value& Value::NullValue()
{
	static const Value Null;
	return Null;
}

const Value& Value::operator[](const std::string& Key) const
{
	const Value* V = Find(Key);
	return V ? *V : NullValue();
}

Value Value::Get(const std::string& Key, const Value& Default) const
{
	const Value* V = Find(Key);
	return V ? *V : Default;
}

Value& Value::Set(const std::string& Key, Value V)
{
	if (K != Kind::Object)
	{
		*this = MakeObject();
	}
	for (size_t I = 0; I < ObjKeys.size(); ++I)
	{
		if (ObjKeys[I] == Key)
		{
			Items[I] = std::move(V);
			return Items[I];
		}
	}
	ObjKeys.push_back(Key);
	Items.push_back(std::move(V));
	return Items.back();
}

bool Value::Erase(const std::string& Key)
{
	for (size_t I = 0; I < ObjKeys.size(); ++I)
	{
		if (ObjKeys[I] == Key)
		{
			ObjKeys.erase(ObjKeys.begin() + static_cast<std::ptrdiff_t>(I));
			Items.erase(Items.begin() + static_cast<std::ptrdiff_t>(I));
			return true;
		}
	}
	return false;
}

std::string FormatNumber(double V, bool IntLiteral)
{
	if (!std::isfinite(V))
	{
		return "null";
	}
	if (IntLiteral && std::fabs(V) < 9.0e15 && V == std::floor(V))
	{
		char Buf[32];
		std::snprintf(Buf, sizeof(Buf), "%lld", static_cast<long long>(V));
		return Buf;
	}
	char Buf[64];
	std::to_chars_result R = std::to_chars(Buf, Buf + sizeof(Buf), V);
	std::string Out(Buf, R.ptr);
	if (Out.find_first_of(".eE") == std::string::npos)
	{
		Out += ".0";
	}
	return Out;
}

static void AppendEscaped(std::string& Out, const std::string& S)
{
	Out.push_back('"');
	for (unsigned char C : S)
	{
		switch (C)
		{
		case '"': Out += "\\\""; break;
		case '\\': Out += "\\\\"; break;
		case '\b': Out += "\\b"; break;
		case '\f': Out += "\\f"; break;
		case '\n': Out += "\\n"; break;
		case '\r': Out += "\\r"; break;
		case '\t': Out += "\\t"; break;
		default:
			if (C < 0x20)
			{
				char Buf[8];
				std::snprintf(Buf, sizeof(Buf), "\\u%04x", C);
				Out += Buf;
			}
			else
			{
				Out.push_back(static_cast<char>(C));
			}
		}
	}
	Out.push_back('"');
}

static void NewLine(std::string& Out, int Indent, int Depth)
{
	Out.push_back('\n');
	Out.append(static_cast<size_t>(Indent * Depth), ' ');
}

void Value::DumpTo(std::string& Out, int Indent, int Depth) const
{
	switch (K)
	{
	case Kind::Null: Out += "null"; return;
	case Kind::Bool: Out += B ? "true" : "false"; return;
	case Kind::Number: Out += FormatNumber(N, IntLit); return;
	case Kind::String: AppendEscaped(Out, S); return;
	case Kind::Array:
		Out.push_back('[');
		for (size_t I = 0; I < Items.size(); ++I)
		{
			if (I)
			{
				Out.push_back(',');
			}
			if (Indent >= 0)
			{
				NewLine(Out, Indent, Depth + 1);
			}
			Items[I].DumpTo(Out, Indent, Depth + 1);
		}
		if (Indent >= 0 && !Items.empty())
		{
			NewLine(Out, Indent, Depth);
		}
		Out.push_back(']');
		return;
	case Kind::Object:
		Out.push_back('{');
		for (size_t I = 0; I < Items.size(); ++I)
		{
			if (I)
			{
				Out.push_back(',');
			}
			if (Indent >= 0)
			{
				NewLine(Out, Indent, Depth + 1);
			}
			AppendEscaped(Out, ObjKeys[I]);
			Out += Indent >= 0 ? ": " : ":";
			Items[I].DumpTo(Out, Indent, Depth + 1);
		}
		if (Indent >= 0 && !Items.empty())
		{
			NewLine(Out, Indent, Depth);
		}
		Out.push_back('}');
		return;
	}
}

std::string Value::Dump(int Indent) const
{
	std::string Out;
	DumpTo(Out, Indent, 0);
	return Out;
}

namespace
{
struct Parser
{
	const char* P;
	const char* Begin;
	const char* End;
	int Depth = 0;

	[[noreturn]] void Fail(const char* What) const
	{
		throw JsonError(std::string("JSON: ") + What + " at byte " + std::to_string(P - Begin));
	}

	void Ws()
	{
		while (P < End && (*P == ' ' || *P == '\t' || *P == '\n' || *P == '\r'))
		{
			++P;
		}
	}

	bool Lit(const char* Word)
	{
		size_t L = std::strlen(Word);
		if (static_cast<size_t>(End - P) >= L && std::memcmp(P, Word, L) == 0)
		{
			P += L;
			return true;
		}
		return false;
	}

	static void PutUtf8(std::string& Out, unsigned long Cp)
	{
		if (Cp < 0x80)
		{
			Out.push_back(static_cast<char>(Cp));
		}
		else if (Cp < 0x800)
		{
			Out.push_back(static_cast<char>(0xC0 | (Cp >> 6)));
			Out.push_back(static_cast<char>(0x80 | (Cp & 0x3F)));
		}
		else if (Cp < 0x10000)
		{
			Out.push_back(static_cast<char>(0xE0 | (Cp >> 12)));
			Out.push_back(static_cast<char>(0x80 | ((Cp >> 6) & 0x3F)));
			Out.push_back(static_cast<char>(0x80 | (Cp & 0x3F)));
		}
		else
		{
			Out.push_back(static_cast<char>(0xF0 | (Cp >> 18)));
			Out.push_back(static_cast<char>(0x80 | ((Cp >> 12) & 0x3F)));
			Out.push_back(static_cast<char>(0x80 | ((Cp >> 6) & 0x3F)));
			Out.push_back(static_cast<char>(0x80 | (Cp & 0x3F)));
		}
	}

	unsigned long Hex4()
	{
		if (End - P < 4)
		{
			Fail("short \\u escape");
		}
		unsigned long V = 0;
		for (int I = 0; I < 4; ++I)
		{
			char C = *P++;
			V <<= 4;
			if (C >= '0' && C <= '9') V |= static_cast<unsigned long>(C - '0');
			else if (C >= 'a' && C <= 'f') V |= static_cast<unsigned long>(C - 'a' + 10);
			else if (C >= 'A' && C <= 'F') V |= static_cast<unsigned long>(C - 'A' + 10);
			else Fail("bad \\u escape");
		}
		return V;
	}

	std::string Str()
	{
		// at the opening quote
		++P;
		std::string Out;
		while (true)
		{
			if (P >= End)
			{
				Fail("unterminated string");
			}
			char C = *P++;
			if (C == '"')
			{
				return Out;
			}
			if (C == '\\')
			{
				if (P >= End)
				{
					Fail("unterminated string");
				}
				char E = *P++;
				switch (E)
				{
				case '"': Out.push_back('"'); break;
				case '\\': Out.push_back('\\'); break;
				case '/': Out.push_back('/'); break;
				case 'b': Out.push_back('\b'); break;
				case 'f': Out.push_back('\f'); break;
				case 'n': Out.push_back('\n'); break;
				case 'r': Out.push_back('\r'); break;
				case 't': Out.push_back('\t'); break;
				case 'u':
				{
					unsigned long Cp = Hex4();
					if (Cp >= 0xD800 && Cp < 0xDC00 && End - P >= 6 && P[0] == '\\' && P[1] == 'u')
					{
						const char* Save = P;
						P += 2;
						unsigned long Lo = Hex4();
						if (Lo >= 0xDC00 && Lo < 0xE000)
						{
							Cp = 0x10000 + ((Cp - 0xD800) << 10) + (Lo - 0xDC00);
						}
						else
						{
							P = Save;
						}
					}
					PutUtf8(Out, Cp);
					break;
				}
				default: Fail("bad escape");
				}
			}
			else
			{
				if (static_cast<unsigned char>(C) < 0x20)
				{
					Fail("control character in string");
				}
				Out.push_back(C);
			}
		}
	}

	Value Number()
	{
		const char* Start = P;
		bool IsInt = true;
		if (P < End && *P == '-')
		{
			++P;
		}
		if (P >= End || !(*P >= '0' && *P <= '9'))
		{
			Fail("bad number");
		}
		while (P < End && *P >= '0' && *P <= '9')
		{
			++P;
		}
		if (P < End && *P == '.')
		{
			IsInt = false;
			++P;
			if (P >= End || !(*P >= '0' && *P <= '9'))
			{
				Fail("bad number");
			}
			while (P < End && *P >= '0' && *P <= '9')
			{
				++P;
			}
		}
		if (P < End && (*P == 'e' || *P == 'E'))
		{
			IsInt = false;
			++P;
			if (P < End && (*P == '+' || *P == '-'))
			{
				++P;
			}
			if (P >= End || !(*P >= '0' && *P <= '9'))
			{
				Fail("bad number");
			}
			while (P < End && *P >= '0' && *P <= '9')
			{
				++P;
			}
		}
		double D = 0.0;
		std::from_chars_result R = std::from_chars(Start, P, D);
		if (R.ec != std::errc() && R.ec != std::errc::result_out_of_range)
		{
			Fail("bad number");
		}
		// a whole number keeps its double (exact up to 2^53) and remembers that it was written as one
		return IsInt ? IntValue(D) : Value(D);
	}

	static Value IntValue(double D);

	Value Parse()
	{
		Ws();
		if (P >= End)
		{
			Fail("unexpected end");
		}
		char C = *P;
		if (C == '{')
		{
			if (++Depth > 512)
			{
				Fail("nesting too deep");
			}
			++P;
			Value O = Value::MakeObject();
			Ws();
			if (P < End && *P == '}')
			{
				++P;
				--Depth;
				return O;
			}
			while (true)
			{
				Ws();
				if (P >= End || *P != '"')
				{
					Fail("expected a key");
				}
				std::string Key = Str();
				Ws();
				if (P >= End || *P != ':')
				{
					Fail("expected ':'");
				}
				++P;
				Value V = Parse();
				O.Set(Key, std::move(V));
				Ws();
				if (P < End && *P == ',')
				{
					++P;
					continue;
				}
				if (P < End && *P == '}')
				{
					++P;
					--Depth;
					return O;
				}
				Fail("expected ',' or '}'");
			}
		}
		if (C == '[')
		{
			if (++Depth > 512)
			{
				Fail("nesting too deep");
			}
			++P;
			Value A = Value::MakeArray();
			Ws();
			if (P < End && *P == ']')
			{
				++P;
				--Depth;
				return A;
			}
			while (true)
			{
				A.Push(Parse());
				Ws();
				if (P < End && *P == ',')
				{
					++P;
					continue;
				}
				if (P < End && *P == ']')
				{
					++P;
					--Depth;
					return A;
				}
				Fail("expected ',' or ']'");
			}
		}
		if (C == '"')
		{
			return Value(Str());
		}
		if (Lit("true"))
		{
			return Value(true);
		}
		if (Lit("false"))
		{
			return Value(false);
		}
		if (Lit("null"))
		{
			return Value();
		}
		if (Lit("NaN") || Lit("Infinity") || Lit("-Infinity"))
		{
			Fail("not a finite number");
		}
		return Number();
	}
};

Value Parser::IntValue(double D)
{
	if (std::fabs(D) < 9.2e18)
	{
		Value V(static_cast<long long>(D));
		if (static_cast<double>(static_cast<long long>(D)) == D)
		{
			return V;
		}
	}
	return Value(D);
}
} // namespace

Value ParseJson(const std::string& Text)
{
	Parser Ps;
	Ps.Begin = Text.data();
	Ps.P = Text.data();
	Ps.End = Text.data() + Text.size();
	if (Ps.End - Ps.P >= 3 && static_cast<unsigned char>(Ps.P[0]) == 0xEF && static_cast<unsigned char>(Ps.P[1]) == 0xBB &&
		static_cast<unsigned char>(Ps.P[2]) == 0xBF)
	{
		Ps.P += 3;
	}
	Value V = Ps.Parse();
	Ps.Ws();
	if (Ps.P != Ps.End)
	{
		Ps.Fail("extra text after the document");
	}
	return V;
}

static FileReader GReader = nullptr;
static FileWriter GWriter = nullptr;

void SetFileAccess(FileReader Reader, FileWriter Writer)
{
	GReader = Reader;
	GWriter = Writer;
}

bool ReadTextFile(const std::string& Path, std::string& Out)
{
	if (GReader)
	{
		return GReader(Path, Out);
	}
	std::ifstream F(Path, std::ios::binary);
	if (!F)
	{
		return false;
	}
	std::ostringstream Ss;
	Ss << F.rdbuf();
	Out = Ss.str();
	return true;
}

bool WriteTextFile(const std::string& Path, const std::string& Text, bool Append)
{
	if (GWriter)
	{
		return GWriter(Path, Text, Append);
	}
	std::ofstream F(Path, std::ios::binary | (Append ? std::ios::app : std::ios::trunc));
	if (!F)
	{
		return false;
	}
	F << Text;
	return static_cast<bool>(F);
}

Value ParseJsonFile(const std::string& Path)
{
	std::string Text;
	if (!ReadTextFile(Path, Text))
	{
		throw JsonError("cannot read " + Path);
	}
	return ParseJson(Text);
}

bool JsonEquals(const Value& A, const Value& B)
{
	if (A.IsNumber() && B.IsNumber())
	{
		return A.Num() == B.Num();
	}
	// Python: True == 1 and False == 0
	if ((A.IsBool() && B.IsNumber()) || (A.IsNumber() && B.IsBool()))
	{
		return A.Num() == B.Num();
	}
	if (A.GetKind() != B.GetKind())
	{
		return false;
	}
	switch (A.GetKind())
	{
	case Value::Kind::Null: return true;
	case Value::Kind::Bool: return A.AsBool() == B.AsBool();
	case Value::Kind::String: return A.Str() == B.Str();
	case Value::Kind::Array:
		if (A.Size() != B.Size())
		{
			return false;
		}
		for (size_t I = 0; I < A.Size(); ++I)
		{
			if (!JsonEquals(A.At(I), B.At(I)))
			{
				return false;
			}
		}
		return true;
	case Value::Kind::Object:
		if (A.Size() != B.Size())
		{
			return false;
		}
		for (size_t I = 0; I < A.Keys().size(); ++I)
		{
			const Value* Other = B.Find(A.Keys()[I]);
			if (!Other || !JsonEquals(A.At(I), *Other))
			{
				return false;
			}
		}
		return true;
	default: return false;
	}
}

} // namespace jacgb
