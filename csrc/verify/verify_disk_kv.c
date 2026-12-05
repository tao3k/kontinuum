/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 & Multi-Backend Oracle for Tier-3 Content-Addressed Persistent
 * NVMe/Disk KV Prefix Slab Store (ADR-0017; Quint Spec #25; Lean Thms 83--86).
 *
 * Verifies on BOTH `f16` and Split-SoA `q8_0` KV dtypes:
 *   1. Cold prefill + decode reference logits.
 *   2. Persist full prefix blocks -> destroy arena & disk store (full restart).
 *   3. Reload startup index on fresh arena + fresh disk store -> load prefix ->
 *      continue decode -> bit-exact `memcmp == 0` 0-ULP logits parity!
 *   4. Cross-scope (`kv_scope`) and cross-`kv_dtype` (`f16` vs `q8_0`) isolation.
 *   5. Tampered payload bit-flip -> fail-closed `corrupt_rejects >= 1`,
 *      0 loaded blocks, and exact `live_blocks == 0` (zero slab leak).
 *   6. Bounded LRU disk byte budget eviction (`used_bytes <= max_bytes`).
 */

#include "kont_internal.h"

#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void rm_tree_shallow(const char *root) {
    DIR *d = opendir(root);
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char p[1024];
        snprintf(p, sizeof(p), "%s/%s", root, de->d_name);
        struct stat st;
        if (stat(p, &st) == 0 && S_ISDIR(st.st_mode)) {
            rm_tree_shallow(p);
            (void)rmdir(p);
        } else {
            (void)unlink(p);
        }
    }
    closedir(d);
    (void)rmdir(root);
}

static int corrupt_all_kslabs(const char *root) {
    int count = 0;
    DIR *d = opendir(root);
    if (!d) return 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strlen(de->d_name) != 2u) continue;
        char sdir[1024];
        snprintf(sdir, sizeof(sdir), "%s/%s", root, de->d_name);
        DIR *sd = opendir(sdir);
        if (!sd) continue;
        struct dirent *fe;
        while ((fe = readdir(sd)) != NULL) {
            size_t fl = strlen(fe->d_name);
            if (fl == 70u && strcmp(fe->d_name + 64u, ".kslab") == 0) {
                char fp[1024];
                snprintf(fp, sizeof(fp), "%s/%s", sdir, fe->d_name);
                int fd = open(fp, O_RDWR);
                if (fd >= 0) {
                    uint8_t byte = 0u;
                    if (pread(fd, &byte, 1u, 64) == 1) {
                        byte ^= 0x5au;
                        (void)pwrite(fd, &byte, 1u, 64);
                        count++;
                    }
                    close(fd);
                }
            }
        }
        closedir(sd);
    }
    closedir(d);
    return count;
}

static int verify_one_kv_dtype(const char *backend_name, int32_t kv_dtype, uint32_t salt) {
    const uint32_t n_layers = 2u, hidden = 128u, n_heads = 2u, n_kv_heads = 2u;
    const uint32_t ffn = 256u, vocab = 256u, tpb = 16u, max_seq = 128u;
    const uint32_t n_prompt = 36u; /* 2 full blocks (32 tokens) + 4 tail tokens */
    uint32_t prompt[36];
    for (uint32_t i = 0u; i < n_prompt; ++i) prompt[i] = (i * 17u + 3u) % vocab;

    kont_model_t *m = kont_model_create(n_layers, hidden, n_heads, n_kv_heads, ffn, vocab, tpb, 9101ULL + salt);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, kv_dtype) != 0) {
        kont_model_destroy(m);
        return 0;
    }

    uint32_t bpb = kont_model_kv_block_bytes(m);
    char dir_path[256];
    snprintf(dir_path, sizeof(dir_path), "/tmp/kont-verify-disk-%ld-%u", (long)getpid(), salt);
    rm_tree_shallow(dir_path);

    /* 1. Cold prefill + decode reference */
    kont_arena_t *a1 = kont_arena_create(32u, bpb);
    kont_engine_t *e1 = a1 ? kont_engine_create(backend_name, m, a1, 4u, max_seq) : NULL;
    kont_batch_ctx_t *b1 = kont_batch_ctx_create(m, 4u, max_seq);
    kont_seq_t *s1 = a1 ? kont_seq_create(a1, 16u) : NULL;
    float *ref_logits = (float *)calloc(vocab, sizeof(float));
    if (!a1 || !e1 || !b1 || !s1 || !ref_logits) goto fail_early;

    int32_t ref_tok = -1;
    for (uint32_t pos = 0u; pos < n_prompt; ++pos) {
        kont_batch_reset(b1);
        if (kont_batch_push(b1, s1, pos, (int32_t)prompt[pos], NULL) < 0) goto fail_early;
        if (kont_engine_batch_exec(e1, b1, 1, (pos + 1u == n_prompt) ? 1 : 0) != 1) goto fail_early;
        if (pos + 1u == n_prompt) ref_tok = kont_batch_result_token(b1, 0u);
    }
    const float *lptr1 = kont_engine_batch_logits_ptr(e1, 0u);
    if (!lptr1) goto fail_early;
    memcpy(ref_logits, lptr1, (size_t)vocab * sizeof(float));

    /* 2. Persist full prefix blocks (2 blocks = 32 tokens) to Tier-3 Disk */
    uint64_t file_sz = 64ULL + (uint64_t)bpb;
    kont_disk_store_t *ds1 = kont_disk_store_create(dir_path, file_sz * 3ULL, bpb, tpb,
                                                    (uint32_t)kv_dtype, m->state_kind, 0);
    if (!ds1) goto fail_early;
    int32_t wrote = kont_disk_store_put_seq_prefix(ds1, s1, prompt, n_prompt, "domA|prinA|r1|prod1");
    int32_t dup   = kont_disk_store_put_seq_prefix(ds1, s1, prompt, n_prompt, "domA|prinA|r1|prod1");
    if (wrote != 2 || dup != 0 || kont_disk_store_dedup_skips(ds1) < 2ULL) {
        kont_disk_store_destroy(ds1);
        goto fail_early;
    }

    /* Tear down EVERYTHING (simulating full server restart) */
    kont_disk_store_destroy(ds1);
    (void)kont_seq_release_all(s1);
    kont_batch_ctx_destroy(b1);
    kont_engine_destroy(e1);
    if (kont_arena_live_blocks(a1) != 0u) {
        kont_arena_destroy(a1); free(ref_logits); kont_model_destroy(m);
        rm_tree_shallow(dir_path); return 0;
    }
    kont_arena_destroy(a1);

    /* 3. Warm-boot on brand-new arena & disk store: verify 0-ULP memcmp == 0! */
    kont_arena_t *a2 = kont_arena_create(32u, bpb);
    kont_engine_t *e2 = a2 ? kont_engine_create(backend_name, m, a2, 4u, max_seq) : NULL;
    kont_batch_ctx_t *b2 = kont_batch_ctx_create(m, 4u, max_seq);
    kont_disk_store_t *ds2 = kont_disk_store_create(dir_path, file_sz * 3ULL, bpb, tpb,
                                                    (uint32_t)kv_dtype, m->state_kind, 0);
    if (!a2 || !e2 || !b2 || !ds2 || kont_disk_store_entry_count(ds2) != 2u) {
        if (ds2) kont_disk_store_destroy(ds2);
        if (b2) kont_batch_ctx_destroy(b2);
        if (e2) kont_engine_destroy(e2);
        if (a2) kont_arena_destroy(a2);
        free(ref_logits);
        kont_model_destroy(m);
        rm_tree_shallow(dir_path);
        return 0;
    }

    /* 3a. Cross-scope isolation check -> must miss (0 loaded blocks, 0 live slabs) */
    uint32_t bad_loaded = 99u;
    kont_seq_t *s_wrong_scope = kont_disk_store_load_prefix(ds2, a2, 16u, prompt, n_prompt - 1u,
                                                            "domB|prinA|r1|prod1", &bad_loaded);
    if (s_wrong_scope != NULL || bad_loaded != 0u || kont_arena_live_blocks(a2) != 0u) {
        if (s_wrong_scope) (void)kont_seq_release_all(s_wrong_scope);
        kont_disk_store_destroy(ds2); kont_batch_ctx_destroy(b2); kont_engine_destroy(e2);
        kont_arena_destroy(a2); free(ref_logits); kont_model_destroy(m);
        rm_tree_shallow(dir_path); return 0;
    }

    /* 3b. Cross-kv_dtype isolation check -> store opened with opposite kv_dtype must miss */
    uint32_t other_dt = (kv_dtype == KONT_DTYPE_Q8_0) ? KONT_DTYPE_F16 : KONT_DTYPE_Q8_0;
    kont_disk_store_t *ds_other = kont_disk_store_create(dir_path, file_sz * 3ULL, bpb, tpb,
                                                         other_dt, m->state_kind, 0);
    uint32_t other_loaded = 99u;
    kont_seq_t *s_wrong_dt = ds_other ? kont_disk_store_load_prefix(ds_other, a2, 16u, prompt, n_prompt - 1u,
                                                                    "domA|prinA|r1|prod1", &other_loaded) : NULL;
    if (ds_other) kont_disk_store_destroy(ds_other);
    if (s_wrong_dt != NULL || other_loaded != 0u || kont_arena_live_blocks(a2) != 0u) {
        if (s_wrong_dt) (void)kont_seq_release_all(s_wrong_dt);
        kont_disk_store_destroy(ds2); kont_batch_ctx_destroy(b2); kont_engine_destroy(e2);
        kont_arena_destroy(a2); free(ref_logits); kont_model_destroy(m);
        rm_tree_shallow(dir_path); return 0;
    }

    /* 3c. Matching domain warm-boot load -> loads 2 full blocks (32 tokens) */
    uint32_t loaded = 0u;
    kont_seq_t *s2 = kont_disk_store_load_prefix(ds2, a2, 16u, prompt, n_prompt - 1u,
                                                 "domA|prinA|r1|prod1", &loaded);
    int ok = 1;
    if (!s2 || loaded != 2u || kont_seq_block_count(s2) != 2u) ok = 0;
    if (ok) {
        int32_t warm_tok = -1;
        for (uint32_t pos = loaded * tpb; pos < n_prompt; ++pos) {
            kont_batch_reset(b2);
            if (kont_batch_push(b2, s2, pos, (int32_t)prompt[pos], NULL) < 0) { ok = 0; break; }
            if (kont_engine_batch_exec(e2, b2, 1, (pos + 1u == n_prompt) ? 1 : 0) != 1) { ok = 0; break; }
            if (pos + 1u == n_prompt) warm_tok = kont_batch_result_token(b2, 0u);
        }
        const float *lptr2 = kont_engine_batch_logits_ptr(e2, 0u);
        if (!lptr2 || warm_tok != ref_tok || memcmp(lptr2, ref_logits, (size_t)vocab * sizeof(float)) != 0) {
            ok = 0;
        }
    }

    /* 4. LRU budget eviction check (max_bytes = 3 files; write 2 more under scope C -> must evict >= 1) */
    if (ok && s2) {
        int32_t w2 = kont_disk_store_put_seq_prefix(ds2, s2, prompt, n_prompt, "domC|prinC|r1|prod1");
        if (w2 != 2 || kont_disk_store_used_bytes(ds2) > kont_disk_store_max_bytes(ds2) ||
            kont_disk_store_evictions(ds2) < 1ULL) {
            ok = 0;
        }
    }
    if (s2) (void)kont_seq_release_all(s2);

    /* 5. Corrupt payload bytes on disk -> fail-closed with corrupt_rejects >= 1 and 0 HBM slab leaks! */
    if (ok) {
        if (corrupt_all_kslabs(dir_path) < 1) {
            ok = 0;
        } else {
            uint32_t cl = 0u;
            kont_seq_t *sc2 = kont_disk_store_load_prefix(ds2, a2, 16u, prompt, n_prompt - 1u, "domC|prinC|r1|prod1", &cl);
            if (sc2 != NULL || cl != 0u ||
                kont_disk_store_corrupt_rejects(ds2) < 1ULL || kont_arena_live_blocks(a2) != 0u) {
                if (sc2) (void)kont_seq_release_all(sc2);
                ok = 0;
            }
        }
    }

    /* 6. Cross-process peer discovery + Audit0ULP vs FastCommodity custody isolation + Epoch Ledger */
    if (ok) {
        char peer_dir[256];
        snprintf(peer_dir, sizeof(peer_dir), "/tmp/kont-t3-peer-%ld-%u", (long)getpid(), salt);
        rm_tree_shallow(peer_dir);
        kont_disk_store_t *ds_writer = kont_disk_store_create(peer_dir, file_sz * 8ULL, bpb, tpb,
                                                              kv_dtype, m->state_kind, 0);
        /* Boot peer reader BEFORE writer persists anything (empty in-memory index!). */
        kont_disk_store_t *ds_reader = kont_disk_store_create(peer_dir, file_sz * 8ULL, bpb, tpb,
                                                              kv_dtype, m->state_kind, 0);
        kont_seq_t *sw = kont_seq_create(a2, 16u);
        if (!ds_writer || !ds_reader || !sw) {
            ok = 0;
        } else {
            for (uint32_t pos = 0u; pos < n_prompt; ++pos) {
                kont_batch_reset(b2);
                if (kont_batch_push(b2, sw, pos, (int32_t)prompt[pos], NULL) < 0 ||
                    kont_engine_batch_exec(e2, b2, 1, 0) != 1) {
                    ok = 0;
                    break;
                }
            }
            if (ok) {
                const char *audit_dom = "m|cpu|f16|f16|audit|0ulp|domA|prinA|r1|prod1";
                const char *fast_dom  = "m|cpu|f16|f16|fast|non0ulp|domA|prinA|r1|prod1";
                if (kont_disk_store_put_seq_prefix(ds_writer, sw, prompt, n_prompt, audit_dom) != 2) {
                    ok = 0;
                }
                /* Already-booted peer reader MUST discover both audit blocks from shared disk! */
                uint32_t peer_loaded = 0u;
                kont_seq_t *sr_audit = kont_disk_store_load_prefix(ds_reader, a2, 16u, prompt,
                                                                   n_prompt - 1u, audit_dom, &peer_loaded);
                if (!sr_audit || peer_loaded != 2u || kont_disk_store_hit_blocks(ds_reader) != 2ULL) {
                    ok = 0;
                }
                if (sr_audit) (void)kont_seq_release_all(sr_audit);
                /* Opposite custody domain (fast|non0ulp) MUST see 0 hits (zero cross-custody poisoning)! */
                uint32_t fast_loaded = 99u;
                kont_seq_t *sr_fast = kont_disk_store_load_prefix(ds_reader, a2, 16u, prompt,
                                                                  n_prompt - 1u, fast_dom, &fast_loaded);
                if (sr_fast != NULL || fast_loaded != 0u) {
                    if (sr_fast) (void)kont_seq_release_all(sr_fast);
                    ok = 0;
                }
            }
        }
        if (sw) (void)kont_seq_release_all(sw);
        if (ds_reader) kont_disk_store_destroy(ds_reader);
        if (ds_writer) kont_disk_store_destroy(ds_writer);
        rm_tree_shallow(peer_dir);

        /* Verify POSIX atomic monotonic coordinator epoch ledger + corruption fail-closed */
        char led_path[256];
        snprintf(led_path, sizeof(led_path), "/tmp/kont-epoch-ledger-%ld-%u.bin", (long)getpid(), salt);
        (void)unlink(led_path);
        if (kont_epoch_ledger_read(led_path) != 0 ||
            kont_epoch_ledger_persist(led_path, 1ULL) != 1 ||
            kont_epoch_ledger_persist(led_path, 3ULL) != 3 ||
            kont_epoch_ledger_persist(led_path, 2ULL) != -2 ||
            kont_epoch_ledger_persist(led_path, 3ULL) != -2 ||
            kont_epoch_ledger_read(led_path) != 3) {
            ok = 0;
        }
        if (ok) {
            int cfd = open(led_path, O_RDWR);
            if (cfd >= 0) {
                uint8_t b0 = 0u;
                if (read(cfd, &b0, 1u) == 1) {
                    b0 ^= 0xFFu;
                    (void)lseek(cfd, 0, SEEK_SET);
                    (void)write(cfd, &b0, 1u);
                }
                close(cfd);
            }
            if (kont_epoch_ledger_read(led_path) >= 0 ||
                kont_epoch_ledger_persist(led_path, 4ULL) >= 0) {
                ok = 0;
            }
        }
        (void)unlink(led_path);
    }

    kont_disk_store_destroy(ds2);
    kont_batch_ctx_destroy(b2);
    kont_engine_destroy(e2);
    if (kont_arena_live_blocks(a2) != 0u) ok = 0;
    kont_arena_destroy(a2);
    free(ref_logits);
    kont_model_destroy(m);
    rm_tree_shallow(dir_path);
    return ok;

fail_early:
    if (s1) (void)kont_seq_release_all(s1);
    if (b1) kont_batch_ctx_destroy(b1);
    if (e1) kont_engine_destroy(e1);
    if (a1) kont_arena_destroy(a1);
    free(ref_logits);
    kont_model_destroy(m);
    rm_tree_shallow(dir_path);
    return 0;
}

int32_t kont_verify_tier3_disk_kv_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    if (!verify_one_kv_dtype(backend_name, KONT_DTYPE_F16, 1u)) return 0;
    if (!verify_one_kv_dtype(backend_name, KONT_DTYPE_Q8_0, 2u)) return 0;
    return 1;
}
