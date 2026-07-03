-module(erlaneum_tx).
-export([new/0, new/1,
         serialize_unsigned/1,
         serialize_signed/2,
         get/2, set/3]).

%%============================================================================
%% EIP-1559 (type 2) transaction.
%%
%% A transaction is represented as a map with the following keys:
%%   chain_id              :: non_neg_integer()
%%   nonce                 :: non_neg_integer()
%%   max_priority_fee_per_gas :: non_neg_integer()
%%   max_fee_per_gas       :: non_neg_integer()
%%   gas_limit             :: non_neg_integer()
%%   to                    :: binary()  %% 20-byte address or <<>> for contract creation
%%   value                 :: non_neg_integer()
%%   data                  :: binary()
%%   access_list           :: [{binary(), [binary()]}]  %% typically []
%%============================================================================

-export_type([tx/0]).

-type tx() :: #{
    chain_id := non_neg_integer(),
    nonce := non_neg_integer(),
    max_priority_fee_per_gas := non_neg_integer(),
    max_fee_per_gas := non_neg_integer(),
    gas_limit := non_neg_integer(),
    to := binary(),
    value := non_neg_integer(),
    data := binary(),
    access_list := [{binary(), [binary()]}]
}.

-define(TYPE_BYTE, 2).  %% EIP-2718 typed transaction envelope

%%============================================================================
%% new/0 — returns a default (empty) tx map.
%%============================================================================
new() ->
    #{
        chain_id => 0,
        nonce => 0,
        max_priority_fee_per_gas => 0,
        max_fee_per_gas => 0,
        gas_limit => 0,
        to => <<>>,
        value => 0,
        data => <<>>,
        access_list => []
    }.

%%============================================================================
%% new/1 — create a tx from a property list or map overlay.
%%============================================================================
new(Overrides) when is_list(Overrides) ->
    maps:merge(new(), maps:from_list(Overrides));
new(Overrides) when is_map(Overrides) ->
    maps:merge(new(), Overrides).

%%============================================================================
%% get/2, set/3 — field access.
%%============================================================================
get(Key, Tx) -> maps:get(Key, Tx).
set(Key, Value, Tx) -> maps:put(Key, Value, Tx).

%%============================================================================
%% serialize_unsigned/1 — produce the unsigned type-2 payload.
%%
%%   Result = 0x02 || RLP([chainId, nonce, maxPriorityFeePerGas,
%%                          maxFeePerGas, gasLimit, to, value,
%%                          data, accessList])
%%============================================================================
serialize_unsigned(Tx) ->
    Fields = [
        erlaneum_rlp:encode_integer(maps:get(chain_id, Tx)),
        erlaneum_rlp:encode_integer(maps:get(nonce, Tx)),
        erlaneum_rlp:encode_integer(maps:get(max_priority_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer(maps:get(max_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer(maps:get(gas_limit, Tx)),
        encode_address(maps:get(to, Tx)),
        erlaneum_rlp:encode_integer(maps:get(value, Tx)),
        erlaneum_rlp:encode(maps:get(data, Tx)),
        encode_access_list(maps:get(access_list, Tx))
    ],
    <<?TYPE_BYTE, (erlaneum_rlp:encode(Fields))/binary>>.

%%============================================================================
%% serialize_signed/2 — produce the signed type-2 payload.
%%
%%   Appends v, r, s to the unsigned field list.
%%   v is the recovery ID (0 or 1) for EIP-1559 — NOT the legacy +27 formula.
%%============================================================================
serialize_signed(Tx, {R, S, V}) ->
    Fields = [
        erlaneum_rlp:encode_integer(maps:get(chain_id, Tx)),
        erlaneum_rlp:encode_integer(maps:get(nonce, Tx)),
        erlaneum_rlp:encode_integer(maps:get(max_priority_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer(maps:get(max_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer(maps:get(gas_limit, Tx)),
        encode_address(maps:get(to, Tx)),
        erlaneum_rlp:encode_integer(maps:get(value, Tx)),
        erlaneum_rlp:encode(maps:get(data, Tx)),
        encode_access_list(maps:get(access_list, Tx)),
        erlaneum_rlp:encode_integer(V),
        erlaneum_rlp:encode(R),
        erlaneum_rlp:encode(S)
    ],
    <<?TYPE_BYTE, (erlaneum_rlp:encode(Fields))/binary>>.

%%============================================================================
%% Internal helpers
%%============================================================================

encode_address(<<>>) ->
    erlaneum_rlp:encode(<<>>);
encode_address(Addr) when byte_size(Addr) =:= 20 ->
    erlaneum_rlp:encode(Addr).

encode_access_list([]) ->
    erlaneum_rlp:encode([]);
encode_access_list(Entries) ->
    EncodeEntry = fun({Addr, StorageKeys}) ->
        EncAddr = erlaneum_rlp:encode(Addr),
        EncKeys = erlaneum_rlp:encode([erlaneum_rlp:encode(K) || K <- StorageKeys]),
        erlaneum_rlp:encode([EncAddr, EncKeys])
    end,
    erlaneum_rlp:encode([EncodeEntry(E) || E <- Entries]).
