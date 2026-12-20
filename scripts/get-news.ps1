# Zero-quota daily GTA VI project & mod news fetcher (ASCII only, PS 5.1 safe).
# Uses GitHub releases.atom and gtahub.st releases.rss (0 GitHub REST API quota consumed).
# Caches parsed entries in %LOCALAPPDATA%\darner\news-cache.json with a 2h TTL.

param(
    [string]$CachePath = (Join-Path (Join-Path $env:LOCALAPPDATA 'darner') 'news-cache.json'),
    [string]$CatalogDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'catalogs'),
    [int]$MaxAgeHours = 2,
    [switch]$Force,
    [switch]$OfflineParseTest
)

$ErrorActionPreference = 'Stop'

function Convert-HtmlToPlain {
    param([string]$Html)
    if ([string]::IsNullOrWhiteSpace($Html)) { return '' }
    $s = [System.Net.WebUtility]::HtmlDecode($Html)
    $s = $s -replace '(?is)<(script|style)[^>]*>.*?</\1>', ' '
    $s = $s -replace '(?i)</?(p|div|li|br|h[1-6]|tr)[^>]*>', ' '
    $s = $s -replace '<[^>]+>', ' '
    $s = $s -replace 'https?://\S+', ''
    $s = $s -replace '[\x00-\x1F\x7F\uFFFD]+', ' '
    $s = $s -replace '\s{2,}', ' '
    $s = $s.Trim()
    if ($s.Length -gt 210) {
        $cut = $s.Substring(0, 207)
        $sp = $cut.LastIndexOf(' ')
        if ($sp -gt 140) { $cut = $cut.Substring(0, $sp) }
        $s = $cut.TrimEnd(' ', '.', ',', ';', ':') + '...'
    }
    return $s
}

function Extract-VersionTag {
    param([string]$Title, [string]$Url)
    $urlTag = ''
    if ($Url -and $Url -match '/releases/tag/([^/?#]+)') {
        $urlTag = [Uri]::UnescapeDataString($Matches[1])
    }
    if ($urlTag -and $urlTag -notmatch '^latest(?:-|$)') {
        return $urlTag
    }
    if ($Title -and $Title -match '\b(v?\d+\.\d+(?:\.\d+)*(?:-[a-zA-Z0-9.-]+)?)\b') {
        return $Matches[1]
    }
    return $urlTag
}

function Parse-FeedXml {
    param(
        [string]$XmlText,
        [string]$SourceId,
        [string]$SourceName,
        [string]$Kind,
        [string]$FallbackUrl,
        [int]$Take = 2
    )
    $items = @()
    if ([string]::IsNullOrWhiteSpace($XmlText)) { return $items }
    try {
        $clean = $XmlText.TrimStart([char]0xFEFF)
        [xml]$doc = $clean
    } catch {
        return $items
    }

    # Atom (<feed><entry>...) - GitHub releases.atom
    $entries = $doc.SelectNodes('//*[local-name()="entry"]')
    if ($entries -and $entries.Count -gt 0) {
        $n = 0
        foreach ($e in $entries) {
            if ($n -ge $Take) { break }
            $titleNode = $e.SelectSingleNode('*[local-name()="title"]')
            $updNode   = $e.SelectSingleNode('*[local-name()="updated"]')
            if (-not $updNode) { $updNode = $e.SelectSingleNode('*[local-name()="published"]') }
            $linkNode  = $e.SelectSingleNode('*[local-name()="link"][@href]')
            $contNode  = $e.SelectSingleNode('*[local-name()="content"]')
            if (-not $contNode) { $contNode = $e.SelectSingleNode('*[local-name()="summary"]') }

            $title = if ($titleNode) { $titleNode.InnerText.Trim() } else { '' }
            if (-not $title) { continue }
            $href  = if ($linkNode) { $linkNode.GetAttribute('href') } else { $FallbackUrl }
            $rawDt = if ($updNode) { $updNode.InnerText.Trim() } else { '' }
            $isoDt = $rawDt
            try {
                if ($rawDt) { $isoDt = ([DateTimeOffset]::Parse($rawDt)).ToUniversalTime().ToString('o') }
            } catch {}
            $rawHtml = if ($contNode) { $contNode.InnerText } else { '' }
            $summary = Convert-HtmlToPlain $rawHtml
            $verTag  = Extract-VersionTag $title $href
            $items += [pscustomobject]@{
                sourceId   = $SourceId
                sourceName = $SourceName
                kind       = $Kind
                version    = $verTag
                title      = $title
                published  = $isoDt
                summary    = $summary
                url        = $href
            }
            $n++
        }
        return $items
    }

    # RSS (<rss><channel><item>...) - gtahub.st releases.rss
    $rssItems = $doc.SelectNodes('//*[local-name()="item"]')
    if ($rssItems -and $rssItems.Count -gt 0) {
        $n = 0
        foreach ($it in $rssItems) {
            if ($n -ge $Take) { break }
            $titleNode = $it.SelectSingleNode('*[local-name()="title"]')
            $dtNode    = $it.SelectSingleNode('*[local-name()="pubDate"]')
            $linkNode  = $it.SelectSingleNode('*[local-name()="link"]')
            $descNode  = $it.SelectSingleNode('*[local-name()="description"]')

            $title = if ($titleNode) { $titleNode.InnerText.Trim() } else { '' }
            if (-not $title) { continue }
            $href  = if ($linkNode) { $linkNode.InnerText.Trim() } else { $FallbackUrl }
            $rawDt = if ($dtNode) { $dtNode.InnerText.Trim() } else { '' }
            $isoDt = $rawDt
            try {
                if ($rawDt) { $isoDt = ([DateTimeOffset]::Parse($rawDt)).ToUniversalTime().ToString('o') }
            } catch {}
            $rawHtml = if ($descNode) { $descNode.InnerText } else { '' }
            $summary = Convert-HtmlToPlain $rawHtml
            $verTag  = Extract-VersionTag $title $href
            $items += [pscustomobject]@{
                sourceId   = $SourceId
                sourceName = $SourceName
                kind       = $Kind
                version    = $verTag
                title      = $title
                published  = $isoDt
                summary    = $summary
                url        = $href
            }
            $n++
        }
    }
    return $items
}

function Get-FeedSources {
    param([string]$CatDir)
    $sources = @()
    $engPath = Join-Path $CatDir 'engines.json'
    $modPath = Join-Path $CatDir 'workshop.json'
    if (Test-Path -LiteralPath $engPath) {
        try {
            $eData = (Get-Content -LiteralPath $engPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($e in $eData.engines) {
                if ($e.feedUrl) {
                    $sources += [pscustomobject]@{ id = $e.id; name = $e.name; kind = 'engine'; feedUrl = $e.feedUrl; url = $e.url }
                }
            }
        } catch {}
    }
    if (Test-Path -LiteralPath $modPath) {
        try {
            $mData = (Get-Content -LiteralPath $modPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($m in $mData.mods) {
                if ($m.feedUrl) {
                    $sources += [pscustomobject]@{ id = $m.id; name = $m.name; kind = 'mod'; feedUrl = $m.feedUrl; url = $m.url }
                }
            }
        } catch {}
    }
    return $sources
}

function Fetch-UrlText {
    param([string]$Url)
    # Strict host allowlist for security.
    $u = [Uri]$Url
    $allowed = @('github.com', 'git.gtahub.st', 'raw.githubusercontent.com')
    if ($u.Scheme -ne 'https' -or ($allowed -notcontains $u.Host.ToLowerInvariant())) {
        return ''
    }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        $tmp = [IO.Path]::GetTempFileName()
        try {
            $p = Start-Process -FilePath $curl -ArgumentList @(
                '-fsSL', '--max-time', '12', '--connect-timeout', '6',
                '-A', 'LiquidGlass-GTA6-Launcher/2.0',
                '-o', $tmp, $Url
            ) -WindowStyle Hidden -PassThru -Wait
            if ($p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmp)) {
                return [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
            }
        } catch {} finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
    return ''
}

if ($OfflineParseTest) {
    Write-Output 'NEWS_HELPER_LOADED'
    exit 0
}

# Check cache freshness unless -Force
if (-not $Force -and (Test-Path -LiteralPath $CachePath)) {
    try {
        $existing = (Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if ($existing.fetchedAt) {
            $age = ([DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse($existing.fetchedAt)).TotalHours
            if ($age -lt $MaxAgeHours -and $existing.items -and $existing.items.Count -gt 0) {
                Write-Output ("CACHE_FRESH items=" + $existing.items.Count + " age_h=" + [Math]::Round($age, 1))
                exit 0
            }
        }
    } catch {}
}

# Also refresh remote catalogs (engines.json / workshop.json) quietly when updating news
$remoteBase = 'https://raw.githubusercontent.com/freezouille/Darner-fix/liquid/catalogs'
$localCatCache = Join-Path (Split-Path $CachePath -Parent) 'catalogs'
New-Item -ItemType Directory -Force -Path $localCatCache | Out-Null
foreach ($cf in @('engines.json', 'workshop.json')) {
    $raw = Fetch-UrlText "$remoteBase/$cf"
    if ($raw -and $raw.TrimStart().StartsWith('{')) {
        try {
            $null = $raw.TrimStart([char]0xFEFF) | ConvertFrom-Json
            [IO.File]::WriteAllText((Join-Path $localCatCache $cf), $raw, [Text.UTF8Encoding]::new($false))
        } catch {}
    }
}

$activeCatDir = $CatalogDir
if ((Test-Path -LiteralPath (Join-Path $localCatCache 'workshop.json')) -and (Test-Path -LiteralPath (Join-Path $localCatCache 'engines.json'))) {
    $cTime = (Get-Item -LiteralPath (Join-Path $localCatCache 'workshop.json')).LastWriteTimeUtc
    $bFile = Join-Path $CatalogDir 'workshop.json'
    $bTime = if (Test-Path -LiteralPath $bFile) { (Get-Item -LiteralPath $bFile).LastWriteTimeUtc } else { [DateTime]::MinValue }
    if ($cTime -ge $bTime) { $activeCatDir = $localCatCache }
}
$sources = Get-FeedSources $activeCatDir
$all = @()
$okCount = 0
foreach ($src in $sources) {
    $xml = Fetch-UrlText $src.feedUrl
    if ($xml) {
        $candidates = @(Parse-FeedXml -XmlText $xml -SourceId $src.id -SourceName $src.name -Kind $src.kind -FallbackUrl $src.url -Take 3)
        $picked = $null
        foreach ($cand in $candidates) {
            # Guard against bare annotated git tags on GitHub whose CI release assets have not been uploaded yet.
            if ($cand.url -match '^https://github\.com/([^/]+/[^/]+)/releases/tag/([^/?#]+)' -and ([string]$cand.summary).Length -lt 60) {
                $eaHtml = Fetch-UrlText ("https://github.com/$($Matches[1])/releases/expanded_assets/$($Matches[2])")
                if (-not ($eaHtml -match '/releases/download/')) { continue }
            }
            $picked = $cand
            break
        }
        if (-not $picked -and $candidates.Count -gt 0) { $picked = $candidates[0] }
        if ($picked) {
            $all += $picked
            $okCount++
        }
    }
}

$sorted = @($all | Sort-Object -Property published -Descending | Select-Object -First 40)
if ($sorted.Count -eq 0 -and (Test-Path -LiteralPath $CachePath)) {
    Write-Output 'FETCH_EMPTY_KEPT_CACHE'
    exit 0
}

$outObj = [pscustomobject]@{
    schema    = 1
    fetchedAt = [DateTimeOffset]::UtcNow.ToString('o')
    sourcesOk = $okCount
    totalSrc  = $sources.Count
    items     = $sorted
}

$parent = Split-Path $CachePath -Parent
if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
$json = $outObj | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($CachePath, $json, [Text.UTF8Encoding]::new($false))
Write-Output ("NEWS_OK sources=" + $okCount + "/" + $sources.Count + " items=" + $sorted.Count)
