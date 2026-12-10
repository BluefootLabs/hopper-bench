# hopper-bench

Compute-unit benchmarks and regression baselines for Hopper.

This repository is the separate benchmark product for the main Hopper framework
repo:

https://github.com/BluefootLabs/Hopper-Solana-Zero-copy-State-Framework

## Status

> **Clean current-matrix evidence retained.** The strict 2026-08-16 vault run is
> publishable evidence for its exact five fixtures, pins, toolchain, and shared
> Mollusk scenarios. Its checksummed archive and full provenance are checked in under
> `evidence/framework-vaults-current-2026-08-16`.

This status applies only to the current five-framework vault matrix. The
historical primitive budgets in `cu_baselines.toml` still require a pinned
Hopper 0.3 refresh before they support current publication claims.

The main Hopper framework crates were folded back into the main repo. This repo
stays separate because the benchmark lab has a different lifecycle, dependencies,
and CI surface.

## Layout

| Path | Purpose |
|---|---|
| `cu_baselines.toml` | Historical primitive CU budgets; the file is explicitly marked for a pinned 0.3 refresh before publication. |
| `hopper-bench` | On-chain primitive benchmark program. |
| `framework-vault-bench` | Shared Mollusk runner for cross-framework vault scenarios. |
| `pinocchio-vault` | In-tree Anza Pinocchio baseline. |
| `anchor-v2-vault` | Unpublished Anchor v2 alpha same-behavior fixture. |
| `quasar-vault-current` | Pinned Quasar `0.1.0-release` branch snapshot; beta, unaudited, and not a public release. |
| `star-frame-vault` | Star Frame 0.30 same-behavior fixture. |
| `anchor-vault` | Legacy opt-in Anchor comparator. |
| `competitors.lock` | Exact source revisions for the current matrix. |
| `.github/workflows/current-framework-matrix.yml` | Manual clean-run evidence and archive lane. |
| `evidence/framework-vaults-current-2026-08-16` | Retained publishable five-framework report, provenance, binaries, manifest, and checksummed ZIP. |
| `lazy-dispatch-vault` | Hopper eager vs lazy entrypoint benchmark. |
| `docker` | Local validator docker-compose setup. |
| `measure.sh` / `measure.ps1` | Local benchmark wrappers. |
| `run-bench-docker.sh` / `run-bench-docker.ps1` | Docker-backed benchmark runners. |

## Running locally

### Docker validator

```powershell
# Windows
.\run-bench-docker.ps1
.\run-bench-docker.ps1 --no-build --out-dir results
```

```bash
# Linux / macOS / WSL
./run-bench-docker.sh
./run-bench-docker.sh --no-build --out-dir results
```

### Manual validator

```bash
solana-test-validator --reset
hopper profile bench
```

The thin wrappers `measure.sh` and `measure.ps1` delegate to
`hopper profile bench` when a local validator is already running. They resolve
the normal sibling Hopper checkout and pass this benchmark root explicitly;
set `HOPPER_ROOT` on Bash or `-HopperRoot` on PowerShell for another checkout.
The checked-in primitive budgets originate from 0.1 and are not current 0.3
publication evidence until this lane is rerun and reviewed.

## Current five-framework vault comparison

The release matrix builds Hopper, Pinocchio, a pinned Quasar beta branch
snapshot, an unpublished Anchor v2 alpha snapshot, and Star Frame with one SBF
toolchain and one normalized release profile. It then executes the same deposit
and withdraw contract under one Mollusk 0.15 runner backed by the Agave/SVM
4.2.1 execution crates.

The workspace still resolves Mollusk 0.10.3 for unrelated legacy benchmark
runners, but the five-framework runner's locked graph uses only Mollusk 0.15.0:

```powershell
.\run-current-matrix.ps1 `
  -HopperRoot D:\path\to\Hopper-Solana-Zero-copy-State-Framework `
  -OutDir results\framework-vaults-current-YYYY-MM-DD
```

The runner uses `--require-all`, so a missing framework is a hard failure. All
five execute under the same program ID, avoiding framework-dependent PDA bump
cost. The runner checks exact successful balances plus unsigned and wrong-PDA
rollback for both instructions, rejects a substituted system program on
deposit, and requires an overdrawn withdrawal to fail without mutation.
Deposits use each framework's public safe system-transfer CPI surface. Reports
include binary SHA-256 digests and
exact consumed source revisions; the wrapper adds toolchains, normalized build
profile, repository commits, clean-tree provenance, and exact build commands.
`competitors.lock` also hard-pins `cargo-build-sbf 4.1.0`, platform-tools
`v1.54`, and its Rust `1.89.0-dev`; the wrapper executes the installed SBF
compiler directly, so a different local or CI builder cannot produce
publishable evidence.

### Verified clean run, 2026-08-16

The retained run used Hopper commit
`8696640aad613b081c66e77f13ff679c6d4d1967` and hopper-bench commit
`af5bc95961a8a8b807a194a7d9fd1cd1249393c5`. Provenance records both trees as
clean at the start and end, all expected binaries absent before building, five
fresh builds, `publishable: true`, and `diagnostic: false`.

| Framework | Deposit CU | Delta vs Hopper | Withdraw CU | Delta vs Hopper | Binary bytes |
|---|---:|---:|---:|---:|---:|
| Hopper | 1,578 | 0 | 424 | 0 | 9,032 |
| Pinocchio | 3,697 | +2,119 | 2,542 | +2,118 | 7,512 |
| Quasar | 1,755 | +177 | 593 | +169 | 5,784 |
| Anchor v2 | 1,785 | +207 | 615 | +191 | 6,432 |
| Star Frame | 3,837 | +2,259 | 2,624 | +2,200 | 83,216 |

Each value is the integer mean of 8 deterministic samples. All five binaries
used the same program ID and passed all six rejection probes, for 30 of 30
gates. The exact report and caveats are in the
[retained evidence README](evidence/framework-vaults-current-2026-08-16/README.md).
The evidence ZIP has SHA-256
`c64af2460bcbfc0a9a3b8e5a7d8ecdbaa73ff34b7b5d20b0f17e89e44a84f747`.

The evidence archive contains the reports, hash manifest, build marker, runner,
resolved runner dependency tree, wrapper, workflow, fixture sources, relevant
Cargo lockfiles, and all five measured `.so` files. A separate `.sha256`
sidecar binds the ZIP.

The default command is fail-closed: both source trees must be clean, the output
directory and expected artifacts must start empty, all five artifacts must be
built after the run marker, and every behavior assertion must pass. `-NoBuild`
is accepted only together with `-Diagnostic`. Dirty or cached-artifact
investigations remain possible without being mislabeled as publication evidence:

```powershell
.\run-current-matrix.ps1 `
  -HopperRoot D:\path\to\Hopper-Solana-Zero-copy-State-Framework `
  -OutDir results\diagnostic `
  -NoBuild `
  -Diagnostic
```

The manual `Current five-framework matrix` GitHub workflow remains the clean
reproduction lane and retains each complete output directory as a workflow
artifact. The verified 2026-08-16 output is also tracked in this repository.

## Legacy partial comparison

The older comparison wrapper builds the in-tree Hopper and Pinocchio parity targets and
runs them under one Mollusk harness. Quasar is optional and requires an explicit
local checkout root. Anchor is also opt-in: pass an external root with
`-AnchorRoot`, or pass `-IncludeAnchor` to use this repo's in-tree Anchor
comparator.

```powershell
# Minimal: Hopper vs Pinocchio only.
.\compare-framework-vaults.ps1

# Include Quasar from a local checkout.
.\compare-framework-vaults.ps1 -HopperRoot d:\tmp\Hopper-Solana-Zero-copy-State-Framework -QuasarRoot d:\tmp\quasar

# Include Quasar plus the in-tree Anchor comparator.
.\compare-framework-vaults.ps1 -HopperRoot d:\tmp\Hopper-Solana-Zero-copy-State-Framework -QuasarRoot d:\tmp\quasar -IncludeAnchor
```

The benchmark flow:

- builds the Hopper parity vault from the main Hopper checkout,
- builds the in-tree `pinocchio-vault`,
- optionally builds Quasar and explicitly requested Anchor comparators,
- runs shared deterministic user seed cases,
- writes JSON and CSV metrics under `results/framework-vaults`.

Quasar's upstream `examples/vault` currently implements only `deposit` and
`withdraw`; validation-only columns are emitted as `null` / blank for Quasar
instead of being synthesized by the harness.

See [METHODOLOGY.md](METHODOLOGY.md) for scenario details and [AUDIT.md](AUDIT.md)
for the benchmark-audit notes that were moved with this repo.

## License

MIT OR Apache-2.0, matching Hopper.
