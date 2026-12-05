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
    'Read-KeyFile', 'Get-SavedRt', 'Get-KnownSwitches', 'Test-WholeName', 'Test-HasSaves', 'Get-DataDir', 'Set-EnvValue', 'Set-StartEnvironment',
    'Get-ExtraSwitches', 'Get-PreloadKey', 'Get-Packs', 'Get-Workers', 'Get-TextureRoom', 'Get-Plan',
    'Save-NamedConfig', 'Use-NamedConfig', 'Remove-NamedConfig', 'Get-RunAnalysis', 'ConvertTo-Double', 'Get-Median', 'ConvertFrom-NvProfileStatus', 'Get-NvHeapMB'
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

    It "installs only the makers' own files (NVIDIA, AMD, Microsoft), never someone else's mod" {
        (@(Get-Components (New-Pc 'NVIDIA GeForce RTX 3080 Ti' 'NVIDIA' -Windows10) | ForEach-Object Script) -join ',') | Should Be 'get-nvidia-sdks.ps1,get-amd-fsr.ps1,get-d3d12.ps1'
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
        $before = $env:DARNER_DATA_DIR, $env:DARNER_STREAMLINE_DIR
        try {
            $script:EnvDataDir = $null; $script:EnvStreamline = $null; $script:EnvFidelityFx = $null
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\v\data'; Why = 'victory' }) ([pscustomobject]@{ StreamlinePass = $true; StreamlineDir = 'C:\src\nvidia-sdk' })
            ($env:DARNER_DATA_DIR, $env:DARNER_STREAMLINE_DIR) -join '|' | Should Be 'C:\v\data|C:\src\nvidia-sdk'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $false; StreamlineDir = 'C:\x' })
            [string]$env:DARNER_DATA_DIR | Should Be ''
            [string]$env:DARNER_STREAMLINE_DIR | Should Be ''
            # A folder named in Windows without the files in it: this source's folder, where they were found, wins.
            $script:EnvStreamline = 'C:\empty'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $true; StreamlineDir = 'C:\src\nvidia-sdk' })
            [string]$env:DARNER_STREAMLINE_DIR | Should Be 'C:\src\nvidia-sdk'
            Set-StartEnvironment ([pscustomobject]@{ Path = 'C:\d'; Why = 'default' }) ([pscustomobject]@{ StreamlinePass = $false; StreamlineDir = 'C:\empty' })
            [string]$env:DARNER_STREAMLINE_DIR | Should Be 'C:\empty'
            $script:EnvStreamline = $null
        } finally { $env:DARNER_DATA_DIR = $before[0]; $env:DARNER_STREAMLINE_DIR = $before[1] }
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
