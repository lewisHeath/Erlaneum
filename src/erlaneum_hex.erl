-module(erlaneum_hex).
-export([hex_to_bin/1, hex_to_bin/2, bin_to_hex/1, bin_to_hex/2]).

%%============================================================================
%% Minimal hex decoding — strips leading zero bytes from the result.
%%    hex_to_bin(<<"0x0">>)     -> <<0>>
%%    hex_to_bin(<<"0xff">>)    -> <<255>>
%%    hex_to_bin(<<"0x0001">>)  -> <<1>>
%%============================================================================
hex_to_bin(<<"0x", Hex/binary>>) ->
    Bin = decode_hex(Hex),
    strip_leading_zeros(Bin).

%%============================================================================
%% Fixed-width hex decoding — validates the decoded binary has exactly
%% Size bytes.  Use for addresses (20 bytes) and hashes (32 bytes).
%%    hex_to_bin(<<"0x94f6...">>, 20) -> 20-byte address
%%    hex_to_bin(<<"0xd4e5...">>, 32) -> 32-byte hash
%%============================================================================
hex_to_bin(<<"0x", Hex/binary>>, Size) when is_integer(Size), Size > 0 ->
    Bin = decode_hex(Hex),
    Actual = byte_size(Bin),
    case Actual of
        Size -> Bin;
        _    -> error({bad_length, {expected, Size}, {got, Actual}})
    end.

%%============================================================================
%% Minimal hex encoding — no leading zeros.
%%    bin_to_hex(<<0>>)       -> <<"0x0">>
%%    bin_to_hex(<<255>>)     -> <<"0xff">>
%%    bin_to_hex(<<0, 1>>)    -> <<"0x1">>
%%    bin_to_hex(<<>>)        -> <<"0x0">>
%%============================================================================
bin_to_hex(<<>>) ->
    <<"0x0">>;
bin_to_hex(Bin) ->
    Stripped = strip_leading_zeros(Bin),
    Hex = binary:encode_hex(Stripped, lowercase),
    <<"0x", (strip_leading_zero_chars(Hex))/binary>>.

%%============================================================================
%% Fixed-width hex encoding — zero-pads on the left to exactly Size bytes.
%%    bin_to_hex(<<1, 2, 3>>, 20)  -> "0x" ++ 34 zeros ++ "010203"
%%    bin_to_hex(<<0, 0>>, 32)     -> "0x" ++ 64 zeros
%% Errors if the binary is larger than Size bytes.
%%============================================================================
bin_to_hex(Bin, Size) when byte_size(Bin) =< Size ->
    PadLen = Size - byte_size(Bin),
    Padded = <<0:(PadLen * 8), Bin/binary>>,
    <<"0x", (binary:encode_hex(Padded, lowercase))/binary>>;
bin_to_hex(Bin, Size) ->
    error({bad_length, {expected_max, Size}, {got, byte_size(Bin)}}).

%%============================================================================
%% Internal: decode even-length hex, left-padding odd-length input with a zero.
%%============================================================================
decode_hex(Hex) when byte_size(Hex) rem 2 =:= 0 ->
    binary:decode_hex(Hex);
decode_hex(Hex) ->
    binary:decode_hex(<<"0", Hex/binary>>).

%%============================================================================
%% Internal: strip leading zero characters from hex output.
%% "00" -> "0" (keep at least one char), "01" -> "1", "FF" -> "FF".
%%============================================================================
strip_leading_zero_chars(<<"0", Rest/binary>>) when Rest /= <<>> ->
    strip_leading_zero_chars(Rest);
strip_leading_zero_chars(Hex) ->
    Hex.

%%============================================================================
%% Internal: strip leading zero bytes.  If all bytes are zero, return <<0>>.
%%============================================================================
strip_leading_zeros(Bin) ->
    strip_leading_zeros(Bin, 0).

strip_leading_zeros(Bin, N) when byte_size(Bin) > N ->
    case binary:at(Bin, N) of
        0 -> strip_leading_zeros(Bin, N + 1);
        _ -> binary:part(Bin, N, byte_size(Bin) - N)
    end;
strip_leading_zeros(_Bin, _N) ->
    <<0>>.
