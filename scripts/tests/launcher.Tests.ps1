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
$wanted = 'Get-IntOr', 'Get-RtxGeneration','Test-DlssPossible', 'Get-AutoProfile', 'Get-Profile', 'Get-CardKind', 'Get-Components', 'Get-MissingComponents'
foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $n.Name }, $false)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}
function T([string]$key) { $key }
$vhome = Join-Path ([IO.Path]::GetTempPath()) 'launcher-tests-home'
$script:DarnerExe = 'C:\nowhere\darner.exe'

function New-Pc([string]$name, [string]$vendor, [switch]$Windows10) {
    [pscustomobject]@{ Gpu = @{ Name = $name; Vendor = $vendor }; Rtx = (Get-RtxGeneration $name); Rig = $null; Tier = 1; Height = 1080; Hags = $true
        Windows10 = [bool]$Windows10; Agility = $null; DlssFiles = $false; DlssFg = $false; DlssPartial = $false
        FsrFiles = $false; FsrUpscaler = $false; FsrPartial = $false }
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
