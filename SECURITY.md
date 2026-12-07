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

In `JumpiProtocol.huff`, both `transferFrom` calls in `routeToken` check only the EVM CALL success bit (`iszero fail jumpi`). They do not inspect `RETURNDATASIZE` or the returned ABI boolean. An ERC-20-like token can return ABI `false` without reverting; the router then emits `TokenRouted` and returns true even though the token reports failure. A token returning malformed data is also not distinguished.

**Required remediation:** define an explicit compatibility policy. For conventional ERC-20 safety, accept either no return data (legacy compatibility) or at least 32 bytes whose first word is exactly 1; reject false, short nonempty, and malformed return data. Apply the same policy to both transfer calls and document it. Add adversarial mocks for false-return, empty-return, short-return, and revert behavior.

### JUMP-002 — Fee multiplication can overflow for large token amounts
**Severity: Medium**

The original token and ETH fee paths calculated `amount * 50 / 10000` using EVM `MUL`, which wraps modulo 2^256. Huff does not add Solidity's checked-arithmetic semantics. For token amounts above `floor((2^256-1)/50)`, the intermediate product wraps and the computed fee can be far below the intended 0.5%. The audit branch now changes the source calculation to `floor(amount / 200)`, which is mathematically equivalent for all uint256 values and avoids the overflowing intermediate. This source change has not yet been compiled into `bytecode.txt` or executed in Foundry.

The ratio is exactly `1/200`, so `amount / 200` computes the same floor-rounded fee without an overflowing intermediate. Apply consistently to both token amount and `CALLVALUE` paths, then add boundary tests around the largest safe multiplication and `type(uint256).max`.

### JUMP-003 — ABI address words are not canonicalized
**Severity: Low (whitelist consistency / ABI correctness)**

The dispatcher reads address arguments as full 256-bit words and checks only for zero. EVM CALL truncates a target address to 160 bits, while the whitelist mapping hashes the full calldata word. Consequently, a non-canonical address word with nonzero upper 96 bits can refer to the same low-160-bit token at the CALL boundary but a different whitelist key. Events and ABI address arguments can also carry non-canonical words.

**Required remediation:** reject address words with any upper 96 bits set before using them. Apply to token, recipient, whitelist administration, and token sweep inputs. Add raw-calldata tests proving non-canonical token and recipient words revert.

### JUMP-004 — Boolean arguments are stored without ABI validation
**Severity: Low**

`setPaused`, `setWhitelistEnabled`, and `whitelistToken` store raw calldata words. ABI booleans are restricted to 0 or 1, but arbitrary nonzero values are currently accepted. This can make view functions return non-canonical bool words that strict ABI decoders reject.

**Required remediation:** require each bool calldata word to be 0 or 1 before storage; add raw-calldata tests for 2 and max uint256.

### JUMP-005 — Build/test provenance is not reproducible from the repository
**Severity: Medium (release integrity)**

The Foundry test deploys the checked-in `bytecode.txt`; it does not compile `JumpiProtocol.huff` itself. The repository had no build script demonstrating source/artifact parity. The test imports `forge-std/Test.sol`, but the dependency is not vendored or pinned in the repository. A pinned bootstrap instruction and bytecode parity script have now been added on this audit branch; they still require an actual local run before the build is considered reproduced.

**Required remediation:** add a pinned, documented build path that compiles Huff source, regenerates init/runtime bytecode, and compares the generated artifact with the checked-in artifact. Pin Foundry and forge-std, configure source/test paths intentionally, and run tests in CI. Until that exists, the 121-test claim is not evidence that the current Huff source was tested.

### JUMP-006 — ERC-20 token behavior is broader than the safety guarantees
**Severity: Medium (asset compatibility / accounting)**

The README describes routing "any ERC20" and the whitelist as protection against malicious tokens. The router does not verify recipient balance deltas, so fee-on-transfer, rebasing, callback-capable, blacklistable, upgradeable, or otherwise non-standard tokens can produce outcomes that differ from the nominal `net` and `fee` event values. A whitelist is an administrative trust list, not a proof that token behavior is safe or immutable.

**Required remediation:** narrow documentation to explicitly supported token semantics. Explain that fee-on-transfer/rebasing/upgradeable tokens may be incompatible unless separately reviewed. Consider balance-delta checks only if the intended token model supports them; those checks are not universally compatible.

## Adversarial regression tests added on the audit branch

Five regression tests and a purpose-built false-return ERC-20 mock have been added to `test/JumpiProtocol.t.sol` for false-return handling in both routing and sweeping, max-uint fee arithmetic, non-canonical address words, and non-canonical boolean arguments. They have **not** been executed in this environment. They are expected to fail against the current checked-in bytecode until the corresponding Huff fixes are implemented and the deployment artifact is regenerated. No passing test result is claimed.

## Additional test gaps to add

- False-return, empty-return, short-return, malformed-return, and reverting ERC-20s.
- Token amount arithmetic at 199, 200, 201, multiplication boundary, and max uint256.
- Raw calldata with non-canonical address words.
- Raw calldata with bool values 2 and max uint256.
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
