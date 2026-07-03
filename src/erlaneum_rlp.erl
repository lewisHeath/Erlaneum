-module(erlaneum_rlp).
-export([encode/1, decode/1, encode_integer/1, encode_integer_binary/1]).

%%============================================================================
%% RLP (Recursive Length Prefix) encoder/decoder.
%%
%% Types:
%%   rlp_item() :: binary() | [rlp_item()]
%%
%% Prefix byte ranges:
%%   [0x00..0x7f]  single byte (itself)
%%   [0x80..0xb7]  short string  (0-55 bytes)
%%   [0xb8..0xbf]  long string   (>55 bytes)
%%   [0xc0..0xf7]  short list    (0-55 byte payload)
%%   [0xf8..0xff]  long list     (>55 byte payload)
%%============================================================================

%%============================================================================
%% encode/1
%%============================================================================

encode(Item) when is_binary(Item) ->
    encode_binary(Item);
encode(Items) when is_list(Items) ->
    encode_list(Items).

%% -- binary encoding --------------------------------------------------------

encode_binary(<<Byte>>) when Byte < 16#80 ->
    %% Single byte in [0x00..0x7f] — the byte itself.
    %% Exception: a single 0x00 byte.  In Ethereum, the integer 0 is
    %% canonically encoded as the empty byte array (0x80), but a literal
    %% byte 0x00 in a binary RLP-encodes as 0x00.  Callers are responsible
    %% for using the correct representation for their use case.
    <<Byte>>;
encode_binary(Bin) ->
    Len = byte_size(Bin),
    encode_length_prefix(Bin, Len, 16#80).

%% -- list encoding ----------------------------------------------------------

encode_list(Items) ->
    Payload = iolist_to_binary([encode(I) || I <- Items]),
    encode_length_prefix(Payload, byte_size(Payload), 16#c0).

%% -- length-prefix helper ---------------------------------------------------

encode_length_prefix(Payload, Len, Base) when Len =< 55 ->
    <<(Base + Len), Payload/binary>>;
encode_length_prefix(Payload, Len, Base) ->
    LenBin = encode_integer_binary(Len),
    <<(Base + 55 + byte_size(LenBin)), LenBin/binary, Payload/binary>>.

%% Encode a non-negative integer as a minimal big-endian binary.
%% 0 -> <<>> (empty binary), positive values use the fewest bytes.
encode_integer_binary(0) -> <<>>;
encode_integer_binary(N) when N > 0 ->
    binary:encode_unsigned(N).

%%============================================================================
%% encode_integer/1 — convenience: RLP-encode a non-negative integer.
%%
%% Encodes 0 as 0x80 (empty byte array).  This is the canonical Ethereum
%% representation for scalar zero values (nonce=0, value=0, etc.).
%%============================================================================
encode_integer(N) when is_integer(N), N >= 0 ->
    encode(encode_integer_binary(N)).

%%============================================================================
%% decode/1 — returns {Item, Rest} where Rest is the remaining binary.
%%============================================================================

decode(<<>>) ->
    error(empty);
decode(<<Prefix, Rest/binary>>) ->
    decode_prefix(Prefix, Rest).

%% -- single byte [0x00..0x7f] -----------------------------------------------

decode_prefix(Prefix, Rest) when Prefix < 16#80 ->
    {<<Prefix>>, Rest};

%% -- short string [0x80..0xb7] ----------------------------------------------

decode_prefix(Prefix, Rest) when Prefix =< 16#b7 ->
    Len = Prefix - 16#80,
    <<Str:Len/binary, Rest2/binary>> = Rest,
    {Str, Rest2};

%% -- long string [0xb8..0xbf] -----------------------------------------------

decode_prefix(Prefix, Rest) when Prefix =< 16#bf ->
    LenLen = Prefix - 16#b7,
    <<Len:((LenLen * 8))/integer-unsigned-big, Rest2/binary>> = Rest,
    <<Str:Len/binary, Rest3/binary>> = Rest2,
    {Str, Rest3};

%% -- short list [0xc0..0xf7] ------------------------------------------------

decode_prefix(Prefix, Rest) when Prefix =< 16#f7 ->
    PayloadLen = Prefix - 16#c0,
    <<Payload:PayloadLen/binary, Rest2/binary>> = Rest,
    {decode_list_items(Payload, []), Rest2};

%% -- long list [0xf8..0xff] -------------------------------------------------

decode_prefix(Prefix, Rest) when Prefix =< 16#ff ->
    LenLen = Prefix - 16#f7,
    <<PayloadLen:((LenLen * 8))/integer-unsigned-big, Rest2/binary>> = Rest,
    <<Payload:PayloadLen/binary, Rest3/binary>> = Rest2,
    {decode_list_items(Payload, []), Rest3}.

%% -- recursive list item decoding -------------------------------------------

decode_list_items(<<>>, Acc) ->
    lists:reverse(Acc);
decode_list_items(Bin, Acc) ->
    {Item, Rest} = decode(Bin),
    decode_list_items(Rest, [Item | Acc]).
