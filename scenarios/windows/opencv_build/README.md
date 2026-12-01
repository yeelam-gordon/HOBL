# OpenCV Build Workload

Builds [OpenCV](https://github.com/opencv/opencv) (tag `4.10.0`) from source with MSVC + CMake
as a monolithic "world" library in Release configuration. It reports compile time — a C++
build benchmark.

## What HOBL sets up (from `opencv_build_resources/opencv_build_prep.ps1`)

- winget: Visual Studio 2022, Git, CMake 4.1.1
- Clones `opencv/opencv` @ `4.10.0` to `<drive>\opencv`; build dir `<drive>\opencv\build_msvc`

## Run it standalone (Windows)

```powershell
winget install --id git.git --source winget
winget install --id KitWare.CMake --source winget
# + Visual Studio 2022 with "Desktop development with C++"

git clone https://github.com/opencv/opencv.git
cd opencv
git checkout tags/4.10.0
mkdir build_msvc; cd build_msvc

cmake -S .. -B . -G "Visual Studio 17 2022" -DBUILD_opencv_world=ON `
  -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DWITH_PYTHON=OFF

# Reference build commands (the HOBL run-script defaults are described below)
cmake --build . --config Release
cmake --build . --target INSTALL --config Release
```

## Notes

- Existing configurations need no new entries. The defaults are
  `shared_build_jobs = auto` and `enable_cl_server_mode = true`.
  The run script resolves `auto` once, outside the build timer, using
  `.NET Environment.ProcessorCount` **on the DUT/build machine**, not the
  HOBL controller. That count supplies both project parallelism and the
  shared compiler-process budget for build and INSTALL.
  It is a CPU-based starting limit, not a thread cap, memory-safety guarantee
  or measured optimum.
- To override the budget, set a positive integer in `[opencv_build]`:

  ```ini
  [opencv_build]
  shared_build_jobs = 8
  ```

  Eight is an example, not a universal recommendation. CL server remains
  enabled unless explicitly disabled:

  ```ini
  [opencv_build]
  enable_cl_server_mode = false
  ```

- To select the unchanged reference commands, explicitly set:

  ```ini
  [opencv_build]
  shared_build_jobs = 0
  ```

  Zero disables both shared scheduling and CL server, even if the server
  setting is left at its default. Removing this override returns to the
  automatic default, not to the reference.
- Before Clean or the timed build, enabled CL-server mode requires an unambiguous
  configured VC-target path, its C++ task assembly and explicit CL-server
  wiring in those targets. Missing/unsupported metadata or a conflicting
  `VCTargetsPath` override fails rather than silently reverting to ordinary
  compilation. This is a target-wiring preflight, not native runtime or
  performance qualification of every VS2022 installation.
- Cached DUTs always receive the current run script, including when reference
  mode is selected, so old script defaults cannot override the requested
  mode. Fresh prep uploads the complete resources once. No dependency
  reinstall, CMake reconfiguration or prep-version change is introduced.
- Standalone callers get the same automatic/server defaults. Examples of
  overrides are `-sharedBuildJobs 8`, `-enableClServerMode:$false`, and
  `-sharedBuildJobs 0`. The host always forwards its resolved configuration
  choices explicitly, but leaves CPU detection to the DUT.
- MSVC/MSBuild, source/features and the clean, timed Release build, untimed
  INSTALL/version boundaries remain unchanged. No persistent server property
  is written and no PCH profile or different compiler is enabled.
  The shared recipe retains `/nr:false` for node lifecycle; its independent
  speed benefit has not been established.
- The CMake flags above are representative — see
  `opencv_build_resources/opencv_build_prep.ps1` for the exact configuration HOBL uses.
- Default: 1 loop. Works on x64 and ARM64.
