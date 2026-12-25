"""Coin duel: an example game adapter (jac-game-adapter/1) for Just Another Classifier.

Two players race to the most points in 30 turns. Each turn each player picks bold (2 points, 40% of the time) or
safe (1 point, 70% of the time). A player more than 4 points behind may also gamble (4 points, 20%). The game
owns its rules and its random numbers; Just Another Classifier only sends choices.

Approve it when starting the server or a command, for example:
    jac mcp --games-dir DIR --games-runner coin-duel=C:\\path\\coin_duel.cmd
Then use {"runner": "coin-duel"} as a game in match.play or an arena job. MIT licensed.
"""
import json
import random
import sys

GAME = {"type": "game", "id": "coin-duel", "name": "Coin duel", "sides": 2, "agents_per_side": 1,
        "options": ["bold", "gamble", "safe"], "features": ["lead", "time", "behind"], "tick": 1, "length": 30}


def send(v):
    sys.stdout.write(json.dumps(v) + "\n")
    sys.stdout.flush()


def recv():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)


def observe(t, score):
    seats = {}
    for i in (0, 1):
        lead = score[i] - score[1 - i]
        allowed = ["bold", "safe"] + (["gamble"] if lead < -4 else [])
        seats["%d:0" % i] = {"features": {"lead": lead / 10.0, "time": t / 30.0, "behind": 1.0 if lead < 0 else 0.0}, "allowed": sorted(allowed)}
    return {"type": "observe", "t": t, "acting": [0, 1], "seats": seats}


def main():
    hello = recv()
    if hello.get("protocol") != "jac-game-adapter/1":
        sys.exit(2)
    send(GAME)
    start = recv()
    rng = random.Random(int(start["seed"]))
    score = [0, 0]
    log = []
    for t in range(30):
        send(observe(t, score))
        act = recv().get("choices", {})
        for i in (0, 1):
            c = act.get("%d:0" % i)
            lead = score[i] - score[1 - i]
            if c == "gamble" and lead < -4:
                score[i] += 4 if rng.random() < 0.2 else 0
            elif c == "bold":
                score[i] += 2 if rng.random() < 0.4 else 0
            elif c == "safe":
                score[i] += 1 if rng.random() < 0.7 else 0
            elif c is not None:
                log.append({"t": t, "refused": "%d:0" % i, "option": c})
    winner = 0 if score[0] > score[1] else 1 if score[1] > score[0] else None
    send({"type": "end", "t": 30, "winner": winner, "scores": score, "log": log})


if __name__ == "__main__":
    main()
