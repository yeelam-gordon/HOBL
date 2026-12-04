# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

# Source-only opt-in: the operator supplies the SDK. No install or download here.
function Assert-PetclinicMvndHome {
    param([string]$Home, [string]$JavaHome)
    if (-not [IO.Path]::IsPathFullyQualified($Home) -or
        $Home -notmatch '^[A-Za-z]:\\[A-Za-z0-9 _./\\-]+$') {
        throw " ERROR - mvndHome must be an absolute, shell-safe local path."
    }
    $Home = (Get-Item -LiteralPath $Home -ErrorAction Stop).FullName
    $manifest = Join-Path $Home 'SHA256SUMS.json'
    # Published supplemented SDK inventory, not an operator-generated trust file.
    if ((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash -ne
        '0D79A9F4F4656A33AC63DD2D44EAC0AD3F9B19FA0AD9F0810973D32F82B8BAAD') {
        throw " ERROR - Expected the pinned mvnd 1.0.3 / Maven 3.9.11 ARM64 supplement inventory."
    }
    $expected = @('SHA256SUMS.json')
    foreach ($row in (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json)) {
        if ($row.path -notmatch '^[A-Za-z0-9_./-]+$' -or $row.path -match '(^|/)\.\.(/|$)') {
            throw " ERROR - Invalid SDK inventory member."
        }
        $path = Join-Path $Home $row.path
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $row.sha256) {
            throw " ERROR - SDK file differs from the pinned inventory: $($row.path)"
        }
        $expected += $row.path
    }
    $actual = @(Get-ChildItem -LiteralPath $Home -Recurse -File -Force |
        ForEach-Object { [IO.Path]::GetRelativePath($Home, $_.FullName).Replace('\', '/') })
    if (Compare-Object ($expected | Sort-Object) ($actual | Sort-Object)) {
        throw " ERROR - Unexpected or missing SDK files."
    }
    # Reject redirected SDK ancestry and members; never mutate a shared toolchain.
    for ($item = Get-Item -LiteralPath $Home; $null -ne $item; $item = $item.Parent) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw " ERROR - Linked SDK ancestry is unsupported."
        }
    }
    if (Get-ChildItem -LiteralPath $Home -Recurse -Force |
        Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
        throw " ERROR - Linked SDK members are unsupported."
    }
    $release = Get-Content -LiteralPath (Join-Path $JavaHome 'release') -Raw
    foreach ($line in @('IMPLEMENTOR="Microsoft"', 'OS_ARCH="aarch64"',
        'JAVA_RUNTIME_VERSION="25.0.5.0.2+1-LTS"')) {
        if (($release -split '\r?\n') -cnotcontains $line) {
            throw " ERROR - Experimental mode requires Microsoft ARM64 JDK 25.0.5.0.2+1-LTS."
        }
    }
    if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64') {
        throw " ERROR - Experimental mode is Windows ARM64 only."
    }
    return $Home
}

function New-PetclinicMavenRoute {
    param(
        [ValidateSet('originalwrapper', 'experimental-mvnd')][string]$Mode,
        [string]$Home, [string]$JavaHome, [string]$StorageParent
    )
    if ($Mode -eq 'originalwrapper') {
        return @{ Command = '.\mvnw.cmd'; Options = @(); Storage = $null }
    }
    $Home = Assert-PetclinicMvndHome $Home $JavaHome
    # One fresh registry per run script (one clean/package/test loop).
    $storage = Join-Path $StorageParent ("petclinic-mvnd-" + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $storage -ErrorAction Stop
    return @{
        Command = Join-Path $Home 'bin\mvnd.cmd'
        Options = @('--serial', "-Djava.home=$JavaHome", "-Dmvnd.daemonStorage=$storage")
        Storage = $storage
        Home = $Home
    }
}

function Invoke-PetclinicMvndScope {
    param($Route, [scriptblock]$Workload, [string]$StopLog)
    $names = @('MVND_CLIENT', 'MVND_HOME', 'MVND_DAEMON_STORAGE')
    $before = @{}
    foreach ($name in $names) { $before[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
        $env:MVND_CLIENT = 'jvm'
        $env:MVND_HOME = $Route.Home
        $env:MVND_DAEMON_STORAGE = $Route.Storage
        & $Workload
    } finally {
        try {
            # Normal mvnd stop, scoped to this fresh registry. Never kill by name/tree.
            $options = $Route.Options
            & $Route.Command @options --stop *> $StopLog
            if ($LASTEXITCODE -ne 0) {
                throw " ERROR - Private daemon stop failed; inspect $StopLog and $($Route.Storage)."
            }
        } finally {
            foreach ($name in $names) {
                $value = if ($null -eq $before[$name]) {
                    [System.Management.Automation.Language.NullString]::Value
                } else { $before[$name] }
                [Environment]::SetEnvironmentVariable($name, $value, 'Process')
            }
        }
    }
}

Export-ModuleMember -Function Assert-PetclinicMvndHome, New-PetclinicMavenRoute, Invoke-PetclinicMvndScope
