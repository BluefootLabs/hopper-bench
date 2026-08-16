param(
    [string]$HopperRoot = (Join-Path $PSScriptRoot "../Hopper-Solana-Zero-copy-State-Framework")
)

$ErrorActionPreference = "Stop"
$hopper = (Resolve-Path -LiteralPath $HopperRoot).Path
$manifest = Join-Path $hopper "Cargo.toml"

$arguments = @(
    "run", "--manifest-path", $manifest, "-p", "hopper-cli", "--locked", "--",
    "profile", "bench", "--bench-root", $PSScriptRoot
) + $args
& cargo @arguments
exit $LASTEXITCODE
