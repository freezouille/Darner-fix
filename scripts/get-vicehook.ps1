# Fetches ViceHook.dll (v0.20.0, ASI plugin host from 0x000NULL/vicehook on GitHub) into Darner's mods folder
# (%LOCALAPPDATA%\darner\mods) when missing so .asi mods (SameSky, etc.) work out of the box on first launch.
# Both the release archive and bin/ViceHook.dll are verified against pinned SHA-256 checksums.
# Never overwrites an already-installed ViceHook.dll unless -Force is passed.
param(
    [string]$Version = '0.20.0',
    [string]$To = '',
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { Join-Path $env:LOCALAPPDATA 'darner\mods' }
$zipHash = '15543EEE3D85D44AFA7CF36E9667D2993A6C279AEED73BD4B306BD1877757BDD'
$dllHash = 'F16A03E7BD13735ACB4AF59456485B8A8000900180034A5053B4AD982C46E681'
$url = "https://github.com/0x000NULL/vicehook/releases/download/v$Version/ViceHook-$Version-windows-x64.zip"

$target = Join-Path $dir 'ViceHook.dll'
if (-not $Force -and (Test-Path -LiteralPath $target -PathType Leaf)) {
    Write-Host "ViceHook.dll is already installed in $dir (kept)"
    exit 0
}

Write-Host "ViceHook v$Version (ASI mod host, ~12 MB) from 0x000NULL/vicehook GitHub:"
New-Item -ItemType Directory -Force $dir | Out-Null
$part = Join-Path $dir "ViceHook-$Version.zip.part"
$dllPart = "$target.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $zipHash) { throw "ViceHook archive does not match pinned SHA-256 ($hash); not kept" }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($part)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'bin/ViceHook.dll' } | Select-Object -First 1
        if (-not $entry) { throw 'the archive has no bin/ViceHook.dll' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dllPart, $true)
        $actual = (Get-FileHash -LiteralPath $dllPart -Algorithm SHA256).Hash
        if ($actual -ne $dllHash) { throw "ViceHook.dll does not match pinned SHA-256 ($actual); not kept" }
    } finally { $zip.Dispose() }

    Move-Item -LiteralPath $dllPart -Destination $target -Force
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dllPart -Force -ErrorAction SilentlyContinue
}
Write-Host ('  ViceHook.dll  {0:N1} MB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1MB))
Write-Host "  in $dir (ViceHook v$Version ready)"
