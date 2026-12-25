"""Builds a local Roblox place for the tutorial bot (docs/tutorials/roblox.md) as an XML place file (.rbxlx).

    python roblox/tools/build_tutorial_place.py [OUT.rbxlx]      (default: TutorialBot.rbxlx)

Open the file in Roblox Studio (double-click it, or File > Open from File). It holds what the tutorial builds by hand:

    Workspace.Baseplate, Workspace.SpawnLocation   a floor and a spawn point
    ServerStorage.JacGameBrain                     the runtime (roblox/JacGameBrain.luau)
    ServerStorage.JacGameBrainData.RacingModel     the racing sample model (starters/models/racing.json), a ModuleScript
                                                   that returns the JSON text
    ServerStorage.TwoCarRace, ServerStorage.TutorialBot          the race and the bot (roblox/examples/TutorialBot)
    ServerScriptService.TutorialBotServer          the Script that races on screen

Only the Python standard library is used. Nothing is uploaded or published.
"""
import importlib.util
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXAMPLE = ROOT / "roblox" / "examples" / "TutorialBot"

_spec = importlib.util.spec_from_file_location("build_test_place", Path(__file__).with_name("build_test_place.py"))
place = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(place)


def block(name, size, position, color, cls="Part"):
    """An anchored block (the XML form of a Part or SpawnLocation)."""
    x, y, z = position
    props = (
        '<string name="Name">%s</string><bool name="Anchored">true</bool>'
        '<CoordinateFrame name="CFrame"><X>%g</X><Y>%g</Y><Z>%g</Z><R00>1</R00><R01>0</R01><R02>0</R02>'
        '<R10>0</R10><R11>1</R11><R12>0</R12><R20>0</R20><R21>0</R21><R22>1</R22></CoordinateFrame>'
        '<Vector3 name="size"><X>%g</X><Y>%g</Y><Z>%g</Z></Vector3>'
        '<Color3uint8 name="Color3uint8">%d</Color3uint8>' % ((name, x, y, z) + tuple(size) + (color,)))
    return '<Item class="%s" referent="%s"><Properties>%s</Properties></Item>' % (cls, place.ref(), props)


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("TutorialBot.rbxlx")
    item, read = place.item, place.read
    workspace = '<Item class="Workspace" referent="%s"><Properties><string name="Name">Workspace</string></Properties>%s%s</Item>' % (
        place.ref(), block("Baseplate", (512, 20, 512), (0, -10, 0), 0xFF5B5B5B),
        block("SpawnLocation", (12, 1, 12), (0, 0.5, 0), 0xFFA3A2A5, cls="SpawnLocation"))
    server_storage = item("ServerStorage", "ServerStorage", [
        item("ModuleScript", "JacGameBrain", source=read(ROOT / "roblox" / "JacGameBrain.luau")),
        item("Folder", "JacGameBrainData", [
            item("ModuleScript", "RacingModel", source="return [==[\n%s]==]\n" % read(ROOT / "starters" / "models" / "racing.json")),
        ]),
        item("ModuleScript", "TwoCarRace", source=read(EXAMPLE / "TwoCarRace.luau")),
        item("ModuleScript", "TutorialBot", source=read(EXAMPLE / "TutorialBot.luau")),
    ])
    sss = item("ServerScriptService", "ServerScriptService", [
        item("Script", "TutorialBotServer", source=read(EXAMPLE / "TutorialBotServer.server.luau")),
    ])
    xml = ('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
           'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
           'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
           '<External>null</External><External>nil</External>%s%s%s</roblox>\n') % (workspace, server_storage, sss)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(xml, encoding="utf-8", newline="\n")
    print("wrote %s (%d bytes)" % (out, out.stat().st_size))


if __name__ == "__main__":
    main()
