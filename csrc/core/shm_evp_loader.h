/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Single-Image OpenSSL 3 EVP AES-256-GCM Loader
 * (`csrc/core/shm_evp_loader.h`).
 *
 * Grounded in `ActorOffheapBioAndShmBatchSafety.lean` (Thms 9-11) and CBMC
 * `6.11.0 --z3` (`kont_oh_evp_admit_meta`, 8/8 negative mutants caught):
 *   1. NEVER uses flat global `RTLD_DEFAULT` lookup (eliminates macOS dyld
 *      split-brain resolving `EVP_CIPHER_CTX_ctrl` from `libboringssl.dylib`
 *      or LibreSSL `libcrypto.46.dylib`!).
 *   2. Opens only explicit versioned OpenSSL 3 shared libraries with
 *      `RTLD_NOW | RTLD_LOCAL` (`RTLD_NOLOAD` reuse tried first).
 *   3. Verifies `OpenSSL_version_num() >= 0x30000000`, `"OpenSSL 3."` banner,
 *      absence of `BORINGSSL_self_test`, and identical non-zero `dladdr.dli_fbase`
 *      across all 12 resolved function pointers BEFORE touching any `EVP_CIPHER_CTX`.
 *   4. Executes NIST SP 800-38D Test Case 14 (AES-256-GCM encrypt, decrypt, and
 *      1-bit flipped tag fail-closed rejection) prior to publishing `ready = 1`.
 */

#ifndef KONT_SHM_EVP_LOADER_H
#define KONT_SHM_EVP_LOADER_H

#include "kont_shm_offheap_io.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define KONT_EVP_CTRL_GCM_SET_IVLEN 0x9
#define KONT_EVP_CTRL_GCM_GET_TAG   0x10
#define KONT_EVP_CTRL_GCM_SET_TAG   0x11

typedef struct evp_cipher_ctx_st kont_evp_ctx_t;
typedef struct evp_cipher_st     kont_evp_cipher_t;

typedef struct kont_evp_vtbl {
    kont_evp_ctx_t          *(*ctx_new)(void);
    void                     (*ctx_free)(kont_evp_ctx_t *);
    const kont_evp_cipher_t *(*aes_256_gcm)(void);
    int (*enc_init)(kont_evp_ctx_t *, const kont_evp_cipher_t *, void *,
                    const unsigned char *, const unsigned char *);
    int (*enc_upd)(kont_evp_ctx_t *, unsigned char *, int *,
                   const unsigned char *, int);
    int (*enc_fin)(kont_evp_ctx_t *, unsigned char *, int *);
    int (*dec_init)(kont_evp_ctx_t *, const kont_evp_cipher_t *, void *,
                    const unsigned char *, const unsigned char *);
    int (*dec_upd)(kont_evp_ctx_t *, unsigned char *, int *,
                   const unsigned char *, int);
    int (*dec_fin)(kont_evp_ctx_t *, unsigned char *, int *);
    int (*ctrl)(kont_evp_ctx_t *, int, int, void *);
    unsigned long (*version_num)(void);
    const char   *(*version_str)(int);
    uint32_t version_u32;
    int      ready;
} kont_evp_vtbl_t;

static pthread_once_t  g_evp_once = PTHREAD_ONCE_INIT;
static kont_evp_vtbl_t g_evp;

static uintptr_t kont_sym_image_base(void *sym) {
    if (!sym) {
        return (uintptr_t)0;
    }
    Dl_info di;
    memset(&di, 0, sizeof(di));
    if (dladdr(sym, &di) == 0 || !di.dli_fbase) {
        return (uintptr_t)0;
    }
    return (uintptr_t)di.dli_fbase;
}

/* NIST SP 800-38D Test Case 14 (AES-256-GCM, K=0^256, IV=0^96, PT=0^128, AAD=empty). */
static void kont_run_evp_kat_tc14(const kont_evp_vtbl_t *t,
                                  int32_t *out_enc_ok,
                                  int32_t *out_dec_ok,
                                  int32_t *out_bad_tag_rej) {
    static const uint8_t want_ct[16] = {
        0xce, 0xa7, 0x40, 0x3d, 0x4d, 0x60, 0x6b, 0x6e,
        0x07, 0x4e, 0xc5, 0xd3, 0xba, 0xf3, 0x9d, 0x18
    };
    static const uint8_t want_tag[16] = {
        0xd0, 0xd1, 0xc8, 0xa7, 0x99, 0x99, 0x6b, 0xf0,
        0x26, 0x5b, 0x98, 0xb5, 0xd4, 0x8a, 0xb9, 0x19
    };
    *out_enc_ok = 0;
    *out_dec_ok = 0;
    *out_bad_tag_rej = 0;

    uint8_t key[32], iv[12], pt[16], ct[16], dec[16], tag[16], bad_tag[16], dummy[16];
    memset(key, 0, sizeof(key));
    memset(iv, 0, sizeof(iv));
    memset(pt, 0, sizeof(pt));
    memset(ct, 0, sizeof(ct));
    memset(dec, 0x55, sizeof(dec));
    memset(tag, 0, sizeof(tag));

    kont_evp_ctx_t *ctx = t->ctx_new();
    if (!ctx) {
        return;
    }
    const kont_evp_cipher_t *cph = t->aes_256_gcm();
    int outl = 0, finl = 0;
    if (cph &&
        t->enc_init(ctx, cph, NULL, NULL, NULL) == 1 &&
        t->ctrl(ctx, KONT_EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1 &&
        t->enc_init(ctx, NULL, NULL, key, iv) == 1 &&
        t->enc_upd(ctx, ct, &outl, pt, 16) == 1 && outl == 16 &&
        t->enc_fin(ctx, dummy, &finl) == 1 &&
        t->ctrl(ctx, KONT_EVP_CTRL_GCM_GET_TAG, 16, tag) == 1 &&
        memcmp(ct, want_ct, 16) == 0 &&
        memcmp(tag, want_tag, 16) == 0) {
        *out_enc_ok = 1;
    }
    t->ctx_free(ctx);
    if (!*out_enc_ok) {
        return;
    }

    ctx = t->ctx_new();
    if (!ctx) {
        return;
    }
    outl = 0; finl = 0;
    if (t->dec_init(ctx, cph, NULL, NULL, NULL) == 1 &&
        t->ctrl(ctx, KONT_EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1 &&
        t->dec_init(ctx, NULL, NULL, key, iv) == 1 &&
        t->dec_upd(ctx, dec, &outl, ct, 16) == 1 && outl == 16 &&
        t->ctrl(ctx, KONT_EVP_CTRL_GCM_SET_TAG, 16, tag) == 1 &&
        t->dec_fin(ctx, dummy, &finl) == 1 &&
        memcmp(dec, pt, 16) == 0) {
        *out_dec_ok = 1;
    }
    memcpy(bad_tag, tag, 16);
    bad_tag[0] ^= 0x01u;
    outl = 0; finl = 0;
    if (t->dec_init(ctx, NULL, NULL, NULL, iv) == 1 &&
        t->dec_upd(ctx, dec, &outl, ct, 16) == 1 &&
        t->ctrl(ctx, KONT_EVP_CTRL_GCM_SET_TAG, 16, bad_tag) == 1 &&
        t->dec_fin(ctx, dummy, &finl) != 1) {
        *out_bad_tag_rej = 1;
    }
    t->ctx_free(ctx);
}

static int kont_load_evp_isolated_handle(void *h) {
    if (!h) {
        return 0;
    }
    static const char *const names[KONT_OH_EVP_SYM_COUNT] = {
        "EVP_CIPHER_CTX_new",
        "EVP_CIPHER_CTX_free",
        "EVP_aes_256_gcm",
        "EVP_EncryptInit_ex",
        "EVP_EncryptUpdate",
        "EVP_EncryptFinal_ex",
        "EVP_DecryptInit_ex",
        "EVP_DecryptUpdate",
        "EVP_DecryptFinal_ex",
        "EVP_CIPHER_CTX_ctrl",
        "OpenSSL_version_num",
        "OpenSSL_version"
    };
    void *raw[KONT_OH_EVP_SYM_COUNT];
    uintptr_t bases[KONT_OH_EVP_SYM_COUNT];
    for (uint32_t i = 0u; i < KONT_OH_EVP_SYM_COUNT; ++i) {
        raw[i] = dlsym(h, names[i]);
        bases[i] = kont_sym_image_base(raw[i]);
        if (!raw[i] || bases[i] == (uintptr_t)0) {
            return 0;
        }
    }
    kont_evp_vtbl_t t;
    memset(&t, 0, sizeof(t));
    *(void **)(&t.ctx_new)     = raw[0];
    *(void **)(&t.ctx_free)    = raw[1];
    *(void **)(&t.aes_256_gcm) = raw[2];
    *(void **)(&t.enc_init)    = raw[3];
    *(void **)(&t.enc_upd)     = raw[4];
    *(void **)(&t.enc_fin)     = raw[5];
    *(void **)(&t.dec_init)    = raw[6];
    *(void **)(&t.dec_upd)     = raw[7];
    *(void **)(&t.dec_fin)     = raw[8];
    *(void **)(&t.ctrl)        = raw[9];
    *(void **)(&t.version_num) = raw[10];
    *(void **)(&t.version_str) = raw[11];

    int32_t has_boring = (dlsym(h, "BORINGSSL_self_test") != NULL) ? 1 : 0;
    uint32_t ver = (uint32_t)(t.version_num() & 0xFFFFFFFFUL);
    const char *banner = t.version_str(0);
    int32_t is_ossl3 = (banner && strncmp(banner, "OpenSSL 3.", 10u) == 0) ? 1 : 0;

    /* Gate image provenance & OpenSSL 3 ABI BEFORE invoking any EVP ctx API! */
    if (!kont_oh_evp_admit_meta(0, ver, has_boring, is_ossl3, bases, 1, 1, 1)) {
        return 0;
    }
    int32_t ke = 0, kd = 0, kt = 0;
    kont_run_evp_kat_tc14(&t, &ke, &kd, &kt);
    if (!kont_oh_evp_admit_meta(0, ver, has_boring, is_ossl3, bases, ke, kd, kt)) {
        return 0;
    }
    t.version_u32 = ver;
    t.ready = 1;
    g_evp = t;
    return 1;
}

static int kont_try_open_libcrypto(const char *path) {
    if (!path || path[0] == '\0') {
        return 0;
    }
#ifdef RTLD_NOLOAD
    void *hl = dlopen(path, RTLD_NOLOAD | RTLD_LOCAL);
    if (hl) {
        if (kont_load_evp_isolated_handle(hl)) {
            return 1;
        }
        dlclose(hl);
    }
#endif
    void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (h) {
        if (kont_load_evp_isolated_handle(h)) {
            return 1;
        }
        dlclose(h);
    }
    return 0;
}

static void kont_init_evp_once(void) {
    memset(&g_evp, 0, sizeof(g_evp));
    const char *override = getenv("KONTINUUM_LIBCRYPTO_PATH");
    if (override && kont_try_open_libcrypto(override)) {
        return;
    }
    /* Explicit versioned OpenSSL 3 paths only — NEVER flat global RTLD_DEFAULT. */
    static const char *const cands[] = {
        "/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib",
        "/usr/local/opt/openssl@3/lib/libcrypto.3.dylib",
        "libcrypto.3.dylib",
        "libcrypto.so.3",
        NULL
    };
    for (size_t i = 0u; cands[i] != NULL; ++i) {
        if (kont_try_open_libcrypto(cands[i])) {
            return;
        }
    }
}

#endif /* KONT_SHM_EVP_LOADER_H */
