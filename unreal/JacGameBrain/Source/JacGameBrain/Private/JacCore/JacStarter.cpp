// Just Another Classifier Game Brain: the starter interpreter, jac-game-starter/1 (port of starter.py).
#include "JacCore/JacCore.h"

#include <algorithm>
#include <cmath>

namespace jacgb
{

static double SClamp(double V, double Lo, double Hi)
{
	return V < Lo ? Lo : (V > Hi ? Hi : V);
}

// Python's round() for the values the interpreter meets (t / tick, near whole numbers).
static long long RoundNear(double V)
{
	return static_cast<long long>(std::floor(V + 0.5));
}

static long long PyMod(long long A, long long B)
{
	long long R = A % B;
	return (R != 0 && ((R < 0) != (B < 0))) ? R + B : R;
}

static const char* const KindNames[3] = {"action", "world", "event"};

// -- checks -----------------------------------------------------------------------------------------------------

static bool HasRand(const Value& E)
{
	if (E.IsObject())
	{
		if (E.Has("rand"))
		{
			return true;
		}
		for (const Value& V : E.Elements())
		{
			if (HasRand(V))
			{
				return true;
			}
		}
		return false;
	}
	if (E.IsArray())
	{
		for (const Value& V : E.Elements())
		{
			if (HasRand(V))
			{
				return true;
			}
		}
	}
	return false;
}

static bool Arity(const std::string& Op, int& Lo, int& Hi)
{
	if (Op == "add" || Op == "mul" || Op == "min" || Op == "max")
	{
		Lo = 1;
		Hi = -1;
		return true;
	}
	if (Op == "sub" || Op == "div" || Op == "gte" || Op == "lte" || Op == "gt" || Op == "lt" || Op == "eq" || Op == "rand")
	{
		Lo = 2;
		Hi = 2;
		return true;
	}
	if (Op == "clamp" || Op == "if")
	{
		Lo = 3;
		Hi = 3;
		return true;
	}
	return false;
}

static void CheckExpr(const Value& E, const Value& State, const Value& SharedV, const std::string& Where, StringList& Out)
{
	if (E.IsBool() || E.IsNumber())
	{
		return;
	}
	if (!E.IsObject() || E.Size() != 1)
	{
		Out.push_back(Where + ": an expression is a number or an object with one operation");
		return;
	}
	const std::string& Op = E.Keys()[0];
	const Value& A = E.At(0);
	int Lo = 0, Hi = 0;
	if (Op == "var" || Op == "other")
	{
		if (!(A.IsString() && State.Has(A.Str())))
		{
			Out.push_back(Where + ": " + Op + " " + PyRepr(A) + " is not in state");
		}
	}
	else if (Op == "shared")
	{
		if (!(A.IsString() && SharedV.Has(A.Str())))
		{
			Out.push_back(Where + ": shared " + PyRepr(A) + " is not in shared");
		}
	}
	else if (Op == "time" || Op == "seat" || Op == "round_share" || Op == "round_winners")
	{
		if (!(A.IsBool() && A.AsBool()))
		{
			Out.push_back(Where + ": " + Op + " takes true");
		}
	}
	else if (Arity(Op, Lo, Hi))
	{
		if (!A.IsArray() || static_cast<int>(A.Size()) < Lo || (Hi >= 0 && static_cast<int>(A.Size()) > Hi))
		{
			Out.push_back(Where + ": " + Op + " takes " + (Lo == Hi ? std::to_string(Lo) : std::to_string(Lo) + " or more") + " arguments");
			return;
		}
		for (const Value& X : A.Elements())
		{
			CheckExpr(X, State, SharedV, Where, Out);
		}
	}
	else
	{
		Out.push_back(Where + ": unknown operation " + PyRepr(Value(Op)));
	}
}

static void CheckEffects(const Value& Effects, const Value& State, const Value& SharedV, const std::string& Where, StringList& Out)
{
	if (!Effects.IsArray())
	{
		Out.push_back(Where + ": effects must be a list");
		return;
	}
	for (const Value& F : Effects.Elements())
	{
		if (!F.IsObject())
		{
			Out.push_back(Where + ": an effect must be an object");
			continue;
		}
		const Value& Tgt = F.Get("target", Value("self"));
		std::string T = Tgt.IsString() ? Tgt.Str() : std::string("\x01");
		if (T != "self" && T != "other" && T != "shared" && T != "all_others")
		{
			Out.push_back(Where + ": target " + PyRepr(Tgt) + " is not self, other, shared or all_others");
			continue;
		}
		const Value& Names = T == "shared" ? SharedV : State;
		if (!(F["var"].IsString() && Names.Has(F["var"].Str())))
		{
			Out.push_back(Where + ": var " + PyRepr(F["var"]) + " is not in " + (T == "shared" ? "shared" : "state"));
		}
		StringList Ops;
		for (const char* K : {"set", "add", "mul"})
		{
			if (F.Has(K))
			{
				Ops.push_back(K);
			}
		}
		if (Ops.size() != 1)
		{
			Out.push_back(Where + ": an effect needs exactly one of set, add or mul");
			continue;
		}
		CheckExpr(F[Ops[0]], State, SharedV, Where, Out);
	}
}

static StringList CheckNames(const Value& Spec)
{
	StringList Out;
	const Value State = Spec["state"].IsObject() ? Spec["state"] : Value::MakeObject();
	const Value SharedV = Spec["shared"].IsObject() ? Spec["shared"] : Value::MakeObject();
	for (const Value* Group : {&State, &SharedV})
	{
		for (size_t I = 0; I < Group->Keys().size(); ++I)
		{
			const std::string& Name = Group->Keys()[I];
			const Value& D = Group->At(I);
			if (!D.IsObject())
			{
				Out.push_back("state " + PyRepr(Value(Name)) + " must be an object");
				continue;
			}
			for (const char* K : {"init", "min", "max"})
			{
				if (D.Has(K) && !D[K].IsNumber())
				{
					Out.push_back("state " + PyRepr(Value(Name)) + ": " + K + " must be a number");
				}
			}
		}
	}
	if (Spec.Has("leader_var") && !(Spec["leader_var"].IsString() && State.Has(Spec["leader_var"].Str())))
	{
		Out.push_back("leader_var " + PyRepr(Spec["leader_var"]) + " is not in state");
	}
	const Value Opts = Spec["options"].IsObject() ? Spec["options"] : Value::MakeObject();
	for (size_t I = 0; I < Opts.Keys().size(); ++I)
	{
		const std::string& Oid = Opts.Keys()[I];
		const Value& O = Opts.At(I);
		if (!O.IsObject())
		{
			Out.push_back("option " + PyRepr(Value(Oid)) + " must be an object");
			continue;
		}
		for (const Value& Rq : O["requires"].Elements())
		{
			CheckExpr(Rq, State, SharedV, "option " + Oid + " requires", Out);
		}
		CheckEffects(O.Get("effects", Value::MakeArray()), State, SharedV, "option " + Oid, Out);
		if (O.Has("cooldown") && (!O["cooldown"].IsIntLiteral() || O["cooldown"].Num() < 0))
		{
			Out.push_back("option " + Oid + ": cooldown must be a whole number of ticks");
		}
	}
	for (const Value& Rl : Spec["interactions"].Elements())
	{
		const Value& W = Rl.IsObject() ? Rl["when"] : Value::NullValue();
		bool Ok = W.IsArray() && W.Size() == 2;
		if (Ok)
		{
			for (const Value& X : W.Elements())
			{
				Ok = Ok && X.IsString() && Opts.Has(X.Str());
			}
		}
		if (!Ok)
		{
			Out.push_back("an interaction's when must name two options");
			continue;
		}
		CheckEffects(Rl.Get("effects", Value::MakeArray()), State, SharedV, "interaction " + W.At(0).Str() + "/" + W.At(1).Str(), Out);
	}
	const Value& U = Spec.Get("upkeep", Value::MakeArray());
	if (U.IsArray() && U.Size() > 0 && U.At(0).IsArray())
	{
		for (size_t I = 0; I < U.Size(); ++I)
		{
			CheckEffects(U.At(I), State, SharedV, "upkeep phase " + std::to_string(I + 1), Out);
		}
	}
	else
	{
		CheckEffects(U, State, SharedV, "upkeep", Out);
	}
	CheckEffects(Spec.Get("setup", Value::MakeArray()), State, SharedV, "setup", Out);
	CheckEffects(Spec.Get("missed_turn", Value::MakeArray()), State, SharedV, "missed_turn", Out);
	CheckEffects(Spec.Get("setup_shared", Value::MakeArray()), State, SharedV, "setup_shared", Out);
	for (const Value& Ev : Spec["events"].Elements())
	{
		if (!Ev.IsObject() || !Ev["id"].IsString())
		{
			Out.push_back("an event needs an id");
			continue;
		}
		const std::string& Eid = Ev["id"].Str();
		const Value& C = Ev["chance"];
		if (!C.IsNumber() || C.Num() < 0 || C.Num() > 1)
		{
			Out.push_back("event " + Eid + ": chance must be 0 to 1");
		}
		const Value& D = Ev.Get("duration", Value(1));
		if (!D.IsIntLiteral() || D.Num() < 1)
		{
			Out.push_back("event " + Eid + ": duration must be a whole number of ticks, at least 1");
		}
		for (const char* K : {"start", "end"})
		{
			CheckEffects(Ev.Get(K, Value::MakeArray()), State, SharedV, "event " + Eid + " " + K, Out);
		}
	}
	if (Spec.Has("round") && !Spec["round"].IsNull())
	{
		const Value& Rnd = Spec["round"];
		if (!Rnd.IsObject() || !Rnd["every"].IsIntLiteral() || Rnd["every"].Num() < 1)
		{
			Out.push_back("round.every must be a whole number of ticks, at least 1");
		}
		else
		{
			CheckExpr(Rnd["rank"], State, SharedV, "round rank", Out);
			CheckExpr(Rnd.Get("eligible", Value(1)), State, SharedV, "round eligible", Out);
			for (const char* K : {"award", "reset", "reset_shared"})
			{
				CheckEffects(Rnd.Get(K, Value::MakeArray()), State, SharedV, std::string("round ") + K, Out);
			}
		}
	}
	for (const Value& O : Spec["observations"].Elements())
	{
		if (!O.IsObject() || !O["feature"].IsString())
		{
			Out.push_back("an observation needs a feature name");
			continue;
		}
		CheckExpr(O["expr"], State, SharedV, "observation " + O["feature"].Str(), Out);
	}
	const Value End = Spec["end"].IsObject() ? Spec["end"] : Value::MakeObject();
	for (const char* K : {"win_if", "lose_if"})
	{
		for (const Value& C : End[K].Elements())
		{
			CheckExpr(C, State, SharedV, std::string("end ") + K, Out);
		}
	}
	if (!End["score"].IsNull())
	{
		CheckExpr(End["score"], State, SharedV, "end score", Out);
	}
	return Out;
}

static bool ValidOptionId(const std::string& Id)
{
	if (Id.empty() || Id.size() > 64)
	{
		return false;
	}
	for (size_t I = 0; I < Id.size(); ++I)
	{
		char C = Id[I];
		bool Ok = (C >= 'a' && C <= 'z') || (C >= '0' && C <= '9') || (I > 0 && (C == '_' || C == '-'));
		if (!Ok)
		{
			return false;
		}
	}
	return true;
}

StringList CheckStarter(const Value& Spec)
{
	StringList Out;
	if (!Spec.IsObject())
	{
		return {"the specification is not an object"};
	}
	if (!(Spec["format"].IsString() && Spec["format"].Str() == StarterFormat))
	{
		Out.push_back(std::string("format is not ") + StarterFormat);
	}
	if (!Spec["options"].IsObject() || Spec["options"].Size() == 0)
	{
		Out.push_back("options must hold at least one option");
	}
	if (!Spec["observations"].Truthy())
	{
		Out.push_back("observations must name at least one feature");
	}
	const Value& N = Spec.Get("sides", Value(2));
	bool NOk = N.IsIntLiteral() && N.Num() >= 2 && N.Num() <= 8;
	if (!NOk)
	{
		Out.push_back("sides must be 2 to 8");
	}
	if (Spec["options"].IsObject())
	{
		for (const std::string& Oid : Spec["options"].Keys())
		{
			if (!ValidOptionId(Oid))
			{
				Out.push_back("option id " + PyRepr(Value(Oid)) + " must be lower-case letters, digits, - or _ (up to 64)");
			}
		}
	}
	std::vector<std::pair<std::string, Value>> Fixed;
	if (Spec["options"].IsObject())
	{
		for (const Value& O : Spec["options"].Elements())
		{
			if (O.IsObject())
			{
				Fixed.emplace_back("requires", O.Get("requires", Value::MakeArray()));
			}
		}
	}
	Value ObsExprs = Value::MakeArray();
	for (const Value& O : Spec["observations"].Elements())
	{
		if (O.IsObject())
		{
			ObsExprs.Push(O["expr"]);
		}
	}
	Fixed.emplace_back("observations", ObsExprs);
	const Value End = Spec["end"].IsObject() ? Spec["end"] : Value::MakeObject();
	Value EndExprs = Value::MakeArray();
	EndExprs.Push(End.Get("win_if", Value::MakeArray()));
	EndExprs.Push(End.Get("lose_if", Value::MakeArray()));
	EndExprs.Push(End["score"]);
	Fixed.emplace_back("end", EndExprs);
	const Value Rnd = Spec["round"].IsObject() ? Spec["round"] : Value::MakeObject();
	Value RndExprs = Value::MakeArray();
	RndExprs.Push(Rnd["rank"]);
	RndExprs.Push(Rnd["eligible"]);
	Fixed.emplace_back("round rank and eligible", RndExprs);
	for (const auto& Kv : Fixed)
	{
		if (HasRand(Kv.second))
		{
			Out.push_back(Kv.first + " must not draw random numbers (only effects, events and rounds may)");
		}
	}
	StringList Names = CheckNames(Spec);
	Out.insert(Out.end(), Names.begin(), Names.end());
	if (N.IsIntLiteral() && N.Num() > 2 && !Spec.Has("leader_var"))
	{
		Out.push_back("leader_var is required with more than two sides");
	}
	for (const char* K : {"tick", "length"})
	{
		const Value& V = Spec.Get(K, Value(1));
		if (!V.IsNumber() || V.Num() <= 0)
		{
			Out.push_back(std::string(K) + " must be a positive number");
		}
	}
	return Out;
}

std::shared_ptr<const Starter> Starter::Compile(const Value& Spec)
{
	StringList Problems = CheckStarter(Spec);
	if (!Problems.empty())
	{
		throw Error("unusable starter: " + JoinStrings(Problems, "; "));
	}
	auto G = std::make_shared<Starter>();
	G->Spec = Spec;
	G->Id = Spec["id"].IsString() ? Spec["id"].Str() : std::string("starter");
	G->Name = Spec["name"].IsString() ? Spec["name"].Str() : std::string();
	G->Sides = static_cast<int>(Spec.Get("sides", Value(2)).Num());
	G->AgentsPerSide = static_cast<int>(Spec.Get("agents_per_side", Value(1)).Num());
	G->Tick = Spec.Get("tick", Value(1.0)).Num();
	G->Length = Spec.Get("length", Value(60.0)).Num();
	G->OptionIds = Spec["options"].Keys();
	std::sort(G->OptionIds.begin(), G->OptionIds.end());
	for (const Value& O : Spec["observations"].Elements())
	{
		if (!Contains(G->FeatureNames, O["feature"].Str()))
		{
			G->FeatureNames.push_back(O["feature"].Str());
		}
	}
	return G;
}

std::shared_ptr<const Starter> Starter::CompileText(const std::string& Text)
{
	return Compile(ParseJson(Text));
}

std::shared_ptr<const Starter> Starter::CompileFile(const std::string& Path)
{
	return Compile(ParseJsonFile(Path));
}

std::shared_ptr<const Starter> ResolveStarter(const std::string& IdPathOrJson)
{
	size_t A = IdPathOrJson.find_first_not_of(" \t\r\n");
	if (A != std::string::npos && IdPathOrJson[A] == '{')
	{
		return Starter::CompileText(IdPathOrJson);
	}
	std::string Text;
	if (BuiltinStarterText(IdPathOrJson, Text))
	{
		return Starter::CompileText(Text);
	}
	if (ReadTextFile(IdPathOrJson, Text))
	{
		return Starter::CompileText(Text);
	}
	throw Error("unknown starter " + IdPathOrJson + ": use " + JoinStrings(BuiltinStarterIds(), ", ") +
		", a path to a jac-game-starter/1 file or the specification itself");
}

// -- a match ----------------------------------------------------------------------------------------------------

StarterMatch::StarterMatch(std::shared_ptr<const Starter> InGame, long long Seed) : G(std::move(InGame))
{
	const Value& Spec = G->Spec;
	N = G->Sides;
	Aps = G->AgentsPerSide;
	for (int K = 0; K < 3; ++K)
	{
		for (int I = 0; I < N; ++I)
		{
			Streams[K].emplace_back(SlotSeed(Seed, std::string(KindNames[K]) + ":" + std::to_string(I)));
		}
		Streams[K].emplace_back(SlotSeed(Seed, std::string(KindNames[K]) + ":shared"));
	}
	KindIdx = 1;
	Cur = &Streams[1][static_cast<size_t>(N)];
	TickLen = G->Tick;
	Length = G->Length;
	const Value& St = Spec["state"];
	Side.resize(static_cast<size_t>(N));
	for (int I = 0; I < N; ++I)
	{
		for (size_t J = 0; St.IsObject() && J < St.Keys().size(); ++J)
		{
			Side[static_cast<size_t>(I)][St.Keys()[J]] = St.At(J).Get("init", Value(0.0)).Num();
		}
	}
	const Value& Sh = Spec["shared"];
	for (size_t J = 0; Sh.IsObject() && J < Sh.Keys().size(); ++J)
	{
		Shared[Sh.Keys()[J]] = Sh.At(J).Get("init", Value(0.0)).Num();
	}
	Cooldown.assign(static_cast<size_t>(N), std::vector<std::map<std::string, long long>>(static_cast<size_t>(Aps)));
	Choice.assign(static_cast<size_t>(N), std::vector<std::string>(static_cast<size_t>(Aps)));
	LastChoice.assign(static_cast<size_t>(N), std::vector<std::string>(static_cast<size_t>(Aps)));
	ObsCache.assign(static_cast<size_t>(N), Value());
	ObsCacheAt.assign(static_cast<size_t>(N), -1);
	// the deal: shared setup first (a kickoff coin), then each seat's setup in order (world dice)
	Apply(Spec.Get("setup_shared", Value::MakeArray()), 0, true);
	for (int I = 0; I < N; ++I)
	{
		Apply(Spec.Get("setup", Value::MakeArray()), I);
	}
}

static double Lookup(const std::map<std::string, double>& M, const std::string& K)
{
	auto It = M.find(K);
	return It == M.end() ? 0.0 : It->second;
}

int StarterMatch::OtherOf(int I) const
{
	if (N == 2)
	{
		return 1 - I;
	}
	// several opponents: "other" is the leading opponent by the specification's score variable
	const std::string& Key = G->Spec["leader_var"].Str();
	int Best = -1;
	for (int J = 0; J < N; ++J)
	{
		if (J != I && (Best < 0 || Lookup(Side[static_cast<size_t>(J)], Key) > Lookup(Side[static_cast<size_t>(Best)], Key)))
		{
			Best = J;
		}
	}
	return Best;
}

double StarterMatch::Ev(const Value& E, int I)
{
	if (E.IsBool())
	{
		return E.AsBool() ? 1.0 : 0.0;
	}
	if (E.IsNumber())
	{
		return E.Num();
	}
	if (!E.IsObject() || E.Size() != 1)
	{
		throw Error("bad expression " + PyRepr(E));
	}
	const std::string& Op = E.Keys()[0];
	const Value& A = E.At(0);
	if (Op == "var")
	{
		return Lookup(Side[static_cast<size_t>(I)], A.Str());
	}
	if (Op == "other")
	{
		return Lookup(Side[static_cast<size_t>(OtherOf(I))], A.Str());
	}
	if (Op == "shared")
	{
		return Lookup(Shared, A.Str());
	}
	if (Op == "time")
	{
		return T;
	}
	if (Op == "seat")
	{
		return static_cast<double>(I);
	}
	if (Op == "round_share")
	{
		return RoundShare;
	}
	if (Op == "round_winners")
	{
		return RoundWinners;
	}
	if (Op == "add")
	{
		double V = 0.0;
		for (const Value& X : A.Elements())
		{
			V += Ev(X, I);
		}
		return V;
	}
	if (Op == "mul")
	{
		double V = 1.0;
		for (const Value& X : A.Elements())
		{
			V *= Ev(X, I);
		}
		return V;
	}
	if (Op == "sub")
	{
		double X = Ev(A.At(0), I);
		double Y = Ev(A.At(1), I);
		return X - Y;
	}
	if (Op == "div")
	{
		double D = Ev(A.At(1), I);
		if (D == 0.0)
		{
			return 0.0;
		}
		double X = Ev(A.At(0), I);
		return X / D;
	}
	if (Op == "min" || Op == "max")
	{
		std::vector<double> Vals;
		for (const Value& X : A.Elements())
		{
			Vals.push_back(Ev(X, I));
		}
		double Mv = Vals[0];
		for (size_t J = 1; J < Vals.size(); ++J)
		{
			if (Op == "min" ? Vals[J] < Mv : Vals[J] > Mv)
			{
				Mv = Vals[J];
			}
		}
		return Mv;
	}
	if (Op == "clamp")
	{
		double X = Ev(A.At(0), I);
		double Lo = Ev(A.At(1), I);
		double Hi = Ev(A.At(2), I);
		return SClamp(X, Lo, Hi);
	}
	if (Op == "gte" || Op == "lte" || Op == "gt" || Op == "lt" || Op == "eq")
	{
		double X = Ev(A.At(0), I);
		double Y = Ev(A.At(1), I);
		bool R = Op == "gte" ? X >= Y : Op == "lte" ? X <= Y : Op == "gt" ? X > Y : Op == "lt" ? X < Y : X == Y;
		return R ? 1.0 : 0.0;
	}
	if (Op == "if")
	{
		double C = Ev(A.At(0), I);
		return C != 0.0 ? Ev(A.At(1), I) : Ev(A.At(2), I);
	}
	if (Op == "rand")
	{
		double Lo = Ev(A.At(0), I);
		double Hi = Ev(A.At(1), I);
		return Lo + (Hi - Lo) * Cur->Randf();
	}
	throw Error("unknown expression " + Op);
}

Value StarterMatch::Observe(int I, int /*K*/)
{
	Value O = Value::MakeObject();
	for (const Value& Ob : G->Spec["observations"].Elements())
	{
		O.Set(Ob["feature"].Str(), Value(Ev(Ob["expr"], I)));
	}
	return O;
}

bool StarterMatch::TeamFeatures() const
{
	return G->Spec["team_features"].Truthy() && Aps > 1;
}

Value StarterMatch::ObserveAgent(int I, int K, const Choices& ThisTick)
{
	if (ObsCacheAt[static_cast<size_t>(I)] != Steps)
	{
		ObsCache[static_cast<size_t>(I)] = Observe(I);
		ObsCacheAt[static_cast<size_t>(I)] = Steps;
	}
	Value Feats = ObsCache[static_cast<size_t>(I)];
	if (TeamFeatures())
	{
		for (const std::string& O : G->OptionIds)
		{
			long long C = 0;
			for (int J = 0; J < Aps; ++J)
			{
				if (J == K)
				{
					continue;
				}
				std::string Role;
				if (J < K)
				{
					auto It = ThisTick.find(Seat(I, J));
					Role = It == ThisTick.end() ? std::string() : It->second;
				}
				else
				{
					Role = LastChoice[static_cast<size_t>(I)][static_cast<size_t>(J)];
				}
				if (!Role.empty() && Role == O)
				{
					++C;
				}
			}
			Feats.Set("mate_" + O, Value(static_cast<double>(C)));
		}
	}
	return Feats;
}

std::vector<int> StarterMatch::Acting() const
{
	std::vector<int> Out;
	if (G->Spec["turn_based"].Truthy())
	{
		Out.push_back(static_cast<int>(PyMod(Turn, N)));
		return Out;
	}
	long long First = PyMod(RoundNear(T / TickLen), N);
	for (int J = 0; J < N; ++J)
	{
		Out.push_back(static_cast<int>((First + J) % N));
	}
	return Out;
}

StringList StarterMatch::Allowed(int I, int K, const StringList& Taken)
{
	std::vector<int> Act = Acting();
	if (std::find(Act.begin(), Act.end(), I) == Act.end())
	{
		return {};
	}
	StringList Out;
	const Value& Opts = G->Spec["options"];
	for (const std::string& Oid : G->OptionIds)
	{
		const Value& O = Opts[Oid];
		auto Cd = Cooldown[static_cast<size_t>(I)][static_cast<size_t>(K)].find(Oid);
		if (Cd != Cooldown[static_cast<size_t>(I)][static_cast<size_t>(K)].end() && Cd->second > 0)
		{
			continue;
		}
		bool Blocked = false;
		for (const Value& Rq : O["requires"].Elements())
		{
			if (Ev(Rq, I) == 0.0)
			{
				Blocked = true;
				break;
			}
		}
		if (Blocked)
		{
			continue;
		}
		if (O["exclusive"].Truthy() && Contains(Taken, Oid))
		{
			continue;
		}
		Out.push_back(Oid);
	}
	return Out;
}

void StarterMatch::Apply(const Value& Effects, int I, bool ToShared)
{
	Cur = &Streams[KindIdx][static_cast<size_t>(ToShared ? N : I)];
	const Value& Spec = G->Spec;
	for (const Value& F : Effects.Elements())
	{
		const Value& TgtV = F.Get("target", Value("self"));
		std::string Tgt = TgtV.IsString() ? TgtV.Str() : std::string();
		std::vector<int> Targets;  // -1: shared
		if (Tgt == "self")
		{
			Targets.push_back(I);
		}
		else if (Tgt == "other")
		{
			Targets.push_back(OtherOf(I));
		}
		else if (Tgt == "all_others")
		{
			for (int J = 0; J < N; ++J)
			{
				if (J != I)
				{
					Targets.push_back(J);
				}
			}
		}
		else if (Tgt == "shared")
		{
			Targets.push_back(-1);
		}
		else
		{
			throw Error("bad target " + Tgt);
		}
		for (int J : Targets)
		{
			std::map<std::string, double>& Store = J < 0 ? Shared : Side[static_cast<size_t>(J)];
			const std::string& Var = F["var"].Str();
			double Old = Lookup(Store, Var);
			double New = 0.0;
			if (F.Has("set"))
			{
				New = Ev(F["set"], I);
			}
			else if (F.Has("add"))
			{
				New = Old + Ev(F["add"], I);
			}
			else if (F.Has("mul"))
			{
				New = Old * Ev(F["mul"], I);
			}
			else
			{
				throw Error("an effect needs set, add or mul");
			}
			const Value& Defs = Spec[J < 0 ? "shared" : "state"];
			const Value& Def = Defs[Var];
			if (Def.Has("min"))
			{
				double Mn = Def["min"].Num();
				New = Mn > New ? Mn : New;
			}
			if (Def.Has("max"))
			{
				double Mx = Def["max"].Num();
				New = Mx < New ? Mx : New;
			}
			Store[Var] = New;
		}
	}
}

std::vector<Value> StarterMatch::UpkeepPhases() const
{
	const Value& U = G->Spec["upkeep"];
	std::vector<Value> Out;
	if (U.IsArray() && U.Size() > 0 && U.At(0).IsArray())
	{
		for (const Value& Ph : U.Elements())
		{
			Out.push_back(Ph);
		}
	}
	else if (U.IsArray() && U.Size() > 0)
	{
		Out.push_back(U);
	}
	return Out;
}

static std::string SeatText(int I, int K)
{
	return std::to_string(I) + ":" + std::to_string(K);
}

bool StarterMatch::Step(const Choices& In)
{
	if (Over)
	{
		return true;
	}
	const Value& Spec = G->Spec;
	std::vector<int> Act = Acting();
	auto IsActing = [&Act](int I) { return std::find(Act.begin(), Act.end(), I) != Act.end(); };
	// remember what each acting seat submitted, for the teammates' mate_<option> features next tick
	for (int I : Act)
	{
		for (int K = 0; K < Aps; ++K)
		{
			auto It = In.find(Seat(I, K));
			LastChoice[static_cast<size_t>(I)][static_cast<size_t>(K)] = It == In.end() ? std::string() : It->second;
		}
	}
	++Steps;
	Choice.assign(static_cast<size_t>(N), std::vector<std::string>(static_cast<size_t>(Aps)));
	for (int I = 0; I < N; ++I)
	{
		StringList Taken;
		for (int K = 0; K < Aps; ++K)
		{
			auto It = In.find(Seat(I, K));
			if (It == In.end())
			{
				continue;
			}
			const std::string& Oid = It->second;
			if (!IsActing(I) || !Contains(Allowed(I, K, Taken), Oid))
			{
				Value L = Value::MakeObject();
				L.Set("t", Value(T));
				L.Set("refused", Value(SeatText(I, K)));
				L.Set("option", Value(Oid));
				Log.push_back(L);
				continue;
			}
			Choice[static_cast<size_t>(I)][static_cast<size_t>(K)] = Oid;
			if (Spec["options"][Oid]["exclusive"].Truthy())
			{
				Taken.push_back(Oid);
			}
		}
	}
	KindIdx = 0;
	for (int I : Act)
	{
		for (int K = 0; K < Aps; ++K)
		{
			std::string Oid = Choice[static_cast<size_t>(I)][static_cast<size_t>(K)];
			if (Oid.empty())
			{
				continue;
			}
			const Value& O = Spec["options"][Oid];
			bool Fizzle = false;
			for (const Value& Rq : O["requires"].Elements())
			{
				if (Ev(Rq, I) == 0.0)
				{
					Fizzle = true;
					break;
				}
			}
			if (Fizzle)
			{
				Choice[static_cast<size_t>(I)][static_cast<size_t>(K)].clear();
				Value L = Value::MakeObject();
				L.Set("t", Value(T));
				L.Set("fizzled", Value(SeatText(I, K)));
				L.Set("option", Value(Oid));
				Log.push_back(L);
				continue;
			}
			Apply(O.Get("effects", Value::MakeArray()), I);
			if (O["cooldown"].Truthy())
			{
				Cooldown[static_cast<size_t>(I)][static_cast<size_t>(K)][Oid] = static_cast<long long>(O["cooldown"].Num()) + 1;
			}
		}
	}
	const Value& Missed = Spec["missed_turn"];
	if (Missed.Truthy())
	{
		for (int I : Act)
		{
			for (int K = 0; K < Aps; ++K)
			{
				if (Choice[static_cast<size_t>(I)][static_cast<size_t>(K)].empty())
				{
					Apply(Missed, I);
					Value L = Value::MakeObject();
					L.Set("t", Value(T));
					L.Set("missed_turn", Value(SeatText(I, K)));
					Log.push_back(L);
				}
			}
		}
	}
	for (const Value& Rule : Spec["interactions"].Elements())
	{
		const std::string& A = Rule["when"].At(0).Str();
		const std::string& B = Rule["when"].At(1).Str();
		for (int I : Act)
		{
			for (int J = 0; J < N; ++J)
			{
				if (I == J)
				{
					continue;
				}
				if (Contains(Choice[static_cast<size_t>(I)], A) && Contains(Choice[static_cast<size_t>(J)], B))
				{
					Apply(Rule.Get("effects", Value::MakeArray()), I);
				}
			}
		}
	}
	KindIdx = 1;
	for (const Value& Phase : UpkeepPhases())
	{
		for (int I = 0; I < N; ++I)
		{
			Apply(Phase, I);
		}
	}
	const Value& Rnd = Spec["round"];
	if (Rnd.Truthy() && PyMod(RoundNear(T / TickLen) + 1, static_cast<long long>(Rnd["every"].Num())) == 0)
	{
		Showdown(Rnd);
	}
	KindIdx = 2;
	Rng& Dice = Streams[2][static_cast<size_t>(N)];
	for (const Value& Ev0 : Spec["events"].Elements())
	{
		const std::string& Eid = Ev0["id"].Str();
		long long* Left = nullptr;
		for (auto& Kv : Events)
		{
			if (Kv.first == Eid)
			{
				Left = &Kv.second;
			}
		}
		if (Left && *Left > 0)
		{
			*Left -= 1;
			if (*Left == 0)
			{
				Apply(Ev0.Get("end", Value::MakeArray()), 0, true);
			}
		}
		else if (Dice.Randf() < Ev0["chance"].Num())
		{
			long long D = static_cast<long long>(Ev0.Get("duration", Value(1)).Num());
			if (Left)
			{
				*Left = D;
			}
			else
			{
				Events.emplace_back(Eid, D);
			}
			Apply(Ev0.Get("start", Value::MakeArray()), 0, true);
		}
	}
	KindIdx = 1;
	for (int I = 0; I < N; ++I)
	{
		for (int K = 0; K < Aps; ++K)
		{
			std::map<std::string, long long>& Cd = Cooldown[static_cast<size_t>(I)][static_cast<size_t>(K)];
			for (auto It = Cd.begin(); It != Cd.end();)
			{
				It->second -= 1;
				if (It->second <= 0)
				{
					It = Cd.erase(It);
				}
				else
				{
					++It;
				}
			}
		}
	}
	if (Spec["turn_based"].Truthy())
	{
		Turn += 1;
	}
	T += TickLen;
	CheckEnd();
	return Over;
}

void StarterMatch::Showdown(const Value& Rnd)
{
	std::vector<std::pair<double, int>> Ranks;
	for (int I = 0; I < N; ++I)
	{
		if (Ev(Rnd.Get("eligible", Value(1)), I) != 0.0)
		{
			Ranks.emplace_back(Ev(Rnd["rank"], I), I);
		}
	}
	std::vector<int> Top;
	if (!Ranks.empty())
	{
		double Best = Ranks[0].first;
		for (const auto& R : Ranks)
		{
			Best = R.first > Best ? R.first : Best;
		}
		for (const auto& R : Ranks)
		{
			if (R.first == Best)
			{
				Top.push_back(R.second);
			}
		}
	}
	RoundWinners = static_cast<double>(Top.size());
	RoundShare = Top.empty() ? 0.0 : 1.0 / static_cast<double>(Top.size());
	for (int W : Top)
	{
		Apply(Rnd.Get("award", Value::MakeArray()), W);
	}
	Value L = Value::MakeObject();
	L.Set("t", Value(T));
	Value Tv = Value::MakeArray();
	for (int W : Top)
	{
		Tv.Push(Value(W));
	}
	L.Set("round_winners", Tv);
	Log.push_back(L);
	for (int I = 0; I < N; ++I)
	{
		Apply(Rnd.Get("reset", Value::MakeArray()), I);
	}
	Apply(Rnd.Get("reset_shared", Value::MakeArray()), 0, true);
	RoundShare = 0.0;
	RoundWinners = 0.0;
}

void StarterMatch::CheckEnd()
{
	const Value& End = G->Spec["end"];
	std::vector<int> Won, Lost;
	for (int I = 0; I < N; ++I)
	{
		for (const Value& C : End["win_if"].Elements())
		{
			if (Ev(C, I) != 0.0)
			{
				Won.push_back(I);
				break;
			}
		}
	}
	for (int I = 0; I < N; ++I)
	{
		for (const Value& C : End["lose_if"].Elements())
		{
			if (Ev(C, I) != 0.0)
			{
				Lost.push_back(I);
				break;
			}
		}
	}
	if (!Won.empty())
	{
		Over = true;
		Winner = Won.size() == 1 ? Won[0] : Best(Won);
		return;
	}
	if (!Lost.empty())
	{
		std::vector<int> Alive;
		for (int I = 0; I < N; ++I)
		{
			if (std::find(Lost.begin(), Lost.end(), I) == Lost.end())
			{
				Alive.push_back(I);
			}
		}
		if (Alive.size() <= 1)
		{
			Over = true;
			Winner = Alive.empty() ? -1 : Alive[0];
			return;
		}
	}
	if (T >= Length)
	{
		Over = true;
		const Value& Score = End["score"];
		if (!Score.IsNull())
		{
			std::vector<double> Vals;
			for (int I = 0; I < N; ++I)
			{
				Vals.push_back(Ev(Score, I));
			}
			double BestV = Vals[0];
			for (double V : Vals)
			{
				BestV = V > BestV ? V : BestV;
			}
			std::vector<int> Leaders;
			for (int I = 0; I < N; ++I)
			{
				if (Vals[static_cast<size_t>(I)] == BestV)
				{
					Leaders.push_back(I);
				}
			}
			Winner = Leaders.size() == 1 ? Leaders[0] : -1;
		}
		else
		{
			Winner = -1;
		}
	}
}

int StarterMatch::Best(const std::vector<int>& Seats)
{
	const Value& Score = G->Spec["end"]["score"];
	if (Score.IsNull())
	{
		return -1;
	}
	std::vector<std::pair<double, int>> Vals;
	for (int I : Seats)
	{
		Vals.emplace_back(Ev(Score, I), I);
	}
	double BestV = Vals[0].first;
	for (const auto& V : Vals)
	{
		BestV = V.first > BestV ? V.first : BestV;
	}
	std::vector<int> Top;
	for (const auto& V : Vals)
	{
		if (V.first == BestV)
		{
			Top.push_back(V.second);
		}
	}
	return Top.size() == 1 ? Top[0] : -1;
}

Value StarterMatch::SideState(int I) const
{
	Value O = Value::MakeObject();
	for (const auto& Kv : Side[static_cast<size_t>(I)])
	{
		O.Set(Kv.first, Value(Kv.second));
	}
	return O;
}

Value StarterMatch::SharedState() const
{
	Value O = Value::MakeObject();
	for (const auto& Kv : Shared)
	{
		O.Set(Kv.first, Value(Kv.second));
	}
	return O;
}

Value StarterMatch::Result()
{
	const Value& Score = G->Spec["end"]["score"];
	Value Out = Value::MakeObject();
	Out.Set("winner", Winner >= 0 ? Value(Winner) : Value());
	Out.Set("length", Value(T));
	Value Scores = Value::MakeArray();
	for (int I = 0; I < N; ++I)
	{
		Scores.Push(Score.IsNull() ? Value() : Value(Ev(Score, I)));
	}
	Out.Set("scores", Scores);
	Value States = Value::MakeArray();
	for (int I = 0; I < N; ++I)
	{
		States.Push(SideState(I));
	}
	Out.Set("state", States);
	Out.Set("shared", SharedState());
	return Out;
}

} // namespace jacgb
