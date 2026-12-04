# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

param(
    [string]$logFile = "",
    [string]$startTime = (Get-Date).ToString("o"),
    [ValidateSet('originalwrapper', 'experimental-mvnd')][string]$mavenMode = 'originalwrapper',
    [string]$mvndHome = "",
    [string]$workspaceRoot = "",
    [string]$projectRoot = "",
    [string]$javaHome = ""
)

$scriptDrive = Split-Path -Qualifier $PSScriptRoot
Import-Module "$PSScriptRoot\PetclinicMaven.psm1" -Force
$explicitWorkspace = [bool]($workspaceRoot -or $projectRoot -or $javaHome)
if ($explicitWorkspace) {
    $workspace = Get-PetclinicWorkspace -WorkspaceRoot $workspaceRoot -ProjectRoot $projectRoot -JavaHome $javaHome
    $workspaceRoot = $workspace.Root
    $projectRoot = $workspace.Project
    $javaHome = $workspace.Java
    $dataRoot = $workspace.Data
    $mavenRepository = $workspace.Repository
    if ($logFile -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($logFile)) -ine $dataRoot) {
        throw " ERROR - Explicit-workspace logFile must be directly under its hobl_data directory."
    }
} else {
    $workspaceRoot = $scriptDrive
    $projectRoot = "$scriptDrive\spring-petclinic"
    $dataRoot = "$scriptDrive\hobl_data"
    $mavenRepository = "$scriptDrive\temp\m2-spring-petclinic"
}

if (-not (Test-Path $dataRoot)) {
    Write-Host " ERROR - Required directory not found: $dataRoot" -ForegroundColor Red
    Exit 1
}
if (-not $explicitWorkspace -and -not (Test-Path "$scriptDrive\hobl_bin")) {
    Write-Host " ERROR - Required directory not found: $scriptDrive\hobl_bin" -ForegroundColor Red
    Exit 1
}

$timeTraceFile = "$dataRoot\result_time.trace"

if (-not $logFile) { $logFile = "$dataRoot\spring_petclinic_run.log" }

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
        [HoblRunPhaseProvider]::Log.Phase($Marker, "spring_petclinic")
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
        " ERROR - Last command failed." | log
        Exit 1
    }
}

Set-Content -Path $logFile -encoding utf8 "-- spring_petclinic_run started ($logSuffix version)"
Write-RunPhaseMarker "phase.run_prep.start"

$Env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

# Find the Microsoft JDK 25 installation dynamically
$microsoftJdkBase = "${env:ProgramFiles}\Microsoft"
if (-not $explicitWorkspace -and (Test-Path $microsoftJdkBase)) {
    # Look for any jdk-25.* directory
    $jdkDirs = Get-ChildItem -Path $microsoftJdkBase -Directory -Filter "jdk-25.*" | Sort-Object Name -Descending
    if ($jdkDirs.Count -gt 0) {
        $javaHome = $jdkDirs[0].FullName
        "Found Java 25 installation at: $javaHome" | log
    }
}

if ($javaHome -and (Test-Path $javaHome)) {
    $Env:JAVA_HOME = $javaHome
    # Refresh PATH to include new Java
    $Env:Path = "$Env:JAVA_HOME\bin;" + $Env:Path
    "Set JAVA_HOME to: $javaHome" | log
} else {
    " ERROR - Could not find Java 25 installation in $microsoftJdkBase" | log
    Exit 1
}

Set-Location -LiteralPath $projectRoot -ErrorAction Stop

if ($explicitWorkspace -or $mavenMode -eq 'experimental-mvnd') {
    $sourceHead = git rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $sourceHead -ne '6feeae0f13e0e258eedc99832416b42bb13779b1') {
        throw " ERROR - Experimental/explicit-workspace mode requires the pinned Petclinic checkout."
    }
    $sourceChanges = git status --porcelain
    if ($LASTEXITCODE -ne 0 -or $sourceChanges) {
        throw " ERROR - Experimental/explicit-workspace mode requires an unchanged Petclinic checkout."
    }
}
$route = New-PetclinicMavenRoute -Mode $mavenMode -Home $mvndHome -JavaHome $javaHome -StorageParent $dataRoot
$mavenCommand = $route.Command
$mavenOptions = $route.Options
"Maven mode: $mavenMode; daemon storage: $($route.Storage)" | log

# Preserve the same three commands and Measure-Command boundaries in both modes.
$workload = {
# ============================================================================
# Clean phase (not timed)
# ============================================================================
# Redirect Maven output to a per-phase log under hobl_data so it is preserved
# in the results share. Without redirection, stdout goes only to the RPC
# buffer and is lost on RPC timeout. Build/test phases below are wrapped in
# Measure-Command which DISCARDS stdout entirely, so file redirection is the
# only way to capture their output.
"-- spring_petclinic clean started" | log
$mavenCleanLog = "$dataRoot\spring_petclinic_maven_clean_$($logSuffix.ToLower()).log"
"-- Maven clean output: $mavenCleanLog" | log
& $mavenCommand @mavenOptions "-Dmaven.repo.local=$mavenRepository" clean *> $mavenCleanLog
if ($LASTEXITCODE -ne 0) { throw " ERROR - Maven clean failed. See $mavenCleanLog" }
"-- spring_petclinic clean completed" | log

# ============================================================================
# Build phase (timed)
# ============================================================================
"-- spring_petclinic build started" | log
Write-RunPhaseMarker "phase.run_prep.end"
Write-RunPhaseMarker "phase.run_build.start"

$mavenBuildLog = "$dataRoot\spring_petclinic_maven_build_$($logSuffix.ToLower()).log"
"-- Maven build output: $mavenBuildLog" | log

$buildDuration = Measure-Command {
    & $mavenCommand @mavenOptions -o "-Dmaven.repo.local=$mavenRepository" "-DskipTests" package *> $mavenBuildLog
}
if ($LASTEXITCODE -ne 0) {
    " ERROR - Offline build failed. See $mavenBuildLog for Maven output. Ensure prep completed online and populated $mavenRepository" | log
    throw " ERROR - Offline build failed."
}

$buildTime = [math]::Round($buildDuration.TotalSeconds, 2)
"-- spring_petclinic build completed in ${buildTime}s" | log
Write-RunPhaseMarker "phase.run_build.end"
Write-RunPhaseMarker "phase.run_test.start"

# ============================================================================
# Test phase (timed)
# ============================================================================
"-- spring_petclinic test started" | log

$mavenTestLog = "$dataRoot\spring_petclinic_maven_test_$($logSuffix.ToLower()).log"
"-- Maven test output: $mavenTestLog" | log

$testDuration = Measure-Command {
    & $mavenCommand @mavenOptions -o "-Dmaven.repo.local=$mavenRepository" test *> $mavenTestLog
}
if ($LASTEXITCODE -ne 0) {
    " ERROR - Offline test failed. See $mavenTestLog for Maven output. Ensure prep completed online and populated $mavenRepository" | log
    throw " ERROR - Offline test failed."
}
Write-RunPhaseMarker "phase.run_test.end"
Write-RunPhaseMarker "phase.run_results.start"

$testTime = [math]::Round($testDuration.TotalSeconds, 2)
"-- spring_petclinic test completed in ${testTime}s" | log

# ============================================================================
# Calculate scenario_runtime and save metrics
# ============================================================================
$scenarioRuntime = [math]::Round($buildTime + $testTime, 2)

"" | log
"========================================" | log
"Spring Pet Clinic Metrics Summary" | log
"========================================" | log
"Build Time:       ${buildTime}s" | log
"Test Time:        ${testTime}s" | log
"Architecture:     $logSuffix" | log
"Scenario Runtime: ${scenarioRuntime}s" | log
"========================================" | log

# Write metrics CSV file (key,value format - HOBL convention)
$outputDir = Split-Path $logFile -Parent
$resultsFile = Join-Path $outputDir "spring_petclinic_results.csv"
$metricsContent = @(
    "scenario_runtime,$scenarioRuntime"
    "build_time,$buildTime"
    "test_time,$testTime"
    "architecture,$logSuffix"
)
$metricsContent | Set-Content $resultsFile -Encoding UTF8
"Metrics saved to: $resultsFile" | log

"-- spring_petclinic_run completed ($logSuffix version)" | log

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
}

try {
    if ($mavenMode -eq 'experimental-mvnd') {
        Invoke-PetclinicMvndScope -Route $route -Workload $workload -StopLog "$dataRoot\spring_petclinic_mvnd_stop.log"
    } else {
        & $workload
    }
} catch {
    " ERROR - $($_.Exception.Message)" | log
    Exit 1
}
Exit 0