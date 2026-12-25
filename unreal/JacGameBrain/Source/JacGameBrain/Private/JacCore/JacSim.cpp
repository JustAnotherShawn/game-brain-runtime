// Just Another Classifier Game Brain: the match runner, training logs and replays (port of sim.py).
#include "JacCore/JacCore.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace jacgb
{

std::string TeamName(int I)
{
	return "seat" + std::to_string(I);
}

static std::string Fixed6(double V)
{
	char Buf[64];
	std::snprintf(Buf, sizeof(Buf), "%.6f", V);
	return Buf;
}

// "key=value,..." over sorted keys, values as %.6f (the reference's _pairs)
static std::string Pairs(const Value& D)
{
	if (!D.IsObject())
	{
		return std::string();
	}
	StringList Keys = D.Keys();
	std::sort(Keys.begin(), Keys.end());
	StringList Items;
	for (const std::string& K : Keys)
	{
		Items.push_back(K + "=" + Fixed6(D[K].Num()));
	}
	return JoinStrings(Items, ",");
}

static std::string ProfileSig(const Value& P)
{
	if (!P.Truthy())
	{
		return "none";
	}
	return PyStr(P.Get("id", Value(""))) + "/" + Pairs(P["traits"]) + "/" + Pairs(P["prefer"]) + "/" + Pairs(P["avoid"]) + "/" +
		Pairs(P["timing"]) + "/" + PyStr(P.Get("memory_mode", Value("auto")));
}

static std::string ModelSig(const Model& M)
{
	double Total = 0.0;
	for (const std::string& O : M.Ids)
	{
		for (double W : M.Weights.at(O))
		{
			Total += W;
		}
	}
	return std::to_string(M.Ids.size()) + "x" + std::to_string(M.Features.size()) + ":" + Fixed6(Total);
}

// A portable label of everything that shapes this agent's play, used for default match ids.
std::string Agent::Label() const
{
	if (Kind == "brain")
	{
		std::string Fb = Fallback.Truthy() ? PyStr(Fallback) : std::string("-");
		return "b:" + Difficulty + ":" + std::to_string(Seed) + ":" + Fb + ":" + ProfileSig(Profile) + ":" + (M ? ModelSig(*M) : std::string("none"));
	}
	if (Kind == "fixed")
	{
		return "f:" + Option;
	}
	if (Kind == "random")
	{
		return "r:" + std::to_string(Seed);
	}
	return "e:" + std::to_string(Seed) + ":" + Fixed6(Switch) + ":" + std::to_string(Every);
}

Value Agent::Describe() const
{
	Value O = Value::MakeObject();
	O.Set("kind", Value(Kind));
	if (Kind == "brain")
	{
		O.Set("difficulty", Value(Difficulty));
		O.Set("seed", Value(Seed));
		O.Set("profile", Profile);
		O.Set("model", Value(M ? ModelSig(*M) : std::string("none")));
		if (!Fallback.IsNull())
		{
			O.Set("fallback", Fallback);
		}
	}
	else if (Kind == "fixed")
	{
		O.Set("option", Value(Option));
	}
	else if (Kind == "random")
	{
		O.Set("seed", Value(Seed));
	}
	else
	{
		O.Set("seed", Value(Seed));
		O.Set("switch", Value(Switch));
		O.Set("every", Value(Every));
	}
	return O;
}

Agent Agent::FromJson(const Value& A, std::shared_ptr<const Model> DefaultModel, const Value& DefaultTags)
{
	Agent Out;
	if (A.IsObject() && !A.Has("kind"))
	{
		// the app's short forms: {"fixed": "rush"}, {"random": 3}, {"explorer": 7, "switch": 0.25, "every": 3}
		if (A.Has("fixed"))
		{
			Out.Kind = "fixed";
			Out.Option = A["fixed"].Str();
			return Out;
		}
		if (A.Has("random"))
		{
			Out.Kind = "random";
			Out.Seed = static_cast<long long>(A["random"].Num());
			return Out;
		}
		if (A.Has("explorer"))
		{
			Out.Kind = "explorer";
			Out.Seed = static_cast<long long>(A["explorer"].Num());
			Out.Switch = A.Get("switch", Value(0.25)).Num();
			Out.Every = static_cast<long long>(A.Get("every", Value(1)).Num());
			return Out;
		}
	}
	if (!A.IsObject() || !A["kind"].IsString())
	{
		throw Error("an agent needs a kind: brain, fixed, random or explorer");
	}
	Out.Kind = A["kind"].Str();
	if (Out.Kind == "brain")
	{
		Out.M = DefaultModel;
		if (A["model"].IsObject())
		{
			Out.M = Model::Load(A["model"]);
		}
		if (!Out.M)
		{
			throw Error("a brain agent needs a model");
		}
		Out.Profile = A["profile"];
		if (Out.Profile.IsString())
		{
			Out.Profile = Personality::Resolve(Out.Profile.Str());
		}
		Out.Difficulty = A.Get("difficulty", Value("normal")).Str();
		Out.Seed = static_cast<long long>(A.Get("seed", Value(1)).Num());
		Out.Tags = A.Has("tags") ? A["tags"] : (DefaultTags.IsNull() ? Out.M->Tags : DefaultTags);
		Out.Fallback = A["fallback"];
	}
	else if (Out.Kind == "fixed")
	{
		Out.Option = A["option"].Str();
	}
	else if (Out.Kind == "random")
	{
		Out.Seed = static_cast<long long>(A["seed"].Num());
	}
	else if (Out.Kind == "explorer")
	{
		Out.Seed = static_cast<long long>(A["seed"].Num());
		Out.Switch = A.Get("switch", Value(0.25)).Num();
		Out.Every = static_cast<long long>(A.Get("every", Value(1)).Num());
	}
	else
	{
		throw Error("unknown agent kind " + Out.Kind + ": use brain, fixed, random or explorer");
	}
	return Out;
}

std::string DefaultMatchId(const std::string& GameId, long long Seed, const std::vector<std::vector<Agent>>& Seats)
{
	StringList Labels;
	for (const auto& SideAgents : Seats)
	{
		for (const Agent& A : SideAgents)
		{
			Labels.push_back(A.Label());
		}
	}
	return GameId + "-s" + std::to_string(Seed) + "-" + std::to_string(SlotSeed(Seed, JoinStrings(Labels, "|")));
}

namespace
{
struct Runner
{
	std::string Kind;
	std::unique_ptr<Brain> B;
	std::string Option;
	std::unique_ptr<Rng> R;
	double Switch = 0.25;
	long long Every = 1;
	bool HasCur = false;
	std::string Cur;
};

struct PendingRow
{
	size_t Slot;
	int I;
	int K;
	Value Row;
};
} // namespace

Value Play(const Starter& Game, long long Seed, const std::vector<std::vector<Agent>>& Seats, const PlayOptions& Options)
{
	const Value& Spec = Game.Spec;
	const int NSides = Game.Sides;
	const int Aps = Game.AgentsPerSide;
	const StringList& Ids = Game.OptionIds;
	StringList Exclusive;
	for (const std::string& O : Ids)
	{
		if (Spec["options"][O]["exclusive"].Truthy())
		{
			Exclusive.push_back(O);
		}
	}
	if (static_cast<int>(Seats.size()) != NSides)
	{
		throw Error("the match needs " + std::to_string(NSides) + " sides of agents");
	}
	std::vector<std::vector<Runner>> Runners(static_cast<size_t>(NSides));
	for (int I = 0; I < NSides; ++I)
	{
		if (static_cast<int>(Seats[static_cast<size_t>(I)].size()) != Aps)
		{
			throw Error("side " + std::to_string(I) + " needs " + std::to_string(Aps) + " agents");
		}
		for (int K = 0; K < Aps; ++K)
		{
			const Agent& A = Seats[static_cast<size_t>(I)][static_cast<size_t>(K)];
			Runner Rn;
			Rn.Kind = A.Kind;
			if (A.Kind == "brain")
			{
				for (const std::string& O : A.M->Ids)
				{
					if (!Contains(Ids, O))
					{
						throw Error("seat " + std::to_string(I) + ":" + std::to_string(K) + ": the model's option " + O + " is not an option of " + Game.Id);
					}
				}
				BrainConfig Cfg;
				Cfg.Difficulty = A.Difficulty;
				Cfg.Seed = A.Seed;
				Cfg.Profile = A.Profile;
				Cfg.Tags = A.Tags;
				Cfg.Fallback = A.Fallback;
				Cfg.Trace = Options.Record;
				Rn.B = std::make_unique<Brain>(A.M, Cfg);
			}
			else if (A.Kind == "fixed")
			{
				Rn.Option = A.Option;
			}
			else if (A.Kind == "random")
			{
				Rn.R = std::make_unique<Rng>(A.Seed);
			}
			else
			{
				Rn.Kind = "explorer";
				Rn.R = std::make_unique<Rng>(A.Seed);
				Rn.Switch = A.Switch;
				Rn.Every = std::max(1LL, A.Every);
			}
			Runners[static_cast<size_t>(I)].push_back(std::move(Rn));
		}
	}
	auto Gp = std::make_shared<Starter>(Game);
	StarterMatch M(Gp, Seed);
	const size_t NSlots = static_cast<size_t>(NSides * Aps);
	Value Ticks = Value::MakeArray();
	Value Decisions = Value::MakeArray();
	std::vector<std::vector<Value>> Rows(NSlots);
	std::vector<long long> Switches(NSlots, 0), Reversals(NSlots, 0), Turns(NSlots, 0), Fizzled(NSlots, 0);
	std::vector<std::map<std::string, long long>> Usage(NSlots);
	std::vector<StringList> History(NSlots);
	const bool TeamFeatures = Spec["team_features"].Truthy() && Aps > 1;
	std::vector<std::string> Last(NSlots);  // "" when none
	long long N = 0;
	while (true)
	{
		if (N >= Options.MaxTicks)
		{
			throw Error("the match passed " + std::to_string(Options.MaxTicks) + " ticks");
		}
		std::vector<PendingRow> Pending;
		std::vector<int> Act = M.Acting();
		Choices Ch;
		Value Inputs = Value::MakeObject();
		for (int I : Act)
		{
			Value SideFeats = M.Observe(I);
			StringList Taken;
			std::vector<std::string> NowRoles(static_cast<size_t>(Aps));
			for (int K = 0; K < Aps; ++K)
			{
				StringList Allowed = M.Allowed(I, K, Taken);
				size_t Slot = static_cast<size_t>(I * Aps + K);
				Value Feats = SideFeats;
				if (TeamFeatures)
				{
					for (const std::string& O : Ids)
					{
						long long C = 0;
						for (int J = 0; J < Aps; ++J)
						{
							if (J == K)
							{
								continue;
							}
							const std::string& Role = J < K ? NowRoles[static_cast<size_t>(J)] : Last[static_cast<size_t>(I * Aps + J)];
							if (!Role.empty() && Role == O)
							{
								++C;
							}
						}
						Feats.Set("mate_" + O, Value(static_cast<double>(C)));
					}
				}
				std::string SeatKey = std::to_string(I) + ":" + std::to_string(K);
				if (Options.Record)
				{
					Value In = Value::MakeObject();
					In.Set("features", Feats);
					In.Set("allowed", Value::StringList(Allowed));
					Inputs.Set(SeatKey, In);
				}
				Runner& Rn = Runners[static_cast<size_t>(I)][static_cast<size_t>(K)];
				std::string Pick;
				if (Rn.Kind == "brain")
				{
					Brain& B = *Rn.B;
					double Now = M.T;
					Value Rec = !B.HasCurrent ? B.Open(Feats, Now, &Allowed) : B.Think(Feats, Now, &Allowed, true);
					if (Options.Record && !Rec.IsNull())
					{
						StringList Unscored;
						for (const std::string& O : Allowed)
						{
							if (!Contains(B.Ids, O))
							{
								Unscored.push_back(O);
							}
						}
						Value D = Value::MakeObject();
						D.Set("tick", Value(N));
						D.Set("t", Value(Now));
						D.Set("seat", Value(SeatKey));
						D.Set("receipt", Rec);
						D.Set("check", B.LastCheck);
						D.Set("features", Feats);
						D.Set("allowed", Value::StringList(Allowed));
						D.Set("unscored", Value::StringList(Unscored));
						Decisions.Push(D);
					}
					if (B.HasCurrent && Contains(Allowed, B.Current))
					{
						Pick = B.Current;
					}
				}
				else if (Rn.Kind == "fixed")
				{
					if (Contains(Allowed, Rn.Option))
					{
						Pick = Rn.Option;
					}
				}
				else if (Rn.Kind == "random")
				{
					if (!Allowed.empty())
					{
						Pick = Allowed[Rn.R->Randi(Allowed.size())];
					}
				}
				else
				{
					if (!Allowed.empty())
					{
						bool KeepIt = Rn.HasCur && Contains(Allowed, Rn.Cur);
						if (!KeepIt || (N % Rn.Every == 0 && Rn.R->Randf() < Rn.Switch))
						{
							Rn.Cur = Allowed[Rn.R->Randi(Allowed.size())];
							Rn.HasCur = true;
						}
						Pick = Rn.Cur;
					}
				}
				if (!Pick.empty())
				{
					StringList& H = History[Slot];
					if (H.empty() || H.back() != Pick)
					{
						if (!H.empty())
						{
							Switches[Slot] += 1;
							if (H.size() >= 2 && H[H.size() - 2] == Pick)
							{
								Reversals[Slot] += 1;
							}
						}
						H.push_back(Pick);
					}
					Usage[Slot][Pick] += 1;
					NowRoles[static_cast<size_t>(K)] = Pick;
					if (Contains(Exclusive, Pick))
					{
						Taken.push_back(Pick);
					}
					Ch[Seat(I, K)] = Pick;
				}
				if (Options.LogEvery > 0 && Turns[Slot] % Options.LogEvery == 0 && !Pick.empty())
				{
					Value X = Feats;
					X.Set("bias", Value(1.0));
					Value Row = Value::MakeObject();
					Row.Set("t", Value(M.T));
					Row.Set("option", Value(Pick));
					Row.Set("x", X);
					Row.Set("actor", Value(K));
					Pending.push_back({Slot, I, K, Row});
				}
				Turns[Slot] += 1;
			}
			for (int K = 0; K < Aps; ++K)
			{
				auto It = Ch.find(Seat(I, K));
				Last[static_cast<size_t>(I * Aps + K)] = It == Ch.end() ? std::string() : It->second;
			}
		}
		double TChoice = M.T;
		size_t LogBefore = M.Log.size();
		bool Done = M.Step(Ch);
		StringList Fizz;
		for (size_t L = LogBefore; L < M.Log.size(); ++L)
		{
			if (M.Log[L].Has("fizzled"))
			{
				Fizz.push_back(M.Log[L]["fizzled"].Str());
			}
		}
		for (PendingRow& P : Pending)
		{
			if (!Contains(Fizz, std::to_string(P.I) + ":" + std::to_string(P.K)))
			{
				Rows[P.Slot].push_back(P.Row);
			}
		}
		for (const std::string& F : Fizz)
		{
			size_t Colon = F.find(':');
			int A = std::stoi(F.substr(0, Colon));
			int B = std::stoi(F.substr(Colon + 1));
			Fizzled[static_cast<size_t>(A * Aps + B)] += 1;
		}
		if (Options.Record)
		{
			Value Tk = Value::MakeObject();
			Tk.Set("tick", Value(N));
			Tk.Set("t", Value(TChoice));
			Tk.Set("inputs", Inputs);
			Value ChV = Value::MakeObject();
			for (const auto& Kv : Ch)
			{
				ChV.Set(std::to_string(Kv.first.first) + ":" + std::to_string(Kv.first.second), Value(Kv.second));
			}
			Tk.Set("choices", ChV);
			Tk.Set("fizzled", Value::StringList(Fizz));
			Value States = Value::MakeArray();
			for (int I = 0; I < NSides; ++I)
			{
				States.Push(M.SideState(I));
			}
			Tk.Set("state", States);
			Tk.Set("shared", M.SharedState());
			Ticks.Push(Tk);
		}
		N += 1;
		if (Done)
		{
			break;
		}
	}
	Value Result = M.Result();
	Value Agents = Value::MakeArray();
	for (int I = 0; I < NSides; ++I)
	{
		for (int K = 0; K < Aps; ++K)
		{
			size_t Slot = static_cast<size_t>(I * Aps + K);
			Value A = Value::MakeObject();
			A.Set("seat", Value(std::to_string(I) + ":" + std::to_string(K)));
			A.Set("switches", Value(Switches[Slot]));
			A.Set("reversals", Value(Reversals[Slot]));
			Value U = Value::MakeObject();
			long long Total = 0;
			for (const auto& Kv : Usage[Slot])
			{
				U.Set(Kv.first, Value(Kv.second));
				Total += Kv.second;
			}
			A.Set("usage", U);
			A.Set("ticks_with_choice", Value(Total));
			A.Set("fizzled", Value(Fizzled[Slot]));
			Agents.Push(A);
		}
	}
	Value Out = Value::MakeObject();
	Out.Set("format", Value(ReplayFormat));
	Value GameV = Value::MakeObject();
	GameV.Set("id", Value(Game.Id));
	GameV.Set("name", Value(Game.Name));
	Out.Set("game", GameV);
	Out.Set("seed", Value(Seed));
	Out.Set("sides", Value(NSides));
	Out.Set("agents_per_side", Value(Aps));
	Out.Set("ticks_played", Value(N));
	Out.Set("result", Result);
	Out.Set("agents", Agents);
	Value LogV = Value::MakeArray();
	for (const Value& L : M.Log)
	{
		LogV.Push(L);
	}
	Out.Set("log", LogV);
	if (Options.Record)
	{
		Out.Set("ticks", Ticks);
		Out.Set("decisions", Decisions);
	}
	if (Options.LogEvery > 0)
	{
		Value Sides = Value::MakeArray();
		for (int I = 0; I < NSides; ++I)
		{
			std::vector<Value> TeamRows;
			StringList FixedOpts;
			for (int K = 0; K < Aps; ++K)
			{
				const Runner& Rn = Runners[static_cast<size_t>(I)][static_cast<size_t>(K)];
				if (Rn.Kind == "fixed")
				{
					FixedOpts.push_back(Rn.Option);
				}
				else
				{
					const std::vector<Value>& R = Rows[static_cast<size_t>(I * Aps + K)];
					TeamRows.insert(TeamRows.end(), R.begin(), R.end());
				}
			}
			std::stable_sort(TeamRows.begin(), TeamRows.end(), [](const Value& A, const Value& B) {
				double Ta = A["t"].Num(), Tb = B["t"].Num();
				if (Ta != Tb)
				{
					return Ta < Tb;
				}
				return A["actor"].Num() < B["actor"].Num();
			});
			Value RowsV = Value::MakeArray();
			for (Value& R : TeamRows)
			{
				if (Aps == 1)
				{
					R.Erase("actor");
				}
				RowsV.Push(R);
			}
			Value S = Value::MakeObject();
			S.Set("team", Value(TeamName(I)));
			S.Set("rows", RowsV);
			if (static_cast<int>(FixedOpts.size()) == Aps)
			{
				S.Set("learn", Value(false));
				StringList Distinct = FixedOpts;
				std::sort(Distinct.begin(), Distinct.end());
				if (std::unique(Distinct.begin(), Distinct.end()) - Distinct.begin() == 1)
				{
					S.Set("fixed", Value(FixedOpts[0]));
				}
				else
				{
					// different fixed options: no single fixed plan to report
					StringList Sorted = FixedOpts;
					std::sort(Sorted.begin(), Sorted.end());
					S.Set("fixed_team", Value::StringList(Sorted));
				}
			}
			Sides.Push(S);
		}
		Value Tr = Value::MakeObject();
		Tr.Set("match", Value(Options.MatchId.empty() ? DefaultMatchId(Game.Id, Seed, Seats) : Options.MatchId));
		Tr.Set("winner", M.Winner >= 0 ? Value(TeamName(M.Winner)) : Value());
		Tr.Set("length", Value(std::max(M.T, Game.Tick)));
		Tr.Set("sides", Sides);
		Value Tags = Value::MakeObject();
		Tags.Set("pair", Value(Options.Pair.empty() ? Game.Id + "-s" + std::to_string(Seed) : Options.Pair));
		Tr.Set("tags", Tags);
		Out.Set("training", Tr);
	}
	return Out;
}

// -- logs -------------------------------------------------------------------------------------------------------

MatchLog::MatchLog(std::string MatchId, const StringList& Teams) : Id(std::move(MatchId))
{
	for (const std::string& T : Teams)
	{
		TeamList.push_back(T);
		Rows[T] = {};
	}
	MatchTags = Value::MakeObject();
	Labels = Value::MakeObject();
}

static bool ValidLogOption(const std::string& O)
{
	if (O.empty())
	{
		return false;
	}
	for (char C : O)
	{
		if (!((C >= 'A' && C <= 'Z') || (C >= 'a' && C <= 'z') || (C >= '0' && C <= '9') || C == '_'))
		{
			return false;
		}
	}
	return true;
}

bool MatchLog::Row(const std::string& TeamId, double T, const std::string& Option, const Value& Features, std::string* Why)
{
	auto Fail = [Why](const std::string& W) {
		if (Why)
		{
			*Why = W;
		}
		return false;
	};
	auto It = Rows.find(TeamId);
	if (It == Rows.end())
	{
		return Fail("unknown team " + TeamId);
	}
	if (!ValidLogOption(Option))
	{
		return Fail("option " + Option + ": use letters, digits and _");
	}
	if (!std::isfinite(T) || T < 0.0 || (!It->second.empty() && T < It->second.back()["t"].Num()))
	{
		return Fail("row time must be a number of seconds, not before the side's last row");
	}
	if (!Features.IsObject())
	{
		return Fail("features must be an object of numbers");
	}
	Value X = Value::MakeObject();
	for (size_t I = 0; I < Features.Keys().size(); ++I)
	{
		if (!Features.At(I).IsFinite())
		{
			return Fail("feature " + Features.Keys()[I] + " is not a finite number");
		}
		X.Set(Features.Keys()[I], Value(Features.At(I).Num()));
	}
	Value R = Value::MakeObject();
	R.Set("t", Value(T));
	R.Set("option", Value(Option));
	R.Set("x", X);
	It->second.push_back(R);
	return true;
}

std::string MatchLog::TagText(const Value& V)
{
	if (V.IsString())
	{
		return V.Str().find_first_not_of(" \t\r\n") == std::string::npos ? std::string() : V.Str();
	}
	if (V.IsFinite() && V.Num() == std::floor(V.Num()) && std::fabs(V.Num()) < 1e15)
	{
		return std::to_string(static_cast<long long>(V.Num()));
	}
	return std::string();
}

bool MatchLog::SetTags(const std::string& TeamId, const Value& Tags, std::string* Why)
{
	if (!Rows.count(TeamId))
	{
		if (Why)
		{
			*Why = "unknown team " + TeamId;
		}
		return false;
	}
	Value Clean = Value::MakeObject();
	for (size_t I = 0; I < Tags.Keys().size(); ++I)
	{
		std::string V = TagText(Tags.At(I));
		if (V.empty())
		{
			if (Why)
			{
				*Why = "tag " + Tags.Keys()[I] + " needs a non-empty text or number value";
			}
			return false;
		}
		Clean.Set(Tags.Keys()[I], Value(V));
	}
	SideTags[TeamId] = Clean;
	return true;
}

void MatchLog::SetMatchTag(const std::string& Key, const Value& V)
{
	std::string S = TagText(V);
	if (!S.empty())
	{
		MatchTags.Set(Key, Value(S));
	}
}

void MatchLog::SetFixed(const std::string& TeamId, const std::string& Option)
{
	Fixed[TeamId] = Option;
}

std::string MatchLog::Problem(const Value& Winner, double Length) const
{
	if (!Winner.IsNull() && !(Winner.IsString() && Winner.Str().empty()))
	{
		std::string W = PyStr(Winner);
		if (!Contains(TeamList, W))
		{
			return "winner " + W + " is not one of the teams";
		}
	}
	double LastT = 0.0;
	for (const std::string& T : TeamList)
	{
		const std::vector<Value>& R = Rows.at(T);
		if (!R.empty())
		{
			LastT = std::max(LastT, R.back()["t"].Num());
		}
	}
	if (!std::isfinite(Length) || Length <= 0.0 || Length < LastT)
	{
		return "length must be a positive number of seconds, at least the last row's time";
	}
	return std::string();
}

std::string MatchLog::Finish(const Value& Winner, double Length, std::string* Why) const
{
	std::string P = Problem(Winner, Length);
	if (!P.empty())
	{
		if (Why)
		{
			*Why = P;
		}
		return std::string();
	}
	Value Sides = Value::MakeArray();
	for (const std::string& T : TeamList)
	{
		Value S = Value::MakeObject();
		S.Set("team", Value(T));
		Value R = Value::MakeArray();
		for (const Value& Row : Rows.at(T))
		{
			R.Push(Row);
		}
		S.Set("rows", R);
		auto F = Fixed.find(T);
		if (F != Fixed.end())
		{
			S.Set("fixed", Value(F->second));
			S.Set("learn", Value(false));
		}
		auto Tg = SideTags.find(T);
		if (Tg != SideTags.end())
		{
			S.Set("tags", Tg->second);
		}
		Sides.Push(S);
	}
	Value Rec = Value::MakeObject();
	Rec.Set("match", Value(Id));
	Rec.Set("winner", (Winner.IsNull() || (Winner.IsString() && Winner.Str().empty())) ? Value() : Value(PyStr(Winner)));
	Rec.Set("length", Value(Length));
	Rec.Set("sides", Sides);
	if (Labels.Size() > 0)
	{
		Rec.Set("labels", Labels);
	}
	if (MatchTags.Size() > 0)
	{
		Rec.Set("tags", MatchTags);
	}
	return Rec.Dump();
}

bool MatchLog::AppendTo(const std::string& Path, const Value& Winner, double Length, std::string* Why) const
{
	std::string Line = Finish(Winner, Length, Why);
	if (Line.empty())
	{
		return false;
	}
	if (!WriteTextFile(Path, Line + "\n", true))
	{
		if (Why)
		{
			*Why = "cannot write " + Path;
		}
		return false;
	}
	return true;
}

bool AppendTrainingRecord(const std::string& Path, const Value& Record, std::string* Why)
{
	const Value& Tr = Record.Has("training") ? Record["training"] : Record;
	if (!Tr.IsObject() || !Tr["sides"].IsArray())
	{
		if (Why)
		{
			*Why = "the record has no training log (play with a log interval above 0)";
		}
		return false;
	}
	if (!WriteTextFile(Path, Tr.Dump() + "\n", true))
	{
		if (Why)
		{
			*Why = "cannot write " + Path;
		}
		return false;
	}
	return true;
}

// The app's replay recipe ({"game": {"starter", "digest"}, "seed", "seats"}) for a match of a built-in starter whose
// seats the app can describe (fixed, random, or a bot with the starter's sample model and a preset or no personality).
// Null when the match cannot be replayed by the app (a custom game or model, an explorer, an edited personality).
static Value AppRecipe(const Value& Record, const Value& SeatsV)
{
	const Value& GameV = Record["game"];
	std::string SpecText, ModelText;
	if (!GameV["id"].IsString() || !BuiltinStarterText(GameV["id"].Str(), SpecText) || !BuiltinModelText(GameV["id"].Str(), ModelText))
	{
		return Value();
	}
	Value Spec = ParseJson(SpecText);
	if (!(GameV["name"].IsString() && Spec["name"].IsString() && GameV["name"].Str() == Spec["name"].Str()))
	{
		return Value();
	}
	Value Env = ParseJson(ModelText);
	const std::string SampleSig = ModelSig(*Model::Load(Env));
	Value Seats = Value::MakeArray();
	for (const Value& SideV : SeatsV.Elements())
	{
		Value Row = Value::MakeArray();
		for (const Value& A : SideV.Elements())
		{
			const std::string Kind = A["kind"].IsString() ? A["kind"].Str() : std::string();
			Value Out = Value::MakeObject();
			if (Kind == "fixed")
			{
				Out.Set("fixed", A["option"]);
			}
			else if (Kind == "random")
			{
				Out.Set("random", A["seed"]);
			}
			else if (Kind == "brain" && A["model"].IsString() && A["model"].Str() == SampleSig)
			{
				const Value& P = A["profile"];
				if (P.IsObject())
				{
					const Value& Id = P["id"];
					if (!Id.IsString() || !Contains(Personality::PresetIds(), Id.Str()) || !JsonEquals(P, Personality::Preset(Id.Str())))
					{
						return Value();
					}
					Out.Set("profile", Id);
				}
				else if (!P.IsNull())
				{
					return Value();
				}
				Out.Set("difficulty", A["difficulty"]);
				Out.Set("seed", A["seed"]);
				if (A["fallback"].IsString())
				{
					Out.Set("fallback", A["fallback"]);
				}
			}
			else
			{
				return Value();
			}
			Row.Push(Out);
		}
		Seats.Push(Row);
	}
	Value G = Value::MakeObject();
	G.Set("starter", GameV["id"]);
	G.Set("digest", Env["provenance"]["digest"]);
	Value Run = Value::MakeObject();
	Run.Set("game", G);
	Run.Set("seed", Record["seed"]);
	Run.Set("seats", Seats);
	return Run;
}

bool WriteReplay(const std::string& Path, const Value& Record, const std::vector<std::vector<Agent>>* Seats, std::string* Why)
{
	if (!(Record["format"].IsString() && Record["format"].Str() == ReplayFormat))
	{
		if (Why)
		{
			*Why = std::string("not a ") + ReplayFormat + " record";
		}
		return false;
	}
	Value Out = Record;
	if (Seats)
	{
		Value S = Value::MakeArray();
		for (const auto& SideAgents : *Seats)
		{
			Value Row = Value::MakeArray();
			for (const Agent& A : SideAgents)
			{
				Row.Push(A.Describe());
			}
			S.Push(Row);
		}
		Out.Set("seats", S);
	}
	if (Out["seats"].IsArray() && !Out.Has("run"))
	{
		Value Run = AppRecipe(Out, Out["seats"]);
		if (!Run.IsNull())
		{
			// lets Just Another Classifier replay, compare and resimulate the match
			Out.Find("game")->Set("digest", Run["game"]["digest"]);
			// each recorded agent names the same agent as the recipe, so the app can confirm the recipe
			Value* Agents = Out.Find("agents");
			const int Aps = Out["agents_per_side"].IsNumber() ? static_cast<int>(Out["agents_per_side"].Num()) : 1;
			if (Agents && Agents->IsArray() && Run["seats"].IsArray())
			{
				for (size_t I = 0; I < Run["seats"].Size(); ++I)
				{
					for (size_t K = 0; K < Run["seats"].At(I).Size(); ++K)
					{
						const size_t Index = I * Aps + K;
						if (Index < Agents->Size() && Agents->At(Index).IsObject())
						{
							Agents->At(Index).Set("agent", Run["seats"].At(I).At(K));
						}
					}
				}
			}
			Out.Set("run", Run);
		}
	}
	Out.Set("runtime", Value(std::string("unreal ") + RuntimeVersion));
	if (!WriteTextFile(Path, Out.Dump() + "\n"))
	{
		if (Why)
		{
			*Why = "cannot write " + Path;
		}
		return false;
	}
	return true;
}

bool CheckReplay(const Value& Replay, const Starter& Game, std::shared_ptr<const Model> M, const Value& Tags, std::string* Why)
{
	auto Fail = [Why](const std::string& W) {
		if (Why)
		{
			*Why = W;
		}
		return false;
	};
	if (!(Replay["format"].IsString() && Replay["format"].Str() == ReplayFormat))
	{
		return Fail(std::string("not a ") + ReplayFormat + " file");
	}
	if (!Replay["seats"].IsArray())
	{
		return Fail("the replay has no seats to play again");
	}
	if (!(Replay["game"]["id"].IsString() && Replay["game"]["id"].Str() == Game.Id))
	{
		return Fail("the replay is of another game");
	}
	std::vector<std::vector<Agent>> Seats;
	for (const Value& SideV : Replay["seats"].Elements())
	{
		std::vector<Agent> Row;
		for (const Value& A : SideV.Elements())
		{
			Row.push_back(Agent::FromJson(A, M, Tags));
		}
		Seats.push_back(Row);
	}
	PlayOptions O;
	O.Record = Replay.Has("ticks");
	O.LogEvery = 0;
	Value Again = Play(Game, static_cast<long long>(Replay["seed"].Num()), Seats, O);
	// WriteReplay names each recorded agent (its "agent" field) for the app; a fresh play has no such field, so the
	// agents are compared without it
	auto WithoutIdentity = [](const Value& Agents)
	{
		Value Out = Agents;
		if (Out.IsArray())
		{
			for (Value& A : Out.Elements())
			{
				if (A.IsObject())
				{
					A.Erase("agent");
				}
			}
		}
		return Out;
	};
	for (const char* K : {"ticks_played", "result", "agents", "log", "ticks", "decisions"})
	{
		const bool Same = std::string(K) == "agents" ? JsonEquals(WithoutIdentity(Again[K]), WithoutIdentity(Replay[K])) : JsonEquals(Again[K], Replay[K]);
		if (Replay.Has(K) && !Same)
		{
			return Fail(std::string("the replay differs at ") + K);
		}
	}
	return true;
}

} // namespace jacgb
