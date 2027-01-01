# Run a waypoint file from check_storeys.js against a compiled 4TAK map.
# Requires VS 2022 x64, the matching 4TAK-dll headers and a local installation.
param(
    [Parameter(Mandatory)][string]$Bsp,
    [Parameter(Mandatory)][string]$Route,
    [string]$GameDir = "$env:USERPROFILE\quake2",
    [string]$Headers = "$PSScriptRoot\..\..\..\4TAK-dll\rerelease",
    [string]$VS = "$env:ProgramFiles\Microsoft Visual Studio\2022\Community\Common7\Tools\VsDevCmd.bat"
)
$ErrorActionPreference = 'Stop'
$work = Join-Path $env:TEMP "opencode\pmove-$([guid]::NewGuid())"
New-Item -ItemType Directory "$work\baseq2\maps" -Force | Out-Null
try {
    Copy-Item "$GameDir\4TAKded.exe" $work
    Copy-Item "$GameDir\baseq2\game_x64.dll","$GameDir\baseq2\pak*.pak" "$work\baseq2"
    Copy-Item -LiteralPath $Bsp -Destination "$work\baseq2\maps\trial.bsp"
    Copy-Item -LiteralPath $Route -Destination "$work\route.txt"
    $include = (Resolve-Path $Headers).Path
    Push-Location $work
    try {
        cmd /c "call `"$VS`" -arch=x64 -no_logo && cl /nologo /std:c++20 /DUSE_CPP20_FORMAT=1 /EHsc /LD /I`"$include`" `"$PSScriptRoot\pmove_test.cpp`" /Fe:probe.dll"
        if ($LASTEXITCODE) { throw 'Could not build the movement test adapter' }
        $p = Start-Process "$work\4TAKded.exe" -WorkingDirectory $work -PassThru `
            -ArgumentList '+set sys_forcegamelib probe.dll +set ip 127.0.0.1 +set net_port 0 +set sv_public 0 +set deathmatch 0 +set coop 1 +map trial' `
            -RedirectStandardOutput "$work\stdout.txt" -RedirectStandardError "$work\stderr.txt"
        if (!$p.WaitForExit(20000)) { $p.Kill(); $p.WaitForExit(); throw 'Server timeout' }
        if (!(Test-Path traversal.txt) -or $p.ExitCode) {
            Get-Content stdout.txt,stderr.txt -Tail 30
            throw 'Server failed to run the movement probe'
        }
        $result = Get-Content traversal.txt
        $result
        if ($result[-1] -notmatch '^PASS \d+$') { throw 'Route blocked' }
    } finally { Pop-Location }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
