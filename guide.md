# Building an Ethereum Transaction Client in Erlang/Elixir

**Goal:** build an ethers.js-equivalent — a library that can derive an address from a private key, build a transaction, sign it, RLP-encode it, and broadcast it via JSON-RPC. No node software, no consensus logic — just the client/SDK layer.

This doc is meant to be handed to a fresh AI session (or read yourself) as the spec and checklist for the build. It assumes the reader already knows *why* each piece exists (covered in prior research) and just needs *what to build and in what order*.

---

## 0. Decisions to make before writing code

- **Erlang or Elixir?** Either works — they share the BEAM VM and the Hex package ecosystem, so Erlang code can call Elixir-authored libraries (like `ex_keccak`, `ex_secp256k1`) directly. Elixir's syntax is more ergonomic for this kind of work; pure Erlang is more idiomatic if the goal is learning OTP deeply. Decide this first since it affects tooling (`mix` vs `rebar3`) but not the underlying design.
- **Transaction type scope:** build for **EIP-1559 (type 2)** transactions only, at least initially. This is what virtually all RPC providers/wallets default to today. Legacy (type 0) and access-list (type 1) can be added later if needed — don't build all three up front.
- **Crypto strategy:** bind to existing, vetted C/Rust implementations via NIFs (Native Implemented Functions) rather than implementing secp256k1 or Keccak from scratch. This was already decided — listed here as a reminder not to scope-creep into "implement my own elliptic curve crypto," which is a correctness/security trap.
- **Existing libraries as reference, not necessarily as dependencies:** `ex_rlp`, `ex_keccak`, `ex_secp256k1`, `ethereumex`, and `elixir_ethers` already exist in the Elixir ecosystem and solve pieces of this. Decide upfront whether the goal is (a) learning by building every layer yourself, or (b) assembling existing Hex packages into something usable. This guide assumes (a) — building it yourself — but flags at each step which existing package solves it, so you can shortcut any piece if you change your mind mid-project.

---

## 1. Background research (do this before writing code)

Spend time on each of these until you could explain it without notes. None of this is implementation yet.

- [ ] **secp256k1 ECDSA signing** — what a signature `(r, s)` actually represents geometrically/algebraically (not just "call the function"); what a recovery ID is and why it lets you recover a public key from a signature + message hash without the public key being transmitted separately
- [ ] **Keccak-256 vs SHA3-256** — read the actual padding difference (Keccak's original padding vs NIST's final SHA3 padding tweak). Know this cold — it's the single easiest silent bug in the whole project
- [ ] **RLP (Recursive Length Prefix) spec** — read the actual Ethereum Yellow Paper or ethereum.org spec page directly, not a summary. Pay attention to: minimal-byte-length integer encoding, how `0` encodes, how lists vs strings are distinguished in the prefix byte
- [ ] **EIP-155** — replay protection, and how it changed the `v` value to encode chain ID
- [ ] **EIP-2718** — typed transaction envelope (the leading type byte, e.g. `0x02` for EIP-1559)
- [ ] **EIP-1559** — the fee market mechanism (`baseFeePerGas`, `maxPriorityFeePerGas`, `maxFeePerGas`) and the exact field list of a type-2 transaction
- [ ] **JSON-RPC methods you'll need**: `eth_getTransactionCount`, `eth_estimateGas`, `eth_maxPriorityFeePerGas` (or reading `baseFeePerGas` off `eth_getBlockByNumber`), `eth_sendRawTransaction`, `eth_chainId`
- [ ] **Erlang NIFs** — what they are, why they exist (calling native C/Rust code from the BEAM), and the safety tradeoff (a crashing NIF can crash the whole VM, unlike a crashing Erlang process) — relevant since your crypto bindings will be NIFs
- [ ] Skim `ex_rlp`, `ex_keccak`, `ex_secp256k1`, and `ethereumex` source on GitHub/Hex — not to copy, but to see how an existing implementation structured the problem

---

## 2. Build order

Each step lists: what to build, why it's positioned there, what existing package solves it if you want a reference implementation, and how to know it's done.

### Step 1 — Hex/byte encoding utilities
**Build:** conversion helpers between `0x`-prefixed hex strings and raw binaries, with two distinct modes:
- *Fixed-width* hex (addresses = 20 bytes, hashes = 32 bytes, always padded)
- *Minimal* hex for quantities (no leading zero bytes; `0` → `"0x0"`, not `"0x00"`)

**Why first:** every other layer depends on correct hex/binary conversion, and the fixed-width-vs-minimal distinction is a known footgun (flagged earlier) — get it right once, in one place, before it leaks into everything else.

**Done when:** round-trip tests pass for addresses, hashes, and arbitrary integers including `0` and large values (e.g. wei amounts near `2^256`).

---

### Step 2 — Keccak-256 binding
**Build:** a NIF binding (or use an existing Rust crate via Rustler) exposing `keccak256(binary) -> 32-byte binary`.

**Reference:** `ex_keccak` (Rustler NIF wrapping the `tiny-keccak` Rust crate) — look at how it's wired up if your binding doesn't work first try.

**Done when:** hashing a known test vector (e.g. `keccak256("")` has a well-known published output) matches the expected published hash exactly.

---

### Step 3 — secp256k1 binding
**Build:** a NIF binding exposing at minimum:
- `sign(message_hash, private_key) -> {r, s, recovery_id}`
- `recover_public_key(message_hash, r, s, recovery_id) -> public_key`
- `derive_public_key(private_key) -> public_key`

**Reference:** `ex_secp256k1`, or bind directly to `libsecp256k1` (the same library Bitcoin Core / Geth ecosystems use) yourself via a NIF if you want to go lower-level.

**Done when:** you can sign a known message hash with a known private key and the `(r, s)` matches a published test vector (MetaMask, ethers.js, or any standard Ethereum test suite has these), and `recover_public_key` round-trips correctly.

---

### Step 4 — Address derivation
**Build:** `address_from_private_key(private_key)`:
1. `derive_public_key(private_key)` (Step 3)
2. `keccak256(public_key)` (Step 2) — using the uncompressed public key, **minus the leading `0x04` prefix byte**
3. Take the **last 20 bytes** of that hash
4. (Optional, do later) implement **EIP-55 checksumming** — the mixed-case checksum format addresses are usually displayed in

**Done when:** deriving an address from a known test private key matches a published expected address exactly (e.g. any well-known test vector private key/address pair).

---

### Step 5 — RLP encode/decode
**Build:** a general-purpose RLP encoder and decoder operating on a recursive type (binary, or list of that type).

**Reference:** `ex_rlp` — this is genuinely a reasonable one to implement fully yourself, it's a good, self-contained exercise.

**Watch for:**
- Minimal big-endian integer encoding (no leading zero bytes)
- Empty list vs empty string have different prefix bytes — don't conflate them
- Long-form length prefixes (when payload length exceeds the short-form threshold) — make sure the spec's length-of-length encoding is implemented, not just the common short case

**Done when:** encode/decode is tested against published RLP test vectors (the Ethereum tests repo has a standard `rlptest.json`-style fixture set — find and use it rather than hand-rolling your own test cases only).

---

### Step 6 — Transaction struct + typed-transaction serialization (EIP-1559 / type 2)
**Build:** a struct/record representing a type-2 transaction:
```
chainId, nonce, maxPriorityFeePerGas, maxFeePerGas, gasLimit, to, value, data, accessList
```
Plus a function that serializes it to the **unsigned payload**:
```
0x02 || RLP([chainId, nonce, maxPriorityFeePerGas, maxFeePerGas, gasLimit, to, value, data, accessList])
```
(`accessList` is typically an empty list `[]` unless you're specifically using EIP-2930 access lists — fine to hardcode empty for now.)

**Done when:** the byte output for a known transaction (construct one by hand against a known ethers.js or Etherscan example) matches what you can independently verify — e.g. by decoding it back and checking every field round-trips.

---

### Step 7 — Signing pipeline
**Build:** the function that ties Steps 2, 3, and 6 together:
1. Serialize unsigned transaction (Step 6)
2. `keccak256` that serialized payload (Step 2)
3. `sign(hash, private_key)` (Step 3) → `(r, s, recovery_id)`
4. For typed transactions (type 1/2), `v = recovery_id` directly (0 or 1) — **not** the legacy `+27` or EIP-155 `chainId*2+35` formula. This is the easiest "looks fine in isolation, breaks on submission" bug — go back and re-read the v-value section of prior research if anything here feels uncertain.
5. Serialize the **signed** payload: `0x02 || RLP([chainId, nonce, maxPriorityFeePerGas, maxFeePerGas, gasLimit, to, value, data, accessList, v, r, s])` — note `v, r, s` appended to the same field list from Step 6.

**Done when:** you can take a known unsigned transaction + known private key, sign it, and the resulting raw transaction hex matches what ethers.js produces for the *identical* inputs (run the same transaction through ethers.js separately as a cross-check — this is the most valuable test you'll write in the whole project, since it validates your entire pipeline against a trusted reference implementation rather than just your own assumptions).

---

### Step 8 — JSON-RPC transport layer
**Build:** simple HTTP JSON-RPC client:
- `request(method, params) -> result`
- Wrap the specific calls you need: `eth_getTransactionCount`, `eth_chainId`, `eth_estimateGas`, `eth_maxPriorityFeePerGas`, `eth_getBlockByNumber` (for `baseFeePerGas`), `eth_sendRawTransaction`

**Reference:** `ethereumex` — this is the piece that's genuinely fine to just use as a dependency rather than rebuild, if you want to save time; it's pure plumbing, not a place where building it yourself teaches much that the RLP/signing layers don't already cover. Build it yourself only if the goal is maximum learning rather than efficient progress.

**Done when:** you can fetch a real account's nonce and chain ID from a public RPC endpoint (e.g. a free tier from Alchemy, or a public endpoint) and get sane values back.

---

### Step 9 — Gas/fee fetching and transaction assembly
**Build:** a convenience function that takes `{from, to, value, data}` and fills in everything else automatically:
1. `eth_getTransactionCount(from, "pending")` → nonce
2. `eth_chainId` → chainId
3. `eth_estimateGas` (or accept a manual override) → gasLimit
4. Read latest block's `baseFeePerGas`, add a priority fee (can hardcode a reasonable default like 1-2 gwei initially) → compute `maxFeePerGas`
5. Assemble the full type-2 transaction struct from Step 6

**Done when:** given just a recipient and value, you get back a fully-populated transaction struct ready for signing, with no manual field-filling required.

---

### Step 10 — End-to-end send
**Build:** `send_transaction(private_key, to, value, opts) -> tx_hash`, wiring Steps 4 (sender address) → 9 (assemble) → 7 (sign) → 8 (`eth_sendRawTransaction`).

**Done when:** **on a testnet** (Sepolia — never test this on mainnet with real funds until everything above has been independently verified), you send a real transaction, get a transaction hash back, and can see it confirmed on a testnet block explorer.

---

## 3. Testing strategy throughout

- **Cross-check against ethers.js at every signing-related step.** Build the identical transaction in both your library and a quick ethers.js script with the same private key/nonce/values, and diff the raw output. Any divergence tells you exactly which step has a bug.
- **Use Sepolia testnet exclusively** until the full pipeline is verified end-to-end. Get testnet ETH from a faucet.
- **Use published test vectors** wherever they exist (Keccak, secp256k1, RLP) rather than only self-generated test cases — self-generated tests can't catch a bug you don't know to look for.
- **Treat the `v` value and the Keccak-vs-SHA3 distinction as the two highest-risk spots** — write explicit tests for both rather than assuming they're fine because "it looks right."

---

## 4. Stretch goals (after the above works end-to-end)

- EIP-55 checksummed address formatting/validation
- Legacy (type 0) and access-list (type 1) transaction support
- Contract ABI encoding/decoding (to call contract methods, not just send plain ETH transfers) — this is its own significant sub-project, roughly comparable in scope to everything above
- HD wallet derivation (BIP-32/BIP-39) inside the library itself, rather than assuming a raw private key is handed in
- WebSocket RPC support for subscriptions (pending transactions, new blocks)

---

## 5. Quick reference: existing Elixir packages (for comparison or shortcutting)

| Package | What it does |
|---|---|
| `ex_keccak` | Keccak-256 NIF (Rust) |
| `ex_secp256k1` | secp256k1 NIF |
| `ex_rlp` | RLP encode/decode |
| `ex_abi` | Contract ABI encode/decode |
| `ethereumex` | JSON-RPC transport |
| `elixir_ethers` | High-level wrapper combining all of the above, with contract-call ergonomics |
| `mana` | A full Ethereum *node* implementation in Elixir (different category entirely — not a client library, an actual execution client) |

If at any point you want to compare your implementation's output against a known-good one without leaving the BEAM ecosystem, `elixir_ethers` + `ethereumex` can serve as that reference instead of switching to ethers.js for the cross-check.
