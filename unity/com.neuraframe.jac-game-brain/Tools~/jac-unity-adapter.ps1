# Just Another Classifier: Game Brain for Unity. Tournament adapter bridge (jac-game-adapter/1).
#
# Starts a Windows player built with the Game Brain package in adapter mode (-jacAdapter <starter id>) and sits
# between Just Another Classifier and the player:
#   - each line Just Another Classifier sends (hello, start, act) is passed to the player,
#   - only protocol lines from the player (JSON objects that begin with {"type": ) are passed back on stdout,
#   - everything else the player prints (its startup and log lines) goes to a log file.
#
# Why a bridge: a Windows player always prints its memory setup to stdout at startup, and with -logFile <file> it
# re-opens stdout onto that file (so protocol lines would land in the log). Without -logFile its log shares stdout.
#
# Usage (from a .cmd runner, see adapter-runner.cmd):
#   powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File jac-unity-adapter.ps1 -Player <exe> -Starter <id> [-LogDir <dir>]
# Needs only Windows PowerShell 5.1 (part of Windows 10 and 11).
param(
    [Parameter(Mandatory = $true)][string]$Player,
    [Parameter(Mandatory = $true)][string]$Starter,
    [string]$LogDir = $env:TEMP,
    [string]$ExtraArgs = ""
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
$logPath = Join-Path $LogDir ("jac-unity-adapter-{0}-{1}-{2}.log" -f $Starter, (Get-Date -Format 'yyyyMMdd-HHmmss'), $PID)
$log = New-Object System.IO.StreamWriter($logPath, $false, $utf8)
$log.AutoFlush = $true

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $Player
$psi.Arguments = ("-batchmode -nographics -noaudio -jacAdapter {0} {1}" -f $Starter, $ExtraArgs).Trim()
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $false
$psi.StandardOutputEncoding = $utf8
$log.WriteLine("# bridge: starting " + $psi.FileName + " " + $psi.Arguments)
$proc = [System.Diagnostics.Process]::Start($psi)
$toPlayer = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8)
$toPlayer.NewLine = "`n"
$toPlayer.AutoFlush = $true
$fromPlayer = $proc.StandardOutput
$stdin = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), $utf8)
$stdout = New-Object System.IO.StreamWriter([Console]::OpenStandardOutput(), $utf8)
$stdout.NewLine = "`n"
$stdout.AutoFlush = $true

$code = 0
try {
    # The protocol strictly alternates: one line from Just Another Classifier, then one protocol line back.
    while ($true) {
        $request = $stdin.ReadLine()
        if ($null -eq $request) { $log.WriteLine("# bridge: caller closed its output"); break }
        $toPlayer.WriteLine($request)
        $reply = $null
        while ($true) {
            $line = $fromPlayer.ReadLine()
            if ($null -eq $line) { break }
            if ($line.StartsWith('{"type": ')) { $reply = $line; break }
            $log.WriteLine($line)
        }
        if ($null -eq $reply) { $log.WriteLine("# bridge: the player closed its output"); $code = 1; break }
        $stdout.WriteLine($reply)
        if ($reply.StartsWith('{"type": "end"')) { break }
    }
}
catch {
    $log.WriteLine("# bridge: " + $_.Exception.Message)
    $code = 1
}
finally {
    try { $toPlayer.Close() } catch { }
    # keep the player's last lines (shutdown) in the log, then make sure it is gone
    try {
        $deadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $deadline) {
            $line = $fromPlayer.ReadLine()
            if ($null -eq $line) { break }
            $log.WriteLine($line)
        }
    } catch { }
    if (-not $proc.WaitForExit(5000)) { try { $proc.Kill() } catch { } ; $log.WriteLine("# bridge: stopped the player") }
    else { $log.WriteLine("# bridge: player exit code " + $proc.ExitCode) }
    $log.Close()
}
exit $code
