# Fetches JF PC Native Controls (v1.3.0, ~1.3 MB zip, GPL-3.0) from jfmmm/jf-pc-native-controls on git.gtahub.st
# into Darner's mods folder (%LOCALAPPDATA%\darner\mods). Both the archive and native_input.dll are verified
# against pinned SHA-256 checksums. Standalone native DLL (no ViceHook required), zero impact on game saves.
param(
    [string]$Version = '1.3.0',
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { Join-Path $env:LOCALAPPDATA 'darner\mods' }
$zipHash = 'E49082CE24562A831AA00A7B9045075638E0158AA64B7CB0E7909B564403D876'
$dllHash = 'ED6BDD2955B8FE25E3824FA9040B69E91912E37D6CA3E9D2A139E8178795568D'
$url = "https://git.gtahub.st/jfmmm/jf-pc-native-controls/releases/download/v$Version/jf-pc-native-controls-$Version.zip"

$target = Join-Path $dir 'native_input.dll'
$disabled = "$target.disabled"
if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $dllHash) {
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Write-Host "JF PC Native Controls v$Version is already installed in $dir"
    exit 0
}

Write-Host "JF PC Native Controls v$Version (~1.3 MB) from git.gtahub.st/jfmmm/jf-pc-native-controls:"
New-Item -ItemType Directory -Force $dir | Out-Null
$part = Join-Path $dir "jf-pc-native-controls-$Version.zip.part"
$dllPart = "$target.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $zipHash) { throw "JF PC Native Controls archive does not match pinned SHA-256 ($hash); not kept" }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($part)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'mods/native_input.dll' } | Select-Object -First 1
        if (-not $entry) { throw 'the archive has no mods/native_input.dll' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dllPart, $true)
        $actual = (Get-FileHash -LiteralPath $dllPart -Algorithm SHA256).Hash
        if ($actual -ne $dllHash) { throw "native_input.dll does not match pinned SHA-256 ($actual); not kept" }
    } finally { $zip.Dispose() }

    Move-Item -LiteralPath $dllPart -Destination $target -Force
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dllPart -Force -ErrorAction SilentlyContinue
}
Write-Host ('  native_input.dll  {0:N1} MB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1MB))
Write-Host "  in $dir (JF PC Native Controls v$Version ready, F2 in-game menu)"
