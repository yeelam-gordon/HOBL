# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

"""Default/override checks without RPC, prep, or a workload build."""

import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import types
import unittest
from unittest.mock import Mock, patch


ROOT = Path(__file__).parents[1]


def load_scenario():
    core = types.ModuleType("core")
    app = types.ModuleType("core.app_scenario")
    app.Scenario = type("Scenario", (), {"setUp": lambda self: None})
    core.app_scenario = app
    parameters = types.ModuleType("core.parameters")
    defaults = {}

    def set_default(section, key, value, **kwargs):
        defaults[key] = value

    parameters.Params = type("Params", (), {
        "setDefault": staticmethod(set_default), "get": Mock(), "defaults": defaults,
    })
    spec = importlib.util.spec_from_file_location("opencv_build", ROOT / "opencv_build.py")
    module = importlib.util.module_from_spec(spec)
    with patch.dict(sys.modules, {
        "core": core, "core.app_scenario": app, "core.parameters": parameters
    }):
        spec.loader.exec_module(module)
    return module


class SharedBuildJobsTests(unittest.TestCase):
    def setUp(self):
        self.module = load_scenario()
        self.values = {"platform": "Windows", "loops": "1"}
        self.module.Params.get.side_effect = lambda section, key: (
            self.values[key] if key in self.values else self.module.Params.defaults[key]
        )
        self.scenario = self.module.OpencvBuild()
        self.scenario.dut_exec_path = r"D:\hobl_bin"
        self.scenario.result_dir = "unused"
        self.scenario.checkPrepStatus = Mock(return_value="")
        for name in ("_upload", "_call", "_copy_data_from_remote", "createPrepStatusControlFile"):
            setattr(self.scenario, name, Mock())

    def test_no_new_configuration_entries_select_target_auto_and_server(self):
        self.scenario.setUp()
        self.scenario.runTest()
        self.scenario._upload.assert_called_once()
        command = self.scenario._call.call_args.args[0]
        self.assertEqual(command[0], "pwsh")
        self.assertTrue(command[1].endswith("-sharedBuildJobs auto -enableClServerMode:$true"))
        self.scenario.createPrepStatusControlFile.assert_not_called()

    def test_explicit_reference_refreshes_old_script_and_forwards_zero(self):
        self.values["shared_build_jobs"] = "0"
        self.scenario.setUp()
        self.scenario.runTest()
        self.scenario._upload.assert_called_once()
        self.assertTrue(self.scenario._call.call_args.args[0][1].endswith(
            "-sharedBuildJobs 0 -enableClServerMode:$false"
        ))

    def test_fixed_shared_only_override_refreshes_script_and_forwards_values(self):
        self.values.update(shared_build_jobs="8", enable_cl_server_mode="false")
        self.scenario.setUp()
        self.scenario.runTest()
        self.scenario._upload.assert_called_once_with(
            r"scenarios\windows\opencv_build\opencv_build_resources\opencv_build_run.ps1",
            r"D:\hobl_bin\opencv_build_resources", check_modified=False,
        )
        self.assertTrue(self.scenario._call.call_args.args[0][1].endswith(
            "-sharedBuildJobs 8 -enableClServerMode:$false"
        ))
        self.scenario.createPrepStatusControlFile.assert_not_called()

    def test_fresh_prep_uploads_complete_resources_without_duplicate_refresh(self):
        self.values["shared_build_jobs"] = "8"
        self.scenario.checkPrepStatus.return_value = "missing"
        self.scenario.setUp()
        self.scenario._upload.assert_called_once_with(
            r"scenarios\windows\opencv_build\opencv_build_resources", r"D:\hobl_bin"
        )
        self.scenario.createPrepStatusControlFile.assert_called_once()

    def test_invalid_budget_fails_before_remote_operations(self):
        for value in ("-1", "2147483648", "1.5", "8; exit 0"):
            with self.subTest(value=value):
                self.values["shared_build_jobs"] = value
                with self.assertRaisesRegex(ValueError, "shared_build_jobs"):
                    self.scenario.setUp()
                self.scenario._upload.assert_not_called()
                self.scenario._call.assert_not_called()

    def test_fixed_budget_keeps_server_default_and_refreshes_without_repreparing(self):
        self.values["shared_build_jobs"] = "8"
        self.scenario.setUp()
        self.scenario.runTest()
        self.scenario._upload.assert_called_once()
        self.scenario.createPrepStatusControlFile.assert_not_called()
        self.scenario._call.assert_called_once()
        self.assertTrue(self.scenario._call.call_args.args[0][1].endswith(
            "-sharedBuildJobs 8 -enableClServerMode:$true"
        ))

    def test_server_can_be_disabled_without_changing_auto_budget(self):
        self.values["enable_cl_server_mode"] = "false"
        self.scenario.setUp()
        self.scenario.runTest()
        self.assertTrue(self.scenario._call.call_args.args[0][1].endswith(
            "-sharedBuildJobs auto -enableClServerMode:$false"
        ))

    def test_invalid_cl_server_selection_fails_before_remote_operations(self):
        for value, jobs in (("maybe", "8"), ("true; exit 0", "8"), (None, "8")):
            with self.subTest(value=value, jobs=jobs):
                self.values.update(shared_build_jobs=jobs, enable_cl_server_mode=value)
                with self.assertRaisesRegex(ValueError, "enable_cl_server_mode"):
                    self.scenario.setUp()
                self.scenario._upload.assert_not_called()
                self.scenario._call.assert_not_called()

    def test_fresh_cl_server_prep_uses_existing_resource_upload(self):
        self.values.update(shared_build_jobs="8", enable_cl_server_mode="true")
        self.scenario.checkPrepStatus.return_value = "missing"
        self.scenario.setUp()
        self.scenario.runTest()
        self.scenario._upload.assert_called_once_with(
            r"scenarios\windows\opencv_build\opencv_build_resources", r"D:\hobl_bin"
        )
        self.assertEqual(self.scenario._call.call_count, 2)
        self.assertTrue(self.scenario._call.call_args.args[0][1].endswith("-enableClServerMode:$true"))

    def test_disabling_cl_server_restores_shared_or_reference_without_reprep(self):
        self.values.update(shared_build_jobs="8", enable_cl_server_mode="true")
        self.scenario.setUp()
        self.scenario.runTest()
        for jobs in ("8", "0"):
            with self.subTest(jobs=jobs):
                self.scenario._call.reset_mock()
                self.scenario._upload.reset_mock()
                self.values.update(shared_build_jobs=jobs, enable_cl_server_mode="false")
                self.scenario.setUp()
                self.scenario.runTest()
                command = self.scenario._call.call_args.args[0][1]
                self.assertTrue(command.endswith(
                    f"-sharedBuildJobs {jobs} -enableClServerMode:$false"
                ))
                self.scenario._call.assert_called_once()
                self.scenario.createPrepStatusControlFile.assert_not_called()
                self.scenario._upload.assert_called_once()


@unittest.skipUnless(shutil.which("pwsh"), "PowerShell 7 is needed for native argument checks")
class PowerShellArgumentTests(unittest.TestCase):
    def arguments(self, jobs, install=False, cl_server=False):
        path = str(ROOT / "opencv_build_resources" / "opencv_build_run.ps1").replace("'", "''")
        script = f"""
$ErrorActionPreference = 'Stop'
$parseErrors = @()
$ast = [System.Management.Automation.Language.Parser]::ParseFile('{path}', [ref]$null, [ref]$parseErrors)
if ($parseErrors.Count) {{ throw ($parseErrors | Out-String) }}
$function = $ast.Find({{param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Get-OpenCVBuildArguments'
}}, $true)
. ([scriptblock]::Create($function.Extent.Text))
$result = @(Get-OpenCVBuildArguments -SharedBuildJobs {jobs} -Install:${str(install).lower()} -EnableClServerMode:${str(cl_server).lower()})
ConvertTo-Json -InputObject $result -Compress
"""
        result = subprocess.run(
            [shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-Command", script],
            check=True, capture_output=True, text=True, encoding="utf-8",
        )
        return json.loads(result.stdout)

    def test_reference_commands_are_unchanged(self):
        self.assertEqual(self.arguments(0), ["--build", ".", "--config", "Release"])
        self.assertEqual(self.arguments(0, True), [
            "--build", ".", "--target", "INSTALL", "--config", "Release"
        ])

    def test_build_and_install_share_project_and_global_compiler_budget(self):
        suffix = [
            "--parallel", "8", "--", "/p:MultiProcCL=true", "/p:MultiProcMaxCount=8",
            "/p:EnforceProcessCountAcrossBuilds=true", "/nr:false",
        ]
        self.assertEqual(self.arguments(8), self.arguments(0) + suffix)
        self.assertEqual(self.arguments(8, True), self.arguments(0, True) + suffix)

    def test_cl_server_changes_only_the_opted_in_build_and_install_suffix(self):
        for install in (False, True):
            with self.subTest(install=install):
                self.assertEqual(
                    self.arguments(8, install, True),
                    self.arguments(8, install) + ["/p:EnableClServerMode=true"],
                )
        self.assertEqual(self.arguments(0, cl_server=True), self.arguments(0))

    def bound_default_profile(self, arguments=(), cpu_override="3"):
        source = ROOT / "opencv_build_resources" / "opencv_build_run.ps1"
        path = str(source).replace("'", "''")
        extraction = f"""
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile('{path}', [ref]$null, [ref]$null)
$parts = @($ast.ParamBlock.Extent.Text)
foreach ($name in @('Resolve-OpenCVSharedBuildJobs', 'Get-OpenCVBuildArguments')) {{
    $definition = $ast.Find({{param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }}, $true)
    if (-not $definition) {{ throw "Missing helper: $name" }}
    $parts += $definition.Extent.Text
}}
$parts -join "`n"
"""
        extracted = subprocess.run(
            [shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-Command", extraction],
            check=True, capture_output=True, text=True, encoding="utf-8",
        ).stdout
        probe = """
$resolved = Resolve-OpenCVSharedBuildJobs -SharedBuildJobs $sharedBuildJobs
[pscustomobject]@{
    Requested = $sharedBuildJobs
    Resolved = $resolved
    ServerRequested = [bool]$enableClServerMode
    Build = @(Get-OpenCVBuildArguments -SharedBuildJobs $resolved -EnableClServerMode:$enableClServerMode)
    Install = @(Get-OpenCVBuildArguments -SharedBuildJobs $resolved -Install -EnableClServerMode:$enableClServerMode)
} | ConvertTo-Json -Compress
"""
        environment = dict(os.environ, DOTNET_PROCESSOR_COUNT=cpu_override)
        with tempfile.TemporaryDirectory(prefix="hobl-bound-default-") as directory:
            script = Path(directory) / "probe.ps1"
            script.write_text(extracted + "\n" + probe, encoding="utf-8")
            return subprocess.run(
                [shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File", str(script), *arguments],
                capture_output=True, text=True, encoding="utf-8", env=environment,
            )

    def test_default_budget_is_resolved_on_target_runtime_not_controller(self):
        for capacity in ("3", "7"):
            with self.subTest(capacity=capacity):
                result = self.bound_default_profile(cpu_override=capacity)
                self.assertEqual(result.returncode, 0, result.stderr)
                profile = json.loads(result.stdout)
                self.assertEqual(profile["Requested"], "auto")
                self.assertEqual(profile["Resolved"], int(capacity))
                self.assertTrue(profile["ServerRequested"])
                self.assertEqual(profile["Build"], self.arguments(int(capacity), cl_server=True))
                self.assertEqual(profile["Install"], self.arguments(int(capacity), True, True))

    def test_native_script_binding_preserves_fixed_false_and_reference_overrides(self):
        for arguments, expected, server in (
            (("-sharedBuildJobs", "8", "-enableClServerMode:$false"), 8, False),
            (("-enableClServerMode:$false",), 3, False),
            (("-sharedBuildJobs", "0"), 0, True),
        ):
            with self.subTest(arguments=arguments):
                result = self.bound_default_profile(arguments)
                self.assertEqual(result.returncode, 0, result.stderr)
                profile = json.loads(result.stdout)
                self.assertEqual(profile["Resolved"], expected)
                self.assertEqual(profile["ServerRequested"], server)
                self.assertEqual(profile["Build"], self.arguments(expected, cl_server=server))
        invalid = self.bound_default_profile(("-sharedBuildJobs", "1.5"))
        self.assertNotEqual(invalid.returncode, 0)

    def capability(self, build, targets_override=None):
        path = str(ROOT / "opencv_build_resources" / "opencv_build_run.ps1").replace("'", "''")
        build = str(build).replace("'", "''")
        script = f"""
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile('{path}', [ref]$null, [ref]$null)
$function = $ast.Find({{param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Assert-OpenCVClServerSupport'
}}, $true)
if (-not $function) {{ throw 'Missing CL-server capability guard' }}
. ([scriptblock]::Create($function.Extent.Text))
Assert-OpenCVClServerSupport -BuildDirectory '{build}'
"""
        environment = dict(os.environ)
        environment.pop("VCTargetsPath", None)
        if targets_override is not None:
            environment["VCTargetsPath"] = targets_override
        return subprocess.run(
            [shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-Command", script],
            capture_output=True, text=True, encoding="utf-8", env=environment,
        )

    def test_configured_cl_server_capability_accepts_vs17_and_rejects_missing_wiring(self):
        with tempfile.TemporaryDirectory(prefix="hobl-cl-server-") as directory:
            root = Path(directory)
            cache = root / "CMakeCache.txt"
            cache.write_text("CMAKE_GENERATOR:INTERNAL=Visual Studio 17 2022\n")
            metadata = root / "CMakeFiles" / "4.1.1" / "VCTargetsPath.txt"
            metadata.parent.mkdir(parents=True)
            targets = root / "configured-vc"
            targets.mkdir()
            metadata.write_text(str(targets))
            task = targets / "Microsoft.Build.CppTasks.Common.dll"
            task.write_bytes(b"fixture only, never loaded")
            common = targets / "Microsoft.CppCommon.targets"
            wiring = """<Project xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
<ItemGroup><ClCompile Condition="'$(EnableClServerMode)' == 'true'">
<EnableClServerMode>true</EnableClServerMode></ClCompile></ItemGroup>
<Target Name="ClCompile"><CL EnableClServerMode="$(EnableClServerMode)" /></Target>
</Project>"""
            common.write_text(wiring)
            self.assertEqual(self.capability(root).returncode, 0)
            self.assertEqual(self.capability(root, str(targets) + "\\").returncode, 0)
            self.assertNotEqual(self.capability(root, str(root / "other-vc")).returncode, 0)
            for content in (
                "<Project><Target Name='ClCompile'><CL /></Target></Project>",
                "<Project><PropertyGroup><EnableClServerMode>true</EnableClServerMode></PropertyGroup></Project>",
            ):
                common.write_text(content)
                self.assertNotEqual(self.capability(root).returncode, 0)
            common.unlink()
            self.assertNotEqual(self.capability(root).returncode, 0)
            common.write_text(wiring)
            task.unlink()
            self.assertNotEqual(self.capability(root).returncode, 0)

    def test_capability_rejects_non_vs_or_ambiguous_configured_targets(self):
        with tempfile.TemporaryDirectory(prefix="hobl-cl-server-") as directory:
            root = Path(directory)
            (root / "CMakeCache.txt").write_text("CMAKE_GENERATOR:INTERNAL=Ninja\n")
            self.assertNotEqual(self.capability(root).returncode, 0)
            (root / "CMakeCache.txt").write_text(
                "CMAKE_GENERATOR:INTERNAL=Visual Studio 17 2022\n"
            )
            for version in ("4.1.1", "4.4.4"):
                metadata = root / "CMakeFiles" / version / "VCTargetsPath.txt"
                metadata.parent.mkdir(parents=True)
                metadata.write_text(str(root))
            self.assertNotEqual(self.capability(root).returncode, 0)

    def test_runtime_checks_capability_only_when_enabled_and_before_clean(self):
        path = str(ROOT / "opencv_build_resources" / "opencv_build_run.ps1").replace("'", "''")
        script = f"""
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile('{path}', [ref]$null, [ref]$null)
$check = $ast.Find({{param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
    $node.Extent.Text.StartsWith('if ($enableClServerMode -and $resolvedSharedBuildJobs')
}}, $true)
$clean = $ast.Find({{param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'cmake'
}}, $true)
$measure = $ast.Find({{param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Measure-Command'
}}, $true)
if (-not $check -or $check.Extent.StartOffset -ge $clean.Extent.StartOffset -or
    $clean.Extent.StartOffset -ge $measure.Extent.StartOffset) {{ throw 'Capability guard must precede Clean/build' }}
$script:calls = 0
$resolvedSharedBuildJobs = 8
function Assert-OpenCVClServerSupport {{ param($BuildDirectory) $script:calls++ }}
function log {{ process {{ }} }}
$counts = @()
foreach ($enableClServerMode in @($false, $true, $false)) {{
    . ([scriptblock]::Create($check.Extent.Text))
    $counts += $script:calls
}}
$enableClServerMode = $true
$resolvedSharedBuildJobs = 0
. ([scriptblock]::Create($check.Extent.Text))
$counts += $script:calls
ConvertTo-Json -InputObject $counts -Compress
"""
        result = subprocess.run(
            [shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-Command", script],
            check=True, capture_output=True, text=True, encoding="utf-8",
        )
        self.assertEqual(json.loads(result.stdout), [0, 1, 1, 1])


if __name__ == "__main__":
    unittest.main()
