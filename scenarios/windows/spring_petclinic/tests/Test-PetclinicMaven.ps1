# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

# No Pester/install, network, Java, Maven, original prep, or DUT required.
$ErrorActionPreference = 'Stop'
$resources = Join-Path (Split-Path $PSScriptRoot) 'spring_petclinic_resources'
$module = Import-Module "$resources\PetclinicMaven.psm1" -Force -PassThru
$exitVariable = Get-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
$hadExitCode = $null -ne $exitVariable
$exitCodeBefore = if ($hadExitCode) { $exitVariable.Value } else { $null }
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("petclinic-mocks-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
$checks = 0
function Assert($Condition, $Message) {
    if (-not $Condition) { throw $Message }
    $script:checks++
}
function MustFail([scriptblock]$Action, [string]$Pattern) {
    $caught = $null
    try { & $Action } catch { $caught = $_ }
    Assert ($null -ne $caught -and $caught.ToString() -match $Pattern) "Expected failure: $Pattern; got $caught"
}
try {
    foreach ($path in (Get-ChildItem $resources -Include *.ps1,*.psm1 -Recurse -File)) {
        $tokens = $null; $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($path.FullName, [ref]$tokens, [ref]$errors)
        Assert ($errors.Count -eq 0) "Parse failure: $path $errors"
    }
    $baseline = New-PetclinicMavenRoute -Mode originalwrapper
    Assert ($baseline.Command -eq '.\mvnw.cmd' -and $baseline.Options.Count -eq 0 -and
        $null -eq $baseline.Storage) 'Default route must not validate/install/start a daemon'
    MustFail { New-PetclinicMavenRoute -Mode faster } 'Mode'
    MustFail { Assert-PetclinicMvndHome -Home 'relative' } 'absolute'
    MustFail { Assert-PetclinicMvndHome -Home 'X:\tools&bad' } 'shell-safe'

    # Admission fixtures trust only a synthetic manifest via a module-local hash
    # stub. File hashing, corruption and unexpected-file rejection remain real.
    $sdk = Join-Path $scratch 'admission-sdk'
    $jdk = Join-Path $scratch 'admission-jdk'
    $null = New-Item -ItemType Directory -Path $sdk, $jdk
    Set-Content "$sdk\payload.txt" 'fixture, not executable'
    $inventory = @(@{ path = 'payload.txt'; sha256 = (Get-FileHash "$sdk\payload.txt").Hash })
    ConvertTo-Json -InputObject $inventory | Set-Content "$sdk\SHA256SUMS.json"
    Set-Content "$jdk\release" @('IMPLEMENTOR="Microsoft"', 'OS_ARCH="aarch64"', 'JAVA_RUNTIME_VERSION="25.0.5.0.2+1-LTS"')
    MustFail { Assert-PetclinicMvndHome $sdk $jdk } 'pinned mvnd'
    & $module {
        function script:Get-FileHash {
            param($LiteralPath, $Algorithm)
            if ($LiteralPath.EndsWith('\SHA256SUMS.json')) {
                return @{ Hash = '0D79A9F4F4656A33AC63DD2D44EAC0AD3F9B19FA0AD9F0810973D32F82B8BAAD' }
            }
            Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm SHA256
        }
    }
    if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') {
        Assert ((Assert-PetclinicMvndHome $sdk $jdk) -eq $sdk) 'Mock-manifest positive admission failed'
    } else {
        MustFail { Assert-PetclinicMvndHome $sdk $jdk } 'Windows ARM64 only'
    }
    Set-Content "$jdk\release" @('IMPLEMENTOR="Microsoft"', 'OS_ARCH="aarch64"', 'JAVA_RUNTIME_VERSION="25-wrong"')
    MustFail { Assert-PetclinicMvndHome $sdk $jdk } 'requires Microsoft ARM64 JDK'
    Set-Content "$sdk\extra.txt" 'unexpected'
    MustFail { Assert-PetclinicMvndHome $sdk $jdk } 'Unexpected or missing'
    Remove-Item "$sdk\extra.txt"
    Set-Content "$sdk\payload.txt" 'corrupted'
    MustFail { Assert-PetclinicMvndHome $sdk $jdk } 'SDK file differs'
    & $module { Remove-Item Function:\Get-FileHash }

    # Workspace admission never creates or falls back to application/tool paths.
    # Java release admission was tested above; stub it only for portable path tests.
    & $module { function script:Assert-PetclinicJavaHome { param($JavaHome) } }
    $state = Join-Path $scratch 'state'
    $project = Join-Path $scratch 'project'
    $null = New-Item -ItemType Directory -Path $state, $project, "$state\hobl_data", "$state\temp\m2-spring-petclinic"
    $workspace = Get-PetclinicWorkspace $state $project $jdk
    Assert ($workspace.Project -eq $project -and $workspace.Java -eq $jdk) 'Explicit inputs changed'
    Assert ($workspace.Data -eq "$state\hobl_data" -and $workspace.Repository -eq "$state\temp\m2-spring-petclinic") 'State/cache escaped the explicit workspace'
    MustFail { Get-PetclinicWorkspace $state '' $jdk } 'absolute'
    MustFail { Get-PetclinicWorkspace $state $project '' } 'absolute'
    MustFail { Get-PetclinicWorkspace 'relative' $project $jdk } 'absolute'
    MustFail { Get-PetclinicWorkspace "$scratch\missing" $project $jdk } 'does not exist'
    MustFail { Get-PetclinicWorkspace $state $state $jdk } 'disjoint'
    MustFail { Get-PetclinicWorkspace $state "$state\hobl_data" $jdk } 'disjoint'
    MustFail { Get-PetclinicWorkspace $state $project $project } 'disjoint'
    MustFail { Get-PetclinicWorkspace "$state\..\state" $project $jdk } 'canonical'
    $null = New-Item -ItemType Directory -Path "$scratch\empty-state"
    MustFail { Get-PetclinicWorkspace "$scratch\empty-state" $project $jdk } 'does not exist'

    # A fake executable is a PowerShell function, never a Java/Maven binary.
    # Module-local mocks cannot escape into the scenario run or another process.
    & $module {
        $script:calls = @()
        $script:stopCode = 0
        function script:Fake-Mvnd {
            $script:calls += ,@($args)
            if ($env:MVND_CLIENT -ne 'jvm' -or $env:MVND_DAEMON_STORAGE -notmatch 'private-registry') {
                throw 'Mock observed wrong daemon environment'
            }
            $global:LASTEXITCODE = $script:stopCode
        }
    }
    $route = @{
        Command = 'Fake-Mvnd'; Home = "$scratch\sdk"; Storage = "$scratch\private-registry"
        Options = @('--serial', "-Djava.home=$scratch\jdk", "-Dmvnd.daemonStorage=$scratch\private-registry")
    }
    $names = @('MVND_CLIENT', 'MVND_HOME', 'MVND_DAEMON_STORAGE')
    $original = @{}
    foreach ($name in $names) { $original[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
        foreach ($present in @($false, $true)) {
            foreach ($name in $names) {
                $value = if ($present) { "foreign-$name" } else { [Management.Automation.Language.NullString]::Value }
                [Environment]::SetEnvironmentVariable($name, $value, 'Process')
            }
            $before = @{}
            foreach ($name in $names) { $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
            foreach ($failure in @($false, $true)) {
                $action = {
                    Invoke-PetclinicMvndScope $route {
                        if ($failure) { throw 'injected workload failure' }
                    } "$scratch\stop.log"
                }
                if ($failure) { MustFail $action 'injected workload failure' } else { & $action }
                foreach ($name in $names) {
                    Assert ([Environment]::GetEnvironmentVariable($name, 'Process') -ceq $before[$name]) "Environment not restored: $name"
                }
            }
        }
        $calls = & $module { ,$script:calls }
        Assert ($calls.Count -eq 4) 'Must stop exactly once per success/failure scope'
        foreach ($call in $calls) {
            Assert (($call -join '|') -ceq (($route.Options + '--stop') -join '|')) 'Stop must use only this registry'
        }
        # A nonterminating error must become a failure under this test's Stop
        # policy, including when a caller-bound callback crosses the module.
        MustFail {
            Invoke-PetclinicMvndScope $route { Write-Error 'injected callback Write-Error' } "$scratch\stop-error.log"
        } 'injected callback Write-Error'
        & $module { $script:stopCode = 7 }
        MustFail { Invoke-PetclinicMvndScope $route {} "$scratch\stop-failed.log" } 'Private daemon stop failed'
        foreach ($name in $names) {
            Assert ([Environment]::GetEnvironmentVariable($name, 'Process') -ceq $before[$name]) "Stop failure lost environment: $name"
        }
    } finally {
        foreach ($name in $names) {
            $value = if ($null -eq $original[$name]) { [Management.Automation.Language.NullString]::Value } else { $original[$name] }
            [Environment]::SetEnvironmentVariable($name, $value, 'Process')
        }
    }

    # Exercise UUID storage allocation with only admission mocked.
    & $module { function script:Assert-PetclinicMvndHome { param($Home, $JavaHome) return $Home } }
    $a = New-PetclinicMavenRoute experimental-mvnd "$scratch\sdk" "$scratch\jdk" $scratch
    $b = New-PetclinicMavenRoute experimental-mvnd "$scratch\sdk" "$scratch\jdk" $scratch
    Assert ($a.Storage -ne $b.Storage -and (Test-Path $a.Storage) -and (Test-Path $b.Storage)) 'Registries must be fresh and disjoint'
    Assert ($a.Options[0] -eq '--serial' -and $a.Options[2] -eq "-Dmvnd.daemonStorage=$($a.Storage)") 'Serial pinned-JDK private route differs'

    # Keep workload helpers deliberately caller-local even under pwsh -File.
    # This makes an unbound AST callback fail in either invocation mode.
    & {
    # Evaluate the actual assignment in this caller scope so its nested literal
    # callback binds exactly as in the run script. AST.GetScriptBlock() alone is
    # unbound: a module invocation then cannot see script-local log/functions.
    # No source rewriting, original prep, system paths or binaries executed.
    $tokens = $null; $errors = $null
    $runAst = [Management.Automation.Language.Parser]::ParseFile("$resources\spring_petclinic_run.ps1", [ref]$tokens, [ref]$errors)
    $assignment = $runAst.Find({
        param($node)
        $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$workload'
    }, $true)
    . ([scriptblock]::Create($assignment.Extent.Text))
    $scriptDrive = Join-Path $scratch 'workload'
    $data = Join-Path $scriptDrive 'hobl_data'
    $dataRoot = $data
    $mavenRepository = Join-Path $scriptDrive 'temp\m2-spring-petclinic'
    $null = New-Item -ItemType Directory -Path $data
    $logSuffix = 'arm64'
    $logFile = Join-Path $data 'run.log'
    $timeTraceFile = Join-Path $data 'result_time.trace'
    $startTime = (Get-Date).ToString('o')
    $mavenCommand = 'Invoke-MockMaven'
    $mavenOptions = $a.Options
    function log { process { $script:logCalls++ } }
    function Write-RunPhaseMarker { param($Marker) }
    function Invoke-MockMaven {
        $phase = @($args | Where-Object { $_ -in @('clean', 'package', 'test') })[0]
        $script:phaseCalls += $phase
        $global:LASTEXITCODE = if ($phase -eq $script:failurePhase) { 17 } else { 0 }
        'Mock Maven output, not a build'
    }
    & $module {
        $script:stopCode = 0
        # A sentinel makes this test independent of any caller-global "log".
        function script:log { throw 'unbound callback escaped caller log scope' }
    }
    # Negative control: the original unbound fixture must fail before any fake
    # Maven phase. This is not how the resource's literal assignment is bound.
    $script:phaseCalls = @()
    $unboundWorkload = $assignment.Right.Expression.ScriptBlock.GetScriptBlock()
    MustFail {
        Invoke-PetclinicMvndScope $route $unboundWorkload "$data\unbound-stop.log"
    } 'unbound callback escaped caller log scope'
    Assert ($script:phaseCalls.Count -eq 0) 'Unbound negative control reached a Maven phase'
    foreach ($case in @('none', 'clean', 'package', 'test')) {
        Get-ChildItem $data -File | Remove-Item
        $script:phaseCalls = @()
        $script:logCalls = 0
        $script:failurePhase = $case
        $beforeStops = (& $module { ,$script:calls }).Count
        $action = { Invoke-PetclinicMvndScope $route $workload "$data\stop.log" }
        if ($case -eq 'none') { & $action } else { MustFail $action 'failed' }
        Assert (((& $module { ,$script:calls }).Count) -eq ($beforeStops + 1)) 'Actual workload must stop even after phase failure'
        $expectedPhases = switch ($case) {
            'clean' { 'clean' }
            'package' { 'clean|package' }
            default { 'clean|package|test' }
        }
        Assert (($script:phaseCalls -join '|') -eq $expectedPhases) 'Work continued after a failed phase'
        Assert ($script:logCalls -gt 0) 'Caller-local log was not resolved'
        Assert ((Test-Path "$data\spring_petclinic_results.csv") -eq ($case -eq 'none')) 'Failed phase emitted success metrics'
    }
    # A stop failure invalidates the run even if workload metrics already exist.
    $script:failurePhase = 'none'
    & $module { $script:stopCode = 7 }
    MustFail { Invoke-PetclinicMvndScope $route $workload "$data\stop-failed.log" } 'Private daemon stop failed'
    }

    $run = Get-Content "$resources\spring_petclinic_run.ps1" -Raw
    Assert (([regex]::Matches($run, 'Measure-Command\s*\{')).Count -eq 2) 'Only package/test may be timed'
    Assert ($run.Contains('@mavenOptions -o "-Dmaven.repo.local=$mavenRepository" "-DskipTests" package')) 'Package goal or skip semantics changed'
    Assert ($run.Contains('@mavenOptions -o "-Dmaven.repo.local=$mavenRepository" test')) 'Full test goal changed'
    Assert ($run.Contains('$mavenRepository = "$scriptDrive\temp\m2-spring-petclinic"')) 'Default Maven cache changed'
    Assert ($run.Contains('$projectRoot = "$scriptDrive\spring-petclinic"')) 'Default checkout changed'
    Assert ($run.Contains('if ($explicitWorkspace -or $mavenMode -eq ''experimental-mvnd'')')) 'Both explicit arms must source-check before Maven'
    Assert ($run.Contains('$scenarioRuntime = [math]::Round($buildTime + $testTime, 2)')) 'CSV timing definition changed'
    Write-Output "PASS: $checks source/route/scoped-stop/restoration assertions; NO Java/Maven/network/performance execution."
} finally {
    try {
        Remove-Module $module -Force
        # Only the unique mock allocation created by this test is removed.
        Remove-Item -LiteralPath $scratch -Recurse -Force
    } finally {
        # Fake native commands must not contaminate an in-process caller's exit
        # status. The caller should still use try/catch and $? for a .ps1 call.
        if ($hadExitCode) {
            Set-Variable LASTEXITCODE -Scope Global -Value $exitCodeBefore
        } else {
            Remove-Variable LASTEXITCODE -Scope Global -ErrorAction Ignore
        }
    }
}
