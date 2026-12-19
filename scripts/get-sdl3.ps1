# Fetches the official SDL 3 runtime (SDL3.dll, Windows x64, zlib licence) from libsdl-org's GitHub releases
# (about 1.5 MB zip -> 2.8 MB DLL). Darner uses SDL3.dll for native PlayStation DualSense / DualShock 4 and
# Switch Pro controller support, including DualSense adaptive triggers (DARNER_DS_TRIGGERS) and haptics
# (DARNER_DS_HAPTICS), without needing DS4Windows or Steam Input. Both the archive and SDL3.dll are verified
# against pinned SHA-256 checksums before installation.
param(
    [string]$Version = '3.4.22',
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { (Resolve-Path (Join-Path $PSScriptRoot '..')).Path }
$dllHash = '6CFFCF8ABEA2D0368AC7685E1E9BDF02A4F8D02BC33F623801F5898DE70C9AA1'
$zipHash = '274A51D063F1E66DC4A529AF80E52E5F9DE382BE3F045B84F0560D76B277F417'
$url = "https://github.com/libsdl-org/SDL/releases/download/release-$Version/SDL3-$Version-win32-x64.zip"

$target = Join-Path $dir 'SDL3.dll'
if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $dllHash) {
    Write-Host "SDL $Version (DualSense / DualShock 4) is already in $dir"
    exit 0
}
Write-Host "SDL $Version (Windows x64, zlib licence) from libsdl-org GitHub (about 1.5 MB):"
New-Item -ItemType Directory -Force $dir | Out-Null
$part = Join-Path $dir "SDL3-$Version-win32-x64.zip.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $zipHash) { throw "the SDL3 zip does not match pinned SHA-256 ($hash); not kept" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($part)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'SDL3.dll' -or $_.Name -eq 'SDL3.dll' } | Select-Object -First 1
        if (-not $entry) { throw 'the archive has no SDL3.dll' }
        $dll = "$target.part"
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dll, $true)
        $lic = $zip.Entries | Where-Object { $_.Name -eq 'LICENSE.txt' } | Select-Object -First 1
        if ($lic) { [IO.Compression.ZipFileExtensions]::ExtractToFile($lic, (Join-Path $dir 'SDL3-LICENSE.txt'), $true) }
    } finally { $zip.Dispose() }
    $hash = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
    if ($hash -ne $dllHash) { Remove-Item -LiteralPath $dll -Force; throw "SDL3.dll does not match pinned SHA-256 ($hash); not kept" }
    Move-Item -LiteralPath $dll -Destination $target -Force
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
}
Write-Host ('  SDL3.dll  {0:N1} MB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1MB))
Write-Host "  in $dir (licence: SDL3-LICENSE.txt beside it)"
