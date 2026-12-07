# Spring PetClinic Build & Test Workload

Builds and tests the [Spring PetClinic](https://github.com/spring-projects/spring-petclinic)
Spring Boot sample app with Maven (`mvnw`), pinned to commit `6feeae0f…` for reproducibility.
It runs an offline `package` then `test` and reports build time and test time — a Java /
Maven developer inner-loop benchmark.

## What HOBL sets up (from `spring_petclinic_resources/spring_petclinic_prep.ps1`)

- winget: Microsoft OpenJDK 25, Git
- Clones `spring-projects/spring-petclinic` @ commit
  `6feeae0f13e0e258eedc99832416b42bb13779b1` to `<drive>\spring-petclinic`
- Pre-populates a local Maven cache so builds run fully offline

## Run it standalone (Windows)

```powershell
winget install --id Microsoft.OpenJDK.25 --source winget
winget install --id git.git --source winget

git clone https://github.com/spring-projects/spring-petclinic.git
cd spring-petclinic
git checkout 6feeae0f13e0e258eedc99832416b42bb13779b1

# Populate the Maven cache once (online)
.\mvnw.cmd -Dmaven.repo.local=..\m2-cache dependency:go-offline
.\mvnw.cmd -Dmaven.repo.local=..\m2-cache verify

# Timed workload (offline against the cache)
.\mvnw.cmd clean
.\mvnw.cmd -Dmaven.repo.local=..\m2-cache -DskipTests package -o
.\mvnw.cmd -Dmaven.repo.local=..\m2-cache test -o
```

## Notes

- The `package`/`test` phases run offline (`-o`) against the pre-populated cache.
- Default: 5 loops (build + test each loop). Works on x64 and ARM64.

## Experimental Windows ARM64 Maven Daemon route

**One independently audited Windows ARM64 local cohort observed 20.1% lower
median timed package-plus-test runtime** (38.78 s wrapper / 31.00 s mvnd).
All five pairs favored the opt-in route; per-arm spreads of 3.3265% / 6.7097%
passed the predeclared 10% gate. This is a local result, not a universal speed
guarantee, a whole-job/cold-install gain, or a replacement for the default HOBL
workload. See [all paired data, source identity and limits](VALIDATION.md).

`spring_petclinic:maven_mode=originalwrapper` remains the default. The opt-in
`experimental-mvnd` mode uses an **operator-provided**, checksum-validated Maven
Daemon 1.0.3 SDK (bundled Maven 3.9.11), with an **unreleased experimental ARM64
JNI supplement**, using the JVM client, not the SDK's x64 native client.
This is not an official released Windows ARM64 mvnd distribution.
Microsoft ARM64 JDK runtime `25.0.5.0.2+1-LTS` must already be installed in the
Microsoft JDK directory discovered by the existing script. The mode fails if
the selected JDK differs; it does not install or substitute this runtime.

### Prepare the SDK outside the application tree

On a dedicated Windows ARM64 DUT, extract the official
[1.0.3 windows-amd64 ZIP](https://github.com/apache/maven-mvnd/releases/download/1.0.3/maven-mvnd-1.0.3-windows-amd64.zip)
only after checking its SHA-256:
`EFE788E475F8433E855AC05F92E129DC3790517B58002620BA4DD8D264DCD511`.
Keep its original license and notice.

The already-public supplement is pinned to commit
[`7cb61198c8d3f3c015ed93dd07afd8f0656dc9dd`](https://github.com/yeelam-gordon/spring-petclinic/tree/7cb61198c8d3f3c015ed93dd07afd8f0656dc9dd/Generated%20Files/java-arm-build-optimization/experiments/hobl-maven3911-windows-hosted-screen-isolated-r3/windows-arm64-jvm).
From that directory:

1. Replace only `mvn/lib/mvnd/mvnd-native-1.0.3.jar` in the extracted SDK.
   The replacement SHA-256 is
   `497B71816749A6260062DCAFCE51D9BD0815D019952F3D821ECB6193F71A5768`.
2. Place `SHA256SUMS.json` and
   `LOCAL-UNRELEASED-ARM64-JVM-SUPPLEMENT.txt` at the SDK root.
   The inventory SHA-256 is
   `0D79A9F4F4656A33AC63DD2D44EAC0AD3F9B19FA0AD9F0810973D32F82B8BAAD`.
   Prep and run verify that inventory's hash, every listed file hash and the
   exact file set. Do not add logs or provenance files inside the SDK.
3. Retain the supplement's `LICENSE.txt`, `NOTICE.txt`, `provenance.json`,
   `mvndnative.c` and `mvndnative.h` alongside, **outside** the SDK.
   The native DLL inside the replacement JAR is ARM64/AA64, SHA-256
   `728F9A0F7A8A74D15C6DE37DBE32A73CF8013605D2E881098692E1C88A0F4C2D`.

No binary is redistributed by this change; no download or installation occurs
in the run script. Do not modify a shared SDK.

Set these Windows HOBL profile parameters (use your actual local SDK path):

```ini
[spring_petclinic]
loops = 5
maven_mode = experimental-mvnd
mvnd_home = R:\provided-tools\maven-mvnd-1.0.3-windows-amd64
```

Prep version is 9; mode-specific prep markers prevent wrapper prep from satisfying
experimental prep. Existing online wrapper cache population/verification is
unchanged. Experimental prep additionally validates the supplied SDK and JDK
and checks out the pinned Petclinic commit from the correct working directory;
it refuses a dirty existing checkout. Normal prep still installs packages and
configures firewall rules: **never run it wholesale on a shared/personal host**.

### Exact workload and boundaries

Each of the default five run-script invocations creates a new, dedicated daemon
registry under `hobl_data` (the explicit workspace's directory when supplied).
Untimed `clean` starts/primes that
daemon. `Measure-Command` still encloses only offline `package -DskipTests`
(including main and test compilation), then offline full `test`. The Maven
repository path, Petclinic source/POM, test/coverage selection and existing
artifact/CSV keys are unchanged. `scenario_runtime` remains the sum of rounded
build and test wall times, **not** end-to-end cold-start time.

SDK/JDK admission, source preparation, online prep, daemon startup during clean, and normal
private `--stop` are outside the two timers. No separate warm-up build is added.
The daemon is stopped in `finally` on normal completion or a PowerShell workload
exception, using only this registry. Foreign daemon registries are not stopped;
the three MVND routing environment variables are restored. Registries/logs are
retained for diagnosis. Do not run competing scenarios on the same DUT.

The accepted local cohort used the per-loop route at the commit linked in
[VALIDATION.md](VALIDATION.md), with a common project/JDK/cache and controlled
settings/home/temp. The measured runner included pre-timing Git checks that
now belong to the caller; the revised runner has not been timed again. Earlier
private-harness cohorts with different daemon lifetimes are not pooled or used
as proof. Numeric/fidelity/exact-payload confidence is high locally;
cleanup/restoration confidence is medium, based on historical receipts
corroborated by current absence checks. CI, macOS, cloud, physical DUT, abrupt
cancellation and full hosted-transport failure/teardown paths remain unqualified.
The PR remains a draft. Abrupt process termination can bypass `finally`;
before another run, inspect the logged
registry and use the same SDK/JDK with `MVND_CLIENT=jvm`,
`MVND_DAEMON_STORAGE=<that exact registry>` and
`mvnd.cmd --serial -Djava.home=<same JDK> -Dmvnd.daemonStorage=<that exact registry> --stop`.
Do not kill Java processes by name or remove a registry while its daemon is live.

### Source-only validation (safe without Java/Maven)

From the HOBL checkout:

```powershell
pwsh -NoLogo -NoProfile -File .\scenarios\windows\spring_petclinic\tests\Test-PetclinicMaven.ps1
if ($LASTEXITCODE -ne 0) { throw 'PowerShell source/mock tests failed' }
python -B -m unittest discover -s .\scenarios\windows\spring_petclinic\tests -p test_scenario.py -v
if ($LASTEXITCODE -ne 0) { throw 'Python scenario tests failed' }
```

These are source/route/mock tests, not evidence of performance or a live daemon.
The PowerShell test also supports in-process `&` invocation under `try/catch`;
use `$?`/exceptions for that call, not the native-process `$LASTEXITCODE`.
Workload helpers are deliberately caller-local in either mode, and an injected
`Write-Error` must fail under the test's `Stop` policy. Mock native exit state is
restored. The workload fixture evaluates the resource's actual assignment to
create a caller-bound callback, rather than invoking an unbound AST scriptblock.
See [the candidate-bound lab protocol](VALIDATION.md) before allocating a
performance run.

### Explicit private workspace (run script only)

For a controlled standalone comparison, pass **all three** optional run-script
parameters: `-workspaceRoot`, `-projectRoot`, `-javaHome`. They must be existing,
canonical, nonlinked, pairwise-disjoint local directories. The workspace must
already contain `hobl_data` and `temp\m2-spring-petclinic`; the latter is the
common prepared dependency cache. No directories, tools or dependencies are
provisioned by this admission path.

Both arms then use the same explicit project, cache and Microsoft ARM64 JDK
`25.0.5.0.2+1-LTS`. Before invoking either mode, the caller must prepare and
verify the clean, pinned checkout as described in [VALIDATION.md](VALIDATION.md).
The runner does not perform Git operations. Logs, trace and private daemon registries stay under that workspace's
`hobl_data` (a custom `-logFile` must be directly there too). A partial override
fails; it never falls back to the script drive's checkout or discovered JDK.
Keep the project outside the state workspace, for example sibling `state` and
`project` directories under one qualification allocation.

With none of these parameters, the original HOBL drive-derived paths and JDK
discovery remain unchanged. Prep and the Python scenario contract are unchanged
by these standalone-only inputs; no new prep-version change is required.

For the resource script, explicitly select the candidate; omitting the flag
still runs the wrapper. All variables below are operator-provided existing
paths satisfying the admissions above:

```powershell
$common = @('-workspaceRoot', $state, '-projectRoot', $project, '-javaHome', $jdk)
pwsh -NoLogo -NoProfile -File $run @common -mavenMode originalwrapper
if ($LASTEXITCODE) { throw 'Wrapper run failed' }
pwsh -NoLogo -NoProfile -File $run @common -mavenMode experimental-mvnd -mvndHome $sdk
if ($LASTEXITCODE) { throw 'Experimental run failed' }
```
