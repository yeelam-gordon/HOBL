# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

param(
    [string]$logFile = "",
    [string]$startTime = (Get-Date).ToString("o"),
    [string]$sharedBuildJobs = "auto",
    [switch]$enableClServerMode = $true
)

$scriptDrive = Split-Path -Qualifier $PSScriptRoot

if (-not (Test-Path "$scriptDrive\hobl_data")) {
    Write-Host " ERROR - Required directory not found: $scriptDrive\hobl_data" -ForegroundColor Red
    Exit 1
}
if (-not (Test-Path "$scriptDrive\hobl_bin")) {
    Write-Host " ERROR - Required directory not found: $scriptDrive\hobl_bin" -ForegroundColor Red
    Exit 1
}

if (-not $logFile) { $logFile = "$scriptDrive\hobl_data\opencv_build_run.log" }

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
        [HoblRunPhaseProvider]::Log.Phase($Marker, "opencv_build")
    } catch {
    }
}

# Determine processor architecture for log file naming
$osInfo = Get-CimInstance Win32_OperatingSystem
$arch = $osInfo.OSArchitecture
$processorArch = $env:PROCESSOR_ARCHITECTURE

if ($arch -eq "64-bit" -and $processorArch -eq "AMD64") {
    $logSuffix = "x64"
} elseif ($arch -match "ARM" -or $processorArch -match "ARM") {
    $logSuffix = "ARM64"
} else {
    Write-Host " ERROR - Unsupported architecture: $arch (Processor: $processorArch)" -ForegroundColor Red
    Exit 1
}

# Update log file name to include architecture
$logFile = $logFile -replace "\.log$", "_$($logSuffix.ToLower()).log"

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

function check {
    param($code)
    if ($code -ne 0) {
        $code = 1
        " ERROR - Last command failed." | log
        Exit $code
    }
}

function checkCmd {
    param($code)
    if ($code -ne "True") {
        " ERROR - Last command failed." | log
        Exit 1
    }
}

function Resolve-OpenCVSharedBuildJobs {
    param([string]$SharedBuildJobs = "auto")

    if ($SharedBuildJobs.Trim().ToLowerInvariant() -eq 'auto') {
        $count = [Environment]::ProcessorCount
        if ($count -lt 1) {
            throw ' ERROR - CPU capacity is unavailable; supply an explicit shared build budget.'
        }
        return $count
    }
    $count = 0
    if (-not [int]::TryParse($SharedBuildJobs, [ref]$count) -or $count -lt 0) {
        throw ' ERROR - sharedBuildJobs must be auto or an integer from 0 to 2147483647.'
    }
    return $count
}

function Get-OpenCVBuildArguments {
    param(
        [ValidateRange(0, 2147483647)][int]$SharedBuildJobs,
        [switch]$Install,
        [switch]$EnableClServerMode
    )

    $arguments = if ($Install) {
        @('--build', '.', '--target', 'INSTALL', '--config', 'Release')
    } else {
        @('--build', '.', '--config', 'Release')
    }
    if ($SharedBuildJobs -gt 0) {
        $arguments += @(
            '--parallel', "$SharedBuildJobs", '--',
            '/p:MultiProcCL=true', "/p:MultiProcMaxCount=$SharedBuildJobs",
            '/p:EnforceProcessCountAcrossBuilds=true', '/nr:false'
        )
        if ($EnableClServerMode) { $arguments += '/p:EnableClServerMode=true' }
    }
    return $arguments
}

function Assert-OpenCVClServerSupport {
    param([Parameter(Mandatory)][string]$BuildDirectory)

    $cache = Get-Content -LiteralPath (Join-Path $BuildDirectory 'CMakeCache.txt') -Raw -ErrorAction Stop
    if ($cache -notmatch '(?m)^CMAKE_GENERATOR:INTERNAL=Visual Studio [^\r\n]+\r?$') {
        throw ' ERROR - CL server mode requires a configured Visual Studio build.'
    }
    $records = @(Get-ChildItem -LiteralPath (Join-Path $BuildDirectory 'CMakeFiles') -Directory -ErrorAction Stop |
        ForEach-Object { Join-Path $_.FullName 'VCTargetsPath.txt' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    if ($records.Count -ne 1) {
        throw ' ERROR - Cannot uniquely identify the configured VC targets for CL server mode.'
    }
    $targetsPath = (Get-Content -LiteralPath $records[0] -Raw -ErrorAction Stop).Trim()
    if ($env:VCTargetsPath -and
        [IO.Path]::GetFullPath($env:VCTargetsPath).TrimEnd('\') -ne
        [IO.Path]::GetFullPath($targetsPath).TrimEnd('\')) {
        throw ' ERROR - VCTargetsPath overrides the configured VC targets; CL server capability is unverified.'
    }
    $commonTargets = Join-Path $targetsPath 'Microsoft.CppCommon.targets'
    $taskAssembly = Join-Path $targetsPath 'Microsoft.Build.CppTasks.Common.dll'
    if (-not (Test-Path -LiteralPath $commonTargets -PathType Leaf) -or
        -not (Test-Path -LiteralPath $taskAssembly -PathType Leaf)) {
        throw ' ERROR - Configured VC targets or C++ task assembly are missing for CL server mode.'
    }
    [xml]$targets = Get-Content -LiteralPath $commonTargets -Raw -ErrorAction Stop
    $clTask = $targets.SelectSingleNode('//*[local-name()="CL" and @EnableClServerMode="$(EnableClServerMode)"]')
    $metadata = $targets.SelectSingleNode('//*[local-name()="ClCompile" and contains(@Condition, "$(EnableClServerMode)") ]/*[local-name()="EnableClServerMode" and text()="true"]')
    if (-not $clTask -or -not $metadata) {
        throw ' ERROR - Configured VC targets do not expose the required CL-server task and compilation wiring.'
    }
}

$resolvedSharedBuildJobs = Resolve-OpenCVSharedBuildJobs -SharedBuildJobs $sharedBuildJobs
$buildArguments = @(Get-OpenCVBuildArguments -SharedBuildJobs $resolvedSharedBuildJobs -EnableClServerMode:$enableClServerMode)
$installArguments = @(Get-OpenCVBuildArguments -SharedBuildJobs $resolvedSharedBuildJobs -Install -EnableClServerMode:$enableClServerMode)

Set-Content -Path $logFile -encoding utf8 "-- opencv_build_run started ($logSuffix version)"
Write-RunPhaseMarker "phase.run_prep.start"

$Env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

# Verify required commands are findable on PATH after refresh.
# Fail fast with a clear diagnostic instead of a chain of "term not recognized" errors.
foreach ($cmd in @('cmake')) {
    $resolved = Get-Command $cmd -ErrorAction SilentlyContinue
    if (-not $resolved) {
        " ERROR - Required command '$cmd' not found on PATH after refresh." | log
        " ERROR - Prep may not have completed, or the RPC service has a stale PATH." | log
        " ERROR - PATH: $env:Path" | log
        Exit 1
    }
    "Found ${cmd}: $($resolved.Source)" | log
}

$time = Get-Date -Format "HH:mm:ss"
"$time - Clean build files" | log

if (-not (Test-Path "$scriptDrive\opencv\build_msvc")) {
    " ERROR - build_msvc directory does not exist. Prep script must be run first." | log
    Exit 1
}

Set-Location "$scriptDrive\opencv\build_msvc"
if ($enableClServerMode -and $resolvedSharedBuildJobs -gt 0) {
    Assert-OpenCVClServerSupport -BuildDirectory $PWD.Path
    "CL server mode enabled; configured VC target wiring verified." | log
} elseif ($resolvedSharedBuildJobs -eq 0) {
    "Reference build selected; shared scheduling and CL server are not applied." | log
}
# Redirect cmake output to per-phase logs preserved in hobl_data. Without
# redirection, stdout goes only to the RPC buffer (lost on timeout); inside
# Measure-Command, stdout is silently discarded entirely.
$logDir = Split-Path $logFile -Parent
$cleanLog = "$logDir\opencv_build_clean.log"
$buildLog = "$logDir\opencv_build_build.log"
$installLog = "$logDir\opencv_build_install.log"
"Clean output: $cleanLog" | log
cmake --build . --target clean --config Release *> $cleanLog
check($lastexitcode)

$time = Get-Date -Format "HH:mm:ss"
"$time - Build OpenCV Project" | log
"Build output: $buildLog" | log
if ($resolvedSharedBuildJobs -gt 0) {
    "Shared MSBuild project/compiler budget: $resolvedSharedBuildJobs processes (requested: $sharedBuildJobs; not a thread cap)" | log
}
Write-RunPhaseMarker "phase.run_prep.end"
Write-RunPhaseMarker "phase.run_build.start"

$buildDuration = Measure-Command {
    cmake @buildArguments *> $buildLog
}
if ($lastexitcode -ne 0) {
    " ERROR - cmake build failed. See $buildLog for details." | log
    Exit 1
}

$buildTime = [math]::Round($buildDuration.TotalSeconds, 2)
$scenarioRuntime = $buildTime
Write-RunPhaseMarker "phase.run_build.end"
Write-RunPhaseMarker "phase.run_results.start"

$time = Get-Date -Format "HH:mm:ss"
"$time - OpenCV build completed in ${buildTime}s" | log

$time = Get-Date -Format "HH:mm:ss"
"$time - Build OpenCV Install Project" | log
"Install output: $installLog" | log
cmake @installArguments *> $installLog
if ($lastexitcode -ne 0) {
    " ERROR - cmake INSTALL failed. See $installLog for details." | log
    Exit 1
}

$time = Get-Date -Format "HH:mm:ss"
"$time - OpenCV completed building" | log


$time = Get-Date -Format "HH:mm:ss"
"$time - Confirm build by running opencv_version.exe" | log
./install/x64/vc17/bin/opencv_version.exe
check($lastexitcode)

# Print metrics summary
"" | log
"========================================" | log
"OpenCV Build Metrics Summary" | log
"========================================" | log
"Build Time:       ${buildTime}s" | log
"Architecture:     $logSuffix" | log
"Scenario Runtime: ${scenarioRuntime}s" | log
"========================================" | log

# Write metrics CSV file (key,value format - HOBL convention)
$outputDir = Split-Path $logFile -Parent
$resultsFile = Join-Path $outputDir "opencv_build_results.csv"
$traceFile = Join-Path $outputDir "opencv_build_results.trace"

$metricsContent = @(
    "scenario_runtime,$scenarioRuntime"
    "build_time,$buildTime"
    "architecture,$logSuffix"
)
$metricsContent | Set-Content $resultsFile -Encoding UTF8
"Metrics saved to: $resultsFile" | log

 # create .trace header if not exists
if (-not (Test-Path $traceFile)) {
    "Creating trace file with header: $traceFile" | log
    Set-Content -Path $traceFile -Value "Timestamp,opencv_build_time" -Encoding UTF8
}

$elapsedTime = ((Get-Date) - [DateTime]$startTime).TotalSeconds
$traceContent = @"
$elapsedTime,$buildTime
"@

"Appending build time to trace file: $traceFile" | log  
Add-Content -Path $traceFile -Value $traceContent -Encoding UTF8


"-- opencv_build_run completed ($logSuffix version)" | log
Write-RunPhaseMarker "phase.run_results.end"

Exit 0
