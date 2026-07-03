-module(erlaneum_address).
-export([from_private_key/1]).

%%============================================================================
%% from_private_key(PrivateKey) -> <<Address:20/binary>>
%%
%% Derives a 20-byte Ethereum address from a 32-byte private key:
%%   1. Derive the uncompressed public key (65 bytes, 0x04 || X || Y)
%%   2. Strip the leading 0x04 prefix byte
%%   3. Keccak-256 hash the remaining 64 bytes
%%   4. Take the last 20 bytes of the hash
%%
%% EIP-55 checksummed formatting will be added later.
%%============================================================================
from_private_key(PrivKey) when byte_size(PrivKey) =:= 32 ->
    {ok, UncompressedPub} = erlaneum_secp256k1:derive_public(PrivKey),
    %% Strip 0x04 prefix: 65 bytes → 64 bytes
    <<16#04, PubKeyNoPrefix:64/binary>> = UncompressedPub,
    %% Keccak-256 hash
    <<_:12/binary, Address:20/binary>> = erlaneum_keccak:keccak256(PubKeyNoPrefix),
    Address.
