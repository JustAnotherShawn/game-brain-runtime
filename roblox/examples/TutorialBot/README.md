# Tutorial bot (Roblox)

The finished example of [docs/tutorials/roblox.md](../../../docs/tutorials/roblox.md): a bot races a tiny two-car race
on the server with a Game Brain from Just Another Classifier and shows every receipt on a sign.

| File | Where it goes | What it is |
| --- | --- | --- |
| `TwoCarRace.luau` | ServerStorage.TwoCarRace (ModuleScript) | The game: two cars, one-second ticks, rain from tick 12 to tick 19. Features, allowed options and tags. |
| `TutorialBot.luau` | ServerStorage.TutorialBot (ModuleScript) | A brain and a match log per race; `playMany` plays many races from the command bar. |
| `TutorialBotServer.server.luau` | ServerScriptService.TutorialBotServer (Script) | Builds a track and a sign, and races one tick per second. |

It also needs the runtime (`roblox/JacGameBrain.luau`) in ServerStorage.JacGameBrain and the racing sample model
(`starters/models/racing.json`) in ServerStorage.JacGameBrainData.RacingModel. `python roblox/tools/build_tutorial_place.py`
builds a local place file with all of it. In Edit mode, the command bar line

    require(game.ServerStorage.TutorialBot).playMany({ races = 1 })

prints:

    RECEIPT t=0 opens with Push (rates its chances at 38%)
    RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
    RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
    RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
