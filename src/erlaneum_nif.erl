-module(erlaneum_nif).
-export([keccak256/1, sign/2, recover/4, derive_public/1]).
-on_load(init/0).

%% NIF stubs — replaced at load time.

keccak256(_Bin) ->
    erlang:nif_error(not_loaded).

sign(_MsgHash, _PrivKey) ->
    erlang:nif_error(not_loaded).

recover(_MsgHash, _R, _S, _RecId) ->
    erlang:nif_error(not_loaded).

derive_public(_PrivKey) ->
    erlang:nif_error(not_loaded).

%%============================================================================
%% Internal: NIF loading
%%============================================================================
init() ->
    SoName = filename:join(code:priv_dir(erlaneum), "erlaneum"),
    ok = erlang:load_nif(SoName, 0).
