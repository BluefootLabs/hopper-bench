# Cross-Framework Benchmark Methodology

This repository implements the five-framework evidence lane requested by
internal Hopper safety-review item **D4** ("Benchmark suite across frameworks"). D4 is
not closed until a clean committed run has produced and retained a publishable
archive. This document describes the current runner exactly.

## Goals

1. **Same toolchain.** Every framework is compiled with the same host Rust and
   standalone SBF builder in a given run.
2. **Same optimization settings.** The release wrapper overrides every fixture
   to `opt-level=3`, `lto=false`, `codegen-units=1`, and
   `overflow-checks=false`, including Hopper. All five fixtures emit a Rust
   library alongside the deployable `cdylib`; `cargo-build-sbf` rejects its
   `--lto` mode for that crate configuration. These normalized settings are
   benchmark-only and are not claimed to be each project's default profile.
3. **Equivalent tested behavior.** Every reported cell has the same accounts,
   instruction data, successful effects, and required failure behavior.
   Frameworks may implement the contract idiomatically. A missing workload is
   `null` / `n/a`, never a synthesized substitute.
4. **Real compiled SBF artifacts.** Mollusk executes the exact `.so` files
   hashed into the evidence archive. This lane is not a Mainnet or
   public-cluster deployment claim.
5. **Equivalent PDA work.** All five programs run under the same program ID and
   use the same user seeds. PDA bump-search cost depends on the program ID, so
   using different IDs would invalidate a CU comparison.

## Frameworks measured

| Framework | Current fixture | Source pin | Release gate |
|---|---|---|---|
| **Hopper** | `$hopper_root/target/deploy/hopper_parity_vault.so` | Exact Hopper commit in `build-provenance.json` | Required baseline |
| **Pinocchio** | `target/deploy/pinocchio_vault.so` | crates.io Pinocchio 0.11.2 and system 0.6.1 checksums in `competitors.lock` | Required |
| **Quasar** | `quasar-vault-current/target/deploy/quasar_vault_current.so` | Quasar 0.1.0 source revision in `competitors.lock` | Required |
| **Anchor v2** | `anchor-v2-vault/target/deploy/anchor_v2_vault.so` | Unpublished Anchor v2 alpha revision in `competitors.lock` | Required |
| **Star Frame** | `star-frame-vault/target/deploy/star_frame_vault.so` | Star Frame 0.30.0 revision in `competitors.lock` | Required |

The Pinocchio fixture is an in-tree raw-substrate baseline built directly
against `pinocchio = "=0.11.2"` and `pinocchio-system = "=0.6.1"`. It is not
the older third-party "Pinocchio-style" sample. Partial runs remain useful for
fixture development, but `run-current-matrix.ps1` passes `--require-all` and
makes a missing framework or binary a hard failure.

## Shared vault contract

The common measured contract is `deposit` and `withdraw`. All five fixtures
must implement both. Hopper and raw Pinocchio additionally implement
`authorize`, its missing-signature path, and `counter_access`; the other three
report those fields as `null`. Therefore only deposit and withdraw are five-way
CU comparisons.

| Instruction | Behavior | Accounts |
|---|---|---|
| `authorize` | Require the signing user and the canonical vault PDA; do not mutate | `[user (signer, mut), vault (mut)]` |
| `counter_access` | Validate stored authority and increment a checked `u64` counter | `[user (signer, mut), vault (mut)]` |
| `deposit` | Move an exact lamport amount from user to vault via system CPI | `[user (signer, mut), vault (mut), system_program]` |
| `withdraw` | Move an exact lamport amount from program-owned vault to user | `[user (signer, mut), vault (mut)]` |

The extended counter state, used only by Hopper and raw Pinocchio, is a 40-byte
body:

```text
#[repr(C)]
struct Vault {
    authority: [u8; 32],
    counter: u64, // little-endian
}
```

The common deposit and withdraw fixtures use each framework's unchecked-account
role for a zero-data vault PDA; they do not benchmark account serialization.
Deposits still use each framework's public safe system-transfer CPI surface,
including its borrow and account-meta validation. The pinned Anchor v2 alpha
fixture uses explicit one-byte **instruction** discriminators, matching the
other four fixtures. The legacy Anchor comparator is outside this matrix.

## Measured rows and parity probes

Each successful CU row is executed against 8 deterministic shared user seeds.
The runner reports the integer mean and creates a new Mollusk instance per case,
so no VM or account state is carried between samples.

| Row | Framework coverage | What it exercises |
|---|---|---|
| `deposit` | All five | Signer and writable validation, PDA validation, system transfer CPI, exact balance effects |
| `withdraw` | All five | Signer and writable validation, PDA validation, direct lamport mutation, exact balance effects |
| `authorize` | Hopper and Pinocchio | Signer, writable, and PDA validation without mutation |
| `authorize_missing_signature` | Hopper and Pinocchio | Early failed signer validation without mutation |
| `counter_access` | Hopper and Pinocchio | Stored authority validation and checked counter increment |

Every fixture also runs six unmeasured parity probes: unsigned deposit,
unsigned withdraw, wrong-PDA deposit, wrong-PDA withdraw, deposit with a
substituted system-program account, and a withdrawal exceeding the vault's
balance. The overdraw probe makes both signer and vault program-owned and picks
balance-preserving double-wrap values, isolating checked arithmetic from the
runtime's external-account and total-balance guards. Each probe must fail with
unchanged balances. A failure aborts report generation, so a fixture cannot
appear faster by omitting one of these contract checks or using
wrapping/unchecked balance arithmetic.

Hopper's segment-write, lifecycle, large-account scan, and foreign-field
workloads live in other benchmark targets. They are not five-way comparisons
and must not be presented as if competitor fixtures executed them.

## Outputs

For every supported row, the runner records Mollusk's
`compute_units_consumed`. It also records each binary's byte size and SHA-256
digest. The JSON and CSV report Hopper-relative deltas as
`framework_cu - hopper_cu`; positive values mean the comparator consumed more
CU in this fixture.

The runner does not currently emit stack-frame measurements, public-cluster
latency, or throughput. Those must not be inferred from this report.

## Pinning and provenance

| Component | Where pinned |
|---|---|
| Host Rust | `rust-toolchain.toml` (`1.96.0`), immutable GitHub Action, and version in `build-provenance.json` |
| SBF builder and platform tools | `competitors.lock` pins `cargo-build-sbf 4.1.0`, platform-tools `v1.54`, and its Rust `1.89.0-dev`; the wrapper installs the pinned tools, executes their `rustc --version`, rejects any different component, and records both outputs in provenance |
| CI execution image | `ubuntu-24.04` plus GitHub `ImageOS` and `ImageVersion` in provenance |
| Normalized release profile | Fixed wrapper overrides and provenance |
| Mollusk/runtime | Root `Cargo.lock` (`mollusk-svm 0.15.0`, Agave/SVM 4.2.1 execution crates) |
| Git competitors | Exact fixture manifest revisions and nested Cargo lockfiles |
| Pinocchio | Exact crates.io versions and checksums in root `Cargo.lock` and `competitors.lock` |

The workspace lock also contains Mollusk 0.10.3 for separate legacy runners;
that version is not in `framework-vault-bench`'s dependency graph. The release
wrapper verifies the five-way runner's direct pins, the checksums of its
Mollusk 0.15 and Agave/SVM execution packages, and the active Rust version. It
also verifies that every pinned runtime package is reachable from the live
`framework-vault-bench` Cargo tree and archives that tree, so an unused stale
lockfile record cannot satisfy the gate.

The wrapper fails before building if `rust-toolchain.toml`, the active SBF
builder/platform-tools pair, runner, or fixture
manifests, human-readable pins, and Cargo lockfiles disagree. Release mode also
requires both repositories to be clean, the output directory to be empty, and
all five expected `.so` files to be absent before the run. Every binary must
then be created after a pre-build
marker. Diagnostic and cached-artifact modes are always non-publishable.

The evidence bundle contains:

- JSON and CSV measurements;
- build provenance, repository commits, tool versions, normalized profile,
  exact build commands, and the resolved runner dependency tree;
- the runner, wrapper, workflow, fixture sources, and all relevant Cargo
  lockfiles;
- the exact five measured `.so` files; and
- a relative-path SHA-256 manifest.

The wrapper creates `framework-vault-evidence.zip` and a separate `.sha256`
checksum. The manual GitHub workflow retains the entire output directory.

## Running the strict matrix

```powershell
./run-current-matrix.ps1 `
  -HopperRoot ../Hopper-Solana-Zero-copy-State-Framework `
  -OutDir results/framework-vaults-current-YYYY-MM-DD
```

Use a new output directory for every release candidate. For local investigation
only, `-Diagnostic` permits dirty trees and existing output; `-NoBuild` is
accepted only with `-Diagnostic`. Both produce `publishable: false`.

The older `compare-framework-vaults.ps1` and Docker-backed targets are legacy
development tools. They do not produce this strict five-way evidence archive,
and a devnet run from those tools must be labelled separately.

## Adding a framework

1. Implement the common vault contract in an idiomatic fixture.
2. Add the binary to `ProgramSpec` in `framework-vault-bench/src/main.rs`.
3. Add its locked build and source snapshot to `run-current-matrix.ps1`.
4. Record the consumed Git revision or registry checksum in
   `competitors.lock`, and teach the wrapper to verify it.
5. Pass all successful effects and all six rejection probes before comparing
   CU.

## Interpreting results

The report is evidence for these exact fixtures, pins, inputs, and toolchain. It
is not a universal ranking of the frameworks. Any toolchain or fixture revision
requires a new clean archive; historical deltas must not be carried forward as
current results.
