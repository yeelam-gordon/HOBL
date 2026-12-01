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

# Timed workload
cmake --build . --config Release
cmake --build . --target INSTALL --config Release
```

## Notes

- Optional shared MSBuild scheduling is controlled by `shared_build_jobs` in
  the `[opencv_build]` configuration section. `0` (the default) preserves the
  reference command; a positive integer opts into project parallelism and
  a shared compiler-process budget:

  ```ini
  [opencv_build]
  shared_build_jobs = 8
  ```

  Select a budget appropriate for the target; `8` is an example, not a universal
  optimum or thread cap. Build and INSTALL use the same scheduling properties.
  Already-prepared DUTs receive the updated run script without reinstalling
  dependencies. Set the value back to `0` or remove it to restore the reference.
  Standalone script callers can use `-sharedBuildJobs 8`.
- This option retains MSVC/MSBuild, the configured source/features and the
  existing clean, timed Release build, untimed install/version boundaries.
  Shared budgeting alone does not enable CL server, PCH or a different compiler.
- Optional `enable_cl_server_mode = true` additionally selects the configured
  MSVC CL server for both build and INSTALL. It defaults to `false` and requires
  positive `shared_build_jobs`; for example:

  ```ini
  [opencv_build]
  shared_build_jobs = 8
  enable_cl_server_mode = true
  ```

  Before Clean or the timed build, the run script requires an unambiguous
  configured VC-target path, its C++ task assembly and explicit CL-server
  wiring in those targets. Missing/unsupported metadata or a conflicting
  `VCTargetsPath` override fails rather than silently reverting to ordinary
  compilation. This is a target-wiring preflight, not native runtime or
  performance qualification of every VS2022 installation.
  Cached prep still refreshes only the run script; no tool installation,
  CMake reconfiguration or prep-version change is introduced.
  Set `enable_cl_server_mode = false` to restore shared-only behavior, then
  `shared_build_jobs = 0` to restore the reference. No persistent CL-server
  property is written. Standalone callers can use
  `-sharedBuildJobs 8 -enableClServerMode`.
  This separate opt-in does not transfer the combined-ten CI speedup or
  enable its PCH profile.
- The CMake flags above are representative — see
  `opencv_build_resources/opencv_build_prep.ps1` for the exact configuration HOBL uses.
- Default: 1 loop. Works on x64 and ARM64.
