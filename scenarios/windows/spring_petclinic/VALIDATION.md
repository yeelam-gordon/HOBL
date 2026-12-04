# Candidate-bound lab protocol (not executed)

**No confirmed benefit; draft experimental route only.** This protocol qualifies
the checked-in HOBL mode, not the separate R2 harness. R2's failed stability gate
cannot be repaired by publishing these scripts. Do not pool R1/R2 or choose
favorable loops.

## 1. Identity and prerequisites

Use a dedicated Windows ARM64 DUT, unelevated PowerShell 7, and an exclusive
slot. Do not execute prep on a shared host. The scripts must be copied from the
exact PR head, not an uncommitted local version. Record the PR URL and:

```powershell
git rev-parse HEAD
git status --porcelain
Get-ChildItem .\scenarios\windows\spring_petclinic\spring_petclinic_resources -File |
    Get-FileHash -Algorithm SHA256
```

The checkout must be clean. Retain this identity with all results. Use the
SDK/JDK pins and setup instructions in [README.md](README.md). Record the JDK
`release` file and hashes of `java.exe`, `jvm.dll`, the supplied SDK inventory,
and the native supplement. Record Windows/hardware/PowerShell identity, common
Maven settings, user home, temp directory, dependency-cache path/content, power
policy and protection state. Do not change system/protection policy to improve
a score.

Before allocation, verify the prepared Petclinic checkout's HEAD is
`6feeae0f13e0e258eedc99832416b42bb13779b1`, `git status --porcelain` is empty,
and both arms select the same Microsoft ARM64 JDK. Complete the existing online
wrapper dependency/cache verification **outside measurement**. Preserve its
full test/coverage/SBOM output. A failed dependency or version check blocks the
cohort; do not silently install/retime partway through it.

## 2. Smallest untimed functional proof, before any cohort

After explicit lab allocation, run the **exact checked-in run script** once per
mode, in separate unelevated processes, saving results before the next call.
Do not use the generated timing numbers as performance evidence at this stage.
`$run` must be the deployed script from the pinned PR head; `$sdk` is the supplied
SDK root; `$evidence` is a fresh directory outside the application tree.
For a private qualification allocation, supply the same three inputs to both
arms. `$state`, `$project` and `$jdk` must be existing, canonical, nonlinked and
pairwise-disjoint local directories. `$state\hobl_data` and
`$state\temp\m2-spring-petclinic` must already exist and the latter must contain
the prepared common dependency cache. Do not point `$project` at a user's dirty
application checkout. A partial override is rejected, with no drive-root
fallback. These inputs affect neither the original default HOBL paths nor prep.

```powershell
# Confirm the token before launching any Java/Maven action:
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]$identity).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Unelevated token required' }

$common = @('-workspaceRoot', $state, '-projectRoot', $project, '-javaHome', $jdk)
pwsh -NoLogo -NoProfile -File $run @common -mavenMode originalwrapper
if ($LASTEXITCODE) { throw 'Wrapper functional proof failed' }
# Archive the files listed below into $evidence\functional-A before continuing.

pwsh -NoLogo -NoProfile -File $run @common -mavenMode experimental-mvnd -mvndHome $sdk
if ($LASTEXITCODE) { throw 'Daemon functional proof failed' }
# Archive into $evidence\functional-B; independently verify normal daemon exit.
```

Preserve `hobl_data` phase/stop logs, metrics CSV and trace, plus the **fresh**
`target/surefire-reports`, `target/jacoco.exec`, compiled classes, test classes,
packaged JARs and generated SBOMs. Compare actual test identities/pass/fail/skip,
coverage counters, class/JAR entry semantics and dependencies; binary equality
is not expected for timestamps. Generate any additional report/online SBOM only
outside the timers. Compare them to the unchanged wrapper arm.
Independently observe the native daemon JDK/JNI identity and reuse across
clean/package/test, its exclusive registry, and absence after normal stop.
An exit code alone is not proof of artifact fidelity or daemon cleanup.

Exercise a failed build/test and a second run; verify no success is accepted from
stale metrics and only the allocated registry is stopped. Forced cancellation
and HOBL transport/teardown still need dedicated validation. Do not declare full
HOBL lifecycle parity from these standalone commands.

## 3. Performance evidence, only after functional proof and a separate allocation

Run five complete pairs in fixed order **AB, BA, AB, BA, AB**, using the two
commands above for each pair. A = `originalwrapper`, B = `experimental-mvnd`.
Each command is one unchanged clean/package/test loop. Capture each arm's
outputs immediately to disjoint evidence directories; existing HOBL CSV/phase
log names are overwritten on the next loop. No retiming, rerunning favorable
samples, additional warm-up, or daemon reuse across run-script invocations.
For full-hosted claims also exercise HOBL's default five-loop transport with
mode parameters, prep markers, failure reporting, teardown and repeat execution.

Report **all** raw build/test/scenario times and paired differences, medians,
and per-arm spread `100 * (max - min) / median`. Predeclared stability acceptance
is at most **10% for both arms**. A higher spread is a failed stability gate,
regardless of favorable direction or median. Report cold setup/clean/stop
separately; do not add them selectively to one arm's timed scenario metric.
Stop and retain failures rather than launch a replacement cohort.

No performance result is presently available for this PR payload. Windows
local results would not establish macOS benefit, physical-DUT generality,
pure compiler/PowerShell attribution, or full CI parity.
