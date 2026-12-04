# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

"""Test the actual scenario class with only HOBL transport/dependencies stubbed."""
import ast
from pathlib import Path
import types
import unittest


SOURCE = Path(__file__).parents[1] / "spring_petclinic.py"


class Parameters:
    values = {}

    @classmethod
    def setDefault(cls, module, key, value):
        cls.values.setdefault((module, key), value)

    @classmethod
    def get(cls, module, key):
        return cls.values.get((module, key), "")


class Base:
    def setUp(self):
        pass


def load_scenario():
    # Execute the checked-in class, not a second implementation. Avoid importing
    # HOBL's hardware/UI dependencies and do not install anything for these tests.
    tree = ast.parse(SOURCE.read_text())
    cls = next(node for node in tree.body if isinstance(node, ast.ClassDef))
    import datetime
    import logging
    import re
    namespace = {
        "__name__": "spring_petclinic", "Params": Parameters,
        "core": types.SimpleNamespace(app_scenario=types.SimpleNamespace(Scenario=Base)),
        "datetime": datetime.datetime, "logging": logging, "re": re,
    }
    Parameters.values = {("global", "platform"): "windows"}
    exec(compile(ast.Module(body=[cls], type_ignores=[]), str(SOURCE), "exec"), namespace)
    return namespace["SpringPetClinic"]


class ScenarioTests(unittest.TestCase):
    def scenario(self, mode=None, home=None):
        cls = load_scenario()
        if mode is not None:
            Parameters.values[("spring_petclinic", "maven_mode")] = mode
        if home is not None:
            Parameters.values[("spring_petclinic", "mvnd_home")] = home
        obj = cls()
        obj.dut_exec_path = r"R:\hobl_bin"
        obj.result_dir = "results"
        obj.calls = []
        obj.markers = []
        obj.checkPrepStatus = lambda markers: obj.markers.extend(markers) or True
        obj._upload = lambda *a: None
        obj._copy_data_from_remote = lambda *a: None
        obj._call = lambda *a, **k: obj.calls.append((a, k))
        obj.createPrepStatusControlFile = lambda suffix: setattr(obj, "marker", suffix)
        return obj

    def test_default_preserves_five_wrapper_loops(self):
        obj = self.scenario()
        obj.setUp()
        obj.runTest()
        self.assertEqual(len(obj.calls), 6)  # one prep, five runs
        self.assertEqual(obj.marker, "9")
        for args, _ in obj.calls:
            self.assertNotIn("-mavenMode", args[0][1])
            self.assertNotIn("-mvndHome", args[0][1])

    def test_optin_is_forwarded_to_prep_and_all_five_runs(self):
        obj = self.scenario("experimental-mvnd", r"R:\private tools\mvnd")
        obj.setUp()
        obj.runTest()
        self.assertEqual(len(obj.calls), 6)
        self.assertEqual(obj.marker, "9-mvnd")
        self.assertEqual(obj.markers, ["spring_petclinic9-mvnd"])
        for args, _ in obj.calls:
            self.assertIn('-mavenMode experimental-mvnd -mvndHome "R:\\private tools\\mvnd"', args[0][1])

    def test_invalid_mode_fails_before_upload_or_transport(self):
        obj = self.scenario("fast")
        with self.assertRaises(ValueError):
            obj.setUp()
        self.assertEqual(obj.calls, [])

    def test_failed_prep_cannot_create_a_success_marker(self):
        obj = self.scenario("experimental-mvnd", r"R:\private-tools\mvnd")

        def fail_transport(*args, **kwargs):
            raise RuntimeError("injected nonzero remote prep")

        obj._call = fail_transport
        with self.assertRaisesRegex(RuntimeError, "nonzero remote prep"):
            obj.setUp()
        self.assertFalse(hasattr(obj, "marker"))

    def test_unsafe_or_missing_home_fails_before_transport(self):
        for home in ("", "relative", r'R:\tools";whoami', r"R:\tools&whoami", "R:\\tools\nbad"):
            with self.subTest(home=home):
                obj = self.scenario("experimental-mvnd", home)
                with self.assertRaises(ValueError):
                    obj.setUp()
                self.assertEqual(obj.calls, [])


if __name__ == "__main__":
    unittest.main()
