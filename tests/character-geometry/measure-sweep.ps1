# Run one display / load condition per invocation. Does not change display settings.
param(
    [switch]$Live,
    [switch]$MessageTimer,
    [ValidateRange(1,100)][int]$Repeats=1,
    [ValidateSet('normal','busy')][string]$LoadLabel='normal',
    [string]$Probe,
    [string]$Destination=(Join-Path $env:TEMP ("stride-"+[guid]::NewGuid()))
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../..").Path
if (!$Probe) { $Probe=& "$PSScriptRoot/build-native.ps1" }
$binary=(Resolve-Path -LiteralPath $Probe).Path
$out=(New-Item -ItemType Directory -Path $Destination).FullName
if ($MessageTimer -and !$Live) {throw 'MessageTimer requires Live'}
$mode=if ($MessageTimer) {'sweep-timer'} elseif ($Live) {'sweep-live'} else {'sweep'}
$machine=@{
    started=(Get-Date).ToString('o')
    mode=$mode
    repeats=$Repeats
    loadLabel=$LoadLabel
    displays=@(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,CurrentRefreshRate,CurrentHorizontalResolution,CurrentVerticalResolution)
    cpu=@(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfLogicalProcessors,LoadPercentage)
}
$machine | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 "$out/environment.json"
Push-Location $root
try {
    $files=@()
    foreach ($role in 'dereqina','phoenix-fantasy') {
        $arguments=@($mode,"$Repeats")
        if ($role -eq 'phoenix-fantasy') { $arguments=@('--fio')+$arguments }
        $csv=Join-Path $out "$role.csv"
        Write-Host "Recording $role to $csv"
        & $binary @arguments | Set-Content -Encoding UTF8 -LiteralPath $csv
        if ($LASTEXITCODE) { throw "$role failed. Retain the recording as incomplete." }
        $files+=$csv
    }
    python "$PSScriptRoot/stride-stats.py" --repeats $Repeats @files | Set-Content -Encoding UTF8 "$out/summary.json"
    if ($LASTEXITCODE) {throw 'Incomplete trial or failed analysis.'}
    Write-Output $out
} finally {Pop-Location}
