// Just Another Classifier Game Brain: rosters, coordinated groups and the General (port of roster.py).
#include "JacCore/JacCore.h"

#include <algorithm>
#include <cmath>
#include <tuple>

namespace jacgb
{

static bool IsWholeNumber(const Value& V)
{
	return V.IsIntLiteral();
}

// An amount as it is counted: the nearest whole number of millionths. A grant reports this value, so what is granted and
// what is taken from the budget are the same number.
double Counted(double V)
{
	return std::floor(V * static_cast<double>(ResourceUnits) + 0.5) / static_cast<double>(ResourceUnits);
}

// Whether an amount is a whole number of millionths, give or take one step of floating-point noise (0.1 + 0.2 counts
// as 0.3; a value three steps away, such as 999999999.9999996, does not). Anything finer is refused: it could not be
// granted as asked.
bool WholeUnits(double V)
{
	return std::fabs(V - Counted(V)) <= std::fabs(V) * 2.5e-16;
}

StringList CheckRoster(const Value& Roster)
{
	StringList Out;
	if (!Roster.IsObject())
	{
		return {"the roster is not an object"};
	}
	if (!(Roster["format"].IsString() && Roster["format"].Str() == RosterFormat))
	{
		Out.push_back(std::string("format is not ") + RosterFormat);
	}
	const Value& Slots = Roster.Get("slots", Value::MakeArray());
	if (!Slots.IsArray() || Slots.Size() == 0)
	{
		Out.push_back("slots must list at least one slot");
		return Out;
	}
	StringList Ids;
	for (const Value& S : Slots.Elements())
	{
		if (!S.IsObject() || !S["slot"].IsString() || S["slot"].Str().empty())
		{
			Out.push_back("every slot needs a slot id");
			continue;
		}
		const std::string& Sid = S["slot"].Str();
		if (Contains(Ids, Sid))
		{
			Out.push_back("slot " + Sid + " appears twice");
		}
		Ids.push_back(Sid);
		const Value& D = S.Get("difficulty", Value("normal"));
		if (!(D.IsString() && Style::IsPreset(D.Str())))
		{
			Out.push_back("slot " + Sid + ": difficulty must be easy, normal or hard");
		}
		for (const char* K : {"every", "priority"})
		{
			if (S.Has(K) && (!S[K].IsNumber() || S[K].Num() < 0))
			{
				Out.push_back("slot " + Sid + ": " + K + " must be a number, 0 or more");
			}
		}
		if (S.Has("seed") && !IsWholeNumber(S["seed"]))
		{
			Out.push_back("slot " + Sid + ": seed must be a whole number");
		}
	}
	if (Roster.Has("budget") && !Roster["budget"].IsNull() && (!IsWholeNumber(Roster["budget"]) || Roster["budget"].Num() < 1 || Roster["budget"].Num() > ResourceLimit))
	{
		Out.push_back("budget must be a whole number from 1 to 1000000000");
	}
	const Value& Res = Roster.Get("resources", Value::MakeObject());
	if (!Res.IsNull() && !Res.IsObject())
	{
		Out.push_back("resources must map names to {per_step}");
	}
	else if (Res.IsObject())
	{
		StringList Keys = Res.Keys();
		std::sort(Keys.begin(), Keys.end());
		for (const std::string& K : Keys)
		{
			const Value& V = Res[K];
			const Value& Ps = V.IsObject() ? V["per_step"] : Value::NullValue();
			if (!Ps.IsFinite() || Ps.Num() < 0 || Ps.Num() > ResourceLimit)
			{
				Out.push_back("resource " + K + ": per_step must be a number from 0 to 1000000000");
			}
			else if (!WholeUnits(Ps.Num()))
			{
				Out.push_back("resource " + K + ": per_step must be a whole number of millionths");
			}
		}
	}
	std::map<std::string, std::string> Parent;
	std::map<std::string, std::string> InGroup;
	std::vector<Value> Names;
	const Value& Groups = Roster["groups"];
	if (Groups.IsArray())
	{
		for (const Value& G : Groups.Elements())
		{
			if (!G.IsObject())
			{
				continue;
			}
			const Value& GName = G["group"];
			const std::string GStr = PyStr(GName);
			if (!GName.IsString() || GName.Str().empty())
			{
				Out.push_back("every group needs a name");
			}
			else
			{
				for (const Value& Prev : Names)
				{
					if (JsonEquals(Prev, GName))
					{
						Out.push_back("group " + GName.Str() + " appears twice");
						break;
					}
				}
			}
			Names.push_back(GName);
			const Value& C = G["commander"];
			if (!(C.IsString() && Contains(Ids, C.Str())))
			{
				Out.push_back("group " + GStr + ": commander " + PyStr(C) + " is not a slot");
				continue;
			}
			const std::string& Cs = C.Str();
			const Value& Members = G.Get("members", Value::MakeArray());
			StringList MemberIds;
			for (const Value& Mv : Members.Elements())
			{
				std::string Ms = PyStr(Mv);
				if (Mv.IsString())
				{
					MemberIds.push_back(Mv.Str());
				}
				if (!(Mv.IsString() && Contains(Ids, Mv.Str())))
				{
					Out.push_back("group " + GStr + ": member " + Ms + " is not a slot");
				}
				else if (Ms == Cs)
				{
					Out.push_back("group " + GStr + ": " + Ms + " cannot command itself");
				}
				else if (Parent.count(Ms) && Parent[Ms] != Cs)
				{
					Out.push_back(Ms + " has two commanders (" + Parent[Ms] + " and " + Cs + ")");
				}
				else if (InGroup.count(Ms))
				{
					Out.push_back(Ms + " is in two groups (" + InGroup[Ms] + " and " + GStr + ")");
				}
				else
				{
					Parent[Ms] = Cs;
					InGroup[Ms] = GStr;
				}
			}
			const Value& Dirs = G["directives"];
			if (Dirs.IsObject())
			{
				for (size_t I = 0; I < Dirs.Keys().size(); ++I)
				{
					const std::string& Directive = Dirs.Keys()[I];
					const Value& Per = Dirs.At(I);
					if (!Per.IsObject())
					{
						continue;
					}
					for (size_t J = 0; J < Per.Keys().size(); ++J)
					{
						const std::string& Mid = Per.Keys()[J];
						const Value& D = Per.At(J);
						if (!Contains(MemberIds, Mid))
						{
							Out.push_back("group " + GStr + ": directive " + Directive + " names " + Mid + ", who is not a member");
						}
						for (const char* K : {"prefer", "avoid"})
						{
							const Value& Dk = D[K];
							if (!Dk.IsObject())
							{
								continue;
							}
							for (size_t L = 0; L < Dk.Keys().size(); ++L)
							{
								const Value& V = Dk.At(L);
								if (!V.IsNumber() || V.Num() < 0 || V.Num() > 1)
								{
									Out.push_back("group " + GStr + ": " + K + " " + Dk.Keys()[L] + " for " + Mid + " must be 0 to 1");
								}
							}
						}
					}
				}
			}
		}
	}
	for (const auto& Kv : Parent)
	{
		const std::string& Start = Kv.first;
		StringList Seen = {Start};
		std::string Cur = Start;
		while (Parent.count(Cur))
		{
			Cur = Parent[Cur];
			if (Contains(Seen, Cur))
			{
				StringList Path = Seen;
				Path.push_back(Cur);
				Out.push_back("command cycle: " + JoinStrings(Path, " -> "));
				break;
			}
			Seen.push_back(Cur);
		}
	}
	return Out;
}

long long Units(double V)
{
	return static_cast<long long>(std::floor(V * static_cast<double>(ResourceUnits) + 0.5));
}

std::string RequestProblem(const Value& Rq)
{
	if (!Rq.IsObject() || !Rq["slot"].IsString() || !Rq["resource"].IsString())
	{
		return "invalid_request";
	}
	const Value& A = Rq["amount"];
	if (!A.IsFinite() || A.Num() < 0 || A.Num() > 1e9)
	{
		return "invalid_amount";
	}
	if (!WholeUnits(A.Num()))
	{
		return "invalid_amount";
	}
	const Value& P = Rq.Get("priority", Value(0));
	if (!P.IsFinite() || P.Num() < 0)
	{
		return "invalid_priority";
	}
	return std::string();
}

Team::Team(const Value& InRoster, const TeamInputs& Inputs, const Value& Budget)
{
	StringList Problems = CheckRoster(InRoster);
	if (!Problems.empty())
	{
		throw Error("unusable roster: " + JoinStrings(Problems, "; "));
	}
	Roster = InRoster;
	// an explicit budget is a whole number from 0 to ResourceLimit (0 means no limit); anything else creates no team
	if (!Budget.IsNull() && !(Budget.IsFinite() && std::floor(Budget.Num()) == Budget.Num() && Budget.Num() >= 0.0 && Budget.Num() <= ResourceLimit))
	{
		throw Error("budget must be a whole number from 0 to 1000000000 (0 means no limit)");
	}
	BudgetV = !Budget.IsNull() ? Value::Integer(static_cast<long long>(Budget.Num())) : InRoster["budget"];
	if (BudgetV.IsNumber() && BudgetV.Num() == 0.0)
	{
		BudgetV = Value();  // an explicit 0 means no limit, here as in a save
	}
	long long Seed = static_cast<long long>(InRoster.Get("seed", Value(1)).Num());
	for (const Value& S : InRoster["slots"].Elements())
	{
		const std::string& Sid = S["slot"].Str();
		auto Mi = Inputs.Models.find(Sid);
		if (Mi == Inputs.Models.end() || !Mi->second)
		{
			throw Error("unusable roster: slot " + Sid + " has no model");
		}
		BrainConfig Cfg;
		Cfg.Difficulty = S.Get("difficulty", Value("normal")).Str();
		Cfg.Seed = S.Has("seed") ? static_cast<long long>(S["seed"].Num()) : SlotSeed(Seed, Sid);
		auto Pi = Inputs.Profiles.find(Sid);
		if (Pi != Inputs.Profiles.end() && Pi->second.Truthy())
		{
			Cfg.Profile = Pi->second;
		}
		else
		{
			// a slot without a personality still takes directives, so it gets a neutral one
			Value Neutral = Value::MakeObject();
			Neutral.Set("format", Value(ProfileFormat));
			Neutral.Set("id", Value("neutral"));
			Neutral.Set("traits", Value::MakeObject());
			Cfg.Profile = Neutral;
		}
		auto Me = Inputs.Memories.find(Sid);
		if (Me != Inputs.Memories.end() && Me->second.Truthy())
		{
			Cfg.HasMemory = true;
			Cfg.MemoryData = Memory(Me->second);
		}
		auto Ci = Inputs.Counters.find(Sid);
		if (Ci != Inputs.Counters.end())
		{
			Cfg.Counters = Ci->second;
		}
		auto Ti = Inputs.Tags.find(Sid);
		if (Ti != Inputs.Tags.end())
		{
			Cfg.Tags = Ti->second;
		}
		Cfg.Fallback = S["fallback"];
		Cfg.Trace = true;
		SlotState St;
		St.Spec = S;
		St.B = std::make_unique<Brain>(Mi->second, Cfg);
		Slots[Sid] = std::move(St);
	}
	BudgetGiven = !Budget.IsNull();
	const Value& Groups = InRoster["groups"];
	if (Groups.IsArray())
	{
		for (const Value& G : Groups.Elements())
		{
			for (const Value& Mv : G["members"].Elements())
			{
				Parent[Mv.Str()] = G["commander"].Str();
				GroupOf[Mv.Str()] = G;
			}
		}
	}
}

Brain* Team::Find(const std::string& Slot)
{
	auto It = Slots.find(Slot);
	return It == Slots.end() ? nullptr : It->second.B.get();
}

int Team::Depth(std::string Sid) const
{
	int D = 0;
	auto It = Parent.find(Sid);
	while (It != Parent.end())
	{
		Sid = It->second;
		++D;
		It = Parent.find(Sid);
	}
	return D;
}

double Team::Priority(const std::string& Sid) const
{
	return Slots.at(Sid).Spec.Get("priority", Value(0)).Num();
}

void Team::ApplyDirective(const std::string& Member)
{
	Brain* B = Slots[Member].B.get();
	std::map<std::string, double> ExtraV;
	std::map<std::string, Parts> PartsV;
	for (const std::string& O : B->Ids)
	{
		ExtraV[O] = 0.0;
		PartsV[O] = Parts();
	}
	Value Info;
	auto Pi = Parent.find(Member);
	if (Pi != Parent.end())
	{
		const std::string& C = Pi->second;
		Brain* Cb = Slots[C].B.get();
		const Value& G = GroupOf[Member];
		const Value* Co = Obs.Find(C);
		std::string Expired;
		if (!Co || Co->IsNull())
		{
			Expired = "commander_not_observed";
		}
		else if (!Cb->HasCurrent)
		{
			Expired = "commander_has_no_plan";
		}
		else if (!(*Co)["allowed"].IsNull())
		{
			bool In = false;
			for (const Value& A : (*Co)["allowed"].Elements())
			{
				In = In || (A.IsString() && A.Str() == Cb->Current);
			}
			if (!In)
			{
				Expired = "commander_option_not_allowed";
			}
		}
		const Value* D = nullptr;
		if (Expired.empty())
		{
			const Value& Dirs = G["directives"];
			const Value* Per = Dirs.Find(Cb->Current);
			if (Per)
			{
				D = Per->Find(Member);
			}
		}
		if (!Expired.empty())
		{
			Info = Value::MakeObject();
			Info.Set("from", Value(C));
			Info.Set("expired", Value(Expired));
		}
		if (D && D->Truthy())
		{
			const Value& Pref = (*D)["prefer"];
			for (size_t I = 0; Pref.IsObject() && I < Pref.Keys().size(); ++I)
			{
				const std::string& O = Pref.Keys()[I];
				if (ExtraV.count(O))
				{
					double V = DirectiveMax * Pref.At(I).Num();
					ExtraV[O] += V;
					const double* Old = PartsV[O].Get("directive");
					PartsV[O].Set("directive", (Old ? *Old : 0.0) + V);
				}
			}
			const Value& Av = (*D)["avoid"];
			for (size_t I = 0; Av.IsObject() && I < Av.Keys().size(); ++I)
			{
				const std::string& O = Av.Keys()[I];
				if (ExtraV.count(O))
				{
					double V = DirectiveMax * Av.At(I).Num();
					ExtraV[O] -= V;
					const double* Old = PartsV[O].Get("directive");
					PartsV[O].Set("directive", (Old ? *Old : 0.0) - V);
				}
			}
			Info = Value::MakeObject();
			Info.Set("from", Value(C));
			Info.Set("directive", Value(Cb->Current));
		}
	}
	B->SetExtra(&ExtraV, &PartsV);
	Directive[Member] = Info;
}

static StringList AllowedList(const Value& A, bool& HasList)
{
	StringList Out;
	HasList = !A.IsNull();
	for (const Value& X : A.Elements())
	{
		if (X.IsString())
		{
			Out.push_back(X.Str());
		}
	}
	return Out;
}

Value Team::Step(double Now, const Value& InObs, const Value& Requests)
{
	T = Now;
	Obs = InObs;
	Value Out = Value::MakeObject();
	Out.Set("t", Value(Now));
	Value Decisions = Value::MakeArray();
	Value Overdue = Value::MakeArray();
	Value Skipped = Value::MakeArray();
	StringList ForcedList, Due;
	for (auto& Kv : Slots)
	{
		const std::string& Sid = Kv.first;
		SlotState& St = Kv.second;
		const Value* O = InObs.Find(Sid);
		if (!O || O->IsNull())
		{
			Skipped.Push(Value(Sid));
			continue;
		}
		bool HasList = false;
		StringList Allowed = AllowedList((*O)["allowed"], HasList);
		if (St.B->HasCurrent && HasList && !Contains(Allowed, St.B->Current))
		{
			ForcedList.push_back(Sid);
		}
		else if (Now + TimeEps >= St.Next)
		{
			if (!St.HasDue)
			{
				St.HasDue = true;
				St.DueSince = Now;
			}
			Due.push_back(Sid);
		}
	}
	std::sort(ForcedList.begin(), ForcedList.end(), [this](const std::string& A, const std::string& B) {
		return std::make_tuple(Depth(A), -Priority(A), A) < std::make_tuple(Depth(B), -Priority(B), B);
	});
	std::sort(Due.begin(), Due.end(), [this](const std::string& A, const std::string& B) {
		return std::make_tuple(Slots.at(A).DueSince, Depth(A), -Priority(A), A) < std::make_tuple(Slots.at(B).DueSince, Depth(B), -Priority(B), B);
	});
	size_t Limit = BudgetV.IsNull() ? Due.size() : static_cast<size_t>(std::max(0.0, BudgetV.Num()));
	StringList Run = ForcedList;
	for (size_t I = 0; I < Due.size(); ++I)
	{
		if (I < Limit)
		{
			Run.push_back(Due[I]);
		}
		else
		{
			Value E = Value::MakeObject();
			E.Set("slot", Value(Due[I]));
			E.Set("due_since", Value(Slots[Due[I]].DueSince));
			Overdue.Push(E);
		}
	}
	for (const std::string& Sid : Run)
	{
		SlotState& St = Slots[Sid];
		const Value& O = InObs[Sid];
		if (Parent.count(Sid))
		{
			ApplyDirective(Sid);
		}
		Brain* B = St.B.get();
		bool HasList = false;
		StringList Allowed = AllowedList(O["allowed"], HasList);
		const Value& Cs = O.Get("can_switch", Value(true));
		Value Rec = B->Think(O["features"], Now, HasList ? &Allowed : nullptr, Cs.Truthy());
		St.Next = Now + St.Spec.Get("every", Value(0.0)).Num();
		St.HasDue = false;
		St.DueSince = 0.0;
		Value E = Value::MakeObject();
		E.Set("slot", Value(Sid));
		E.Set("receipt", Rec);
		E.Set("check", B->LastCheck);
		E.Set("current", B->CurrentValue());
		E.Set("forced", Value(Contains(ForcedList, Sid)));
		auto Di = Directive.find(Sid);
		E.Set("directive", Di == Directive.end() ? Value() : Di->second);
		Decisions.Push(E);
	}
	Value Grants = Value::MakeArray();
	Value Refused = Value::MakeArray();
	Grant(Requests, Grants, Refused);
	Out.Set("decisions", Decisions);
	Out.Set("overdue", Overdue);
	Out.Set("skipped", Skipped);
	Out.Set("grants", Grants);
	Out.Set("refused", Refused);
	return Out;
}

void Team::Grant(const Value& Requests, Value& Grants, Value& Refused) const
{
	std::map<std::string, long long> Left;
	const Value& Res = Roster["resources"];
	if (Res.IsObject())
	{
		for (size_t I = 0; I < Res.Keys().size(); ++I)
		{
			Left[Res.Keys()[I]] = Units(Res.At(I).Get("per_step", Value(0.0)).Num());
		}
	}
	struct Valid
	{
		double NegPriority;
		std::string Slot;
		std::string Resource;
		long long Amount;
		size_t Index;
	};
	std::vector<Valid> List;
	for (size_t I = 0; I < Requests.Size(); ++I)
	{
		const Value& Rq = Requests.At(I);
		std::string Bad = RequestProblem(Rq);
		if (!Bad.empty())
		{
			Value R;
			if (Rq.IsObject())
			{
				R = Rq;
				R.Set("reason", Value(Bad));
			}
			else
			{
				R = Value::MakeObject();
				R.Set("request", Rq);
				R.Set("reason", Value(Bad));
			}
			Refused.Push(R);
		}
		else
		{
			List.push_back({-Rq.Get("priority", Value(0)).Num(), Rq["slot"].Str(), Rq["resource"].Str(), Units(Rq["amount"].Num()), I});
		}
	}
	std::sort(List.begin(), List.end(), [](const Valid& A, const Valid& B) {
		return std::tie(A.NegPriority, A.Slot, A.Resource, A.Amount, A.Index) < std::tie(B.NegPriority, B.Slot, B.Resource, B.Amount, B.Index);
	});
	for (const Valid& V : List)
	{
		const Value& Rq = Requests.At(V.Index);
		auto L = Left.find(V.Resource);
		if (L == Left.end())
		{
			Value R = Rq;
			R.Set("reason", Value("unknown_resource"));
			Refused.Push(R);
		}
		else if (Slots.find(V.Slot) == Slots.end())
		{
			Value R = Rq;
			R.Set("reason", Value("unknown_slot"));
			Refused.Push(R);
		}
		else if (V.Amount <= L->second)
		{
			L->second -= V.Amount;
			Value G = Rq;
			G.Set("amount", Value(static_cast<double>(V.Amount) / static_cast<double>(ResourceUnits)));  // the counted amount
			Grants.Push(G);
		}
		else
		{
			Value R = Rq;
			R.Set("reason", Value("budget_spent"));
			R.Set("left", Value(static_cast<double>(L->second) / static_cast<double>(ResourceUnits)));
			Refused.Push(R);
		}
	}
}

Value Team::State() const
{
	Value O = Value::MakeObject();
	O.Set("format", Value(TeamStateFormat));
	O.Set("t", Value(T));
	// budget is always written: 0 means no limit, so a save that lost the field is refused, never uncapped
	O.Set("budget", BudgetV.IsNull() ? Value::Integer(0) : BudgetV);
	O.Set("binding", Binding);
	Value S = Value::MakeObject();
	for (const auto& Kv : Slots)
	{
		const SlotState& St = Kv.second;
		Value E = Value::MakeObject();
		E.Set("brain", St.B->State());
		E.Set("next", Value(St.Next));
		E.Set("due_since", St.HasDue ? Value(St.DueSince) : Value());
		E.Set("memory", St.B->HasMemory ? St.B->Mem.ToJson() : Value());
		S.Set(Kv.first, E);
	}
	O.Set("slots", S);
	return O;
}

namespace
{
// The reference's _whole: a finite number with no fraction (5.0 counts, as in Python).
bool SaveWhole(const Value& V)
{
	return V.IsFinite() && std::floor(V.Num()) == V.Num();
}

// What is wrong with one slot's saved record, or "" (the same checks, in the same order, as the reference's
// _slot_problem). A save always has next and the brain's last_switch, next_think, rng and story; current, due_since
// and memory may be absent or null.
std::string SlotProblem(const Value& S)
{
	if (!S.IsObject())
	{
		return "the record is not an object";
	}
	if (!S["next"].IsFinite())
	{
		return "next is not a number";
	}
	if (!S["due_since"].IsNull() && !S["due_since"].IsFinite())
	{
		return "due_since is not a number";
	}
	const Value& B = S["brain"];
	if (!B.IsObject())
	{
		return "there is no brain state";
	}
	if (!B["current"].IsNull() && !B["current"].IsString())
	{
		return "the brain's current option is not text";
	}
	if (!B["last_switch"].IsFinite())
	{
		return "the brain's last_switch is not a number";
	}
	if (!B["next_think"].IsFinite())
	{
		return "the brain's next_think is not a number";
	}
	if (!(SaveWhole(B["rng"]) && B["rng"].Num() >= 1.0 && B["rng"].Num() < static_cast<double>(RngM)))
	{
		return "the brain's rng is not a whole number from 1 to 2147483646";
	}
	if (!B["story"].IsArray())
	{
		return "the brain's story is not a list";
	}
	for (const Value& E : B["story"].Elements())
	{
		if (!E.IsObject())
		{
			return "the brain's story has an entry that is not an object";
		}
	}
	const Value& M = S["memory"];
	if (!M.IsNull())
	{
		if (!M.IsObject())
		{
			return "memory is not an object";
		}
		if (!M["matches"].IsNull() && !(SaveWhole(M["matches"]) && M["matches"].Num() >= 0.0))
		{
			return "memory matches is not a whole number";
		}
		if (!M["traits"].IsNull())
		{
			if (!M["traits"].IsObject())
			{
				return "memory traits is not an object";
			}
			for (const std::string& K : M["traits"].Keys())
			{
				const Value& Tv = M["traits"][K];
				if (!(Tv.IsFinite() && Tv.Num() >= 0.0 && Tv.Num() <= 1.0))
				{
					return "a memory trait is not a number from 0 to 1";
				}
			}
		}
	}
	return std::string();
}
}

std::string Team::RestoreProblem(const Value& D) const
{
	if (!D.IsObject() || !(D["format"].IsString() && D["format"].Str() == TeamStateFormat))
	{
		return std::string("not a ") + TeamStateFormat + " save";
	}
	StringList Saved = D["slots"].IsObject() ? D["slots"].Keys() : StringList();
	std::sort(Saved.begin(), Saved.end());
	StringList Mine;
	for (const auto& Kv : Slots)
	{
		Mine.push_back(Kv.first);
	}
	if (Saved != Mine)
	{
		StringList Missing, ExtraSlots;
		for (const std::string& S : Mine)
		{
			if (!Contains(Saved, S))
			{
				Missing.push_back(S);
			}
		}
		for (const std::string& S : Saved)
		{
			if (!Slots.count(S))
			{
				ExtraSlots.push_back(S);
			}
		}
		return "the save has different slots (missing: " + (Missing.empty() ? std::string("none") : JoinStrings(Missing, ", ")) +
			"; not in this roster: " + (ExtraSlots.empty() ? std::string("none") : JoinStrings(ExtraSlots, ", ")) + ")";
	}
	if (!Binding.IsNull() && !JsonEquals(D["binding"], Binding))
	{
		return "the save was made with other versions of this team's models, personalities or memories";
	}
	// every field a restore reads is checked first, so a bad save is refused whole and changes nothing
	if (!D["t"].IsFinite())
	{
		return "the save's time is not a number";
	}
	if (!(SaveWhole(D["budget"]) && D["budget"].Num() >= 0.0 && D["budget"].Num() <= ResourceLimit))
	{
		return "the save's budget is not a whole number from 0 to 1000000000 (0 means no limit)";
	}
	for (const std::string& Sid : Saved)  // sorted, as the reference walks them
	{
		std::string Why = SlotProblem(D["slots"][Sid]);
		if (!Why.empty())
		{
			return "slot " + Sid + ": " + Why;
		}
		const Value& Cur = D["slots"][Sid]["brain"]["current"];
		auto It = Slots.find(Sid);
		if (Cur.IsString() && It != Slots.end() && It->second.B && !Contains(It->second.B->Ids, Cur.Str()))
		{
			return "slot " + Sid + ": the saved current option " + Cur.Str() + " is not an option of this slot's model";
		}
	}
	return std::string();
}

void Team::Restore(const Value& D)
{
	std::string Problem = RestoreProblem(D);
	if (!Problem.empty())
	{
		throw Error("incompatible save: " + Problem);
	}
	T = D.Get("t", Value(0.0)).Num();
	if (!BudgetGiven)
	{
		const long long B = static_cast<long long>(D["budget"].Num());
		BudgetV = B == 0 ? Value() : Value::Integer(B);  // 0 restores as no limit
	}
	const Value& S = D["slots"];
	for (size_t I = 0; I < S.Keys().size(); ++I)
	{
		SlotState& St = Slots[S.Keys()[I]];
		const Value& E = S.At(I);
		St.B->Restore(E["brain"]);
		St.Next = E.Get("next", Value(0.0)).Num();
		St.HasDue = !E["due_since"].IsNull();
		St.DueSince = St.HasDue ? E["due_since"].Num() : 0.0;
		if (!E["memory"].IsNull())
		{
			St.B->HasMemory = true;
			St.B->Mem = Memory(E["memory"]);
		}
		else
		{
			St.B->HasMemory = false;
			St.B->Mem = Memory();
		}
	}
}

} // namespace jacgb
