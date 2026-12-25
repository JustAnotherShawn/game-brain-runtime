// Just Another Classifier Game Brain: jac-game-adapter/1, the game side (a starter played for a tournament).
//
//   app  -> {"type":"hello","protocol":"jac-game-adapter/1"}
//   game -> {"type":"game","id":...,"name":...,"sides":2,"agents_per_side":1,"options":[...],"features":[...],"tick":1,"length":36}
//   app  -> {"type":"start","seed":7}
//   game -> {"type":"observe","t":0,"acting":[0,1],"seats":{"0:0":{"features":{...},"allowed":[...]}, ...}}
//   app  -> {"type":"act","choices":{"0:0":"push","1:0":"cruise"}}
//   ...   observe and act repeat ...
//   game -> {"type":"end","t":36,"winner":0,"scores":[...],"log":[...]}
#include "JacCore/JacCore.h"

namespace jacgb
{

static bool ReadMessage(const std::function<bool(std::string&)>& ReadLine, Value& Out, std::string& Why)
{
	std::string Line;
	while (true)
	{
		if (!ReadLine(Line))
		{
			Why = "the input closed";
			return false;
		}
		size_t A = Line.find_first_not_of(" \t\r\n");
		if (A != std::string::npos)
		{
			break;
		}
	}
	try
	{
		Out = ParseJson(Line);
	}
	catch (const std::exception& E)
	{
		Why = std::string("a line that is not JSON: ") + E.what();
		return false;
	}
	if (!Out.IsObject() || !Out["type"].IsString())
	{
		Why = "a message without a type";
		return false;
	}
	return true;
}

int RunAdapter(const Starter& Game, const std::function<bool(std::string&)>& ReadLine,
	const std::function<void(const std::string&)>& WriteLine, std::string* Why)
{
	std::string W;
	auto Fail = [&](const std::string& Msg) {
		if (Why)
		{
			*Why = Msg;
		}
		return 2;
	};
	Value Msg;
	if (!ReadMessage(ReadLine, Msg, W))
	{
		return Fail(W);
	}
	if (Msg["type"].Str() != "hello" || !(Msg["protocol"].IsString() && Msg["protocol"].Str() == AdapterProtocol))
	{
		return Fail(std::string("expected hello with protocol ") + AdapterProtocol);
	}
	Value G = Value::MakeObject();
	G.Set("type", Value("game"));
	G.Set("id", Value(Game.Id));
	G.Set("name", Value(Game.Name.empty() ? Game.Id : Game.Name));
	G.Set("sides", Value(Game.Sides));
	G.Set("agents_per_side", Value(Game.AgentsPerSide));
	G.Set("options", Value::StringList(Game.OptionIds));
	G.Set("features", Value::StringList(Game.FeatureNames));
	G.Set("tick", Value(Game.Tick));
	G.Set("length", Value(Game.Length));
	// teammate rules the app applies inside a tick: options one agent per side may hold, and mate_<option> features
	Value Ex = Value::MakeArray();
	for (const std::string& Oid : Game.OptionIds)
	{
		if (Game.Spec["options"][Oid]["exclusive"].Truthy())
		{
			Ex.Push(Value(Oid));
		}
	}
	G.Set("exclusive", Ex);
	G.Set("team_features", Value(Game.Spec["team_features"].Truthy() && Game.AgentsPerSide > 1));
	WriteLine(G.Dump());
	if (!ReadMessage(ReadLine, Msg, W))
	{
		return Fail(W);
	}
	if (Msg["type"].Str() != "start")
	{
		return Fail("expected start");
	}
	long long Seed = static_cast<long long>(Msg.Get("seed", Value(1)).Num());
	StarterMatch M(std::make_shared<Starter>(Game), Seed);
	while (!M.Over)
	{
		Value Ob = Value::MakeObject();
		Ob.Set("type", Value("observe"));
		Ob.Set("t", Value(M.T));
		Value ActV = Value::MakeArray();
		Value Seats = Value::MakeObject();
		for (int I : M.Acting())
		{
			ActV.Push(Value(I));
			Value Feats = M.Observe(I);
			for (int K = 0; K < M.Aps; ++K)
			{
				Value S = Value::MakeObject();
				S.Set("features", Feats);
				S.Set("allowed", Value::StringList(M.Allowed(I, K, {})));
				Seats.Set(std::to_string(I) + ":" + std::to_string(K), S);
			}
		}
		Ob.Set("acting", ActV);
		Ob.Set("seats", Seats);
		WriteLine(Ob.Dump());
		if (!ReadMessage(ReadLine, Msg, W))
		{
			return Fail(W);
		}
		if (Msg["type"].Str() != "act")
		{
			return Fail("expected act, got " + Msg["type"].Str());
		}
		Choices Ch;
		const Value& C = Msg["choices"];
		for (size_t I = 0; C.IsObject() && I < C.Keys().size(); ++I)
		{
			const std::string& Key = C.Keys()[I];
			size_t Colon = Key.find(':');
			if (Colon == std::string::npos || !C.At(I).IsString())
			{
				continue;
			}
			try
			{
				int Si = std::stoi(Key.substr(0, Colon));
				int Ai = std::stoi(Key.substr(Colon + 1));
				if (Si >= 0 && Si < M.N && Ai >= 0 && Ai < M.Aps)
				{
					Ch[Seat(Si, Ai)] = C.At(I).Str();
				}
			}
			catch (const std::exception&)
			{
				continue;
			}
		}
		M.Step(Ch);
	}
	Value R = M.Result();
	Value End = Value::MakeObject();
	End.Set("type", Value("end"));
	End.Set("t", Value(M.T));
	End.Set("winner", R["winner"]);
	End.Set("scores", R["scores"]);
	Value LogV = Value::MakeArray();
	for (const Value& L : M.Log)
	{
		LogV.Push(L);
	}
	End.Set("log", LogV);
	WriteLine(End.Dump());
	return 0;
}

} // namespace jacgb
