-module(erlaneum).
-export([send_transaction/3, send_transaction/4]).

%%============================================================================
%% erlaneum — top-level Ethereum client API.
%%
%% send_transaction(PrivKey, To, Value) -> {ok, TxHash} | {error, Reason}
%% send_transaction(PrivKey, To, Value, Opts) -> {ok, TxHash} | {error, Reason}
%%
%% End-to-end send on a testnet:
%%   1. Derive sender address from private key
%%   2. Assemble a type-2 transaction (fetches nonce, gas, fees from RPC)
%%   3. Sign the transaction
%%   4. Broadcast via eth_sendRawTransaction
%%
%% Opts is a map that can override any transaction field (gas_limit,
%% max_fee_per_gas, nonce, chain_id, data, etc.) and set the RPC URL
%% via the `rpc_url` key.
%%============================================================================

send_transaction(PrivKey, To, Value) ->
    send_transaction(PrivKey, To, Value, #{}).

send_transaction(PrivKey, To, Value, Opts) when is_binary(PrivKey),
                                                byte_size(PrivKey) =:= 32,
                                                is_binary(To),
                                                (byte_size(To) =:= 20 orelse
                                                 byte_size(To) =:= 0),
                                                is_integer(Value),
                                                Value >= 0,
                                                is_map(Opts) ->
    RpcUrl = maps:get(rpc_url, Opts, erlaneum_rpc:rpc_url()),

    %% Build params for tx assembly
    Params = maps:merge(#{
        private_key => PrivKey,
        to => To,
        value => Value,
        data => maps:get(data, Opts, <<>>)
    }, maps:remove(rpc_url, Opts)),

    %% 1-2. Assemble transaction (derives address, fetches gas/nonce/chain)
    {ok, Tx} = erlaneum_tx_builder:assemble(Params, RpcUrl),

    %% 3. Sign
    Signed = erlaneum_sign:sign_tx(Tx, PrivKey),

    %% 4. Broadcast
    erlaneum_rpc:send_raw_transaction(Signed, RpcUrl).
