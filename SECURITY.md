# Security Review — 2026-12-06

## Scope and evidence

Reviewed the public `main` snapshot at commit `65e172b29cef78f40423a3eabe7789b008afc37f`:

- `JumpiProtocol.huff` (21,996 bytes)
- `test/JumpiProtocol.t.sol` (52,025 bytes)
- `README.md`
- `foundry.toml`, `.gitignore`, and `bytecode.txt`

This is a source-level review, not a formal audit, not a deployment review, and not a claim that the contract is safe to deploy. The checked-in test report in README is historical project documentation; these tests were not executed as part of this review. Findings below require reproduction in a local Huff/Foundry environment before any release decision.

## Findings

### JUMP-001 — ERC-20 calls accept false/malformed return values
**Severity: Medium (integration correctness; conditional on token behavior)**

In the reviewed baseline, both `routeToken` transfer calls and `sweepToken` checked only the EVM CALL success bit. The audit branch now implements optional-return validation at all three transfer call sites: empty data is accepted only after confirming token code exists; non-empty data must be at least 32 bytes and its first word must equal exactly 1. `sweepToken` also rejects short `balanceOf` responses. Regression tests now cover false-return routing, false-return sweeping, short return data, deployed no-return compatibility, and EOA token addresses.

**Status:** source remediation implemented on the audit branch. It is **not verified** until the pinned Huff compiler produces matching bytecode and the Foundry tests pass. The checked-in `bytecode.txt` remains stale.

### JUMP-002 — Fee multiplication can overflow for large token amounts
**Severity: Medium**

The original token and ETH fee paths multiplied by 50 before dividing by 10,000, allowing EVM multiplication wrap. The audit branch uses `floor(amount / 200)` for both token amount and `CALLVALUE`, which is mathematically equivalent for every uint256 and avoids the intermediate overflow.

**Status:** source remediation implemented and a max-uint256 regression test added. Compiler output and runtime behavior remain unverified because `bytecode.txt` has not been regenerated and Foundry has not been run.

### JUMP-003 — ABI address words are not canonicalized
**Severity: Low (whitelist consistency / ABI correctness)**

The baseline accepted full 256-bit words as addresses. The audit branch now rejects nonzero upper 96 bits for routeToken's token and recipient, routeETH's recipient, sweepToken's token, whitelistToken's token, and the isWhitelisted query argument.

**Status:** source remediation implemented. A raw-calldata test covers a non-canonical routeToken token word; recipient/admin boundary tests and artifact-backed execution remain outstanding.

### JUMP-004 — Boolean arguments are stored without ABI validation
**Severity: Low**

The audit branch now rejects boolean calldata words greater than 1 in `setPaused`, `setWhitelistEnabled`, and `whitelistToken` before storage.

**Status:** source remediation implemented; the raw-calldata value-2 regression test is present but not executed. Add a max-uint bool case when local execution is available.

### JUMP-005 — Build/test provenance is not reproducible from the repository
**Severity: Medium (release integrity)**

The Foundry test deploys the checked-in `bytecode.txt`; it does not compile `JumpiProtocol.huff` itself. The repository had no build script demonstrating source/artifact parity. The test imports `forge-std/Test.sol`, but the dependency is not vendored or pinned in the repository. A pinned bootstrap instruction and bytecode parity script have now been added on this audit branch; they still require an actual local run before the build is considered reproduced.

**Required remediation:** add a pinned, documented build path that compiles Huff source, regenerates init/runtime bytecode, and compares the generated artifact with the checked-in artifact. Pin Foundry and forge-std, configure source/test paths intentionally, and run tests in CI. Until that exists, the 121-test claim is not evidence that the current Huff source was tested.

### JUMP-006 — ERC-20 token behavior is broader than the safety guarantees
**Severity: Medium (asset compatibility / accounting)**

The README describes routing "any ERC20" and the whitelist as protection against malicious tokens. The router does not verify recipient balance deltas, so fee-on-transfer, rebasing, callback-capable, blacklistable, upgradeable, or otherwise non-standard tokens can produce outcomes that differ from the nominal `net` and `fee` event values. A whitelist is an administrative trust list, not a proof that token behavior is safe or immutable.

**Required remediation:** narrow documentation to explicitly supported token semantics. Explain that fee-on-transfer/rebasing/upgradeable tokens may be incompatible unless separately reviewed. Consider balance-delta checks only if the intended token model supports them; those checks are not universally compatible.

### JUMP-009 — Truncated ABI calldata can decode missing arguments as zero
**Severity: Low (administrative configuration integrity)**

The dispatcher originally checked only that calldata contained a four-byte selector. Since `CALLDATALOAD` zero-pads beyond the end of calldata, an authorized but malformed short call to `setMaxFee` could decode the missing value as zero and remove the fee cap; similarly, short boolean setters could decode to false.

The audit branch now enforces minimum calldata lengths before decoding every argument-bearing selector: 36 bytes for one-word arguments, 68 bytes for two-word arguments, and 100 bytes for `routeToken`'s three arguments. `isWhitelisted` also requires its address argument.

**Status:** source remediation implemented; a truncated `setMaxFee` regression test is present but unexecuted. Extend tests to the other selectors and verify against regenerated bytecode.

### JUMP-010 — Routing tokens to the router itself can strand user assets
**Severity: Low (asset recovery / accidental destination)**

`routeToken` previously allowed `to == address(this)`. Unlike an ordinary recipient, the router has no token-receipt accounting or user withdrawal path; the tokens would remain in the router until the permanent deployer invokes `sweepToken`. This conflicts with the documented expectation that the router does not retain routed tokens. `routeETH` to the router also cannot succeed because the dispatcher has no receive/fallback handler.

The audit branch now rejects the router's own address as recipient in both `routeToken` and `routeETH`. A regression test covers the token route. Runtime verification remains pending.

## Adversarial regression tests added on the audit branch

Twelve security regression tests are now present on the audit branch. They cover false-return routing and sweeping, max-uint fee arithmetic, non-canonical token address words, non-canonical booleans, truncated `setMaxFee` calldata, EOA token rejection, short return data rejection, and successful no-return legacy-token routing, rejection of router self-recipient routes, short `balanceOf` data during sweep, and successful no-return token sweeping. They have **not** been executed. The Solidity harness still deploys `bytecode.txt`, which has not been regenerated from the modified Huff source. No passing test result is claimed.

## Additional test gaps to add

- Token return-data cases include false, empty, short, and reverting behavior; add explicit malformed-long and oversized-return cases.
- Token amount arithmetic at 199, 200, 201, and max uint256; add additional cap-boundary fuzzing.
- Raw calldata with non-canonical recipient and whitelist-admin address words.
- Raw calldata with bool values 2 and max uint256.
- Truncated calldata for every argument-bearing selector, not only `setMaxFee`.
- Reentrant ERC-20 callbacks attempting nested `routeToken` and relevant read/admin paths.
- Explicit source-to-bytecode reproducibility and deployment/init-code verification.

## Release posture

Do not describe this snapshot as audited or production-ready. The findings above are source-supported issues or release-evidence gaps, not proof of an exploitable deployed instance. No deployed address, chain, verified runtime bytecode, or live state was supplied in this review. Fixes should be made on a review branch, compiled from source, and validated against adversarial tests before merge or deployment.


### JUMP-007 — Documented EVM target does not match compiler support
**Severity: Low (deployment compatibility / release documentation)**

The README claims a Cancun target. The pinned Huff compiler's EVM version parser only recognizes `paris` and `shanghai`; unrecognized values silently fall back to its default, Shanghai. The checked-in initcode begins with `PUSH0` (`0x5f`), so the artifact requires Shanghai-or-later semantics, but there is no Cancun-specific code-generation guarantee.

**Required remediation:** document Shanghai as the actual compiler target, pass `--evm-version shanghai` explicitly, and test deployment against the intended chain's hardfork configuration. Do not label the artifact Cancun-targeted unless a compiler that explicitly supports Cancun is adopted and its output is independently reviewed.


### JUMP-008 — One global fee cap mixes ETH wei and token base units
**Severity: Medium (economic semantics / user protection)**

The same `MAX_FEE_SLOT` is applied to both ETH fees and ERC-20 fees. The README describes `maxFeeWei` as a wei-denominated cap, but ERC-20 amounts are denominated in each token's base units and can have different decimals. A value that caps an ETH fee in wei does not provide a meaningful or consistent cap for USDC-like 6-decimal assets, 18-decimal assets, or tokens with other decimal conventions. The global cap may be ineffective or unexpectedly restrictive depending on the token.

**Required remediation:** decide and document the intended economics. Prefer a separate per-token raw-unit cap (mapping keyed by token) and an ETH wei cap, or explicitly remove the claim that one global cap is economically comparable across assets. Add tests using tokens with different decimals. Do not imply the existing global cap provides a uniform value-based maximum.
