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
                    $sources += [pscustomobject]@{ id = $e.id; name = $e.name; kind = 'engine'; feedUrl = $e.feedUrl; url = $e.url; summaryFr = [string]$e.summaryFr }
                }
            }
        } catch {}
    }
    if (Test-Path -LiteralPath $modPath) {
        try {
            $mData = (Get-Content -LiteralPath $modPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
            foreach ($m in $mData.mods) {
                if ($m.feedUrl) {
                    $sources += [pscustomobject]@{ id = $m.id; name = $m.name; kind = 'mod'; feedUrl = $m.feedUrl; url = $m.url; summaryFr = [string]$m.summaryFr }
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

function Test-LikelyFrench {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $true }
    $t = $Text.Trim()
    # Pure version tags or code-like labels (e.g. "v1.1.1", "v0.2.0-rc.25") do not need translation.
    if ($t -match '^[vV]?\d+(?:\.\d+)+(?:[-._][a-zA-Z0-9.-]+)?$') { return $true }
    # Contains French diacritics and does not look predominantly English.
    if ($t -match '[\u00e0\u00e2\u00e7\u00e9\u00e8\u00ea\u00eb\u00ee\u00ef\u00f4\u00f9\u00fb\u0153\u00c0\u00c2\u00c7\u00c9\u00c8\u00ca\u00cb\u00ce\u00cf\u00d4\u00d9\u00db]' -and $t -notmatch '(?i)\b(the|with|fixed|added|updated|upgrading|removed|before|after|running|hotfix)\b') {
        return $true
    }
    return $false
}

function Test-ShouldTranslateTitle {
    param([string]$Title)
    if (Test-LikelyFrench $Title) { return $false }
    $t = $Title.Trim()
    # Keep plain "<ModName> <version>" titles untouched so proper names (e.g. Homestead, Brian's Boatworks) are not mangled.
    if ($t -match '[:(\u2014\u00b7]| - ') { return $true }
    $words = @($t -split '\s+' | Where-Object { $_ })
    return ($words.Count -gt 5)
}

function Parse-GoogleTranslateJson {
    param([string]$JsonText, [int]$ExpectedCount)
    $out = New-Object string[] $ExpectedCount
    if ([string]::IsNullOrWhiteSpace($JsonText) -or $ExpectedCount -le 0) { return ,$out }
    try {
        $parsed = $JsonText | ConvertFrom-Json
        if ($null -eq $parsed) { return ,$out }
        if ($ExpectedCount -eq 1) {
            $val = ''
            if ($parsed -is [string]) { $val = $parsed }
            elseif ($parsed -is [object[]] -and $parsed.Count -gt 0) {
                if ($parsed[0] -is [object[]] -and $parsed[0].Count -gt 0) { $val = [string]$parsed[0][0] }
                else { $val = [string]$parsed[0] }
            }
            $out[0] = (($val -replace '[\u00a0\u202f]', ' ') -replace '\s{2,}', ' ').Trim()
            return ,$out
        }
        if ($parsed -is [object[]]) {
            $lim = [Math]::Min($ExpectedCount, $parsed.Count)
            for ($i = 0; $i -lt $lim; $i++) {
                $el = $parsed[$i]
                $val = if ($el -is [object[]] -and $el.Count -gt 0) { [string]$el[0] } else { [string]$el }
                $out[$i] = (($val -replace '[\u00a0\u202f]', ' ') -replace '\s{2,}', ' ').Trim()
            }
        }
    } catch {}
    return ,$out
}

function Invoke-TranslateUrl {
    param([string]$Url)
    $u = [Uri]$Url
    $allowed = @('clients5.google.com', 'api.mymemory.translated.net')
    if ($u.Scheme -ne 'https' -or ($allowed -notcontains $u.Host.ToLowerInvariant())) { return '' }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl)) { return '' }
    $tmp = [IO.Path]::GetTempFileName()
    try {
        # Keep -A single-token (no spaces): PS 5.1 Start-Process joins -ArgumentList with spaces without quoting.
        $p = Start-Process -FilePath $curl -ArgumentList @(
            '-fsSL', '--max-time', '6', '--connect-timeout', '4',
            '-A', 'Mozilla/5.0',
            '-o', $tmp, $Url
        ) -WindowStyle Hidden -PassThru -Wait
        if ($p.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmp)) {
            return [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
        }
    } catch {} finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    return ''
}

function Translate-BatchToFrench {
    param([string[]]$Texts)
    $n = if ($Texts) { $Texts.Count } else { 0 }
    $results = New-Object string[] $n
    if ($n -eq 0) { return $results }
    $baseUrl = 'https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=en&tl=fr'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $gFails = 0
    $mmFails = 0
    $i = 0
    while ($i -lt $n) {
        if ($sw.Elapsed.TotalSeconds -gt 20) { break }
        $batchIdx = New-Object System.Collections.Generic.List[int]
        $url = $baseUrl
        while ($i -lt $n) {
            $enc = [Uri]::EscapeDataString([string]$Texts[$i])
            if ($batchIdx.Count -gt 0 -and ($url.Length + 3 + $enc.Length) -gt 1450) { break }
            $url += "&q=$enc"
            $batchIdx.Add($i)
            $i++
        }
        $allOk = $false
        if ($gFails -lt 2) {
            $raw = Invoke-TranslateUrl $url
            $parsed = Parse-GoogleTranslateJson -JsonText $raw -ExpectedCount $batchIdx.Count
            $okCount = 0
            for ($k = 0; $k -lt $batchIdx.Count; $k++) {
                if ($parsed[$k]) { $results[$batchIdx[$k]] = $parsed[$k]; $okCount++ }
            }
            if ($okCount -eq $batchIdx.Count) { $allOk = $true; $gFails = 0 }
            else { $gFails++ }
        }
        if (-not $allOk -and $mmFails -lt 2) {
            # Fallback per missing item via MyMemory HTTPS API (bounded by budget & circuit breaker).
            for ($k = 0; $k -lt $batchIdx.Count; $k++) {
                if ($sw.Elapsed.TotalSeconds -gt 20 -or $mmFails -ge 2) { break }
                $idx = $batchIdx[$k]
                if ($results[$idx]) { continue }
                $q = [Uri]::EscapeDataString([string]$Texts[$idx])
                $mmRaw = Invoke-TranslateUrl "https://api.mymemory.translated.net/get?q=$q&langpair=en|fr"
                $got = $false
                if ($mmRaw) {
                    try {
                        $mm = $mmRaw | ConvertFrom-Json
                        if ($mm.responseStatus -eq 200 -and $mm.responseData -and $mm.responseData.translatedText) {
                            $txt = [System.Net.WebUtility]::HtmlDecode([string]$mm.responseData.translatedText)
                            $results[$idx] = (($txt -replace '[\u00a0\u202f]', ' ') -replace '\s{2,}', ' ').Trim()
                            $got = $true
                        }
                    } catch {}
                }
                if ($got) { $mmFails = 0 } else { $mmFails++ }
            }
        }
    }
    return $results
}

if ($OfflineParseTest) {
    Write-Output 'NEWS_HELPER_LOADED'
    exit 0
}

# Load previous cache (used for TTL check AND to reuse already-translated French summaries)
$prevCache = $null
$prevTrans = @{}
if (Test-Path -LiteralPath $CachePath) {
    try {
        $prevCache = (Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if ($prevCache -and $prevCache.items) {
            foreach ($pit in $prevCache.items) {
                $pk = "$($pit.sourceId)|$($pit.version)|$($pit.title)|$($pit.summary)"
                if ($pit.titleFr -or $pit.summaryFr) {
                    $prevTrans[$pk] = [pscustomobject]@{ titleFr = [string]$pit.titleFr; summaryFr = [string]$pit.summaryFr }
                }
            }
        }
    } catch {}
}

# Check cache freshness unless -Force (require schema >= 2 so old English-only caches auto-refresh)
if (-not $Force -and $prevCache -and ([int]$prevCache.schema -ge 2) -and $prevCache.fetchedAt) {
    try {
        $age = ([DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse($prevCache.fetchedAt)).TotalHours
        if ($age -lt $MaxAgeHours -and $prevCache.items -and $prevCache.items.Count -gt 0) {
            Write-Output ("CACHE_FRESH items=" + $prevCache.items.Count + " age_h=" + [Math]::Round($age, 1))
            exit 0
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

# Translate English release titles & summaries into cached French fields (titleFr / summaryFr).
$srcMap = @{}
foreach ($s in $sources) { $srcMap[[string]$s.id] = $s }

$toTranslate = New-Object System.Collections.Generic.List[string]
$slotMeta    = New-Object System.Collections.Generic.List[object]
$itemFr      = @{}
for ($idx = 0; $idx -lt $sorted.Count; $idx++) {
    $it = $sorted[$idx]
    $pk = "$($it.sourceId)|$($it.version)|$($it.title)|$($it.summary)"
    $tFr = ''
    $sFr = ''
    if ($prevTrans.ContainsKey($pk)) {
        $tFr = $prevTrans[$pk].titleFr
        $sFr = $prevTrans[$pk].summaryFr
    } else {
        $rawTitle = [string]$it.title
        $rawSum   = [string]$it.summary
        if ([string]$it.sourceId -eq 'darner-liquid') {
            $tFr = $rawTitle -replace 'Darner Liquid Optimized', ('Darner Liquid Optimis' + [char]0x00e9)
            $sFr = $rawSum   -replace 'Darner Liquid Optimized', ('Darner Liquid Optimis' + [char]0x00e9)
        } else {
            if (-not (Test-ShouldTranslateTitle $rawTitle)) {
                $tFr = $rawTitle
            } else {
                $slotMeta.Add([pscustomobject]@{ idx = $idx; field = 'titleFr' })
                $toTranslate.Add($rawTitle)
            }
            # Ignore trivial summaries that just repeat a short title/version (e.g. "VISE v0.9.5") so catalog summaryFr is used.
            $meaningfulSum = ($rawSum.Length -ge 25 -and ($rawSum.Trim() -ne $rawTitle.Trim()))
            if ($meaningfulSum) {
                if (Test-LikelyFrench $rawSum) {
                    $sFr = $rawSum
                } else {
                    $slotMeta.Add([pscustomobject]@{ idx = $idx; field = 'summaryFr' })
                    $toTranslate.Add($rawSum)
                }
            }
        }
    }
    $itemFr[$idx] = @{ titleFr = $tFr; summaryFr = $sFr }
}

if ($toTranslate.Count -gt 0) {
    $translated = Translate-BatchToFrench -Texts ($toTranslate.ToArray())
    for ($k = 0; $k -lt $slotMeta.Count; $k++) {
        $m = $slotMeta[$k]
        if ($translated[$k]) { $itemFr[$m.idx][$m.field] = $translated[$k] }
    }
}

$enriched = @()
for ($idx = 0; $idx -lt $sorted.Count; $idx++) {
    $it = $sorted[$idx]
    $tFr = [string]$itemFr[$idx].titleFr
    if (-not $tFr) { $tFr = [string]$it.title }
    $sFr = [string]$itemFr[$idx].summaryFr
    if (-not $sFr -and $srcMap.ContainsKey([string]$it.sourceId)) {
        $sFr = [string]$srcMap[[string]$it.sourceId].summaryFr
    }
    $enriched += [pscustomobject]@{
        sourceId   = $it.sourceId
        sourceName = $it.sourceName
        kind       = $it.kind
        version    = $it.version
        title      = $it.title
        titleFr    = $tFr
        published  = $it.published
        summary    = $it.summary
        summaryFr  = $sFr
        url        = $it.url
    }
}

$outObj = [pscustomobject]@{
    schema    = 2
    fetchedAt = [DateTimeOffset]::UtcNow.ToString('o')
    sourcesOk = $okCount
    totalSrc  = $sources.Count
    items     = $enriched
}

$parent = Split-Path $CachePath -Parent
if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
$json = $outObj | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($CachePath, $json, [Text.UTF8Encoding]::new($false))
Write-Output ("NEWS_OK sources=" + $okCount + "/" + $sources.Count + " items=" + $sorted.Count)
