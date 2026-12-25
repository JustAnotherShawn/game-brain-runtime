@echo off
rem Runner for Just Another Classifier tournaments (jac-game-adapter/1): plays the tutorial race with Godot.
rem The app starts runners with no arguments, so this file holds the whole command line. Set GODOT to the Godot 4
rem console executable (or edit the line below), GAME to your project folder and SCRIPT to where race_adapter.gd is
rem in it. --no-header keeps the engine banner off stdout, which must carry only protocol lines.
setlocal
if "%GODOT%"=="" set "GODOT=Godot_v4.7.2-stable_win64_console.exe"
if "%GAME%"=="" set "GAME=%~dp0..\.."
if "%SCRIPT%"=="" set "SCRIPT=res://examples/tutorial_bot/race_adapter.gd"
"%GODOT%" --headless --no-header --path "%GAME%" -s "%SCRIPT%"
