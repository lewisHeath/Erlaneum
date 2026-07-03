-module(erlaneum_tx_builder).
-export([assemble/1, assemble/2]).

%%============================================================================
%% Transaction assembly — fills in gas, fees, nonce, and chain ID from
%% a JSON-RPC endpoint so the caller only needs to specify from/to/value/data.
%%
%% assemble(Params) -> {ok, Tx} | {error, Reason}
%% assemble(Params, RpcUrl) -> {ok, Tx} | {error, Reason}
%%
%% Required Params:
%%   private_key :: binary()   — 32-byte private key (for nonce lookup)
%%   to          :: binary()   — 20-byte address, or <<>> for contract creation
%%   value       :: non_neg_integer()
%%
%% Optional Params (all can be overridden):
%%   data                  :: binary()    — default <<>>
%%   gas_limit             :: integer()   — from eth_estimateGas if absent
%%   max_priority_fee_per_gas :: integer() — 2 gwei default if absent
%%   max_fee_per_gas       :: integer()   — computed from baseFee if absent
%%   nonce                 :: integer()   — from eth_getTransactionCount if absent
%%   chain_id              :: integer()   — from eth_chainId if absent
%%============================================================================

assemble(Params) ->
    assemble(Params, erlaneum_rpc:rpc_url()).

assemble(Params, RpcUrl) when is_map(Params) ->
    try
        PrivKey = maps:get(private_key, Params),
        FromAddr = erlaneum_address:from_private_key(PrivKey),
        To = maps:get(to, Params),
        Value = maps:get(value, Params),
        Data = maps:get(data, Params, <<>>),

        %% Fetch chain values from RPC
        Nonce = fetch_nonce(Params, FromAddr, RpcUrl),
        ChainId = fetch_chain_id(Params, RpcUrl),
        GasLimit = fetch_gas_limit(Params, FromAddr, To, Value, Data, RpcUrl),
        {MaxPri, MaxFee} = fetch_fees(Params, RpcUrl),

        Tx = erlaneum_tx:new(#{
            chain_id => ChainId,
            nonce => Nonce,
            max_priority_fee_per_gas => MaxPri,
            max_fee_per_gas => MaxFee,
            gas_limit => GasLimit,
            to => To,
            value => Value,
            data => Data,
            access_list => []
        }),
        {ok, Tx}
    catch
        throw:{error, _} = Err -> Err;
        error:{badkey, _} -> {error, missing_required_param}
    end.

%%============================================================================
%% Internal: fetch each field, allowing overrides from Params map.
%%============================================================================

fetch_nonce(Params, FromAddr, RpcUrl) ->
    case maps:find(nonce, Params) of
        {ok, N} -> N;
        error ->
            {ok, N} = erlaneum_rpc:get_transaction_count(FromAddr, pending, RpcUrl),
            N
    end.

fetch_chain_id(Params, RpcUrl) ->
    case maps:find(chain_id, Params) of
        {ok, C} -> C;
        error ->
            {ok, C} = erlaneum_rpc:get_chain_id(RpcUrl),
            C
    end.

fetch_gas_limit(Params, FromAddr, To, Value, Data, RpcUrl) ->
    case maps:find(gas_limit, Params) of
        {ok, G} -> G;
        error ->
            TxParams = #{
                <<"from">> => erlaneum_hex:bin_to_hex(FromAddr, 20),
                <<"value">> => erlaneum_hex:bin_to_hex(erlaneum_rlp:encode_integer_binary(Value)),
                <<"data">> => erlaneum_hex:bin_to_hex(Data)
            },
            TxParams2 = case To of
                <<>> -> TxParams;
                _    -> TxParams#{<<"to">> => erlaneum_hex:bin_to_hex(To, 20)}
            end,
            {ok, G} = erlaneum_rpc:estimate_gas(TxParams2, RpcUrl),
            G
    end.

fetch_fees(Params, RpcUrl) ->
    MaxPri = case maps:find(max_priority_fee_per_gas, Params) of
        {ok, P} -> P;
        error ->
            case erlaneum_rpc:max_priority_fee_per_gas(RpcUrl) of
                {ok, P} -> P;
                {error, _} -> 2000000000  %% 2 gwei fallback
            end
    end,
    MaxFee = case maps:find(max_fee_per_gas, Params) of
        {ok, F} -> F;
        error ->
            {ok, Block} = erlaneum_rpc:get_block_by_number(latest, false, RpcUrl),
            #{<<"baseFeePerGas">> := BaseFeeHex} = Block,
            BaseFee = erlaneum_rpc:hex_to_int(BaseFeeHex),
            %% maxFeePerGas = 2 * baseFee + maxPriorityFeePerGas (EIP-1559 safe margin)
            2 * BaseFee + MaxPri
    end,
    {MaxPri, MaxFee}.
