# PowerShell 7.4+ and MinGW-w64. Build only in a sibling scratch directory.
param([string]$CompilerDir = 'C:\msys64\mingw64\bin', [switch]$Baseline)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion -lt [version]'7.4') { throw 'Use PowerShell 7.4 or newer' }
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$out = Join-Path (Split-Path $root) 'qa-0107-native-new'
New-Item -ItemType Directory -Force $out | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    $env:Path = "$CompilerDir;$oldPath"
    # Relative source names keep MinGW away from non-ASCII parent paths.
    $src = 'shared'
    $prefix = ''
    if ($Baseline) {
        $prefix = 'old-'
        git archive --format=zip --output=../qa-0107-native-new/base.zip de56b79 shared macos/dialogue.inc
        if ($LASTEXITCODE) { throw 'archive de56b79' }
        Expand-Archive -LiteralPath "$out/base.zip" -DestinationPath "$out/base" -Force
        $src = '../qa-0107-native-new/base/shared'
    }
    $files = @(Get-ChildItem "$src/*.cpp" -Exclude companion_rng.cpp | ForEach-Object { $_.Name })
    $files | ForEach-Object -Parallel {
        $ErrorActionPreference = 'Stop'
        $object = "../qa-0107-native-new/$using:prefix$([IO.Path]::GetFileNameWithoutExtension($_)).o"
        g++ -std=c++17 -O2 -DNDEBUG -c "$using:src/$_" -o $object
        if ($LASTEXITCODE) { throw "compile: $_" }
    } -ThrottleLimit 5
    $objects = $files | ForEach-Object { "../qa-0107-native-new/$prefix$([IO.Path]::GetFileNameWithoutExtension($_)).o" }
    $exe = "../qa-0107-native-new/${prefix}native.exe"
    # Only this probe has access to the private walk planner.
    g++ -std=c++17 -DNDEBUG -O2 "-I$src" -fno-access-control tests/gait-0107/native.cpp @objects -static -lpsapi -o $exe
    if ($LASTEXITCODE) { throw 'link' }
    foreach ($pack in @('builtin','external')) {
        foreach ($mode in '', 'turns', 'straight') {
            $params = @($pack)
            $file = "$out/$prefix$pack"
            if ($mode) { $params += $mode; $file += "-$mode" }
            & $exe @params > "$file.csv" 2> "$file.log"
            $status = $LASTEXITCODE
            Get-Content "$file.log"
            if ($status) { throw "trace: $file" }
        }
    }
    Write-Output $out
} finally {
    Pop-Location
    $env:Path = $oldPath
}
