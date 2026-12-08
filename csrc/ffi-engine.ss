;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free Stateless BPE Tokenizer & UTF-8 Codec FFI
;;; (`csrc/ffi-engine.ss`, ADR-0198).
;;;
;;; All C model, engine, batch, format, plan-bytecode, WBT, KDT, and POD arena
;;; shims migrated into pure Gerbil/Gambit Scheme (`runtime/inference-engine/`
;;; + `runtime/substrate-bridge/engine-runtime.ss`). Retains strictly the 11
;;; stateless `csrc/tokenizers/` C BPE bindings + pure-Scheme UTF-8 helpers.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(export c-kont-tok-filter-bitset-ban-substr
        c-kont-tok-encode-vector
        c-kont-tok-decode-piece
        c-kont-tok-decode-piece-u8
        c-kont-utf8-complete-prefix-len
        c-kont-utf8-decode-slice
        register-emmu-bitset-hook!)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-engine#"
  (headers "kont_abi.h" "<stdlib.h>" "<string.h>")
  (ptr-types kont_tokenizer_t)
  (decls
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
    "static int32_t kont_tok_decode_piece_u8_shim(const kont_tokenizer_t *tok, int32_t id, ___SCMOBJ dst_u8) {
      const char *p = kont_tok_decode_piece(tok, id);
      if (!p) return 0;
      size_t n = strlen(p);
      size_t cap = (size_t)___HD_BYTES(___HEADER(dst_u8));
      size_t cp = (n < cap) ? n : cap;
      if (cp > 0u) memcpy(___BODY_AS(dst_u8, ___tU8VECTOR), p, cp);
      return (int32_t)n;
    }"
    "static int32_t kont_tok_encode_s32vec_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)), cap);
    }"
    "static int32_t kont_tok_encode_slice_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
      if (!tok || !text || cap <= 0) return 0;
      return kont_tok_encode_into(tok, text, strlen(text), ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR)) + out_off, cap);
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
    (%tok-filter-ban-words (kont_tokenizer_t* scheme-object unsigned-int32 UTF-8-string) unsigned-int32 "kont_tok_filter_ban_words_shim"))
  (fns
    ;; Lock-Free Stateless BPE Tokenizer Codec (11)
    (c-kont-tok-load                 (nonnull-char-string) kont_tokenizer_t* "kont_tok_load")
    (c-kont-tok-create-synthetic-bpe () kont_tokenizer_t* "kont_tok_create_synthetic_bpe")
    (c-kont-tok-destroy              (kont_tokenizer_t*) void "kont_tok_destroy")
    (c-kont-tok-vocab-size           (kont_tokenizer_t*) unsigned-int32 "kont_tok_vocab_size")
    (c-kont-tok-eos-id               (kont_tokenizer_t*) int32 "kont_tok_eos_id")
    (c-kont-tok-special-ids-s32      (kont_tokenizer_t* scheme-object unsigned-int32) int32 "kont_tok_special_ids_s32_shim")
    (c-kont-tok-encode-into-s32      (kont_tokenizer_t* UTF-8-string scheme-object int32) int32 "kont_tok_encode_s32vec_shim")
    (c-kont-tok-encode-into-slice    (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_slice_shim")
    (c-kont-tok-decode-piece-into-u8 (kont_tokenizer_t* int32 scheme-object) int32 "kont_tok_decode_piece_u8_shim")
    (c-kont-tok-encode-into-s32-off  (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_s32vec_off_shim")
    (c-kont-tok-encode-u8-into-s32-off (kont_tokenizer_t* scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int32 int32) int32 "kont_tok_encode_u8_s32vec_off_shim")))

(def *emmu-bitset->words-hook* (lambda (_m) (values #f 0)))

(def (register-emmu-bitset-hook! bitset-fn)
  (set! *emmu-bitset->words-hook* bitset-fn))

(def (c-kont-tok-filter-bitset-ban-substr tok mask substr)
  (let-values (((mw mv) (*emmu-bitset->words-hook* mask)))
    (if mw (%tok-filter-ban-words tok mw mv substr) 0)))

(def (c-kont-tok-encode-vector tok text)
  (let* ((cap (max 256 (+ (* 4 (string-length text)) 32)))
         (buf (make-s32vector cap 0))
         (n   (c-kont-tok-encode-into-s32 tok text buf cap))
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
