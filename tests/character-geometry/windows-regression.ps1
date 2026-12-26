# Run in a Windows desktop session. No account or user preferences required.
param(
    [string]$OutputDir = (Join-Path $env:TEMP ("desktop-pet-"+[guid]::NewGuid())),
    [string]$BaselineDir,
    [switch]$VerifyOnly
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
if (!$VerifyOnly) {
    $probe = & "$PSScriptRoot/build-native.ps1"
    Copy-Item -LiteralPath "$root/packs/phoenix-fantasy" -Destination (Split-Path $probe) -Recurse
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}
$OutputDir = (Resolve-Path -LiteralPath $OutputDir).Path
if ($BaselineDir) { $BaselineDir = (Resolve-Path -LiteralPath $BaselineDir).Path }
Push-Location $root
try {
    $switchLog = Join-Path $OutputDir 'switch.txt'
    if (!$VerifyOnly) {
        & $probe pack-switch --no-paint | Set-Content -LiteralPath $switchLog -Encoding utf8
        if ($LASTEXITCODE) { throw 'Pack switch probe failed' }
    }
    if ((Get-Content -LiteralPath $switchLog -Encoding utf8 -Tail 1) -ne 'PASS') {
        throw 'Incomplete pack switch regression'
    }
    Write-Output 'PASS switch.txt'
    foreach ($role in 'D','F') {
        foreach ($mode in 'gait-runtime','gait-runtime-live','drag-live','seat') {
            $fixed = $mode -eq 'gait-runtime'
            $name = if ($fixed) { "${role}2.txt" } else { "$role-$mode.txt" }
            $path = Join-Path $OutputDir $name
            if (!$VerifyOnly) {
                $params = @()
                if ($role -eq 'F') { $params += '--fio' }
                $params += $mode
                if ($fixed) { $params += '--no-paint' }
                & $probe @params | Set-Content -LiteralPath $path -Encoding utf8
                if ($LASTEXITCODE) { throw "Probe failed: $path" }
            }
            $lines = Get-Content -LiteralPath $path -Encoding utf8
            if ($lines[-1] -ne 'PASS') { throw "Incomplete run: $path" }
            if ($mode -like 'gait*') {
                $runs = @($lines -match '^\d+ [LR] at=')
                $expected = if ($fixed) { 228 } else { 4 }
                $keys = @($runs | ForEach-Object { ($_ -split ' entry=')[0] } | Sort-Object -Unique)
                if ($runs.Count -ne $expected -or $keys.Count -ne $expected) { throw "Missing or duplicated run: $path" }
                if ($fixed -and $BaselineDir) {
                    $prior = @(Get-Content -LiteralPath (Join-Path $BaselineDir $name) -Encoding utf8 |
                        Where-Object { $_ -match '^\d+ [LR] at=' })
                    if (Compare-Object $prior $runs -SyncWindow 0 -CaseSensitive) { throw "Motion changed: $path" }
                }
            }
            Write-Output "PASS $name"
        }
    }
} finally { Pop-Location }
