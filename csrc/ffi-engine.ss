;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Inference Engine, Model/Format/Backend Registry, Stateless BPE
;;; Tokenizer, Speculative COW Tree/Wave, Lineage Pool, and Deterministic
;;; Multi-Mode Sampler FFI bindings.
;;; Conformance verifiers, benchmarks, and fixture emitters live in
;;; `:tao3k/kontinuum/csrc/ffi-verify`; both are re-exported transparently by
;;; `:tao3k/kontinuum/csrc/ffi`.

(import :tao3k/kontinuum/csrc/ffi-syntax
        :tao3k/kontinuum/csrc/ffi-model-props)

(export (import: :tao3k/kontinuum/csrc/ffi-model-props)
        c-kont-metal-available
        c-kont-engine-batch-submit-async
        c-kont-tok-encode-vector
        c-kont-tok-decode-piece
        c-kont-tok-decode-piece-u8
        c-kont-tok-decode-piece-into-u8
        c-kont-utf8-complete-prefix-len
        c-kont-utf8-decode-slice)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-engine#"
  (headers "kont_abi.h" "kont_abi_spec_frontier.h" "kont_linear_backend.h" "kont_model_spec.h" "kont_dfa.h" "kont_sampler.h" "kont_hotpath_kernels.h" "kont_lazy_expert_overclock.h" "<string.h>")
  (ptr-types kont_arena_t kont_seq_t kont_model_t kont_decode_ctx_t
             kont_bitset_t kont_dfa_t kont_batch_ctx_t kont_engine_t
             kont_tokenizer_t kont_spec_wave_t kont_lineage_pool_t
             kont_lazy_overclock_t)
  (types (kont_exec_ticket (struct "kont_exec_ticket")))
  (decls
    "static int32_t kont_model_set_hadamard_f32_shim(kont_model_t *m, uint32_t block_size, ___SCMOBJ signs_obj) {
      const float *sp = (signs_obj == ___FAL) ? NULL : ___CAST(const float *, ___BODY_AS(signs_obj, ___tF32VECTOR));
      return kont_model_set_hadamard(m, block_size, sp);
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
    "static int32_t kont_sample_logits_f32_shim(___SCMOBJ lg, uint32_t V, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { int32_t nlp = kont_m14_need_logprobs(tn), etn = kont_m14_effective_top_n(tn); double clp = 0.0; int32_t tc = 0; int32_t r = kont_sample_logits_f32(___CAST(const float*,___BODY_AS(lg,___tF32VECTOR)), V, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, etn, nlp?&clp:NULL, etn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, etn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, nlp?&tc:NULL); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }"
    "static int32_t kont_engine_sample_row_s32_shim(kont_engine_t *e, uint32_t bi, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, double t, double tp, int32_t tk, double rp, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) { int32_t nlp = kont_m14_need_logprobs(tn), etn = kont_m14_effective_top_n(tn); double clp = 0.0; int32_t tc = 0; int32_t r = kont_engine_sample_batch_row(e, bi, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, t, tp, tk, rp, sd, st, etn, nlp?&clp:NULL, etn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, etn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, nlp?&tc:NULL); double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r; }"
    "static int32_t kont_engine_sample_row_ex_s32_shim(kont_engine_t *e, uint32_t bi, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, ___SCMOBJ fp_f64, int32_t tk, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64, uint32_t blen, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) {
      const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
      int32_t nlp = kont_m14_need_logprobs(tn), etn = kont_m14_effective_top_n(tn);
      kont_sampler_cfg_t cfg;
      memset(&cfg, 0, sizeof(cfg));
      cfg.temperature = fp[0]; cfg.top_p = fp[1]; cfg.min_p = fp[2];
      cfg.repetition_penalty = fp[3]; cfg.presence_penalty = fp[4]; cfg.frequency_penalty = fp[5];
      cfg.top_k = tk; cfg.seed = sd; cfg.step = st; cfg.top_n = etn;
      cfg.bias_ids = (blen > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
      cfg.bias_vals = (blen > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
      cfg.bias_len = blen;
      double clp = 0.0; int32_t tc = 0;
      int32_t r = kont_engine_sample_batch_row_ex(e, bi, m, hl?___CAST(const int32_t*,___BODY_AS(h,___tS32VECTOR)):NULL, hl, &cfg, nlp?&clp:NULL, etn>0?___CAST(int32_t*,___BODY_AS(ti,___tS32VECTOR)):NULL, etn>0?___CAST(double*,___BODY_AS(tl,___tF64VECTOR)):NULL, nlp?&tc:NULL);
      double *out = ___CAST(double*,___BODY_AS(mf,___tF64VECTOR)); out[0]=clp; out[1]=(double)tc; return r;
    }"
    "static int32_t kont_tok_encode_s32vec_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)), cap);
    }"
    "static int32_t kont_tok_encode_slice_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)) + out_off, cap);
    }"
    "static int32_t kont_prefix_block_hashes_s32_slice_shim(___SCMOBJ tok_v, uint32_t tok_off, uint32_t n_toks, uint32_t tpb, uint64_t salt, ___SCMOBJ out_v, uint32_t out_off) {
      return kont_prefix_block_hashes_s32(___CAST(const int32_t *, ___BODY_AS(tok_v, ___tS32VECTOR)) + tok_off, n_toks, tpb, salt, ___CAST(uint64_t *, ___BODY_AS(out_v, ___tU64VECTOR)) + out_off);
    }"
    "static int32_t kont_spec_propose_s32_shim(___SCMOBJ hist_s32, uint32_t hist_len, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32) {
      return kont_spec_propose_ngram(___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)), hist_len, max_w, min_n, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)));
    }"
    "static int32_t kont_spec_propose_tree_s32_shim(___SCMOBJ hist_s32, uint32_t hist_len, uint32_t max_w, uint32_t min_n, uint32_t max_b, ___SCMOBJ out_toks_s32, ___SCMOBJ out_lens_u32) {
      return kont_spec_propose_tree_branches(___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)), hist_len, max_w, min_n, max_b, ___CAST(int32_t *, ___BODY_AS(out_toks_s32, ___tS32VECTOR)), ___CAST(uint32_t *, ___BODY_AS(out_lens_u32, ___tU32VECTOR)));
    }"
    "static int32_t kont_engine_spec_verify_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ drafts_s32, uint32_t draft_len, int32_t det, ___SCMOBJ out_s32) {
      return kont_engine_spec_verify_step(eng, bc, seq, cur_pos, cur_tok, ___CAST(const int32_t *, ___BODY_AS(drafts_s32, ___tS32VECTOR)), draft_len, NULL, det, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)));
    }"
    "static int32_t kont_engine_spec_tree_verify_masked_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32, uint32_t nb, uint32_t stride, kont_bitset_t *mask, int32_t det, int32_t collect_h, ___SCMOBJ out_s32, ___SCMOBJ win_s32, ___SCMOBJ out_h_u64) {
      return kont_engine_spec_tree_verify_step(eng, bc, seq, cur_pos, cur_tok, ___CAST(const int32_t *, ___BODY_AS(btoks_s32, ___tS32VECTOR)), ___CAST(const uint32_t *, ___BODY_AS(blens_u32, ___tU32VECTOR)), nb, stride, mask, det, collect_h, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), ___CAST(int32_t *, ___BODY_AS(win_s32, ___tS32VECTOR)), ___CAST(uint64_t *, ___BODY_AS(out_h_u64, ___tU64VECTOR)));
    }"
    "static int32_t kont_engine_spec_tree_verify_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32, uint32_t nb, uint32_t stride, int32_t det, int32_t collect_h, ___SCMOBJ out_s32, ___SCMOBJ win_s32, ___SCMOBJ out_h_u64) {
      return kont_engine_spec_tree_verify_masked_s32_shim(eng, bc, seq, cur_pos, cur_tok, btoks_s32, blens_u32, nb, stride, NULL, det, collect_h, out_s32, win_s32, out_h_u64);
    }"
    "static int32_t kont_engine_spec_tree_parent_verify_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t cur_pos, ___SCMOBJ toks_s32, ___SCMOBJ parents_s32, uint32_t n_nodes, int32_t det, ___SCMOBJ out_acc_s32, ___SCMOBJ out_meta_s32) {
      int32_t win_n = -1; uint32_t lin_acc = 0u;
      int32_t r = kont_engine_spec_tree_parent_verify_step(eng, bc, seq, cur_pos, ___CAST(const int32_t *, ___BODY_AS(toks_s32, ___tS32VECTOR)), ___CAST(const int32_t *, ___BODY_AS(parents_s32, ___tS32VECTOR)), n_nodes, NULL, det, ___CAST(int32_t *, ___BODY_AS(out_acc_s32, ___tS32VECTOR)), &win_n, &lin_acc);
      int32_t *mp = ___CAST(int32_t *, ___BODY_AS(out_meta_s32, ___tS32VECTOR));
      mp[0] = win_n; mp[1] = (int32_t)lin_acc;
      return r;
    }"
    "static int32_t kont_spec_wave_push_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t dl) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)), dl, NULL); }"
    "static int32_t kont_spec_wave_push_masked_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t dl, kont_bitset_t *m) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)), dl, m); }"
    "static int32_t kont_spec_wave_exec_s32_shim(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc, int32_t det, int32_t ch, ___SCMOBJ t, ___SCMOBJ c, ___SCMOBJ h) { return kont_spec_wave_exec(w, eng, bc, det, ch, ___CAST(int32_t*,___BODY_AS(t,___tS32VECTOR)), ___CAST(uint32_t*,___BODY_AS(c,___tU32VECTOR)), ___CAST(uint64_t*,___BODY_AS(h,___tU64VECTOR))); }"
    "static int32_t kont_spec_wave_push_off_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR))+off, dl, NULL); }"
    "static int32_t kont_spec_wave_push_off_masked_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m) { return kont_spec_wave_push(w, seq, pos, tok, ___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR))+off, dl, m); }"
    "static int32_t kont_spec_wave_push_coexec_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m, kont_dfa_t *dfa, kont_tokenizer_t *tk, ___SCMOBJ cfg_s32, ___SCMOBJ fp_f64, uint64_t sd, ___SCMOBJ hist_s32) {
      const int32_t *cfg = ___CAST(const int32_t *, ___BODY_AS(cfg_s32, ___tS32VECTOR));
      const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
      kont_spec_coexec_t cx; memset(&cx, 0, sizeof(cx));
      cx.dfa = dfa; cx.tok = tk; cx.dfa_state = cfg[0]; cx.eos_id = cfg[1]; cx.use_host_sampler = cfg[2];
      cx.top_k = cfg[3]; cx.base_step = (uint32_t)cfg[4]; cx.want_logprobs = cfg[5]; cx.top_n = cfg[6]; cx.hist_len = (uint32_t)cfg[7];
      cx.temperature = fp[0]; cx.top_p = fp[1]; cx.repetition_penalty = fp[2]; cx.seed = sd;
      cx.hist_ids = (cx.hist_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)) : NULL;
      return kont_spec_wave_push_coexec(w, seq, pos, tok, dl > 0u ? (___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)) + off) : NULL, dl, m, &cx);
    }"
    "static int32_t kont_spec_wave_push_coexec_ex_s32_shim(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t pos, int32_t tok, ___SCMOBJ d, uint32_t off, uint32_t dl, kont_bitset_t *m, kont_dfa_t *dfa, kont_tokenizer_t *tk, ___SCMOBJ cfg_s32, ___SCMOBJ fp_f64, uint64_t sd, ___SCMOBJ hist_s32, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64) {
      const int32_t *cfg = ___CAST(const int32_t *, ___BODY_AS(cfg_s32, ___tS32VECTOR));
      const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
      kont_spec_coexec_t cx; memset(&cx, 0, sizeof(cx));
      cx.dfa = dfa; cx.tok = tk; cx.dfa_state = cfg[0]; cx.eos_id = cfg[1]; cx.use_host_sampler = cfg[2];
      cx.top_k = cfg[3]; cx.base_step = (uint32_t)cfg[4]; cx.want_logprobs = cfg[5]; cx.top_n = cfg[6];
      cx.hist_len = (uint32_t)cfg[7]; cx.bias_len = (uint32_t)cfg[8];
      cx.temperature = fp[0]; cx.top_p = fp[1]; cx.min_p = fp[2];
      cx.repetition_penalty = fp[3]; cx.presence_penalty = fp[4]; cx.frequency_penalty = fp[5]; cx.seed = sd;
      cx.hist_ids = (cx.hist_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)) : NULL;
      cx.bias_ids = (cx.bias_len > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
      cx.bias_vals = (cx.bias_len > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
      return kont_spec_wave_push_coexec(w, seq, pos, tok, dl > 0u ? (___CAST(const int32_t*,___BODY_AS(d,___tS32VECTOR)) + off) : NULL, dl, m, &cx);
    }"
    "static int32_t kont_spec_wave_exec_ex_s32_shim(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc, int32_t det, int32_t ch, ___SCMOBJ t, ___SCMOBJ c, ___SCMOBJ ew, ___SCMOBJ h, ___SCMOBJ clp, ___SCMOBJ tcnt, ___SCMOBJ tids, ___SCMOBJ tlps) {
      return kont_spec_wave_exec_ex(w, eng, bc, det, ch, ___CAST(int32_t*,___BODY_AS(t,___tS32VECTOR)), ___CAST(uint32_t*,___BODY_AS(c,___tU32VECTOR)), ___CAST(uint32_t*,___BODY_AS(ew,___tU32VECTOR)), ___CAST(uint64_t*,___BODY_AS(h,___tU64VECTOR)), ___CAST(double*,___BODY_AS(clp,___tF64VECTOR)), ___CAST(int32_t*,___BODY_AS(tcnt,___tS32VECTOR)), ___CAST(int32_t*,___BODY_AS(tids,___tS32VECTOR)), ___CAST(double*,___BODY_AS(tlps,___tF64VECTOR)));
    }"
    "static int32_t kont_lineage_pool_propose_ex_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32, uint32_t out_off, ___SCMOBJ meta_s32) {
      uint32_t mlen = 0u; int32_t fp = 0;
      int32_t dl = kont_lineage_pool_propose_ex(p, key, ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)), hlen, max_w, min_n, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)) + out_off, &mlen, &fp);
      int32_t *mp = ___CAST(int32_t *, ___BODY_AS(meta_s32, ___tS32VECTOR));
      mp[0] = (int32_t)mlen; mp[1] = fp; return dl;
    }"
    "static int32_t kont_lineage_pool_append_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ toks_s32, uint32_t n_toks, int32_t sep) {
      return kont_lineage_pool_append(p, key, ___CAST(const int32_t *, ___BODY_AS(toks_s32, ___tS32VECTOR)), n_toks, sep);
    }"
    "static int32_t kont_lineage_pool_propose_ngram_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, ___SCMOBJ out_s32) {
      return kont_lineage_pool_propose_ngram(p, key, ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)), hlen, max_w, min_n, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), NULL);
    }"
    "static int32_t kont_lineage_pool_propose_tree_s32_shim(kont_lineage_pool_t *p, uint64_t key, ___SCMOBJ hist_s32, uint32_t hlen, uint32_t max_w, uint32_t min_n, uint32_t max_b, ___SCMOBJ btoks_s32, ___SCMOBJ blens_u32) {
      return kont_lineage_pool_propose_tree(p, key, ___CAST(const int32_t *, ___BODY_AS(hist_s32, ___tS32VECTOR)), hlen, max_w, min_n, max_b, ___CAST(int32_t *, ___BODY_AS(btoks_s32, ___tS32VECTOR)), ___CAST(uint32_t *, ___BODY_AS(blens_u32, ___tU32VECTOR)), NULL);
    }"
    "static int32_t kont_lazy_load_expert_virtual_shim(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
      return kont_lazy_load_expert(ctx, layer, expert, -1, NULL, 0ULL);
    }"
    "static int32_t kont_lazy_complete_drain_qsbr_virtual_shim(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert, uint64_t cpu_ep, uint64_t gpu_ep, uint64_t min_pk, int32_t to_warm) {
      return kont_lazy_complete_drain_qsbr(ctx, layer, expert, cpu_ep, gpu_ep, min_pk, to_warm, NULL, 0ULL);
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
    }")
  (internal
    (c-kont-engine-batch-submit-raw (kont_engine_t* kont_batch_ctx_t* int32 int32) kont_exec_ticket "kont_engine_submit_ticket"))
  (fns
    ;; Dtype, Format, Backend & 6-Tuple Kernel Registry
    (c-kont-dtype-name             (int32) nonnull-char-string "___return((char *)kont_dtype_name((kont_dtype_t)___arg1));")
    (c-kont-dtype-parse            (nonnull-char-string) int32 "kont_dtype_parse")
    (c-kont-dtype-is-quantized     (int32) int32 "kont_dtype_is_quantized")
    (c-kont-dtype-supports-0ulp    (int32) int32 "kont_dtype_supports_0ulp")
    (c-kont-format-probe           (nonnull-char-string) int32 "kont_format_probe")
    (c-kont-format-parse           (nonnull-char-string) int32 "kont_format_parse")
    (c-kont-format-name            (int32) nonnull-char-string "___return((char *)kont_format_name((kont_format_kind_t)___arg1));")
    (c-kont-backend-parse          (nonnull-char-string) int32 "kont_backend_parse")
    (c-kont-backend-name-of        (int32) nonnull-char-string "___return((char *)kont_backend_name_of((kont_backend_id_t)___arg1));")
    (c-kont-backend-available      (nonnull-char-string) int32 "kont_backend_available")
    (c-kont-backend-device-name    (nonnull-char-string) nonnull-char-string "___return((char *)kont_backend_device_name(___arg1));")
    (c-kont-backend-has-unified-memory (nonnull-char-string) int32 "kont_backend_has_unified_memory")
    (c-kont-backend-working-set-mb (nonnull-char-string) unsigned-int32 "kont_backend_working_set_mb")
    (c-kont-registry-kernel-count  (int32) unsigned-int32 "kont_registry_kernel_count")
    (c-kont-registry-lookup-name   (int32 int32 int32 int32 int32 int32 unsigned-int32) nonnull-char-string "___return((char *)kont_registry_lookup_name(___arg1, ___arg2, ___arg3, ___arg4, ___arg5, ___arg6, ___arg7));")
    ;; Universal Model & Batch Staging
    (c-kont-model-create           (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create")
    (c-kont-model-load             (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32) kont_model_t* "kont_model_load")
    (c-kont-model-destroy          (kont_model_t*) void "kont_model_destroy")
    (c-kont-kv-slot-bytes          (unsigned-int32 unsigned-int32) unsigned-int32 "kont_kv_slot_bytes")
    (c-kont-mla-slot-bytes         (unsigned-int32 unsigned-int32) unsigned-int32 "kont_mla_slot_bytes")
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
    (c-kont-model-prefix-align-pos           (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int32 "kont_model_prefix_align_pos")
    (c-kont-model-prefix-keep-blocks         (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_prefix_keep_blocks")
    (c-kont-model-prefix-publish-tokens      (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_prefix_publish_tokens")
    (c-kont-model-arch-name        (kont_model_t*) nonnull-char-string "___return((char *)kont_model_arch_name(___arg1));")
    (c-kont-model-name             (kont_model_t*) nonnull-char-string "___return((char *)kont_model_name(___arg1));")
    (c-kont-model-save-safetensors (kont_model_t* nonnull-char-string) int32 "kont_model_save_safetensors")
    (c-kont-model-load-safetensors (nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) kont_model_t* "kont_model_load_safetensors")
    (c-kont-model-save-gguf        (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_gguf")
    (c-kont-model-save-safetensors-dir (kont_model_t* nonnull-char-string int32) int32 "kont_model_save_safetensors_dir")
    (c-kont-model-save-safetensors-fp8-block-dir (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_model_save_safetensors_fp8_block_dir")
    (c-kont-model-create-hybrid-ssm (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) kont_model_t* "kont_model_create_hybrid_ssm")
    (c-kont-model-layer-kind       (kont_model_t* unsigned-int32) unsigned-int32 "kont_model_layer_kind")
    (c-kont-model-save-hybrid-ssm-safetensors-dir (kont_model_t* nonnull-char-string int32 int32 int32) int32 "kont_model_save_hybrid_ssm_safetensors_dir")
    (c-kont-model-save-hybrid-ssm-fp8-block-dir (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32 int32 int32) int32 "kont_model_save_hybrid_ssm_fp8_block_dir")
    (c-kont-model-save-mxfp4-safetensors-dir (kont_model_t* nonnull-char-string) int32 "kont_model_save_mxfp4_safetensors_dir")
    (c-kont-model-attach-synthetic-looped-adapter (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 float32 int32 unsigned-int64) int32 "kont_model_attach_synthetic_looped_adapter")
    (c-kont-model-load-looped-adapter (kont_model_t* nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 float32) int32 "kont_model_load_looped_adapter")
    (c-kont-model-set-loop-passes  (kont_model_t* unsigned-int32) int32 "kont_model_set_loop_passes")
    (c-kont-model-set-loop-cd      (kont_model_t* float32 unsigned-int32 unsigned-int32) int32 "kont_model_set_loop_cd")
    (c-kont-model-set-hadamard-f32 (kont_model_t* unsigned-int32 scheme-object) int32 "kont_model_set_hadamard_f32_shim")
    (c-kont-decode-ctx-create      (kont_model_t* unsigned-int32) kont_decode_ctx_t* "kont_decode_ctx_create")
    (c-kont-decode-ctx-destroy     (kont_decode_ctx_t*) void "kont_decode_ctx_destroy")
    (c-kont-model-decode-step      (kont_model_t* kont_decode_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int64) int32 "kont_model_decode_step")
    (c-kont-batch-ctx-create       (kont_model_t* unsigned-int32 unsigned-int32) kont_batch_ctx_t* "kont_batch_ctx_create")
    (c-kont-batch-ctx-destroy      (kont_batch_ctx_t*) void "kont_batch_ctx_destroy")
    (c-kont-batch-reset            (kont_batch_ctx_t*) void "kont_batch_reset")
    (c-kont-batch-ensure-spec-ssm-ring (kont_batch_ctx_t* kont_model_t* unsigned-int32) int32 "kont_batch_ensure_spec_ssm_ring")
    (c-kont-batch-advise-spec-ssm-ring-idle (kont_batch_ctx_t* kont_model_t* unsigned-int32) unsigned-int64 "kont_batch_advise_spec_ssm_ring_idle")
    (c-kont-batch-set-spec-ssm-capture (kont_batch_ctx_t* int32) void "kont_batch_set_spec_ssm_capture")
    (c-kont-hybrid-ssm-commit-spec-row (kont_model_t* kont_seq_t* unsigned-int32 kont_batch_ctx_t* unsigned-int32) int32 "kont_hybrid_ssm_commit_spec_row")
    (c-kont-hybrid-ssm-commit-ring-slot (kont_model_t* kont_seq_t* unsigned-int32 kont_batch_ctx_t* unsigned-int32 int32 unsigned-int32) int32 "kont_hybrid_ssm_commit_ring_slot")
    (c-kont-batch-push             (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 kont_bitset_t*) int32 "kont_batch_push")
    (c-kont-batch-push-unmasked    (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32) int32 "___return(kont_batch_push(___arg1, ___arg2, ___arg3, ___arg4, NULL));")
    (c-kont-batch-push-ex          (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 kont_bitset_t* int32) int32 "kont_batch_push_ex")
    (c-kont-batch-push-unmasked-ex (kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 int32) int32 "___return(kont_batch_push_ex(___arg1, ___arg2, ___arg3, ___arg4, NULL, ___arg5));")
    (c-kont-batch-exec             (kont_model_t* kont_batch_ctx_t* int32) int32 "kont_batch_exec")
    (c-kont-batch-result-token     (kont_batch_ctx_t* unsigned-int32) int32 "kont_batch_result_token")
    (c-kont-batch-size             (kont_batch_ctx_t*) unsigned-int32 "kont_batch_size")
    (c-kont-batch-last-layer-op-count (kont_batch_ctx_t*) unsigned-int32 "kont_batch_last_layer_op_count")
    (c-kont-batch-spec-op-dispatches  (kont_batch_ctx_t*) unsigned-int64 "kont_batch_spec_op_dispatches")
    (c-kont-batch-last-spec-topology-digest (kont_batch_ctx_t*) unsigned-int64 "kont_batch_last_spec_topology_digest")
    ;; Unified Backend-Agnostic Inference Engine
    (c-kont-engine-create          (nonnull-char-string kont_model_t* kont_arena_t* unsigned-int32 unsigned-int32) kont_engine_t* "kont_engine_create")
    (c-kont-engine-destroy         (kont_engine_t*) void "kont_engine_destroy")
    (c-kont-engine-backend-id      (kont_engine_t*) int32 "kont_engine_backend_id")
    (c-kont-engine-backend-name    (kont_engine_t*) nonnull-char-string "___return((char *)kont_engine_backend_name(___arg1));")
    (c-kont-engine-device-name     (kont_engine_t*) nonnull-char-string "___return((char *)kont_engine_device_name(___arg1));")
    (c-kont-engine-has-unified-memory (kont_engine_t*) int32 "kont_engine_has_unified_memory")
    (c-kont-engine-working-set-mb  (kont_engine_t*) unsigned-int32 "kont_engine_working_set_mb")
    (c-kont-engine-supports-async-pipeline (kont_engine_t*) int32 "kont_engine_supports_async_pipeline")
    (c-kont-engine-zero-copy-arena (kont_engine_t*) int32 "kont_engine_zero_copy_arena")
    (c-kont-engine-hotswap-plan    (kont_engine_t* int32 int32) int32 "kont_engine_hotswap_plan")
    (c-kont-engine-install-scheme-dag (kont_engine_t* int32 int32 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_engine_install_scheme_dag")
    (c-kont-engine-active-dag-digest (kont_engine_t*) unsigned-int64 "kont_engine_active_dag_digest")
    (c-kont-engine-active-dag-flags  (kont_engine_t*) unsigned-int32 "kont_engine_active_dag_flags")
    (c-kont-engine-active-dag-generation (kont_engine_t*) unsigned-int32 "kont_engine_active_dag_generation")
    (c-kont-dag-desc-compute-digest-fields (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_dag_desc_compute_digest_fields")
    (c-kont-engine-active-plan-id       (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_id")
    (c-kont-engine-active-plan-refcount (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_refcount")
    (c-kont-engine-ticket-backend  (kont_exec_ticket) int32 "___return(___arg1.backend_id);")
    (c-kont-engine-ticket-slot     (kont_exec_ticket) int32 "___return(___arg1.slot_id);")
    (c-kont-engine-ticket-queue    (kont_exec_ticket) unsigned-int64 "___return(___arg1.queue_instance);")
    (c-kont-engine-ticket-epoch    (kont_exec_ticket) unsigned-int64 "___return(___arg1.submit_epoch);")
    (c-kont-engine-ticket-plan     (kont_exec_ticket) unsigned-int64 "___return(___arg1.plan_id);")
    (c-kont-engine-batch-await     (kont_engine_t* kont_exec_ticket kont_batch_ctx_t*) int32 "kont_engine_await_ticket")
    (c-kont-engine-batch-exec      (kont_engine_t* kont_batch_ctx_t* int32 int32) int32 "kont_engine_batch_exec")
    (c-kont-engine-set-wake-fd     (kont_engine_t* int32) void "kont_engine_set_wake_fd")
    (c-kont-engine-ticket-status   (kont_engine_t* kont_exec_ticket) int32 "kont_engine_ticket_status")
    (c-kont-linear-resolve-det-flag (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_resolve_det_flag")
    (c-kont-linear-active-provider-name (nonnull-char-string nonnull-char-string unsigned-int32) nonnull-char-string "___return((char *)kont_linear_active_provider_name(___arg1, ___arg2, ___arg3));")
    (c-kont-linear-active-is-0ulp  (nonnull-char-string nonnull-char-string unsigned-int32) int32 "kont_linear_active_is_0ulp")
    (c-kont-linear-mps-register-external () int32 "kont_linear_mps_register_external")
    (c-kont-linear-mps-unregister-external () int32 "kont_linear_mps_unregister_external")
    (c-kont-linear-mps-dispatch-count () unsigned-int64 "kont_linear_mps_dispatch_count")
    (c-kont-linear-mps-fallback-count () unsigned-int64 "kont_linear_mps_fallback_count")
    (c-kont-linear-mps-reset-stats () void "kont_linear_mps_reset_stats")
    (c-kont-model-spec-attn-kind   (kont_model_t*) int32 "kont_model_spec_attn_kind")
    (c-kont-model-spec-ffn-kind    (kont_model_t*) int32 "kont_model_spec_ffn_kind")
    (c-kont-model-spec-layer-op-count (kont_model_t*) unsigned-int32 "kont_model_spec_layer_op_count")
    (c-kont-model-spec-model-digest (kont_model_t*) unsigned-int64 "kont_model_spec_model_digest")
    (c-kont-model-spec-model-summary (kont_model_t*) nonnull-char-string "___return((char *)kont_model_spec_model_summary(___arg1));")
    (c-kont-engine-inflight-slots  (kont_engine_t*) int32 "kont_engine_inflight_slots")
    (c-kont-engine-batch-logits-fnv64 (kont_engine_t* unsigned-int32) unsigned-int64 "kont_engine_batch_logits_fnv64")
    (c-kont-engine-batch-logits-equal (kont_engine_t* unsigned-int32 unsigned-int32) int32 "kont_engine_batch_logits_equal")
    (c-kont-engine-gpu-timeline-reset (kont_engine_t*) void "kont_engine_gpu_timeline_reset")
    (c-kont-engine-gpu-cmd-count   (kont_engine_t*) unsigned-int64 "kont_engine_gpu_cmd_count")
    (c-kont-engine-gpu-active-ms-total (kont_engine_t*) double "kont_engine_gpu_active_ms_total")
    (c-kont-engine-gpu-union-active-ms-total (kont_engine_t*) double "kont_engine_gpu_union_active_ms_total")
    (c-kont-engine-gpu-overlap-ms-total (kont_engine_t*) double "kont_engine_gpu_overlap_ms_total")
    (c-kont-engine-gpu-window-ms-total (kont_engine_t*) double "kont_engine_gpu_window_ms_total")
    (c-kont-engine-gpu-gap-ms-total (kont_engine_t*) double "kont_engine_gpu_gap_ms_total")
    (c-kont-engine-gpu-host-wait-ms-total (kont_engine_t*) double "kont_engine_gpu_host_wait_ms_total")
    (c-kont-engine-gpu-last-active-ms (kont_engine_t*) double "kont_engine_gpu_last_active_ms")
    (c-kont-engine-gpu-last-gap-ms (kont_engine_t*) double "kont_engine_gpu_last_gap_ms")
    (c-kont-engine-lineage-gqa-batches (kont_engine_t*) unsigned-int64 "kont_engine_lineage_gqa_batches")
    (c-kont-engine-lineage-slabs-saved (kont_engine_t*) unsigned-int64 "kont_engine_lineage_slabs_saved")
    (c-kont-engine-lineage-kv-bytes-saved (kont_engine_t*) unsigned-int64 "kont_engine_lineage_kv_bytes_saved")
    ;; Lock-Free Stateless Tokenizer & Sliced Prefix Hashing
    (c-kont-tok-load               (nonnull-char-string) kont_tokenizer_t* "kont_tok_load")
    (c-kont-tok-create-synthetic-bpe () kont_tokenizer_t* "kont_tok_create_synthetic_bpe")
    (c-kont-tok-destroy            (kont_tokenizer_t*) void "kont_tok_destroy")
    (c-kont-tok-vocab-size         (kont_tokenizer_t*) unsigned-int32 "kont_tok_vocab_size")
    (c-kont-tok-eos-id             (kont_tokenizer_t*) int32 "kont_tok_eos_id")
    (c-kont-tok-encode-into-s32    (kont_tokenizer_t* UTF-8-string scheme-object int32) int32 "kont_tok_encode_s32vec_shim")
    (c-kont-tok-encode-into-slice  (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_slice_shim")
    (c-kont-tok-decode-piece-into-u8 (kont_tokenizer_t* int32 scheme-object) int32 "kont_tok_decode_piece_u8_shim")
    (c-kont-prefix-block-hashes-s32-slice (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "kont_prefix_block_hashes_s32_slice_shim")
    (c-kont-tok-filter-bitset-ban-substr (kont_tokenizer_t* kont_bitset_t* UTF-8-string) unsigned-int32 "kont_tok_filter_bitset_ban_substr")
    (c-kont-tok-filter-bitset-allow-ascii-sql (kont_tokenizer_t* kont_bitset_t*) unsigned-int32 "kont_tok_filter_bitset_allow_ascii_sql")
    ;; Speculative COW Tree/Wave, Lineage Pool & Deterministic Multi-Mode Sampler
    (c-kont-spec-propose-ngram-s32 (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_spec_propose_s32_shim")
    (c-kont-spec-propose-tree-s32  (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_spec_propose_tree_s32_shim")
    (c-kont-engine-spec-verify-s32 (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 int32 scheme-object) int32 "kont_engine_spec_verify_s32_shim")
    (c-kont-engine-spec-tree-verify-s32 (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object scheme-object unsigned-int32 unsigned-int32 int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_spec_tree_verify_s32_shim")
    (c-kont-engine-spec-tree-verify-masked-s32 (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 scheme-object scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_spec_tree_verify_masked_s32_shim")
    (c-kont-engine-spec-tree-parent-verify-s32 (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 scheme-object scheme-object unsigned-int32 int32 scheme-object scheme-object) int32 "kont_engine_spec_tree_parent_verify_s32_shim")
    (c-kont-spec-wave-create       (unsigned-int32 unsigned-int32) kont_spec_wave_t* "kont_spec_wave_create")
    (c-kont-spec-wave-destroy      (kont_spec_wave_t*) void "kont_spec_wave_destroy")
    (c-kont-spec-wave-reset        (kont_spec_wave_t*) void "kont_spec_wave_reset")
    (c-kont-spec-wave-push-s32     (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32) int32 "kont_spec_wave_push_s32_shim")
    (c-kont-spec-wave-push-masked-s32 (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 kont_bitset_t*) int32 "kont_spec_wave_push_masked_s32_shim")
    (c-kont-spec-wave-push-off-s32 (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32) int32 "kont_spec_wave_push_off_s32_shim")
    (c-kont-spec-wave-push-off-masked-s32 (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t*) int32 "kont_spec_wave_push_off_masked_s32_shim")
    (c-kont-spec-wave-push-coexec-s32 (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* kont_dfa_t* kont_tokenizer_t* scheme-object scheme-object unsigned-int64 scheme-object) int32 "kont_spec_wave_push_coexec_s32_shim")
    (c-kont-spec-wave-push-coexec-ex-s32 (kont_spec_wave_t* kont_seq_t* unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32 kont_bitset_t* kont_dfa_t* kont_tokenizer_t* scheme-object scheme-object unsigned-int64 scheme-object scheme-object scheme-object) int32 "kont_spec_wave_push_coexec_ex_s32_shim")
    (c-kont-spec-wave-exec-s32     (kont_spec_wave_t* kont_engine_t* kont_batch_ctx_t* int32 int32 scheme-object scheme-object scheme-object) int32 "kont_spec_wave_exec_s32_shim")
    (c-kont-spec-wave-exec-ex-s32  (kont_spec_wave_t* kont_engine_t* kont_batch_ctx_t* int32 int32 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object) int32 "kont_spec_wave_exec_ex_s32_shim")
    (c-kont-lineage-pool-create    (unsigned-int32 unsigned-int32) kont_lineage_pool_t* "kont_lineage_pool_create")
    (c-kont-lineage-pool-destroy   (kont_lineage_pool_t*) void "kont_lineage_pool_destroy")
    (c-kont-lineage-pool-clear-all (kont_lineage_pool_t*) void "kont_lineage_pool_clear_all")
    (c-kont-lineage-pool-evict     (kont_lineage_pool_t* unsigned-int64) void "kont_lineage_pool_evict")
    (c-kont-lineage-pool-append-s32 (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 int32) int32 "kont_lineage_pool_append_s32_shim")
    (c-kont-lineage-pool-propose-ex-s32 (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 scheme-object) int32 "kont_lineage_pool_propose_ex_s32_shim")
    (c-kont-lineage-pool-propose-ngram-s32 (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_lineage_pool_propose_ngram_s32_shim")
    (c-kont-lineage-pool-propose-tree-s32 (kont_lineage_pool_t* unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_lineage_pool_propose_tree_s32_shim")
    (c-kont-lineage-pool-hits      (kont_lineage_pool_t*) unsigned-int64 "kont_lineage_pool_hits")
    (c-kont-lineage-pool-appends   (kont_lineage_pool_t*) unsigned-int64 "kont_lineage_pool_appends")
    (c-kont-lineage-pool-active-lineages (kont_lineage_pool_t*) unsigned-int32 "kont_lineage_pool_active_lineages")
    (c-kont-sampler-uniform        (unsigned-int64 unsigned-int32) double "kont_sampler_uniform")
    (c-kont-sampler-choice-seed    (unsigned-int64 unsigned-int32) unsigned-int64 "kont_sampler_choice_seed")
    (c-kont-sample-logits-f32      (scheme-object unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_sample_logits_f32_shim")
    (c-kont-engine-sample-row-s32  (kont_engine_t* unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 double double int32 double unsigned-int64 unsigned-int32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_s32_shim")
    (c-kont-engine-sample-row-ex-s32 (kont_engine_t* unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 scheme-object int32 unsigned-int64 unsigned-int32 int32 scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_engine_sample_row_ex_s32_shim")
    ;; ADR-0074: 5 GiB Floor, Headroom Overclocking & C4-Linearized 6-State Lazy Expert Loader
    (c-kont-lazy-overclock-create   (unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) kont_lazy_overclock_t* "kont_lazy_overclock_create")
    (c-kont-lazy-overclock-destroy  (kont_lazy_overclock_t*) void "kont_lazy_overclock_destroy")
    (c-kont-lazy-advance-epoch      (kont_lazy_overclock_t*) unsigned-int64 "kont_lazy_advance_epoch")
    (c-kont-lazy-set-c4-rank        (kont_lazy_overclock_t* unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_lazy_set_c4_rank")
    (c-kont-lazy-alloc-overclock    (kont_lazy_overclock_t* unsigned-int32 unsigned-int64) int32 "kont_lazy_alloc_overclock")
    (c-kont-lazy-shed-overclock     (kont_lazy_overclock_t* unsigned-int64) unsigned-int64 "kont_lazy_shed_overclock")
    (c-kont-lazy-load-expert        (kont_lazy_overclock_t* unsigned-int32 unsigned-int32) int32 "kont_lazy_load_expert_virtual_shim")
    (c-kont-lazy-pin-expert         (kont_lazy_overclock_t* unsigned-int32 unsigned-int32) int32 "kont_lazy_pin_expert")
    (c-kont-lazy-unpin-expert       (kont_lazy_overclock_t* unsigned-int32 unsigned-int32) int32 "kont_lazy_unpin_expert")
    (c-kont-lazy-begin-drain-c4-packed (kont_lazy_overclock_t* int32) int64 "kont_lazy_begin_drain_c4_packed")
    (c-kont-lazy-complete-drain-qsbr (kont_lazy_overclock_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 int32) int32 "kont_lazy_complete_drain_qsbr_virtual_shim")
    (c-kont-lazy-slot-word          (kont_lazy_overclock_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_lazy_slot_word")
    (c-kont-lazy-overclock-stat-field (kont_lazy_overclock_t* unsigned-int32) unsigned-int64 "kont_lazy_overclock_stat_field")
    ;; Phase 16: Live model emergent physical floor & real mmap (`F_RDADVISE` / `MADV_DONTNEED`) C4 Lazy Loader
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
    ;; Phase 19: Tier-1 Overclock Hot-Expert Contiguous Pool & Zipfian Routing Telemetry
    (c-kont-model-lazy-slot-hits         (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_slot_hits")
    (c-kont-model-lazy-slot-in-hot-pool  (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int32 "kont_model_lazy_slot_in_hot_pool")
    (c-kont-model-lazy-sync-hot-pool     (kont_model_t*) int32 "kont_model_lazy_sync_hot_pool")
    (c-kont-model-lazy-hot-pool-verify-0ulp (kont_model_t*) int32 "kont_model_lazy_hot_pool_verify_0ulp")
    ;; Phase 20: Host-Coexistence Safe Overclock Headroom Calculator
    (c-kont-lazy-host-safe-headroom      (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32) unsigned-int64 "kont_lazy_host_safe_headroom")
    ;; Phase 21: Cluster Host-Yield Offload Gate & Federated Safe Overclock Pool
    (c-kont-lazy-cluster-peer-can-accept-offload (unsigned-int64 unsigned-int32 unsigned-int64) int32 "kont_lazy_cluster_peer_can_accept_offload")
    (c-kont-lazy-cluster-total-safe-headroom     (unsigned-int64 unsigned-int64) unsigned-int64 "kont_lazy_cluster_total_safe_headroom")
    ;; Phase 22: Heartbeat Freshness, Zero-Copy Contiguous Slab Transfer & 0-ULP Import
    (c-kont-lazy-cluster-peer-heartbeat-fresh        (unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_lazy_cluster_peer_heartbeat_fresh")
    (c-kont-lazy-cluster-effective-peer-safe-headroom (unsigned-int64 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64) unsigned-int64 "kont_lazy_cluster_effective_peer_safe_headroom")
    (c-kont-lazy-cluster-slab-transfer-admissible    (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_lazy_cluster_slab_transfer_admissible")
    (c-kont-model-lazy-expert-slab-bytes             (kont_model_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_model_lazy_expert_slab_bytes")
    (c-kont-model-lazy-export-expert-to-addr         (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_model_lazy_export_expert_to_addr_u64_shim")
    (c-kont-model-lazy-import-expert-from-addr       (kont_model_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_model_lazy_import_expert_from_addr")
    ;; Phase 23: Cross-Host Raw-Slab u8 Export/Import & Apple Metal NoCopy Tier-1 Verification
    (c-kont-model-lazy-export-expert-slab-u8         (kont_model_t* unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_model_lazy_export_expert_slab_u8_shim")
    (c-kont-model-lazy-import-expert-slab-u8         (kont_model_t* unsigned-int32 unsigned-int32 scheme-object unsigned-int64 unsigned-int64) int32 "kont_model_lazy_import_expert_slab_u8_shim")
    (c-kont-model-lazy-hot-slab-metal-nocopy-ok      (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_lazy_hot_slab_metal_nocopy_ok")
    ;; Phase 24: Transport-Adaptive 3-Tier Carrier Selector & Live Self-Evolution Cooldown Tuning
    (c-kont-lazy-cluster-select-transport            (unsigned-int32 unsigned-int64 unsigned-int32 unsigned-int64 unsigned-int64) unsigned-int32 "kont_lazy_cluster_select_transport")
    (c-kont-lazy-set-cooldown-epochs                 (kont_lazy_overclock_t* unsigned-int64) unsigned-int64 "kont_lazy_set_cooldown_epochs")
    (c-kont-lazy-get-cooldown-epochs                 (kont_lazy_overclock_t*) unsigned-int64 "kont_lazy_get_cooldown_epochs")
    (c-kont-model-lazy-set-cooldown-epochs           (kont_model_t* unsigned-int64) unsigned-int64 "kont_model_lazy_set_cooldown_epochs")
    (c-kont-model-lazy-get-cooldown-epochs           (kont_model_t*) unsigned-int64 "kont_model_lazy_get_cooldown_epochs")
    ;; Unified Native Loader + Expert VM + Hot/Cold Reload KEXB1 Sidecar Fusion (`REQ-EMMU-19..20`)
    (c-kont-model-lazy-materialize-bundle            (kont_model_t* char-string) int32 "kont_model_lazy_materialize_bundle")
    (c-kont-model-lazy-attach-bundle                 (kont_model_t* char-string unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_model_lazy_attach_bundle")
    (c-kont-model-lazy-prefetch-sketch-lookahead     (kont_model_t* unsigned-int32 unsigned-int64 unsigned-int32) unsigned-int32 "kont_model_lazy_prefetch_sketch_lookahead")
    (c-kont-model-lazy-drain-async-prefetch          (kont_model_t*) int32 "kont_model_lazy_drain_async_prefetch")))

(def (c-kont-metal-available)
  (c-kont-backend-available "metal"))

;; On success Gambit owns a by-value ticket independent of the reusable backend slot.
(def (c-kont-engine-batch-submit-async engine batch deterministic logits)
  (let ((ticket (c-kont-engine-batch-submit-raw engine batch deterministic logits)))
    (and (>= (c-kont-engine-ticket-slot ticket) 0) ticket)))

;; Lock-free, thread-safe stateless BPE encode into a fresh Scheme vector (single C call).
(def (c-kont-tok-encode-vector tok text)
  (let* ((cap (max 256 (+ (* 4 (string-length text)) 32)))
         (buf (make-s32vector cap 0))
         (n (c-kont-tok-encode-into-s32 tok text buf cap))
         (out (make-vector n 0)))
    (let loop ((i 0))
      (when (fx< i n)
        (vector-set! out i (s32vector-ref buf i))
        (loop (fx+ i 1))))
    out))

;; Byte-exact raw UTF-8 piece retrieval (preserves incomplete multi-byte BPE pieces for CJK/emoji).
(def (c-kont-tok-decode-piece-u8 tok id)
  (let* ((tmp (make-u8vector 64 0))
         (n   (c-kont-tok-decode-piece-into-u8 tok id tmp)))
    (cond
      ((fx<= n 0) (make-u8vector 0 0))
      ((fx<= n 64)
       (let ((out (make-u8vector n 0)))
         (subu8vector-move! tmp 0 n out 0)
         out))
      (else
       (let ((out (make-u8vector n 0)))
         (c-kont-tok-decode-piece-into-u8 tok id out)
         out)))))

(def (%utf8-cont? b)
  (fx= (fxand b #xC0) #x80))

(def (%utf8-valid-b1-3? b0 b1)
  (and (%utf8-cont? b1)
       (or (not (fx= b0 #xE0)) (fx>= b1 #xA0))
       (or (not (fx= b0 #xED)) (fx<= b1 #x9F))))

(def (%utf8-valid-b1-4? b0 b1)
  (and (%utf8-cont? b1)
       (or (not (fx= b0 #xF0)) (fx>= b1 #x90))
       (or (not (fx= b0 #xF4)) (fx<= b1 #x8F))))

;; Longest prefix [0..cut) without a trailing incomplete 2/3/4-byte UTF-8 sequence (len - cut <= 3).
;; Invalid stray bytes advance by 1 so streaming never stalls and emits U+FFFD cleanly.
(def (c-kont-utf8-complete-prefix-len u8 len)
  (let lp ((i 0))
    (if (fx>= i len)
      len
      (let ((b0 (u8vector-ref u8 i)))
        (cond
          ((fx< b0 #x80) (lp (fx+ i 1)))
          ((and (fx>= b0 #xC2) (fx<= b0 #xDF))
           (if (fx>= (fx+ i 1) len)
             i
             (lp (fx+ i (if (%utf8-cont? (u8vector-ref u8 (fx+ i 1))) 2 1)))))
          ((and (fx>= b0 #xE0) (fx<= b0 #xEF))
           (cond
             ((fx>= (fx+ i 1) len) i)
             ((not (%utf8-valid-b1-3? b0 (u8vector-ref u8 (fx+ i 1)))) (lp (fx+ i 1)))
             ((fx>= (fx+ i 2) len) i)
             ((%utf8-cont? (u8vector-ref u8 (fx+ i 2))) (lp (fx+ i 3)))
             (else (lp (fx+ i 1)))))
          ((and (fx>= b0 #xF0) (fx<= b0 #xF4))
           (cond
             ((fx>= (fx+ i 1) len) i)
             ((not (%utf8-valid-b1-4? b0 (u8vector-ref u8 (fx+ i 1)))) (lp (fx+ i 1)))
             ((fx>= (fx+ i 2) len) i)
             ((not (%utf8-cont? (u8vector-ref u8 (fx+ i 2)))) (lp (fx+ i 1)))
             ((fx>= (fx+ i 3) len) i)
             ((%utf8-cont? (u8vector-ref u8 (fx+ i 3))) (lp (fx+ i 4)))
             (else (lp (fx+ i 1)))))
          (else (lp (fx+ i 1))))))))

;; RFC-3629 UTF-8 decoder replacing invalid/truncated byte sequences with U+FFFD (never throws).
(def (c-kont-utf8-decode-slice u8 start end)
  (if (fx>= start end)
    ""
    (let ((out (make-string (fx- end start))))
      (let lp ((i start) (o 0))
        (if (fx>= i end)
          (if (fx= o (string-length out)) out (substring out 0 o))
          (let ((b0 (u8vector-ref u8 i)))
            (cond
              ((fx< b0 #x80)
               (string-set! out o (integer->char b0))
               (lp (fx+ i 1) (fx+ o 1)))
              ((and (fx>= b0 #xC2) (fx<= b0 #xDF) (fx< (fx+ i 1) end)
                    (%utf8-cont? (u8vector-ref u8 (fx+ i 1))))
               (let ((cp (fxior (fxarithmetic-shift (fxand b0 #x1F) 6)
                                (fxand (u8vector-ref u8 (fx+ i 1)) #x3F))))
                 (string-set! out o (integer->char cp))
                 (lp (fx+ i 2) (fx+ o 1))))
              ((and (fx>= b0 #xE0) (fx<= b0 #xEF) (fx< (fx+ i 2) end)
                    (%utf8-valid-b1-3? b0 (u8vector-ref u8 (fx+ i 1)))
                    (%utf8-cont? (u8vector-ref u8 (fx+ i 2))))
               (let ((cp (fxior (fxarithmetic-shift (fxand b0 #x0F) 12)
                                (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 1)) #x3F) 6)
                                (fxand (u8vector-ref u8 (fx+ i 2)) #x3F))))
                 (string-set! out o (integer->char cp))
                 (lp (fx+ i 3) (fx+ o 1))))
              ((and (fx>= b0 #xF0) (fx<= b0 #xF4) (fx< (fx+ i 3) end)
                    (%utf8-valid-b1-4? b0 (u8vector-ref u8 (fx+ i 1)))
                    (%utf8-cont? (u8vector-ref u8 (fx+ i 2)))
                    (%utf8-cont? (u8vector-ref u8 (fx+ i 3))))
               (let ((cp (fxior (fxarithmetic-shift (fxand b0 #x07) 18)
                                (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 1)) #x3F) 12)
                                (fxarithmetic-shift (fxand (u8vector-ref u8 (fx+ i 2)) #x3F) 6)
                                (fxand (u8vector-ref u8 (fx+ i 3)) #x3F))))
                 (string-set! out o (integer->char cp))
                 (lp (fx+ i 4) (fx+ o 1))))
              (else
               (string-set! out o (integer->char #xFFFD))
               (lp (fx+ i 1) (fx+ o 1))))))))))

;; Safe UTF-8 single-token decode (never produces Latin-1 mojibake or crashes on split bytes).
(def (c-kont-tok-decode-piece tok id)
  (let* ((tmp (make-u8vector 64 0))
         (n   (c-kont-tok-decode-piece-into-u8 tok id tmp)))
    (cond
      ((fx<= n 0) "")
      ((fx<= n 64) (c-kont-utf8-decode-slice tmp 0 n))
      (else
       (let ((big (make-u8vector n 0)))
         (c-kont-tok-decode-piece-into-u8 tok id big)
         (c-kont-utf8-decode-slice big 0 n))))))
