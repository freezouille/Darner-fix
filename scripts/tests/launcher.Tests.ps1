# Tests for scripts\launcher.ps1: which of NVIDIA's, AMD's and Microsoft's files each graphics card is offered,
# against what darner.exe does with that card (apps\darner\src\play.rs: dlss_framegen_card, amd_fsr4_card).
# Only the launcher's functions are loaded (no window, nothing read from this PC).
#
#   Invoke-Pester .\scripts\tests\launcher.Tests.ps1      (Pester 3.4, as Windows ships it, or later 3.x/4.x)
#
# ASCII only.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$launcher = Join-Path (Split-Path -Parent $here) 'launcher.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($launcher, [ref]$tokens, [ref]$errors)
$wanted = 'Get-IntOr', 'Get-RtxGeneration','Test-DlssPossible', 'Get-AutoProfile', 'Get-Profile', 'Get-CardKind', 'Get-Components', 'Get-MissingComponents',
    'Read-KeyFile', 'Get-SavedRt', 'Get-KnownSwitches', 'Test-WholeName', 'Get-DarnerCliMode', 'Test-HasSaves', 'Get-DataDir', 'Set-EnvValue', 'Set-StartEnvironment',
    'Get-ExtraSwitches', 'Get-PreloadKey', 'Get-Packs', 'Get-Workers', 'Get-TextureRoom', 'Get-RunEnvironment', 'Get-Plan', 'Format-Command',
    'Save-NamedConfig', 'Use-NamedConfig', 'Remove-NamedConfig', 'Get-BuiltinPresets', 'Get-RunAnalysis', 'Format-Num', 'Format-Analysis', 'Update-FromRun', 'ConvertTo-Double', 'Get-Median', 'ConvertFrom-NvProfileStatus', 'Get-NvHeapMB',
    'ConvertFrom-MenuItems', 'Test-MenuRows', 'Read-RestartWord', 'Get-ShaderCacheParts', 'Get-ProfileRows', 'Get-Channel',
    'Test-File', 'Find-Dlss5', 'Find-Sdl3', 'Get-DarnerModsDir', 'Get-FeaturedMods', 'Find-Homestead', 'Find-SameSky', 'Get-InstalledMods', 'Set-ModEnabled', 'Find-WorkshopToolFile', 'Resolve-WorkshopModPaths', 'Get-WorkshopModState', 'Set-WorkshopModEnabled', 'Get-EngineRuntimeDir', 'Resolve-EngineDirectExe', 'Test-EngineReadyForDirectLaunch', 'Sync-WorkshopModsToEngine', 'Get-FullscreenCanvasWidth', 'Get-DstorageCacheDir', 'Get-CrashDiagnosis', 'Invoke-WorkshopModPreset', 'Get-ModPresetShortMap', 'Get-PresetCrc4', 'Export-ModPresetCode', 'Import-ModPresetCode', 'Get-PowerPlanName', 'Format-SceneLabel', 'Format-TrackLabel', 'Get-ThemeDir', 'Get-ThemeTracks', 'Get-SceneMood', 'Test-GameFolder', 'Test-GameRpfPack', 'Get-RecommendedEngineId', 'Get-WorkshopCatalog', 'Normalize-VersionTag', 'Get-LatestFeedEntry', 'Get-LatestFeedVersion', 'Test-WorkshopItemHasUpdate', 'Parse-UpdateCheckLine', 'Export-SupportZip', 'Get-GuidedTourSteps', 'Find-Darner', 'Get-RunLogs'
foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name }, $false)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}
function T([string]$key) { $key }
$vhome = Join-Path ([IO.Path]::GetTempPath()) 'launcher-tests-home'
$script:DarnerExe = 'C:\nowhere\darner.exe'
$settingsFile = Join-Path $vhome 'darner-settings.txt'
$inv = [Globalization.CultureInfo]::InvariantCulture
$WorldDraws = 5000
$script:RunCache = @{}
$CommitComfortGB = 32
$CommitTightGB = 26
$ShaderKeySwitches = ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq '$ShaderKeySwitches' }, $false) | Select-Object -First 1).Right.Extent.Text.Trim("'")

function New-Pc([string]$name, [string]$vendor, [switch]$Windows10) {
    [pscustomobject]@{ Gpu = @{ Name = $name; Vendor = $vendor }; Rtx = (Get-RtxGeneration $name); Rig = $null; Tier = 1; Height = 1080; Hags = $true
        Windows10 = [bool]$Windows10; Agility = $null; DlssFiles = $false; DlssFg = $false; DlssPartial = $false
        FsrFiles = $false; FsrUpscaler = $false; FsrPartial = $false; HwRt = ((Get-RtxGeneration $name) -ge 20) }
}

# What the window offers before JOUER on a PC with none of the files.
function Get-Asked($pc) { (@(Get-MissingComponents $pc | ForEach-Object Id) | Sort-Object) -join ',' }

Describe 'files offered for each graphics card' {
    $script:State = @{ auto = $true; installSkip = @{} }
    $cases = @(
        @('NVIDIA GeForce RTX 4070 SUPER', 'NVIDIA', 'rtx_fg', 'dlss'),
        @('NVIDIA GeForce RTX 5090 Laptop GPU', 'NVIDIA', 'rtx_fg', 'dlss'),
        @('NVIDIA RTX 2000 Ada Generation', 'NVIDIA', 'rtx_fg', 'dlss'),
        @('NVIDIA RTX PRO 6000 Blackwell Workstation Edition', 'NVIDIA', 'rtx_fg', 'dlss'),
        @('NVIDIA GeForce RTX 3060', 'NVIDIA', 'rtx', 'dlss,fsr'),
        @('NVIDIA GeForce RTX 2060 SUPER', 'NVIDIA', 'rtx', 'dlss,fsr'),
        @('NVIDIA RTX A4500', 'NVIDIA', 'rtx', 'dlss,fsr'),
        @('NVIDIA GeForce GTX 1660 SUPER', 'NVIDIA', 'nvidia', ''),
        @('AMD Radeon RX 6600', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon(TM) RX 6600 XT', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon RX 7900 XTX', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon RX 9070 XT', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon(TM) 8060S Graphics', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon 890M Graphics', 'AMD', 'amd_fsr4', 'fsr'),
        @('AMD Radeon RX 5700 XT', 'AMD', 'amd', ''),
        @('Radeon RX 580 Series', 'AMD', 'amd', ''),
        @('AMD Radeon(TM) Graphics', 'AMD', 'amd', ''),
        @('Intel(R) Arc(TM) A770 Graphics', 'Intel', 'intel', ''),
        @('Intel(R) UHD Graphics 630', 'Intel', 'intel', ''),
        @('Microsoft Basic Render Driver', 'other', 'other', '')
    )
    foreach ($c in $cases) {
        It "$($c[0]): $($c[2]), asks for [$($c[3])]" {
            $pc = New-Pc $c[0] $c[1]
            Get-CardKind $pc | Should Be $c[2]
            Get-Asked $pc | Should Be $c[3]
        }
    }

    It 'lists only pinned runtimes and opt-in mods (never auto-asked)' {
        $comps = @(Get-Components (New-Pc 'NVIDIA GeForce RTX 3080 Ti' 'NVIDIA' -Windows10))
        (($comps | ForEach-Object Script) -join ',') | Should Be 'get-nvidia-sdks.ps1,get-amd-fsr.ps1,get-d3d12.ps1,get-sdl3.ps1,get-homestead.ps1,get-samesky.ps1,get-dws.ps1,get-jfcontrols.ps1'
        foreach ($opt in 'homestead', 'samesky', 'dws', 'jfcontrols') {
            $c = $comps | Where-Object Id -eq $opt
            $c.Useful | Should Be $false
            $c.Required | Should Be $false
        }
    }

    It 'needs the D3D12 runtime on Windows 10, whatever the card' {
        Get-Asked (New-Pc 'Intel(R) Arc(TM) A770 Graphics' 'Intel' -Windows10) | Should Be 'd3d12'
        Get-Asked (New-Pc 'NVIDIA GeForce RTX 4070' 'NVIDIA' -Windows10) | Should Be 'd3d12,dlss'
    }

    It 'asks for nothing once the files are there' {
        $pc = New-Pc 'NVIDIA GeForce RTX 3060' 'NVIDIA'
        $pc.DlssFiles = $true; $pc.DlssFg = $true; $pc.FsrFiles = $true; $pc.FsrUpscaler = $true
        Get-Asked $pc | Should Be ''
    }

    It 'does not ask again after a No, until installed by hand' {
        $script:State.installSkip = @{ fsr = $true }
        try { Get-Asked (New-Pc 'AMD Radeon RX 6600' 'AMD') | Should Be '' }
        finally { $script:State.installSkip = @{} }
    }

    It "asks for AMD's files on any card once FSR is picked by hand" {
        $script:State = @{ auto = $false; installSkip = @{}; profile = @{ fgType = 'fsr4'; fg = 2 } }
        try { Get-Asked (New-Pc 'NVIDIA GeForce GTX 1660 SUPER' 'NVIDIA') | Should Be 'fsr' }
        finally { $script:State = @{ auto = $true; installSkip = @{} } }
    }
}
Describe 'what adapts to the PC, the build and the player' {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('launcher-tests-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $vhome = Join-Path $tmp 'home'
    New-Item -ItemType Directory -Force $vhome | Out-Null
    $settingsFile = Join-Path $vhome 'darner-settings.txt'

    It 'keeps the ray tracing chosen in F1 in auto-config, never turns it on by itself, and only where DXR 1.1 is' {
        $script:State = @{ auto = $true; installSkip = @{} }
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        Remove-Item -LiteralPath $settingsFile -ErrorAction SilentlyContinue
        (Get-AutoProfile $pc).rt | Should Be 'off'
        Set-Content -LiteralPath $settingsFile -Value "DARNER_HW_RT=1"
        (Get-AutoProfile $pc).rt | Should Be 'hardware'
        $pc.Rig = @{ Set = @{ DARNER_MENU_RT = 'off' } }
        (Get-AutoProfile $pc).rt | Should Be 'off'
        $pc.Rig = $null
        Set-Content -LiteralPath $settingsFile -Value "DARNER_MENU_RT=software"
        (Get-AutoProfile $pc).rt | Should Be 'software'
        Set-Content -LiteralPath $settingsFile -Value "DARNER_HW_RT=1"
        (Get-AutoProfile (New-Pc 'NVIDIA GeForce GTX 1660 SUPER' 'NVIDIA')).rt | Should Be 'off'
        Remove-Item -LiteralPath $settingsFile -ErrorAction SilentlyContinue
    }

    It 'turns off what a configuration saved on another PC asks and this one cannot run' {
        $script:State = @{ auto = $false; installSkip = @{}; profile = @{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 4; fgType = 'auto'; fps = 30; rt = 'hardware' } }
        $p = Get-Profile (New-Pc 'AMD Radeon RX 5700 XT' 'AMD')
        $p.rt | Should Be 'off'
        $p.dlss | Should Be 'off'
        $p.fg | Should Be 0
        $p.fps | Should Be 30
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'; $pc.DlssFiles = $true
        $p = Get-Profile $pc
        ($p.rt, $p.dlss, $p.fg) -join ',' | Should Be 'hardware,quality,2'
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'knows which switches a darner.exe has from its bytes' {
        $exe = Join-Path $tmp 'darner.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ..DARNER_POOL_SMALLDARNER_HOST_FLOAT..x"))
        $script:KnownCache = $null
        $k = Get-KnownSwitches $exe @('DARNER_POOL_SMALL', 'DARNER_HOST_FLOAT', 'DARNER_SAMPLE_GRAD')
        ($k['DARNER_POOL_SMALL'], $k['DARNER_HOST_FLOAT'], $k['DARNER_SAMPLE_GRAD']) -join ',' | Should Be 'True,True,False'
        # A rebuild is read again.
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ..DARNER_SAMPLE_GRAD....x"))
        (Get-Item -LiteralPath $exe).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes(1)
        (Get-KnownSwitches $exe @('DARNER_SAMPLE_GRAD'))['DARNER_SAMPLE_GRAD'] | Should Be $true
        # No darner.exe: nothing is left out.
        (Get-KnownSwitches (Join-Path $tmp 'none.exe') @('DARNER_X'))['DARNER_X'] | Should Be $true
        # A longer switch does not make a shorter one known; the next name right after it still ends it.
        Test-WholeName 'xDARNER_HW_RT_LIFTy' 'DARNER_HW_RT' | Should Be $false
        Test-WholeName 'DARNER_HW_RT_LIFTDARNER_HW_RTDARNER_THIN' 'DARNER_HW_RT' | Should Be $true
        Test-WholeName 'aDARNER_HW_RT' 'DARNER_HW_RT' | Should Be $true
    }

    It 'keeps software ray tracing in the shaders, and drops a hardware switch where the card has none' {
        $exe = Join-Path $tmp 'rt.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ.DARNER_RT_HARDWARE.DARNER_HW_RT.DARNER_POOL_SMALL."))
        $script:DarnerExe = $exe; $script:KnownCache = $null; $script:PreloadKey = 'k'
        $script:State = @{ auto = $false; installSkip = @{}; packs = @{}; extra = 'DARNER_HW_RT=1'; adjust = @{}
            profile = @{ console = 'series-x'; res = '1440'; dlss = 'off'; fg = 0; fgType = 'auto'; fps = 30; rt = 'software' } }
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 24 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc.Gpu.BudgetMB = 15280; $pc.Gpu.Vendor = 'NVIDIA'
        $plan = Get-Plan $pc 'C:\g\game.exe' $exe
        # DXR 1.1 here: the extra stays, and play.rs would turn the F1 builder into hardware without this.
        $plan.Set['DARNER_HW_RT'] | Should Be '1'
        $plan.Set['DARNER_RT_HARDWARE'] | Should Be $null
        $script:State.extra = ''
        $plan = Get-Plan $pc 'C:\g\game.exe' $exe
        $plan.Set['DARNER_RT_HARDWARE'] | Should Be '0'
        # No DXR 1.1: a hardware switch from a configuration made elsewhere is left out, and nothing replaces it.
        $pc.HwRt = $false
        $script:State.extra = 'DARNER_HW_RT=1'
        $plan = Get-Plan $pc 'C:\g\game.exe' $exe
        $plan.Set.Contains('DARNER_HW_RT') | Should Be $false
        $plan.Set.Contains('DARNER_RT_HARDWARE') | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null; $script:PreloadKey = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'shows the ray tracing guard with ray tracing on only, never ticked by itself, greyed where the build lacks it' {
        $exe = Join-Path $tmp 'guard.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ.DARNER_HW_RT_REFIT_BUILT.DARNER_POOL_SMALL."))
        $script:DarnerExe = $exe; $script:KnownCache = $null
        $script:State = @{ auto = $true; installSkip = @{}; packs = @{}; adjust = @{} }
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 24 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc.Gpu.BudgetMB = 15280
        @(Get-Packs $pc @{ fg = 0; rt = 'off' } | Where-Object Id -eq 'rtsafe').Count | Should Be 0
        $g = Get-Packs $pc @{ fg = 0; rt = 'hardware' } | Where-Object Id -eq 'rtsafe'
        $g.Usable | Should Be $true
        $g.On | Should Be $false
        $g.Set['DARNER_HW_RT_REFIT_BUILT'] | Should Be '1'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ.DARNER_POOL_SMALL."))
        (Get-Item -LiteralPath $exe).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes(1)
        (Get-Packs $pc @{ fg = 0; rt = 'software' } | Where-Object Id -eq 'rtsafe').Usable | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'shows the beta fixes on the beta channel only, ticked there, greyed where the build lacks them' {
        $exe = Join-Path $tmp 'beta.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ.DARNER_HW_RT_INPLACE_BARRIERS.DARNER_REBAR_POOLS.DARNER_POOL_SMALL."))
        $script:DarnerExe = $exe; $script:KnownCache = $null
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 24 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc.Gpu.BudgetMB = 15280
        $script:State = @{ auto = $true; installSkip = @{}; packs = @{}; adjust = @{} }
        Get-Channel | Should Be 'main'
        @(Get-Packs $pc @{ fg = 2; rt = 'hardware' } | Where-Object Id -eq 'beta').Count | Should Be 0
        $script:State.channel = 'feat/x'
        Get-Channel | Should Be 'main'
        $script:State.channel = 'beta'
        $b = Get-Packs $pc @{ fg = 2; rt = 'hardware' } | Where-Object Id -eq 'beta'
        $b.On | Should Be $true
        $b.Set['DARNER_HW_RT_INPLACE_BARRIERS'] | Should Be 'full'
        $b.Set['DARNER_REBAR_POOLS'] | Should Be '0'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes("MZ.DARNER_POOL_SMALL."))
        (Get-Item -LiteralPath $exe).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes(1)
        $b = Get-Packs $pc @{ fg = 2; rt = 'hardware' } | Where-Object Id -eq 'beta'
        $b.Usable | Should Be $false
        $b.On | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'finds the saves: picked, then Windows, then Darner own, then Victory, never an empty new folder over them' {
        $saved = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $tmp
            $script:EnvDataDir = $null
            $script:State = @{ dataDir = $null }
            (Get-DataDir).Why | Should Be 'default'
            $old = Join-Path $tmp 'victory\data\7952987A'
            New-Item -ItemType Directory -Force $old | Out-Null
            $d = Get-DataDir
            ($d.Why, $d.Path) -join '|' | Should Be ('victory|' + (Join-Path $tmp 'victory\data'))
            New-Item -ItemType Directory -Force (Join-Path $vhome 'data\1234') | Out-Null
            (Get-DataDir).Why | Should Be 'default'
            $script:EnvDataDir = 'D:\saves'
            (Get-DataDir).Path | Should Be 'D:\saves'
            $script:State.dataDir = $tmp
            (Get-DataDir).Why | Should Be 'picked'
        } finally { $env:LOCALAPPDATA = $saved; $script:EnvDataDir = $null; Remove-Item -LiteralPath (Join-Path $vhome 'data') -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It "hands darner.exe the saves and this source's NVIDIA files, and takes them back" {
        $before = $env:DARNER_DATA_DIR, $env:DARNER_STREAMLINE_DIR, $env:LARP_DATA_DIR
        try {
            $script:EnvDataDir = $null; $script:EnvStreamline = $null; $script:EnvFidelityFx = $null; $script:EnvLarpDataDir = $null
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\v\data'; Why = 'victory' }) ([pscustomobject]@{ StreamlinePass = $true; StreamlineDir = 'C:\src\nvidia-sdk' })
            ($env:DARNER_DATA_DIR, $env:DARNER_STREAMLINE_DIR, $env:LARP_DATA_DIR) -join '|' | Should Be 'C:\v\data|C:\src\nvidia-sdk|C:\v\data'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $false; StreamlineDir = 'C:\x' })
            [string]$env:DARNER_DATA_DIR | Should Be ''
            [string]$env:DARNER_STREAMLINE_DIR | Should Be ''
            [string]$env:LARP_DATA_DIR | Should Be 'C:\d'
            # A folder named in Windows without the files in it: this source's folder, where they were found, wins.
            $script:EnvStreamline = 'C:\empty'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $true; StreamlineDir = 'C:\src\nvidia-sdk' })
            [string]$env:DARNER_STREAMLINE_DIR | Should Be 'C:\src\nvidia-sdk'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $false; StreamlineDir = 'C:\empty' })
            [string]$env:DARNER_STREAMLINE_DIR | Should Be 'C:\empty'
            $script:EnvStreamline = $null
        } finally { $env:DARNER_DATA_DIR = $before[0]; $env:DARNER_STREAMLINE_DIR = $before[1]; $env:LARP_DATA_DIR = $before[2] }
    }

    It 'saves named configurations and goes back to one' {
        $script:State = @{ auto = $true; configs = @{}; extra = '' }
        $packs = @([pscustomobject]@{ Id = 'measured'; On = $true }, [pscustomobject]@{ Id = 'fidelity'; On = $false })
        Save-NamedConfig '  RT 30  ' @{ console = 'series-x'; rt = 'hardware'; fps = 30 } $packs 'DARNER_X=1' | Should Be $true
        Save-NamedConfig '' @{} $packs '' | Should Be $false
        $script:State.profile = @{ rt = 'off' }; $script:State.extra = ''; $script:State.auto = $true
        Use-NamedConfig 'RT 30' | Should Be $true
        ($script:State.auto, $script:State.profile.rt, $script:State.profile.fps, $script:State.packs.measured, $script:State.packs.fidelity, $script:State.extra) -join ',' | Should Be 'False,hardware,30,True,False,DARNER_X=1'
        Use-NamedConfig 'none' | Should Be $false
        Remove-NamedConfig 'RT 30' | Should Be $true
        $script:State.configs.Count | Should Be 0
        $script:State.config | Should Be $null
    }

    It 'reads a log captured from the console, colour codes and all, at equal load' {
        $e = [char]27
        $log = Join-Path $tmp 'darner-nvidia-20261204-221106.log'
        $lines = @(
            '# console=series-x build=release switches: DARNER_DLSS=1 DARNER_DLSS_MODE=quality DARNER_FRAMEGEN=1 DARNER_FRAMEGEN_X=2',
            "$e[2m2026-12-04T21:11:16.221795Z$e[0m $e[32m INFO$e[0m $e[2mdarner_gpu::host$e[0m$e[2m:$e[0m 20.0 fps, 50.0 ms/frame (21.5 preparing: copies 0.0 ms), 9000 draws/frame, dropped 0 (3 being made)",
            "$e[2m2026-12-04T21:12:16.221795Z$e[0m $e[32m INFO$e[0m $e[2mdarner_gpu::frame_times$e[0m$e[2m:$e[0m frame times: 29 frames, median 33.3 ms; 2 over 50 ms, 1 over 100 ms"
        )
        [IO.File]::WriteAllLines($log, $lines)
        $a = Get-RunAnalysis $log
        ($a.Seconds, $a.FgX, $a.World.Samples, $a.World.Fps, $a.World.FpsFg) -join ',' | Should Be '60,2,1,20,40'
        $a.World.Over100PerMin | Should Be 60
    }

    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Describe 'Shader cache key switches' {
    It 'asks for a preload for the key''s switches only' {
        foreach ($k in 'DARNER_HW_RT', 'DARNER_HW_RT_LIFT', 'DARNER_SAMPLE_GRAD', 'DARNER_SAMPLED_MARKS', 'DARNER_MASK_RECIPES', 'DARNER_WAVE_FOLDED_SKIP', 'DARNER_LICM_CBUF', 'DARNER_QUAD_HELPERS', 'DARNER_CBV_SLOT_GUARD') {
            $k -match $ShaderKeySwitches | Should Be $true
        }
        foreach ($k in 'DARNER_HW_RT_REFIT_BUILT', 'DARNER_HW_RT_KEEP_BUILT', 'DARNER_PIPELINE_WORKERS', 'DARNER_FG_UI_RECOMP', 'DARNER_DEFRAG_X') {
            $k -match $ShaderKeySwitches | Should Be $false
        }
    }
}

Describe 'NVIDIA shader heap size' {
    It 'asks for 1 GiB on a card of 8 GB or less, 2 GiB above or unknown' {
        Get-NvHeapMB @{ VramMB = 8192 } | Should Be 1024
        Get-NvHeapMB @{ VramMB = 16376 } | Should Be 2048
        Get-NvHeapMB @{ VramMB = 0 } | Should Be 2048
        Get-NvHeapMB $null | Should Be 2048
    }
}

Describe 'NVIDIA shader heap' {
    It 'reads darner nv-profile --status: set, not set, another exe, nothing' {
        $set = ConvertFrom-NvProfileStatus @('darner.exe: profile "Darner (shader heap)", shader heap 2048 MiB (0x80000000)')
        $set.MB | Should Be 2048
        $set.Set | Should Be $true
        $none = ConvertFrom-NvProfileStatus @('darner.exe: in no profile, shader heap not set (the driver''s 512 MiB)')
        $none.MB | Should Be 512
        $none.Set | Should Be $false
        $other = ConvertFrom-NvProfileStatus @('game.exe: profile "x", shader heap 1024 MiB (0x40000000)', 'darner-ab.exe: in no profile, shader heap not set (the driver''s 512 MiB)') 'darner-ab.exe'
        $other.MB | Should Be 512
        ConvertFrom-NvProfileStatus @('error: no NVIDIA driver') | Should BeNullOrEmpty
        ConvertFrom-NvProfileStatus @() | Should BeNullOrEmpty
    }
}

# ---------------------------------------------------------------------------------------------------------------
# The F1 menu's own rows (darner menu-items) and its restarts (DARNER_MENU_RESTART_FILE)
# ---------------------------------------------------------------------------------------------------------------
Describe 'The F1 menu rows read from darner.exe' {
    $json = '{"items":[' +
        '{"var":"DARNER_MENU_CONSOLE","page":"video","page_label":"VIDEO","label":"CONSOLE","live":false,' +
          '"values":[{"value":"series-x","label":"SERIES X"},{"value":"series-s","label":"SERIES S"}],"help":["Which console."]},' +
        '{"var":"DARNER_MENU_RT","page":"video","page_label":"VIDEO","label":"RAY TRACING","live":false,' +
          '"values":[{"value":"off","label":"OFF"},{"value":"software","label":"IN SHADERS"},{"value":"hardware","label":"ON THE CARD"}],' +
          '"help":["What traces the rays.",""]},' +
        '{"var":"DARNER_MENU_FPS","page":"video","page_label":"VIDEO","label":"FRAMES A SECOND","live":true,' +
          '"values":[{"value":"","label":"BUILD DEFAULT"},{"value":"30","label":"30"}],"help":[]}]}'

    It 'reads every row, its values in order, its page and whether it applies at once' {
        $items = ConvertFrom-MenuItems $json
        $items.Count | Should Be 3
        ($items['DARNER_MENU_RT'].Values -join ',') | Should Be 'off,software,hardware'
        ($items['DARNER_MENU_RT'].ValueLabels -join ',') | Should Be 'OFF,IN SHADERS,ON THE CARD'
        $items['DARNER_MENU_RT'].Label | Should Be 'RAY TRACING'
        $items['DARNER_MENU_RT'].PageLabel | Should Be 'VIDEO'
        $items['DARNER_MENU_RT'].Live | Should Be $false
        $items['DARNER_MENU_FPS'].Live | Should Be $true
        # '' is a value of its own: not set, the build's own default.
        ($items['DARNER_MENU_FPS'].Values -contains '') | Should Be $true
        $items['DARNER_MENU_RT'].Help.Count | Should Be 2
    }

    It 'gives nothing for anything that is not the menu' {
        ConvertFrom-MenuItems '' | Should BeNullOrEmpty
        ConvertFrom-MenuItems 'MZ...' | Should BeNullOrEmpty
        ConvertFrom-MenuItems '{"items":[]}' | Should BeNullOrEmpty
        ConvertFrom-MenuItems '{"other":1}' | Should BeNullOrEmpty
        # A row with no variable is not a row.
        ConvertFrom-MenuItems '{"items":[{"page":"video","values":[]}]}' | Should BeNullOrEmpty
    }

    It 'says nothing when the rows this window writes are the rows the menu has' {
        $items = ConvertFrom-MenuItems $json
        $rows = [ordered]@{ DARNER_MENU_CONSOLE = 'series-x'; DARNER_MENU_RT = 'hardware'; DARNER_MENU_FPS = '30' }
        @(Test-MenuRows $rows $items).Count | Should Be 0
        # The empty value is written by a profile that leaves the row to the build.
        @(Test-MenuRows ([ordered]@{ DARNER_MENU_FPS = '' }) $items).Count | Should Be 0
    }

    It 'names a row the build has not, and a value it does not take, with what it takes instead' {
        $items = ConvertFrom-MenuItems $json
        $rows = [ordered]@{ DARNER_MENU_RT = 'dxr2'; DARNER_MENU_S_RES = '540'; DARNER_MENU_CONSOLE = 'series-s' }
        $notes = @(Test-MenuRows $rows $items)
        $notes.Count | Should Be 2
        $value = $notes | Where-Object { $_.Kind -eq 'value' }
        $value.Var | Should Be 'DARNER_MENU_RT'
        ($value.Takes -join ',') | Should Be 'off,software,hardware'
        $unknown = $notes | Where-Object { $_.Kind -eq 'unknown' }
        $unknown.Var | Should Be 'DARNER_MENU_S_RES'
    }

    It 'checks nothing against a darner.exe that does not give its rows' {
        @(Test-MenuRows ([ordered]@{ DARNER_MENU_RT = 'dxr2' }) $null).Count | Should Be 0
        @(Test-MenuRows $null (ConvertFrom-MenuItems $json)).Count | Should Be 0
    }

    It 'checks the rows this window really writes against a real menu' {
        # Get-ProfileRows writes these names: every one of them must be a row of the menu, or the window is
        # writing into darner-settings.txt what darner.exe will not read.
        $profile = @{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 2; fgType = 'auto'; fps = 30; rt = 'hardware' }
        $script:State = @{ auto = $true; installSkip = @{} }
        $rows = Get-ProfileRows $profile
        @($rows.Keys) -contains 'DARNER_MENU_RT' | Should Be $true
        $full = '{"items":[' + (@($rows.Keys | ForEach-Object {
            '{"var":"' + $_ + '","page":"video","page_label":"VIDEO","label":"' + $_ + '","live":false,"values":[{"value":"' +
            [string]$rows[$_] + '","label":"X"}],"help":[]}' }) -join ',') + ']}'
        @(Test-MenuRows $rows (ConvertFrom-MenuItems $full)).Count | Should Be 0
    }
}

Describe 'F1 restarts through the launcher' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('launcher-restart-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $dir | Out-Null
    $file = Join-Path $dir 'launcher-restart.txt'

    It 'reads play, preload and clear, whatever the case and the spaces' {
        foreach ($w in 'play', 'preload', 'clear') {
            [IO.File]::WriteAllText($file, " $($w.ToUpperInvariant()) `r`n")
            Read-RestartWord $file | Should Be $w
        }
    }

    It 'takes the file away with the reading, so a word is acted on once' {
        [IO.File]::WriteAllText($file, 'play')
        Read-RestartWord $file | Should Be 'play'
        Test-Path -LiteralPath $file | Should Be $false
        Read-RestartWord $file | Should BeNullOrEmpty
    }

    It 'acts on no other word, and takes that file away too' {
        foreach ($w in '', 'restart', 'play preload', 'rm -rf /', 'clearx') {
            [IO.File]::WriteAllText($file, $w)
            Read-RestartWord $file | Should BeNullOrEmpty
            Test-Path -LiteralPath $file | Should Be $false
        }
    }

    It 'reads nothing from no file and no path' {
        Read-RestartWord (Join-Path $dir 'nothing.txt') | Should BeNullOrEmpty
        Read-RestartWord '' | Should BeNullOrEmpty
        Read-RestartWord $null | Should BeNullOrEmpty
    }

    It 'empties the shader parts of the cache folder and nothing else of it' {
        @(Get-ShaderCacheParts $dir).Count | Should Be 0
        New-Item -ItemType Directory -Force (Join-Path $dir 'shaders') | Out-Null
        New-Item -ItemType Directory -Force (Join-Path $dir 'pipelines') | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir 'translator.txt'), 'x')
        # A cache folder picked in F1 can hold the player's own files: they stay.
        [IO.File]::WriteAllText((Join-Path $dir 'my-saves.zip'), 'x')
        $parts = @(Get-ShaderCacheParts $dir)
        $parts.Count | Should Be 3
        (@($parts | Split-Path -Leaf) -contains 'my-saves.zip') | Should Be $false
        @(Get-ShaderCacheParts '').Count | Should Be 0
        @(Get-ShaderCacheParts (Join-Path $dir 'nowhere')).Count | Should Be 0
    }

    It 'preloads at the next start when PRELOAD SHADERS asked for it, and once only' {
        $exe = Join-Path $dir 'pre.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes('MZ.DARNER_POOL_SMALL.'))
        $script:DarnerExe = $exe; $script:KnownCache = $null; $script:PreloadKey = 'k'
        $script:State = @{ auto = $true; installSkip = @{}; packs = @{}; adjust = @{}; preloadAuto = $false; preloaded = 'k' }
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 24 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc.Gpu.BudgetMB = 15280; $pc.Gpu.Vendor = 'NVIDIA'
        # preloadAuto off: without the F1 ask, no preload.
        (Get-Plan $pc 'C:\g\game.exe' $exe).Preload | Should Be $false
        $script:ForcePreload = $true
        (Get-Plan $pc 'C:\g\game.exe' $exe).Preload | Should Be $true
        # Start-Game clears it; the start after is a plain one again.
        $script:ForcePreload = $false
        (Get-Plan $pc 'C:\g\game.exe' $exe).Preload | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null; $script:PreloadKey = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'loads built-in low/mid presets, validates F1 rows, and strips unsupported options' {
        $script:State = @{ auto = $true; configs = @{}; installSkip = @{}; packs = @{}; adjust = @{} }
        foreach ($name in 'low-6gb', 'eco-8gb', 'mid-10gb') {
            Use-NamedConfig $name | Should Be $true
            $script:State.auto | Should Be $false
            $script:State.config | Should Be $name
            $pc = New-Pc 'NVIDIA GeForce RTX 4070 Laptop GPU' 'NVIDIA'
            $pc.DlssFiles = $true
            $rows = Get-ProfileRows (Get-Profile $pc)
            $full = '{"items":[' + (@($rows.Keys | ForEach-Object {
                '{"var":"' + $_ + '","page":"video","page_label":"VIDEO","label":"' + $_ + '","live":false,"values":[{"value":"' +
                [string]$rows[$_] + '","label":"X"}],"help":[]}' }) -join ',') + ']}'
            @(Test-MenuRows $rows (ConvertFrom-MenuItems $full)).Count | Should Be 0
        }
        Use-NamedConfig 'eco-8gb' | Should Be $true
        $amd = New-Pc 'AMD Radeon RX 6700' 'AMD'
        $p = Get-Profile $amd
        $p.dlss | Should Be 'off'
        $p.fg | Should Be 0
        $amd.FsrUpscaler = $true
        $script:State.profile.fgType = 'fsr4'
        $script:State.profile.dlss = 'quality'
        (Get-Profile $amd).dlss | Should Be 'quality'
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'keeps framegen room reserve with rig percent, drops on extra override, and sets 16 GB window grid' {
        $exe = Join-Path $dir 'lowmid.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes('MZ.DARNER_TEXTURE_ROOM_PERCENT.DARNER_FRAMEGEN_ROOM_RESERVE.DARNER_PIPELINE_WORKERS.DARNER_WINDOW_KB.DARNER_WINDOW_TAILS.DARNER_POOL_SMALL.'))
        $script:DarnerExe = $exe; $script:KnownCache = $null; $script:PreloadKey = 'k'
        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc.DlssFiles = $true
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 16 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc | Add-Member -NotePropertyName RamGB -NotePropertyValue 16.0 -Force
        $pc.Gpu.BudgetMB = 15280; $pc.Gpu.Vendor = 'NVIDIA'
        $pc.Rig = @{ Set = @{}; Start = @{ DARNER_TEXTURE_ROOM_PERCENT = '84' } }

        $script:State = @{ auto = $true; installSkip = @{}; packs = @{}; extra = ''; adjust = @{} }
        $plan = Get-Plan $pc 'C:\g\game.exe' $exe
        $plan.Set['DARNER_TEXTURE_ROOM_PERCENT'] | Should Be '84'
        $plan.Set['DARNER_FRAMEGEN_ROOM_RESERVE'] | Should Be '1'
        $plan.Set['DARNER_WINDOW_KB'] | Should Be '1024'
        $plan.Set['DARNER_WINDOW_TAILS'] | Should Be '1'

        # Override via extra switches (e.g. eco-8gb room 70) drops the implicit reserve.
        $script:State = @{ auto = $false; configs = @{}; installSkip = @{}; packs = @{}; extra = 'DARNER_TEXTURE_ROOM_PERCENT=70'; adjust = @{} }
        $plan2 = Get-Plan $pc 'C:\g\game.exe' $exe
        $plan2.Set['DARNER_TEXTURE_ROOM_PERCENT'] | Should Be '70'
        $plan2.Set.Contains('DARNER_FRAMEGEN_ROOM_RESERVE') | Should Be $false

        # 32 GB RAM omits the 1 MiB window grid.
        $pc.RamGB = 32.0
        $plan3 = Get-Plan $pc 'C:\g\game.exe' $exe
        $plan3.Set.Contains('DARNER_WINDOW_KB') | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null; $script:PreloadKey = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'detects v2026.12.14+ run --execute engine, builds env vars and weekend packs cleanly' {
        $exe = Join-Path $dir 'darner-1408.exe'
        $bytes = 'MZ.DARNER_UPSCALER.DARNER_UPSCALER_SCALE.DARNER_FRAME_GENERATION.DARNER_FRAME_GENERATOR.DARNER_FG_BACKEND.DARNER_DISPLAY_MODE.DARNER_GPU_UPLOAD.DARNER_MENU_DLSS.DARNER_MENU_RT.DARNER_PIPELINE_WORKERS.DARNER_AUDIO_LOCK.DARNER_NO_SCREEN_GRADIENT.DARNER_NO_SCREEN_OVERLAY.DARNER_PANEL_GPU_TEMP.DARNER_SKIP_START.DARNER_PAUSE_IDLE_SECS.DARNER_RR.DARNER_SHARPENER.DARNER_BENCH_CSV.'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes($bytes))
        $script:DarnerExe = $exe; $script:KnownCache = $null; $script:PreloadKey = 'k'
        Get-DarnerCliMode $exe | Should Be 'run'
        Get-DarnerCliMode (Join-Path $dir 'absent.exe') | Should Be 'play'

        $pc = New-Pc 'NVIDIA GeForce RTX 4080' 'NVIDIA'
        $pc.DlssFiles = $true; $pc.DlssFg = $true; $pc | Add-Member -NotePropertyName DlssRr -NotePropertyValue $true -Force
        $pc | Add-Member -NotePropertyName Threads -NotePropertyValue 24 -Force
        $pc | Add-Member -NotePropertyName CommitFreeGB -NotePropertyValue 40 -Force
        $pc | Add-Member -NotePropertyName RamGB -NotePropertyValue 32.0 -Force
        $pc.Gpu.BudgetMB = 15280; $pc.Gpu.Vendor = 'NVIDIA'

        $script:State = @{ auto = $true; configs = @{}; installSkip = @{}; packs = @{}; extra = ''; adjust = @{}; preloadAuto = $true }
        Use-NamedConfig 'rtx4080-1440-rt' | Should Be $true
        $plan = Get-Plan $pc 'E:\GTA6\game_scarlett_master.exe' $exe
        $plan.CliMode | Should Be 'run'
        $plan.Preload | Should Be $false
        ($plan.Args -join ' ') | Should Be 'run E:\GTA6\game_scarlett_master.exe --execute --console series-x'
        $plan.Env['DARNER_DISPLAY_MODE'] | Should Be 'borderless'
        $plan.Env['DARNER_RESOLUTION'] | Should Be '2560x1440'
        $plan.Env['DARNER_UPSCALER'] | Should Be 'dlss'
        $plan.Env['DARNER_UPSCALER_SCALE'] | Should Be 'quality'
        $plan.Env['DARNER_FRAME_GENERATION'] | Should Be '2x'
        $plan.Env['DARNER_FRAME_GENERATOR'] | Should Be 'dlss'
        $plan.Env['DARNER_FG_BACKEND'] | Should Be 'streamline'
        $plan.Env['DARNER_GPU_UPLOAD'] | Should Be '1'
        $plan.Env['DARNER_AUDIO_LOCK'] | Should Be '1'
        $plan.Env['DARNER_FRAME_RATE'] | Should Be '60'
        $plan.Env['DARNER_MENU_RT'] | Should Be 'hardware'
        $plan.Env['DARNER_NO_SCREEN_GRADIENT'] | Should Be '0'
        $plan.Env['DARNER_NO_SCREEN_OVERLAY'] | Should Be '0'
        $plan.Env['DARNER_PANEL_GPU_TEMP'] | Should Be '1'
        $plan.Env.Contains('DARNER_SKIP_START') | Should Be $false
        $plan.Env.Contains('DARNER_PAUSE_IDLE_SECS') | Should Be $false
        $plan.Env.Contains('DARNER_RR') | Should Be $false
        @($plan.Packs | Where-Object Id -eq 'measured').Count | Should Be 0
        @($plan.Packs | Where-Object Id -eq 'clean_sky').Count | Should Be 1
        @($plan.Packs | Where-Object Id -eq 'fg_streamline').Count | Should Be 1
        @($plan.Packs | Where-Object Id -eq 'rebar_upload').Count | Should Be 1
        @($plan.Packs | Where-Object Id -eq 'qol_start').Count | Should Be 1
        @($plan.Packs | Where-Object Id -eq 'rr').Count | Should Be 1

        # Opt-in Ray Reconstruction, qol_start and extra overrides
        $script:State.packs['rr'] = $true
        $script:State.packs['qol_start'] = $true
        $script:State.profile.dlss = 'ultraperformance'
        $script:State.extra = 'DARNER_FG_BACKEND=ngx DARNER_DISPLAY_MODE=windowed'
        $plan2 = Get-Plan $pc 'E:\GTA6\game_scarlett_master.exe' $exe
        $plan2.Env['DARNER_RR'] | Should Be '1'
        $plan2.Env['DARNER_SKIP_START'] | Should Be '1'
        $plan2.Env['DARNER_PAUSE_IDLE_SECS'] | Should Be '60'
        $plan2.Env['DARNER_UPSCALER_SCALE'] | Should Be 'ultra performance'
        $plan2.Env['DARNER_FG_BACKEND'] | Should Be 'ngx'
        $plan2.Env['DARNER_DISPLAY_MODE'] | Should Be 'windowed'
        # When JF PC Native Controls is enabled, Get-RunEnvironment silences Darner's built-in KB+M automatically
        $pc | Add-Member -NotePropertyName FeaturedMods -NotePropertyValue @([pscustomobject]@{ Id = 'jfcontrols'; Enabled = $true }) -Force
        $planJf = Get-RunEnvironment $pc (Get-Profile $pc) @{}
        $planJf['DARNER_MNK'] | Should Be '0'
        $planJf['DARNER_CONTROLS'] | Should Be 'gamepad'
        $planJf['DARNER_KEYBOARD_DRIVING'] | Should Be '0'
        $planJf['DARNER_PROMPTS'] | Should Be 'xbox'
        $pc.FeaturedMods = @()
        $cmd = Format-Command $exe $plan2.Args $plan2.Env
        ($cmd -like "*`$env:DARNER_RR='1'*") | Should Be $true
        ($cmd -like "*run E:\GTA6\game_scarlett_master.exe --execute --console series-x*") | Should Be $true

        # Under 24 GB RAM omits DARNER_AUDIO_LOCK so working set stays free.
        $pc.RamGB = 16.0
        (Get-Plan $pc 'E:\GTA6\game_scarlett_master.exe' $exe).Env.Contains('DARNER_AUDIO_LOCK') | Should Be $false

        # DDR4 / small-CPU Series X 1080p preset
        Use-NamedConfig 'ddr4-1080p-sx' | Should Be $true
        $planDdr4 = Get-Plan $pc 'E:\GTA6\game_scarlett_master.exe' $exe
        $planDdr4.Env['DARNER_RESOLUTION'] | Should Be '1920x1080'
        $planDdr4.Env['DARNER_FRAME_RATE'] | Should Be '30'
        $planDdr4.Env['DARNER_MENU_RT'] | Should Be 'off'
        $planDdr4.Env['DARNER_PIPELINE_WAIT_MS'] | Should Be '8'
        $planDdr4.Env['DARNER_PRELOAD_THREADS'] | Should Be '4'
        $planDdr4.Env['DARNER_DS_HAPTICS'] | Should Be '0'

        $script:DarnerExe = 'C:\nowhere\darner.exe'; $script:KnownCache = $null; $script:PreloadKey = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'streams Get-KnownSwitches across 4 MB chunk boundaries without false positives or false negatives' {
        $big = Join-Path $dir 'big-darner.exe'
        $buf = New-Object byte[] (8MB + 512)
        for ($i = 0; $i -lt $buf.Length; $i++) { $buf[$i] = 0x2E }
        # Boundary 1 (4 MB): DARNER_HW_RT ends at exact 4 MB, followed by _LIFT (must NOT match DARNER_HW_RT!)
        $s1 = [Text.Encoding]::ASCII.GetBytes('DARNER_HW_RT_LIFT')
        [Array]::Copy($s1, 0, $buf, 4MB - 12, $s1.Length)
        # Boundary 2 (8 MB): DARNER_RR straddles the exact 8 MB boundary (8MB - 4 .. 8MB + 5)
        $s2 = [Text.Encoding]::ASCII.GetBytes('DARNER_RR')
        [Array]::Copy($s2, 0, $buf, 8MB - 4, $s2.Length)
        [IO.File]::WriteAllBytes($big, $buf)
        $script:KnownCache = $null
        $k = Get-KnownSwitches $big @('DARNER_RR', 'DARNER_HW_RT', 'DARNER_HW_RT_LIFT')
        $k['DARNER_RR'] | Should Be $true
        $k['DARNER_HW_RT'] | Should Be $false
        $k['DARNER_HW_RT_LIFT'] | Should Be $true
    }

    It 'parses v2026.12.14+ nv-profile output and run logs' {
        $nv = ConvertFrom-NvProfileStatus @(
            'shaders        245 replacement shaders written to C:\Users\x\AppData\Local\darner\shader-replace\abc',
            'darner.exe: profile "Darner (shader heap)", matched application "darner.exe" (lookup "E:\darner-1408\darner.exe"), shader heap 2048 MiB (0x80000000)'
        )
        $nv.MB | Should Be 2048
        $nv.Set | Should Be $true

        $log14 = Join-Path $dir 'darner-play-20261215-150000-4242.log'
        [IO.File]::WriteAllLines($log14, @(
            'log            C:\logs\darner-play-20261215-150000-4242.log',
            'launch         --console series-x --execute; DARNER_UPSCALER=dlss DARNER_UPSCALER_SCALE=quality DARNER_FRAME_GENERATION=2x DARNER_MENU_RT=hardware',
            '2026-12-15T15:00:00.050Z  INFO darner_gpu::host: times between presents over 152 frames: shortest 33.0 ms, median 33.3, 95th percentile 33.5, 99th 33.6, longest 42.1; change from one to the next: median 0.1 ms, 95th percentile 0.4, largest 8.2',
            '2026-12-15T15:00:00.100Z  INFO darner_gpu::host: 30.0 fps, 33.3 ms/frame (1.2 ms preparing: copies 0.1 ms), 7400 draws/frame; dropped per frame: 0 without a host pipeline (15 being made), 0 indirect executions; the card about 88% busy',
            '2026-12-15T15:01:00.100Z  INFO darner_gpu::host: the card''s own in use 9850 MB of a budget of 15280 MB',
            '2026-12-15T15:01:00.200Z  INFO darner_gpu::frame_times: frame times: 30 frames, median 33.3 ms; 0 over 50 ms, 0 over 100 ms',
            '2026-12-15T15:01:00.300Z  INFO darner: title: ending (suspended)'
        ))
        $a = Get-RunAnalysis $log14
        ($a.Seconds, $a.FgX, $a.World.Samples, $a.World.Fps, $a.World.FpsFg, $a.BeingMade) -join ',' | Should Be '60,2,1,30,60,15'
        $a.World.P95 | Should Be 33.5
        $a.World.DeltaP95 | Should Be 0.4
        $a.World.Longest | Should Be 42.1
        $a.World.GpuBusy | Should Be 88
        ($a.FilledMB, $a.BudgetMB, $a.Ended) -join ',' | Should Be '9850,15280,closed'
        $a.Switches['console'] | Should Be 'series-x'
    }

    It 'does not trap script:Launching inside GetNewClosure in Start-LaunchSequence' {
        $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-LaunchSequence' }, $false)
        ($null -ne $fn) | Should Be $true
        ($fn.Extent.Text -match 'GetNewClosure') | Should Be $false
        ($fn.Extent.Text -match '\$script:Launching\s*=\s*\$false') | Should Be $true
    }

    It 'summarizes DARNER_LONG_FRAMES lines in Get-RunAnalysis and Format-Analysis and keeps fg_present_queue opt-in' {
        $logLf = Join-Path $dir 'darner-play-20261218-220000-7777.log'
        [IO.File]::WriteAllLines($logLf, @(
            'log            C:\logs\darner-play-20261218-220000-7777.log',
            'launch         --console series-x --execute; DARNER_UPSCALER=dlss DARNER_FRAME_GENERATION=2x DARNER_LONG_FRAMES=1',
            '2026-12-18T22:00:00.050Z  INFO darner_gpu::host::long_frame: long frame ms=61.50 preparing_ms=12.00 gpu_wait_ms=0.0 copy_ms=0.03 copy_mb=0.2 copy_back_ms=0.0',
            '2026-12-18T22:00:01.050Z  INFO darner_gpu::host::long_frame: long frame ms=125.00 preparing_ms=25.50 gpu_wait_ms=42.10 copy_ms=21.00 copy_mb=1.0 copy_back_ms=0.0',
            '2026-12-18T22:00:02.050Z  INFO darner_gpu::host::long_frame: long frame ms=1234.50 preparing_ms=5.00 gpu_wait_ms=30.00 copy_ms=0.00 copy_mb=0.0 copy_back_ms=0.0',
            '2026-12-18T22:00:03.000Z  INFO darner: title: ending (suspended)'
        ))
        $a = Get-RunAnalysis $logLf
        ($a.LongFrames.Count, $a.LongFrames.Over100, $a.LongFrames.Over1000, $a.LongFrames.Prep, $a.LongFrames.GpuWait, $a.LongFrames.Copy) -join ',' | Should Be '3,2,1,1,2,1'
        $a.LongFrames.MaxMs | Should Be 1234.5
        $script:Culture = $inv; $script:Msg = @{}
        $text = Format-Analysis $a
        ($text -match 'stats\.long_frames') | Should Be $true

        $fakeExe = Join-Path $dir 'fake-darner-19.exe'
        [IO.File]::WriteAllText($fakeExe, 'DARNER_UPSCALER DARNER_FRAME_GENERATION DARNER_FG_BACKEND DARNER_FG_PRESENT_QUEUE DARNER_LONG_FRAMES')
        $script:DarnerExe = $fakeExe
        $script:State = @{ packs = @{}; auto = $true }
        $fakePc = [pscustomobject]@{
            Vendor = 'nvidia'; Rtx = 40; HwRt = $true; DlssFiles = $true; DlssFg = $true; DlssRr = $true; FsrFiles = $true; Fsr4 = $false
            Gpu = [pscustomobject]@{ Vendor = 'nvidia'; Name = 'RTX 4080'; BudgetMB = 15280 }; RamFreeGB = 20; CommitFreeGB = 50; Threads = 24
        }
        $fakeProf = [pscustomobject]@{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 2; fgType = 'dlss'; fps = 30; rt = 'hardware' }
        $packs = Get-Packs $fakePc $fakeProf
        $fgq = @($packs | Where-Object Id -eq 'fg_present_queue')
        $fgq.Count | Should Be 1
        $fgq[0].Usable | Should Be $true
        $fgq[0].Recommended | Should Be $false
        $fgq[0].On | Should Be $false
        @($packs | Where-Object Id -eq 'pause_bars_off').Count | Should Be 0
        $script:DarnerExe = 'C:\nowhere\darner.exe'
    }

    It 'detects Breakpad and DXGI 0x887A002B crashes, hides empty RAM stats, warns on RR, and gates pause_bars_off to ultrawide' {
        $logBp = Join-Path $dir 'darner-play-20261218-185540-23068.log'
        [IO.File]::WriteAllLines($logBp, @(
            'launch         --console series-x --execute; DARNER_FRAME_GENERATION=2x',
            '2026-12-18T19:00:00.000Z  WARN darner_gpu::dlss::rr: Ray Reconstruction: camera mismatch',
            '2026-12-18T19:00:01.000Z  INFO darner_gpu::host: in use 12000 MB of a budget of 15000 MB',
            '2026-12-18T19:27:22.868Z  INFO title: BacktraceBreakpad:Added file ''crashcontext.log'''
        ))
        $aBp = Get-RunAnalysis $logBp
        $aBp.Ended | Should Be 'crashed'
        $aBp.RrWarns | Should Be 1
        $txtBp = Format-Analysis $aBp
        ($txtBp -match 'stats\.memory_vram') | Should Be $true
        ($txtBp -match 'stats\.rr_warns') | Should Be $true

        $logDx = Join-Path $dir 'darner-play-20261218-230000-9999.log'
        [IO.File]::WriteAllLines($logDx, @(
            'launch         --console series-x --execute; DARNER_FRAME_GENERATION=2x',
            '2026-12-18T23:00:05.000Z ERROR darner_gpu::host: present failed 0x887A002B'
        ))
        $aDx = Get-RunAnalysis $logDx
        $aDx.Ended | Should Be 'crashed'
        $aDx.FgAccessDenied | Should Be $true
        $script:State = @{ adjust = @{}; lastRun = $null }
        function Save-State { }
        $notes = @(Update-FromRun $aDx $false '')
        ($notes -contains 'adjust.fg_access_denied') | Should Be $true

        $fakeUw = Join-Path $dir 'fake-darner-uw.exe'
        [IO.File]::WriteAllText($fakeUw, 'DARNER_UPSCALER DARNER_FRAME_GENERATION DARNER_PAUSE_BARS')
        $script:DarnerExe = $fakeUw
        $script:State = @{ packs = @{}; auto = $true }
        $uwPc = [pscustomobject]@{
            Vendor = 'nvidia'; Rtx = 40; HwRt = $true; DlssFiles = $true; DlssFg = $true; DlssRr = $true; FsrFiles = $true; Fsr4 = $false
            Width = 3440; Height = 1440
            Gpu = [pscustomobject]@{ Vendor = 'nvidia'; Name = 'RTX 4080'; BudgetMB = 15280 }; RamFreeGB = 20; CommitFreeGB = 50; Threads = 24
        }
        $prof = [pscustomobject]@{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 2; fgType = 'dlss'; fps = 30; rt = 'hardware' }
        $pb = @(Get-Packs $uwPc $prof | Where-Object Id -eq 'pause_bars_off')
        $pb.Count | Should Be 1
        $pb[0].Usable | Should Be $true
        $pb[0].Recommended | Should Be $false
        $script:DarnerExe = 'C:\nowhere\darner.exe'
    }

    It 'auto-heals stale manual play-mode exe to 48 MB run-mode repo exe, detects DLSS 5, and filters preload logs' {
        $oldRepo = $repo; $oldLogs = $logsDir
        $subRepo = Join-Path $dir 'repo-48'
        $subOld = Join-Path $dir 'old-main'
        $subLogs = Join-Path $dir 'logs-filter'
        New-Item -ItemType Directory -Force (Join-Path $subRepo 'dlss5-compat'), $subOld, $subLogs | Out-Null
        $oldExe = Join-Path $subOld 'darner.exe'
        $newExe = Join-Path $subRepo 'darner.exe'
        [IO.File]::WriteAllText($oldExe, 'MZ.DARNER_POOL_SMALL.legacy')
        [IO.File]::WriteAllText($newExe, 'MZ.DARNER_UPSCALER.DARNER_FRAME_GENERATION.v1802')
        $repo = $subRepo; $script:KnownCache = $null
        $script:State = @{ darnerManual = $true; darner = $oldExe }
        $picked = Find-Darner ''
        $picked | Should Be $newExe
        $script:State.darnerManual | Should Be $false

        # DLSS 5 detection in dlss5-compat\
        (Find-Dlss5 $subRepo '').Present | Should Be $false
        [IO.File]::WriteAllText((Join-Path $subRepo 'dlss5-compat\nvngx_dlssnr.dll'), 'MZ')
        $d5 = Find-Dlss5 $subRepo ''
        $d5.Present | Should Be $true
        (Split-Path $d5.Dir -Leaf) | Should Be 'dlss5-compat'

        # Preload logs excluded from Get-RunLogs
        [IO.File]::WriteAllText((Join-Path $subLogs 'darner-play-20261219-100000-1.log'), 'play')
        [IO.File]::WriteAllText((Join-Path $subLogs 'darner-preload-20261219-100000-2.log'), 'preload')
        $logsDir = $subLogs
        $runs = @(Get-RunLogs)
        $runs.Count | Should Be 1
        $runs[0].Name | Should Be 'darner-play-20261219-100000-1.log'

        $repo = $oldRepo; $logsDir = $oldLogs; $script:KnownCache = $null
        $script:State = @{ auto = $true; installSkip = @{} }
    }

    It 'detects SDL3.dll for DualSense and validates required Xbox files beside game_scarlett_master.exe' {
        $oldRepo = $repo; $oldVhome = $vhome; $oldEnvSdl = $script:EnvSdlPath
        $subSdl = Join-Path $dir 'sdl-repo'
        $subGame = Join-Path $dir 'game-check'
        New-Item -ItemType Directory -Force $subSdl, $subGame | Out-Null
        $repo = $subSdl; $vhome = (Join-Path $dir 'vhome-sdl'); $script:EnvSdlPath = $null

        (Find-Sdl3 $subSdl $subGame).Present | Should Be $false
        [IO.File]::WriteAllText((Join-Path $subSdl 'SDL3.dll'), 'MZ')
        $s3 = Find-Sdl3 $subSdl $subGame
        $s3.Present | Should Be $true
        $s3.Dir | Should Be $subSdl

        $fakeExe = Join-Path $subGame 'game_scarlett_master.exe'
        [IO.File]::WriteAllText($fakeExe, 'MZ')
        $bad = Test-GameFolder $fakeExe
        $bad.Ok | Should Be $false
        $bad.Missing.Count | Should Be 5

        foreach ($f in 'MicrosoftGame.Config', 'XboxBvhBuilder.dll', 'amd_fidelityfx_loader_xbox.dll', 'libHttpClient.GDK.dll', 'Bink2Scarlett.dll') {
            [IO.File]::WriteAllText((Join-Path $subGame $f), 'x')
        }
        $good = Test-GameFolder $fakeExe
        $good.Ok | Should Be $true
        $good.Missing.Count | Should Be 0

        $repo = $oldRepo; $vhome = $oldVhome; $script:EnvSdlPath = $oldEnvSdl
    }

    It 'Find-Homestead, Get-InstalledMods and Set-ModEnabled toggle mods safely without touching ViceHook or saves' {
        $mDir = Join-Path $dir 'mods-test'
        New-Item -ItemType Directory -Force $mDir | Out-Null

        $h0 = Find-Homestead $mDir
        $h0.Installed | Should Be $false
        $h0.Enabled | Should Be $false

        [IO.File]::WriteAllText((Join-Path $mDir 'ViceHook.dll'), 'VH')
        [IO.File]::WriteAllText((Join-Path $mDir 'homestead.dll'), 'HM')
        [IO.File]::WriteAllText((Join-Path $mDir 'Kerosene.asi'), 'KR')
        [IO.File]::WriteAllText((Join-Path $mDir 'viceradio.asi.disabled'), 'VR')
        [IO.File]::WriteAllText((Join-Path $mDir 'homestead-owned.tsv'), 'save')

        $h1 = Find-Homestead $mDir
        $h1.Installed | Should Be $true
        $h1.Enabled | Should Be $true

        $mods = @(Get-InstalledMods $mDir)
        (($mods | ForEach-Object BaseName) -join ',') | Should Be 'homestead,Kerosene,viceradio'
        ($mods | Where-Object Id -eq 'viceradio').Enabled | Should Be $false
        ($mods | Where-Object Id -eq 'kerosene').Enabled | Should Be $true

        # Disable Homestead -> renamed to .disabled, saves untouched
        (Set-ModEnabled $mDir 'homestead.dll' $false) | Should Be $true
        $h2 = Find-Homestead $mDir
        $h2.Installed | Should Be $true
        $h2.Enabled | Should Be $false
        (Test-Path -LiteralPath (Join-Path $mDir 'homestead-owned.tsv')) | Should Be $true

        # Re-enable Homestead -> back to homestead.dll
        (Set-ModEnabled $mDir 'homestead.dll' $true) | Should Be $true
        (Find-Homestead $mDir).Enabled | Should Be $true

        # ViceHook and traversal names are refused
        (Set-ModEnabled $mDir 'ViceHook.dll' $false) | Should Be $false
        (Set-ModEnabled $mDir '..\evil.dll' $false) | Should Be $false

        # Find-SameSky and Get-FeaturedMods catalog stay save-safe and toggle cleanly
        $fms = @(Get-FeaturedMods $mDir)
        (($fms | ForEach-Object Id) -join ',') | Should Be 'homestead,samesky,dws,jfcontrols'
        foreach ($fm in $fms) {
            $fm.FileName | Should Match '(?i)\.(dll|asi)$'
            $fm.FileName | Should Not Be 'ViceHook.dll'
            $fm.Script | Should Match '^get-[a-z0-9-]+\.ps1$'
        }
        (Find-SameSky $mDir).Installed | Should Be $false
        [IO.File]::WriteAllText((Join-Path $mDir 'SameSky.asi'), 'SS')
        (Find-SameSky $mDir).Enabled | Should Be $true
        (Set-ModEnabled $mDir 'SameSky.asi' $false) | Should Be $true
        $ss = Find-SameSky $mDir
        $ss.Installed | Should Be $true
        $ss.Enabled | Should Be $false
        # Ensure all featured mods have matching locale keys, fetcher scripts, and update.ps1 allowlist entries
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        $allowLine = (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts\update.ps1') -Raw)
        $allowMatch = [regex]::Match($allowLine, '\$StandaloneAllow\s*=\s*''([^'']+)''')
        $allowMatch.Success | Should Be $true
        $allowRe = $allowMatch.Groups[1].Value
        (Test-Path -LiteralPath (Join-Path $repoRoot 'scripts\get-vicehook.ps1') -PathType Leaf) | Should Be $true
        ('scripts\get-vicehook.ps1' -match $allowRe) | Should Be $true
        foreach ($fm in $fms) {
            (Test-Path -LiteralPath (Join-Path $repoRoot "scripts\$($fm.Script)") -PathType Leaf) | Should Be $true
            ("scripts\$($fm.Script)" -match $allowRe) | Should Be $true
        }
        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            foreach ($fm in $fms) {
                $msgs."mod.$($fm.Id).title" | Should Not BeNullOrEmpty
                $msgs."mod.$($fm.Id).sub_on" | Should Not BeNullOrEmpty
                $msgs."mod.$($fm.Id).sub_off" | Should Not BeNullOrEmpty
                $msgs."mod.$($fm.Id).sub_missing" | Should Not BeNullOrEmpty
                $msgs."sys.$($fm.Id)_on" | Should Not BeNullOrEmpty
                $msgs."sys.$($fm.Id)_off" | Should Not BeNullOrEmpty
                $msgs."sys.$($fm.Id)_missing" | Should Not BeNullOrEmpty
                $msgs."comp.$($fm.Id).about" | Should Not BeNullOrEmpty
            }
        }
    }

    It 'exposes pipeline_cap (recommended), frame_warp and weather_dynamic (opt-in) packs with FR/EN locales' {
        $oldExe = $script:DarnerExe; $oldCache = $script:KnownCache; $oldState = $script:State
        $fakeExe = Join-Path $dir 'fake-darner-mega.exe'
        [IO.File]::WriteAllText($fakeExe, 'DARNER_UPSCALER DARNER_FRAME_GENERATION DARNER_PIPELINE_WAIT_MS DARNER_PRELOAD_NO_DEPTH DARNER_FRAME_WARP DARNER_WEATHER')
        $script:DarnerExe = $fakeExe; $script:KnownCache = $null
        $script:State = @{ auto = $true; packs = @{}; adjust = @{} }
        $fakePc = [pscustomobject]@{ Gpu = [pscustomobject]@{ Vendor = 'NVIDIA'; BudgetMB = 15280 }; Tier = 'high'; Rtx = 40; RamGB = 32; Threads = 24; CommitFreeGB = 40; DlssFiles = $true; DlssFg = $true; DlssRr = $true; Sdl3 = $true; Width = 2560; Height = 1440; HwRt = $true; Rig = $null }
        $fakeProf = @{ fg = 2; fgType = 'dlss'; rt = 'hardware'; dlss = 'quality' }
        $packs = Get-Packs $fakePc $fakeProf
        $pcCap = @($packs | Where-Object Id -eq 'pipeline_cap')
        $pcCap.Count | Should Be 1
        $pcCap[0].Usable | Should Be $true
        $pcCap[0].Recommended | Should Be $true
        $pcCap[0].On | Should Be $true
        $pcCap[0].Set['DARNER_PIPELINE_WAIT_MS'] | Should Be '8'
        $pcCap[0].Set['DARNER_PRELOAD_NO_DEPTH'] | Should Be 'auto'
        $fw = @($packs | Where-Object Id -eq 'frame_warp')
        $fw.Count | Should Be 1
        $fw[0].Usable | Should Be $true
        $fw[0].Recommended | Should Be $false
        $fw[0].On | Should Be $false
        $wd = @($packs | Where-Object Id -eq 'weather_dynamic')
        $wd.Count | Should Be 1
        $wd[0].Usable | Should Be $true
        $wd[0].Recommended | Should Be $false
        $wd[0].On | Should Be $false
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            foreach ($packId in 'pipeline_cap', 'frame_warp', 'weather_dynamic') {
                $msgs."pack.$packId.title" | Should Not BeNullOrEmpty
                $msgs."pack.$packId.sub" | Should Not BeNullOrEmpty
                $msgs."pack.$packId.why" | Should Not BeNullOrEmpty
            }
        }
        $script:DarnerExe = $oldExe; $oldCache = $null; $script:KnownCache = $oldCache; $script:State = $oldState
    }

    It 'verifies all 12 .rpf archives and Xbox DLLs with Test-GameRpfPack' {
        $gdir = Join-Path $dir 'rpf-game'
        New-Item -ItemType Directory -Force -Path $gdir | Out-Null
        $gexe = Join-Path $gdir 'game_scarlett_master.exe'
        [IO.File]::WriteAllText($gexe, 'exe')
        $empty = Test-GameRpfPack $gexe
        $empty.Ok | Should Be $false
        $empty.FoundRpf | Should Be 0
        $empty.TotalRpf | Should Be 12
        foreach ($f in @('MicrosoftGame.Config', 'XboxBvhBuilder.dll', 'amd_fidelityfx_loader_xbox.dll', 'libHttpClient.GDK.dll', 'Bink2Scarlett.dll',
            'anim.rpf', 'appdata0.rpf', 'audio.rpf', 'common.rpf', 'data.rpf', 'levels.rpf', 'movies.rpf', 'navmeshes.rpf', 'packs.rpf', 'script.rpf', 'shaders.rpf', 'textures.rpf')) {
            [IO.File]::WriteAllText((Join-Path $gdir $f), 'x')
        }
        $full = Test-GameRpfPack $gexe
        $full.Ok | Should Be $true
        $full.FoundRpf | Should Be 12
        $full.MissingRpf.Count | Should Be 0
        $full.MissingCore.Count | Should Be 0
    }

    It 'recommends the right engine for RTX 16GB, RTX 8GB, GTX, AMD RDNA, and Intel Arc' {
        $rtx16 = [pscustomobject]@{ Gpu = @{ Name = 'NVIDIA GeForce RTX 4080'; Vendor = 'NVIDIA'; VramMB = 16384 }; Rtx = 40; HwRt = $true }
        (Get-RecommendedEngineId $rtx16) | Should Be 'darner-liquid'
        $rtx8 = [pscustomobject]@{ Gpu = @{ Name = 'NVIDIA GeForce RTX 4060'; Vendor = 'NVIDIA'; VramMB = 8192 }; Rtx = 40; HwRt = $true }
        (Get-RecommendedEngineId $rtx8) | Should Be 'tequila'
        $gtx = [pscustomobject]@{ Gpu = @{ Name = 'NVIDIA GeForce GTX 1080 Ti'; Vendor = 'NVIDIA'; VramMB = 11264 }; Rtx = 0; HwRt = $false }
        (Get-RecommendedEngineId $gtx) | Should Be 'vodka-legacy'
        $amd = [pscustomobject]@{ Gpu = @{ Name = 'AMD Radeon RX 7900 XTX'; Vendor = 'AMD'; VramMB = 24576 }; Rtx = 0; HwRt = $true }
        (Get-RecommendedEngineId $amd) | Should Be 'vodka-rdna'
        $arc = [pscustomobject]@{ Gpu = @{ Name = 'Intel Arc B580'; Vendor = 'Intel'; VramMB = 12288 }; Rtx = 0; HwRt = $true }
        (Get-RecommendedEngineId $arc) | Should Be 'darner-official'
    }

    It 'ships valid engines.json and workshop.json catalogs with plain summaries, allowlist sync, and zero magnet links' {
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        $engines = @(Get-WorkshopCatalog 'engine' '' $repoRoot)
        $mods = @(Get-WorkshopCatalog 'mod' '' $repoRoot)
        ($engines.Count -ge 6) | Should Be $true
        ($mods.Count -ge 15) | Should Be $true
        foreach ($cf in @('catalogs\engines.json', 'catalogs\workshop.json')) {
            $raw = Get-Content -LiteralPath (Join-Path $repoRoot $cf) -Raw -Encoding UTF8
            ($raw -match 'magnet:\?|\.torrent') | Should Be $false
        }
        foreach ($e in $engines) {
            $e.id | Should Not BeNullOrEmpty
            $e.name | Should Not BeNullOrEmpty
            $e.summaryFr | Should Not BeNullOrEmpty
            $e.summaryEn | Should Not BeNullOrEmpty
            $e.assetPattern | Should Not BeNullOrEmpty
        }
        foreach ($m in $mods) {
            $m.id | Should Not BeNullOrEmpty
            $m.name | Should Not BeNullOrEmpty
            $m.summaryFr | Should Not BeNullOrEmpty
            $m.summaryEn | Should Not BeNullOrEmpty
            $m.assetPattern | Should Not BeNullOrEmpty
        }
        $allowLine = (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts\update.ps1') -Raw)
        $allowRe = ([regex]::Match($allowLine, '\$StandaloneAllow\s*=\s*''([^'']+)''')).Groups[1].Value
        ('catalogs\engines.json' -match $allowRe) | Should Be $true
        ('catalogs\workshop.json' -match $allowRe) | Should Be $true
        ('scripts\get-workshop.ps1' -match $allowRe) | Should Be $true
        ('scripts\get-news.ps1' -match $allowRe) | Should Be $true
        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            foreach ($k in @('nav.workshop', 'nav.engines', 'nav.news', 'ws.title', 'ws.sub', 'eng.title', 'eng.rec_title', 'eng.game_ok', 'news.title', 'news.refresh', 'news.open')) {
                $msgs.$k | Should Not BeNullOrEmpty
            }
        }
    }

    It 'parses GitHub Atom and gtahub RSS feeds cleanly in get-news.ps1 and blocks unsafe URLs/paths in get-workshop.ps1' {
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        $newsScript = Join-Path $repoRoot 'scripts\get-news.ps1'
        $nt = $null; $ne = $null
        $nAst = [Management.Automation.Language.Parser]::ParseFile($newsScript, [ref]$nt, [ref]$ne)
        $ne.Count | Should Be 0
        foreach ($fn in $nAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Convert-HtmlToPlain', 'Extract-VersionTag', 'Parse-FeedXml', 'Get-FeedSources', 'Test-LikelyFrench', 'Test-ShouldTranslateTitle', 'Parse-GoogleTranslateJson') }, $false)) {
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        (Test-LikelyFrench 'v1.1.1') | Should Be $true
        (Test-LikelyFrench ('Correctif pour les vitres et la lumi' + [char]0x00e8 + 're')) | Should Be $true
        (Test-LikelyFrench 'Motorbikes and quads fixed after your feedback') | Should Be $false
        (Test-ShouldTranslateTitle 'Homestead 0.2.0-rc.25') | Should Be $false
        (Test-ShouldTranslateTitle 'v1.14: photos for the Boutique') | Should Be $true
        $tr1 = Parse-GoogleTranslateJson -JsonText '[["Motos et quads","en"]]' -ExpectedCount 1
        $tr1[0] | Should Be 'Motos et quads'
        $tr2 = Parse-GoogleTranslateJson -JsonText ("[[""version" + [char]0x00a0 + "1.1"",""en""],[""Correctif"",""en""]]") -ExpectedCount 2
        $tr2[0] | Should Be 'version 1.1'
        $tr2[1] | Should Be 'Correctif'
        $atomXml = '<feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Tequila v0.4.3</title><updated>2026-12-19T03:27:29Z</updated><link href="https://github.com/recompdev/tequila/releases/tag/v0.4.3"/><content type="html">&lt;p&gt;Fixed &lt;b&gt;T-pose&lt;/b&gt; bug https://github.com/recompdev/tequila/compare/v0.4.2...v0.4.3&lt;/p&gt;</content></entry></feed>'
        $aRes = @(Parse-FeedXml -XmlText $atomXml -SourceId 'tequila' -SourceName 'Tequila' -Kind 'engine' -FallbackUrl 'https://github.com/recompdev/tequila' -Take 1)
        $aRes.Count | Should Be 1
        $aRes[0].title | Should Be 'Tequila v0.4.3'
        $aRes[0].version | Should Be 'v0.4.3'
        $aRes[0].summary | Should Match 'Fixed T-pose bug'
        ($aRes[0].summary -match 'https?://') | Should Be $false

        $rssXml = '<rss><channel><item><title>Homestead rc.21</title><pubDate>Sat, 19 Dec 2026 20:39:49 GMT</pubDate><link>https://git.gtahub.st/seven/homestead/releases/tag/v0.2.0-rc.21</link><description>Garages fix</description></item></channel></rss>'
        $rRes = @(Parse-FeedXml -XmlText $rssXml -SourceId 'homestead' -SourceName 'Homestead' -Kind 'mod' -FallbackUrl 'https://git.gtahub.st/seven/homestead' -Take 1)
        $rRes.Count | Should Be 1
        $rRes[0].title | Should Be 'Homestead rc.21'
        $rRes[0].version | Should Be 'v0.2.0-rc.21'

        $allSrc = @(Get-FeedSources (Join-Path $repoRoot 'catalogs'))
        ($allSrc.Count -ge 22) | Should Be $true
        (@($allSrc | Where-Object id -eq 'samesky').Count) | Should Be 1

        $wsScript = Join-Path $repoRoot 'scripts\get-workshop.ps1'
        $wt = $null; $we = $null
        $wAst = [Management.Automation.Language.Parser]::ParseFile($wsScript, [ref]$wt, [ref]$we)
        $we.Count | Should Be 0
        $script:AllowedHosts = @('github.com', 'api.github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com', 'raw.githubusercontent.com', 'git.gtahub.st')
        foreach ($fn in $wAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Test-AllowedUrl', 'Test-SafeRelativePath', 'Parse-ExpandedAssetsHtml') }, $false)) {
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $eaSample = '<ul><li class="Box-row"><a href="/recompdev/tequila/releases/download/v0.4.3/tequila-win64.zip">tequila-win64.zip</a><span>sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef</span></li></ul>'
        $eaAssets = @(Parse-ExpandedAssetsHtml $eaSample)
        $eaAssets.Count | Should Be 1
        $eaAssets[0].name | Should Be 'tequila-win64.zip'
        $eaAssets[0].browser_download_url | Should Be 'https://github.com/recompdev/tequila/releases/download/v0.4.3/tequila-win64.zip'
        $eaAssets[0].digest | Should Be 'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
        (Test-AllowedUrl 'https://github.com/recompdev/tequila/releases/download/v0.4.3/tequila-win64.zip') | Should Be $true
        (Test-AllowedUrl 'https://git.gtahub.st/TrustNo1/Darner/releases/download/v1/darner.exe') | Should Be $true
        (Test-AllowedUrl 'http://github.com/evil/file.zip') | Should Be $false
        (Test-AllowedUrl 'https://evil.example.com/payload.exe') | Should Be $false
        (Test-AllowedUrl 'magnet:?xt=urn:btih:1234') | Should Be $false
        (Test-SafeRelativePath 'mods\homestead.dll') | Should Be $true
        (Test-SafeRelativePath '..\evil.dll') | Should Be $false
        (Test-SafeRelativePath 'C:\Windows\evil.dll') | Should Be $false
    }

    It 'normalizes version tags, resolves latest feed versions, ships Launcher-GTA-VI.exe, and covers pro-polish locales' {
        (Normalize-VersionTag 'v1.13') | Should Be '1.13'
        (Normalize-VersionTag 'V0.2.0-RC.21') | Should Be '0.2.0-rc.21'
        (Normalize-VersionTag '  1.0.0  ') | Should Be '1.0.0'
        (Normalize-VersionTag '') | Should Be ''

        $fakeFeed = [pscustomobject]@{
            items = @(
                [pscustomobject]@{ sourceId = 'tequila'; version = 'v0.4.3' },
                [pscustomobject]@{ sourceId = 'vise'; version = 'v0.9.1' }
            )
        }
        (Get-LatestFeedVersion 'tequila' $fakeFeed) | Should Be 'v0.4.3'
        (Get-LatestFeedVersion 'vise' $fakeFeed) | Should Be 'v0.9.1'
        (Get-LatestFeedVersion 'unknown' $fakeFeed) | Should Be ''
        (Get-LatestFeedVersion 'tequila' $null) | Should Be ''

        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        (Test-Path -LiteralPath (Join-Path $repoRoot 'scripts\LauncherStub.cs') -PathType Leaf) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $repoRoot 'apps\darner\launcher-gtavi.ico') -PathType Leaf) | Should Be $true
        $allowLine = (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts\update.ps1') -Raw)
        $allowRe = ([regex]::Match($allowLine, '\$StandaloneAllow\s*=\s*''([^'']+)''')).Groups[1].Value
        ('scripts\LauncherStub.cs' -match $allowRe) | Should Be $true
        ('apps\darner\launcher-gtavi.ico' -match $allowRe) | Should Be $true
        ('Launcher-GTA-VI.cmd' -match $allowRe) | Should Be $true

        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            foreach ($k in @('tab.workshop', 'tab.engines', 'tab.news', 'home.onboard_title', 'home.step1_ok', 'home.step1_todo', 'home.step2_ok', 'home.step2_todo', 'home.step3', 'home.status_crashed', 'ws.cat.installed', 'ws.stats', 'ws.badge.uptodate', 'ws.badge.update_avail', 'ws.toast_on', 'ws.toast_off', 'notif.ws_update_one', 'notif.ws_update_many', 'notif.news_one', 'notif.news_many', 'notif.bell_active', 'sys.update_engine', 'sys.export_support', 'sys.export_support_ok', 'sys.backup_saves', 'sys.backup_saves_ok', 'sys.defender_excl', 'sys.defender_confirm', 'sys.defender_ok', 'update.toast_with_eng', 'update.toast_eng_also', 'update.toast_eng_title', 'update.toast_eng_sub', 'update.toast_install_eng')) {
                $msgs.$k | Should Not BeNullOrEmpty
            }
        }

        # Exact version update detection (never triggers false positives on untracked ZIP timestamps)
        $feNew = [pscustomobject]@{ sourceId = 'homestead'; version = 'v0.2.0-rc.21'; published = '2026-12-20T01:00:00Z' }
        (Test-WorkshopItemHasUpdate $true 'v0.2.0-rc.20' '' $feNew) | Should Be $true
        (Test-WorkshopItemHasUpdate $true 'v0.2.0-rc.21' '' $feNew) | Should Be $false
        $preMod = Join-Path $dir 'pre-workshop-homestead.dll'
        [IO.File]::WriteAllText($preMod, 'MZ')
        (Test-WorkshopItemHasUpdate $true '' $preMod $feNew) | Should Be $false

        # Get-WorkshopCatalog prefers whichever catalog file is newer
        $catA = Join-Path $dir 'catA'; $catB = Join-Path $dir 'catB'
        New-Item -ItemType Directory -Force (Join-Path $catA 'catalogs'), (Join-Path $catB 'catalogs') | Out-Null
        [IO.File]::WriteAllText((Join-Path $catA 'catalogs\engines.json'), '{"engines":[{"id":"old"}]}')
        [IO.File]::WriteAllText((Join-Path $catB 'catalogs\engines.json'), '{"engines":[{"id":"new1"},{"id":"new2"}]}')
        [IO.File]::SetLastWriteTimeUtc((Join-Path $catA 'catalogs\engines.json'), [DateTime]'2026-12-19T10:00:00Z')
        [IO.File]::SetLastWriteTimeUtc((Join-Path $catB 'catalogs\engines.json'), [DateTime]'2026-12-20T10:00:00Z')
        (@(Get-WorkshopCatalog 'engine' $catA $catB).Count) | Should Be 2

        # Companion files (FasterMP/SixM: sixm.dll + sixm_host.dll) toggle together cleanly
        $compDir = Join-Path $dir 'comp-mods'
        New-Item -ItemType Directory -Force $compDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $compDir 'sixm.dll'), 'MZ')
        [IO.File]::WriteAllText((Join-Path $compDir 'sixm_host.dll'), 'MZ')
        $fakeSixm = [pscustomobject]@{ id = 'fastermp'; installType = 'dll-mods'; primaryFile = 'sixm.dll'; companionFiles = @('sixm_host.dll'); toggleable = $true }
        (Set-WorkshopModEnabled $fakeSixm $compDir $dir $dir $false) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $compDir 'sixm.dll.disabled')) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $compDir 'sixm_host.dll.disabled')) | Should Be $true
        (Set-WorkshopModEnabled $fakeSixm $compDir $dir $dir $true) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $compDir 'sixm.dll')) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $compDir 'sixm_host.dll')) | Should Be $true

        # VISE plugin (NativeFirstPerson) resolves inside runnerDir\plugins and toggles safely
        $plugDir = Join-Path $dir 'plugins'
        New-Item -ItemType Directory -Force $plugDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $plugDir 'NativeFirstPerson.asi'), 'MZ')
        $fakeNfp = [pscustomobject]@{ id = 'native-first-person'; installType = 'vise-plugin'; primaryFile = 'plugins/NativeFirstPerson.asi'; toggleable = $true }
        (Set-WorkshopModEnabled $fakeNfp $compDir $dir $dir $false) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $plugDir 'NativeFirstPerson.asi.disabled')) | Should Be $true
        (Set-WorkshopModEnabled $fakeNfp $compDir $dir $dir $true) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $plugDir 'NativeFirstPerson.asi')) | Should Be $true

        # Single VISE Luau script (Sorry Officer!) resolves inside runnerDir\scripts and toggles safely
        $scrDir = Join-Path $dir 'scripts'
        New-Item -ItemType Directory -Force $scrDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $scrDir 'sorryofficer.luau'), '-- luau')
        $fakeSo = [pscustomobject]@{ id = 'sorry-officer'; installType = 'vise-luau-single'; primaryFile = 'scripts/sorryofficer.luau'; toggleable = $true }
        (Set-WorkshopModEnabled $fakeSo $compDir $dir $dir $false) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $scrDir 'sorryofficer.luau.disabled')) | Should Be $true
        (Set-WorkshopModEnabled $fakeSo $compDir $dir $dir $true) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $scrDir 'sorryofficer.luau')) | Should Be $true

        # Update check parser separates launcher software fixes from optional darner.exe updates
        $pBoth = Parse-UpdateCheckLine 'New: 4a12dac (fix UI) | Engine: v2026.12.20-nolan-opti'
        $pBoth.HasLauncher | Should Be $true
        $pBoth.Launcher | Should Be '4a12dac (fix UI)'
        $pBoth.HasEngine | Should Be $true
        $pBoth.Engine | Should Be 'v2026.12.20-nolan-opti'

        $pFix = Parse-UpdateCheckLine 'New: 4a12dac (fix UI)'
        $pFix.HasLauncher | Should Be $true
        $pFix.HasEngine | Should Be $false

        $pEng = Parse-UpdateCheckLine 'Engine: v2026.12.20-nolan-opti'
        $pEng.HasLauncher | Should Be $false
        $pEng.HasEngine | Should Be $true
        $pEng.Engine | Should Be 'v2026.12.20-nolan-opti'

        # Support ZIP bundles summary + latest play log + ViceHook crash log without touching saves
        $supLogs = Join-Path $dir 'sup-logs'; $supMods = Join-Path $dir 'sup-mods'; $supRun = Join-Path $dir 'sup-run'
        New-Item -ItemType Directory -Force $supLogs, $supMods, $supRun | Out-Null
        [IO.File]::WriteAllText((Join-Path $supLogs 'darner-play-20261220-010000-1.log'), 'play log 1')
        [IO.File]::WriteAllText((Join-Path $supMods 'ViceHook-crash.txt'), '0xC0000005')
        [IO.File]::WriteAllText((Join-Path $supMods 'homestead-owned.tsv'), 'private save')
        [IO.File]::WriteAllText((Join-Path $supRun 'vise.log'), 'vise ok')
        $supZip = Join-Path $dir 'support-out.zip'
        $cnt = Export-SupportZip $supZip $supLogs $supMods $supRun 'GPU: RTX 4080'
        $cnt | Should Be 4
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zr = [IO.Compression.ZipFile]::OpenRead($supZip)
        try {
            $names = @($zr.Entries | ForEach-Object FullName)
            ($names -contains 'system-summary.txt') | Should Be $true
            ($names -contains 'logs/darner-play-20261220-010000-1.log') | Should Be $true
            ($names -contains 'mods/ViceHook-crash.txt') | Should Be $true
            ($names -contains 'runner/vise.log') | Should Be $true
            ($names -contains 'mods/homestead-owned.tsv') | Should Be $false
        } finally { $zr.Dispose() }

        # Guided tour defines 7 valid pages (including Gallery) and complete beginner-friendly FR/EN translations
        $tourSteps = @(Get-GuidedTourSteps)
        $tourSteps.Count | Should Be 7
        (($tourSteps | ForEach-Object Page) -join ',') | Should Be 'home,engines,workshop,settings,news,gallery,system'
        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            foreach ($tk in @('sys.replay_tour', 'tour.badge', 'tour.skip', 'tour.prev', 'tour.next', 'tour.done', 'ws.btn.update_all', 'ws.toast_update_all', 'eng.rec_cta_launch', 'eng.rec_cta_install', 'news.open_workshop', 'news.open_engines', 'pack.aniso_16x.title', 'pack.aniso_16x.sub', 'pack.aniso_16x.why')) {
                $msgs.$tk | Should Not BeNullOrEmpty
            }
            foreach ($ts in $tourSteps) {
                $msgs.($ts.TitleKey) | Should Not BeNullOrEmpty
                $msgs.($ts.DescKey)  | Should Not BeNullOrEmpty
                $msgs.($ts.TipKey)   | Should Not BeNullOrEmpty
                $blob = "$($msgs.($ts.TitleKey)) $($msgs.($ts.DescKey)) $($msgs.($ts.TipKey))"
                ($blob -match '(?i)antivirus|defender|game_scarlett_master') | Should Be $false
            }
        }

        # Get-RunLogs excludes .err.log and diagnostic logs while keeping real play logs
        $oldLogs2 = $logsDir
        $fltLogs = Join-Path $dir 'flt-logs'
        New-Item -ItemType Directory -Force $fltLogs | Out-Null
        foreach ($fn in @('darner-play-20261220-033211-17068.log', 'darner-preload-20261220-024625-1.log', 'darner-diag-20261219.log', 'darner-homestead-test-20261219.log', 'darner-sdl3-check-20261219.err.log', 'darner-play-20261220-033211-17068.err.log')) {
            [IO.File]::WriteAllText((Join-Path $fltLogs $fn), 'x')
        }
        $logsDir = $fltLogs
        $keptRuns = @(Get-RunLogs)
        $keptRuns.Count | Should Be 1
        $keptRuns[0].Name | Should Be 'darner-play-20261220-033211-17068.log'
        $logsDir = $oldLogs2

        # get-news.ps1 strips control/replacement chars and resolves real version from latest-liquid rolling tags
        $nsAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'scripts\get-news.ps1'), [ref]$tokens, [ref]$errors)
        foreach ($nfn in $nsAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Convert-HtmlToPlain', 'Extract-VersionTag') }, $false)) {
            . ([scriptblock]::Create($nfn.Extent.Text))
        }
        (Convert-HtmlToPlain ("Build (" + [char]0x0B + "2026.12.20-opti2" + [char]0xFFFD + ")")) | Should Be 'Build ( 2026.12.20-opti2 )'
        (Extract-VersionTag 'Darner Liquid Optimized (v2026.12.20-opti2)' 'https://github.com/freezouille/Darner-fix/releases/tag/latest-liquid') | Should Be 'v2026.12.20-opti2'
        (Extract-VersionTag 'ViceHook 0.27.1' 'https://github.com/0x000NULL/vicehook/releases/tag/v0.27.1') | Should Be 'v0.27.1'

        # Pack aniso_16x (PR #945) is exposed opt-in when darner.exe supports DARNER_ANISO
        $fakeAniso = Join-Path $dir 'fake-darner-aniso.exe'
        [IO.File]::WriteAllText($fakeAniso, 'DARNER_UPSCALER DARNER_FRAME_GENERATION DARNER_ANISO')
        $script:DarnerExe = $fakeAniso
        $script:State = @{ packs = @{}; auto = $true }
        $anPc = [pscustomobject]@{
            Vendor = 'nvidia'; Rtx = 40; HwRt = $true; DlssFiles = $true; DlssFg = $true; DlssRr = $true; FsrFiles = $true; Fsr4 = $false
            Gpu = [pscustomobject]@{ Vendor = 'nvidia'; Name = 'RTX 4080'; BudgetMB = 15280 }; RamFreeGB = 20; CommitFreeGB = 50; Threads = 24
        }
        $anProf = [pscustomobject]@{ console = 'series-x'; res = '1440'; dlss = 'quality'; fg = 2; fgType = 'dlss'; fps = 30; rt = 'hardware' }
        $anPack = @(Get-Packs $anPc $anProf | Where-Object Id -eq 'aniso_16x')
        $anPack.Count | Should Be 1
        $anPack[0].Usable | Should Be $true
        $anPack[0].Recommended | Should Be $false
        $anPack[0].Set['DARNER_ANISO'] | Should Be '16'
        $script:DarnerExe = 'C:\nowhere\darner.exe'

        # VI Emotes: full-package asset pattern, companion plugin toggling, and VISE overlay auto-config
        $wsCatalog = (Get-Content -LiteralPath (Join-Path $repoRoot 'catalogs\workshop.json') -Raw -Encoding UTF8 | ConvertFrom-Json).mods
        $viMod = $wsCatalog | Where-Object { $_.id -eq 'vi-emotes' } | Select-Object -First 1
        $viMod | Should Not BeNullOrEmpty
        ('VI-Emotes-v1.2.1.zip' -match $viMod.assetPattern) | Should Be $true
        ('VI-Emotes-v2.0.zip' -match $viMod.assetPattern) | Should Be $true
        ('VI-Emotes-v1.2.1-hotfix.zip' -match $viMod.assetPattern) | Should Be $false
        ('VI-Emotes-v1.2-update.zip' -match $viMod.assetPattern) | Should Be $false
        $viMod.requiresViseOverlay | Should Be $true

        $viRun = Join-Path $dir 'vi-emotes-run'
        $viMods = Join-Path $dir 'vi-emotes-mods'
        New-Item -ItemType Directory -Force (Join-Path $viRun 'scripts'), (Join-Path $viRun 'plugins'), $viMods | Out-Null
        [IO.File]::WriteAllText((Join-Path $viRun 'scripts\vi_emotes.luau'), '-- emotes')
        [IO.File]::WriteAllText((Join-Path $viRun 'plugins\vi-emotes-pose.asi'), 'MZ')
        (Set-WorkshopModEnabled $viMod $viMods $viRun $dir $false) | Should Be $true
        (Test-Path (Join-Path $viRun 'scripts\vi_emotes.luau.disabled')) | Should Be $true
        (Test-Path (Join-Path $viRun 'plugins\vi-emotes-pose.asi.disabled')) | Should Be $true
        (Set-WorkshopModEnabled $viMod $viMods $viRun $dir $true) | Should Be $true
        (Test-Path (Join-Path $viRun 'scripts\vi_emotes.luau')) | Should Be $true
        (Test-Path (Join-Path $viRun 'plugins\vi-emotes-pose.asi')) | Should Be $true

        $gwAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'scripts\get-workshop.ps1'), [ref]$tokens, [ref]$errors)
        foreach ($gfn in $gwAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Enable-ViseOverlayForHud' }, $false)) {
            . ([scriptblock]::Create($gfn.Extent.Text))
        }
        [IO.File]::WriteAllText((Join-Path $viRun 'vise.ini'), "[vise]`r`ntick_hz = 30`r`nenable_overlay = false`r`n")
        Enable-ViseOverlayForHud -TargetRunnerDir $viRun
        (Test-Path (Join-Path $viRun 'vise.ini.bak-no-overlay')) | Should Be $true
        $viIni = Get-Content (Join-Path $viRun 'vise.ini') -Raw
        ($viIni -match 'enable_overlay = true') | Should Be $true
        ($viIni -match 'frame_gen_compat = off') | Should Be $true
        ($viIni -match 'tick_hz = 30') | Should Be $true

        # Spider-Man Web Shooters external-tool entry pre-installs VISE + auto-configures VISE overlay
        $spMod = $wsCatalog | Where-Object { $_.id -eq 'spiderman-webshooters' } | Select-Object -First 1
        $spMod | Should Not BeNullOrEmpty
        $spMod.installType | Should Be 'external-tool'
        ('WebShooters-GTA6.zip' -match $spMod.assetPattern) | Should Be $true
        ($spMod.deps -contains 'vise') | Should Be $true
        $spMod.requiresViseOverlay | Should Be $true

        # Homestead excludes Linux -pengvin.zip and matches Windows zip
        $hsMod = $wsCatalog | Where-Object { $_.id -eq 'homestead' } | Select-Object -First 1
        $hsMod | Should Not BeNullOrEmpty
        ('Homestead-0.2.0-rc.24.zip' -match $hsMod.assetPattern) | Should Be $true
        ('Homestead-0.2.0-rc.24-pengvin.zip' -match $hsMod.assetPattern) | Should Be $false

        # Real Car Logos + Modmee + VI:MP external-tool paths, setup-needed state, and DARNER_HOME mods alignment
        (Get-DarnerModsDir 'C:\Users\bagge\AppData\Local\darner' 'D:\darner') | Should Be 'C:\Users\bagge\AppData\Local\darner\mods'
        (Get-DarnerModsDir '' 'D:\darner') | Should Be 'D:\darner\mods'

        $rclMod = $wsCatalog | Where-Object { $_.id -eq 'real-car-logos' } | Select-Object -First 1
        $rclMod | Should Not BeNullOrEmpty
        $rclMod.primaryFile | Should Be 'carswap.dll'
        $rclMod.installerFile | Should Be 'Installer.bat'

        $mmMod = $wsCatalog | Where-Object { $_.id -eq 'modmee-editor' } | Select-Object -First 1
        $mmMod | Should Not BeNullOrEmpty
        $mmMod.primaryFile | Should Be 'plugins/modmee.asi'
        $mmMod.installerFile | Should Be 'Install Modmee.exe'

        $rclBase = Join-Path $dir 'rcl-vhome'
        $rclMods = Join-Path $dir 'rcl-local-mods'
        $rclRun  = Join-Path $dir 'rcl-runner'
        $rclPkg  = Join-Path $rclBase 'workshop-packages\real-car-logos\Vrais-Logos-Voitures-1.7'
        New-Item -ItemType Directory -Force $rclMods, $rclRun, $rclPkg | Out-Null
        [IO.File]::WriteAllText((Join-Path $rclPkg 'Installer.bat'), '@echo off')
        $stPre = Get-WorkshopModState $rclMod $rclMods $rclRun $rclBase $null
        $stPre.Installed | Should Be $true
        $stPre.Enabled | Should Be $false
        $stPre.CanToggle | Should Be $false
        $stPre.NeedsSetup | Should Be $true
        (Split-Path $stPre.Installer -Leaf) | Should Be 'Installer.bat'
        (Set-WorkshopModEnabled $rclMod $rclMods $rclRun $rclBase $true) | Should Be $false

        # Once Installer.bat creates carswap.dll in %LOCALAPPDATA%\darner\mods, toggle activates and works cleanly
        [IO.File]::WriteAllText((Join-Path $rclMods 'carswap.dll'), 'MZ')
        $stPost = Get-WorkshopModState $rclMod $rclMods $rclRun $rclBase $null
        $stPost.Installed | Should Be $true
        $stPost.Enabled | Should Be $true
        $stPost.CanToggle | Should Be $true
        $stPost.NeedsSetup | Should Be $false
        (Set-WorkshopModEnabled $rclMod $rclMods $rclRun $rclBase $false) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $rclMods 'carswap.dll.disabled')) | Should Be $true
        (Set-WorkshopModEnabled $rclMod $rclMods $rclRun $rclBase $true) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $rclMods 'carswap.dll')) | Should Be $true

        # VI:MP resolves vimp.exe inside its workshop-packages folder rather than modsDir
        $vimpMod = $wsCatalog | Where-Object { $_.id -eq 'vi-mp' } | Select-Object -First 1
        $vimpPkg = Join-Path $rclBase 'workshop-packages\vi-mp'
        New-Item -ItemType Directory -Force $vimpPkg | Out-Null
        [IO.File]::WriteAllText((Join-Path $vimpPkg 'vimp.exe'), 'MZ')
        $stVimp = Get-WorkshopModState $vimpMod $rclMods $rclRun $rclBase $null
        $stVimp.Enabled | Should Be $true
        $stVimp.NeedsSetup | Should Be $false

        # NativeTransmission (VISE plugin) and Vehicle Care (ViceHook asi-single + ini) catalog entries
        $ntMod = $wsCatalog | Where-Object { $_.id -eq 'native-transmission' } | Select-Object -First 1
        $ntMod | Should Not BeNullOrEmpty
        ('NativeTransmission-v0.1.3.zip' -match $ntMod.assetPattern) | Should Be $true
        $ntMod.primaryFile | Should Be 'plugins/NativeTransmission.asi'
        ($ntMod.deps -contains 'vise') | Should Be $true

        $vcMod = $wsCatalog | Where-Object { $_.id -eq 'vehicle-care' } | Select-Object -First 1
        $vcMod | Should Not BeNullOrEmpty
        ('vehicle-care.asi' -match $vcMod.assetPattern) | Should Be $true
        ('vehicle-care.ini' -match $vcMod.extraAssetPattern) | Should Be $true
        $vcMod.primaryFile | Should Be 'vehicle-care.asi'
        ($vcMod.deps -contains 'vicehook') | Should Be $true

        # Repaired catalog entries: AuxVI/Spotify Radio rename, DualSense PS5 gtahub migration, Vodka Legacy zip rename
        $srMod = $wsCatalog | Where-Object { $_.id -eq 'spotify-radio' } | Select-Object -First 1
        $srMod | Should Not BeNullOrEmpty
        ('auxvi-0.8.1.zip' -match $srMod.assetPattern) | Should Be $true
        ('gta-vi-spotify-radio-0.6.0.zip' -match $srMod.assetPattern) | Should Be $true

        $dsMod = $wsCatalog | Where-Object { $_.id -eq 'dualsense-ps5' } | Select-Object -First 1
        $dsMod | Should Not BeNullOrEmpty
        $dsMod.provider | Should Be 'gtahub'
        ('dualsense-ps5.dll' -match $dsMod.assetPattern) | Should Be $true
        ('dualsense-ps5.ini' -match $dsMod.extraAssetPattern) | Should Be $true

        $engCatalog = (Get-Content -LiteralPath (Join-Path $repoRoot 'catalogs\engines.json') -Raw -Encoding UTF8 | ConvertFrom-Json).engines
        $vlEng = $engCatalog | Where-Object { $_.id -eq 'vodka-legacy' } | Select-Object -First 1
        $vlEng | Should Not BeNullOrEmpty
        ('vodka-win64.zip' -match $vlEng.assetPattern) | Should Be $true
        ('vodka-nomesh-v0.8-win64.zip' -match $vlEng.assetPattern) | Should Be $true
    }

    It 'reads ASAV save percentage, extracts phone photos, runs verify/repair, and covers gallery/discord/saves locales' {
        $repoRoot = Split-Path (Split-Path $here -Parent) -Parent
        $lTok = $null; $lErr = $null
        $lAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'scripts\launcher.ps1'), [ref]$lTok, [ref]$lErr)
        $lErr.Count | Should Be 0
        foreach ($lfn in $lAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Read-SaveProgress', 'Get-TotalPlaytimeSeconds', 'Extract-GamePhotoJpeg', 'Get-SaveBackupSlots', 'Invoke-IntegrityRepair') }, $false)) {
            . ([scriptblock]::Create($lfn.Extent.Text))
        }
        $tmpRoot = Join-Path $dir 'official-features'
        New-Item -ItemType Directory -Force $tmpRoot | Out-Null

        # 1. Read-SaveProgress on synthetic ASAV header (70.29%, slot 15, mission title)
        $sarcDir = Join-Path $tmpRoot 'data\7952987A\saves\SARC0015~abc\v10'
        New-Item -ItemType Directory -Force $sarcDir | Out-Null
        $buf = New-Object byte[] 0x200
        [Text.Encoding]::ASCII.GetBytes('ASAV').CopyTo($buf, 0)
        [BitConverter]::GetBytes([uint64]1797815062).CopyTo($buf, 0x20)
        [Text.Encoding]::Unicode.GetBytes('(Auto) Voitures de fonction').CopyTo($buf, 0x28)
        [BitConverter]::GetBytes([single]70.29).CopyTo($buf, 0x158)
        [BitConverter]::GetBytes([uint32]15).CopyTo($buf, 0x15C)
        [IO.File]::WriteAllBytes((Join-Path $sarcDir '0'), $buf)
        $sp = Read-SaveProgress (Join-Path $tmpRoot 'data')
        $sp.Found | Should Be $true
        ([math]::Abs($sp.Percent - 70.29) -lt 0.05) | Should Be $true
        $sp.Name | Should Be '(Auto) Voitures de fonction'
        $sp.Slot | Should Be 15

        # 2. Extract-GamePhotoJpeg extracts embedded JPEG at offset 396
        $asavPhoto = Join-Path $tmpRoot 'GA410_123456'
        $pBuf = New-Object byte[] 600
        [Text.Encoding]::ASCII.GetBytes('ASAV').CopyTo($pBuf, 0)
        $pBuf[396] = 0xFF; $pBuf[397] = 0xD8; $pBuf[398] = 0xFF; $pBuf[399] = 0xE0
        $pBuf[598] = 0xFF; $pBuf[599] = 0xD9
        [IO.File]::WriteAllBytes($asavPhoto, $pBuf)
        $jpgOut = Extract-GamePhotoJpeg $asavPhoto (Join-Path $tmpRoot 'gal-cache')
        ($jpgOut -and (Test-Path $jpgOut)) | Should Be $true
        $jpgBytes = [IO.File]::ReadAllBytes($jpgOut)
        $jpgBytes[0] | Should Be 0xFF
        $jpgBytes[1] | Should Be 0xD8
        $jpgBytes.Length | Should Be 204

        # 3. Invoke-IntegrityRepair fixes vise.ini and quarantines duplicate ViceHook.dll
        $repRun = Join-Path $tmpRoot 'runner'
        $repGameMods = Join-Path $tmpRoot 'game\mods'
        New-Item -ItemType Directory -Force $repRun, $repGameMods | Out-Null
        $iniP = Join-Path $repRun 'vise.ini'
        $dupP = Join-Path $repGameMods 'ViceHook.dll'
        [IO.File]::WriteAllText($iniP, "[vise]`r`nenable_overlay = false`r`nframe_gen_compat = auto`r`n")
        [IO.File]::WriteAllText($dupP, 'MZ_DUP')
        $fakeScan = @(
            [pscustomobject]@{ Id = 'vise'; Status = 'warn'; Fixable = $true; ViseIni = $iniP },
            [pscustomobject]@{ Id = 'mods'; Status = 'fix'; Fixable = $true; DupVhPath = $dupP; BadFiles = @() }
        )
        $repRes = Invoke-IntegrityRepair $fakeScan $repRun
        $repRes.Fixed | Should Be 2
        (Test-Path ($dupP + '.dup.bak')) | Should Be $true
        (Test-Path $dupP) | Should Be $false
        $iniAfter = Get-Content $iniP -Raw
        ($iniAfter -match 'enable_overlay = true') | Should Be $true
        ($iniAfter -match 'frame_gen_compat = off') | Should Be $true

        # 4. Fullscreen width scaling, dstorage path, crash diagnosis, and 1-click Workshop mod presets
        (Get-FullscreenCanvasWidth 2560 1440) | Should Be 1280
        (Get-FullscreenCanvasWidth 3440 1440) | Should Be 1720
        (Get-FullscreenCanvasWidth 1280 800)  | Should Be 1180
        (Get-DstorageCacheDir 'D:\darner-cache') | Should Be 'D:\darner-cache\dstorage'
        (Get-DstorageCacheDir '') | Should Be ''

        $cMods = Join-Path $tmpRoot 'crash-mods'
        New-Item -ItemType Directory -Force $cMods | Out-Null
        (Get-CrashDiagnosis ([pscustomobject]@{ Ended = 'closed' }) $cMods).Crashed | Should Be $false
        (Get-CrashDiagnosis ([pscustomobject]@{ Ended = 'crashed'; FgAccessDenied = $true; BudgetMB = 15000; FilledMB = 9000 }) $cMods).Key | Should Be 'home.crash_fg'
        (Get-CrashDiagnosis ([pscustomobject]@{ Ended = 'crashed'; FgAccessDenied = $false; BudgetMB = 15000; FilledMB = 14600 }) $cMods).Key | Should Be 'home.crash_vram'
        [IO.File]::WriteAllText((Join-Path $cMods 'ViceHook-crash.txt'), '0xC0000005')
        (Get-CrashDiagnosis ([pscustomobject]@{ Ended = 'crashed'; FgAccessDenied = $false; BudgetMB = 15000; FilledMB = 8000 }) $cMods).Key | Should Be 'home.crash_vh'

        $pMods = Join-Path $tmpRoot 'preset-mods'
        $pRun  = Join-Path $tmpRoot 'preset-run'
        New-Item -ItemType Directory -Force $pMods, $pRun | Out-Null
        [IO.File]::WriteAllText((Join-Path $pMods 'homestead.dll'), 'MZ')
        [IO.File]::WriteAllText((Join-Path $pMods 'DynamicWeatherSeasons.asi'), 'MZ')
        [IO.File]::WriteAllText((Join-Path $pMods 'SameSky.asi.disabled'), 'MZ')
        $presetCatalog = @(
            [pscustomobject]@{ id = 'homestead'; installType = 'dll-mods'; primaryFile = 'homestead.dll'; toggleable = $true; conflictsWith = @() },
            [pscustomobject]@{ id = 'dws'; installType = 'asi-mods'; primaryFile = 'DynamicWeatherSeasons.asi'; toggleable = $true; conflictsWith = @('SameSky.asi') },
            [pscustomobject]@{ id = 'samesky'; installType = 'asi-single'; primaryFile = 'SameSky.asi'; toggleable = $true; conflictsWith = @('DynamicWeatherSeasons.asi') }
        )
        $rSolo = Invoke-WorkshopModPreset 'solo' $presetCatalog $pMods $pRun $tmpRoot @()
        $rSolo.Changed | Should Be 2
        ($rSolo.Captured -join ',') | Should Be 'homestead,dws'
        (Test-Path (Join-Path $pMods 'homestead.dll.disabled')) | Should Be $true
        (Test-Path (Join-Path $pMods 'DynamicWeatherSeasons.asi.disabled')) | Should Be $true
        $rRest = Invoke-WorkshopModPreset 'restore' $presetCatalog $pMods $pRun $tmpRoot $rSolo.Captured
        $rRest.Changed | Should Be 2
        (Test-Path (Join-Path $pMods 'homestead.dll')) | Should Be $true
        (Test-Path (Join-Path $pMods 'DynamicWeatherSeasons.asi')) | Should Be $true
        (Test-Path (Join-Path $pMods 'SameSky.asi.disabled')) | Should Be $true
        $rAll = Invoke-WorkshopModPreset 'all' $presetCatalog $pMods $pRun $tmpRoot @()
        # Conflict guard keeps SameSky disabled when DynamicWeatherSeasons is already enabled
        (Test-Path (Join-Path $pMods 'DynamicWeatherSeasons.asi')) | Should Be $true
        (Test-Path (Join-Path $pMods 'SameSky.asi.disabled')) | Should Be $true

        # Multi-track labels, track ordering, and 5 new trailer scene moods (bg-09..bg-13)
        (Format-TrackLabel 'music-02-love-is-a-long-road.mp3') | Should Be 'Love Is A Long Road'
        (Format-TrackLabel 'music-03-hot-together.mp3') | Should Be 'Hot Together'
        (Format-TrackLabel 'music-04-flower-in-a-hurricane.mp3') | Should Be 'Flower in a Hurricane'
        (Format-TrackLabel 'music-05-rhyno.mp3') | Should Be 'RHYNO'
        (Format-TrackLabel 'music-06-burn-this-shit-down.mp3') | Should Be 'Burn This Shit Down'
        $oldRepoT = $repo; $oldVhT = $vhome
        $tRoot = Join-Path $tmpRoot 'theme-order'
        New-Item -ItemType Directory -Force (Join-Path $tRoot 'theme') | Out-Null
        foreach ($mf in @('music-06-burn-this-shit-down.mp3','music-04-flower-in-a-hurricane.mp3','music-gta6-drop.mp3','music-05-rhyno.mp3','music-02-love-is-a-long-road.mp3','music-03-hot-together.mp3','sfx-launch-drop.mp3','music-02-love-is-a-long-road.mp3.pending','custom-vice.mp3')) {
            [IO.File]::WriteAllText((Join-Path $tRoot "theme\$mf"), 'mp3')
        }
        $repo = $tRoot; $vhome = (Join-Path $tmpRoot 'empty-vh')
        $trk = @(Get-ThemeTracks)
        $repo = $oldRepoT; $vhome = $oldVhT
        (($trk | ForEach-Object Name) -join ',') | Should Be 'music-gta6-drop.mp3,music-02-love-is-a-long-road.mp3,music-03-hot-together.mp3,music-04-flower-in-a-hurricane.mp3,music-05-rhyno.mp3,music-06-burn-this-shit-down.mp3,custom-vice.mp3'
        (Get-SceneMood 'bg-09-vice-highway').Label | Should Be 'Vice Highway'
        (Get-SceneMood 'bg-10-everglades').Label | Should Be 'Everglades'
        (Get-SceneMood 'bg-11-vice-sign').Label | Should Be 'Vice Sign'
        (Get-SceneMood 'bg-12-pink-smoke').Label | Should Be 'Pink Smoke'
        (Get-SceneMood 'bg-13-rooftop-jump').Label | Should Be 'Rooftop Jump'

        # VICE HUB mod pack preset code export/import + CRC4 corruption check
        $allMods = @(Get-WorkshopCatalog 'mod' '' $repoRoot)
        $pCode = Export-ModPresetCode @('vicetwice', 'dws', 'homestead', 'dws')
        ($pCode -match '^VH1-dw\.hs\.vt-[0-9A-F]{4}$') | Should Be $true
        $decOk = Import-ModPresetCode $pCode $allMods
        $decOk.Ok | Should Be $true
        $decOk.Mods.Count | Should Be 3
        $badCrc = $pCode.Substring(0, $pCode.Length - 1) + $(if ($pCode.EndsWith('0')) { '1' } else { '0' })
        $decBad = Import-ModPresetCode $badCrc $allMods
        $decBad.Ok | Should Be $false
        $decBad.Reason | Should Be 'crc'
        (Import-ModPresetCode 'not-a-code' $allMods).Ok | Should Be $false

        # Multi-engine unified Hub: Sync-WorkshopModsToEngine + bin/ resolution + preserve .ini + clean removal
        $syncRoot = Join-Path $dir 'sync-test'
        $srcMods  = Join-Path $syncRoot 'src-mods'
        $srcVise  = Join-Path $syncRoot 'src-vise'
        $engLmb   = Join-Path $syncRoot 'eng-lmb'
        New-Item -ItemType Directory -Force -Path $srcMods, "$srcVise\plugins", "$srcVise\scripts", "$engLmb\bin\mods" | Out-Null
        Set-Content "$srcMods\DynamicWeatherSeasons.asi" 'dws-bytes' -Encoding ASCII
        Set-Content "$srcMods\SameSky.asi.disabled" 'disabled-bytes' -Encoding ASCII
        Set-Content "$srcVise\vise_core.dll" 'vise-core' -Encoding ASCII
        Set-Content "$srcVise\plugins\vicetwice.asi" 'vt-bytes' -Encoding ASCII
        Set-Content "$srcVise\scripts\drug_dealer.luau" 'vh-luau' -Encoding ASCII
        Set-Content "$srcVise\scripts\launcher.ps1" 'must-not-leak' -Encoding ASCII
        New-Item -ItemType Directory -Force -Path "$srcVise\scripts\tests" | Out-Null
        Set-Content "$srcVise\scripts\tests\launcher.Tests.ps1" 'must-not-leak' -Encoding ASCII
        Set-Content "$engLmb\bin\larp.exe" 'fake-exe' -Encoding ASCII
        Set-Content "$engLmb\bin\mods\ZombieMode.ini" 'language=fr' -Encoding ASCII
        Set-Content "$srcMods\ZombieMode.ini" 'language=en' -Encoding ASCII
        $lmbObj = [pscustomobject]@{ id = 'larp-more-better'; category = 'engine'; installType = 'engine-zip'; launchMode = 'gui-launcher'; fallbackExe = 'larp.exe' }
        (Get-EngineRuntimeDir $lmbObj $engLmb) | Should Be "$engLmb\bin"
        (Resolve-EngineDirectExe $lmbObj $engLmb) | Should Be "$engLmb\bin\larp.exe"
        (Test-EngineReadyForDirectLaunch $lmbObj $engLmb) | Should Be $false
        Set-Content "$engLmb\lmb.toml" '# ok' -Encoding ASCII
        (Test-EngineReadyForDirectLaunch $lmbObj $engLmb) | Should Be $true
        $sr1 = Sync-WorkshopModsToEngine $lmbObj $engLmb $srcMods $srcVise
        (Test-Path "$engLmb\bin\mods\DynamicWeatherSeasons.asi") | Should Be $true
        (Test-Path "$engLmb\bin\mods\SameSky.asi.disabled") | Should Be $false
        (Test-Path "$engLmb\bin\vise_core.dll") | Should Be $true
        (Test-Path "$engLmb\bin\plugins\vicetwice.asi") | Should Be $true
        (Test-Path "$engLmb\bin\scripts\drug_dealer.luau") | Should Be $true
        (Test-Path "$engLmb\bin\scripts\launcher.ps1") | Should Be $false
        (Test-Path "$engLmb\bin\scripts\tests\launcher.Tests.ps1") | Should Be $false
        ((Get-Content "$engLmb\bin\mods\ZombieMode.ini" -Raw).Trim()) | Should Be 'language=fr'
        # Toggle mod OFF in source -> next sync removes it cleanly from target engine!
        Move-Item "$srcMods\DynamicWeatherSeasons.asi" "$srcMods\DynamicWeatherSeasons.asi.disabled" -Force
        $sr2 = Sync-WorkshopModsToEngine $lmbObj $engLmb $srcMods $srcVise
        (Test-Path "$engLmb\bin\mods\DynamicWeatherSeasons.asi") | Should Be $false
        ($sr2.Removed -ge 1) | Should Be $true

        # 5. Every static T '...' and Uid="..." key in launcher.ps1 exists in both FR and EN locales
        $lSrc = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts\launcher.ps1') -Raw -Encoding UTF8
        $allKeys = New-Object Collections.Generic.HashSet[string]
        foreach ($km in [regex]::Matches($lSrc, '\bT\s+''([a-z0-9_.\-]+)''')) { [void]$allKeys.Add($km.Groups[1].Value) }
        foreach ($km in [regex]::Matches($lSrc, 'Uid="([a-z0-9_.\-]+)"')) { [void]$allKeys.Add($km.Groups[1].Value) }
        foreach ($lang in 'fr', 'en') {
            $msgs = (Get-Content -LiteralPath (Join-Path $repoRoot "locales\launcher\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).messages
            $missing = @($allKeys | Where-Object { -not $msgs.PSObject.Properties[$_] })
            ($missing -join ', ') | Should Be ''
        }

        # 6. Regression guard: never run a PowerShell scriptblock on a raw .NET ThreadPool thread (crashes PS 5.1 exit 5)
        #    and never call undefined Update-Chrome inside Set-StreamerMode.
        ($lSrc -match 'ThreadPool\]::QueueUserWorkItem') | Should Be $false
        ($lSrc -match '(?m)^\s*Update-Chrome\s*$') | Should Be $false
    }

    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
