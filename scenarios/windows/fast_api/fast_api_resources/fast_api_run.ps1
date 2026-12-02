# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

param(
    [string]$logFile = "",
    [string]$startTime = (Get-Date).ToString("o"),
    [string]$Workers = "0"
)
# Require PowerShell > 7
$required = [version]"7.0"
if (-not $PSVersionTable.PSVersion) {
    Write-Host "Cannot determine PowerShell version; aborting." -ForegroundColor Red
    Exit 1
}
if ([version]$PSVersionTable.PSVersion -le $required) {
    Write-Host "This script requires PowerShell greater than $required. Current: $($PSVersionTable.PSVersion)" -ForegroundColor Yellow
    Write-Host "Please install PowerShell 7 or later from https://aka.ms/powershell" -ForegroundColor Yellow
    Exit 1
}

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# 9F0F6E2E-8D06-4D2F-B8F5-6F1F2D5A1C01 is a custom provider we use to emit phase markers from the scenario script (optional, may not be present)
if (-not ('HoblRunPhaseProvider' -as [type])) {
    Add-Type -TypeDefinition @"
using System.Diagnostics.Tracing;

[EventSource(Name = "HOBL-Scenario-Phases", Guid = "9f0f6e2e-8d06-4d2f-b8f5-6f1f2d5a1c01")]
public sealed class HoblRunPhaseProvider : EventSource
{
    public static readonly HoblRunPhaseProvider Log = new HoblRunPhaseProvider();

    [Event(1, Level = EventLevel.Informational)]
    public void Phase(string marker, string scenario)
    {
        WriteEvent(1, marker, scenario);
    }
}
"@
}

function Write-RunPhaseMarker {
    param([string]$Marker)

    try {
        [HoblRunPhaseProvider]::Log.Phase($Marker, "fast_api")
    } catch {
    }
}

$scriptDrive = Split-Path -Qualifier $PSScriptRoot

if (-not (Test-Path "$scriptDrive\hobl_data")) {
    Write-Host " ERROR - Required directory not found: $scriptDrive\hobl_data" -ForegroundColor Red
    Exit 1
}
if (-not (Test-Path "$scriptDrive\hobl_bin")) {
    Write-Host " ERROR - Required directory not found: $scriptDrive\hobl_bin" -ForegroundColor Red
    Exit 1
}

$timeTraceFile = "$scriptDrive\hobl_data\result_time.trace"

# Determine processor architecture and set appropriate Python version
$osInfo = Get-CimInstance Win32_OperatingSystem
$arch = $osInfo.OSArchitecture
$processorArch = $env:PROCESSOR_ARCHITECTURE

if ($arch -eq "64-bit" -and $processorArch -eq "AMD64") {
    $pythonVersion = "3.12.10"
    $logSuffix = "x64"
} elseif ($arch -match "ARM" -or $processorArch -match "ARM") {
    $pythonVersion = "3.12.10-arm"
    $logSuffix = "ARM64"
} else {
    Write-Host " ERROR - Unsupported architecture: $arch (Processor: $processorArch)" -ForegroundColor Red
    Exit 1
}

Write-Host "Detected architecture: $arch (Processor: $processorArch)" -ForegroundColor Green
Write-Host "Using Python version: $pythonVersion for $logSuffix" -ForegroundColor Green

$LOG_DIR = "$scriptDrive\hobl_data"
$METRICS_FILE = "$LOG_DIR\fast_api_results.csv"

Write-RunPhaseMarker "phase.run_prep.start"

# Create log directory if it doesn't exist
if (-not (Test-Path $LOG_DIR)) {
    New-Item -ItemType Directory -Path $LOG_DIR -Force | Out-Null
}

if (-not $logFile) { $logFile = "$LOG_DIR\fast_api_run.log" }
function log {
    [CmdletBinding()] Param([Parameter(ValueFromPipeline)] $msg)
    process {
        if ($msg -Match " ERROR - ") {
            Write-Host $msg -ForegroundColor Red
        } else {
            Write-Host $msg
        }
        Add-Content -Path $logFile -encoding utf8 "$msg"
    }
}
Set-Content -Path $logFile -encoding utf8 "-- fast_api run started"

try {
    Set-Location -LiteralPath "$scriptDrive\fastapi" -ErrorAction Stop
    $stateDir = "$scriptDrive\hobl_bin\fast_api_state"
    $env:UV_CACHE_DIR = Join-Path $stateDir "uv-cache"
    $env:TEMP = Join-Path $stateDir "temp"
    $env:TMP = $env:TMPDIR = $env:TEMP
    New-Item -ItemType Directory -Force -Path $env:UV_CACHE_DIR, $env:TEMP -ErrorAction Stop | Out-Null
} catch {
    " ERROR - Could not set up FastAPI working paths: $($_.Exception.Message)" | log
    Exit 1
}
"uv cache: $env:UV_CACHE_DIR; temporary files: $env:TEMP" | log

$venvPython = "$scriptDrive\hobl_bin\fast_api_resources\.venv\Scripts\python.exe"
$basePython = Join-Path $stateDir "pyenv\pyenv-win\versions\$pythonVersion\python.exe"
if (-not (Test-Path -LiteralPath $venvPython -PathType Leaf) -or
    -not (Test-Path -LiteralPath $basePython -PathType Leaf)) {
    " ERROR - FastAPI Python missing. Expected venv: $venvPython; base: $basePython" | log
    " ERROR - Prep state is corrupt. Re-prep required:" | log
    " ERROR -   delete $scriptDrive\hobl_bin\prep_status\fast_api<version> on the DUT and re-run." | log
    Exit 1
}
"Using venv python: $venvPython" | log

$venvUv = Join-Path (Split-Path -Parent $venvPython) "uv.exe"
if (-not (Test-Path -LiteralPath $venvUv -PathType Leaf)) {
    " ERROR - uv missing at $venvUv. Re-run FastAPI prep." | log
    Exit 1
}
"Using uv: $venvUv" | log

"Validating venv base and required packages..." | log
$validatePython = @'
import os
import sys
print('Base Python:', sys._base_executable, flush=True)
if os.path.normcase(sys._base_executable) != os.path.normcase(sys.argv[1]):
    sys.exit('Unexpected base Python')
import coverage
import pytest
print('coverage', coverage.__version__, '| pytest', pytest.__version__)
'@
& $venvPython -c $validatePython $basePython 2>&1 | log
if ($LASTEXITCODE -ne 0) {
    " ERROR - venv has an unexpected base Python or missing/broken packages (coverage, pytest expected)." | log
    " ERROR - Possible causes: stale prep, disk cleanup, Defender quarantine, or external tampering." | log
    " ERROR - Re-prep required: delete $scriptDrive\hobl_bin\prep_status\fast_api<version> on the DUT and re-run." | log
    Exit 1
}

# uv does not read PIP_INDEX_URL; pass the approved index explicitly for build isolation.
$env:PIP_INDEX_URL = "https://packagefeedproxy.microsoft.io/pypi/simple"
foreach ($name in 'UV_INDEX', 'UV_EXTRA_INDEX_URL', 'UV_INDEX_URL', 'UV_FIND_LINKS') {
    [Environment]::SetEnvironmentVariable($name, $null, 'Process')
}
"Using package index: $env:PIP_INDEX_URL" | log

"Building FastAPI..." | log
Write-RunPhaseMarker "phase.run_prep.end"
Write-RunPhaseMarker "phase.run_build.start"
# Redirect output to a per-phase log so it is preserved in the results share.
# Measure-Command discards pipeline output, and the RPC buffer is lost on timeout,
# so file redirection is the only way to capture build/test output.
$buildLog = "$LOG_DIR\fast_api_build.log"
"Build output: $buildLog" | log
$buildTime = (Measure-Command {
    & $venvUv build --python $venvPython --no-python-downloads --no-config --default-index $env:PIP_INDEX_URL --system-certs *> $buildLog
}).TotalSeconds
$buildExitCode = $LASTEXITCODE
Write-RunPhaseMarker "phase.run_build.end"
if ($buildExitCode -ne 0) {
    " ERROR - Build failed. See $buildLog for details." | log
    Exit 1
}
$buildTime = [math]::Round($buildTime, 2)
"Build completed in ${buildTime}s" | log

"Setting environment variables..." | log
$env:PYTHONPATH = "./docs_src"
$env:PYTHONIOENCODING = "utf-8"

"Running tests with coverage..." | log
Write-RunPhaseMarker "phase.run_test.start"
$testLog = "$LOG_DIR\fast_api_test.log"
"Test output: $testLog" | log
# pytest-cov needs --dist no to record per-test contexts when there are no workers.
$distribution = if ($Workers -match '^0+$') { "no" } else { "loadgroup" }
$testTime = (Measure-Command {
    & $venvPython -m pytest -n $Workers --dist $distribution --cov --cov-context=test --cov-report=term tests "scripts\tests" *> $testLog
}).TotalSeconds
$testExitCode = $LASTEXITCODE
Write-RunPhaseMarker "phase.run_test.end"
Write-RunPhaseMarker "phase.run_results.start"
$testTime = [math]::Round($testTime, 2)

if ($testExitCode -eq 0) {
    "FastAPI tests completed successfully!" | log
} else {
    " ERROR - Tests failed with exit code: $testExitCode" | log
}
"Tests completed in ${testTime}s" | log

# ============================================================================
# Calculate scenario_runtime and save metrics
# ============================================================================
$scenarioRuntime = [math]::Round($buildTime + $testTime, 2)

"" | log
"========================================" | log
"Fast API Metrics Summary" | log
"========================================" | log
"Build Time:  ${buildTime}s" | log
"Test Time:   ${testTime}s" | log
"scenario_runtime (total): ${scenarioRuntime}s" | log
"========================================" | log

# Write metrics CSV file (key,value format)
$metricsContent = @"
scenario_runtime,$scenarioRuntime
build_time,$buildTime
test_time,$testTime
"@

Set-Content -Path $METRICS_FILE -Value $metricsContent -NoNewline
"Metrics saved to: $METRICS_FILE" | log

$elapsedTime = ((Get-Date) - [DateTime]$startTime).TotalSeconds
# Append to .trace files for timeline correlation (key,value format)
if (-not (Test-Path $timeTraceFile)) {
    "Creating trace file with header: $timeTraceFile" | log
    Set-Content -Path $timeTraceFile -Value "Timestamp,build_time, test_time, total_time" -Encoding UTF8
}

$traceContent = @"
$elapsedTime,$buildTime,$testTime,$scenarioRuntime
"@
"Appending time info to trace file: $timeTraceFile" | log  
Add-Content -Path $timeTraceFile -Value $traceContent -Encoding UTF8

Write-RunPhaseMarker "phase.run_results.end"

Exit $testExitCode