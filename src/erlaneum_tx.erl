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
    Fields = tx_fields(Tx),
    <<?TYPE_BYTE, (erlaneum_rlp:encode(Fields))/binary>>.

%%============================================================================
%% serialize_signed/2 — produce the signed type-2 payload.
%%
%%   Appends v, r, s to the unsigned field list.
%%   v is the recovery ID (0 or 1) for EIP-1559 — NOT the legacy +27 formula.
%%============================================================================
serialize_signed(Tx, {R, S, V}) ->
    Fields = tx_fields(Tx) ++ [
        erlaneum_rlp:encode_integer_binary(V),
        R,
        S
    ],
    <<?TYPE_BYTE, (erlaneum_rlp:encode(Fields))/binary>>.

%%============================================================================
%% Internal: build the raw (unencoded) field list for the tx.
%% Each element is either a binary (byte string) or a list.
%% erlaneum_rlp:encode/1 will handle the final RLP encoding.
%%============================================================================
tx_fields(Tx) ->
    [
        erlaneum_rlp:encode_integer_binary(maps:get(chain_id, Tx)),
        erlaneum_rlp:encode_integer_binary(maps:get(nonce, Tx)),
        erlaneum_rlp:encode_integer_binary(maps:get(max_priority_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer_binary(maps:get(max_fee_per_gas, Tx)),
        erlaneum_rlp:encode_integer_binary(maps:get(gas_limit, Tx)),
        case maps:get(to, Tx) of <<>> -> <<>>; A -> A end,
        erlaneum_rlp:encode_integer_binary(maps:get(value, Tx)),
        maps:get(data, Tx),
        access_list_raw(maps:get(access_list, Tx))
    ].

access_list_raw([]) -> [];
access_list_raw(Entries) ->
    [[Addr, [K || K <- Keys]] || {Addr, Keys} <- Entries].
