# Fetches the SameSky real-world weather mod (v0.3.1, ~40 KB ASI, MIT licence) from CHampppppppp/SameSky on GitHub
# into Darner's mods folder (%LOCALAPPDATA%\darner\mods). Verified against pinned SHA-256 before installation.
# Creates a default SameSky.ini (City=auto, Enabled=1, Mode=1 Live) when absent so weather syncs immediately.
param(
    [string]$Version = '0.3.1',
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { Join-Path $env:LOCALAPPDATA 'darner\mods' }
$asiHash = '8580DCE23F54685CD9A3A1CCCDCFA7EFC32CB6E71A9BA622FA12B5433B9A0A1C'
$url = "https://github.com/CHampppppppp/SameSky/releases/download/v$Version/SameSky.asi"

$target = Join-Path $dir 'SameSky.asi'
$disabled = "$target.disabled"
$iniPath = Join-Path $dir 'SameSky.ini'

function Ensure-SameSkyIni([string]$p) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        [System.IO.File]::WriteAllText($p, "[SameSky]`r`nCity=auto`r`nEnabled=1`r`nMode=1`r`n", [System.Text.UTF8Encoding]::new($false))
    }
}

function Ensure-ViceHook([string]$modsDir) {
    if (Test-Path -LiteralPath (Join-Path $modsDir 'ViceHook.dll') -PathType Leaf) { return }
    $vhScript = Join-Path $PSScriptRoot 'get-vicehook.ps1'
    if (-not (Test-Path -LiteralPath $vhScript -PathType Leaf)) { throw "missing $vhScript needed for .asi mods" }
    & $vhScript -To $modsDir
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "ViceHook install failed ($LASTEXITCODE)" }
}

function Disable-Dws([string]$modsDir) {
    $dws = Join-Path $modsDir 'DynamicWeatherSeasons.asi'
    if (Test-Path -LiteralPath $dws -PathType Leaf) {
        Move-Item -LiteralPath $dws -Destination "$dws.disabled" -Force
        Write-Host '  DynamicWeatherSeasons.asi disabled automatically (weather conflict prevented)'
    }
}

if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $asiHash) {
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Ensure-SameSkyIni $iniPath
    Ensure-ViceHook $dir
    Disable-Dws $dir
    Write-Host "SameSky v$Version (real-world weather) is already installed in $dir"
    exit 0
}

Write-Host "SameSky v$Version (real-world weather, ~40 KB) from CHampppppppp/SameSky GitHub:"
New-Item -ItemType Directory -Force $dir | Out-Null
$part = "$target.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $asiHash) { throw "SameSky.asi does not match pinned SHA-256 ($hash); not kept" }
    Move-Item -LiteralPath $part -Destination $target -Force
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Ensure-SameSkyIni $iniPath
    Ensure-ViceHook $dir
    Disable-Dws $dir
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
}
Write-Host ('  SameSky.asi  {0:N0} KB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1KB))
Write-Host "  in $dir (SameSky v$Version ready, City=auto, Mode=Live)"
