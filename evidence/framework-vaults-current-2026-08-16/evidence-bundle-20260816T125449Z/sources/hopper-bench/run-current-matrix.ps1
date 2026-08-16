param(
    [string]$HopperRoot = "../Hopper-Solana-Zero-copy-State-Framework",
    [string]$OutDir = "results/framework-vaults-current",
    [string]$ArchivePath = "",
    [switch]$NoBuild,
    [switch]$Diagnostic
)

$ErrorActionPreference = "Stop"

function Join-PortablePath([string]$Root, [string]$RelativePath) {
    $joined = $Root
    foreach ($part in ($RelativePath -split '[\\/]')) {
        if (-not [string]::IsNullOrWhiteSpace($part)) {
            $joined = Join-Path $joined $part
        }
    }
    return $joined
}

function Get-DirectoryPrefix([string]$Path) {
    $separators = [char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    return [IO.Path]::GetFullPath($Path).TrimEnd($separators) + [IO.Path]::DirectorySeparatorChar
}

$pathComparison = if ([IO.Path]::DirectorySeparatorChar -eq '\') {
    [StringComparison]::OrdinalIgnoreCase
} else {
    [StringComparison]::Ordinal
}
$benchRoot = $PSScriptRoot
$hopper = (Resolve-Path -LiteralPath $HopperRoot).Path
$output = if ([IO.Path]::IsPathRooted($OutDir)) { $OutDir } else { Join-Path $benchRoot $OutDir }
$archive = if ([string]::IsNullOrWhiteSpace($ArchivePath)) {
    Join-Path $output "framework-vault-evidence.zip"
} elseif ([IO.Path]::IsPathRooted($ArchivePath)) {
    $ArchivePath
} else {
    Join-Path $benchRoot $ArchivePath
}
$outputFullPrefix = Get-DirectoryPrefix $output
$archiveFullPath = [IO.Path]::GetFullPath($archive)

if (-not $Diagnostic -and -not $archiveFullPath.StartsWith($outputFullPrefix, $pathComparison)) {
    throw "Release ArchivePath must be inside OutDir so archive creation cannot dirty a source tree after the clean-tree gate."
}
if (-not $Diagnostic -and ((Test-Path -LiteralPath $archive) -or (Test-Path -LiteralPath "$archive.sha256"))) {
    throw "Release benchmark refused to overwrite an existing archive or checksum: $archive"
}

function Get-TreeStatus([string]$Root) {
    $status = @(& git -C $Root status --porcelain=v1 --untracked-files=all)
    if ($LASTEXITCODE -ne 0) {
        throw "failed to read Git status for $Root"
    }
    return ($status -join "`n").Trim()
}

function Get-RequiredCommit([string]$Root) {
    $head = ((& git -C $Root rev-parse --verify HEAD) -join "`n").Trim()
    if ($LASTEXITCODE -ne 0 -or $head -notmatch '^[0-9a-fA-F]{40,64}$') {
        throw "failed to resolve a full Git commit for $Root"
    }
    return $head.ToLowerInvariant()
}

function Get-RequiredHash([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "required evidence file is missing: $Path"
    }
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

function Get-ZipEntryHash([object]$Entry) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = $Entry.Open()
    try {
        $digest = $sha.ComputeHash($stream)
        return ([BitConverter]::ToString($digest)).Replace('-', '').ToLowerInvariant()
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
}

function Get-SimpleTomlValue([string]$Path, [string]$Section, [string]$Key) {
    $currentSection = ""
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*\[([^]]+)\]\s*$') {
            $currentSection = $Matches[1]
            continue
        }
        $keyPattern = '^\s*' + [regex]::Escape($Key) + '\s*=\s*"([^"]*)"\s*$'
        if ($currentSection -eq $Section -and $line -match $keyPattern) {
            return $Matches[1]
        }
    }
    throw "missing [$Section].$Key in $Path"
}

function Assert-FileContainsLiteral([string]$Path, [string]$Value) {
    $contents = Get-Content -LiteralPath $Path -Raw
    if (-not $contents.Contains($Value)) {
        throw "pin mismatch: $Path does not contain required value $Value"
    }
}

function Assert-CargoLockPackage(
    [string]$Path,
    [string]$Package,
    [string]$Version,
    [string]$Checksum = ""
) {
    $contents = Get-Content -LiteralPath $Path -Raw
    $pattern = '(?ms)^\[\[package\]\]\r?\nname = "' + [regex]::Escape($Package) +
        '"\r?\nversion = "' + [regex]::Escape($Version) + '".*?(?=^\[\[package\]\]|\z)'
    $record = [regex]::Match($contents, $pattern)
    if (-not $record.Success) {
        throw "lock mismatch: $Path does not resolve $Package $Version"
    }
    if (-not [string]::IsNullOrWhiteSpace($Checksum) -and -not $record.Value.Contains("checksum = `"$Checksum`"")) {
        throw "lock mismatch: $Path does not resolve the recorded checksum for $Package $Version"
    }
}

function Assert-CargoTreePackage(
    [string[]]$Tree,
    [string]$Package,
    [string]$Version
) {
    $pattern = '^' + [regex]::Escape($Package) + ' v' + [regex]::Escape($Version) + '(?: \(\*\))?$'
    if (@($Tree | Where-Object { $_ -match $pattern }).Count -eq 0) {
        throw "active framework-vault-bench graph does not reach $Package $Version"
    }
}

function Copy-EvidenceFile(
    [string]$Source,
    [string]$BundleRoot,
    [string]$RelativeDestination
) {
    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
        throw "required source snapshot file is missing: $Source"
    }
    $destination = Join-PortablePath $BundleRoot $RelativeDestination
    $destinationParent = Split-Path -Parent $destination
    New-Item -ItemType Directory -Force -Path $destinationParent | Out-Null
    Copy-Item -LiteralPath $Source -Destination $destination -Force
    return $destination
}

$pinsPath = Join-Path $benchRoot "competitors.lock"
$expectedHostRust = Get-SimpleTomlValue $pinsPath "toolchain" "host_rust"
$expectedCargoBuildSbf = Get-SimpleTomlValue $pinsPath "toolchain" "cargo_build_sbf"
$expectedPlatformTools = Get-SimpleTomlValue $pinsPath "toolchain" "platform_tools"
$expectedSbfRust = Get-SimpleTomlValue $pinsPath "toolchain" "sbf_rust"
$anchorRepository = Get-SimpleTomlValue $pinsPath "anchor_v2" "repository"
$anchorRevision = Get-SimpleTomlValue $pinsPath "anchor_v2" "revision"
$anchorVersion = Get-SimpleTomlValue $pinsPath "anchor_v2" "source_version"
$anchorStatus = Get-SimpleTomlValue $pinsPath "anchor_v2" "status"
$quasarRepository = Get-SimpleTomlValue $pinsPath "quasar" "repository"
$quasarRevision = Get-SimpleTomlValue $pinsPath "quasar" "revision"
$quasarVersion = Get-SimpleTomlValue $pinsPath "quasar" "source_version"
$starRepository = Get-SimpleTomlValue $pinsPath "star_frame" "repository"
$starRevision = Get-SimpleTomlValue $pinsPath "star_frame" "revision"
$starVersion = Get-SimpleTomlValue $pinsPath "star_frame" "source_version"
$pinocchioSource = Get-SimpleTomlValue $pinsPath "pinocchio" "source"
$pinocchioPackage = Get-SimpleTomlValue $pinsPath "pinocchio" "package"
$pinocchioVersion = Get-SimpleTomlValue $pinsPath "pinocchio" "version"
$pinocchioChecksum = Get-SimpleTomlValue $pinsPath "pinocchio" "checksum"
$pinocchioSystemPackage = Get-SimpleTomlValue $pinsPath "pinocchio" "system_package"
$pinocchioSystemVersion = Get-SimpleTomlValue $pinsPath "pinocchio" "system_version"
$pinocchioSystemChecksum = Get-SimpleTomlValue $pinsPath "pinocchio" "system_checksum"

if ($pinocchioSource -ne "crates.io" -or $pinocchioPackage -ne "pinocchio" -or $pinocchioSystemPackage -ne "pinocchio-system") {
    throw "competitors.lock must identify the crates.io pinocchio and pinocchio-system packages"
}

# Fail before building if the human-readable pins and Cargo's actual inputs
# disagree. This prevents a stale competitors.lock from lending false
# provenance to a newer dependency resolution.
$anchorManifest = Join-PortablePath $benchRoot "anchor-v2-vault/Cargo.toml"
$anchorLock = Join-PortablePath $benchRoot "anchor-v2-vault/Cargo.lock"
$quasarManifest = Join-PortablePath $benchRoot "quasar-vault-current/Cargo.toml"
$quasarLock = Join-PortablePath $benchRoot "quasar-vault-current/Cargo.lock"
$starManifest = Join-PortablePath $benchRoot "star-frame-vault/Cargo.toml"
$starLock = Join-PortablePath $benchRoot "star-frame-vault/Cargo.lock"
$workspaceManifest = Join-Path $benchRoot "Cargo.toml"
$workspaceLock = Join-Path $benchRoot "Cargo.lock"
$runnerManifest = Join-PortablePath $benchRoot "framework-vault-bench/Cargo.toml"
$rustToolchainPath = Join-Path $benchRoot "rust-toolchain.toml"
$declaredHostRust = Get-SimpleTomlValue $rustToolchainPath "toolchain" "channel"
$runnerRuntimePins = @(
    [ordered]@{ package = "mollusk-svm"; version = "0.15.0"; checksum = "7926024cefb20fe555c34ccf66ab3e9e8fd407e8399149ce386b86999c967253" },
    [ordered]@{ package = "mollusk-svm-error"; version = "0.15.0"; checksum = "2566d4c2c6c4aa51b95d70d71fdd2a2d8519d2bb790356d11f2d13608c2f2a0e" },
    [ordered]@{ package = "mollusk-svm-result"; version = "0.15.0"; checksum = "d466fd9a244ca531289a707ae68e9720b1fbbb87989ee4e859f3e848c3561806" },
    [ordered]@{ package = "solana-account"; version = "4.3.1"; checksum = "385cad928d576683db3afef1b88d00a31a7126cc9f6f3f0c9f6b2d181437f53c" },
    [ordered]@{ package = "solana-address"; version = "2.6.1"; checksum = "39c93e262f671bf402e1040e4a7e40b05d81da5956c7681948c975a0997517bb" },
    [ordered]@{ package = "solana-instruction"; version = "3.4.0"; checksum = "37ebb0ffd19263051bc3f683fcc086134b8ff23af894dcb63f7563c7137b42f1" },
    [ordered]@{ package = "solana-pubkey"; version = "4.2.1"; checksum = "6ab5a422939ca3b81180f79c87f43600728e4c5513d6034902675f96df25d033" },
    [ordered]@{ package = "solana-bpf-loader-program"; version = "4.2.1"; checksum = "fba6be8c60af6076de7e40e54a0ad9d88ad5f7004ecf9be5e93d296dd9b0cbe3" },
    [ordered]@{ package = "solana-program-runtime"; version = "4.2.1"; checksum = "99a3895314c34396758131a8af156944453ebe18e70d2a5cde67eec899df48a1" },
    [ordered]@{ package = "solana-compute-budget"; version = "4.2.1"; checksum = "508ef8407ce095d146830943bab8dccbbc6d581615e1de8d449565d16eae3aff" },
    [ordered]@{ package = "solana-svm-feature-set"; version = "4.2.1"; checksum = "bda42b13c4748e47af89010e16a4391e1901be860beb93eedc0ccab66795fe50" },
    [ordered]@{ package = "solana-transaction-context"; version = "4.2.1"; checksum = "855e7e2bf38f3a8e18c9dc1f2a4d2fd947f52c81f4e3b73077a3827582be6e03" },
    [ordered]@{ package = "solana-system-program"; version = "4.2.1"; checksum = "ba583e7a473426fab4c0b17fde848a6bb798b1ede5a14c4f13a3494a2e748fc6" },
    [ordered]@{ package = "solana-syscalls"; version = "4.2.1"; checksum = "6976ef46df8e2fd9ce7cc6396a6cf29bcc37c882def849e7d6bc48bd621c88f8" },
    [ordered]@{ package = "solana-sbpf"; version = "0.21.1"; checksum = "d777d7a89267dd133e985113c7e7f820fb7cfd9123a4a350cf8b39ebae1920bc" }
)

if ($declaredHostRust -ne $expectedHostRust) {
    throw "rust-toolchain.toml must pin host Rust $expectedHostRust, found $declaredHostRust"
}
$activeRustc = ((& rustc --version) -join "`n").Trim()
if ($LASTEXITCODE -ne 0 -or -not $activeRustc.StartsWith("rustc $declaredHostRust ", [StringComparison]::Ordinal)) {
    throw "active host Rust does not match rust-toolchain.toml: expected $declaredHostRust, got $activeRustc"
}
$activeBuildSbf = @(& cargo build-sbf --version)
if (
    $LASTEXITCODE -ne 0 -or
    $activeBuildSbf.Count -lt 2 -or
    $activeBuildSbf[0].Trim() -cne "cargo-build-sbf $expectedCargoBuildSbf" -or
    $activeBuildSbf[1].Trim() -cne "platform-tools $expectedPlatformTools"
) {
    throw "active SBF builder does not match competitors.lock: expected cargo-build-sbf $expectedCargoBuildSbf / platform-tools $expectedPlatformTools, got $($activeBuildSbf -join ' / ')"
}
& cargo build-sbf --install-only --tools-version $expectedPlatformTools
if ($LASTEXITCODE -ne 0) {
    throw "failed to install pinned platform-tools $expectedPlatformTools"
}
$activeBuildSbf = @(& cargo build-sbf --version)
if (
    $LASTEXITCODE -ne 0 -or
    $activeBuildSbf.Count -lt 2 -or
    $activeBuildSbf.Count -gt 3 -or
    $activeBuildSbf[0].Trim() -cne "cargo-build-sbf $expectedCargoBuildSbf" -or
    $activeBuildSbf[1].Trim() -cne "platform-tools $expectedPlatformTools"
) {
    throw "installed SBF builder does not match competitors.lock: expected cargo-build-sbf $expectedCargoBuildSbf / platform-tools $expectedPlatformTools, got $($activeBuildSbf -join ' / ')"
}
$userProfile = if (-not [string]::IsNullOrWhiteSpace($env:HOME)) {
    $env:HOME
} elseif (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
    $env:USERPROFILE
} else {
    [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
}
$platformRustcName = if ([IO.Path]::DirectorySeparatorChar -eq '\') { "rustc.exe" } else { "rustc" }
$platformRustc = Join-PortablePath $userProfile ".cache/solana/$expectedPlatformTools/platform-tools/rust/bin/$platformRustcName"
if (-not (Test-Path -LiteralPath $platformRustc -PathType Leaf)) {
    throw "pinned platform-tools Rust compiler is missing: $platformRustc"
}
$activeSbfRustc = ((& $platformRustc --version) -join "`n").Trim()
if ($LASTEXITCODE -ne 0 -or $activeSbfRustc -cne "rustc $expectedSbfRust") {
    throw "platform-tools Rust does not match competitors.lock: expected $expectedSbfRust, got $activeSbfRustc"
}

Assert-FileContainsLiteral $anchorManifest "git = `"$anchorRepository`""
Assert-FileContainsLiteral $anchorManifest "rev = `"$anchorRevision`""
Assert-FileContainsLiteral $anchorLock "git+$anchorRepository`?rev=$anchorRevision#$anchorRevision"
Assert-CargoLockPackage $anchorLock "anchor-lang" $anchorVersion
Assert-FileContainsLiteral $quasarManifest "git = `"$quasarRepository`""
Assert-FileContainsLiteral $quasarManifest "rev = `"$quasarRevision`""
Assert-FileContainsLiteral $quasarLock "git+$quasarRepository`?rev=$quasarRevision#$quasarRevision"
Assert-CargoLockPackage $quasarLock "quasar-lang" $quasarVersion
Assert-FileContainsLiteral $starManifest "git = `"$starRepository`""
Assert-FileContainsLiteral $starManifest "rev = `"$starRevision`""
Assert-FileContainsLiteral $starLock "git+$starRepository`?rev=$starRevision#$starRevision"
Assert-CargoLockPackage $starLock "star_frame" $starVersion
Assert-FileContainsLiteral $workspaceManifest "pinocchio = { version = `"=$pinocchioVersion`""
Assert-FileContainsLiteral $workspaceManifest "pinocchio-system = `"=$pinocchioSystemVersion`""
Assert-FileContainsLiteral $anchorManifest "pinocchio = { version = `"=$pinocchioVersion`""
Assert-FileContainsLiteral $anchorManifest "pinocchio-system = `"=$pinocchioSystemVersion`""
Assert-CargoLockPackage $workspaceLock $pinocchioPackage $pinocchioVersion $pinocchioChecksum
Assert-CargoLockPackage $workspaceLock $pinocchioSystemPackage $pinocchioSystemVersion $pinocchioSystemChecksum
Assert-CargoLockPackage $anchorLock $pinocchioPackage $pinocchioVersion $pinocchioChecksum
Assert-CargoLockPackage $anchorLock $pinocchioSystemPackage $pinocchioSystemVersion $pinocchioSystemChecksum
Assert-FileContainsLiteral $runnerManifest "mollusk-svm = `"=0.15.0`""
Assert-FileContainsLiteral $runnerManifest "solana-account = `"=4.3.1`""
Assert-FileContainsLiteral $runnerManifest "solana-address = { version = `"=2.6.1`""
Assert-FileContainsLiteral $runnerManifest "solana-instruction = { version = `"=3.4.0`""
Assert-FileContainsLiteral $runnerManifest "solana-pubkey = `"=4.2.1`""
foreach ($runnerPin in $runnerRuntimePins) {
    Assert-CargoLockPackage $workspaceLock $runnerPin.package $runnerPin.version $runnerPin.checksum
}
$runnerDependencyTree = @(& cargo tree -p framework-vault-bench --locked --prefix none --format "{p}")
if ($LASTEXITCODE -ne 0 -or $runnerDependencyTree.Count -eq 0) {
    throw "failed to resolve the active framework-vault-bench dependency graph"
}
foreach ($runnerPin in $runnerRuntimePins) {
    Assert-CargoTreePackage $runnerDependencyTree $runnerPin.package $runnerPin.version
}

$hopperStatusBefore = Get-TreeStatus $hopper
$benchStatusBefore = Get-TreeStatus $benchRoot
if (-not $Diagnostic -and (-not [string]::IsNullOrWhiteSpace($hopperStatusBefore) -or -not [string]::IsNullOrWhiteSpace($benchStatusBefore))) {
    throw "Release benchmark refused dirty source. Commit both Hopper and hopper-bench, or pass -Diagnostic for a non-publishable run."
}
if ($NoBuild -and -not $Diagnostic) {
    throw "-NoBuild can only be used with -Diagnostic because cached binaries are not fresh release evidence."
}
if (Test-Path -LiteralPath $output -PathType Container) {
    $preexistingOutput = @(Get-ChildItem -LiteralPath $output -Force)
    if (-not $Diagnostic -and $preexistingOutput.Count -gt 0) {
        throw "Release benchmark refused a non-empty output directory. Choose a new -OutDir so stale evidence cannot enter the archive."
    }
}
New-Item -ItemType Directory -Force -Path $output | Out-Null
$runnerDependencyTreePath = Join-Path $output "framework-vault-bench.cargo-tree.txt"
($runnerDependencyTree -join [Environment]::NewLine) |
    Set-Content -LiteralPath $runnerDependencyTreePath -Encoding utf8

$fixtures = @(
    [ordered]@{ name = "hopper"; root = $hopper; manifest = "examples/hopper-parity-vault/Cargo.toml"; artifact = Join-PortablePath $hopper "target/deploy/hopper_parity_vault.so" },
    [ordered]@{ name = "pinocchio"; root = $benchRoot; manifest = "pinocchio-vault/Cargo.toml"; artifact = Join-PortablePath $benchRoot "target/deploy/pinocchio_vault.so" },
    [ordered]@{ name = "quasar"; root = $benchRoot; manifest = "quasar-vault-current/Cargo.toml"; artifact = Join-PortablePath $benchRoot "quasar-vault-current/target/deploy/quasar_vault_current.so" },
    [ordered]@{ name = "anchor-v2"; root = $benchRoot; manifest = "anchor-v2-vault/Cargo.toml"; artifact = Join-PortablePath $benchRoot "anchor-v2-vault/target/deploy/anchor_v2_vault.so" },
    [ordered]@{ name = "star-frame"; root = $benchRoot; manifest = "star-frame-vault/Cargo.toml"; artifact = Join-PortablePath $benchRoot "star-frame-vault/target/deploy/star_frame_vault.so" }
)

$preexistingArtifacts = @($fixtures | Where-Object { Test-Path -LiteralPath $_.artifact -PathType Leaf })
if (-not $Diagnostic -and $preexistingArtifacts.Count -gt 0) {
    $paths = ($preexistingArtifacts | ForEach-Object { $_.artifact }) -join "`n"
    throw "Release benchmark requires fresh checkout artifacts. Pre-existing binaries were found:`n$paths`nUse the clean GitHub workflow, or pass -Diagnostic for local investigation."
}

$normalizedReleaseProfile = [ordered]@{
    optLevel = 3
    lto = $false
    cargoBuildSbfLtoFlag = $false
    codegenUnits = 1
    overflowChecks = $false
    buildOverrideOptLevel = 3
    buildOverrideCodegenUnits = 1
    buildOverrideIncremental = $false
}
$env:CARGO_PROFILE_RELEASE_OPT_LEVEL = "3"
$env:CARGO_PROFILE_RELEASE_LTO = "false"
$env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "1"
$env:CARGO_PROFILE_RELEASE_OVERFLOW_CHECKS = "false"
$env:CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_OPT_LEVEL = "3"
$env:CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_CODEGEN_UNITS = "1"
$env:CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_INCREMENTAL = "false"

$buildMarker = Join-Path $output "matrix-build.started"
$buildMarkerValue = [ordered]@{
    schema = "hopper.framework-matrix-build-marker.v2"
    artifactsAbsent = $preexistingArtifacts.Count -eq 0
    diagnostic = [bool]$Diagnostic
    normalizedReleaseProfile = $normalizedReleaseProfile
    createdAt = [DateTime]::UtcNow.ToString("o")
}
$buildMarkerValue | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $buildMarker -Encoding utf8
$buildMarkerTime = (Get-Item -LiteralPath $buildMarker).LastWriteTimeUtc

$builds = @()
if (-not $NoBuild) {
    foreach ($fixture in $fixtures) {
        Write-Host "==> building $($fixture.name)" -ForegroundColor Cyan
        $watch = [Diagnostics.Stopwatch]::StartNew()
        & cargo build-sbf --manifest-path (Join-PortablePath $fixture.root $fixture.manifest) -- --locked
        if ($LASTEXITCODE -ne 0) { throw "SBF build failed for $($fixture.name)" }
        $watch.Stop()
        $builds += [ordered]@{
            framework = $fixture.name
            manifest = $fixture.manifest
            command = "cargo build-sbf --manifest-path <root>/$($fixture.manifest -replace '[\\/]', '/') -- --locked"
            elapsedMs = $watch.ElapsedMilliseconds
        }
    }
}

$artifactEvidence = @()
foreach ($fixture in $fixtures) {
    if (-not (Test-Path -LiteralPath $fixture.artifact -PathType Leaf)) {
        throw "SBF artifact is missing for $($fixture.name): $($fixture.artifact)"
    }
    $item = Get-Item -LiteralPath $fixture.artifact
    $fresh = -not $NoBuild -and $item.LastWriteTimeUtc -ge $buildMarkerTime
    $artifactEvidence += [ordered]@{
        framework = $fixture.name
        fileName = $item.Name
        bytes = $item.Length
        sha256 = Get-RequiredHash $item.FullName
        modifiedAt = $item.LastWriteTimeUtc.ToString("o")
        builtAfterRunMarker = $fresh
    }
}

$hopperCommit = Get-RequiredCommit $hopper
$benchmarkCommit = Get-RequiredCommit $benchRoot
$hopperRevisionLabel = if ([string]::IsNullOrWhiteSpace($hopperStatusBefore)) {
    $hopperCommit
} else {
    "$hopperCommit + uncommitted changes (diagnostic)"
}
$benchmarkRevisionLabel = if ([string]::IsNullOrWhiteSpace($benchStatusBefore)) {
    $benchmarkCommit
} else {
    "$benchmarkCommit + uncommitted changes (diagnostic)"
}
$sourceRevisions = [ordered]@{
    hopper = $hopperRevisionLabel
    pinocchio = "crates.io pinocchio $pinocchioVersion + pinocchio-system $pinocchioSystemVersion (checksums in competitors.lock); fixture $benchmarkRevisionLabel"
    quasar = "$quasarRevision ($quasarVersion); fixture $benchmarkRevisionLabel"
    "anchor-v2" = "$anchorRevision ($anchorStatus; source package $anchorVersion); fixture $benchmarkRevisionLabel"
    "star-frame" = "$starRevision ($starVersion); fixture $benchmarkRevisionLabel"
}

$runner = @(
    "run", "-p", "framework-vault-bench", "--release", "--locked", "--",
    "--hopper-root", $hopper,
    "--quasar-root", (Join-Path $benchRoot "quasar-vault-current"),
    "--anchor-v2-root", (Join-Path $benchRoot "anchor-v2-vault"),
    "--star-frame-root", (Join-Path $benchRoot "star-frame-vault"),
    "--out-dir", $output,
    "--require-all",
    "--hopper-source-revision", $sourceRevisions.hopper,
    "--pinocchio-source-revision", $sourceRevisions.pinocchio,
    "--quasar-source-revision", $sourceRevisions.quasar,
    "--anchor-v2-source-revision", $sourceRevisions["anchor-v2"],
    "--star-frame-source-revision", $sourceRevisions["star-frame"]
)
& cargo @runner
if ($LASTEXITCODE -ne 0) { throw "same-behavior framework runner failed" }

$reportPath = Join-Path $output "vault-framework-comparison.json"
$csvPath = Join-Path $output "vault-framework-comparison.csv"
$report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
$reportedProgramIds = @($report.benchmarks.program_id | Sort-Object -Unique)
if ($reportedProgramIds.Count -ne 1) {
    throw "benchmark report used different program IDs, which makes PDA bump-search CU incomparable"
}
foreach ($artifact in $artifactEvidence) {
    $metric = @($report.benchmarks | Where-Object framework -eq $artifact.framework)
    if ($metric.Count -ne 1) {
        throw "benchmark report did not contain exactly one $($artifact.framework) row"
    }
    if ($metric[0].binary_sha256 -ne $artifact.sha256) {
        throw "benchmark runner loaded a different $($artifact.framework) binary than the provenance gate hashed"
    }
    if ($metric[0].source_revision -ne $sourceRevisions[$artifact.framework]) {
        throw "benchmark report recorded the wrong source revision for $($artifact.framework)"
    }
    $parityChecks = @(
        $metric[0].unsigned_deposit_rejected,
        $metric[0].unsigned_withdraw_rejected,
        $metric[0].wrong_pda_deposit_rejected,
        $metric[0].wrong_pda_withdraw_rejected,
        $metric[0].wrong_system_program_deposit_rejected,
        $metric[0].overdraw_withdraw_rejected
    )
    if (@($parityChecks | Where-Object { -not $_ }).Count -gt 0) {
        throw "benchmark report contains a failed parity check for $($artifact.framework)"
    }
}

$hopperStatusAfter = Get-TreeStatus $hopper
$benchStatusAfter = Get-TreeStatus $benchRoot
$hopperClean = [string]::IsNullOrWhiteSpace($hopperStatusBefore) -and [string]::IsNullOrWhiteSpace($hopperStatusAfter)
$benchClean = [string]::IsNullOrWhiteSpace($benchStatusBefore) -and [string]::IsNullOrWhiteSpace($benchStatusAfter)
$allArtifactsFresh = @($artifactEvidence | Where-Object { -not $_.builtAfterRunMarker }).Count -eq 0
$publishable = $hopperClean -and $benchClean -and $allArtifactsFresh -and -not $NoBuild -and -not $Diagnostic

$provenance = [ordered]@{
    schema = "hopper.framework-matrix-provenance.v2"
    generatedAt = [DateTime]::UtcNow.ToString("o")
    publishable = $publishable
    diagnostic = [bool]$Diagnostic
    freshBuildRequired = -not $NoBuild
    artifactsAbsentBeforeBuild = $preexistingArtifacts.Count -eq 0
    normalizedReleaseProfile = $normalizedReleaseProfile
    sharedProgramId = $reportedProgramIds[0]
    cargoBuildSbf = ((& cargo build-sbf --version) -join "`n")
    sbfRustc = $activeSbfRustc
    rustc = ((& rustc --version --verbose) -join "`n")
    cargo = ((& cargo --version --verbose) -join "`n")
    powerShell = $PSVersionTable.PSVersion.ToString()
    operatingSystem = [Environment]::OSVersion.VersionString
    runnerOs = $env:RUNNER_OS
    runnerArch = $env:RUNNER_ARCH
    githubActionsImageOs = $env:ImageOS
    githubActionsImageVersion = $env:ImageVersion
    hopperCommit = $hopperCommit
    hopperTreeCleanAtStart = [string]::IsNullOrWhiteSpace($hopperStatusBefore)
    hopperTreeCleanAtEnd = [string]::IsNullOrWhiteSpace($hopperStatusAfter)
    benchmarkCommit = $benchmarkCommit
    benchmarkTreeCleanAtStart = [string]::IsNullOrWhiteSpace($benchStatusBefore)
    benchmarkTreeCleanAtEnd = [string]::IsNullOrWhiteSpace($benchStatusAfter)
    competitorPinsSha256 = Get-RequiredHash $pinsPath
    runnerDependencyGraphSha256 = Get-RequiredHash $runnerDependencyTreePath
    declaredHostRust = $declaredHostRust
    runnerRuntimePins = $runnerRuntimePins
    sourceRevisions = $sourceRevisions
    builds = $builds
    artifacts = $artifactEvidence
}
$provenancePath = Join-Path $output "build-provenance.json"
$provenance | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $provenancePath -Encoding utf8

if (-not $publishable -and -not $Diagnostic) {
    throw "Release benchmark evidence is not publishable: source must stay clean and every artifact must be built after the run marker."
}

$bundleName = "evidence-bundle-" + [DateTime]::UtcNow.ToString("yyyyMMddTHHmmssZ")
$bundleRoot = Join-Path $output $bundleName
New-Item -ItemType Directory -Force -Path $bundleRoot | Out-Null
$bundleFiles = @()
$bundleFiles += Copy-EvidenceFile $reportPath $bundleRoot "records\vault-framework-comparison.json"
$bundleFiles += Copy-EvidenceFile $csvPath $bundleRoot "records\vault-framework-comparison.csv"
$bundleFiles += Copy-EvidenceFile $provenancePath $bundleRoot "records\build-provenance.json"
$bundleFiles += Copy-EvidenceFile $buildMarker $bundleRoot "records\matrix-build.started"
$bundleFiles += Copy-EvidenceFile $runnerDependencyTreePath $bundleRoot "records\framework-vault-bench.cargo-tree.txt"

$sourceFiles = @(
    [ordered]@{ source = Join-Path $hopper "Cargo.toml"; destination = "sources\hopper\Cargo.toml" },
    [ordered]@{ source = Join-Path $hopper "Cargo.lock"; destination = "sources\hopper\Cargo.lock" },
    [ordered]@{ source = Join-PortablePath $hopper "examples/hopper-parity-vault/Cargo.toml"; destination = "sources\hopper\examples\hopper-parity-vault\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $hopper "examples/hopper-parity-vault/src/lib.rs"; destination = "sources\hopper\examples\hopper-parity-vault\src\lib.rs" },
    [ordered]@{ source = Join-Path $benchRoot "Cargo.toml"; destination = "sources\hopper-bench\Cargo.toml" },
    [ordered]@{ source = Join-Path $benchRoot "Cargo.lock"; destination = "sources\hopper-bench\Cargo.lock" },
    [ordered]@{ source = Join-Path $benchRoot "rust-toolchain.toml"; destination = "sources\hopper-bench\rust-toolchain.toml" },
    [ordered]@{ source = Join-Path $benchRoot "METHODOLOGY.md"; destination = "sources\hopper-bench\METHODOLOGY.md" },
    [ordered]@{ source = $pinsPath; destination = "sources\hopper-bench\competitors.lock" },
    [ordered]@{ source = Join-Path $benchRoot "run-current-matrix.ps1"; destination = "sources\hopper-bench\run-current-matrix.ps1" },
    [ordered]@{ source = Join-PortablePath $benchRoot ".github/workflows/current-framework-matrix.yml"; destination = "sources\hopper-bench\.github\workflows\current-framework-matrix.yml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "framework-vault-bench/Cargo.toml"; destination = "sources\hopper-bench\framework-vault-bench\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "framework-vault-bench/src/main.rs"; destination = "sources\hopper-bench\framework-vault-bench\src\main.rs" },
    [ordered]@{ source = Join-PortablePath $benchRoot "pinocchio-vault/Cargo.toml"; destination = "sources\hopper-bench\pinocchio-vault\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "pinocchio-vault/src/lib.rs"; destination = "sources\hopper-bench\pinocchio-vault\src\lib.rs" },
    [ordered]@{ source = Join-PortablePath $benchRoot "quasar-vault-current/Cargo.toml"; destination = "sources\hopper-bench\quasar-vault-current\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "quasar-vault-current/Cargo.lock"; destination = "sources\hopper-bench\quasar-vault-current\Cargo.lock" },
    [ordered]@{ source = Join-PortablePath $benchRoot "quasar-vault-current/src/lib.rs"; destination = "sources\hopper-bench\quasar-vault-current\src\lib.rs" },
    [ordered]@{ source = Join-PortablePath $benchRoot "anchor-v2-vault/Cargo.toml"; destination = "sources\hopper-bench\anchor-v2-vault\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "anchor-v2-vault/Cargo.lock"; destination = "sources\hopper-bench\anchor-v2-vault\Cargo.lock" },
    [ordered]@{ source = Join-PortablePath $benchRoot "anchor-v2-vault/src/lib.rs"; destination = "sources\hopper-bench\anchor-v2-vault\src\lib.rs" },
    [ordered]@{ source = Join-PortablePath $benchRoot "star-frame-vault/Cargo.toml"; destination = "sources\hopper-bench\star-frame-vault\Cargo.toml" },
    [ordered]@{ source = Join-PortablePath $benchRoot "star-frame-vault/Cargo.lock"; destination = "sources\hopper-bench\star-frame-vault\Cargo.lock" },
    [ordered]@{ source = Join-PortablePath $benchRoot "star-frame-vault/src/lib.rs"; destination = "sources\hopper-bench\star-frame-vault\src\lib.rs" }
)
foreach ($sourceFile in $sourceFiles) {
    $bundleFiles += Copy-EvidenceFile $sourceFile.source $bundleRoot $sourceFile.destination
}
foreach ($fixture in $fixtures) {
    $artifactDestination = Join-Path (Join-Path "artifacts" $fixture.name) (Split-Path -Leaf $fixture.artifact)
    $bundleFiles += Copy-EvidenceFile $fixture.artifact $bundleRoot $artifactDestination
}

$bundlePrefix = Get-DirectoryPrefix (Resolve-Path -LiteralPath $bundleRoot).Path
$manifestEntries = foreach ($path in $bundleFiles) {
    $item = Get-Item -LiteralPath $path
    if (-not $item.FullName.StartsWith($bundlePrefix, $pathComparison)) {
        throw "evidence payload escaped its bundle root: $($item.FullName)"
    }
    [ordered]@{
        file = $item.FullName.Substring($bundlePrefix.Length) -replace '[\\/]', '/'
        bytes = $item.Length
        sha256 = Get-RequiredHash $item.FullName
    }
}
$evidenceManifest = [ordered]@{
    schema = "hopper.framework-matrix-evidence.v2"
    publishable = $publishable
    files = $manifestEntries
}
$evidenceManifestPath = Join-Path $bundleRoot "evidence-manifest.json"
$evidenceManifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $evidenceManifestPath -Encoding utf8

$archiveParent = Split-Path -Parent $archive
if (-not [string]::IsNullOrWhiteSpace($archiveParent)) {
    New-Item -ItemType Directory -Force -Path $archiveParent | Out-Null
}
$bundleFullPath = Get-DirectoryPrefix $bundleRoot
if ($archiveFullPath.StartsWith($bundleFullPath, $pathComparison)) {
    throw "ArchivePath must be outside the evidence bundle it archives"
}

if (Test-Path -LiteralPath $archive) {
    Remove-Item -LiteralPath $archive -Force
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory(
    $bundleRoot,
    $archive,
    [IO.Compression.CompressionLevel]::Optimal,
    $false
)

$manifestFile = Get-Item -LiteralPath $evidenceManifestPath
$archiveChecks = @($manifestEntries) + @([ordered]@{
    file = "evidence-manifest.json"
    bytes = $manifestFile.Length
    sha256 = Get-RequiredHash $manifestFile.FullName
})
$zip = [IO.Compression.ZipFile]::OpenRead($archive)
try {
    $fileEntries = @($zip.Entries | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Name) })
    if ($fileEntries.Count -ne $archiveChecks.Count) {
        throw "evidence archive file count mismatch: expected $($archiveChecks.Count), found $($fileEntries.Count)"
    }
    foreach ($expected in $archiveChecks) {
        $matches = @($fileEntries | Where-Object {
            ($_.FullName -replace '\\', '/') -ceq $expected.file
        })
        if ($matches.Count -ne 1) {
            throw "evidence archive must contain exactly one $($expected.file), found $($matches.Count)"
        }
        $entry = $matches[0]
        if ($entry.Length -ne $expected.bytes) {
            throw "evidence archive size mismatch for $($expected.file)"
        }
        if ((Get-ZipEntryHash $entry) -cne $expected.sha256) {
            throw "evidence archive hash mismatch for $($expected.file)"
        }
    }
} finally {
    $zip.Dispose()
}

$archiveHash = Get-RequiredHash $archive
$archiveHashPath = "$archive.sha256"
"$archiveHash  $(Split-Path -Leaf $archive)" | Set-Content -LiteralPath $archiveHashPath -Encoding ascii

Write-Host "Evidence archive: $archive" -ForegroundColor Green
Write-Host "Evidence SHA-256: $archiveHash" -ForegroundColor Green
Write-Host "Evidence checksum: $archiveHashPath" -ForegroundColor Green
if (-not $publishable) {
    Write-Warning "Diagnostic evidence only: dirty source, cached artifacts, or -NoBuild prevents publication."
}
