-module(erlaneum_keccak).
-export([keccak256/1]).

%%============================================================================
%% keccak256(Binary) -> <<Hash:32/binary>>
%%
%% Compute the Keccak-256 hash. Delegates to the central erlaneum_nif.
%%============================================================================
keccak256(Bin) ->
    erlaneum_nif:keccak256(Bin).
