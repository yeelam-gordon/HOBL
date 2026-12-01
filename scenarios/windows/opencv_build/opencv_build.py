# Copyright (c) Microsoft. All rights reserved.
# Licensed under the MIT license. See LICENSE file in the project root for full license information.

##
# Ollama building Workload
##

import logging
import core.app_scenario
from core.parameters import Params
from datetime import datetime

class OpencvBuild(core.app_scenario.Scenario):

    module = __module__.split('.')[-1]
    prep_version = "7"
    resources = module + "_resources"


    # Set default parameters
    Params.setDefault(module, 'loops', '1')
    Params.setDefault(module, 'shared_build_jobs', 'auto')
    Params.setDefault(module, 'enable_cl_server_mode', 'true', valOptions=["true", "false"])


    def setUp(self):
        # Get parameters
        self.platform = Params.get('global', 'platform')
        self.loops = Params.get(self.module, 'loops')
        requested_jobs = Params.get(self.module, 'shared_build_jobs')
        if isinstance(requested_jobs, str) and requested_jobs.strip().lower() == "auto":
            self.shared_build_jobs = "auto"
        else:
            try:
                self.shared_build_jobs = int(requested_jobs)
            except (TypeError, ValueError) as error:
                raise ValueError("opencv_build.shared_build_jobs must be auto or an integer from 0 to 2147483647") from error
            if not 0 <= self.shared_build_jobs <= 2147483647:
                raise ValueError("opencv_build.shared_build_jobs must be auto or an integer from 0 to 2147483647")
        cl_server_mode = Params.get(self.module, 'enable_cl_server_mode')
        if not isinstance(cl_server_mode, str) or cl_server_mode.strip().lower() not in ("true", "false"):
            raise ValueError("opencv_build.enable_cl_server_mode must be true or false")
        self.enable_cl_server_mode = cl_server_mode.strip().lower() == "true"
        if self.shared_build_jobs == 0:
            self.enable_cl_server_mode = False
            logging.info("Reference build selected; CL-server mode is not applied.")

        self.target = f"{self.dut_exec_path}\\{self.resources}"

        # Test if already set up
        if self.checkPrepStatus([self.module + self.prep_version]):
            logging.info("Preparing for first use.")

            # Copy over resources to DUT
            logging.info(f"Uploading test files to {self.target}")
            self._upload(f"scenarios\\windows\\{self.module}\\{self.resources}", self.dut_exec_path)

            # Excute prep script
            logging.info("Executing prep, this make take 10-15 minutes...")
            try:
                self._call(["pwsh", f"{self.target}\\{self.module}_prep.ps1"])
            finally:
                self._copy_data_from_remote(self.result_dir)
            self.createPrepStatusControlFile(self.prep_version)
        else:
            self._upload(
                f"scenarios\\windows\\{self.module}\\{self.resources}\\{self.module}_run.ps1",
                self.target,
                check_modified=False,
            )

        # Call base class setUp() to dump config, call tool callbacks, and start measurment
        core.app_scenario.Scenario.setUp(self)


    def runTest(self):
        start_time = datetime.now().astimezone().isoformat()
        for i in range(int(self.loops)):
            logging.info(f"Running loop {i + 1}")
            arguments = (
                f"{self.target}\\{self.module}_run.ps1 -startTime {start_time}"
                f" -sharedBuildJobs {self.shared_build_jobs}"
                f" -enableClServerMode:${str(self.enable_cl_server_mode).lower()}"
            )
            self._call(["pwsh", arguments], timeout = 3600)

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

