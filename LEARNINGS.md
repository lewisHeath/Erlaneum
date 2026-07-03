# Erlaneum — How it works & what we learned

This is a step-by-step walkthrough of building an Ethereum transaction client in Erlang from scratch. No existing Hex packages, no shortcuts — every layer built ourselves.

## The goal

Build an ethers.js-equivalent: derive addresses, build & sign EIP-1559 (type 2) transactions, and broadcast them via JSON-RPC to a real testnet. We proved it works by sending 0.005 ETH on Sepolia:

```
0x929023780e1f0952a137dc4dc48f099a7f256e76252be94cbefd4bf6e8104da5
```

## Architecture (bottom-up)

```
┌─────────────────────────────────────────────────┐
│ erlaneum.erl          ← Top-level API           │
│ send_transaction(PrivKey, To, Value) -> TxHash  │
├─────────────────────────────────────────────────┤
│ erlaneum_tx_builder   ← Auto-populate from RPC  │
│ erlaneum_sign         ← Signing pipeline        │
│      ├─ erlaneum_keccak     (hash)              │
│      ├─ erlaneum_secp256k1  (sign)              │
│      └─ erlaneum_tx         (serialize)         │
│ erlaneum_rpc          ← JSON-RPC over HTTP      │
│ erlaneum_rlp          ← RLP encode/decode       │
│ erlaneum_address      ← Address derivation      │
│ erlaneum_hex          ← Hex/binary utilities    │
├─────────────────────────────────────────────────┤
│ erlaneum_nif.erl      ← NIF loader              │
│ c_src/erlaneum_nif.c  ← Keccak-256 + secp256k1  │
└─────────────────────────────────────────────────┘
```

12 Erlang modules, 1 C NIF. Each layer only depends on the layers below it.

## Step by step

### Step 1 — Hex/byte encoding (`erlaneum_hex`)

Two distinct encoding modes, because Ethereum uses both:

- **Minimal** — for quantities (nonce, gas, value). No leading zero bytes or nibbles. `0` encodes as `"0x0"`, `<<1,2,3>>` encodes as `"0x10203"`.
- **Fixed-width** — for addresses (20 bytes) and hashes (32 bytes). Always padded to the expected byte count, preserving leading zeros. `<<1,2,3>>` with size 20 → `"0x0000...010203"`.

Key functions:
- `hex_to_bin/1` — minimal decode (strips leading zeros)
- `hex_to_bin/2` — fixed-width decode (validates exact byte count)
- `bin_to_hex/1` — minimal encode
- `bin_to_hex/2` — fixed-width encode (zero-pads)

**Lesson:** Get this right once in one place. Every other layer depends on correct hex conversion, and the minimal-vs-fixed distinction is a known footgun. The `0x02` type byte getting stripped to `0x2` was a real bug we hit during live testing.

### Step 2 — Keccak-256 (`erlaneum_keccak`)

A C NIF implementing the Keccak-f[1600] permutation (24 rounds). Five sub-steps per round:

- **θ (theta):** XOR each column, combine with neighbors → diffuses across lanes
- **ρ (rho):** Rotate each lane by a fixed offset → mixes within lanes
- **π (pi):** Permute lanes to new positions → rearranges
- **χ (chi):** Non-linear combination within each row → the only non-linear step
- **ι (iota):** XOR round constant into lane 0 → breaks symmetry

**Critical distinction:** Keccak-256 uses the ORIGINAL padding byte `0x01`, NOT NIST SHA3-256's `0x06`. This is the single easiest silent bug in the project — both produce 32-byte hashes, but completely different outputs. Verified with the empty-string test vector:

```
Keccak-256("") = c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470
SHA3-256("")   = a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a
```

**Lesson:** Test against published test vectors, never against your own output.

### Step 3 — secp256k1 ECDSA (`erlaneum_secp256k1`)

Wraps `libsecp256k1` (the same library Bitcoin Core and Geth use) via a C NIF. Three operations:

- **derive_public:** private key → uncompressed public key (65 bytes, `0x04 || X || Y`)
- **sign:** message hash + private key → `{R, S, recovery_id}`
- **recover:** message hash + signature + recovery_id → public key

The recovery ID is a single byte (0–3) that encodes whether R is above the curve order and whether Y is odd/even. This lets you recover the public key from a signature without transmitting it separately — crucial for Ethereum where addresses are hashed public keys.

Verified against the secp256k1 generator point (private key = 1 produces a known public key).

**NIF architecture:** Both Keccak and secp256k1 live in a single `c_src/erlaneum_nif.c` compiled to `priv/erlaneum.so`. `erlaneum_nif.erl` loads it, and the domain modules (`erlaneum_keccak`, `erlaneum_secp256k1`) are pure-Erlang delegation modules. This avoids the `nif_init` symbol collision that happens when multiple C files each have their own `ERL_NIF_INIT` in a shared library.

### Step 4 — Address derivation (`erlaneum_address`)

A simple composition of Steps 2 and 3:

```
1. Derive uncompressed public key (65 bytes: 0x04 || X || Y)
2. STRIP the 0x04 prefix → 64 bytes of X||Y
3. Keccak-256 hash those 64 bytes
4. Take the LAST 20 bytes of the hash → Ethereum address
```

That's it. The address is literally just the last 20 bytes of `keccak256(pubkey_without_prefix)`.

### Step 5 — RLP encoding (`erlaneum_rlp`)

Recursive Length Prefix is Ethereum's serialization format. A recursive type: either a byte string or a list of RLP items. Prefix byte ranges:

| Range | Meaning |
|---|---|
| `0x00–0x7f` | Single byte (itself) |
| `0x80–0xb7` | Short string (0–55 bytes) |
| `0xb8–0xbf` | Long string (>55 bytes) |
| `0xc0–0xf7` | Short list (0–55 byte payload) |
| `0xf8–0xff` | Long list (>55 byte payload) |

Key edge cases:
- Integer `0` is the empty byte array, RLP-encoded as `0x80`
- Empty list `[]` is `0xc0`
- `encode_integer/1` handles the 0 → `0x80` conversion (the caller must not pass `<<0>>` as the integer 0 — that would encode as the single byte `0x00`, which is wrong for scalar zero values)

**Lesson:** The `0x80` vs `0x00` distinction for zero is subtle but critical. Calling `binary:encode_unsigned(0)` gives `<<0>>` in OTP 28, not `<<>>`. Our `encode_integer_binary` explicitly returns `<<>>` for 0.

### Step 6 — EIP-1559 transaction (`erlaneum_tx`)

Type-2 transactions have 9 fields (unsigned) or 12 fields (signed):

```
unsigned: 0x02 || RLP([chainId, nonce, maxPriorityFee, maxFee,
                        gasLimit, to, value, data, accessList])
signed:   0x02 || RLP([...same 9 fields..., v, r, s])
```

The `0x02` prefix is the EIP-2718 typed transaction envelope. The node uses this byte to dispatch to the right transaction decoder.

Transactions are Erlang maps with keys like `chain_id`, `nonce`, `max_priority_fee_per_gas`, etc.

### Step 7 — Signing pipeline (`erlaneum_sign`)

The critical function that ties everything together:

```
1. serialize_unsigned(tx)     → 0x02 || RLP(fields)
2. keccak256(entire_envelope) → 32-byte hash
3. secp256k1:sign(hash, key)  → {R, S, recovery_id}
4. v = recovery_id             → 0 or 1 (NOT +27, NOT chainId*2+35!)
5. serialize_signed with v,r,s → final raw tx
```

**THE most important bug to avoid:** For typed transactions (EIP-1559), `v` is the raw recovery ID (0 or 1). Legacy transactions used `v = recovery_id + 27` or `v = chainId * 2 + 35 + recovery_id`. Mixing these up produces a transaction that looks valid but gets rejected by the network. Our code uses `V = RecId` directly.

### Step 8 — JSON-RPC transport (`erlaneum_rpc`)

Plain HTTP JSON-RPC using OTP 28's built-in `json` module and `inets`. Wrappers for the 6 RPC methods we need:

- `eth_getTransactionCount` — get nonce
- `eth_chainId` — get chain ID
- `eth_estimateGas` — estimate gas limit
- `eth_getBlockByNumber` — read block (for baseFee)
- `eth_maxPriorityFeePerGas` — suggested priority fee
- `eth_sendRawTransaction` — broadcast signed tx

**Bugs found live:** `httpc:request` returns `{ok, {{Version, Status, Reason}, Headers, Body}}` not `{ok, {Status, Body}}`. `json:encode` returns an iolist, not a flat binary — needs `iolist_to_binary` before passing to `httpc`. SSL must be started for HTTPS endpoints. The response body is a string (list), needs `list_to_binary` before `json:decode`.

### Step 9 — Transaction assembly (`erlaneum_tx_builder`)

Auto-fills all the annoying fields from RPC so the caller only specifies `{private_key, to, value}`:

```
1. Address from private key → eth_getTransactionCount(address, "pending") → nonce
2. eth_chainId → chainId
3. eth_estimateGas → gasLimit
4. eth_getBlockByNumber("latest") → baseFeePerGas
5. maxFeePerGas = 2 * baseFee + maxPriorityFee (EIP-1559 safe margin)
```

All fields can be overridden via the Params map.

### Step 10 — End-to-end send (`erlaneum`)

The top-level API. One function call does everything:

```erlang
{ok, TxHash} = erlaneum:send_transaction(PrivKey, To, Value).
```

Under the hood: derive address → assemble tx from RPC → sign → broadcast. All 10 layers fire in sequence.

## Bugs we found and fixed during live testing

These only surfaced when hitting a real Sepolia node — unit tests wouldn't catch them:

1. **Double RLP-encoding:** Fields were pre-encoded with `encode_integer()` etc., then `erlaneum_rlp:encode(Fields)` encoded them AGAIN. The 0x94 address prefix leaked into the address bytes, causing "invalid address" from the node.

2. **Type byte stripped:** `bin_to_hex(<<2, ...>>)` with minimal encoding produced `"0x2..."` instead of `"0x02..."`. The node saw `0x2` as an unknown transaction type. Fixed by using fixed-width hex for `sendRawTransaction`.

3. **Empty data encoding:** `bin_to_hex(<<>>)` returned `"0x0"` (a single zero byte), but Ethereum JSON-RPC expects `"0x"` (empty byte string) for empty calldata.

4. **HTTP response parsing:** `httpc:request` returns a nested tuple `{ok, {{Version, Status, Reason}, Headers, Body}}`, not the flat structure we initially expected.

5. **iolist from json:encode:** OTP 28's `json:encode` returns a nested iolist, not a flat binary. Calling `binary_to_list` on it crashes.

6. **SSL not started:** HTTPS needs `ssl:start()` before `httpc:request` can connect to TLS endpoints.

## Key design decisions

- **Pure Erlang** (not Elixir), using `erlang.mk` as the build tool
- **C NIFs** for crypto (Keccak-256 + secp256k1), not pure Erlang — the guide warns against implementing your own elliptic curve crypto
- **EIP-1559 only** (type 2 transactions) — what all modern wallets and RPC providers default to
- **No external Hex dependencies** — built every layer from scratch for learning
- **One branch per step** — each step is a clean git branch merged sequentially into master

## What's NOT included (stretch goals from guide.md)

- EIP-55 checksummed address formatting
- Legacy (type 0) and access-list (type 1) transaction support
- Contract ABI encoding/decoding (for calling smart contract methods)
- HD wallet derivation (BIP-32/BIP-39)
- WebSocket RPC for subscriptions

## How to use it

```bash
export ERLANEUM_RPC_URL=https://sepolia.infura.io/v3/YOUR-KEY
make shell
```

```erlang
PrivKey = erlaneum_hex:hex_to_bin(<<"0xYOUR_PRIVATE_KEY">>).
To      = erlaneum_hex:hex_to_bin(<<"0xRECIPIENT">>).
Value   = 5000000000000000.  %% 0.005 ETH in wei

{ok, TxHash} = erlaneum:send_transaction(PrivKey, To, Value).
```
