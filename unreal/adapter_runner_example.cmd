@echo off
rem A runner for Just Another Classifier tournaments (jac-game-adapter/1). The app starts runners with no arguments,
rem so this file starts the packaged game's real binary (not the launcher at the top of the package) with its flags.
rem The game answers on stderr (-JacAdapterOut=stderr); "2>&1 1>NUL" hands stderr to the app and sends the engine's
rem own stdout lines to NUL. Change the path, the starter id (or a path to your jac-game-starter/1 file) and the log folder.
"C:\Games\MyGame\Windows\MyGame\Binaries\Win64\MyGame.exe" -JacAdapter=racing -JacAdapterOut=stderr -nullrhi -unattended -NoSound -NoSplash -abslog="%TEMP%\mygame-adapter-%RANDOM%.log" 2>&1 1>NUL
