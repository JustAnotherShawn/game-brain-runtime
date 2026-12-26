// Just Another Classifier Game Brain: the parity runner. Replays the reference fixtures (tests/fixtures/*.json) and
// compares every value: numbers within 1e-9 (absolute or relative), objects by key set and values, strings, option
// ids, booleans and nulls exactly. Every compared leaf value is one check.
#include "JacCore/JacCore.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace jacgb
{

std::string ParityResult::Line() const
{
	return "PARITY " + Fixture + ": " + std::to_string(Checked) + " checked, " + std::to_string(Failed) + " failed";
}

namespace
{
struct Checker
{
	ParityResult& R;

	void Fail(const std::string& What)
	{
		++R.Failed;
		if (R.FirstFailures.size() < 25)
		{
			R.FirstFailures.push_back(What);
		}
	}

	void Ok(bool Good, const std::string& What)
	{
		++R.Checked;
		if (!Good)
		{
			Fail(What);
		}
	}

	static std::string Short(const Value& V)
	{
		std::string S = V.Dump();
		return S.size() > 160 ? S.substr(0, 160) + "..." : S;
	}

	void Cmp(const Value& Got, const Value& Want, const std::string& Path)
	{
		if (Got.IsNumber() && Want.IsNumber())
		{
			double A = Got.Num(), B = Want.Num();
			double D = std::fabs(A - B);
			Ok(D <= 1e-9 || D <= 1e-9 * std::fabs(B), Path + ": " + FormatNumber(A) + " vs " + FormatNumber(B));
			return;
		}
		if (Got.GetKind() != Want.GetKind())
		{
			Ok(false, Path + ": " + Short(Got) + " vs " + Short(Want));
			return;
		}
		switch (Want.GetKind())
		{
		case Value::Kind::Object:
		{
			StringList Kg = Got.Keys(), Kw = Want.Keys();
			std::sort(Kg.begin(), Kg.end());
			std::sort(Kw.begin(), Kw.end());
			if (Kg != Kw)
			{
				Ok(false, Path + " keys: [" + JoinStrings(Kg, ",") + "] vs [" + JoinStrings(Kw, ",") + "]");
				return;
			}
			for (const std::string& K : Kw)
			{
				Cmp(Got[K], Want[K], Path + "." + K);
			}
			if (Kw.empty())
			{
				Ok(true, Path);
			}
			return;
		}
		case Value::Kind::Array:
			if (Got.Size() != Want.Size())
			{
				Ok(false, Path + " length " + std::to_string(Got.Size()) + " vs " + std::to_string(Want.Size()));
				return;
			}
			for (size_t I = 0; I < Want.Size(); ++I)
			{
				Cmp(Got.At(I), Want.At(I), Path + "[" + std::to_string(I) + "]");
			}
			if (Want.Size() == 0)
			{
				Ok(true, Path);
			}
			return;
		case Value::Kind::String: Ok(Got.Str() == Want.Str(), Path + ": " + Short(Got) + " vs " + Short(Want)); return;
		case Value::Kind::Bool: Ok(Got.AsBool() == Want.AsBool(), Path + ": " + Short(Got) + " vs " + Short(Want)); return;
		default: Ok(true, Path); return;
		}
	}

	// runs F, turning an unexpected exception into one failed check
	template <typename Fn>
	void Guard(const std::string& Where, Fn F)
	{
		try
		{
			F();
		}
		catch (const std::exception& E)
		{
			Ok(false, Where + ": " + E.what());
		}
	}
};

StringList AllowedOf(const Value& St, bool& Has)
{
	StringList Out;
	const Value* A = St.Find("allowed");
	Has = A && !A->IsNull();
	if (Has)
	{
		for (const Value& X : A->Elements())
		{
			Out.push_back(X.Str());
		}
	}
	return Out;
}

Value ScoresValue(const std::map<std::string, double>& S)
{
	Value O = Value::MakeObject();
	for (const auto& Kv : S)
	{
		O.Set(Kv.first, Value(Kv.second));
	}
	return O;
}

// -- parity.json: brain v1 ---------------------------------------------------------------------------------------

void RunV1Case(Checker& C, const Value& ModelJson, const Value& Case, const std::string& Name)
{
	auto M = Model::Load(ModelJson);
	BrainConfig Cfg;
	if (Case["style"].IsString())
	{
		Cfg.Difficulty = Case["style"].Str();
	}
	else
	{
		Cfg.StyleTable = Case["style"];
	}
	Cfg.Seed = static_cast<long long>(Case["seed"].Num());
	if (!Case["memory"].IsNull())
	{
		Cfg.HasMemory = true;
		Cfg.MemoryData = Memory(Case["memory"]);
	}
	Brain B(M, Cfg);
	const Value& Steps = Case["steps"];
	const Value& Expect = Case["expect"];
	for (size_t I = 0; I < Steps.Size(); ++I)
	{
		const Value& St = Steps.At(I);
		bool Has = false;
		StringList Allowed = AllowedOf(St, Has);
		std::string At = Name + " step " + std::to_string(I);
		C.Cmp(ScoresValue(B.Score(St["x"], Has ? &Allowed : nullptr)), Expect.At(I)["scores"], At + " scores");
		Value Rec = B.Think(St["x"], St["t"].Num(), Has ? &Allowed : nullptr, St.Get("can_switch", Value(true)).Truthy());
		C.Cmp(Rec, Expect.At(I)["receipt"], At + " receipt");
	}
	const Value& Fs = Case["final_state"];
	C.Cmp(B.CurrentValue(), Fs["current"], Name + " final current");
	C.Cmp(Value(static_cast<long long>(B.R.S)), Fs["rng"], Name + " final rng");
	if (Fs.Has("story_len"))
	{
		C.Cmp(Value(static_cast<long long>(B.Story.size())), Fs["story_len"], Name + " story length");
		C.Cmp(B.Story.empty() ? Value() : B.Story.back()["text"], Fs["last_text"], Name + " last receipt text");
	}
}

ParityResult ParityV1(const Value& F)
{
	ParityResult R;
	R.Fixture = "parity.json";
	Checker C{R};
	Rng Gen(static_cast<long long>(F["rng"]["seed"].Num()));
	for (const Value& X : F["rng"]["first"].Elements())
	{
		C.Cmp(Value(static_cast<long long>(Gen.Next())), X, "rng sequence");
	}
	const Value& Cases = F["cases"];
	for (size_t K = 0; K < Cases.Size(); ++K)
	{
		const Value& Case = Cases.At(K);
		std::string Name = "case " + std::to_string(K);
		C.Guard(Name, [&] { RunV1Case(C, Case.Has("model") ? Case["model"] : F["model"], Case, Name); });
	}
	C.Guard("advantage", [&] { RunV1Case(C, F["advantage_case"]["model"], F["advantage_case"], "advantage"); });
	// save mid-match and restore into a fresh brain: both must decide the same from there on
	C.Guard("restore", [&] {
		const Value& C0 = Cases.At(2);
		auto M = Model::Load(F["model"]);
		BrainConfig Cfg;
		Cfg.Difficulty = C0["style"].Str();
		Cfg.Seed = static_cast<long long>(C0["seed"].Num());
		Brain B1(M, Cfg);
		std::unique_ptr<Brain> B2;
		const Value& Steps = C0["steps"];
		for (size_t I = 0; I < Steps.Size(); ++I)
		{
			if (I == Steps.Size() / 2)
			{
				BrainConfig Cfg2;
				Cfg2.Difficulty = C0["style"].Str();
				Cfg2.Seed = 1;
				B2 = std::make_unique<Brain>(M, Cfg2);
				B2->Restore(ParseJson(B1.State().Dump()));
			}
			Value R1 = B1.Think(Steps.At(I)["x"], Steps.At(I)["t"].Num(), nullptr, true);
			if (B2)
			{
				Value R2 = B2->Think(Steps.At(I)["x"], Steps.At(I)["t"].Num(), nullptr, true);
				C.Cmp(R2, R1, "restore step " + std::to_string(I));
			}
		}
	});
	return R;
}

// -- profiles.json: personality mode -----------------------------------------------------------------------------

Value SlimReceipt(const Value& Rc)
{
	if (Rc.IsNull())
	{
		return Value();
	}
	static const char* const Keep[] = {"t", "kind", "option", "from", "fallback", "retained", "why", "best_raw", "profile", "difficulty", "text"};
	Value O = Value::MakeObject();
	for (const char* K : Keep)
	{
		if (Rc.Has(K))
		{
			O.Set(K, Rc[K]);
		}
	}
	O.Set("raw", Rc.Has("raw") ? Rc["raw"] : Value::MakeObject());
	O.Set("utility", Rc.Has("utility") ? Rc["utility"] : Value::MakeObject());
	Value Alts = Value::MakeArray();
	for (const Value& A : Rc["alternatives"].Elements())
	{
		Alts.Push(A["option"]);
	}
	O.Set("alternatives", Alts);
	return O;
}

ParityResult ParityProfiles(const Value& F)
{
	ParityResult R;
	R.Fixture = "profiles.json";
	Checker C{R};
	auto M = Model::Load(F["model"]);
	const Value& Cases = F["cases"];
	for (size_t K = 0; K < Cases.Size(); ++K)
	{
		const Value& Case = Cases.At(K);
		std::string Name = "case " + std::to_string(K) + " " + Case["preset"].Str() + " " + Case["difficulty"].Str();
		C.Guard(Name, [&] {
			BrainConfig Cfg;
			Cfg.Difficulty = Case["difficulty"].Str();
			Cfg.Seed = static_cast<long long>(Case["seed"].Num());
			if (!Case["memory"].IsNull())
			{
				Cfg.HasMemory = true;
				Cfg.MemoryData = Memory(Case["memory"]);
			}
			Cfg.Counters = F["counters"];
			Cfg.Profile = Case["profile"];
			Cfg.Tags = F["tags"];
			Cfg.Fallback = Case["fallback"];
			Cfg.Trace = true;
			Brain B(M, Cfg);
			C.Cmp(B.St.ToJson(), Case["style"], Name + " style");
			const Value& Steps = Case["steps"];
			for (size_t I = 0; I < Steps.Size(); ++I)
			{
				const Value& St = Steps.At(I);
				bool Has = false;
				StringList Allowed = AllowedOf(St, Has);
				Value Rc = B.Think(St["x"], St["t"].Num(), Has ? &Allowed : nullptr, St.Get("can_switch", Value(true)).Truthy());
				std::string At = Name + " step " + std::to_string(I);
				C.Cmp(SlimReceipt(Rc), Case["expect"].At(I)["receipt"], At + " receipt");
				C.Cmp(B.LastCheck, Case["expect"].At(I)["check"], At + " check");
			}
			C.Cmp(B.CurrentValue(), Case["final"]["current"], Name + " final current");
			C.Cmp(Value(static_cast<long long>(B.R.S)), Case["final"]["rng"], Name + " final rng");
			C.Cmp(Value(static_cast<long long>(B.TraceLog.size())), Case["final"]["trace_len"], Name + " trace length");
		});
	}
	return R;
}

// -- rosters.json: the General and specialists ------------------------------------------------------------------

std::unique_ptr<Team> MakeTeam(const Value& F, const Value& Roster, const Value& Budget = Value())
{
	TeamInputs In;
	const Value& Models = F["models"];
	for (size_t I = 0; I < Models.Keys().size(); ++I)
	{
		In.Models[Models.Keys()[I]] = Model::Load(Models.At(I));
	}
	const Value& Profiles = F["profiles"];
	for (size_t I = 0; I < Profiles.Keys().size(); ++I)
	{
		In.Profiles[Profiles.Keys()[I]] = Profiles.At(I);
	}
	return std::make_unique<Team>(Roster, In, Budget);
}

Value SlimStep(const Value& Out)
{
	Value S = Value::MakeObject();
	S.Set("t", Out["t"]);
	S.Set("skipped", Out["skipped"]);
	Value Ov = Value::MakeArray();
	for (const Value& O : Out["overdue"].Elements())
	{
		Ov.Push(O["slot"]);
	}
	S.Set("overdue", Ov);
	Value Gr = Value::MakeArray();
	for (const Value& G : Out["grants"].Elements())
	{
		Value T = Value::MakeArray();
		T.Push(G["slot"]);
		T.Push(G["resource"]);
		T.Push(G["amount"]);
		Gr.Push(T);
	}
	S.Set("grants", Gr);
	Value Rf = Value::MakeArray();
	for (const Value& G : Out["refused"].Elements())
	{
		Value T = Value::MakeArray();
		T.Push(G["slot"]);
		T.Push(G["resource"]);
		T.Push(G["reason"]);
		Rf.Push(T);
	}
	S.Set("refused", Rf);
	Value Ds = Value::MakeArray();
	for (const Value& D : Out["decisions"].Elements())
	{
		const Value& Rc = D["receipt"];
		Value E = Value::MakeObject();
		E.Set("slot", D["slot"]);
		E.Set("current", D["current"]);
		E.Set("forced", D["forced"]);
		E.Set("kind", Rc.IsNull() ? Value() : Rc["kind"]);
		Value Why = Rc["why"];
		if (!Why.Truthy())
		{
			Why = D["check"]["why"];
		}
		E.Set("why", Why);
		const Value& Di = D["directive"];
		Value DirV;
		if (Di.Truthy())
		{
			DirV = Di["directive"].Truthy() ? Di["directive"] : Value("expired:" + Di["expired"].Str());
		}
		E.Set("directive", DirV);
		E.Set("adjust", Rc["adjust"]);
		E.Set("utility", Rc["utility"]);
		Ds.Push(E);
	}
	S.Set("decisions", Ds);
	return S;
}

void RunTeamSteps(Checker& C, Team& T, const Value& F, size_t From, size_t To, const std::string& Label, const Value* SaveAt)
{
	const Value& Steps = F["steps"];
	for (size_t K = From; K < To; ++K)
	{
		const Value& St = Steps.At(K);
		Value Out = T.Step(St["t"].Num(), St["obs"], St["requests"]);
		C.Cmp(SlimStep(Out), F["expect"].At(K), Label + " step " + std::to_string(K));
		if (SaveAt && static_cast<double>(K) == SaveAt->Num())
		{
			C.Cmp(T.State(), F["save"], Label + " save");
		}
	}
}

ParityResult ParityRosters(const Value& F)
{
	ParityResult R;
	R.Fixture = "rosters.json";
	Checker C{R};
	size_t NSteps = F["steps"].Size();
	C.Guard("team", [&] {
		auto T = MakeTeam(F, F["roster"]);
		RunTeamSteps(C, *T, F, 0, NSteps, "team", &F["save_at"]);
	});
	C.Guard("resume", [&] {
		auto T = MakeTeam(F, F["roster"]);
		T->Restore(ParseJson(F["save"].Dump()));
		RunTeamSteps(C, *T, F, static_cast<size_t>(F["save_at"].Num()) + 1, NSteps, "resumed", nullptr);
	});
	C.Guard("restore refused", [&] {
		auto T = MakeTeam(F, F["restore_refused"]["roster"]);
		std::string Got;
		try
		{
			T->Restore(F["save"]);
		}
		catch (const Error& E)
		{
			Got = E.what();
		}
		C.Cmp(Value(Got), F["restore_refused"]["problem"], "restore refused");
	});
	C.Guard("binding refused", [&] {
		auto T = MakeTeam(F, F["roster"]);
		T->Binding = ParseJson("{\"slots\": {\"red-general\": {\"model\": \"v2\"}}}");
		std::string Got;
		try
		{
			T->Restore(F["save"]);
		}
		catch (const Error& E)
		{
			Got = E.what();
		}
		C.Ok(Got.find("other versions") != std::string::npos, "binding refused: " + Got);
	});
	C.Guard("groups reversed", [&] {
		Value Rv = F["roster"];
		std::vector<Value>& G = Rv.Find("groups")->Elements();
		std::reverse(G.begin(), G.end());
		auto T = MakeTeam(F, Rv);
		RunTeamSteps(C, *T, F, 0, NSteps, "groups reversed", nullptr);
	});
	C.Guard("slots reversed", [&] {
		Value Rv = F["roster"];
		std::vector<Value>& S = Rv.Find("slots")->Elements();
		std::reverse(S.begin(), S.end());
		auto T = MakeTeam(F, Rv);
		RunTeamSteps(C, *T, F, 0, NSteps, "slots reversed", nullptr);
	});
	const Value& Invalid = F["invalid"];
	for (size_t I = 0; I < Invalid.Size(); ++I)
	{
		C.Cmp(Value::StringList(CheckRoster(Invalid.At(I)["roster"])), Invalid.At(I)["problems"], "invalid " + std::to_string(I));
	}
	// each bad save changes one field of "save"; the refusal text must match and the team must be left as it was
	const Value& Bad = F["restore_bad"];
	for (size_t I = 0; I < Bad.Size(); ++I)
	{
		const Value& E = Bad.At(I);
		const std::string Label = "restore bad '" + E["name"].Str() + "'";
		C.Guard(Label, [&] {
			Value Save = ParseJson(F["save"].Dump());
			Value* Node = &Save;
			const Value& Path = E["path"];
			for (size_t K = 0; K + 1 < Path.Size() && Node; ++K)
			{
				Node = Node->Find(Path.At(K).Str());
			}
			if (!Node)
			{
				C.Ok(false, Label + ": the path is not in the save");
				return;
			}
			const std::string Last = Path.At(Path.Size() - 1).Str();
			if (E["remove"].Truthy())
			{
				Node->Erase(Last);
			}
			else
			{
				Node->Set(Last, E["value"]);
			}
			auto T = MakeTeam(F, F["roster"]);
			const std::string Before = T->State().Dump();
			std::string Got;
			try
			{
				T->Restore(Save);
			}
			catch (const Error& Ex)
			{
				Got = Ex.what();
			}
			C.Cmp(Value(Got), E["problem"], Label);
			C.Ok(T->State().Dump() == Before, Label + ": the refused save changed the team");
		});
	}
	// the one amount rule: whole_units and counted against every listed amount (counted compared exactly)
	const Value& Amounts = F["amounts"];
	for (size_t I = 0; I < Amounts.Size(); ++I)
	{
		const Value& E = Amounts.At(I);
		const double A = E["amount"].Num();
		C.Ok(WholeUnits(A) == E["whole"].AsBool(), "amounts " + FormatNumber(A) + ": whole " + (WholeUnits(A) ? "true" : "false"));
		const double Cn = Counted(A);
		C.Ok(Cn == E["counted"].Num(), "amounts " + FormatNumber(A) + ": counted " + FormatNumber(Cn) + " vs " + FormatNumber(E["counted"].Num()));
	}
	// a bad explicit budget creates no team: the refusal text must match exactly (the core adds no prefix)
	const Value& BudgetBad = F["budget_bad"];
	for (size_t I = 0; I < BudgetBad.Size(); ++I)
	{
		const Value& E = BudgetBad.At(I);
		std::string Got;
		try
		{
			MakeTeam(F, F["roster"], E["budget"]);
		}
		catch (const Error& Ex)
		{
			Got = Ex.what();
		}
		C.Cmp(Value(Got), E["problem"], "budget_bad " + E["budget"].Dump());
	}
	C.Guard("budget of exactly 1000000000", [&] {
		auto T = MakeTeam(F, F["roster"], Value::Integer(1000000000));
		const Value W = T->State()["budget"];
		C.Ok(W.IsIntLiteral() && W.Num() == 1000000000.0, "budget 1000000000 accepted and written: " + W.Dump());
	});
	// a team created with an explicit budget of 0 has no limit, and writes 0
	C.Guard("budget_zero", [&] {
		const Value& Bz = F["budget_zero"];
		auto T = MakeTeam(F, F["roster"], Value::Integer(0));
		const Value& St = F["steps"].At(0);
		Value Out = T->Step(St["t"].Num(), St["obs"], St["requests"]);
		C.Cmp(Value(static_cast<double>(Out["decisions"].Size())), Bz["decisions"], "budget_zero decisions");
		C.Cmp(Value(static_cast<double>(Out["overdue"].Size())), Bz["overdue"], "budget_zero overdue");
		const Value W = T->State()["budget"];
		C.Cmp(W, Bz["state_budget"], "budget_zero state budget");
		C.Ok(W.IsIntLiteral(), "budget_zero state budget is a whole number: " + W.Dump());
	});
	// a save's budget of 0 means no limit: it restores uncapped (the same as a roster without a budget) and is written back as 0
	C.Guard("budget 0 restores as no limit", [&] {
		Value Save = ParseJson(F["save"].Dump());
		Save.Set("budget", Value::Integer(0));
		auto Capped = MakeTeam(F, F["roster"]);
		Capped->Restore(Save);
		const Value Written = Capped->State()["budget"];
		C.Ok(Written.IsIntLiteral() && Written.Num() == 0.0, "budget 0 restores as no limit: state() writes " + Written.Dump());
		Value Open = ParseJson(F["roster"].Dump());
		Open.Erase("budget");
		auto Uncapped = MakeTeam(F, Open);
		Uncapped->Restore(Save);
		const Value& Steps = F["steps"];
		for (size_t K = static_cast<size_t>(F["save_at"].Num()) + 1; K < Steps.Size(); ++K)
		{
			const Value& St = Steps.At(K);
			Value A = SlimStep(Capped->Step(St["t"].Num(), St["obs"], St["requests"]));
			Value B = SlimStep(Uncapped->Step(St["t"].Num(), St["obs"], St["requests"]));
			C.Cmp(A, B, "budget 0 restores as no limit, step " + std::to_string(K));
		}
		const Value W2 = Uncapped->State()["budget"];
		C.Ok(W2.IsIntLiteral() && W2.Num() == 0.0, "a team with no limit writes budget 0: " + W2.Dump());
	});
	// a due time that is a sum of fractions: every 0.1 s, the slot due at 0.1 + 0.2 decides at 0.3
	C.Guard("due at 0.1 + 0.2", [&] {
		Value Rv = ParseJson(F["roster"].Dump());
		Rv.Erase("budget");
		for (Value& S : Rv.Find("slots")->Elements())
		{
			S.Set("every", Value(0.1));
		}
		auto T = MakeTeam(F, Rv);
		const Value& Obs = F["steps"].At(0)["obs"];
		const Value NoRequests = Value::MakeArray();
		for (double Tm : {0.0, 0.1, 0.2})
		{
			T->Step(Tm, Obs, NoRequests);
		}
		Value Out = T->Step(0.3, Obs, NoRequests);
		StringList Decided, All;
		for (const Value& D : Out["decisions"].Elements())
		{
			Decided.push_back(D["slot"].Str());
		}
		for (const Value& S : Rv["slots"].Elements())
		{
			All.push_back(S["slot"].Str());
		}
		std::sort(Decided.begin(), Decided.end());
		std::sort(All.begin(), All.end());
		C.Ok(Decided == All, "due at 0.1 + 0.2: decided at 0.3 [" + JoinStrings(Decided, ",") + "] of [" + JoinStrings(All, ",") + "]");
	});
	return R;
}

// -- starters.json: the interpreter ------------------------------------------------------------------------------

Seat SeatKey(const std::string& S)
{
	size_t Colon = S.find(':');
	return Seat(std::stoi(S.substr(0, Colon)), std::stoi(S.substr(Colon + 1)));
}

ParityResult ParityStarters(const Value& F)
{
	ParityResult R;
	R.Fixture = "starters.json";
	Checker C{R};
	for (const Value& GameV : F["games"].Elements())
	{
		std::string Gid = GameV["spec"]["id"].Str();
		C.Guard(Gid, [&] {
			auto G = Starter::Compile(GameV["spec"]);
			for (const Value& Mv : GameV["matches"].Elements())
			{
				long long Seed = static_cast<long long>(Mv["seed"].Num());
				StarterMatch Sm(G, Seed);
				const Value& Ticks = Mv["ticks"];
				for (size_t N = 0; N < Ticks.Size(); ++N)
				{
					const Value& Tk = Ticks.At(N);
					std::string At = Gid + " seed " + std::to_string(Seed) + " tick " + std::to_string(N);
					Choices Ch;
					const Value& ChV = Tk["choices"];
					for (size_t I = 0; I < ChV.Keys().size(); ++I)
					{
						Ch[SeatKey(ChV.Keys()[I])] = ChV.At(I).Str();
					}
					// allowed, rebuilt with the exclusive options teammates had legally taken
					const Value& Al = Tk["allowed"];
					for (size_t I = 0; I < Al.Keys().size(); ++I)
					{
						Seat S = SeatKey(Al.Keys()[I]);
						StringList Taken;
						for (int B = 0; B < S.second; ++B)
						{
							auto It = Ch.find(Seat(S.first, B));
							if (It == Ch.end())
							{
								continue;
							}
							const Value& Legal = Al[std::to_string(S.first) + ":" + std::to_string(B)];
							bool IsLegal = false;
							for (const Value& X : Legal.Elements())
							{
								IsLegal = IsLegal || X.Str() == It->second;
							}
							if (IsLegal && G->Spec["options"][It->second]["exclusive"].Truthy())
							{
								Taken.push_back(It->second);
							}
						}
						C.Cmp(Value::StringList(Sm.Allowed(S.first, S.second, Taken)), Al.At(I), At + " allowed " + Al.Keys()[I]);
					}
					for (int I = 0; I < G->Sides; ++I)
					{
						C.Cmp(Sm.Observe(I), Tk["obs"][std::to_string(I)], At + " observe " + std::to_string(I));
					}
					Sm.Step(Ch);
					C.Cmp(Value(Sm.T), Tk["t"], At + " time");
					for (int I = 0; I < G->Sides; ++I)
					{
						C.Cmp(Sm.SideState(I), Tk["state"].At(static_cast<size_t>(I)), At + " state " + std::to_string(I));
					}
					C.Cmp(Sm.SharedState(), Tk["shared"], At + " shared");
				}
				std::string At = Gid + " seed " + std::to_string(Seed);
				C.Ok(Sm.Over, At + " over");
				C.Cmp(Sm.Result(), Mv["result"], At + " result");
				Value LogV = Value::MakeArray();
				for (const Value& L : Sm.Log)
				{
					LogV.Push(L);
				}
				C.Cmp(LogV, Mv["log"], At + " log");
			}
		});
	}
	return R;
}

// -- sims.json: the match runner ---------------------------------------------------------------------------------

ParityResult ParitySims(const Value& F)
{
	ParityResult R;
	R.Fixture = "sims.json";
	Checker C{R};
	long long Matches = 0;
	for (const Value& GameV : F["games"].Elements())
	{
		std::string Gid = GameV["id"].Str();
		C.Guard(Gid, [&] {
			auto G = Starter::Compile(GameV["spec"]);
			auto M = Model::Load(GameV["model"]);
			for (const Value& Mv : GameV["matches"].Elements())
			{
				std::vector<std::vector<Agent>> Seats;
				for (const Value& SideV : Mv["seats"].Elements())
				{
					std::vector<Agent> Row;
					for (const Value& A : SideV.Elements())
					{
						Row.push_back(Agent::FromJson(A, M, GameV["tags"]));
					}
					Seats.push_back(Row);
				}
				long long Seed = static_cast<long long>(Mv["seed"].Num());
				PlayOptions O;
				O.Record = true;
				O.LogEvery = 2;
				Value Rec = Play(*G, Seed, Seats, O);
				// the whole record: game, result, per-seat counts, log, every tick and decision (with full receipts)
				// and the training log
				C.Cmp(Rec, Mv["record"], Gid + " seed " + std::to_string(Seed));
				++Matches;
			}
		});
	}
	C.Ok(Matches == 28, "28 matches played, got " + std::to_string(Matches));
	return R;
}

} // namespace

std::vector<ParityResult> RunParity(const std::string& FixturesDir, const std::function<void(const std::string&)>& Progress)
{
	struct Item
	{
		const char* File;
		ParityResult (*Run)(const Value&);
	};
	const Item Items[] = {{"parity.json", &ParityV1}, {"profiles.json", &ParityProfiles}, {"rosters.json", &ParityRosters},
		{"starters.json", &ParityStarters}, {"sims.json", &ParitySims}};
	std::vector<ParityResult> Out;
	std::string Dir = FixturesDir;
	if (!Dir.empty() && Dir.back() != '/' && Dir.back() != '\\')
	{
		Dir += "/";
	}
	for (const Item& It : Items)
	{
		ParityResult R;
		R.Fixture = It.File;
		try
		{
			Value F = ParseJsonFile(Dir + It.File);
			R = It.Run(F);
		}
		catch (const std::exception& E)
		{
			R.Fixture = It.File;
			R.Failed += 1;
			R.FirstFailures.push_back(E.what());
		}
		if (Progress)
		{
			for (const std::string& F : R.FirstFailures)
			{
				Progress("FAIL " + R.Fixture + " " + F);
			}
			Progress(R.Line());
		}
		Out.push_back(R);
	}
	return Out;
}

} // namespace jacgb
