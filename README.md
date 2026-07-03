# erlaneum

An **Ethereum transaction client in Erlang** — derive addresses, build & sign EIP-1559 transactions, and broadcast them via JSON-RPC. Think of it as an [ethers.js](https://docs.ethers.org/)-equivalent for the BEAM VM.

Built from scratch against the Ethereum Yellow Paper specs. No node software, no consensus logic — just the client/SDK layer.

## Quick start

```erlang
%% Send 0.01 ETH on Sepolia
PrivKey = erlaneum_hex:hex_to_bin(<<"0x4c0883a69102937d6231471b5dbb6204fe5129617082793e3f1c3e2e1f3e91f2">>),
To      = erlaneum_hex:hex_to_bin(<<"0x94f626166e1e5c75eb25399664a2bf00ccb001">>, 20),
Value   = 10000000000000000,  %% 0.01 ETH in wei

{ok, TxHash} = erlaneum:send_transaction(PrivKey, To, Value).
%% => {ok, <<"0xabcd...">>}
```

Set your RPC endpoint:
```bash
export ERLANEUM_RPC_URL=https://sepolia.infura.io/v3/YOUR-KEY
erl -pa ebin
```

## Installation

```bash
git clone https://github.com/your/erlaneum.git
cd erlaneum

# Requires: Erlang/OTP 28+, libsecp256k1-dev, gcc
sudo apt-get install -y libsecp256k1-dev
make
```

## API reference

### Top-level — `erlaneum`

| Function | Description |
|---|---|
| `send_transaction(PrivKey, To, Value)` | Build, sign & broadcast a type-2 transfer |
| `send_transaction(PrivKey, To, Value, Opts)` | Same, with overrides (see below) |

```erlang
%% With options
erlaneum:send_transaction(PrivKey, To, 0, #{
    data     => <<"hello ethereum">>,
    gas_limit => 50000,
    rpc_url  => <<"http://localhost:8545">>
}).
%% => {ok, TxHash}
```

### Address derivation — `erlaneum_address`

```erlang
Address = erlaneum_address:from_private_key(PrivKey).
%% => <<20-byte binary>>
erlaneum_hex:bin_to_hex(Address, 20).
%% => <<"0x7e5f4552091a69125d5dfcb7b8c2659029395bdf">>
```

### Transaction building — `erlaneum_tx`

```erlang
Tx = erlaneum_tx:new(#{
    chain_id => 11155111,          %% Sepolia
    nonce    => 0,
    max_priority_fee_per_gas => 2000000000,
    max_fee_per_gas => 30000000000,
    gas_limit => 21000,
    to    => Recipient,
    value => 1000000000000000000,
    data  => <<>>,
    access_list => []
}).

%% Serialize unsigned payload
Unsigned = erlaneum_tx:serialize_unsigned(Tx).
%% => <<0x02, RLP...>>

%% Sign and serialize
{ok, {R, S, RecId}} = erlaneum_secp256k1:sign(Hash, PrivKey),
Signed = erlaneum_tx:serialize_signed(Tx, {R, S, RecId}).
```

### Transaction assembly — `erlaneum_tx_builder`

Auto-fills nonce, gas, fees, and chain ID from an RPC endpoint:

```erlang
{ok, Tx} = erlaneum_tx_builder:assemble(#{
    private_key => PrivKey,
    to          => Recipient,
    value       => 1000000000000000000,
    data        => <<>>
}).
%% Tx is now fully populated — nonce, gas, fees, chainId all fetched from RPC
```

### Signing — `erlaneum_sign`

```erlang
Tx     = erlaneum_tx:new([...]),
Signed = erlaneum_sign:sign_tx(Tx, PrivKey).
%% => <<0x02, RLP(chains..., v, r, s)>>
```

### JSON-RPC — `erlaneum_rpc`

```erlang
%% Low-level RPC call
{ok, Result} = erlaneum_rpc:request(eth_chainId, []).

%% Convenience wrappers
{ok, ChainId} = erlaneum_rpc:get_chain_id().
{ok, Nonce}   = erlaneum_rpc:get_transaction_count(Address, pending).
{ok, Gas}     = erlaneum_rpc:estimate_gas(TxParams).
{ok, TxHash}  = erlaneum_rpc:send_raw_transaction(SignedTx).

%% With custom endpoint
{ok, Nonce} = erlaneum_rpc:get_transaction_count(Addr, latest,
                <<"https://rpc.sepolia.org">>).
```

### Crypto primitives

```erlang
%% Keccak-256 (NOT SHA3-256!)
erlaneum_keccak:keccak256(<<"hello">>).
%% => <<32-byte hash>>

%% secp256k1 ECDSA
{ok, PubKey}   = erlaneum_secp256k1:derive_public(PrivKey).
{ok, {R,S,V}}  = erlaneum_secp256k1:sign(MsgHash, PrivKey).
{ok, Recovered} = erlaneum_secp256k1:recover(MsgHash, R, S, V).
```

### Encoding utilities — `erlaneum_hex` / `erlaneum_rlp`

```erlang
%% Hex ↔ binary
erlaneum_hex:bin_to_hex(<<1, 2, 3>>).          %% => <<"0x10203">>
erlaneum_hex:bin_to_hex(<<1, 2, 3>>, 20).      %% => <<"0x000...010203">> (42 chars)
erlaneum_hex:hex_to_bin(<<"0x7f">>).          %% => <<127>>
erlaneum_hex:hex_to_bin(<<"0x94f6...">>, 20). %% => 20-byte address

%% RLP
erlaneum_rlp:encode([<<"dog">>, <<"god">>]).   %% => <<0xc8, 0x83, "dog", 0x83, "god">>
{Item, Rest} = erlaneum_rlp:decode(Binary).
erlaneum_rlp:encode_integer(0).                %% => <<0x80>> (canonical zero)
```

## Configuration

| Env var | Default | Description |
|---|---|---|
| `ERLANEUM_RPC_URL` | `http://localhost:8545` | JSON-RPC endpoint |

Or pass the URL explicitly to any `.../2` or `.../3` function.

## Architecture

```
erlaneum.erl              ← Top-level API
  ├─ erlaneum_tx_builder  ← Auto-populate tx from RPC
  ├─ erlaneum_sign        ← Signing pipeline
  │    ├─ erlaneum_keccak   (hash)
  │    ├─ erlaneum_secp256k1 (sign)
  │    └─ erlaneum_tx       (serialize)
  ├─ erlaneum_rpc         ← JSON-RPC transport
  ├─ erlaneum_rlp         ← RLP encode/decode
  ├─ erlaneum_address     ← Address derivation
  └─ erlaneum_hex         ← Hex/binary utilities

erlaneum_nif.erl          ← NIF loader
c_src/erlaneum_nif.c      ← Keccak-256 + secp256k1 (C)
```

## Build

```bash
make              # Compile everything
make clean        # Clean build artifacts
make clean-app    # Clean only Erlang .beam files
```

## Testnet usage

1. Get Sepolia ETH from a faucet ([sepoliafaucet.com](https://sepoliafaucet.com/))
2. Set `ERLANEUM_RPC_URL` to a Sepolia RPC endpoint
3. Run:

```erlang
PrivKey = erlaneum_hex:hex_to_bin(<<"0xYOUR_PRIVATE_KEY">>),
To      = erlaneum_hex:hex_to_bin(<<"0xRECIPIENT">>, 20),
{ok, TxHash} = erlaneum:send_transaction(PrivKey, To, 1000000000000000),
io:format("Sent! ~s~n", [TxHash]).
```

## License

MIT
