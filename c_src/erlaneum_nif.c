/*
 * erlaneum_nif.c — Combined NIF for erlaneum.
 *
 * Contains both Keccak-256 and secp256k1 bindings in a single shared
 * library, registered under the erlaneum_nif Erlang module.
 */
#include <erl_nif.h>
#include <secp256k1.h>
#include <secp256k1_recovery.h>
#include <stdint.h>
#include <string.h>

/* ═══════════════════════════════════════════════════════════════════════════
 * Keccak-256
 * ═════════════════════════════════════════════════════════════════════════ */

#define KECCAK_ROUNDS 24
#define KECCAK_RATE   136
#define KECCAK_OUTPUT 32

static const uint64_t RC[KECCAK_ROUNDS] = {
    0x0000000000000001ULL, 0x0000000000008082ULL,
    0x800000000000808aULL, 0x8000000080008000ULL,
    0x000000000000808bULL, 0x0000000080000001ULL,
    0x8000000080008081ULL, 0x8000000000008009ULL,
    0x000000000000008aULL, 0x0000000000000088ULL,
    0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL,
    0x8000000000008089ULL, 0x8000000000008003ULL,
    0x8000000000008002ULL, 0x8000000000000080ULL,
    0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL,
    0x0000000080000001ULL, 0x8000000080008008ULL
};

static const int ROT[25] = {
     0,  1, 62, 28, 27,
    36, 44,  6, 55, 20,
     3, 10, 43, 25, 39,
    41, 45, 15, 21,  8,
    18,  2, 61, 56, 14
};

static const int PI_TABLE[25] = {
     0, 10, 20,  5, 15,
    16,  1, 11, 21,  6,
     7, 17,  2, 12, 22,
    23,  8, 18,  3, 13,
    14, 24,  9, 19,  4
};

static inline uint64_t rotl64(uint64_t x, int n) {
    return (x << n) | (x >> (64 - n));
}

static void keccak_f1600(uint64_t state[25]) {
    int r, i, j;
    for (r = 0; r < KECCAK_ROUNDS; r++) {
        uint64_t C[5], D[5];
        for (i = 0; i < 5; i++)
            C[i] = state[i] ^ state[i+5] ^ state[i+10]
                 ^ state[i+15] ^ state[i+20];
        for (i = 0; i < 5; i++) {
            D[i] = C[(i+4)%5] ^ rotl64(C[(i+1)%5], 1);
            for (j = 0; j < 25; j += 5)
                state[i+j] ^= D[i];
        }
        uint64_t tmp[25];
        for (i = 0; i < 25; i++) tmp[i] = state[i];
        for (i = 0; i < 25; i++) state[PI_TABLE[i]] = rotl64(tmp[i], ROT[i]);
        for (j = 0; j < 25; j += 5) {
            uint64_t t[5];
            for (i = 0; i < 5; i++) t[i] = state[j+i];
            for (i = 0; i < 5; i++)
                state[j+i] = t[i] ^ (~t[(i+1)%5] & t[(i+2)%5]);
        }
        state[0] ^= RC[r];
    }
}

static void keccak256_hash(const uint8_t *input, size_t len,
                           uint8_t output[KECCAK_OUTPUT]) {
    uint64_t state[25] = {0};
    uint8_t  block[KECCAK_RATE];
    size_t   i, offset = 0;
    while (len >= KECCAK_RATE) {
        for (i = 0; i < KECCAK_RATE/8; i++) {
            uint64_t w; memcpy(&w, input+offset+i*8, 8); state[i] ^= w;
        }
        keccak_f1600(state);
        offset += KECCAK_RATE; len -= KECCAK_RATE;
    }
    memset(block, 0, KECCAK_RATE);
    memcpy(block, input+offset, len);
    block[len] = 0x01;
    block[KECCAK_RATE-1] ^= 0x80;
    for (i = 0; i < KECCAK_RATE/8; i++) {
        uint64_t w; memcpy(&w, block+i*8, 8); state[i] ^= w;
    }
    keccak_f1600(state);
    for (i = 0; i < 4; i++) {
        uint64_t w = state[i]; memcpy(output+i*8, &w, 8);
    }
}

/* ═══════════════════════════════════════════════════════════════════════════
 * secp256k1
 * ═════════════════════════════════════════════════════════════════════════ */

#define PRIVKEY_LEN  32
#define MSG_HASH_LEN 32
#define COMPACT_SIG  64
#define PUBKEY_UNCOMPRESSED 65

static secp256k1_context *g_ctx = NULL;

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF helpers
 * ═════════════════════════════════════════════════════════════════════════ */

static ERL_NIF_TERM ok_binary(ErlNifEnv *env, const uint8_t *data, size_t len) {
    ErlNifBinary bin;
    if (!enif_alloc_binary(len, &bin)) return enif_make_badarg(env);
    memcpy(bin.data, data, len);
    return enif_make_tuple2(env, enif_make_atom(env, "ok"),
                                 enif_make_binary(env, &bin));
}

static ERL_NIF_TERM error_atom(ErlNifEnv *env, const char *reason) {
    return enif_make_tuple2(env, enif_make_atom(env, "error"),
                                 enif_make_atom(env, reason));
}

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF: keccak256
 * ═════════════════════════════════════════════════════════════════════════ */

static ERL_NIF_TERM
keccak256_nif(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary input, output;
    if (!enif_inspect_binary(env, argv[0], &input))
        return enif_make_badarg(env);
    if (!enif_alloc_binary(KECCAK_OUTPUT, &output))
        return enif_make_badarg(env);
    keccak256_hash(input.data, input.size, output.data);
    return enif_make_binary(env, &output);
}

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF: sign
 * ═════════════════════════════════════════════════════════════════════════ */

static ERL_NIF_TERM
sign_nif(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary msg, key;
    secp256k1_ecdsa_recoverable_signature sig;
    uint8_t compact[COMPACT_SIG];
    int recid;

    if (!enif_inspect_binary(env, argv[0], &msg) || msg.size != MSG_HASH_LEN)
        return enif_make_badarg(env);
    if (!enif_inspect_binary(env, argv[1], &key) || key.size != PRIVKEY_LEN)
        return enif_make_badarg(env);
    if (!secp256k1_ec_seckey_verify(g_ctx, key.data))
        return error_atom(env, "invalid_private_key");
    if (!secp256k1_ecdsa_sign_recoverable(g_ctx, &sig, msg.data, key.data,
                                           NULL, NULL))
        return error_atom(env, "sign_failed");
    if (!secp256k1_ecdsa_recoverable_signature_serialize_compact(g_ctx, compact,
                                                                  &recid, &sig))
        return error_atom(env, "serialize_failed");

    ErlNifBinary r_bin, s_bin;
    if (!enif_alloc_binary(32, &r_bin) || !enif_alloc_binary(32, &s_bin)) {
        if (r_bin.data) enif_release_binary(&r_bin);
        return enif_make_badarg(env);
    }
    memcpy(r_bin.data, compact, 32);
    memcpy(s_bin.data, compact+32, 32);

    return enif_make_tuple2(env, enif_make_atom(env, "ok"),
        enif_make_tuple3(env, enif_make_binary(env, &r_bin),
                              enif_make_binary(env, &s_bin),
                              enif_make_int(env, recid)));
}

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF: recover
 * ═════════════════════════════════════════════════════════════════════════ */

static ERL_NIF_TERM
recover_nif(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary msg, r_sig, s_sig;
    int recid;
    secp256k1_ecdsa_recoverable_signature sig;
    secp256k1_pubkey pubkey;
    uint8_t pubkey_out[PUBKEY_UNCOMPRESSED];
    size_t  pubkey_len = PUBKEY_UNCOMPRESSED;

    if (!enif_inspect_binary(env, argv[0], &msg) || msg.size != MSG_HASH_LEN)
        return enif_make_badarg(env);
    if (!enif_inspect_binary(env, argv[1], &r_sig) || r_sig.size != 32)
        return enif_make_badarg(env);
    if (!enif_inspect_binary(env, argv[2], &s_sig) || s_sig.size != 32)
        return enif_make_badarg(env);
    if (!enif_get_int(env, argv[3], &recid) || recid < 0 || recid > 3)
        return enif_make_badarg(env);

    uint8_t compact[COMPACT_SIG];
    memcpy(compact, r_sig.data, 32);
    memcpy(compact+32, s_sig.data, 32);

    if (!secp256k1_ecdsa_recoverable_signature_parse_compact(g_ctx, &sig,
                                                              compact, recid))
        return error_atom(env, "invalid_signature");
    if (!secp256k1_ecdsa_recover(g_ctx, &pubkey, &sig, msg.data))
        return error_atom(env, "recovery_failed");
    if (!secp256k1_ec_pubkey_serialize(g_ctx, pubkey_out, &pubkey_len,
                                        &pubkey, SECP256K1_EC_UNCOMPRESSED))
        return error_atom(env, "serialize_failed");

    return ok_binary(env, pubkey_out, pubkey_len);
}

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF: derive_public
 * ═════════════════════════════════════════════════════════════════════════ */

static ERL_NIF_TERM
derive_public_nif(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary key;
    secp256k1_pubkey pubkey;
    uint8_t pubkey_out[PUBKEY_UNCOMPRESSED];
    size_t  pubkey_len = PUBKEY_UNCOMPRESSED;

    if (!enif_inspect_binary(env, argv[0], &key) || key.size != PRIVKEY_LEN)
        return enif_make_badarg(env);
    if (!secp256k1_ec_seckey_verify(g_ctx, key.data))
        return error_atom(env, "invalid_private_key");
    if (!secp256k1_ec_pubkey_create(g_ctx, &pubkey, key.data))
        return error_atom(env, "pubkey_create_failed");
    if (!secp256k1_ec_pubkey_serialize(g_ctx, pubkey_out, &pubkey_len,
                                        &pubkey, SECP256K1_EC_UNCOMPRESSED))
        return error_atom(env, "serialize_failed");

    return ok_binary(env, pubkey_out, pubkey_len);
}

/* ═══════════════════════════════════════════════════════════════════════════
 * NIF init
 * ═════════════════════════════════════════════════════════════════════════ */

static int load(ErlNifEnv *env, void **priv_data, ERL_NIF_TERM load_info) {
    g_ctx = secp256k1_context_create(SECP256K1_CONTEXT_SIGN
                                     | SECP256K1_CONTEXT_VERIFY);
    if (!g_ctx) return -1;
    *priv_data = NULL;
    return 0;
}

static void unload(ErlNifEnv *env, void *priv_data) {
    if (g_ctx) { secp256k1_context_destroy(g_ctx); g_ctx = NULL; }
}

static ErlNifFunc nif_funcs[] = {
    {"keccak256",        1, keccak256_nif},
    {"sign",             2, sign_nif},
    {"recover",          4, recover_nif},
    {"derive_public",    1, derive_public_nif}
};

ERL_NIF_INIT(erlaneum_nif, nif_funcs, load, NULL, NULL, unload)
