;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware Inference Engine, Model/Format/Backend Registry, Stateless BPE
;;; Tokenizer & Multi-Mode Sampler FFI (`csrc/ffi-engine.ss`, ADR-0191).
;;;
;;; Excised into pure Gerbil/Gambit Scheme (`runtime/emmu-kv/`):
;;;   - All 10 `c-kont-lineage-pool-*` bindings -> `std/algorithms/lineage-pool.ss`
;;;   - All 13 `c-kont-spec-wave-*` / `c-kont-spec-propose-*` / `c-kont-engine-spec-*`
;;;     bindings -> `spec-orchestrator.ss`
;;;   - All C arena / seq / bitset lifecycle -> `emmu-slab-arena.ss` & `vocab-bitset.ss`
;;;     (passed to Metal/CPU kernels via stateless POD struct views only!).

(import :tao3k/kontinuum/csrc/ffi-syntax
        :tao3k/kontinuum/csrc/ffi-model-props)

(export (import: :tao3k/kontinuum/csrc/ffi-model-props)
        c-kont-metal-available
        c-kont-engine-create
        c-kont-batch-ctx-create
        c-kont-batch-ctx-destroy
        c-kont-batch-ctx-tpb
        c-kont-batch-push
        c-kont-batch-push-unmasked
        c-kont-batch-push-ex
        c-kont-batch-push-unmasked-ex
        c-kont-model-decode-step
        c-kont-hybrid-ssm-commit-spec-row
        c-kont-hybrid-ssm-commit-ring-slot
        c-kont-sample-logits-ex-f32
        c-kont-engine-sample-row-ex-s32
        c-kont-tok-filter-bitset-ban-substr
        c-kont-engine-batch-submit-async
        c-kont-tok-encode-vector
        c-kont-tok-decode-piece
        c-kont-tok-decode-piece-u8
        c-kont-tok-decode-piece-into-u8
        c-kont-utf8-complete-prefix-len
        c-kont-utf8-decode-slice
        %pod-arena-new
        %pod-arena-update
        %pod-arena-free
        %pod-seq-new
        %pod-seq-sync
        %pod-seq-free
        register-emmu-pod-hooks!)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-engine#"
  (headers "kont_abi.h" "kont_linear_backend.h" "kont_model_spec.h" "kont_sampler.h" "kont_hotpath_kernels.h" "kont_lazy_expert_overclock.h" "<pthread.h>" "<stdlib.h>" "<string.h>")
  (ptr-types kont_arena_t kont_seq_t kont_model_t kont_decode_ctx_t
             kont_bitset_t kont_batch_ctx_t kont_engine_t kont_tokenizer_t)
  (types (kont_exec_ticket (struct "kont_exec_ticket")))
  (decls
    ;; Stateless POD view marshalers (0 C arena/seq/bitset lifecycle logic!)
    "static kont_arena_t *kont_pod_arena_new(uint64_t slab_addr, uint64_t slab_bytes, uint32_t max_b, uint32_t bpb, uint32_t hw, kont_arena_t *ssm) {
      kont_arena_t *a = (kont_arena_t *)calloc(1, sizeof(kont_arena_t));
      if (!a) return NULL;
      a->max_blocks = max_b; a->bytes_per_block = bpb;
      a->slab_alloc_bytes = (size_t)slab_bytes;
      a->slab_mem = (uint8_t *)(uintptr_t)slab_addr;
      a->slab_mem_is_mmap = (slab_addr != 0ULL) ? 1u : 0u;
      a->high_water_live_index = hw;
      a->ssm_pool = ssm;
      return a;
    }"
    "static void kont_pod_arena_update(kont_arena_t *a, uint64_t slab_addr, uint64_t slab_bytes, uint32_t hw, kont_arena_t *ssm) {
      if (!a) return;
      a->slab_mem = (uint8_t *)(uintptr_t)slab_addr;
      a->slab_alloc_bytes = (size_t)slab_bytes;
      a->high_water_live_index = hw;
      a->ssm_pool = ssm;
    }"
    "static void kont_pod_arena_free(kont_arena_t *a) { free(a); }"
    "static kont_seq_t *kont_pod_seq_new(kont_arena_t *a, uint32_t max_b) {
      kont_seq_t *s = (kont_seq_t *)calloc(1, sizeof(kont_seq_t));
      if (!s) return NULL;
      s->arena = a; s->max_blocks = max_b; s->ssm_slot_id = -1;
      s->block_ids = (int32_t *)calloc(max_b ? max_b : 1u, sizeof(int32_t));
      if (!s->block_ids) { free(s); return NULL; }
      return s;
    }"
    "static void kont_pod_seq_sync(kont_seq_t *s, kont_arena_t *a, uint32_t num_b, ___SCMOBJ bids_s32, int32_t ssm_sid) {
      if (!s) return;
      s->arena = a; s->ssm_slot_id = ssm_sid;
      uint32_t n = (num_b <= s->max_blocks) ? num_b : s->max_blocks;
      s->num_blocks = n;
      if (n > 0u && bids_s32 != ___FAL) memcpy(s->block_ids, ___BODY_AS(bids_s32, ___tS32VECTOR), (size_t)n * sizeof(int32_t));
    }"
    "static void kont_pod_seq_free(kont_seq_t *s) { if (s) { free(s->block_ids); free(s); } }"
    "typedef struct kont_pod_bctx_masks {
      kont_batch_ctx_t *bc;
      uint32_t cap;
      uint32_t cur;
      kont_bitset_t *masks;
      uint32_t *slot_caps;
      struct kont_pod_bctx_masks *next;
    } kont_pod_bctx_masks_t;
    static pthread_mutex_t kont_pod_bctx_mu = PTHREAD_MUTEX_INITIALIZER;
    static kont_pod_bctx_masks_t *kont_pod_bctx_head = NULL;
    static kont_pod_bctx_masks_t *kont_pod_bctx_find(kont_batch_ctx_t *bc) {
      for (kont_pod_bctx_masks_t *p = kont_pod_bctx_head; p; p = p->next) {
        if (p->bc == bc) return p;
      }
      return NULL;
    }
    static kont_batch_ctx_t *kont_batch_ctx_create_shim(const kont_model_t *m, uint32_t max_b, uint32_t max_seq) {
      kont_batch_ctx_t *bc = kont_batch_ctx_create(m, max_b, max_seq);
      if (!bc) return NULL;
      kont_pod_bctx_masks_t *p = (kont_pod_bctx_masks_t *)calloc(1, sizeof(kont_pod_bctx_masks_t));
      if (p) {
        uint32_t cap = max_b ? max_b : 1u;
        p->bc = bc; p->cap = cap; p->cur = 0u;
        p->masks = (kont_bitset_t *)calloc(cap, sizeof(kont_bitset_t));
        p->slot_caps = (uint32_t *)calloc(cap, sizeof(uint32_t));
        if (!p->masks || !p->slot_caps) { free(p->masks); free(p->slot_caps); free(p); p = NULL; }
        else {
          pthread_mutex_lock(&kont_pod_bctx_mu);
          p->next = kont_pod_bctx_head; kont_pod_bctx_head = p;
          pthread_mutex_unlock(&kont_pod_bctx_mu);
        }
      }
      return bc;
    }
    static void kont_batch_reset_shim(kont_batch_ctx_t *bc) {
      pthread_mutex_lock(&kont_pod_bctx_mu);
      kont_pod_bctx_masks_t *p = kont_pod_bctx_find(bc);
      if (p) p->cur = 0u;
      pthread_mutex_unlock(&kont_pod_bctx_mu);
      kont_batch_reset(bc);
    }
    static void kont_batch_ctx_destroy_shim(kont_batch_ctx_t *bc) {
      kont_pod_bctx_masks_t *found = NULL;
      pthread_mutex_lock(&kont_pod_bctx_mu);
      kont_pod_bctx_masks_t **pp = &kont_pod_bctx_head;
      while (*pp) {
        if ((*pp)->bc == bc) { found = *pp; *pp = found->next; break; }
        pp = &(*pp)->next;
      }
      pthread_mutex_unlock(&kont_pod_bctx_mu);
      if (found) {
        for (uint32_t i = 0u; i < found->cap; ++i) free(found->masks[i].words);
        free(found->masks); free(found->slot_caps); free(found);
      }
      kont_batch_ctx_destroy(bc);
    }
    static int32_t kont_batch_push_words_shim(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ words_u64, uint32_t vsz, int32_t want_logits) {
      if (words_u64 == ___FAL) return kont_batch_push_ex(bc, seq, pos, tok, NULL, want_logits);
      pthread_mutex_lock(&kont_pod_bctx_mu);
      kont_pod_bctx_masks_t *p = kont_pod_bctx_find(bc);
      pthread_mutex_unlock(&kont_pod_bctx_mu);
      if (!p || p->cur >= p->cap) return -1;
      uint32_t slot = p->cur++;
      uint32_t nw = (uint32_t)___U64VECTORSIZE(words_u64);
      if (nw > p->slot_caps[slot]) {
        uint64_t *nb = (uint64_t *)realloc(p->masks[slot].words, (size_t)nw * sizeof(uint64_t));
        if (!nb) return -1;
        p->masks[slot].words = nb;
        p->slot_caps[slot] = nw;
      }
      if (nw > 0u) memcpy(p->masks[slot].words, ___BODY_AS(words_u64, ___tU64VECTOR), (size_t)nw * sizeof(uint64_t));
      p->masks[slot].vocab_size = vsz;
      p->masks[slot].n_words = nw;
      return kont_batch_push_ex(bc, seq, pos, tok, &p->masks[slot], want_logits);
    }"
    "static uint32_t kont_tok_filter_ban_words_shim(const kont_tokenizer_t *tok, ___SCMOBJ words_u64, uint32_t vsz, const char *substr) {
      if (!tok || words_u64 == ___FAL) return 0u;
      kont_bitset_t bs;
      bs.vocab_size = vsz;
      bs.n_words = (uint32_t)___U64VECTORSIZE(words_u64);
      bs.words = ___CAST(uint64_t *, ___BODY_AS(words_u64, ___tU64VECTOR));
      return kont_tok_filter_bitset_ban_substr(tok, &bs, substr);
    }"
    "static int32_t kont_tok_special_ids_s32_shim(const kont_tokenizer_t *tok, ___SCMOBJ out_s32, uint32_t cap) {
      if (!tok || out_s32 == ___FAL || cap == 0u) return 0;
      uint32_t lim = (uint32_t)___S32VECTORSIZE(out_s32);
      return kont_tok_special_ids(tok, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), cap < lim ? cap : lim);
    }"
    "static int32_t kont_engine_copy_batch_logits_f32_shim(const kont_engine_t *eng, uint32_t row, ___SCMOBJ dst_f32) {
      if (!eng || dst_f32 == ___FAL) return 0;
      const float *p = kont_engine_batch_logits_ptr(eng, row);
      if (!p) return 0;
      size_t n = (size_t)___F32VECTORSIZE(dst_f32);
      memcpy(___BODY_AS(dst_f32, ___tF32VECTOR), p, n * sizeof(float));
      return (int32_t)n;
    }"
    "static int32_t kont_tok_decode_piece_u8_shim(const kont_tokenizer_t *tok, int32_t id, ___SCMOBJ dst_u8) {
      const char *p = kont_tok_decode_piece(tok, id);
      if (!p) return 0;
      size_t n = strlen(p);
      size_t cap = (size_t)___HD_BYTES(___HEADER(dst_u8));
      size_t cp = (n < cap) ? n : cap;
      if (cp > 0u) memcpy(___BODY_AS(dst_u8, ___tU8VECTOR), p, cp);
      return (int32_t)n;
    }"
    "static int32_t kont_engine_sample_row_ex_words_shim(kont_engine_t *e, uint32_t bi, ___SCMOBJ mw_u64, uint32_t mvsz, ___SCMOBJ h, uint32_t hl, ___SCMOBJ fp_f64, int32_t tk, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64, uint32_t blen, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) {
      kont_bitset_t bs; kont_bitset_t *mp = NULL;
      if (mw_u64 != ___FAL) { bs.vocab_size = mvsz; bs.n_words = (uint32_t)___U64VECTORSIZE(mw_u64); bs.words = ___CAST(uint64_t*, ___BODY_AS(mw_u64, ___tU64VECTOR)); mp = &bs; }
      const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
      int32_t nlp = kont_m14_need_logprobs(tn), etn = kont_m14_effective_top_n(tn);
      kont_sampler_cfg_t cfg; memset(&cfg, 0, sizeof(cfg));
      cfg.temperature = fp[0]; cfg.top_p = fp[1]; cfg.min_p = fp[2];
      cfg.repetition_penalty = fp[3]; cfg.presence_penalty = fp[4]; cfg.frequency_penalty = fp[5];
      cfg.top_k = tk; cfg.seed = sd; cfg.step = st; cfg.top_n = etn;
      cfg.bias_ids = (blen > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
      cfg.bias_vals = (blen > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
      cfg.bias_len = blen;
      double clp = 0.0; int32_t tc = 0;
      int32_t r = kont_engine_sample_batch_row_ex(e, bi, mp, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, &cfg, nlp?&clp:NULL, etn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, etn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, nlp?&tc:NULL);
      double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r;
    }"
    "static int32_t kont_sample_logits_ex_words_shim(___SCMOBJ lg, uint32_t V, ___SCMOBJ mw_u64, uint32_t mvsz, ___SCMOBJ h, uint32_t hl, ___SCMOBJ fp_f64, int32_t tk, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64, uint32_t blen, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) {
      kont_bitset_t bs; kont_bitset_t *mp = NULL;
      if (mw_u64 != ___FAL) { bs.vocab_size = mvsz; bs.n_words = (uint32_t)___U64VECTORSIZE(mw_u64); bs.words = ___CAST(uint64_t*, ___BODY_AS(mw_u64, ___tU64VECTOR)); mp = &bs; }
      const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
      int32_t nlp = kont_m14_need_logprobs(tn), etn = kont_m14_effective_top_n(tn);
      kont_sampler_cfg_t cfg; memset(&cfg, 0, sizeof(cfg));
      cfg.temperature = fp[0]; cfg.top_p = fp[1]; cfg.min_p = fp[2];
      cfg.repetition_penalty = fp[3]; cfg.presence_penalty = fp[4]; cfg.frequency_penalty = fp[5];
      cfg.top_k = tk; cfg.seed = sd; cfg.step = st; cfg.top_n = etn;
      cfg.bias_ids = (blen > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
      cfg.bias_vals = (blen > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
      cfg.bias_len = blen;
      double clp = 0.0; int32_t tc = 0;
      int32_t r = kont_sample_logits_ex(___CAST(const float *, ___BODY_AS(lg, ___tF32VECTOR)), V, mp, hl ? ___CAST(const int32_t *, ___BODY_AS(h, ___tS32VECTOR)) : NULL, hl, &cfg, nlp ? &clp : NULL, etn > 0 ? ___CAST(int32_t *, ___BODY_AS(ti, ___tS32VECTOR)) : NULL, etn > 0 ? ___CAST(double *, ___BODY_AS(tl, ___tF64VECTOR)) : NULL, nlp ? &tc : NULL);
      double *out = ___CAST(double *, ___BODY_AS(mf, ___tF64VECTOR)); out[0] = clp; out[1] = (double)tc; return r;
    }"
    "static int32_t kont_tok_encode_s32vec_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)), cap);
    }"
    "static int32_t kont_tok_encode_slice_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)) + out_off, cap);
    }"
    "static int32_t kont_model_moe_strata_stats_u64_shim(const kont_model_t *m, ___SCMOBJ out_u64) {
      if (___U64VECTORSIZE(out_u64) < 15) return 0;
      return kont_model_moe_strata_stats_flat(m, ___CAST(uint64_t *, ___BODY_AS(out_u64, ___tU64VECTOR)));
    }"
    "static int32_t kont_model_lazy_export_expert_to_addr_u64_shim(const kont_model_t *m, uint32_t l, uint32_t e, uint64_t dst_addr, uint64_t dst_cap, ___SCMOBJ out_u64) {
      if (___U64VECTORSIZE(out_u64) < 2) return 0;
      uint64_t *p = ___CAST(uint64_t *, ___BODY_AS(out_u64, ___tU64VECTOR));
      return kont_model_lazy_export_expert_to_addr(m, l, e, dst_addr, dst_cap, &p[0], &p[1]);
    }"
    "static int32_t kont_model_lazy_export_expert_slab_u8_shim(const kont_model_t *m, uint32_t l, uint32_t e, ___SCMOBJ dst_u8, ___SCMOBJ out_u64) {
      if (___U64VECTORSIZE(out_u64) < 2) return 0;
      uint64_t *p = ___CAST(uint64_t *, ___BODY_AS(out_u64, ___tU64VECTOR));
      return kont_model_lazy_export_expert_slab_bytes(m, l, e, ___CAST(uint8_t *, ___BODY_AS(dst_u8, ___tU8VECTOR)), (uint64_t)___U8VECTORSIZE(dst_u8), &p[0], &p[1]);
    }"
    "static int32_t kont_model_lazy_import_expert_slab_u8_shim(kont_model_t *m, uint32_t l, uint32_t e, ___SCMOBJ src_u8, uint64_t src_len, uint64_t expected_digest) {
      if (src_len > (uint64_t)___U8VECTORSIZE(src_u8)) return 0;
      return kont_model_lazy_import_expert_slab_bytes(m, l, e, ___CAST(const uint8_t *, ___BODY_AS(src_u8, ___tU8VECTOR)), src_len, expected_digest);
    }"
    "static int32_t kont_tok_encode_s32vec_off_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      size_t vec_len = (size_t)___S32VECTORSIZE(s32vec);
      if ((size_t)out_off >= vec_len) return 0;
      size_t avail = vec_len - (size_t)out_off;
      int32_t eff_cap = ((size_t)cap > avail) ? (int32_t)avail : cap;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)) + out_off, eff_cap);
    }"
    "static int32_t kont_tok_encode_u8_s32vec_off_shim(const kont_tokenizer_t *tok, ___SCMOBJ u8vec, uint32_t byte_off, uint32_t byte_len, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
      if (!tok || cap <= 0) return 0;
      size_t u8_len = (size_t)___U8VECTORSIZE(u8vec), vec_len = (size_t)___S32VECTORSIZE(s32vec);
      if ((size_t)byte_off > u8_len || (size_t)byte_len > u8_len - (size_t)byte_off || (size_t)out_off >= vec_len) return 0;
      size_t avail = vec_len - (size_t)out_off;
      int32_t eff_cap = ((size_t)cap > avail) ? (int32_t)avail : cap;
      return kont_tok_encode_into(tok, ___CAST(const char *, ___BODY_AS(u8vec, ___tU8VECTOR)) + byte_off, (size_t)byte_len, ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)) + out_off, eff_cap);
    }")
  (internal
    (%pod-arena-new       (unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 kont_arena_t*) kont_arena_t* "kont_pod_arena_new")
    (%pod-arena-update    (kont_arena_t* unsigned-int64 unsigned-int64 unsigned-int32 kont_arena_t*) void "kont_pod_arena_update")
    (%pod-arena-free      (kont_arena_t*) void "kont_pod_arena_free")
    (%pod-seq-new         (kont_arena_t* unsigned-int32) kont_seq_t* "kont_pod_seq_new")
    (%pod-seq-sync        (kont_seq_t* kont_arena_t* unsigned-int32 scheme-object int32) void "kont_pod_seq_sync")
    (%pod-seq-free        (kont_seq_t*) void "kont_pod_seq_free")
    (%engine-create-raw   (nonnull-char-string kont_model_t* kont_arena_t* unsigned-int32 unsigned-int32) kont_engine_t* "kont_engine_create")
    (%batch-push-words    (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 int32) int32 "kont_batch_push_words_shim")
    (%model-decode-step-raw (kont_model_t* kont_decode_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int64) int32 "kont_model_decode_step")
    (%hybrid-ssm-commit-spec-row-raw (kont_model_t* kont_seq_t* unsigned-int32 kont_batch_ctx_t* unsigned-int32) int32 "kont_hybrid_ssm_commit_spec_row")
    (%hybrid-ssm-commit-ring-slot-raw (kont_model_t* kont_seq_t* unsigned-int32 kont_batch_ctx_t* unsigned-int32 int32 unsigned-int32) int32 "kont_hybrid_ssm_commit_ring_slot")
    (%sample-logits-ex-f32-raw (scheme-object unsigned-int32 scheme-object unsigned-int32 scheme-object unsigned-int32 scheme-object int32 unsigned-int64 unsigned-int32 int32 scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_sample_logits_ex_words_shim")
    (%engine-sample-row-ex-raw (kont_engine_t* unsigned-int32 scheme-object unsigned-int32 scheme-object unsigned-int32 scheme-object int32 unsigned-int64 unsigned-int32 int32 scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_ex_words_shim")
    (%tok-filter-ban-words (kont_tokenizer_t* scheme-object unsigned-int32 UTF-8-string) unsigned-int32 "kont_tok_filter_ban_words_shim")
    (c-kont-batch-ctx-create-raw   (kont_model_t* unsigned-int32 unsigned-int32) kont_batch_ctx_t* "kont_batch_ctx_create_shim")
    (c-kont-batch-ctx-destroy-raw  (kont_batch_ctx_t*) void "kont_batch_ctx_destroy_shim")
    (c-kont-engine-batch-submit-raw (kont_engine_t* kont_batch_ctx_t* int32 int32) kont_exec_ticket "kont_engine_submit_ticket"))
  (fns
    ;; Dtype, Format, Backend & 6-Tuple Kernel Registry
    (c-kont-format-probe           (nonnull-char-string) int32 "kont_format_probe")
    (c-kont-backend-available      (nonnull-char-string) int32 "kont_backend_available")
    (c-kont-backend-working-set-mb (nonnull-char-string) unsigned-int32 "kont_backend_working_set_mb")
    (c-kont-registry-kernel-count  (int32) unsigned-int32 "kont_registry_kernel_count")
    (c-kont-registry-lookup-name   (int32 int32 int32 int32 int32 int32 unsigned-int32) nonnull-char-string "___return((char *)kont_registry_lookup_name(___arg1, ___arg2, ___arg3, ___arg4, ___arg5, ___arg6, ___arg7));")
    ;; Universal Model & Batch Staging
    (c-kont-model-create           (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create")
    (c-kont-model-load             (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32) kont_model_t* "kont_model_load")
    (c-kont-model-destroy          (kont_model_t*) void "kont_model_destroy")
    (c-kont-model-set-kv-dtype     (kont_model_t* int32) int32 "kont_model_set_kv_dtype")
    (c-kont-model-create-mla-moe   (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create_mla_moe")
    (c-kont-model-create-gqa-moe   (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create_gqa_moe")
    (c-kont-model-set-mla-sparse-topk-blocks (kont_model_t* unsigned-int32) int32 "kont_model_set_mla_sparse_topk_blocks")
    (c-kont-model-set-moe-routing-kind       (kont_model_t* unsigned-int32) int32 "kont_model_set_moe_routing_kind")
    (c-kont-model-set-ffn-act-kind           (kont_model_t* unsigned-int32) int32 "kont_model_set_ffn_act_kind")
    (c-kont-model-ffn-act-kind               (kont_model_t*) unsigned-int32 "kont_model_ffn_act_kind")
    (c-kont-model-sliding-window             (kont_model_t*) unsigned-int32 "kont_model_sliding_window")
    (c-kont-model-global-head-dim            (kont_model_t*) unsigned-int32 "kont_model_global_head_dim")
    (c-kont-model-attention-k-eq-v           (kont_model_t*) unsigned-int32 "kont_model_attention_k_eq_v")
    (c-kont-model-configure-attn-geometry    (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 unsigned-int32) int32 "kont_model_configure_attn_geometry")
    (c-kont-model-enable-sandwich-norms      (kont_model_t* unsigned-int32) int32 "kont_model_enable_sandwich_norms")
    (c-kont-model-set-scalar-controls        (kont_model_t* float32 float32 float32) int32 "kont_model_set_scalar_controls")
    (c-kont-model-embed-scale                (kont_model_t*) float32 "kont_model_embed_scale")
    (c-kont-model-attn-logit-softcap         (kont_model_t*) float32 "kont_model_attn_logit_softcap")
    (c-kont-model-final-logit-softcap        (kont_model_t*) float32 "kont_model_final_logit_softcap")
    (c-kont-model-attach-moe-strata          (kont_model_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_model_attach_moe_strata")
    (c-kont-model-moe-strata-reclaim         (kont_model_t*) unsigned-int32 "kont_model_moe_strata_reclaim")
    (c-kont-model-moe-strata-reclaim-tri     (kont_model_t* unsigned-int64) unsigned-int32 "kont_model_moe_strata_reclaim_tri")
    (c-kont-model-moe-strata-set-min-parked-epoch (kont_model_t* unsigned-int64) void "kont_model_moe_strata_set_min_parked_epoch")
    (c-kont-model-moe-strata-reclaim-skipped-parked (kont_model_t*) unsigned-int64 "kont_model_moe_strata_reclaim_skipped_parked")
    (c-kont-model-moe-strata-stats-u64       (kont_model_t* scheme-object) int32 "kont_model_moe_strata_stats_u64_shim")
    (c-kont-model-arch-name        (kont_model_t*) nonnull-char-string "___return((char *)kont_model_arch_name(___arg1));")
    (c-kont-model-name             (kont_model_t*) nonnull-char-string "___return((char *)kont_model_name(___arg1));")
    (c-kont-model-save-gguf        (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_gguf")
    (c-kont-model-save-safetensors-dir (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_safetensors_dir")
    (c-kont-model-create-hybrid-ssm (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create_hybrid_ssm")
    (c-kont-model-layer-kind       (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_layer_kind")
    (c-kont-model-save-hybrid-ssm-safetensors-dir (kont_model_t* nonnull-char-string int32 int32 int32) int32 "kont_model_save_hybrid_ssm_safetensors_dir")
    (c-kont-model-attach-synthetic-looped-adapter (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 float32 int32 unsigned-int64) int32 "kont_model_attach_synthetic_looped_adapter")
    (c-kont-model-load-looped-adapter (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 float32) int32 "kont_model_load_looped_adapter")
    (c-kont-model-set-loop-passes  (kont_model_t* unsigned-int32) int32 "kont_model_set_loop_passes")
    (c-kont-decode-ctx-create      (kont_model_t* unsigned-int32) kont_decode_ctx_t* "kont_decode_ctx_create")
    (c-kont-decode-ctx-destroy     (kont_decode_ctx_t*) void "kont_decode_ctx_destroy")
    (c-kont-batch-reset            (kont_batch_ctx_t*) void "kont_batch_reset_shim")
    (c-kont-batch-ensure-spec-ssm-ring (kont_batch_ctx_t* kont_model_t* unsigned-int32) int32 "kont_batch_ensure_spec_ssm_ring")
    (c-kont-batch-advise-spec-ssm-ring-idle (kont_batch_ctx_t* kont_model_t* unsigned-int32) unsigned-int64 "kont_batch_advise_spec_ssm_ring_idle")
    (c-kont-batch-set-spec-ssm-capture (kont_batch_ctx_t* int32) void "kont_batch_set_spec_ssm_capture")
    (c-kont-batch-exec             (kont_model_t* kont_batch_ctx_t* int32) int32 "kont_batch_exec")
    (c-kont-batch-result-token     (kont_batch_ctx_t* unsigned-int32) int32 "kont_batch_result_token")
    (c-kont-batch-spec-op-dispatches  (kont_batch_ctx_t*) unsigned-int64 "kont_batch_spec_op_dispatches")
    ;; Unified Backend-Agnostic Inference Engine
    (c-kont-engine-destroy         (kont_engine_t*) void "kont_engine_destroy")
    (c-kont-engine-backend-name    (kont_engine_t*) nonnull-char-string "___return((char *)kont_engine_backend_name(___arg1));")
    (c-kont-engine-device-name     (kont_engine_t*) nonnull-char-string "___return((char *)kont_engine_device_name(___arg1));")
    (c-kont-engine-supports-async-pipeline (kont_engine_t*) int32 "kont_engine_supports_async_pipeline")
    (c-kont-engine-zero-copy-arena (kont_engine_t*) int32 "kont_engine_zero_copy_arena")
    (c-kont-engine-hotswap-plan    (kont_engine_t* int32 int32) int32 "kont_engine_hotswap_plan")
    (c-kont-engine-install-scheme-dag (kont_engine_t* int32 int32 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_engine_install_scheme_dag")
    (c-kont-engine-active-dag-digest (kont_engine_t*) unsigned-int64 "kont_engine_active_dag_digest")
    (c-kont-engine-active-dag-flags  (kont_engine_t*) unsigned-int32 "kont_engine_active_dag_flags")
    (c-kont-engine-active-dag-generation (kont_engine_t*) unsigned-int32 "kont_engine_active_dag_generation")
    (c-kont-engine-active-plan-id       (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_id")
    (c-kont-engine-active-plan-refcount (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_refcount")
    (c-kont-engine-ticket-slot     (kont_exec_ticket) int32 "___return(___arg1.slot_id);")
    (c-kont-engine-ticket-plan     (kont_exec_ticket) unsigned-int64 "___return(___arg1.plan_id);")
    (c-kont-engine-batch-await     (kont_engine_t* kont_exec_ticket kont_batch_ctx_t*) int32 "kont_engine_await_ticket")
    (c-kont-engine-batch-exec      (kont_engine_t* kont_batch_ctx_t* int32 int32) int32 "kont_engine_batch_exec")
    (c-kont-engine-copy-batch-logits-f32 (kont_engine_t* unsigned-int32 scheme-object) int32 "kont_engine_copy_batch_logits_f32_shim")
    (c-kont-engine-set-wake-fd     (kont_engine_t* int32) void "kont_engine_set_wake_fd")
    (c-kont-engine-ticket-status   (kont_engine_t* kont_exec_ticket) int32 "kont_engine_ticket_status")
    (c-kont-linear-resolve-det-flag (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_resolve_det_flag")
    (c-kont-linear-active-provider-name (nonnull-char-string nonnull-char-string unsigned-int32) nonnull-char-string "___return((char *)kont_linear_active_provider_name(___arg1, ___arg2, ___arg3));")
    (c-kont-linear-active-is-0ulp  (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_active_is_0ulp")
    (c-kont-linear-mps-register-external () int32 "kont_linear_mps_register_external")
    (c-kont-linear-mps-dispatch-count () unsigned-int64 "kont_linear_mps_dispatch_count")
    (c-kont-linear-mps-fallback-count () unsigned-int64 "kont_linear_mps_fallback_count")
    (c-kont-engine-inflight-slots  (kont_engine_t*) int32 "kont_engine_inflight_slots")
    (c-kont-engine-batch-logits-fnv64 (kont_engine_t* unsigned-int32) unsigned-int64 "kont_engine_batch_logits_fnv64")
    (c-kont-engine-gpu-timeline-reset (kont_engine_t*) void "kont_engine_gpu_timeline_reset")
    (c-kont-engine-gpu-cmd-count   (kont_engine_t*) unsigned-int64 "kont_engine_gpu_cmd_count")
    (c-kont-engine-gpu-active-ms-total (kont_engine_t*) double "kont_engine_gpu_active_ms_total")
    (c-kont-engine-gpu-union-active-ms-total (kont_engine_t*) double "kont_engine_gpu_union_active_ms_total")
    (c-kont-engine-gpu-overlap-ms-total (kont_engine_t*) double "kont_engine_gpu_overlap_ms_total")
    (c-kont-engine-gpu-window-ms-total (kont_engine_t*) double "kont_engine_gpu_window_ms_total")
    (c-kont-engine-gpu-gap-ms-total (kont_engine_t*) double "kont_engine_gpu_gap_ms_total")
    (c-kont-engine-gpu-host-wait-ms-total (kont_engine_t*) double "kont_engine_gpu_host_wait_ms_total")
    (c-kont-engine-lineage-gqa-batches (kont_engine_t*) unsigned-int64 "kont_engine_lineage_gqa_batches")
    (c-kont-engine-lineage-slabs-saved (kont_engine_t*) unsigned-int64 "kont_engine_lineage_slabs_saved")
    (c-kont-engine-lineage-kv-bytes-saved (kont_engine_t*) unsigned-int64 "kont_engine_lineage_kv_bytes_saved")
    ;; Lock-Free Stateless Tokenizer & Sliced Prefix Hashing
    (c-kont-tok-load               (nonnull-char-string) kont_tokenizer_t* "kont_tok_load")
    (c-kont-tok-create-synthetic-bpe () kont_tokenizer_t* "kont_tok_create_synthetic_bpe")
    (c-kont-tok-destroy            (kont_tokenizer_t*) void "kont_tok_destroy")
    (c-kont-tok-vocab-size         (kont_tokenizer_t*) unsigned-int32 "kont_tok_vocab_size")
    (c-kont-tok-eos-id             (kont_tokenizer_t*) int32 "kont_tok_eos_id")
    (c-kont-tok-special-ids-s32    (kont_tokenizer_t* scheme-object unsigned-int32) int32 "kont_tok_special_ids_s32_shim")
    (c-kont-tok-encode-into-s32    (kont_tokenizer_t* UTF-8-string scheme-object int32) int32 "kont_tok_encode_s32vec_shim")
    (c-kont-tok-encode-into-slice  (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_slice_shim")
    (c-kont-tok-decode-piece-into-u8 (kont_tokenizer_t* int32 scheme-object) int32 "kont_tok_decode_piece_u8_shim")
    ;; C4-Linearized Lazy Expert Loader & Offset BPE Codecs
    (c-kont-model-physical-floor-field   (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_physical_floor_field")
    (c-kont-model-attach-lazy-overclock  (kont_model_t* unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_model_attach_lazy_overclock")
    (c-kont-model-detach-lazy-overclock  (kont_model_t*) void "kont_model_detach_lazy_overclock")
    (c-kont-model-lazy-set-c4-rank       (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_model_lazy_set_c4_rank")
    (c-kont-model-lazy-load-expert       (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_lazy_load_expert")
    (c-kont-model-lazy-pin-expert        (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_lazy_pin_expert")
    (c-kont-model-lazy-unpin-expert      (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_lazy_unpin_expert")
    (c-kont-model-lazy-alloc-overclock   (kont_model_t* unsigned-int32 unsigned-int64) int32 "kont_model_lazy_alloc_overclock")
    (c-kont-model-lazy-shed-overclock    (kont_model_t* unsigned-int64) unsigned-int64 "kont_model_lazy_shed_overclock")
    (c-kont-model-lazy-advance-epoch     (kont_model_t*) unsigned-int64 "kont_model_lazy_advance_epoch")
    (c-kont-model-lazy-begin-drain-c4-packed (kont_model_t* int32) int64 "kont_model_lazy_begin_drain_c4_packed")
    (c-kont-model-lazy-complete-drain-qsbr (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 int32) int32 "kont_model_lazy_complete_drain_qsbr")
    (c-kont-model-lazy-slot-word         (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_slot_word")
    (c-kont-model-lazy-stat-field        (kont_model_t* unsigned-int32) unsigned-int64 "kont_model_lazy_stat_field")
    (c-kont-model-lazy-expert-mmap-offset (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_expert_mmap_offset")
    (c-kont-model-lazy-expert-segment-count (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int32 "kont_model_lazy_expert_segment_count")
    (c-kont-model-lazy-expert-segment-offset (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_expert_segment_offset")
    (c-kont-model-lazy-expert-segment-len (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_expert_segment_len")
    (c-kont-model-lazy-resident-mmap-bytes (kont_model_t*) unsigned-int64 "kont_model_lazy_resident_mmap_bytes")
    (c-kont-model-lazy-slot-hits         (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_slot_hits")
    (c-kont-model-lazy-slot-in-hot-pool  (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int32 "kont_model_lazy_slot_in_hot_pool")
    (c-kont-model-lazy-sync-hot-pool     (kont_model_t*) int32 "kont_model_lazy_sync_hot_pool")
    (c-kont-model-lazy-expert-slab-bytes             (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_expert_slab_bytes")
    (c-kont-model-lazy-export-expert-to-addr         (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_model_lazy_export_expert_to_addr_u64_shim")
    (c-kont-model-lazy-import-expert-from-addr       (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_model_lazy_import_expert_from_addr")
    (c-kont-model-lazy-export-expert-slab-u8         (kont_model_t* unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_model_lazy_export_expert_slab_u8_shim")
    (c-kont-model-lazy-import-expert-slab-u8         (kont_model_t* unsigned-int32 unsigned-int32 scheme-object unsigned-int64 unsigned-int64) int32 "kont_model_lazy_import_expert_slab_u8_shim")
    (c-kont-model-lazy-hot-slab-metal-nocopy-ok      (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_lazy_hot_slab_metal_nocopy_ok")
    (c-kont-model-lazy-set-cooldown-epochs           (kont_model_t* unsigned-int64) unsigned-int64 "kont_model_lazy_set_cooldown_epochs")
    (c-kont-model-lazy-get-cooldown-epochs           (kont_model_t*) unsigned-int64 "kont_model_lazy_get_cooldown_epochs")
    (c-kont-tok-encode-into-s32-off                  (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_s32vec_off_shim")
    (c-kont-tok-encode-u8-into-s32-off               (kont_tokenizer_t* scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int32 int32) int32 "kont_tok_encode_u8_s32vec_off_shim")))

;; ── Strictly-Acyclic POD View Hook Registration (bound by emmu-arena-runtime) ──
(def *emmu-arena->pod-hook* (lambda (a) a))
(def *emmu-seq->pod-hook*   (lambda (s _pos _tpb) s))
(def *emmu-bitset->words-hook* (lambda (_m) (values #f 0)))

(def (register-emmu-pod-hooks! arena-fn seq-fn bitset-fn)
  (set! *emmu-arena->pod-hook* arena-fn)
  (set! *emmu-seq->pod-hook* seq-fn)
  (set! *emmu-bitset->words-hook* bitset-fn))

(def (c-kont-engine-create backend model arena max-batch max-seq)
  (%engine-create-raw backend model (*emmu-arena->pod-hook* arena) max-batch max-seq))

;; Per-batch-ctx exact `tokens_per_block` table so `%push-common` allocates the
;; exact KV block index for any model block geometry (4/8/16/32/64 tokens/block).
(def *bctx-tpb-mu*  (make-mutex 'bctx-tpb))
(def *bctx-tpb-map* (make-hash-table-eq))

(def (c-kont-batch-ctx-create model max-batch max-seq)
  (let ((bc (c-kont-batch-ctx-create-raw model max-batch max-seq)))
    (when bc
      (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
        (mutex-lock! *bctx-tpb-mu*)
        (hash-put! *bctx-tpb-map* bc tpb)
        (mutex-unlock! *bctx-tpb-mu*)))
    bc))

(def (c-kont-batch-ctx-destroy bc)
  (when bc
    (mutex-lock! *bctx-tpb-mu*)
    (hash-remove! *bctx-tpb-map* bc)
    (mutex-unlock! *bctx-tpb-mu*))
  (c-kont-batch-ctx-destroy-raw bc))

(def (c-kont-batch-ctx-tpb bc)
  (mutex-lock! *bctx-tpb-mu*)
  (let ((tpb (hash-ref *bctx-tpb-map* bc 16)))
    (mutex-unlock! *bctx-tpb-mu*)
    tpb))

(def (%push-common bc seq pos tok mask want-logits)
  (let ((spod (*emmu-seq->pod-hook* seq pos (c-kont-batch-ctx-tpb bc))))
    (let-values (((mw mv) (*emmu-bitset->words-hook* mask)))
      (%batch-push-words bc spod pos tok mw mv want-logits))))

(def (c-kont-batch-push bc seq pos tok mask) (%push-common bc seq pos tok mask 1))
(def (c-kont-batch-push-unmasked bc seq pos tok) (%push-common bc seq pos tok #f 1))
(def (c-kont-batch-push-ex bc seq pos tok mask want-logits) (%push-common bc seq pos tok mask want-logits))
(def (c-kont-batch-push-unmasked-ex bc seq pos tok want-logits) (%push-common bc seq pos tok #f want-logits))

(def (c-kont-model-decode-step model dctx seq pos tok flags)
  (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
    (%model-decode-step-raw model dctx (*emmu-seq->pod-hook* seq pos tpb) pos tok flags)))

(def (c-kont-hybrid-ssm-commit-spec-row model seq pos bc row)
  (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
    (%hybrid-ssm-commit-spec-row-raw model (*emmu-seq->pod-hook* seq pos tpb) pos bc row)))

(def (c-kont-hybrid-ssm-commit-ring-slot model seq pos bc slot det flags)
  (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
    (%hybrid-ssm-commit-ring-slot-raw model (*emmu-seq->pod-hook* seq pos tpb) pos bc slot det flags)))

(def (c-kont-sample-logits-ex-f32 lg V mask h hl fp tk sd st tn bids bvals blen mf ti tl)
  (let-values (((mw mv) (*emmu-bitset->words-hook* mask)))
    (%sample-logits-ex-f32-raw lg V mw mv h hl fp tk sd st tn bids bvals blen mf ti tl)))

(def (c-kont-engine-sample-row-ex-s32 eng bi mask h hl fp tk sd st tn bids bvals blen mf ti tl)
  (let-values (((mw mv) (*emmu-bitset->words-hook* mask)))
    (%engine-sample-row-ex-raw eng bi mw mv h hl fp tk sd st tn bids bvals blen mf ti tl)))

(def (c-kont-tok-filter-bitset-ban-substr tok mask substr)
  (let-values (((mw mv) (*emmu-bitset->words-hook* mask)))
    (if mw (%tok-filter-ban-words tok mw mv substr) 0)))

(def (c-kont-metal-available) (c-kont-backend-available "metal"))

(def (c-kont-engine-batch-submit-async engine batch deterministic logits)
  (let ((ticket (c-kont-engine-batch-submit-raw engine batch deterministic logits)))
    (and (>= (c-kont-engine-ticket-slot ticket) 0) ticket)))

(def (c-kont-tok-encode-vector tok text)
  (let* ((cap (max 256 (+ (* 4 (string-length text)) 32)))
         (buf (make-s32vector cap 0))
         (n (c-kont-tok-encode-into-s32 tok text buf cap))
         (out (make-vector n 0)))
    (let loop ((i 0))
      (when (fx< i n) (vector-set! out i (s32vector-ref buf i)) (loop (fx+ i 1))))
    out))

(def (c-kont-tok-decode-piece-u8 tok id)
  (let* ((tmp (make-u8vector 64 0))
         (n   (c-kont-tok-decode-piece-into-u8 tok id tmp)))
    (cond
      ((fx<= n 0) (make-u8vector 0 0))
      ((fx<= n 64) (let ((out (make-u8vector n 0))) (subu8vector-move! tmp 0 n out 0) out))
      (else (let ((out (make-u8vector n 0))) (c-kont-tok-decode-piece-into-u8 tok id out) out)))))

(def (%utf8-cont? b) (fx= (fxand b #xC0) #x80))
(def (%utf8-valid-b1-3? b0 b1)
  (and (%utf8-cont? b1) (or (not (fx= b0 #xE0)) (fx>= b1 #xA0)) (or (not (fx= b0 #xED)) (fx<= b1 #x9F))))
(def (%utf8-valid-b1-4? b0 b1)
  (and (%utf8-cont? b1) (or (not (fx= b0 #xF0)) (fx>= b1 #x90)) (or (not (fx= b0 #xF4)) (fx<= b1 #x8F))))

(def (c-kont-utf8-complete-prefix-len u8 len)
  (let lp ((i 0))
    (if (fx>= i len) len
      (let ((b0 (u8vector-ref u8 i)))
        (cond
          ((fx< b0 #x80) (lp (fx+ i 1)))
          ((and (fx>= b0 #xC2) (fx<= b0 #xDF))
           (if (fx>= (fx+ i 1) len) i (lp (fx+ i (if (%utf8-cont? (u8vector-ref u8 (fx+ i 1))) 2 1)))))
          ((and (fx>= b0 #xE0) (fx<= b0 #xEF))
           (cond ((fx>= (fx+ i 1) len) i)
                 ((not (%utf8-valid-b1-3? b0 (u8vector-ref u8 (fx+ i 1)))) (lp (fx+ i 1)))
                 ((fx>= (fx+ i 2) len) i)
                 ((%utf8-cont? (u8vector-ref u8 (fx+ i 2))) (lp (fx+ i 3)))
                 (else (lp (fx+ i 1)))))
          ((and (fx>= b0 #xF0) (fx<= b0 #xF4))
           (cond ((fx>= (fx+ i 1) len) i)
                 ((not (%utf8-valid-b1-4? b0 (u8vector-ref u8 (fx+ i 1)))) (lp (fx+ i 1)))
                 ((fx>= (fx+ i 2) len) i)
                 ((not (%utf8-cont? (u8vector-ref u8 (fx+ i 2)))) (lp (fx+ i 1)))
                 ((fx>= (fx+ i 3) len) i)
                 ((%utf8-cont? (u8vector-ref u8 (fx+ i 3))) (lp (fx+ i 4)))
                 (else (lp (fx+ i 1)))))
          (else (lp (fx+ i 1))))))))

(def (c-kont-utf8-decode-slice u8 start end)
  (if (fx>= start end) ""
    (let ((out (make-string (fx- end start))))
      (let lp ((i start) (o 0))
        (if (fx>= i end)
          (if (fx= o (string-length out)) out (substring out 0 o))
          (let ((b0 (u8vector-ref u8 i)))
            (cond
              ((fx< b0 #x80) (string-set! out o (integer->char b0)) (lp (fx+ i 1) (fx+ o 1)))
              ((and (fx>= b0 #xC2) (fx<= b0 #xDF) (fx< (fx+ i 1) end) (%utf8-cont? (u8vector-ref u8 (fx+ i 1))))
               (string-set! out o (integer->char (fxior (fxarithmetic-shift (fxand b0 #x1F) 6) (fxand (u8vector-ref u8 (fx+ i 1)) #x3F))))
               (lp (fx+ i 2) (fx+ o 1)))
              ((and (fx>= b0 #xE0) (fx<= b0 #xEF) (fx< (fx+ i 2) end) (%utf8-valid-b1-3? b0 (u8vector-ref u8 (fx+ i 1))) (%utf8-cont? (u8vector-ref u8 (fx+ i 2))))
               (string-set! out o (integer->char (fxior (fxarithmetic-shift (fxand b0 #x0F) 12) (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 1)) #x3F) 6) (fxand (u8vector-ref u8 (fx+ i 2)) #x3F))))
               (lp (fx+ i 3) (fx+ o 1)))
              ((and (fx>= b0 #xF0) (fx<= b0 #xF4) (fx< (fx+ i 3) end) (%utf8-valid-b1-4? b0 (u8vector-ref u8 (fx+ i 1))) (%utf8-cont? (u8vector-ref u8 (fx+ i 2))) (%utf8-cont? (u8vector-ref u8 (fx+ i 3))))
               (string-set! out o (integer->char (fxior (fxarithmetic-shift (fxand b0 #x07) 18) (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 1)) #x3F) 12) (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 2)) #x3F) 6) (fxand (u8vector-ref u8 (fx+ i 3)) #x3F))))
               (lp (fx+ i 4) (fx+ o 1)))
              (else (string-set! out o (integer->char #xFFFD)) (lp (fx+ i 1) (fx+ o 1))))))))))

(def (c-kont-tok-decode-piece tok id)
  (let* ((tmp (make-u8vector 64 0))
         (n   (c-kont-tok-decode-piece-into-u8 tok id tmp)))
    (cond
      ((fx<= n 0) "")
      ((fx<= n 64) (c-kont-utf8-decode-slice tmp 0 n))
      (else (let ((big (make-u8vector n 0))) (c-kont-tok-decode-piece-into-u8 tok id big) (c-kont-utf8-decode-slice big 0 n))))))
