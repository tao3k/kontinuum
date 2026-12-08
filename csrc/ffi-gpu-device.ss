;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Graph Blind GPU Device, GGUF mmap Store & Dispatch-Tape FFI
;;; (`csrc/ffi-gpu-device.ss` -> `csrc/include/kont_gpu_device.h`).
;;;
;;; Exposes ONLY raw hardware primitives (zero graph, zero opcodes, zero wave
;;; or recurrent state in C): zero-copy GGUF store, UMA buffers, dynamic shader
;;; libraries/PSOs, blind 256B tape submission, async tickets, and tokenizer.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-gpu-device#"
  (headers "kont_abi.h" "kont_gpu_device.h" "<stdlib.h>" "<string.h>")
  (ptr-types kont_gguf_store_t kont_gpu_device_t kont_tokenizer_t)
  (decls
    "static int32_t gd_meta_str_shim(const kont_gguf_store_t *st, const char *key, ___SCMOBJ out_u8) { if (!st || !key || (size_t)___U8VECTORSIZE(out_u8) < 2u) return -1; return kont_gguf_store_meta_str(st, key, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR)), (uint32_t)___U8VECTORSIZE(out_u8)); }"
    "static int32_t gd_meta_u64_arr_shim(const kont_gguf_store_t *st, const char *key, ___SCMOBJ out_u64) { if (!st || !key) return 0; return kont_gguf_store_meta_u64_array(st, key, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR)), (uint32_t)___U64VECTORSIZE(out_u64)); }"
    "static int32_t gd_tensor_info_shim(const kont_gguf_store_t *st, const char *name, ___SCMOBJ out_u64_5) { if (!st || !name || (size_t)___U64VECTORSIZE(out_u64_5) < 5u) return 0; return kont_gguf_store_tensor_info(st, name, ___CAST(uint64_t*, ___BODY_AS(out_u64_5, ___tU64VECTOR))); }"
    "static int32_t gd_read_tensor_u8_shim(const kont_gguf_store_t *st, const char *name, uint64_t off, ___SCMOBJ dst_u8, uint64_t nb) { if (!st || !name || nb > (uint64_t)___U8VECTORSIZE(dst_u8)) return -1; return kont_gguf_store_read_tensor_bytes(st, name, off, ___CAST(void*, ___BODY_AS(dst_u8, ___tU8VECTOR)), nb); }"
    "static int32_t gd_bind_weight_shim(kont_gpu_device_t *d, const char *name, ___SCMOBJ out_u64_2) { if (!d || !name) return -1; uint64_t *p = (out_u64_2 == ___FAL || (size_t)___U64VECTORSIZE(out_u64_2) < 2u) ? NULL : ___CAST(uint64_t*, ___BODY_AS(out_u64_2, ___tU64VECTOR)); return kont_gpu_dev_bind_weight(d, name, p); }"
    "static int32_t gd_write_u8_shim(kont_gpu_device_t *d, uint32_t bid, uint64_t off, ___SCMOBJ src_u8, uint64_t nb) { if (!d || nb > (uint64_t)___U8VECTORSIZE(src_u8)) return -1; return kont_gpu_dev_write_buf(d, bid, off, ___CAST(const void*, ___BODY_AS(src_u8, ___tU8VECTOR)), nb); }"
    "static int32_t gd_write_u32_shim(kont_gpu_device_t *d, uint32_t bid, uint64_t off, ___SCMOBJ src_u32, uint32_t count) { if (!d || (size_t)count > (size_t)___U32VECTORSIZE(src_u32)) return -1; return kont_gpu_dev_write_buf(d, bid, off, ___CAST(const void*, ___BODY_AS(src_u32, ___tU32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t gd_write_f32_shim(kont_gpu_device_t *d, uint32_t bid, uint64_t off, ___SCMOBJ src_f32, uint32_t count) { if (!d || (size_t)count > (size_t)___F32VECTORSIZE(src_f32)) return -1; return kont_gpu_dev_write_buf(d, bid, off, ___CAST(const void*, ___BODY_AS(src_f32, ___tF32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t gd_read_u32_shim(kont_gpu_device_t *d, uint32_t bid, uint64_t off, ___SCMOBJ dst_u32, uint32_t count) { if (!d || (size_t)count > (size_t)___U32VECTORSIZE(dst_u32)) return -1; return kont_gpu_dev_read_buf(d, bid, off, ___CAST(void*, ___BODY_AS(dst_u32, ___tU32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t gd_read_f32_shim(kont_gpu_device_t *d, uint32_t bid, uint64_t off, ___SCMOBJ dst_f32, uint32_t count) { if (!d || (size_t)count > (size_t)___F32VECTORSIZE(dst_f32)) return -1; return kont_gpu_dev_read_buf(d, bid, off, ___CAST(void*, ___BODY_AS(dst_f32, ___tF32VECTOR)), (uint64_t)count * 4ULL); }"
    "static int32_t gd_submit_tape_shim(kont_gpu_device_t *d, ___SCMOBJ tape_u8, uint32_t nd) { if (!d || (size_t)nd * KONT_GPU_DISP_BYTES > (size_t)___U8VECTORSIZE(tape_u8)) return -1; return kont_gpu_dev_submit_tape(d, ___CAST(const void*, ___BODY_AS(tape_u8, ___tU8VECTOR)), nd); }"
    "static int32_t gd_tok_encode_shim(kont_tokenizer_t *tok, const char *txt, ___SCMOBJ out_s32, uint32_t cap) { if (!tok || !txt || (size_t)cap > (size_t)___S32VECTORSIZE(out_s32)) return -1; return kont_tok_encode(tok, txt, ___CAST(int32_t*, ___BODY_AS(out_s32, ___tS32VECTOR)), (int32_t)cap); }"
    "static int32_t gd_tok_decode_raw_shim(kont_tokenizer_t *tok, int32_t tid, ___SCMOBJ out_u8) { if (!tok || (size_t)___U8VECTORSIZE(out_u8) < 2u) return 0; const char *s = kont_tok_decode_piece(tok, tid); if (!s || !s[0]) return 0; size_t n = strlen(s), cap = (size_t)___U8VECTORSIZE(out_u8); if (n > cap) n = cap; memcpy(___BODY_AS(out_u8, ___tU8VECTOR), s, n); return (int32_t)n; }"
    "static int32_t gd_utf8_flush_shim(___SCMOBJ pend_u8, ___SCMOBJ plen_u32, ___SCMOBJ raw_u8, uint32_t rlen, int32_t is_eos, ___SCMOBJ out_u8) { if ((size_t)___U8VECTORSIZE(pend_u8) < 8u || (size_t)___U32VECTORSIZE(plen_u32) < 1u || (size_t)rlen > (size_t)___U8VECTORSIZE(raw_u8)) return 0; return (int32_t)kont_utf8_stream_flush(___CAST(uint8_t*, ___BODY_AS(pend_u8, ___tU8VECTOR)), ___CAST(uint32_t*, ___BODY_AS(plen_u32, ___tU32VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(raw_u8, ___tU8VECTOR)), rlen, is_eos, ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR)), (uint32_t)___U8VECTORSIZE(out_u8)); }")
  (fns
    ;; Zero-copy GGUF store
    (c-kont-gguf-store-open         (nonnull-UTF-8-string) kont_gguf_store_t* "kont_gguf_store_open")
    (c-kont-gguf-store-close        (kont_gguf_store_t*) void "kont_gguf_store_close")
    (c-kont-gguf-store-meta-str     (kont_gguf_store_t* nonnull-char-string scheme-object) int32 "gd_meta_str_shim")
    (c-kont-gguf-store-meta-u32     (kont_gguf_store_t* nonnull-char-string unsigned-int32) unsigned-int32 "kont_gguf_store_meta_u32")
    (c-kont-gguf-store-meta-f32     (kont_gguf_store_t* nonnull-char-string double) double "___return((double)kont_gguf_store_meta_f32(___arg1, ___arg2, (float)___arg3));")
    (c-kont-gguf-store-meta-u64-arr (kont_gguf_store_t* nonnull-char-string scheme-object) int32 "gd_meta_u64_arr_shim")
    (c-kont-gguf-store-has-tensor   (kont_gguf_store_t* nonnull-char-string) int32 "kont_gguf_store_has_tensor")
    (c-kont-gguf-store-tensor-info  (kont_gguf_store_t* nonnull-char-string scheme-object) int32 "gd_tensor_info_shim")
    (c-kont-gguf-store-read-bytes   (kont_gguf_store_t* nonnull-char-string unsigned-int64 scheme-object unsigned-int64) int32 "gd_read_tensor_u8_shim")
    ;; Blind GPU device, UMA buffers, dynamic PSOs & dispatch tape
    (c-kont-gpu-dev-create          (kont_gguf_store_t*) kont_gpu_device_t* "kont_gpu_dev_create")
    (c-kont-gpu-dev-close           (kont_gpu_device_t*) void "kont_gpu_dev_close")
    (c-kont-gpu-dev-alloc-buf       (kont_gpu_device_t* unsigned-int64 unsigned-int32) int32 "kont_gpu_dev_alloc_buf")
    (c-kont-gpu-dev-buf-bytes       (kont_gpu_device_t* unsigned-int32) unsigned-int64 "kont_gpu_dev_buf_bytes")
    (c-kont-gpu-dev-bind-weight     (kont_gpu_device_t* nonnull-char-string scheme-object) int32 "gd_bind_weight_shim")
    (c-kont-gpu-dev-write-buf-u8    (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int64) int32 "gd_write_u8_shim")
    (c-kont-gpu-dev-write-buf-u32   (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "gd_write_u32_shim")
    (c-kont-gpu-dev-write-buf-f32   (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "gd_write_f32_shim")
    (c-kont-gpu-dev-read-buf-u32    (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "gd_read_u32_shim")
    (c-kont-gpu-dev-read-buf-f32    (kont_gpu_device_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "gd_read_f32_shim")
    (c-kont-gpu-dev-copy-buf        (kont_gpu_device_t* unsigned-int32 unsigned-int64 kont_gpu_device_t* unsigned-int32 unsigned-int64 unsigned-int64) int32 "kont_gpu_dev_copy_buf")
    (c-kont-gpu-dev-load-library    (kont_gpu_device_t* unsigned-int32 nonnull-char-string) int32 "kont_gpu_dev_load_library")
    (c-kont-gpu-dev-compile-pso     (kont_gpu_device_t* nonnull-char-string nonnull-char-string) int32 "kont_gpu_dev_compile_pso")
    (c-kont-gpu-dev-resolve-pso     (kont_gpu_device_t* unsigned-int32 nonnull-char-string int32 unsigned-int32 int32 unsigned-int32) int32 "kont_gpu_dev_resolve_pso")
    (c-kont-gpu-dev-submit-tape     (kont_gpu_device_t* scheme-object unsigned-int32) int32 "gd_submit_tape_shim")
    (c-kont-gpu-dev-poll-ticket     (kont_gpu_device_t* int32) int32 "kont_gpu_dev_poll_ticket")
    (c-kont-gpu-dev-wait-ticket     (kont_gpu_device_t* int32) int32 "kont_gpu_dev_wait_ticket")
    (c-kont-gpu-dev-release-tickets (kont_gpu_device_t*) void "kont_gpu_dev_release_tickets")
    (c-kont-gpu-process-majflt      () int64 "kont_gpu_process_majflt")
    ;; Tokenizer & UTF-8 stream flush
    (c-kont-mg-tok-load             (nonnull-UTF-8-string) kont_tokenizer_t* "kont_tok_load")
    (c-kont-mg-tok-destroy          (kont_tokenizer_t*) void "kont_tok_destroy")
    (c-kont-mg-tok-encode           (kont_tokenizer_t* nonnull-UTF-8-string scheme-object unsigned-int32) int32 "gd_tok_encode_shim")
    (c-kont-mg-tok-decode-raw       (kont_tokenizer_t* int32 scheme-object) int32 "gd_tok_decode_raw_shim")
    (c-kont-mg-utf8-flush           (scheme-object scheme-object scheme-object unsigned-int32 int32 scheme-object) int32 "gd_utf8_flush_shim")))
