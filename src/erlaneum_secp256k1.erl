-module(erlaneum_secp256k1).
-export([sign/2, recover/4, derive_public/1]).

%%============================================================================
%% sign(MessageHash, PrivateKey) -> {ok, {R, S, RecId}} | {error, Reason}
%%
%% Signs a 32-byte message hash with a 32-byte private key using ECDSA
%% on the secp256k1 curve. Uses RFC6979 deterministic nonces.
%%============================================================================
sign(MsgHash, PrivKey) ->
    erlaneum_nif:sign(MsgHash, PrivKey).

%%============================================================================
%% recover(MessageHash, R, S, RecId) -> {ok, PublicKey} | {error, Reason}
%%
%% Recovers the 65-byte uncompressed public key (0x04 || X || Y) from
%% a signature and message hash.
%%============================================================================
recover(MsgHash, R, S, RecId) ->
    erlaneum_nif:recover(MsgHash, R, S, RecId).

%%============================================================================
%% derive_public(PrivateKey) -> {ok, PublicKey} | {error, Reason}
%%
%% Derives the 65-byte uncompressed public key from a 32-byte private key.
%%============================================================================
derive_public(PrivKey) ->
    erlaneum_nif:derive_public(PrivKey).
