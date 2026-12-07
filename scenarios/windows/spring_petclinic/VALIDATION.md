# Local qualification and validation protocol

## Accepted local result: 2026-12-04

One Windows ARM64 local cohort of the exact PR resource route passed independent
retained-evidence audit: **7,875 checks, zero unresolved issues**. The median
`scenario_runtime` was **38.78 s wrapper / 31.00 s mvnd: 7.78 s (20.1%) lower**.
All five scored pairs favored mvnd. This accepts the local cohort only, not a
universal speedup, whole-job/cold-install improvement, or default workload change.

### Source and tool identity

| Input | Measured identity |
|---|---|
| HOBL PR source | `7676bd9c412a0d0a5e56dba8702d1a1df5576394` |
| Production resource Git tree | `79aeb1cc78186505e32f8cf8d85ef0b3dcbb37b3` |
| `spring_petclinic_run.ps1` SHA-256 | `4DDEB54F5948441EA973ECB0B1405C6F2C988EA301B5B96145919C4A26C167D7` |
| `PetclinicMaven.psm1` SHA-256 | `5724FAD08D62B6585AA99D2821928754C722089EF7C885A0D1F1C35605C0D71E` |
| Unchanged Petclinic source/POM | `6feeae0f13e0e258eedc99832416b42bb13779b1` |
| Common JDK | Microsoft native ARM64 `25.0.5.0.2+1-LTS` |
| A | Original `mvnw.cmd`, Maven `3.9.11`; no mvnd invocation |
| B | mvnd `1.0.3`, bundled Maven `3.9.11`, JVM client, experimental ARM64 JNI supplement |
| Native JNI SHA-256 | `728F9A0F7A8A74D15C6DE37DBE32A73CF8013605D2E881098692E1C88A0F4C2D` |

Archive, supplement, inventory, license and provenance pins are in
[README.md](README.md#prepare-the-sdk-outside-the-application-tree).
The measured commit is recorded above. Its runner checked Git state before
the timers; the current runner leaves that verification to preparation or the
standalone caller. The current runner has not been timed again.

### All five scored pairs

A = `originalwrapper`; B = explicitly selected `experimental-mvnd`.
Seconds below come from the actual resource's two-decimal HOBL CSV, not an outer
PowerShell stopwatch. [Numeric CSV](results/windows-arm64-local-2026-12-04.csv)
also includes every build/test phase value.

| Pair | Order | A scenario (s) | B scenario (s) | A minus B (s) |
|---|---|---:|---:|---:|
| 1 | AB | 39.66 | 31.47 | 8.19 |
| 2 | BA | 38.95 | 32.26 | 6.69 |
| 3 | AB | 38.71 | 31.00 | 7.71 |
| 4 | BA | 38.78 | 30.60 | 8.18 |
| 5 | AB | 38.37 | 30.18 | 8.19 |

| Median metric | A wrapper (s) | B mvnd (s) |
|---|---:|---:|
| Build: offline `package -DskipTests` | 12.34 | 10.24 |
| Full offline `test` | 26.53 | 20.76 |
| `scenario_runtime` | 38.78 | 31.00 |

Each scenario value is the resource's sum of rounded build/test times; its
median is **not the sum of the two phase medians**. Reduction is
`100 * (38.78 - 31.00) / 38.78 = 20.06188757%`, displayed as **20.1% lower
elapsed time** (point estimate from rounded inputs, not a throughput increase).
Per-arm spread `100 * (max - min) / median` was **3.3265% A / 6.7097% B**;
both pass the fixed **10%** gate. No functional/preparation timings or older
cohorts are included in these five pairs.

### Actual boundaries and audit scope

- Both arms used the same pinned clean project, JDK, prepared private dependency
  cache and controlled home/temp/settings, with unelevated resource processes.
- Each B invocation created a fresh registry/daemon. Untimed `clean` starts and
  primes it; only offline package and full test are timed. Normal private stop
  is outside the timers. There is no separate per-invocation full warm-up build.
  Setup, online verification/SBOM, report generation and outer process startup
  are not part of `scenario_runtime`.
- Twelve resource PowerShell invocations comprised **two unscored functional**
  invocations and **ten scored** invocations. The complete finite ledger was
  **57 Maven clients**: 18 wrapper workload, 18 mvnd workload, six resource stops,
  two online verifies, one online stop and twelve stock JaCoCo reports.
  Thus seven normal stops include untimed qualification, not just scored loops.
- Independent retained-artifact audit covered **14 JARs, 14 JaCoCo execution
  files, 210 report XML files, 770 compiled binaries and 3,382 hash receipts**.
  Test/coverage/class/dependency semantics were checked; the online full-SBOM
  and offline archives intentionally differ by SBOM and associated manifest
  attributes. Raw archives, reports, traces, receipts, paths and environment
  records are retained privately, not published here.
- Confidence is **HIGH locally** for numerics, fidelity and exact payload
  identity. Cleanup/restoration is **MEDIUM**: historical execution/ownership/
  restoration receipts are corroborated by current absence, not an independent
  live observation of every transition or universal descendant containment.

**Still draft:** no full CI/hosted-transport failure/teardown qualification,
macOS/cloud/physical-DUT generalization, or abrupt-cancellation proof.
The result evaluates the whole selected tool route, not pure compiler or shell
causality. Earlier private R1/R2 cohorts remain separate and unpooled; their
different daemon lifetime is not evidence for this route.

This is a Windows before/after result, **not an OS advantage or Windows-versus-Mac
comparison**. mvnd also supports macOS. A fair optimized-platform comparison
would use mvnd on both Windows and Mac and ordinary Maven baselines on both,
not Windows mvnd versus Mac wrapper. Full-HOBL Mac benefit and the platform gap
are unknown; no assumption is made that Mac benefits less.

## Reproduction protocol and remaining qualification

The protocol below describes the boundaries and future independently allocated
checks; it does not request another benchmark or imply missing coverage passed.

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

The accepted result above is one local Windows ARM64 cohort. It does not
establish macOS/cloud benefit, physical-DUT generality, pure compiler/PowerShell
attribution, or full CI/hosted lifecycle parity.
