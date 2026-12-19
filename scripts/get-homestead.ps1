# Fetches the Homestead solo real-estate mod (v0.2.0-rc.20, ~75 MB zip) from seven/homestead on git.gtahub.st
# into Darner's mods folder (%LOCALAPPDATA%\darner\mods). Both the archive and homestead.dll are verified against
# pinned SHA-256 checksums before installation. Existing player records (homestead-owned.tsv, ledger, layouts)
# are never overwritten.
param(
    [string]$Version = '0.2.0-rc.20',
    [string]$To = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$dir = if ($To) { $To } else { Join-Path $env:LOCALAPPDATA 'darner\mods' }
$zipHash = '6A7063ACF3073074277CCA37A6D1034A077F7B8C218937F8DDD77C72E3372226'
$dllHash = 'FF3086B49C32123B36198F10DC6608DACB10A45C8232C4AE5060E946B62E6885'
$url = "https://git.gtahub.st/seven/homestead/releases/download/v$Version/Homestead-$Version.zip"

$target = Join-Path $dir 'homestead.dll'
$disabled = "$target.disabled"
$assetsDir = Join-Path $dir 'Homestead'
if ((Test-Path -LiteralPath $target) -and (Test-Path -LiteralPath $assetsDir) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $dllHash) {
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
    Write-Host "Homestead v$Version is already installed in $dir"
    exit 0
}

Write-Host "Homestead v$Version (solo real estate mod, about 75 MB) from git.gtahub.st/seven/homestead:"
New-Item -ItemType Directory -Force $dir | Out-Null
$rootFull = [IO.Path]::GetFullPath($dir).TrimEnd('\', '/') + '\'
$part = Join-Path $dir "Homestead-$Version.zip.part"
$dllPart = "$target.part"
try {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --location --fail --silent --show-error --progress-bar --output $part $url
        if ($LASTEXITCODE -ne 0) { throw "could not get $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
    }
    $hash = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($hash -ne $zipHash) { throw "Homestead archive does not match pinned SHA-256 ($hash); not kept" }

    Write-Host 'Extracting Homestead assets...'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($part)
    try {
        $dllEntry = $zip.Entries | Where-Object { $_.FullName -eq 'homestead.dll' } | Select-Object -First 1
        if (-not $dllEntry) { throw 'the archive has no homestead.dll' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($dllEntry, $dllPart, $true)
        $actualDll = (Get-FileHash -LiteralPath $dllPart -Algorithm SHA256).Hash
        if ($actualDll -ne $dllHash) { throw "homestead.dll does not match pinned SHA-256 ($actualDll); not kept" }

        $preserve = @('homestead-owned.tsv', 'homestead-ledger.tsv', 'homestead-settings.tsv')
        foreach ($e in $zip.Entries) {
            if (-not $e.Name -or $e.FullName -eq 'homestead.dll') { continue }
            $rel = ($e.FullName -replace '/', '\').TrimStart('\')
            if ($rel -notlike 'Homestead\*') { continue }
            if ($preserve -contains $e.Name.ToLowerInvariant()) { continue }
            $dest = [IO.Path]::GetFullPath((Join-Path $dir $rel))
            if (-not $dest.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
                throw "unsafe archive entry: $($e.FullName)"
            }
            $parent = [IO.Path]::GetDirectoryName($dest)
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force $parent | Out-Null }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
        }
    } finally { $zip.Dispose() }

    Move-Item -LiteralPath $dllPart -Destination $target -Force
    Remove-Item -LiteralPath $disabled -Force -ErrorAction SilentlyContinue
} finally {
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dllPart -Force -ErrorAction SilentlyContinue
}
Write-Host ('  homestead.dll  {0:N1} MB, SHA-256 verified' -f ((Get-Item -LiteralPath $target).Length / 1MB))
Write-Host "  in $dir (Homestead v$Version ready)"
