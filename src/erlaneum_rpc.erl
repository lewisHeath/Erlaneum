-module(erlaneum_rpc).
-export([request/2, request/3,
         get_transaction_count/2, get_transaction_count/3,
         get_chain_id/0, get_chain_id/1,
         estimate_gas/1, estimate_gas/2,
         get_block_by_number/2, get_block_by_number/3,
         send_raw_transaction/1, send_raw_transaction/2,
         max_priority_fee_per_gas/0, max_priority_fee_per_gas/1,
         hex_to_int/1, rpc_url/0]).

%%============================================================================
%% JSON-RPC transport over HTTP.
%%
%% Uses OTP 28's built-in json module and inets httpc.
%% The RPC endpoint defaults to the env var ERLANEUM_RPC_URL or
%% a localhost default.  Each function accepts an optional RPC URL
%% as the last argument.
%%============================================================================

-define(DEFAULT_RPC, <<"http://localhost:8545">>).

%%============================================================================
%% request/2,3 — low-level JSON-RPC call.
%%============================================================================

request(Method, Params) ->
    request(Method, Params, rpc_url()).

request(Method, Params, RpcUrl) ->
    Id = erlang:unique_integer([positive]),
    Body = json:encode(#{
        <<"jsonrpc">> => <<"2.0">>,
        <<"method">>  => atom_to_binary(Method),
        <<"params">>  => Params,
        <<"id">>      => Id
    }),
    case http_post(RpcUrl, Body) of
        {ok, {{_, 200, _}, _Headers, RespBody}} ->
            #{<<"result">> := Result} = json:decode(list_to_binary(RespBody)),
            {ok, Result};
        {ok, {{_, Status, _}, _Headers, _Body}} ->
            {error, {http_error, Status}};
        {error, Reason} ->
            {error, Reason}
    end.

%%============================================================================
%% get_transaction_count/2,3 — eth_getTransactionCount
%%============================================================================

get_transaction_count(Address, Block) ->
    get_transaction_count(Address, Block, rpc_url()).

get_transaction_count(Address, Block, RpcUrl) ->
    AddrHex = erlaneum_hex:bin_to_hex(Address, 20),
    BlockTag = block_tag(Block),
    case request(eth_getTransactionCount, [AddrHex, BlockTag], RpcUrl) of
        {ok, Hex} -> {ok, hex_to_int(Hex)};
        Other     -> Other
    end.

%%============================================================================
%% get_chain_id/0,1 — eth_chainId
%%============================================================================

get_chain_id() ->
    get_chain_id(rpc_url()).

get_chain_id(RpcUrl) ->
    case request(eth_chainId, [], RpcUrl) of
        {ok, Hex} -> {ok, hex_to_int(Hex)};
        Other     -> Other
    end.

%%============================================================================
%% estimate_gas/1,2 — eth_estimateGas
%%============================================================================

estimate_gas(TxParams) ->
    estimate_gas(TxParams, rpc_url()).

estimate_gas(TxParams, RpcUrl) ->
    case request(eth_estimateGas, [TxParams], RpcUrl) of
        {ok, Hex} -> {ok, hex_to_int(Hex)};
        Other     -> Other
    end.

%%============================================================================
%% get_block_by_number/2,3 — eth_getBlockByNumber
%%============================================================================

get_block_by_number(Block, FullTxs) ->
    get_block_by_number(Block, FullTxs, rpc_url()).

get_block_by_number(Block, FullTxs, RpcUrl) ->
    BlockTag = block_tag(Block),
    case request(eth_getBlockByNumber, [BlockTag, FullTxs], RpcUrl) of
        {ok, Result} -> {ok, Result};
        Other        -> Other
    end.

%%============================================================================
%% send_raw_transaction/1,2 — eth_sendRawTransaction
%%============================================================================

send_raw_transaction(SignedTxBin) ->
    send_raw_transaction(SignedTxBin, rpc_url()).

send_raw_transaction(SignedTxBin, RpcUrl) ->
    %% Use fixed-width hex so leading zero nibbles (e.g. type byte 0x02)
    %% are preserved — minimal encoding would turn 0x02 into 0x2.
    TxHex = erlaneum_hex:bin_to_hex(SignedTxBin, byte_size(SignedTxBin)),
    case request(eth_sendRawTransaction, [TxHex], RpcUrl) of
        {ok, Hash} -> {ok, Hash};
        Other      -> Other
    end.

%%============================================================================
%% max_priority_fee_per_gas/0,1 — eth_maxPriorityFeePerGas
%%============================================================================

max_priority_fee_per_gas() ->
    max_priority_fee_per_gas(rpc_url()).

max_priority_fee_per_gas(RpcUrl) ->
    case request(eth_maxPriorityFeePerGas, [], RpcUrl) of
        {ok, Hex} -> {ok, hex_to_int(Hex)};
        Other     -> Other
    end.

%%============================================================================
%% Internal
%%============================================================================

rpc_url() ->
    case os:getenv("ERLANEUM_RPC_URL") of
        false -> ?DEFAULT_RPC;
        Url   -> list_to_binary(Url)
    end.

block_tag(N) when is_integer(N) ->
    erlaneum_hex:bin_to_hex(binary:encode_unsigned(N));
block_tag(Atom) when is_atom(Atom) ->
    atom_to_binary(Atom).

hex_to_int(<<"0x", Hex/binary>>) ->
    Bin = erlaneum_hex:hex_to_bin(<<"0x", Hex/binary>>),
    binary:decode_unsigned(Bin).

http_post(Url, Body) ->
    inets:start(),
    ssl:start(),
    BodyBin = iolist_to_binary(Body),
    Request = {binary_to_list(Url), [],
               "application/json", binary_to_list(BodyBin)},
    httpc:request(post, Request, [{timeout, 30000}], []).
