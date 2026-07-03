/*
 * erlaneum_keccak.c — Keccak-256 NIF binding.
 *
 * Implements the Keccak-f[1600] permutation (24 rounds) with the ORIGINAL
 * Keccak padding (0x01 domain separator), NOT the NIST SHA3 variant (0x06).
 * This is the critical distinction flagged in guide.md §1.
 */
#include <erl_nif.h>
#include <stdint.h>
#include <string.h>

/* ── Keccak-f[1600] ──────────────────────────────────────────────────────── */

#define KECCAK_ROUNDS 24
#define KECCAK_RATE   136   /* 1088 bits — for Keccak-256 */
#define KECCAK_OUTPUT 32    /* 256 bits */

/* Round constants for ι (iota) step */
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

/* Rotation offsets for ρ (rho) step */
static const int ROT[25] = {
     0,  1, 62, 28, 27,
    36, 44,  6, 55, 20,
     3, 10, 43, 25, 39,
    41, 45, 15, 21,  8,
    18,  2, 61, 56, 14
};

/* π (pi) step permutation: destination index for each source index */
static const int PI[25] = {
     0, 10, 20,  5, 15,
    16,  1, 11, 21,  6,
     7, 17,  2, 12, 22,
    23,  8, 18,  3, 13,
    14, 24,  9, 19,  4
};

static inline uint64_t
rotl64(uint64_t x, int n)
{
    return (x << n) | (x >> (64 - n));
}

static void
keccak_f1600(uint64_t state[25])
{
    int r;
    for (r = 0; r < KECCAK_ROUNDS; r++) {
        /* θ (theta) */
        uint64_t C[5], D[5];
        int i, j;
        for (i = 0; i < 5; i++)
            C[i] = state[i] ^ state[i + 5] ^ state[i + 10]
                 ^ state[i + 15] ^ state[i + 20];
        for (i = 0; i < 5; i++) {
            D[i] = C[(i + 4) % 5] ^ rotl64(C[(i + 1) % 5], 1);
            for (j = 0; j < 25; j += 5)
                state[i + j] ^= D[i];
        }

        /* ρ (rho) + π (pi) combined */
        uint64_t tmp[25];
        for (i = 0; i < 25; i++)
            tmp[i] = state[i];
        for (i = 0; i < 25; i++)
            state[PI[i]] = rotl64(tmp[i], ROT[i]);

        /* χ (chi) */
        for (j = 0; j < 25; j += 5) {
            uint64_t t[5];
            for (i = 0; i < 5; i++)
                t[i] = state[j + i];
            for (i = 0; i < 5; i++)
                state[j + i] = t[i] ^ (~t[(i + 1) % 5] & t[(i + 2) % 5]);
        }

        /* ι (iota) */
        state[0] ^= RC[r];
    }
}

/* ── absorb / squeeze ───────────────────────────────────────────────────── */

static void
keccak256(const uint8_t *input, size_t len, uint8_t output[KECCAK_OUTPUT])
{
    uint64_t state[25] = {0};
    uint8_t  block[KECCAK_RATE];
    size_t   i, offset = 0;

    /* Absorb: process full blocks */
    while (len >= KECCAK_RATE) {
        for (i = 0; i < KECCAK_RATE / 8; i++) {
            uint64_t w;
            memcpy(&w, input + offset + i * 8, 8);
            state[i] ^= w;
        }
        keccak_f1600(state);
        offset += KECCAK_RATE;
        len    -= KECCAK_RATE;
    }

    /* Last block with padding */
    memset(block, 0, KECCAK_RATE);
    memcpy(block, input + offset, len);
    /* Original Keccak padding: 0x01, then 0x00…, then final 0x80 */
    block[len]      = 0x01;
    block[KECCAK_RATE - 1] ^= 0x80;

    for (i = 0; i < KECCAK_RATE / 8; i++) {
        uint64_t w;
        memcpy(&w, block + i * 8, 8);
        state[i] ^= w;
    }
    keccak_f1600(state);

    /* Squeeze: extract 32 bytes */
    for (i = 0; i < 4; i++) {
        uint64_t w = state[i];
        memcpy(output + i * 8, &w, 8);
    }
}

/* ── NIF interface ───────────────────────────────────────────────────────── */

static ERL_NIF_TERM
keccak256_nif(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[])
{
    ErlNifBinary input, output;

    if (!enif_inspect_binary(env, argv[0], &input))
        return enif_make_badarg(env);

    if (!enif_alloc_binary(KECCAK_OUTPUT, &output))
        return enif_make_badarg(env);

    keccak256(input.data, input.size, output.data);

    return enif_make_binary(env, &output);
}

static ErlNifFunc nif_funcs[] = {
    {"keccak256", 1, keccak256_nif}
};

ERL_NIF_INIT(erlaneum_keccak, nif_funcs, NULL, NULL, NULL, NULL)
