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
foreach ($n in $ast.FindAll({ param($n) ($n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-Sha256', 'Sync-Tree', 'Resolve-Branch', 'Test-ExeOwed') -or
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
}
