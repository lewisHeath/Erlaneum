-module(erlaneum_keccak).
-export([keccak256/1]).
-on_load(init/0).

%%============================================================================
%% keccak256(Binary) -> <<Hash:32/binary>>
%%
%% Compute the Keccak-256 hash of the input.  Keccak-256 is the original
%% Keccak padding (0x01 domain separator), NOT NIST SHA3-256 (0x06).
%% This is the hash used by Ethereum for addresses, transaction hashes, etc.
%%============================================================================

%% NIF stub — replaced at load time.
keccak256(_Bin) ->
    erlang:nif_error(not_loaded).

%%============================================================================
%% Internal: NIF loading
%%============================================================================
init() ->
    SoName = filename:join(code:priv_dir(erlaneum), "erlaneum"),
    ok = erlang:load_nif(SoName, 0).
