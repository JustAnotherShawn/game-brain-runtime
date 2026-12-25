# Tutorial bot (Godot)

The finished example of [docs/tutorials/godot.md](../../../docs/tutorials/godot.md): a bot races a tiny two-car race
with a Game Brain from Just Another Classifier and shows every receipt on screen.

| File | What it is |
| --- | --- |
| `two_car_race.gd` | The game: two cars, one-second ticks, rain from tick 12 to tick 19. Features, allowed options and tags. |
| `tutorial_bot.gd`, `tutorial_bot.tscn` | The bot on screen: a brain per race, receipts in a Label, a match log per race. |
| `race_adapter.gd`, `race_adapter.cmd` | The race as a tournament game (jac-game-adapter/1), from [docs/tutorials/your-own-game-in-tournaments.md](../../../docs/tutorials/your-own-game-in-tournaments.md). |

It uses the racing sample model that ships in the add-on (`res://addons/jac_game_brain/starters/models/racing.json`).
In this project, run it without a window from the `godot` folder:

    godot --headless --no-header --path . res://examples/tutorial_bot/tutorial_bot.tscn -- --races 1

which prints:

    RECEIPT t=0 opens with Push (rates its chances at 38%)
    RECEIPT t=18 changes to Overtake (rates it 35% against 30% for Push)
    RECEIPT t=21 changes to Push (rates it 42% against 30% for Overtake)
    RESULT seed=1 winner=rival length=27 bot=1.017 rival=1.022
