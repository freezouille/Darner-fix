# Tests for scripts\update.ps1: how a new commit's files go over a Darner folder (Sync-Tree), without the network.
# What a player changed is kept aside, files that are not the repository's are never touched, and copied files
# are dated now so cargo rebuilds from them.
#
#   Invoke-Pester .\scripts\tests\update.Tests.ps1      (Pester 3.4, as Windows ships it, or later 3.x/4.x)
#
# ASCII only.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'update.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($script, [ref]$tokens, [ref]$errors)
foreach ($n in $ast.FindAll({ param($n) ($n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-Sha256', 'Sync-Tree', 'Resolve-Branch', 'Test-RunModeExe', 'Test-ExeOwed', 'Test-ValidPe', 'Build-LauncherExe', 'Sync-DesktopShortcut', 'Format-UpdateCheckLine', 'Get-MediaCatalog', 'Get-MissingMediaFiles', 'Format-MediaLabel') -or
            ($n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$BuildInputs') }, $false)) {
    . ([scriptblock]::Create($n.Extent.Text))
}

$root = Join-Path ([IO.Path]::GetTempPath()) 'darner-update-tests'
function Set-Files([string]$dir, [hashtable]$files) {
    foreach ($k in $files.Keys) {
        $p = Join-Path $dir $k
        New-Item -ItemType Directory -Force (Split-Path $p -Parent) | Out-Null
        [IO.File]::WriteAllText($p, $files[$k])
    }
}
function Get-Text([string]$p) { if (Test-Path -LiteralPath $p) { [IO.File]::ReadAllText($p) } else { $null } }

Describe 'a commit over a Darner folder' {
    $old = [datetime]'2020-01-01'
    BeforeEach {
        Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
        Set-Files "$root\v1" @{ 'same.txt' = 'same'; 'crates\a\src\lib.rs' = 'v1'; 'gone.txt' = 'gone'; 'gone-edited.txt' = 'gone'; 'edited.txt' = 'v1' }
        Set-Files "$root\v2" @{ 'same.txt' = 'same'; 'crates\a\src\lib.rs' = 'v2'; 'edited.txt' = 'v2'; 'scripts\new.ps1' = 'new' }
        Set-Files "$root\here" @{ 'same.txt' = 'same'; 'crates\a\src\lib.rs' = 'v1'; 'gone.txt' = 'gone'; 'gone-edited.txt' = 'mine'; 'edited.txt' = 'mine'
            'darner.toml' = 'mine'; 'target\fast\darner.exe' = 'exe' }
        foreach ($f in Get-ChildItem "$root\here" -Recurse -File) { $f.LastWriteTime = $old }
    }
    AfterEach { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'first update (no record): replaces what differs, keeps a copy of it, touches nothing else' {
        $r = Sync-Tree "$root\v2" "$root\here" $null "$root\backup"
        Get-Text "$root\here\crates\a\src\lib.rs" | Should Be 'v2'
        Get-Text "$root\here\edited.txt" | Should Be 'v2'
        Get-Text "$root\here\scripts\new.ps1" | Should Be 'new'
        # Not the repository's (or unknown before a first record): left as they are.
        Get-Text "$root\here\gone.txt" | Should Be 'gone'
        Get-Text "$root\here\darner.toml" | Should Be 'mine'
        Get-Text "$root\here\target\fast\darner.exe" | Should Be 'exe'
        Get-Text "$root\backup\edited.txt" | Should Be 'mine'
        Get-Text "$root\backup\crates\a\src\lib.rs" | Should Be 'v1'
        (@($r.Changed) | Sort-Object) -join ',' | Should Be 'crates\a\src\lib.rs,edited.txt,scripts\new.ps1'
        (Get-Item "$root\here\same.txt").LastWriteTime | Should Be $old
        (Get-Item "$root\here\crates\a\src\lib.rs").LastWriteTime -gt (Get-Date).AddMinutes(-1) | Should Be $true
        $r.Files['edited.txt'] | Should Be (Get-Sha256 "$root\v2\edited.txt")
    }

    It 'next update: keeps only what was changed on this PC, removes what the repository removed' {
        $rec = @{}
        foreach ($f in Get-ChildItem "$root\v1" -Recurse -File) { $rec[$f.FullName.Substring("$root\v1\".Length)] = Get-Sha256 $f.FullName }
        $r = Sync-Tree "$root\v2" "$root\here" $rec "$root\backup"
        Get-Text "$root\here\edited.txt" | Should Be 'v2'
        Test-Path "$root\here\gone.txt" | Should Be $false
        Test-Path "$root\here\gone-edited.txt" | Should Be $false
        Get-Text "$root\here\darner.toml" | Should Be 'mine'
        Get-Text "$root\here\target\fast\darner.exe" | Should Be 'exe'
        (@(Get-ChildItem "$root\backup" -Recurse -File | ForEach-Object { $_.FullName.Substring("$root\backup\".Length) }) | Sort-Object) -join ',' | Should Be 'edited.txt,gone-edited.txt'
        Get-Text "$root\backup\gone-edited.txt" | Should Be 'mine'
        @($r.Kept).Count | Should Be 2
    }

    It 'rebuilds darner.exe only for what it is built from' {
        @('crates\a\src\lib.rs', 'apps\darner\build.rs', 'Cargo.lock', 'locales\fr.json', 'rust-toolchain.toml') | Where-Object { $_ -notmatch $BuildInputs } | Should BeNullOrEmpty
        @('scripts\launcher.ps1', 'locales\launcher\fr.json', 'docs\launcher.md', 'README.md') | Where-Object { $_ -match $BuildInputs } | Should BeNullOrEmpty
    }
}

Describe 'the channel (main or beta)' {
    It 'takes the one asked for, main or beta only' {
        Resolve-Branch 'beta' $null | Should Be 'beta'
        Resolve-Branch 'main' @{ branch = 'beta' } | Should Be 'main'
        { Resolve-Branch 'feat/anything' $null } | Should Throw
    }
    It 'keeps the last update''s channel, main before the first one or for an unknown one' {
        Resolve-Branch '' @{ branch = 'beta' } | Should Be 'beta'
        Resolve-Branch '' $null | Should Be 'main'
        Resolve-Branch '' @{ branch = '' } | Should Be 'main'
        Resolve-Branch '' @{ branch = 'feat/x' } | Should Be 'main'
    }
}

Describe 'darner.exe from GitHub''s build' {
    $rb = @{ sha = ('a' * 40); sha256 = ('B' * 64); url = 'https://github.com/freezouille/Darner-fix/releases/download/latest-main/darner.exe' }
    It 'is taken in a folder without a build of its own, when it is not the one already there' {
        Test-ExeOwed $rb '' '' | Should Be $true
        Test-ExeOwed $rb '' ('C' * 64) | Should Be $true
        Test-ExeOwed $rb '' ('B' * 64) | Should Be $false
    }
    It 'never replaces a build of this source, and nothing happens without a release' {
        Test-ExeOwed $rb 'release' '' | Should Be $false
        Test-ExeOwed $rb 'fast' ('C' * 64) | Should Be $false
        Test-ExeOwed $null '' '' | Should Be $false
    }
    It 'handles 48 MB gtahub v2026.12.17+ releases without blocking upgrades or allowing github downgrades' {
        $d = Join-Path $root 'exe-mode'
        New-Item -ItemType Directory -Force $d | Out-Null
        try {
            $playExe = Join-Path $d 'play.exe'
            $runExe = Join-Path $d 'run48.exe'
            [IO.File]::WriteAllText($playExe, 'MZ.DARNER_POOL_SMALL.legacy')
            [IO.File]::WriteAllText($runExe, 'MZ.DARNER_UPSCALER.DARNER_FRAME_GENERATION.modern')
            $now = [datetimeoffset]::UtcNow
            $rbGta48 = @{ source = 'gtahub'; tag = 'v2026.12.18.02'; sha = ''; sha256 = ''; size = 48MB; built = $now.AddHours(-6) }
            $rbGh20 = @{ source = 'github'; tag = 'latest-main'; sha = ('a' * 40); sha256 = ('D' * 64); size = 20MB; built = $now }
            # Legacy play-mode exe must upgrade to 48 MB gtahub release even if local timestamp is newer than release.
            Test-ExeOwed $rbGta48 '' ('1' * 64) $playExe $null | Should Be $true
            # Tracked v2026.12.16.03 (315 MB) upgrades to v2026.12.18.02 (48 MB).
            Test-ExeOwed $rbGta48 '' ('1' * 64) $runExe @{ source = 'gtahub'; tag = 'v2026.12.16.03'; sha256 = ('1' * 64) } | Should Be $true
            # GitHub 20 MB fallback must NEVER downgrade a 48 MB run-mode exe even without oldExe manifest.
            Test-ExeOwed $rbGh20 '' ('1' * 64) $runExe $null | Should Be $false
            # Curated github-liquid 50 MB build upgrades a tracked gtahub v2026.12.18.02 exe and skips once SHA matches.
            $rbLiq50 = @{ source = 'github-liquid'; tag = 'v2026.12.19-nolan-opti'; sha = ('2' * 40); sha256 = ('E' * 64); size = 50MB; built = $now }
            Test-ExeOwed $rbLiq50 '' ('1' * 64) $runExe @{ source = 'gtahub'; tag = 'v2026.12.18.02'; sha256 = ('1' * 64) } | Should Be $true
            Test-ExeOwed $rbLiq50 '' ('E' * 64) $runExe @{ source = 'github-liquid'; tag = 'v2026.12.19-nolan-opti'; sha256 = ('E' * 64) } | Should Be $false
        } finally { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Sync-DesktopShortcut migration for existing and new standalone installs' {
    It 'upgrades existing .cmd shortcut to Launcher-GTA-VI.exe with embedded icon and creates one once when missing' {
        $d = Join-Path $root 'sc-test'
        $app = Join-Path $d 'app'
        $desk = Join-Path $d 'desk'
        New-Item -ItemType Directory -Force $app, $desk | Out-Null
        try {
            $exe = Join-Path $app 'Launcher-GTA-VI.exe'
            $cmd = Join-Path $app 'Launcher-GTA-VI.cmd'
            [IO.File]::WriteAllText($exe, 'MZ')
            [IO.File]::WriteAllText($cmd, '@echo off')
            $sh = New-Object -ComObject WScript.Shell

            # Case 1: existing shortcut pointing to .cmd gets upgraded to .exe + embedded icon
            $oldLnk = Join-Path $desk 'Launcher GTA VI.lnk'
            $sc = $sh.CreateShortcut($oldLnk)
            $sc.TargetPath = $cmd
            $sc.WorkingDirectory = $app
            $sc.IconLocation = (Join-Path $app 'apps\darner\darner.ico')
            $sc.Save()

            $r1 = Sync-DesktopShortcut $app $desk -CreateIfMissing
            $r1.Upgraded | Should Be 1
            $r1.Created | Should Be $false
            $scAfter = $sh.CreateShortcut($oldLnk)
            $scAfter.TargetPath | Should Be $exe
            $scAfter.IconLocation | Should Be "$exe,0"

            # Case 2: running again leaves it alone with no duplicate
            $r2 = Sync-DesktopShortcut $app $desk -CreateIfMissing
            $r2.Upgraded | Should Be 0
            $r2.Created | Should Be $false
            @(Get-ChildItem -LiteralPath $desk -Filter '*.lnk').Count | Should Be 1

            # Case 3: fresh desktop without shortcut creates "Launcher GTA VI.lnk" when -CreateIfMissing
            Remove-Item -LiteralPath $oldLnk -Force
            $r3 = Sync-DesktopShortcut $app $desk -CreateIfMissing
            $r3.Created | Should Be $true
            (Test-Path -LiteralPath $oldLnk -PathType Leaf) | Should Be $true
            ($sh.CreateShortcut($oldLnk)).TargetPath | Should Be $exe
        } finally { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'builds Launcher-GTA-VI.exe locally from scripts\LauncherStub.cs and apps\darner\launcher-gtavi.ico' {
        $d = Join-Path $root 'stub-build'
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        New-Item -ItemType Directory -Force (Join-Path $d 'scripts'), (Join-Path $d 'apps\darner') | Out-Null
        try {
            Copy-Item -LiteralPath (Join-Path $repoRoot 'scripts\LauncherStub.cs') -Destination (Join-Path $d 'scripts\LauncherStub.cs') -Force
            Copy-Item -LiteralPath (Join-Path $repoRoot 'apps\darner\launcher-gtavi.ico') -Destination (Join-Path $d 'apps\darner\launcher-gtavi.ico') -Force
            (Build-LauncherExe $d) | Should Be $true
            $built = Join-Path $d 'Launcher-GTA-VI.exe'
            (Test-Path -LiteralPath $built -PathType Leaf) | Should Be $true
            (Test-ValidPe $built) | Should Be $true
            ((Get-Item -LiteralPath $built).Length -gt 100KB) | Should Be $true
        } finally { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'formats separate launcher fix vs optional engine check lines cleanly' {
        (Format-UpdateCheckLine $true $false $false 'abc1234' 'fix UI' 'v1.0') | Should Be 'New: abc1234 (fix UI)'
        (Format-UpdateCheckLine $true $false $true  'abc1234' 'fix UI' 'v2026.12.20-nolan-opti') | Should Be 'New: abc1234 (fix UI) | Engine: v2026.12.20-nolan-opti'
        (Format-UpdateCheckLine $false $false $true 'abc1234' 'fix UI' 'v2026.12.20-nolan-opti') | Should Be 'Engine: v2026.12.20-nolan-opti'
        (Format-UpdateCheckLine $false $false $false 'abc1234' 'fix UI' '') | Should Be ''
        (Format-UpdateCheckLine $false $false $false 'abc1234' 'fix UI' '' 'v2 (16, 70 MB)') | Should Be 'Media: v2 (16, 70 MB)'
        (Format-UpdateCheckLine $true  $false $false 'abc1234' 'fix UI' '' 'v2 (16, 70 MB)') | Should Be 'New: abc1234 (fix UI) | Media: v2 (16, 70 MB)'
    }

    It 'validates Cloudflare media catalog, detects missing/pending files, and blocks traversal names' {
        $d = Join-Path $root 'media-sync'
        New-Item -ItemType Directory -Force (Join-Path $d 'catalogs'), (Join-Path $d 'theme') | Out-Null
        try {
            $okCat = '{"manifestUrl":"https://darner-media.pages.dev/media-pack.json","baseUrl":"https://darner-media.pages.dev","allowedHost":"darner-media.pages.dev"}'
            [IO.File]::WriteAllText((Join-Path $d 'catalogs\media.json'), $okCat)
            $cat = Get-MediaCatalog $d
            $cat.allowedHost | Should Be 'darner-media.pages.dev'

            # Reject HTTP or mismatched host
            [IO.File]::WriteAllText((Join-Path $d 'catalogs\media.json'), '{"manifestUrl":"http://darner-media.pages.dev/media-pack.json","baseUrl":"https://darner-media.pages.dev","allowedHost":"darner-media.pages.dev"}')
            (Get-MediaCatalog $d) | Should Be $null

            # Prepare one matching file, one matching .pending file, one missing file, and one traversal entry
            $f1 = Join-Path $d 'theme\music-05-rhyno.mp3'
            $f2 = Join-Path $d 'theme\bg-00-auto-reel.mp4.pending'
            [IO.File]::WriteAllText($f1, 'rhyno-audio')
            [IO.File]::WriteAllText($f2, 'reel-video')
            $h1 = (Get-Sha256 $f1).ToLowerInvariant()
            $h2 = (Get-Sha256 $f2).ToLowerInvariant()
            $h3 = ('a' * 64)
            $mp = [pscustomobject]@{
                version = 3
                files = @(
                    [pscustomobject]@{ name = 'music-05-rhyno.mp3'; size = (Get-Item $f1).Length; sha256 = $h1; path = 'theme/music-05-rhyno.mp3' },
                    [pscustomobject]@{ name = 'bg-00-auto-reel.mp4'; size = (Get-Item $f2).Length; sha256 = $h2; parts = @('theme/bg-00-auto-reel.mp4.part1') },
                    [pscustomobject]@{ name = 'fonts/BebasNeue-Regular.ttf'; size = 1234; sha256 = $h3; path = 'theme/fonts/BebasNeue-Regular.ttf' },
                    [pscustomobject]@{ name = 'mods/vicetwice.jpg'; size = 567; sha256 = $h3; path = 'theme/mods/vicetwice.jpg' },
                    [pscustomobject]@{ name = 'scripts/evil.ps1'; size = 100; sha256 = $h3; path = 'theme/scripts/evil.ps1' },
                    [pscustomobject]@{ name = '../evil.exe'; size = 100; sha256 = $h3; path = 'theme/../evil.exe' }
                )
            }
            $miss = Get-MissingMediaFiles $d $mp
            $miss.Items.Count | Should Be 2
            (($miss.Items | ForEach-Object name) -join ',') | Should Be 'fonts/BebasNeue-Regular.ttf,mods/vicetwice.jpg'
            $miss.Bytes | Should Be 1801
        } finally { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
