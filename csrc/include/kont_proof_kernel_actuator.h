/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Blind Zero-Serialization Formal Proof Microkernel Actuator
 * (`csrc/include/kont_proof_kernel_actuator.h`, `0` `.c` files, `0` OS mutexes).
 *
 * Architecture & Latency Properties:
 *   1. Pure register & L1-slab GVM `##c-code` inline primitives (`~2-10 ns` in AOT):
 *        - `kont_pk_obl_affected_fx`
 *        - `kont_pk_close_pending_fx`
 *        - `kont_pk_pending_u64v_fx`
 *        - `kont_pk_pending_slab_ptr_fx` (zero-atomic borrowed read over Lean `ByteArray`)
 *   2. Lock-free C11 `atomic_int` one-time loader binding `libLeanPoo_LeanPoo.{dylib,so}`
 *      from Kontinuum's Lake-locked `dev/proofs/lean/.lake/build/lib/` (governed by
 *      `dev/proofs/lean/lakefile.toml` + `dev/proofs/lean/lake-manifest.json` +
 *      `dev/proofs/lean/lean-toolchain`) or packaged `.gerbil/runtime/`, verifying
 *      bitwise parity between the inline C11 gates and Lean's compiled `@[export]`
 *      kernel at boot (`0` `dlsym` on hotpath, `0` OS mutex locks).
 *   3. Single-TLS-register hotpath thread check (`tl_kont_pk_thread_ready`, `~0.3 ns`)
 *      lazily registering each Gambit `-:pN` SMP worker pthread with Lean once.
 */

#ifndef KONT_PROOF_KERNEL_ACTUATOR_H
#define KONT_PROOF_KERNEL_ACTUATOR_H

#include <dlfcn.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 202311L
#define KONT_PK_THREAD_LOCAL thread_local
#else
#define KONT_PK_THREAD_LOCAL _Thread_local
#endif

/* Binary-exact Lean 4 `lean_object` header & payload layouts (`<lean/lean.h>`). */
typedef struct kont_lean_obj {
    int      m_rc;
    uint16_t m_cs_sz;
    uint8_t  m_other;
    uint8_t  m_tag;
} kont_lean_obj_t;

_Static_assert(sizeof(kont_lean_obj_t) == 8u, "Lean 4 object header must be 8 bytes");

typedef struct {
    kont_lean_obj_t  m_header;
    kont_lean_obj_t *m_objs[];
} kont_lean_ctor_t;

typedef struct {
    kont_lean_obj_t  m_header;
    size_t           m_size;
    size_t           m_capacity;
    kont_lean_obj_t *m_data[];
} kont_lean_array_t;

typedef struct {
    kont_lean_obj_t m_header;
    size_t          m_size;
    size_t          m_capacity;
    uint8_t         m_data[];
} kont_lean_sarray_t;

typedef struct {
    kont_lean_obj_t m_header;
    size_t          m_size;
    size_t          m_capacity;
    size_t          m_length;
    char            m_data[];
} kont_lean_string_t;

enum {
    KONT_LEAN_TAG_ARRAY  = 246u,
    KONT_LEAN_TAG_SARRAY = 248u,
    KONT_LEAN_TAG_STRING = 249u
};

static inline int kont_lean_is_scalar(const kont_lean_obj_t *o) {
    return (((uintptr_t)o & (uintptr_t)1u) != (uintptr_t)0u) ? 1 : 0;
}

static inline kont_lean_obj_t *kont_lean_box(size_t n) {
    return (kont_lean_obj_t *)(((uintptr_t)n << 1u) | (uintptr_t)1u);
}

/* Pre-resolved native `libLeanPoo_LeanPoo` + `libleanshared` C ABI table. */
typedef struct {
    void            *lib_handle;
    uint32_t        *abi_version_ptr;
    kont_lean_obj_t **c3_graph_nil_ptr;
    kont_lean_obj_t *(*init_exports)(uint8_t);
    void             (*io_mark_end_init)(void);
    void             (*init_thread)(void);
    void             (*mark_mt)(kont_lean_obj_t *);
    void             (*mark_persistent)(kont_lean_obj_t *);
    void             (*dec_ref_cold)(kont_lean_obj_t *);
    kont_lean_obj_t *(*alloc_object)(size_t);
    kont_lean_obj_t *(*array_to_list)(kont_lean_obj_t *);
    kont_lean_obj_t *(*mk_string)(const char *);
    uint8_t          (*obl_affected64)(uint64_t, uint64_t);
    uint64_t         (*close_pending64)(uint64_t, uint64_t, uint64_t, uint64_t);
    kont_lean_obj_t *(*u64_array_empty)(size_t);
    kont_lean_obj_t *(*u64_array_push)(kont_lean_obj_t *, uint64_t);
    uint64_t         (*pending_mask64)(kont_lean_obj_t *, uint64_t);
    kont_lean_obj_t *(*c3_graph_cons)(kont_lean_obj_t *, kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*c3_graph_reverse)(kont_lean_obj_t *);
    kont_lean_obj_t *(*c4_graph_of_c3)(kont_lean_obj_t *);
    kont_lean_obj_t *(*c3_linearize)(kont_lean_obj_t *, kont_lean_obj_t *);
    uint32_t         (*c4_error_code)(kont_lean_obj_t *);
    kont_lean_obj_t *(*c4_error_node)(kont_lean_obj_t *);
    kont_lean_obj_t *(*impact_nodes)(kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*hash128_str)(kont_lean_obj_t *);
    kont_lean_obj_t *(*quint_extract_features)(kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*quint_audit_ir)(kont_lean_obj_t *, kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*quint_materialize_policy)(kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*quint_parse_itf)(kont_lean_obj_t *, kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*quint_plan_orchestration)(kont_lean_obj_t *, kont_lean_obj_t *, kont_lean_obj_t *);
    kont_lean_obj_t *(*biz_materialize_strategy)(kont_lean_obj_t *);
    uint8_t          (*biz_validate_cx)(kont_lean_obj_t *);
    uint8_t         *biz_non_smt_locked_ptr;
    kont_lean_obj_t **challenge_caps_ptr;
    kont_lean_obj_t *(*challenge_schedule)(kont_lean_obj_t *);
} kont_pk_lean_vtable_t;

/* State: 0 = uninitialized, 1 = loading, 2 = native LeanPoo ready, -1 = pure C11 fallback */
static atomic_int g_kont_pk_state = 0;
static kont_pk_lean_vtable_t g_kont_lp;
static KONT_PK_THREAD_LOCAL int tl_kont_pk_thread_ready = 0;
static KONT_PK_THREAD_LOCAL char *tl_kont_pk_str_buf = NULL;
static KONT_PK_THREAD_LOCAL size_t tl_kont_pk_str_cap = 0u;

/* =========================================================================
 * 1. Bare-Metal ~2-8 ns Register & L1-Slab Bitmask Primitives (`##c-code`)
 * ========================================================================= */

static inline int kont_pk_obl_affected_fx(int64_t dep_fx, int64_t touched_fx) {
    return (((uint64_t)dep_fx & (uint64_t)touched_fx) != UINT64_C(0)) ? 1 : 0;
}

static inline int64_t kont_pk_close_pending_fx(
    int64_t prev_cert_fx,
    int64_t full_mask_fx,
    int64_t pending_mask_fx,
    int64_t discharged_mask_fx) {
    const uint64_t full = (uint64_t)full_mask_fx;
    const uint64_t pend = (uint64_t)pending_mask_fx;
    return (full != UINT64_C(0) &&
            ((uint64_t)prev_cert_fx & full) == full &&
            ((uint64_t)discharged_mask_fx & pend) == pend)
        ? (int64_t)full
        : INT64_C(0);
}

static inline int64_t kont_pk_pending_u64v_fx(
    const uint64_t *words,
    int64_t n_fx,
    int64_t touched_fx) {
    if (__builtin_expect(words == NULL || n_fx <= 0, 0)) {
        return INT64_C(0);
    }
    const size_t lim = (n_fx > 60) ? 60u : (size_t)n_fx;
    const uint64_t touched = (uint64_t)touched_fx;
    uint64_t acc = UINT64_C(0);
    for (size_t i = 0u; i < lim; ++i) {
        if ((words[i] & touched) != UINT64_C(0)) {
            acc |= (UINT64_C(1) << i);
        }
    }
    return (int64_t)acc;
}

/* Zero-atomic, zero-PLT borrowed L1 scan directly over a Lean `ByteArray` (`tag == 248`). */
static inline int64_t kont_pk_pending_slab_ptr_fx(
    const kont_lean_obj_t *obj,
    int64_t touched_fx) {
    if (__builtin_expect(obj == NULL || kont_lean_is_scalar(obj) ||
                             obj->m_tag != KONT_LEAN_TAG_SARRAY,
                         0)) {
        return INT64_C(-1);
    }
    const kont_lean_sarray_t *sa = (const kont_lean_sarray_t *)obj;
    size_t nwords = sa->m_size >> 3u;
    if (nwords > 60u) nwords = 60u;
    const uint64_t *words = (const uint64_t *)(const void *)sa->m_data;
    const uint64_t touched = (uint64_t)touched_fx;
    uint64_t acc = UINT64_C(0);
    for (size_t i = 0u; i < nwords; ++i) {
        if ((words[i] & touched) != UINT64_C(0)) {
            acc |= (UINT64_C(1) << i);
        }
    }
    return (int64_t)acc;
}

/* =========================================================================
 * 2. Lock-Free One-Time Lake-Locked `libLeanPoo_LeanPoo` Loader & RC Helpers
 * ========================================================================= */

static inline int kont_pk_bind_sym(void *h, const char *name, void *out_fn_ptr, size_t ptr_sz) {
    void *sym = dlsym(h, name);
#if defined(RTLD_DEFAULT)
    if (sym == NULL) {
        sym = dlsym(RTLD_DEFAULT, name);
    }
#endif
    if (sym == NULL) return 0;
    memcpy(out_fn_ptr, &sym, ptr_sz);
    return 1;
}

static inline void kont_pk_preload_lean_runtime_dir(const char *dir) {
    if (dir == NULL || dir[0] == '\0') return;
#if defined(__APPLE__)
    const char *ext = ".dylib";
#else
    const char *ext = ".so";
#endif
    const char *names[5] = {
        "libleanshared_1",
        "libleanshared_2",
        "libleanshared",
        "libInit_shared",
        "libLake_shared"};
    char path[1024];
    for (size_t i = 0u; i < 5u; ++i) {
        int n = snprintf(path, sizeof(path), "%s/%s%s", dir, names[i], ext);
        if (n > 0 && (size_t)n < sizeof(path)) {
            (void)dlopen(path, RTLD_NOW | RTLD_GLOBAL);
        }
    }
}

static inline void kont_pk_discover_and_preload_toolchain(void) {
    const char *env_dir = getenv("KONTINUUM_LEAN_LIB_DIR");
    if (env_dir != NULL && env_dir[0] != '\0') {
        kont_pk_preload_lean_runtime_dir(env_dir);
        return;
    }
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') return;
    FILE *fp = fopen("dev/proofs/lean/lean-toolchain", "r");
    if (fp == NULL) return;
    char raw[256];
    if (fgets(raw, (int)sizeof(raw), fp) != NULL) {
        fclose(fp);
        char slug[384];
        size_t si = 0u;
        for (size_t i = 0u;
             raw[i] != '\0' && raw[i] != '\n' && raw[i] != '\r' &&
             raw[i] != ' ' && raw[i] != '\t' && si + 4u < sizeof(slug);
             ++i) {
            if (raw[i] == '/') {
                slug[si++] = '-';
                slug[si++] = '-';
            } else if (raw[i] == ':') {
                slug[si++] = '-';
                slug[si++] = '-';
                slug[si++] = '-';
            } else {
                slug[si++] = raw[i];
            }
        }
        slug[si] = '\0';
        if (si > 0u) {
            char dir[1024];
            int n = snprintf(dir, sizeof(dir), "%s/.elan/toolchains/%s/lib/lean", home, slug);
            if (n > 0 && (size_t)n < sizeof(dir)) {
                kont_pk_preload_lean_runtime_dir(dir);
            }
        }
    } else {
        fclose(fp);
    }
}

/* Exact Perceus RC helpers compatible with single-threaded, MT (`m_rc < 0`), and persistent (`m_rc == 0`). */
static inline void kont_pk_inc_obj(kont_lean_obj_t *o) {
    if (o == NULL || kont_lean_is_scalar(o)) return;
    if (o->m_rc > 0) {
        o->m_rc += 1;
    } else if (o->m_rc < 0) {
        atomic_fetch_sub_explicit((_Atomic(int) *)&o->m_rc, 1, memory_order_relaxed);
    }
}

static inline void kont_pk_release_handle(kont_lean_obj_t *o) {
    if (o == NULL || kont_lean_is_scalar(o)) return;
    if (o->m_rc > 1) {
        o->m_rc -= 1;
    } else if (o->m_rc != 0 && g_kont_lp.dec_ref_cold != NULL) {
        g_kont_lp.dec_ref_cold(o);
    }
}

static inline kont_lean_obj_t *kont_pk_alloc_raw_byte_slab(
    const uint64_t *masks,
    uint32_t n) {
    const uint32_t lim = (n > 64u) ? 64u : n;
    const size_t byte_len = (size_t)lim * sizeof(uint64_t);
    kont_lean_sarray_t *sa =
        (kont_lean_sarray_t *)g_kont_lp.alloc_object(sizeof(kont_lean_sarray_t) + byte_len);
    if (sa == NULL) return NULL;
    sa->m_header.m_rc = 1;
    sa->m_header.m_cs_sz = 0u;
    sa->m_header.m_other = 1u; /* elem_size = 1 (`ByteArray`) */
    sa->m_header.m_tag = (uint8_t)KONT_LEAN_TAG_SARRAY;
    sa->m_size = byte_len;
    sa->m_capacity = byte_len;
    if (byte_len > 0u) {
        if (masks != NULL) {
            memcpy(sa->m_data, masks, byte_len);
        } else {
            memset(sa->m_data, 0, byte_len);
        }
    }
    return (kont_lean_obj_t *)sa;
}

__attribute__((noinline))
static int kont_pk_ensure_ready_cold(void) {
    int st = atomic_load_explicit(&g_kont_pk_state, memory_order_acquire);
    if (st == 0) {
        int expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &g_kont_pk_state, &expected, 1, memory_order_acq_rel, memory_order_acquire)) {
            memset(&g_kont_lp, 0, sizeof(g_kont_lp));
            kont_pk_discover_and_preload_toolchain();
#if defined(__APPLE__)
            const char *cands[5] = {
                getenv("KONTINUUM_LEANPOO_DYLIB"),
                ".gerbil/runtime/libLeanPoo_LeanPoo.dylib",
                ".gerbil/smp-home/runtime/libLeanPoo_LeanPoo.dylib",
                "dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.dylib",
                "libLeanPoo_LeanPoo.dylib"};
#else
            const char *cands[5] = {
                getenv("KONTINUUM_LEANPOO_DYLIB"),
                ".gerbil/runtime/libLeanPoo_LeanPoo.so",
                ".gerbil/smp-home/runtime/libLeanPoo_LeanPoo.so",
                "dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.so",
                "libLeanPoo_LeanPoo.so"};
#endif
            int ok = 0;
            for (size_t i = 0u; i < 5u && !ok; ++i) {
                if (cands[i] == NULL || cands[i][0] == '\0') continue;
                void *lh = dlopen(cands[i], RTLD_NOW | RTLD_GLOBAL);
                if (lh == NULL) continue;
                memset(&g_kont_lp, 0, sizeof(g_kont_lp));
                g_kont_lp.lib_handle = lh;
                g_kont_lp.abi_version_ptr = (uint32_t *)dlsym(lh, "leanpoo_ffi_abi_version");
                g_kont_lp.c3_graph_nil_ptr = (kont_lean_obj_t **)dlsym(lh, "leanpoo_ffi_c3_graph_nil");
                const int syms_ok =
                    (g_kont_lp.abi_version_ptr != NULL &&
                     g_kont_lp.c3_graph_nil_ptr != NULL &&
                     kont_pk_bind_sym(lh, "initialize_LeanPoo_LeanPoo_FFI_Exports", &g_kont_lp.init_exports, sizeof(g_kont_lp.init_exports)) &&
                     kont_pk_bind_sym(lh, "lean_io_mark_end_initialization", &g_kont_lp.io_mark_end_init, sizeof(g_kont_lp.io_mark_end_init)) &&
                     kont_pk_bind_sym(lh, "lean_initialize_thread", &g_kont_lp.init_thread, sizeof(g_kont_lp.init_thread)) &&
                     kont_pk_bind_sym(lh, "lean_mark_mt", &g_kont_lp.mark_mt, sizeof(g_kont_lp.mark_mt)) &&
                     kont_pk_bind_sym(lh, "lean_mark_persistent", &g_kont_lp.mark_persistent, sizeof(g_kont_lp.mark_persistent)) &&
                     kont_pk_bind_sym(lh, "lean_dec_ref_cold", &g_kont_lp.dec_ref_cold, sizeof(g_kont_lp.dec_ref_cold)) &&
                     kont_pk_bind_sym(lh, "lean_alloc_object", &g_kont_lp.alloc_object, sizeof(g_kont_lp.alloc_object)) &&
                     kont_pk_bind_sym(lh, "lean_array_to_list", &g_kont_lp.array_to_list, sizeof(g_kont_lp.array_to_list)) &&
                     kont_pk_bind_sym(lh, "lean_mk_string", &g_kont_lp.mk_string, sizeof(g_kont_lp.mk_string)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_obl_affected64", &g_kont_lp.obl_affected64, sizeof(g_kont_lp.obl_affected64)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_close_pending64", &g_kont_lp.close_pending64, sizeof(g_kont_lp.close_pending64)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_u64_array_empty", &g_kont_lp.u64_array_empty, sizeof(g_kont_lp.u64_array_empty)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_u64_array_push", &g_kont_lp.u64_array_push, sizeof(g_kont_lp.u64_array_push)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_pending_mask64", &g_kont_lp.pending_mask64, sizeof(g_kont_lp.pending_mask64)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c3_graph_cons", &g_kont_lp.c3_graph_cons, sizeof(g_kont_lp.c3_graph_cons)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c3_graph_reverse", &g_kont_lp.c3_graph_reverse, sizeof(g_kont_lp.c3_graph_reverse)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c4_graph_of_c3", &g_kont_lp.c4_graph_of_c3, sizeof(g_kont_lp.c4_graph_of_c3)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c3_linearize", &g_kont_lp.c3_linearize, sizeof(g_kont_lp.c3_linearize)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c4_error_code", &g_kont_lp.c4_error_code, sizeof(g_kont_lp.c4_error_code)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_c4_error_node", &g_kont_lp.c4_error_node, sizeof(g_kont_lp.c4_error_node)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_impact_nodes", &g_kont_lp.impact_nodes, sizeof(g_kont_lp.impact_nodes)) &&
                     kont_pk_bind_sym(lh, "leanpoo_ffi_hash128_str", &g_kont_lp.hash128_str, sizeof(g_kont_lp.hash128_str)));
                if (!syms_ok) {
                    (void)dlclose(lh);
                    memset(&g_kont_lp, 0, sizeof(g_kont_lp));
                    continue;
                }
                /* Optional LeanPoo Quint & Business/Challenge FFI exports (PR #17+): */
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_quint_extract_features", &g_kont_lp.quint_extract_features, sizeof(g_kont_lp.quint_extract_features));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_quint_audit_ir", &g_kont_lp.quint_audit_ir, sizeof(g_kont_lp.quint_audit_ir));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_quint_materialize_policy", &g_kont_lp.quint_materialize_policy, sizeof(g_kont_lp.quint_materialize_policy));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_quint_parse_itf", &g_kont_lp.quint_parse_itf, sizeof(g_kont_lp.quint_parse_itf));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_quint_plan_orchestration", &g_kont_lp.quint_plan_orchestration, sizeof(g_kont_lp.quint_plan_orchestration));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_business_materialize_strategy", &g_kont_lp.biz_materialize_strategy, sizeof(g_kont_lp.biz_materialize_strategy));
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_business_validate_counterexample_json", &g_kont_lp.biz_validate_cx, sizeof(g_kont_lp.biz_validate_cx));
                g_kont_lp.biz_non_smt_locked_ptr = (uint8_t *)dlsym(lh, "leanpoo_ffi_business_quint_non_smt_locked");
                g_kont_lp.challenge_caps_ptr = (kont_lean_obj_t **)dlsym(lh, "leanpoo_ffi_challenge_capabilities");
                (void)kont_pk_bind_sym(lh, "leanpoo_ffi_challenge_schedule_json", &g_kont_lp.challenge_schedule, sizeof(g_kont_lp.challenge_schedule));
                kont_lean_obj_t *(*init_q)(uint8_t) = NULL;
                kont_lean_obj_t *(*init_b)(uint8_t) = NULL;
                (void)kont_pk_bind_sym(lh, "initialize_LeanPoo_LeanPoo_FFI_QuintExports", &init_q, sizeof(init_q));
                (void)kont_pk_bind_sym(lh, "initialize_LeanPoo_LeanPoo_FFI_BusinessExports", &init_b, sizeof(init_b));
                kont_lean_obj_t *res = g_kont_lp.init_exports(1u);
                const int init_err = (res == NULL || kont_lean_is_scalar(res) || res->m_tag != 0u);
                if (res != NULL && !kont_lean_is_scalar(res) && res->m_rc != 0) {
                    g_kont_lp.dec_ref_cold(res);
                }
                if (!init_err) {
                    if (init_q != NULL) kont_pk_release_handle(init_q(1u));
                    if (init_b != NULL) kont_pk_release_handle(init_b(1u));
                    g_kont_lp.io_mark_end_init();
                    /* Boot-time differential self-test: C11 inline & ByteArray gates == Lean kernel exports */
                    const uint64_t boot_masks[4] = {1u, 6u, 4u, 8u};
                    kont_lean_obj_t *boot_arr = g_kont_lp.u64_array_empty(4u);
                    for (size_t bi = 0u; bi < 4u; ++bi) {
                        boot_arr = g_kont_lp.u64_array_push(boot_arr, boot_masks[bi]);
                    }
                    const uint64_t lean_pend = g_kont_lp.pending_mask64(boot_arr, 4u);
                    kont_lean_obj_t *boot_slab = kont_pk_alloc_raw_byte_slab(boot_masks, 4u);
                    const int64_t slab_pend = kont_pk_pending_slab_ptr_fx(boot_slab, 4);
                    kont_pk_release_handle(boot_slab);
                    ok = (*g_kont_lp.abi_version_ptr >= 1u &&
                          lean_pend == UINT64_C(6) &&
                          slab_pend == INT64_C(6) &&
                          g_kont_lp.obl_affected64(0x6u, 0x4u) == 1u &&
                          g_kont_lp.obl_affected64(0x6u, 0x8u) == 0u &&
                          g_kont_lp.close_pending64(0xFu, 0xFu, 0x8u, 0x8u) == 0xFu &&
                          g_kont_lp.close_pending64(0xFu, 0xFu, 0x8u, 0x0u) == 0x0u);
                    if (ok) {
                        tl_kont_pk_thread_ready = 1;
                    }
                }
            }
            st = ok ? 2 : -1;
            atomic_store_explicit(&g_kont_pk_state, st, memory_order_release);
        } else {
            while ((st = atomic_load_explicit(&g_kont_pk_state, memory_order_acquire)) == 1) {
                /* Wait-bounded spin until single boot thread publishes `2` or `-1`. */
            }
        }
    }
    if (st == 2) {
        if (!tl_kont_pk_thread_ready) {
            g_kont_lp.init_thread();
            tl_kont_pk_thread_ready = 1;
        }
        return 1;
    }
    return 0;
}

static inline int kont_pk_ensure_native(void) {
    if (__builtin_expect(tl_kont_pk_thread_ready != 0, 1)) {
        return 1;
    }
    return kont_pk_ensure_ready_cold();
}

static inline int64_t kont_pk_abi_version_fx(void) {
    return kont_pk_ensure_native() ? (int64_t)(*g_kont_lp.abi_version_ptr) : INT64_C(0);
}

static inline kont_lean_obj_t *kont_pk_export_obj(kont_lean_obj_t *o, int32_t persistent) {
    if (o == NULL || kont_lean_is_scalar(o)) return o;
    if (persistent != 0) {
        g_kont_lp.mark_persistent(o);
    } else {
        g_kont_lp.mark_mt(o);
    }
    return o;
}

/* =========================================================================
 * 3. Native `lean_object*` Obligation Slab, C3/C4 Graph & Hash128 Primitives
 * ========================================================================= */

static inline kont_lean_obj_t *kont_pk_make_u64_slab_from_buf(
    const uint64_t *masks,
    uint32_t n,
    int32_t persistent) {
    if (!kont_pk_ensure_native()) return NULL;
    return kont_pk_export_obj(kont_pk_alloc_raw_byte_slab(masks, n), persistent);
}

static inline kont_lean_obj_t *kont_pk_str_list_nil(void) {
    return kont_lean_box(0u);
}

/* Portable `<lean/lean.h>` `List String` cons via `lean_alloc_object` + `lean_array_to_list`. */
static inline kont_lean_obj_t *kont_pk_str_list_cons(const char *s, kont_lean_obj_t *tail) {
    if (!kont_pk_ensure_native()) return kont_lean_box(0u);
    size_t tail_len = 0u;
    for (const kont_lean_obj_t *cur = tail;
         cur != NULL && !kont_lean_is_scalar(cur) && cur->m_tag == 1u;
         cur = ((const kont_lean_ctor_t *)cur)->m_objs[1]) {
        ++tail_len;
    }
    const size_t total = tail_len + 1u;
    kont_lean_array_t *arr = (kont_lean_array_t *)g_kont_lp.alloc_object(
        sizeof(kont_lean_array_t) + total * sizeof(void *));
    if (arr == NULL) return kont_lean_box(0u);
    arr->m_header.m_rc = 1;
    arr->m_header.m_cs_sz = 0u;
    arr->m_header.m_other = 0u;
    arr->m_header.m_tag = (uint8_t)KONT_LEAN_TAG_ARRAY;
    arr->m_size = total;
    arr->m_capacity = total;
    arr->m_data[0] = g_kont_lp.mk_string(s != NULL ? s : "");
    const kont_lean_obj_t *cur = tail;
    for (size_t i = 0u; i < tail_len; ++i) {
        kont_lean_obj_t *elem = ((const kont_lean_ctor_t *)cur)->m_objs[0];
        kont_pk_inc_obj(elem);
        arr->m_data[i + 1u] = elem;
        cur = ((const kont_lean_ctor_t *)cur)->m_objs[1];
    }
    return kont_pk_export_obj(g_kont_lp.array_to_list((kont_lean_obj_t *)arr), 0);
}

static inline int32_t kont_pk_str_list_nonempty(kont_lean_obj_t *xs) {
    return (xs != NULL && !kont_lean_is_scalar(xs) && xs->m_tag == 1u) ? 1 : 0;
}

static inline char *kont_pk_str_list_head(kont_lean_obj_t *xs) {
    if (xs == NULL || kont_lean_is_scalar(xs) || xs->m_tag != 1u) return (char *)"";
    kont_lean_obj_t *hd = ((kont_lean_ctor_t *)xs)->m_objs[0];
    return (hd != NULL && !kont_lean_is_scalar(hd)) ? ((kont_lean_string_t *)hd)->m_data : (char *)"";
}

static inline kont_lean_obj_t *kont_pk_str_list_tail(kont_lean_obj_t *xs) {
    if (xs == NULL || kont_lean_is_scalar(xs) || xs->m_tag != 1u) return kont_lean_box(0u);
    kont_lean_obj_t *tl = ((kont_lean_ctor_t *)xs)->m_objs[1];
    kont_pk_inc_obj(tl);
    return kont_pk_export_obj(tl, 0);
}

static inline kont_lean_obj_t *kont_pk_c3_graph_cons(const char *name, kont_lean_obj_t *parents, kont_lean_obj_t *graph) {
    if (!kont_pk_ensure_native()) return kont_lean_box(0u);
    kont_pk_inc_obj(parents); kont_pk_inc_obj(graph);
    return kont_pk_export_obj(g_kont_lp.c3_graph_cons(g_kont_lp.mk_string(name ? name : ""), parents, graph), 0);
}

static inline kont_lean_obj_t *kont_pk_c3_graph_finalize(kont_lean_obj_t *graph, int32_t persistent) {
    if (!kont_pk_ensure_native()) return kont_lean_box(0u);
    kont_pk_inc_obj(graph);
    return kont_pk_export_obj(g_kont_lp.c3_graph_reverse(graph), persistent);
}

static inline kont_lean_obj_t *kont_pk_c4_graph_of_c3(kont_lean_obj_t *c3_graph, int32_t persistent) {
    if (!kont_pk_ensure_native() || c3_graph == NULL) return NULL;
    kont_pk_inc_obj(c3_graph);
    return kont_pk_export_obj(g_kont_lp.c4_graph_of_c3(c3_graph), persistent);
}

static inline kont_lean_obj_t *kont_pk_c3_linearize(kont_lean_obj_t *c3_graph, const char *root) {
    if (!kont_pk_ensure_native() || c3_graph == NULL) return NULL;
    kont_pk_inc_obj(c3_graph);
    return kont_pk_export_obj(g_kont_lp.c3_linearize(c3_graph, g_kont_lp.mk_string(root ? root : "")), 0);
}

/* Returns `1` on `Except.ok`, `-(int32_t)err_code` on `Except.error`, `0` if invalid. */
static inline int32_t kont_pk_except_status(kont_lean_obj_t *ex) {
    if (ex == NULL || kont_lean_is_scalar(ex)) return 0;
    if (ex->m_tag == 1u) return 1;
    kont_lean_obj_t *err = ((kont_lean_ctor_t *)ex)->m_objs[0];
    kont_pk_inc_obj(err);
    uint32_t code = g_kont_lp.c4_error_code(err);
    return -((int32_t)(code != 0u ? code : 1u));
}

/* Returns `List String` on `Except.ok` or offending node `String` on `Except.error`. */
static inline kont_lean_obj_t *kont_pk_except_payload(kont_lean_obj_t *ex) {
    if (ex == NULL || kont_lean_is_scalar(ex)) return kont_lean_box(0u);
    kont_lean_obj_t *inner = ((kont_lean_ctor_t *)ex)->m_objs[0];
    kont_pk_inc_obj(inner);
    if (ex->m_tag == 1u) {
        return kont_pk_export_obj(inner, 0);
    }
    return kont_pk_export_obj(g_kont_lp.c4_error_node(inner), 0);
}

static inline char *kont_pk_string_cstr(kont_lean_obj_t *s) {
    return (s != NULL && !kont_lean_is_scalar(s) && s->m_tag == KONT_LEAN_TAG_STRING)
        ? ((kont_lean_string_t *)s)->m_data
        : (char *)"";
}

static inline kont_lean_obj_t *kont_pk_impact_nodes(kont_lean_obj_t *c4_graph, kont_lean_obj_t *changed_list) {
    if (!kont_pk_ensure_native() || c4_graph == NULL) return kont_lean_box(0u);
    kont_pk_inc_obj(c4_graph); kont_pk_inc_obj(changed_list);
    return kont_pk_export_obj(g_kont_lp.impact_nodes(c4_graph, changed_list), 0);
}

static inline char *kont_pk_copy_tls_cstr(const char *src) {
    if (src == NULL) src = "";
    const size_t n = strlen(src);
    if (n + 1u > tl_kont_pk_str_cap) {
        size_t ncap = (tl_kont_pk_str_cap == 0u) ? 256u : tl_kont_pk_str_cap;
        while (ncap < n + 1u) ncap <<= 1u;
        char *nb = (char *)realloc(tl_kont_pk_str_buf, ncap);
        if (nb == NULL) return (char *)"";
        tl_kont_pk_str_buf = nb;
        tl_kont_pk_str_cap = ncap;
    }
    memcpy(tl_kont_pk_str_buf, src, n + 1u);
    return tl_kont_pk_str_buf;
}

static inline char *kont_pk_take_lean_str(kont_lean_obj_t *res) {
    char *out = kont_pk_copy_tls_cstr(kont_pk_string_cstr(res));
    kont_pk_release_handle(res);
    return out;
}

/* Uniform zero-CLI string-ABI dispatcher covering Hash128, LeanPoo.FFI.QuintExports & BusinessExports. */
static inline char *kont_pk_quint_op_cstr(int32_t op, const char *a0, const char *a1, const char *a2) {
    if (!kont_pk_ensure_native()) return (char *)"";
    const char *s0 = (a0 != NULL) ? a0 : "";
    const char *s1 = (a1 != NULL) ? a1 : "";
    const char *s2 = (a2 != NULL) ? a2 : "";
    switch (op) {
    case 0:  return g_kont_lp.hash128_str ? kont_pk_take_lean_str(g_kont_lp.hash128_str(g_kont_lp.mk_string(s0))) : (char *)"";
    case 1:  return g_kont_lp.quint_extract_features ? kont_pk_take_lean_str(g_kont_lp.quint_extract_features(g_kont_lp.mk_string(s0), g_kont_lp.mk_string(s1))) : (char *)"";
    case 2:  return g_kont_lp.quint_audit_ir ? kont_pk_take_lean_str(g_kont_lp.quint_audit_ir(g_kont_lp.mk_string(s0), g_kont_lp.mk_string(s1), g_kont_lp.mk_string(s2))) : (char *)"";
    case 3:  return g_kont_lp.quint_materialize_policy ? kont_pk_take_lean_str(g_kont_lp.quint_materialize_policy(g_kont_lp.mk_string(s0), g_kont_lp.mk_string(s1))) : (char *)"";
    case 4:  return g_kont_lp.quint_parse_itf ? kont_pk_take_lean_str(g_kont_lp.quint_parse_itf(g_kont_lp.mk_string(s0), g_kont_lp.mk_string(s1), g_kont_lp.mk_string(s2))) : (char *)"";
    case 5:  return g_kont_lp.quint_plan_orchestration ? kont_pk_take_lean_str(g_kont_lp.quint_plan_orchestration(g_kont_lp.mk_string(s0), g_kont_lp.mk_string(s1), g_kont_lp.mk_string(s2))) : (char *)"";
    case 6:  return g_kont_lp.biz_materialize_strategy ? kont_pk_take_lean_str(g_kont_lp.biz_materialize_strategy(g_kont_lp.mk_string(s0))) : (char *)"";
    case 7:  return g_kont_lp.biz_validate_cx ? (g_kont_lp.biz_validate_cx(g_kont_lp.mk_string(s0)) ? (char *)"1" : (char *)"0") : (char *)"";
    case 8:  return g_kont_lp.biz_non_smt_locked_ptr ? ((*g_kont_lp.biz_non_smt_locked_ptr) ? (char *)"1" : (char *)"0") : (char *)"";
    case 9:  return g_kont_lp.challenge_caps_ptr ? kont_pk_copy_tls_cstr(kont_pk_string_cstr(*g_kont_lp.challenge_caps_ptr)) : (char *)"";
    case 10: return g_kont_lp.challenge_schedule ? kont_pk_take_lean_str(g_kont_lp.challenge_schedule(g_kont_lp.mk_string(s0))) : (char *)"";
    default: return (char *)"";
    }
}

/* =========================================================================
 * 4. Uniform Zero-Allocation Domain Equivalence Oracle Evaluator (`1` FFI)
 * ========================================================================= */

typedef struct {
    void     *lib_handle;
    uint32_t (*resolve_id_fn)(kont_lean_obj_t *);
    uint64_t (*eval_u64_fn)(uint32_t, kont_lean_obj_t *);
} kont_pk_oracle_vtable_t;

typedef struct {
    atomic_uint state; /* 0 = empty, 1 = publishing, 2 = ready */
    uint32_t    law_id;
    char        name[80];
} kont_pk_oracle_cache_slot_t;

enum { KONT_PK_ORACLE_CACHE_CAP = 512u, KONT_PK_ORACLE_MAX_ARGS = 32u };
static atomic_int g_kont_pk_oracle_state = 0;
static kont_pk_oracle_vtable_t g_kont_orc;
static kont_pk_oracle_cache_slot_t g_kont_orc_cache[KONT_PK_ORACLE_CACHE_CAP];

static inline uint32_t kont_pk_fnv32_cstr(const char *s) {
    uint32_t h = UINT32_C(2166136261);
    for (const unsigned char *p = (const unsigned char *)s; *p != 0u; ++p) {
        h ^= (uint32_t)(*p);
        h *= UINT32_C(16777619);
    }
    return h;
}

__attribute__((noinline))
static int kont_pk_ensure_oracle_cold(void) {
    if (!kont_pk_ensure_native()) return 0;
    int st = atomic_load_explicit(&g_kont_pk_oracle_state, memory_order_acquire);
    if (st == 0) {
        int expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &g_kont_pk_oracle_state, &expected, 1, memory_order_acq_rel, memory_order_acquire)) {
            memset(&g_kont_orc, 0, sizeof(g_kont_orc));
#if defined(__APPLE__)
            const char *de_cands[4] = {
                getenv("KONTINUUM_DE_DYLIB"),
                ".gerbil/runtime/libDeterministicEngineeringLean_DeterministicEngineering.dylib",
                ".gerbil/smp-home/runtime/libDeterministicEngineeringLean_DeterministicEngineering.dylib",
                "dev/proofs/lean/.lake/packages/DeterministicEngineeringLean/languages-engineering/lean/.lake/build/lib/libDeterministicEngineeringLean_DeterministicEngineering.dylib"};
            const char *cands[5] = {
                getenv("KONTINUUM_ORACLE_DYLIB"),
                ".gerbil/runtime/libKontinuumProofs_DomainEquivalenceOracle.dylib",
                ".gerbil/smp-home/runtime/libKontinuumProofs_DomainEquivalenceOracle.dylib",
                "dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.dylib",
                "libKontinuumProofs_DomainEquivalenceOracle.dylib"};
#else
            const char *de_cands[4] = {
                getenv("KONTINUUM_DE_DYLIB"),
                ".gerbil/runtime/libDeterministicEngineeringLean_DeterministicEngineering.so",
                ".gerbil/smp-home/runtime/libDeterministicEngineeringLean_DeterministicEngineering.so",
                "dev/proofs/lean/.lake/packages/DeterministicEngineeringLean/languages-engineering/lean/.lake/build/lib/libDeterministicEngineeringLean_DeterministicEngineering.so"};
            const char *cands[5] = {
                getenv("KONTINUUM_ORACLE_DYLIB"),
                ".gerbil/runtime/libKontinuumProofs_DomainEquivalenceOracle.so",
                ".gerbil/smp-home/runtime/libKontinuumProofs_DomainEquivalenceOracle.so",
                "dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.so",
                "libKontinuumProofs_DomainEquivalenceOracle.so"};
#endif
            for (size_t di = 0u; di < 4u; ++di) {
                if (de_cands[di] == NULL || de_cands[di][0] == '\0') continue;
                if (dlopen(de_cands[di], RTLD_NOW | RTLD_GLOBAL) != NULL) break;
            }
            int ok = 0;
            for (size_t i = 0u; i < 5u && !ok; ++i) {
                if (cands[i] == NULL || cands[i][0] == '\0') continue;
                void *lh = dlopen(cands[i], RTLD_NOW | RTLD_GLOBAL);
                if (lh == NULL) continue;
                kont_lean_obj_t *(*init_mod)(uint8_t) = NULL;
                if (!kont_pk_bind_sym(lh, "initialize_KontinuumProofs_BeyondTransformerEdvm_DomainEquivalenceOracle", &init_mod, sizeof(init_mod))) {
                    (void)kont_pk_bind_sym(lh, "initialize_BeyondTransformerEdvm_DomainEquivalenceOracle", &init_mod, sizeof(init_mod));
                }
                if (init_mod != NULL &&
                    kont_pk_bind_sym(lh, "kont_eq_resolve_law_id", &g_kont_orc.resolve_id_fn, sizeof(g_kont_orc.resolve_id_fn)) &&
                    kont_pk_bind_sym(lh, "kont_eq_eval_law_u64", &g_kont_orc.eval_u64_fn, sizeof(g_kont_orc.eval_u64_fn))) {
                    kont_lean_obj_t *ires = init_mod(1u);
                    kont_pk_release_handle(ires);
                    if (g_kont_lp.io_mark_end_init != NULL) g_kont_lp.io_mark_end_init();
                    g_kont_orc.lib_handle = lh;
                    ok = 1;
                } else {
                    dlclose(lh);
                    memset(&g_kont_orc, 0, sizeof(g_kont_orc));
                }
            }
            atomic_store_explicit(&g_kont_pk_oracle_state, ok ? 2 : -1, memory_order_release);
            return ok;
        }
    }
    while ((st = atomic_load_explicit(&g_kont_pk_oracle_state, memory_order_acquire)) == 1) {
    }
    return (st == 2) ? 1 : 0;
}

static inline int kont_pk_ensure_oracle(void) {
    if (!kont_pk_ensure_native()) return 0;
    const int st = atomic_load_explicit(&g_kont_pk_oracle_state, memory_order_acquire);
    if (__builtin_expect(st == 2, 1)) return 1;
    if (__builtin_expect(st < 0, 0)) return 0;
    return kont_pk_ensure_oracle_cold();
}

static inline uint32_t kont_pk_resolve_oracle_law_id(const char *law_name) {
    if (law_name == NULL || law_name[0] == '\0') return 0u;
    const uint32_t mask = KONT_PK_ORACLE_CACHE_CAP - 1u;
    const uint32_t h0 = kont_pk_fnv32_cstr(law_name) & mask;
    for (uint32_t p = 0u; p < KONT_PK_ORACLE_CACHE_CAP; ++p) {
        kont_pk_oracle_cache_slot_t *sl = &g_kont_orc_cache[(h0 + p) & mask];
        const unsigned st = atomic_load_explicit(&sl->state, memory_order_acquire);
        if (st == 2u) {
            if (strncmp(sl->name, law_name, sizeof(sl->name)) == 0) return sl->law_id;
        } else if (st == 0u) {
            break;
        }
    }
    kont_lean_obj_t *s_obj = g_kont_lp.mk_string(law_name);
    const uint32_t lid = g_kont_orc.resolve_id_fn(s_obj);
    if (lid == 0u) return 0u;
    const size_t nlen = strlen(law_name);
    if (nlen < sizeof(g_kont_orc_cache[0].name)) {
        for (uint32_t p = 0u; p < KONT_PK_ORACLE_CACHE_CAP; ++p) {
            kont_pk_oracle_cache_slot_t *sl = &g_kont_orc_cache[(h0 + p) & mask];
            unsigned expected = 0u;
            if (atomic_compare_exchange_strong_explicit(
                    &sl->state, &expected, 1u, memory_order_acq_rel, memory_order_acquire)) {
                memcpy(sl->name, law_name, nlen + 1u);
                sl->law_id = lid;
                atomic_store_explicit(&sl->state, 2u, memory_order_release);
                break;
            }
            if (expected == 2u && strncmp(sl->name, law_name, sizeof(sl->name)) == 0) break;
        }
    }
    return lid;
}

static inline int64_t kont_pk_eval_oracle_law_buf(
    const char *law_name,
    const uint64_t *args,
    uint32_t nargs) {
    if (!kont_pk_ensure_oracle()) return INT64_C(-9223372036854775807);
    const uint32_t lid = kont_pk_resolve_oracle_law_id(law_name);
    if (lid == 0u) return INT64_C(-9223372036854775807);
    const uint32_t lim = (nargs > KONT_PK_ORACLE_MAX_ARGS) ? KONT_PK_ORACLE_MAX_ARGS : nargs;
    const size_t byte_len = (size_t)lim * sizeof(uint64_t);
    _Alignas(8) uint8_t raw_buf[sizeof(kont_lean_sarray_t) + KONT_PK_ORACLE_MAX_ARGS * sizeof(uint64_t)];
    kont_lean_sarray_t *sa = (kont_lean_sarray_t *)raw_buf;
    sa->m_header.m_rc = 0;     /* persistent: Lean `lean_dec` is a pure no-op */
    sa->m_header.m_cs_sz = 0u;
    sa->m_header.m_other = 1u; /* elem_size = 1 (`ByteArray`) */
    sa->m_header.m_tag = (uint8_t)KONT_LEAN_TAG_SARRAY;
    sa->m_size = byte_len;
    sa->m_capacity = byte_len;
    if (byte_len > 0u && args != NULL) memcpy(sa->m_data, args, byte_len);
    return (int64_t)g_kont_orc.eval_u64_fn(lid, (kont_lean_obj_t *)sa);
}

#endif /* KONT_PROOF_KERNEL_ACTUATOR_H */
