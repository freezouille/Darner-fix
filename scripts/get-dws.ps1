# Fetches Dynamic Weather & Seasons (v0.7.0, ~690 KB zip, GPL-3.0) from kGierek/dynamic-weather-seasons on GitHub
# into Darner's mods folder (%LOCALAPPDATA%\darner\mods). Both the archive and DynamicWeatherSeasons.asi are verified
# against pinned SHA-256 checksums. Auto-installs ViceHook.dll if missing and disables SameSky.asi to prevent weather conflicts.
param(
    [string]$Version = '0.7.0',
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { Join-Path $env:LOCALAPPDATA 'darner\mods' }
$zipHash = 'CC47674D5A2530197E4408AA1331A863FD4B1A3BECB8F6BA82D11DA2AD3554CE'
$asiHash = '020FE91D284BDA0C4082F6BA9707134623C9F5D5615BDAC29A698026955E170D'
$url = "https://github.com/kGierek/dynamic-weather-seasons/releases/download/v$Version/DynamicWeatherSeasons-$Version.zip"

$target = Join-Path $dir 'DynamicWeatherSeasons.asi'
$disabled = "$target.disabled"

function Ensure-ViceHook([string]$modsDir) {
    if (Test-Path -LiteralPath (Join-Path $modsDir 'ViceHook.dll') -PathType Leaf) { return }
    $vhScript = Join-Path $PSScriptRoot 'get-vicehook.ps1'
    if (-not (Test-Path -LiteralPath $vhScript -PathType Leaf)) { throw "missing $vhScript needed for .asi mods" }
    & $vhScript -To $modsDir
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "ViceHook install failed ($LASTEXITCODE)" }
}

function Disable-SameSky([string]$modsDir) {
    $ss = Join-Path $modsDir 'SameSky.asi'
    if (Test-Path -LiteralPath $ss -PathType Leaf) {
        Move-Item -LiteralPath $ss -Destination "$ss.disabled" -Force
        Write-Host '  SameSky.asi disabled automatically (weather conflict prevented)'
    }
}

if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $asiHash) {
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Ensure-ViceHook $dir
    Disable-SameSky $dir
    Write-Host "Dynamic Weather & Seasons v$Version is already installed in $dir"
    exit 0
}

Write-Host "Dynamic Weather & Seasons v$Version (~690 KB) from kGierek/dynamic-weather-seasons GitHub:"
New-Item -ItemType Directory -Force $dir | Out-Null
$part = Join-Path $dir "DynamicWeatherSeasons-$Version.zip.part"
$asiPart = "$target.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $zipHash) { throw "Dynamic Weather & Seasons archive does not match pinned SHA-256 ($hash); not kept" }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($part)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'DynamicWeatherSeasons.asi' } | Select-Object -First 1
        if (-not $entry) { throw 'the archive has no DynamicWeatherSeasons.asi' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $asiPart, $true)
        $actual = (Get-FileHash -LiteralPath $asiPart -Algorithm SHA256).Hash
        if ($actual -ne $asiHash) { throw "DynamicWeatherSeasons.asi does not match pinned SHA-256 ($actual); not kept" }
    } finally { $zip.Dispose() }

    Move-Item -LiteralPath $asiPart -Destination $target -Force
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Ensure-ViceHook $dir
    Disable-SameSky $dir
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $asiPart -Force -ErrorAction SilentlyContinue
}
Write-Host ('  DynamicWeatherSeasons.asi  {0:N1} MB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1MB))
Write-Host "  in $dir (Dynamic Weather & Seasons v$Version ready, F12 / R1+Left in-game)"
