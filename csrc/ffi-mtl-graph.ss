;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal Domain FFI for the Model-Agnostic Metal Platform Graph Engine
;;; (`csrc/ffi-mtl-graph.ss` -> `csrc/include/kont_mtl_graph.h`).
;;; Exposes zero-copy multi-shard GGUF metadata/tensor discovery, typed GPU
;;; buffer allocation, flat op-stream construction, single-CB execution, and
;;; UTF-8 stream sanitization to Gerbil Scheme Top-Level Model Modules.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-mtl-graph#"
  (headers "kont_abi.h" "kont_abi_kv_lineage.h" "kont_mtl_graph.h" "<stdlib.h>" "<string.h>")
  (ptr-types kont_mtl_store_t kont_mtl_graph_t kont_tokenizer_t)
  (decls
    "static int32_t mg_meta_str_shim(const kont_mtl_store_t *st, const char *key, ___SCMOBJ out_u8) { if (!st || !key || (size_t)___U8VECTORSIZE(out_u8) < 2u) return -1; return kont_mtl_store_meta_str(st, key, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR)), (uint32_t)___U8VECTORSIZE(out_u8)); }"
    "static int32_t mg_meta_u64_arr_shim(const kont_mtl_store_t *st, const char *key, ___SCMOBJ out_u64) { if (!st || !key) return 0; return kont_mtl_store_meta_u64_array(st, key, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR)), (uint32_t)___U64VECTORSIZE(out_u64)); }"
    "static int32_t mg_tensor_info_shim(const kont_mtl_store_t *st, const char *name, ___SCMOBJ out_u64_5) { if (!st || !name || (size_t)___U64VECTORSIZE(out_u64_5) < 5u) return 0; return kont_mtl_store_tensor_info(st, name, ___CAST(uint64_t*, ___BODY_AS(out_u64_5, ___tU64VECTOR))); }"
    "static int32_t mg_bind_ple_shim(kont_mtl_graph_t *g, const char *tname, uint32_t tbuf, uint32_t nh, uint32_t hd, int32_t eos, ___SCMOBJ params_u64, uint32_t np) { if (!g || !tname || (size_t)np > (size_t)___U64VECTORSIZE(params_u64)) return 0; return kont_mtl_graph_bind_ple_table(g, tname, tbuf, nh, hd, eos, ___CAST(const uint64_t*, ___BODY_AS(params_u64, ___tU64VECTOR)), np); }"
    "static int32_t mg_append_op_shim(kont_mtl_graph_t *g, uint32_t kind, ___SCMOBJ b8, ___SCMOBJ w8, ___SCMOBJ u8v, ___SCMOBJ f4) { if (!g || (size_t)___U32VECTORSIZE(b8) < 8u || (size_t)___S32VECTORSIZE(w8) < 8u || (size_t)___U32VECTORSIZE(u8v) < 8u || (size_t)___F32VECTORSIZE(f4) < 4u) return -1; return kont_mtl_graph_append_op(g, kind, ___CAST(const uint32_t*, ___BODY_AS(b8, ___tU32VECTOR)), ___CAST(const int32_t*, ___BODY_AS(w8, ___tS32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(u8v, ___tU32VECTOR)), ___CAST(const float*, ___BODY_AS(f4, ___tF32VECTOR))); }"
    "static int32_t mg_prefill_shim(kont_mtl_graph_t *g, ___SCMOBJ toks_s32, uint32_t n) { if (!g || (size_t)n > (size_t)___S32VECTORSIZE(toks_s32)) return -1; return kont_mtl_graph_prefill(g, ___CAST(const int32_t*, ___BODY_AS(toks_s32, ___tS32VECTOR)), n); }"
    "static int32_t mg_step_shim(kont_mtl_graph_t *g, int32_t tok, double temp, uint64_t seed, ___SCMOBJ out_u32_4) { if (!g || (size_t)___U32VECTORSIZE(out_u32_4) < 4u) return -1; return kont_mtl_graph_step(g, tok, (float)temp, seed, ___CAST(uint32_t*, ___BODY_AS(out_u32_4, ___tU32VECTOR))); }"
    "static int32_t mg_begin_wave_shim(kont_mtl_graph_t *g, ___SCMOBJ toks_s32, uint32_t n, int32_t save_rec, ___SCMOBJ plan_u8) { if (!g || (size_t)n > (size_t)___S32VECTORSIZE(toks_s32)) return -1; const void *p = (plan_u8 == ___FAL) ? NULL : ___CAST(const void*, ___BODY_AS(plan_u8, ___tU8VECTOR)); uint32_t plen = (plan_u8 == ___FAL) ? 0u : (uint32_t)___U8VECTORSIZE(plan_u8); return kont_mtl_graph_begin_wave(g, ___CAST(const int32_t*, ___BODY_AS(toks_s32, ___tS32VECTOR)), n, save_rec, p, plen); }"
    "static int32_t mg_read_op_shim(const kont_mtl_graph_t *g, uint32_t idx, ___SCMOBJ out_u32) { if (!g || (size_t)___U32VECTORSIZE(out_u32) < KONT_GPU_OP_META_U32S) return -1; return kont_mtl_graph_read_op(g, idx, ___CAST(uint32_t*, ___BODY_AS(out_u32, ___tU32VECTOR))); }"
    "static int32_t mg_wave_state_shim(const kont_mtl_graph_t *g, ___SCMOBJ out_u32) { if (!g || (size_t)___U32VECTORSIZE(out_u32) < 4u) return -1; return kont_mtl_graph_wave_state(g, ___CAST(uint32_t*, ___BODY_AS(out_u32, ___tU32VECTOR))); }"
    "static int32_t mg_submit_tape_shim(kont_mtl_graph_t *g, ___SCMOBJ tape_u8, uint32_t nd, int32_t mr) { if (!g || (size_t)nd * KONT_GPU_DISP_BYTES > (size_t)___U8VECTORSIZE(tape_u8)) return -1; return kont_mtl_graph_submit_tape(g, ___CAST(const void*, ___BODY_AS(tape_u8, ___tU8VECTOR)), nd, mr); }"
    "static int32_t mg_write_buf_u32_shim(kont_mtl_graph_t *g, uint32_t bid, uint64_t off, ___SCMOBJ src_u32, uint32_t count) { if (!g || (size_t)count > (size_t)___U32VECTORSIZE(src_u32)) return -1; return kont_mtl_graph_write_buf(g, bid, off, ___CAST(const void*, ___BODY_AS(src_u32, ___tU32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t mg_read_buf_u32_shim(kont_mtl_graph_t *g, uint32_t bid, uint64_t off, ___SCMOBJ dst_u32, uint32_t count) { if (!g || (size_t)count > (size_t)___U32VECTORSIZE(dst_u32)) return -1; return kont_mtl_graph_read_buf(g, bid, off, ___CAST(void*, ___BODY_AS(dst_u32, ___tU32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t mg_end_wave_shim(kont_mtl_graph_t *g, uint32_t n, int32_t run_lm, int32_t adv_pos, ___SCMOBJ out_s32, ___SCMOBJ out_u32_4) { if (!g || (out_s32 != ___FAL && (size_t)n > (size_t)___S32VECTORSIZE(out_s32)) || (size_t)___U32VECTORSIZE(out_u32_4) < 4u) return -1; int32_t *op = (out_s32 == ___FAL) ? NULL : ___CAST(int32_t*, ___BODY_AS(out_s32, ___tS32VECTOR)); return kont_mtl_graph_end_wave(g, n, run_lm, adv_pos, op, ___CAST(uint32_t*, ___BODY_AS(out_u32_4, ___tU32VECTOR))); }"
    "static int32_t mg_compact_kv_plan_shim(kont_mtl_graph_t *g, ___SCMOBJ plan_u8) { if (!g || plan_u8 == ___FAL) return -1; return kont_mtl_graph_compact_kv_plan(g, ___CAST(const void*, ___BODY_AS(plan_u8, ___tU8VECTOR)), (uint32_t)___U8VECTORSIZE(plan_u8)); }"
    "static int32_t mg_tok_encode_shim(kont_tokenizer_t *tok, const char *txt, ___SCMOBJ out_s32, uint32_t cap) { if (!tok || !txt || (size_t)cap > (size_t)___S32VECTORSIZE(out_s32)) return -1; return kont_tok_encode(tok, txt, ___CAST(int32_t*, ___BODY_AS(out_s32, ___tS32VECTOR)), (int32_t)cap); }"
    "static int32_t mg_tok_decode_raw_shim(kont_tokenizer_t *tok, int32_t tid, ___SCMOBJ out_u8) { if (!tok || (size_t)___U8VECTORSIZE(out_u8) < 2u) return 0; const char *s = kont_tok_decode_piece(tok, tid); if (!s || !s[0]) return 0; size_t n = strlen(s), cap = (size_t)___U8VECTORSIZE(out_u8); if (n > cap) n = cap; memcpy(___BODY_AS(out_u8, ___tU8VECTOR), s, n); return (int32_t)n; }"
    "static int32_t mg_utf8_flush_shim(___SCMOBJ pend_u8, ___SCMOBJ plen_u32, ___SCMOBJ raw_u8, uint32_t rlen, int32_t is_eos, ___SCMOBJ out_u8) { if ((size_t)___U8VECTORSIZE(pend_u8) < 8u || (size_t)___U32VECTORSIZE(plen_u32) < 1u || (size_t)rlen > (size_t)___U8VECTORSIZE(raw_u8)) return 0; return (int32_t)kont_utf8_stream_flush(___CAST(uint8_t*, ___BODY_AS(pend_u8, ___tU8VECTOR)), ___CAST(uint32_t*, ___BODY_AS(plen_u32, ___tU32VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(raw_u8, ___tU8VECTOR)), rlen, is_eos, ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR)), (uint32_t)___U8VECTORSIZE(out_u8)); }")
  (fns
    (c-kont-mtl-store-open         (nonnull-UTF-8-string) kont_mtl_store_t* "kont_mtl_store_open")
    (c-kont-mtl-store-close        (kont_mtl_store_t*) void "kont_mtl_store_close")
    (c-kont-mtl-store-meta-str     (kont_mtl_store_t* nonnull-char-string scheme-object) int32 "mg_meta_str_shim")
    (c-kont-mtl-store-meta-u32     (kont_mtl_store_t* nonnull-char-string unsigned-int32) unsigned-int32 "kont_mtl_store_meta_u32")
    (c-kont-mtl-store-meta-f32     (kont_mtl_store_t* nonnull-char-string double) double "___return((double)kont_mtl_store_meta_f32(___arg1, ___arg2, (float)___arg3));")
    (c-kont-mtl-store-meta-u64-arr (kont_mtl_store_t* nonnull-char-string scheme-object) int32 "mg_meta_u64_arr_shim")
    (c-kont-mtl-store-has-tensor   (kont_mtl_store_t* nonnull-char-string) int32 "kont_mtl_store_has_tensor")
    (c-kont-mtl-store-tensor-info  (kont_mtl_store_t* nonnull-char-string scheme-object) int32 "mg_tensor_info_shim")
    (c-kont-mtl-graph-create       (kont_mtl_store_t* unsigned-int32) kont_mtl_graph_t* "kont_mtl_graph_create")
    (c-kont-mtl-graph-close        (kont_mtl_graph_t*) void "kont_mtl_graph_close")
    (c-kont-mtl-graph-reset        (kont_mtl_graph_t*) void "kont_mtl_graph_reset")
    (c-kont-mtl-graph-alloc-buf    (kont_mtl_graph_t* unsigned-int64 unsigned-int32) int32 "kont_mtl_graph_alloc_buf")
    (c-kont-mtl-graph-bind-weight  (kont_mtl_graph_t* nonnull-char-string) int32 "kont_mtl_graph_bind_weight")
    (c-kont-mtl-graph-bind-ple     (kont_mtl_graph_t* nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object unsigned-int32) int32 "mg_bind_ple_shim")
    (c-kont-mtl-graph-append-op    (kont_mtl_graph_t* unsigned-int32 scheme-object scheme-object scheme-object scheme-object) int32 "mg_append_op_shim")
    (c-kont-mtl-graph-set-output   (kont_mtl_graph_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) void "kont_mtl_graph_set_output")
    (c-kont-mtl-graph-vocab-size   (kont_mtl_graph_t*) unsigned-int32 "kont_mtl_graph_vocab_size")
    (c-kont-mtl-graph-pos          (kont_mtl_graph_t*) unsigned-int32 "kont_mtl_graph_pos")
    (c-kont-mtl-graph-max-seq      (kont_mtl_graph_t*) unsigned-int32 "kont_mtl_graph_max_seq")
    (c-kont-mtl-graph-op-count     (kont_mtl_graph_t*) unsigned-int32 "kont_mtl_graph_op_count")
    (c-kont-mtl-graph-op-kind      (kont_mtl_graph_t* unsigned-int32) unsigned-int32 "kont_mtl_graph_op_kind")
    (c-kont-mtl-graph-read-op      (kont_mtl_graph_t* unsigned-int32 scheme-object) int32 "mg_read_op_shim")
    (c-kont-mtl-graph-wave-state   (kont_mtl_graph_t* scheme-object) int32 "mg_wave_state_shim")
    (c-kont-mtl-graph-resolve-pso  (kont_mtl_graph_t* unsigned-int32 nonnull-char-string int32 int32 unsigned-int32 int32 unsigned-int32) int32 "kont_mtl_graph_resolve_pso")
    (c-kont-mtl-graph-begin-wave   (kont_mtl_graph_t* scheme-object unsigned-int32 int32 scheme-object) int32 "mg_begin_wave_shim")
    (c-kont-mtl-graph-submit-tape  (kont_mtl_graph_t* scheme-object unsigned-int32 int32) int32 "mg_submit_tape_shim")
    (c-kont-mtl-graph-write-buf-u32 (kont_mtl_graph_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "mg_write_buf_u32_shim")
    (c-kont-mtl-graph-read-buf-u32  (kont_mtl_graph_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "mg_read_buf_u32_shim")
    (c-kont-mtl-graph-poll-ticket  (kont_mtl_graph_t* int32) int32 "kont_mtl_graph_poll_ticket")
    (c-kont-mtl-graph-wait-ticket  (kont_mtl_graph_t* int32) int32 "kont_mtl_graph_wait_ticket")
    (c-kont-mtl-graph-release-tickets (kont_mtl_graph_t*) void "kont_mtl_graph_release_tickets")
    (c-kont-mtl-graph-end-wave     (kont_mtl_graph_t* unsigned-int32 int32 int32 scheme-object scheme-object) int32 "mg_end_wave_shim")
    (c-kont-mtl-process-majflt     () int64 "kont_mtl_process_majflt")
    (c-kont-mtl-graph-prefill        (kont_mtl_graph_t* scheme-object unsigned-int32) int32 "mg_prefill_shim")
    (c-kont-mtl-graph-step           (kont_mtl_graph_t* int32 double unsigned-int64 scheme-object) int32 "mg_step_shim")
    (c-kont-mtl-graph-compact-kv-plan (kont_mtl_graph_t* scheme-object) int32 "mg_compact_kv_plan_shim")
    (c-kont-mtl-graph-set-pos        (kont_mtl_graph_t* unsigned-int32) void "kont_mtl_graph_set_pos")
    (c-kont-mtl-graph-has-recurrent  (kont_mtl_graph_t*) int32 "kont_mtl_graph_has_recurrent")
    (c-kont-mtl-graph-recur-snapshot (kont_mtl_graph_t*) int32 "kont_mtl_graph_recur_snapshot")
    (c-kont-mtl-graph-recur-restore  (kont_mtl_graph_t*) int32 "kont_mtl_graph_recur_restore")
    (c-kont-mtl-graph-recur-replay   (kont_mtl_graph_t* unsigned-int32) int32 "kont_mtl_graph_recur_replay")
    (c-kont-mtl-graph-load-msl-library (kont_mtl_graph_t* unsigned-int32 nonnull-char-string) int32 "kont_mtl_graph_load_msl_library")
    (c-kont-mtl-graph-copy-buf       (kont_mtl_graph_t* unsigned-int32 unsigned-int64 kont_mtl_graph_t* unsigned-int32 unsigned-int64 unsigned-int64) int32 "kont_mtl_graph_copy_buf")
    (c-kont-mtl-graph-register-amx-pso (kont_mtl_graph_t* unsigned-int32 unsigned-int32 nonnull-char-string nonnull-char-string) int32 "kont_mtl_graph_register_amx_pso")
    (c-kont-mg-tok-load            (nonnull-UTF-8-string) kont_tokenizer_t* "kont_tok_load")
    (c-kont-mg-tok-destroy         (kont_tokenizer_t*) void "kont_tok_destroy")
    (c-kont-mg-tok-encode          (kont_tokenizer_t* nonnull-UTF-8-string scheme-object unsigned-int32) int32 "mg_tok_encode_shim")
    (c-kont-mg-tok-decode-raw      (kont_tokenizer_t* int32 scheme-object) int32 "mg_tok_decode_raw_shim")
    (c-kont-mg-utf8-flush          (scheme-object scheme-object scheme-object unsigned-int32 int32 scheme-object) int32 "mg_utf8_flush_shim")))
