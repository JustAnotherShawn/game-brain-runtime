@echo off
rem Just Another Classifier tournament runner for a Unity player built with the Game Brain package.
rem Copy this file, set PLAYER, STARTER and BRIDGE, then approve it, for example:
rem   jac games match play --args args.json --runner unity-racing=C:\path\to\this.cmd
rem The runner is started with no arguments; the bridge keeps stdout for protocol lines only and writes
rem the player's log to LOGDIR.
setlocal
set "PLAYER=C:\Games\MyGame\MyGame.exe"
set "STARTER=racing"
set "BRIDGE=%~dp0jac-unity-adapter.ps1"
set "LOGDIR=%TEMP%\jac-unity-adapter"
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%BRIDGE%" -Player "%PLAYER%" -Starter "%STARTER%" -LogDir "%LOGDIR%"
exit /b %ERRORLEVEL%
