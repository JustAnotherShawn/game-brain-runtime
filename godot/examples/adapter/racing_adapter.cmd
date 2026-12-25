@echo off
rem Tournament adapter runner (jac-game-adapter/1) for Just Another Classifier: plays the Racing starter with the
rem Godot add-on. Approve it with --runner NAME=PATH (jac games ...) or --games-runner NAME=PATH (jac mcp).
rem Set GODOT to the Godot 4 console executable, or edit the line below. --no-header keeps the engine banner off
rem stdout, which carries only protocol lines. Change --starter to play another starter (or a path to one).
setlocal
if "%GODOT%"=="" set "GODOT=Godot_v4.7.2-stable_win64_console.exe"
"%GODOT%" --headless --no-header --path "%~dp0..\.." -s res://addons/jac_game_brain/jac_adapter.gd -- --starter racing
