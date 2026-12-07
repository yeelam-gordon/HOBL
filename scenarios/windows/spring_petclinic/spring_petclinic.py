# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

##
# Fast API building Workload
##

import logging
import os
import re
import core.app_scenario
from core.parameters import Params
from datetime import datetime

class SpringPetClinic(core.app_scenario.Scenario):

    module = __module__.split('.')[-1]
    prep_version = "9"
    resources = module + "_resources"


    # Set default parameters
    Params.setDefault(module, 'loops', '5')
    Params.setDefault(module, 'maven_mode', 'originalwrapper')
    Params.setDefault(module, 'mvnd_home', '')


    def setUp(self):
        # Get parameters
        self.platform = Params.get('global', 'platform')
        self.loops = Params.get(self.module, 'loops')
        self.maven_mode = Params.get(self.module, 'maven_mode')
        self.mvnd_home = Params.get(self.module, 'mvnd_home')
        if self.maven_mode not in ('originalwrapper', 'experimental-mvnd'):
            raise ValueError("Invalid spring_petclinic:maven_mode")
        self.maven_options = ""
        if self.maven_mode == 'experimental-mvnd':
            # RPC embeds these arguments in a command line. Do not accept shell syntax.
            if not re.fullmatch(r'[A-Za-z]:\\[A-Za-z0-9 _./\\-]+', self.mvnd_home):
                raise ValueError("experimental-mvnd requires an absolute, shell-safe mvnd_home")
            self.maven_options = f' -mavenMode experimental-mvnd -mvndHome "{self.mvnd_home}"'
        prep_suffix = self.prep_version + ("-mvnd" if self.maven_options else "")

        self.target = f"{self.dut_exec_path}\\{self.resources}"

        # Test if already set up
        if self.checkPrepStatus([self.module + prep_suffix]):
            logging.info("Preparing for first use.")

            # Copy over resources to DUT
            logging.info(f"Uploading test files to {self.target}")
            self._upload(f"scenarios\\windows\\{self.module}\\{self.resources}", self.dut_exec_path)

            # Excute prep script
            logging.info("Executing prep, this make take 10-15 minutes...")
            try:
                self._call(["pwsh", f"{self.target}\\{self.module}_prep.ps1{self.maven_options}"], fail_on_exception=False, timeout=3600)
            finally:
                self._copy_data_from_remote(self.result_dir)
            self.createPrepStatusControlFile(prep_suffix)

        # Call base class setUp() to dump config, call tool callbacks, and start measurment
        core.app_scenario.Scenario.setUp(self)


    def runTest(self):
        start_time = datetime.now().astimezone().isoformat()
        for i in range(int(self.loops)):
            logging.info(f"Running loop {i + 1}")
            self._call(["pwsh", f"{self.target}\\{self.module}_run.ps1 -startTime {start_time}{self.maven_options}"], fail_on_exception=False)


    def tearDown(self):
        logging.info("Performing teardown.")
        # Call base class tearDown() to stop measurment, copy back data from DUT, and call tool callbacks
        core.app_scenario.Scenario.tearDown(self)


    def kill(self):
        try:
            logging.debug("Killing powershell shell")
            self._kill("pwsh.exe")
        except:
            pass

