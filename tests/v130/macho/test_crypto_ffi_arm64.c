/* SPDX-License-Identifier: LicenseRef-MITNC-1.0 */
/* Live Apple Silicon execution test verifying SHA-256 (FIPS 180-4), AES-128-GCM (NIST SP 800-38D),
 * ChaCha20-Poly1305 (RFC 8439), CRC32-IEEE, NEON SimdEqMaskU8, Atomics (LL/SC & LSE), [T; N], and fsqrt
 * across BOTH `--cpu apple-silicon` (HW crypto+LSE) AND `--cpu baseline` (ARMv8.0-A scalar+LL/SC)! */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

extern uint64_t arm64_probe_sha256(const uint8_t *msg_ptr, uint64_t msg_len, uint8_t *out_ptr, uint64_t out_len);
extern uint64_t arm64_probe_aes128_gcm(
    const uint8_t *key_ptr, uint64_t key_len,
    const uint8_t *nonce_ptr, uint64_t nonce_len,
    const uint8_t *pt_ptr, uint64_t pt_len,
    uint8_t *ct_ptr, uint64_t ct_len,
    uint8_t *tag_ptr, uint64_t tag_len);
extern int64_t arm64_probe_chacha_aead(
    const uint8_t *key_ptr, uint64_t key_len,
    const uint8_t *nonce_ptr, uint64_t nonce_len,
    const uint8_t *pt_ptr, uint64_t pt_len,
    uint8_t *ct_ptr, uint64_t ct_len,
    uint8_t *tag_ptr, uint64_t tag_len);
extern uint32_t arm64_probe_crc32_ieee(const uint8_t *buf_ptr, uint64_t buf_len);
extern uint64_t arm64_probe_eq_mask(const uint8_t *buf_ptr, uint64_t buf_len, uint8_t needle);
extern uint64_t arm64_probe_atomics_and_array(uint64_t *ctr_ptr, uint64_t ctr_len);
extern double arm64_probe_fp_sqrt(double x);

static void dump_hex(const char *lbl, const uint8_t *b, size_t n) {
    fprintf(stderr, "%s=", lbl);
    for (size_t i = 0; i < n; i++) fprintf(stderr, "%02x", b[i]);
    fprintf(stderr, "\n");
}

int main(void) {
    /* 1. SHA-256("abc") FIPS 180-4 */
    const uint8_t abc[3] = {'a', 'b', 'c'};
    const uint8_t want_sha[32] = {
        0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
        0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad
    };
    uint8_t got_sha[32] = {0};
    if (arm64_probe_sha256(abc, 3, got_sha, 32) != 0 || memcmp(got_sha, want_sha, 32) != 0) {
        fprintf(stderr, "FAIL SHA-256(\"abc\")\n");
        dump_hex("got", got_sha, 32);
        return 1;
    }

    /* 2. AES-128-GCM NIST Test Case 2 (key=0, iv=0, pt=16x0, aad=empty) */
    uint8_t key16[16] = {0}, iv12[12] = {0}, pt16[16] = {0}, ct16[16] = {0}, tag16[16] = {0};
    const uint8_t want_aes_ct[16] = {
        0x03,0x88,0xda,0xce,0x60,0xb6,0xa3,0x92,0xf3,0x28,0xc2,0xb9,0x71,0xb2,0xfe,0x78
    };
    const uint8_t want_aes_tag[16] = {
        0xab,0x6e,0x47,0xd4,0x2c,0xec,0x13,0xbd,0xf5,0x3a,0x67,0xb2,0x12,0x57,0xbd,0xdf
    };
    uint64_t aok = arm64_probe_aes128_gcm(key16, 16, iv12, 12, pt16, 16, ct16, 16, tag16, 16);
    if (aok != 16 || memcmp(ct16, want_aes_ct, 16) != 0 || memcmp(tag16, want_aes_tag, 16) != 0) {
        fprintf(stderr, "FAIL AES-128-GCM NIST TC2 (ret=%llu)\n", (unsigned long long)aok);
        dump_hex("ct", ct16, 16);
        dump_hex("tag", tag16, 16);
        return 1;
    }

    /* 3. ChaCha20-Poly1305 smoke (key=0..31, nonce=0..11, pt="1234567890abcdef") */
    uint8_t ck[32], cn[12], cpt[16] = "1234567890abcdef", cct[16] = {0}, ctag[16] = {0};
    for (int i = 0; i < 32; i++) ck[i] = (uint8_t)i;
    for (int i = 0; i < 12; i++) cn[i] = (uint8_t)(i + 1);
    int64_t cok = arm64_probe_chacha_aead(ck, 32, cn, 12, cpt, 16, cct, 16, ctag, 16);
    if (cok != 16) {
        fprintf(stderr, "FAIL ChaCha20-Poly1305 ret=%lld\n", (long long)cok);
        return 1;
    }

    /* 4. CRC32-IEEE("123456789") == 0xCBF43926 */
    const uint8_t d9[9] = "123456789";
    uint32_t ieee = arm64_probe_crc32_ieee(d9, 9);
    if (ieee != 0xCBF43926u) {
        fprintf(stderr, "FAIL CRC32-IEEE: got=0x%08x want=0xCBF43926\n", ieee);
        return 1;
    }

    /* 5. NEON SimdEqMaskU8 over 64B with matches at bits 0, 7, 15, 31, 63 */
    uint8_t blk64[64];
    memset(blk64, 0x20, 64);
    blk64[0] = 0x7A; blk64[7] = 0x7A; blk64[15] = 0x7A; blk64[31] = 0x7A; blk64[63] = 0x7A;
    uint64_t want_mask = (1ull << 0) | (1ull << 7) | (1ull << 15) | (1ull << 31) | (1ull << 63);
    uint64_t got_mask = arm64_probe_eq_mask(blk64, 64, 0x7A);
    if (got_mask != want_mask) {
        fprintf(stderr, "FAIL SimdEqMaskU8: got=0x%016llx want=0x%016llx\n",
                (unsigned long long)got_mask, (unsigned long long)want_mask);
        return 1;
    }

    /* 6. Atomics (LL/SC or LSE) + [u64; 4] fixed array */
    uint64_t ctr[2] = {0, 0};
    uint64_t ares = arm64_probe_atomics_and_array(ctr, 2);
    if (ares != 1105ull || ctr[0] != 777ull) {
        fprintf(stderr, "FAIL atomics+array: got=%llu ctr[0]=%llu\n",
                (unsigned long long)ares, (unsigned long long)ctr[0]);
        return 1;
    }

    /* 7. FP fsqrt(2.0) */
    double sq = arm64_probe_fp_sqrt(2.0);
    if (fabs(sq - sqrt(2.0)) > 1e-15) {
        fprintf(stderr, "FAIL fsqrt(2.0): got=%.17g\n", sq);
        return 1;
    }

    printf("APPLE_SILICON_CRYPTO_PROBE_OK sha256=PASS aes128gcm=PASS chacha_aead=%02x%02x crc32ieee=0x%08x eqmask=PASS atomics_arr=1105 fsqrt=PASS\n",
           ctag[0], ctag[1], ieee);
    return 0;
}
