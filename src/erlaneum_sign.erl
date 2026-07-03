-module(erlaneum_sign).
-export([sign_tx/2]).

%%============================================================================
%% sign_tx(Tx, PrivateKey) -> SignedTxBinary
%%
%% Signs an EIP-1559 (type 2) transaction:
%%   1. Serialize the unsigned typed envelope (0x02 || RLP(fields))
%%   2. keccak256 the ENTIRE envelope (including the 0x02 prefix)
%%   3. ECDSA sign the hash with the private key
%%   4. v = recovery_id directly (0 or 1) — NOT +27, NOT chainId*2+35
%%   5. Serialize the signed envelope (0x02 || RLP(fields || v, r, s))
%%
%% This is the most critical function in the library.  The v-value
%% rule above is the #1 "looks fine in isolation, breaks on submission"
%% bug flagged in guide.md §7.
%%============================================================================
sign_tx(Tx, PrivKey) when is_map(Tx), byte_size(PrivKey) =:= 32 ->
    %% 1. Serialize unsigned
    Unsigned = erlaneum_tx:serialize_unsigned(Tx),

    %% 2. keccak256 the entire typed envelope
    Hash = erlaneum_keccak:keccak256(Unsigned),

    %% 3. Sign
    {ok, {R, S, RecId}} = erlaneum_secp256k1:sign(Hash, PrivKey),

    %% 4. v = recovery_id directly for typed transactions
    V = RecId,

    %% 5. Serialize signed
    erlaneum_tx:serialize_signed(Tx, {R, S, V}).
