[CmdletBinding()]
param(
    [string]$VivadoRoot = $env:XILINX_VIVADO,
    [switch]$Gui
)

$ErrorActionPreference = "Stop"

$SimDir = $PSScriptRoot
$RepoRoot = Split-Path -Parent $SimDir

function Find-VivadoRoot {
    param([string]$PreferredRoot)

    if ($PreferredRoot -and (Test-Path (Join-Path $PreferredRoot "settings64.bat"))) {
        return (Resolve-Path $PreferredRoot).Path
    }

    $candidateParents = @(
        "C:\Xilinx\Vivado",
        "C:\Program Files\Xilinx\Vivado"
    )

    foreach ($parent in $candidateParents) {
        if (-not (Test-Path $parent)) {
            continue
        }

        $versions = Get-ChildItem -Path $parent -Directory |
            Where-Object { Test-Path (Join-Path $_.FullName "settings64.bat") } |
            Sort-Object Name -Descending

        if ($versions.Count -gt 0) {
            return $versions[0].FullName
        }
    }

    throw "Could not find Vivado. Pass -VivadoRoot C:\Xilinx\Vivado\<version> or set XILINX_VIVADO."
}

function Quote-CmdArg {
    param([string]$Value)
    return '"' + ($Value -replace '"', '\"') + '"'
}

$VivadoRoot = Find-VivadoRoot $VivadoRoot
$SettingsBat = Join-Path $VivadoRoot "settings64.bat"

foreach ($digit in 0..9) {
    $datasetFile = Join-Path $RepoRoot "data\mnist_digits_0_to_9\digit_${digit}_binary.txt"
    if (-not (Test-Path $datasetFile)) {
        throw "Missing dataset file: $datasetFile"
    }
}

$lutFile = Join-Path $RepoRoot "data\model\lut\sigContent.mif"
if (-not (Test-Path $lutFile)) {
    Write-Warning "Missing $lutFile"
    Write-Warning "Populate data\model\{lut,weights,bias} with pretrained .mif files before trusting inference results."
}

$xsimCommand = if ($Gui) {
    "xsim tb_npu_top_sim -gui"
} else {
    "xsim tb_npu_top_sim -tclbatch run_all.tcl"
}

$commands = @(
    "call $(Quote-CmdArg $SettingsBat)",
    "cd /d $(Quote-CmdArg $SimDir)",
    "xvlog -sv -i ../rtl -f filelist.f",
    "xelab TB_NPU_Top -s tb_npu_top_sim",
    $xsimCommand
)

Write-Host "[info] Vivado root: $VivadoRoot"
Write-Host "[info] Simulation dir: $SimDir"

$cmdLine = $commands -join " && "
& cmd.exe /d /c $cmdLine
$status = $LASTEXITCODE

if ($status -ne 0) {
    exit $status
}

$resultLog = Join-Path $SimDir "tb_results.log"
if (Test-Path $resultLog) {
    Write-Host ""
    Write-Host "[info] Testbench result log:"
    Get-Content $resultLog
}
