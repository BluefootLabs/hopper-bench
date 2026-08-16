# Five-framework vault evidence, 2026-08-16

This directory retains the exact output of the strict five-framework matrix run
completed on 2026-08-16. The run is publishable benchmark evidence for these exact
fixtures and inputs: `build-provenance.json` records `publishable: true`,
`diagnostic: false`, clean source trees at both gates, no pre-existing SBF
artifacts, and five fresh builds after the run marker.

This README was added when the output was curated into Git. It is not part of
the checksummed ZIP or its internal manifest. The original output files are
preserved byte-for-byte beside it.

## Exact results

Each CU value is the integer mean of 8 deterministic Mollusk samples. Positive
deltas mean that the comparator consumed more CU than Hopper.

| Framework | Deposit CU | Deposit delta | Withdraw CU | Withdraw delta | Binary bytes |
|---|---:|---:|---:|---:|---:|
| Hopper | 1,578 | 0 | 424 | 0 | 9,032 |
| Pinocchio | 3,697 | +2,119 | 2,542 | +2,118 | 7,512 |
| Quasar | 1,755 | +177 | 593 | +169 | 5,784 |
| Anchor v2 | 1,785 | +207 | 615 | +191 | 6,432 |
| Star Frame | 3,837 | +2,259 | 2,624 | +2,200 | 83,216 |

Hopper and Pinocchio also implement the non-five-way validation rows:

| Framework | Authorize CU | Missing-signature CU | Counter-access CU |
|---|---:|---:|---:|
| Hopper | 359 | 67 | 481 |
| Pinocchio | 2,507 | 48 | 2,535 |

All five fixtures used program ID
`33333333333333333333333333333333333333333333`. Each passed all six required
failure probes, for 30 of 30 successful rejection gates.

## Provenance

- Hopper commit: `8696640aad613b081c66e77f13ff679c6d4d1967`
- hopper-bench commit: `af5bc95961a8a8b807a194a7d9fd1cd1249393c5`
- Host Rust: `1.96.0`
- SBF builder: `cargo-build-sbf 4.1.0`
- Platform tools: `v1.54`, with SBF Rust `1.89.0-dev`
- Mollusk runner: `0.15.0`, with the pinned Agave/SVM 4.2.1 execution graph
- ZIP SHA-256: `c64af2460bcbfc0a9a3b8e5a7d8ecdbaa73ff34b7b5d20b0f17e89e44a84f747`

The machine-readable sources of truth are
[`build-provenance.json`](build-provenance.json),
[`vault-framework-comparison.json`](vault-framework-comparison.json), and the
bundle's [`evidence-manifest.json`](evidence-bundle-20260816T125449Z/evidence-manifest.json).
The archive checksum can be checked with:

```bash
sha256sum -c framework-vault-evidence.zip.sha256
```

This is a same-behavior, compiled-SBF fixture comparison. It is not a Mainnet
deployment, public-cluster latency result, throughput result, or universal
framework ranking. The historical primitive budgets in `cu_baselines.toml`
remain separately marked for a pinned Hopper 0.3 refresh.
