;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Reference Oracles for Lock-Free BPE Tokenization, NVIDIA CUDA
;;; Split-SoA 2-Bit Ternary (`Q2T`), Hybrid Gated DeltaNet 64B Slab Layout,
;;; and Fail-Closed Compute DAG Custody (`Kontinuum.Runtime.FanoutTokenizerAndCudaQ2tGdn`).
;;;
;;;   Typed AOT compiled module so it runs uniformly under
;;; Yuanxu typed-module mounts / PBT suites and directly into AOT Actor-Fanout
;;; `kontinuum-serve`.

(export oracle-bpe-byte-to-cp
        oracle-bpe-cp-to-byte
        oracle-utf8-decode-step
        oracle-special-first-mask-build
        oracle-special-first-mask-has?
        oracle-bpe-split-specials
        oracle-f16-bits->f32
        oracle-q2t-code-to-f32-magic
        oracle-ptq1-trit-q-at
        oracle-ptq1-to-q2t-repack-block
        oracle-q2t-block-dot-f32
        oracle-q2t-total-bytes
        oracle-align64
        oracle-hybrid-ssm-snapshot-bytes
        oracle-hybrid-ssm-slab-bytes
        oracle-gdn-state-f16-bytes
        oracle-cuda-ptq1-q2t-allowed?
        oracle-cuda-gdn-state-f16-allowed?)

;;; =========================================================================
;;; 1. Byte-Level BPE Printable Unicode Bijection (`csrc/tokenizers/hf_bpe_loader.c`)
;;; =========================================================================

(def (oracle-bpe-direct-byte? (b : :fixnum)) => :boolean
  (or (and (fx>= b 33) (fx<= b 126))
      (and (fx>= b 161) (fx<= b 172))
      (and (fx>= b 174) (fx<= b 255))))

(def (oracle-bpe-byte-to-cp (b : :fixnum)) => :fixnum
  (let ((u (fxand b #xff)))
    (if (oracle-bpe-direct-byte? u)
      u
      (let lp ((i 0) (n 0))
        (cond
          ((fx= i u) (fx+ 256 n))
          ((oracle-bpe-direct-byte? i) (lp (fx+ i 1) n))
          (else (lp (fx+ i 1) (fx+ n 1))))))))

(def (oracle-bpe-cp-to-byte (cp : :fixnum)) => :fixnum
  (cond
    ((and (fx>= cp 0) (fx<= cp 255) (oracle-bpe-direct-byte? cp))
     cp)
    ((and (fx>= cp 256) (fx< cp 324))
     (let ((target (fx- cp 256)))
       (let lp ((i 0) (n 0))
         (if (fx> i 255)
           -1
           (if (oracle-bpe-direct-byte? i)
             (lp (fx+ i 1) n)
             (if (fx= n target)
               i
               (lp (fx+ i 1) (fx+ n 1))))))))
    (else -1)))

;;; =========================================================================
;;; 2. Strict RFC 3629 UTF-8 Step Decoder & 256-Bit Special First-Byte Mask
;;; =========================================================================

(def (%utf8-cont? (b : :fixnum)) => :boolean
  (fx= (fxand b #xc0) #x80))

;;; Mirrors hardened `kont_bpe_decode_utf8_cp` (`csrc/tokenizers/hf_bpe_loader.c`):
;;; returns `(cons cp adv)` where `adv >= 1`, falling back to single-byte `(b0 . 1)`
;;; on ANY truncated, overlong, surrogate, >U+10FFFF, or bad-continuation sequence
;;; so malformed UTF-8 can never swallow a following special token.
(def (oracle-utf8-decode-step (bytes : :u8vector) (pos : :fixnum))
  (let ((len (u8vector-length bytes)))
    (if (or (fx< pos 0) (fx>= pos len))
      (cons 0 0)
      (let ((c0 (u8vector-ref bytes pos))
            (rem (fx- len pos)))
        (cond
          ((fx< c0 #x80)
           (cons c0 1))
          ((and (fx>= c0 #xc2) (fx<= c0 #xdf) (fx>= rem 2))
           (let ((c1 (u8vector-ref bytes (fx+ pos 1))))
             (if (%utf8-cont? c1)
               (cons (fxior (fxarithmetic-shift-left (fxand c0 #x1f) 6)
                            (fxand c1 #x3f))
                     2)
               (cons c0 1))))
          ((and (fx>= c0 #xe0) (fx<= c0 #xef) (fx>= rem 3))
           (let ((c1 (u8vector-ref bytes (fx+ pos 1)))
                 (c2 (u8vector-ref bytes (fx+ pos 2))))
             (if (and (%utf8-cont? c1) (%utf8-cont? c2))
               (let ((cp (fxior (fxarithmetic-shift-left (fxand c0 #x0f) 12)
                                (fxarithmetic-shift-left (fxand c1 #x3f) 6)
                                (fxand c2 #x3f))))
                 (if (and (fx>= cp #x800)
                          (not (and (fx>= cp #xd800) (fx<= cp #xdfff))))
                   (cons cp 3)
                   (cons c0 1)))
               (cons c0 1))))
          ((and (fx>= c0 #xf0) (fx<= c0 #xf4) (fx>= rem 4))
           (let ((c1 (u8vector-ref bytes (fx+ pos 1)))
                 (c2 (u8vector-ref bytes (fx+ pos 2)))
                 (c3 (u8vector-ref bytes (fx+ pos 3))))
             (if (and (%utf8-cont? c1) (%utf8-cont? c2) (%utf8-cont? c3))
               (let ((cp (fxior (fxarithmetic-shift-left (fxand c0 #x07) 18)
                                (fxarithmetic-shift-left (fxand c1 #x3f) 12)
                                (fxarithmetic-shift-left (fxand c2 #x3f) 6)
                                (fxand c3 #x3f))))
                 (if (and (fx>= cp #x10000) (fx<= cp #x10ffff))
                   (cons cp 4)
                   (cons c0 1)))
               (cons c0 1))))
          (else
           (cons c0 1)))))))

;;; Build the 4-word (256-bit) exact integer first-byte bitmap mirroring
;;; `kont_bpe_mark_special_byte` in `csrc/tokenizers/bpe_internal.h`.
(def (oracle-special-first-mask-build (specials : :list)) => :vector
  (let ((mask (vector 0 0 0 0)))
    (for-each
      (lambda (sp)
        (when (and (string? sp) (fx> (string-length sp) 0))
          (let* ((u8 (string->utf8 sp))
                 (b0 (u8vector-ref u8 0))
                 (w  (fxarithmetic-shift-right b0 6))
                 (bit (fxand b0 63)))
            (vector-set! mask w
              (bitwise-ior (vector-ref mask w)
                           (arithmetic-shift 1 bit))))))
      specials)
    mask))

(def (oracle-special-first-mask-has? (mask : :vector) (b : :fixnum)) => :boolean
  (if (not (fx= (vector-length mask) 4))
    #f
    (let* ((u (fxand b #xff))
           (w (fxarithmetic-shift-right u 6))
           (bit (fxand u 63)))
      (not (= (bitwise-and (vector-ref mask w) (arithmetic-shift 1 bit)) 0)))))

(def (%u8-prefix-at? (hay : :u8vector) (pos : :fixnum) (needle : :u8vector)) => :boolean
  (let ((nlen (u8vector-length needle))
        (hlen (u8vector-length hay)))
    (if (fx> (fx+ pos nlen) hlen)
      #f
      (let lp ((k 0))
        (cond
          ((fx= k nlen) #t)
          ((fx= (u8vector-ref hay (fx+ pos k)) (u8vector-ref needle k))
           (lp (fx+ k 1)))
          (else #f))))))

;;; Reference longest-match special-token splitter across arbitrary starting bytes.
;;; Returns a list of `(cons 'special str)` or `(cons 'bytes len)` segments
;;; whose total byte length equals `(u8vector-length bytes)`.
(def (oracle-bpe-split-specials (bytes : :u8vector) (specials : :list)) => :list
  (let* ((valid-specials
          (let flp ((xs specials) (acc '()))
            (cond
              ((null? xs) (reverse acc))
              ((and (string? (car xs)) (fx> (string-length (car xs)) 0))
               (flp (cdr xs) (cons (car xs) acc)))
              (else (flp (cdr xs) acc)))))
         (mask (oracle-special-first-mask-build valid-specials))
         (sp-pairs (map (lambda (s) (cons s (string->utf8 s))) valid-specials))
         (len (u8vector-length bytes))
         (out '())
         (seg-start 0))
    (def (flush-bytes! (end : :fixnum)) => :void
      (when (fx> end seg-start)
        (set! out (cons (cons 'bytes (fx- end seg-start)) out)))
      (set! seg-start end))
    (let lp ((i 0))
      (if (fx>= i len)
        (begin
          (flush-bytes! len)
          (reverse out))
        (let ((b0 (u8vector-ref bytes i)))
          (if (oracle-special-first-mask-has? mask b0)
            (let match-lp ((xs sp-pairs) (best-str #f) (best-len 0))
              (if (null? xs)
                (if best-str
                  (begin
                    (flush-bytes! i)
                    (set! out (cons (cons 'special best-str) out))
                    (set! seg-start (fx+ i best-len))
                    (lp (fx+ i best-len)))
                  (lp (fx+ i 1)))
                (let* ((p (car xs))
                       (su8 (cdr p))
                       (slen (u8vector-length su8)))
                  (if (and (fx> slen best-len) (%u8-prefix-at? bytes i su8))
                    (match-lp (cdr xs) (car p) slen)
                    (match-lp (cdr xs) best-str best-len)))))
            (lp (fx+ i 1))))))))

;;; =========================================================================
;;; 3. NVIDIA CUDA Split-SoA 2-Bit Ternary (`Q2T`) & `0x6400` Magic Unpack
;;; =========================================================================

;;; Exact IEEE-754 binary16 bit pattern -> IEEE-754 flonum conversion.
(def (oracle-f16-bits->f32 (bits : :fixnum)) => :flonum
  (let* ((u    (fxand bits #xffff))
         (sign (if (fx= (fxand u #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right u 10) #x1f))
         (mant (fxand u #x03ff)))
    (cond
      ((fx= exp 0)
       (if (fx= mant 0)
         (* sign 0.0)
         (* sign (expt 2.0 -14) (/ (exact->inexact mant) 1024.0))))
      ((fx= exp 31)
       (if (fx= mant 0) (* sign +inf.0) +nan.0))
      (else
       (* sign (expt 2.0 (fx- exp 15))
          (+ 1.0 (/ (exact->inexact mant) 1024.0)))))))

;;; Exact `0x6400` FP16 magic unpack (`cu_q2t_code_to_f32_magic` in `cuda_q2t_fast.cuh`):
;;;   `f16(0x6400 | (q & 3)) - 1025.0` -> `{-1.0, 0.0, +1.0}` for `q in {0, 1, 2}`.
(def (oracle-q2t-code-to-f32-magic (q : :fixnum)) => :flonum
  (- (oracle-f16-bits->f32 (fxior #x6400 (fxand q 3))) 1025.0))

;;; Exact bijective trit extraction from 28-byte `PTQ1_0` block (`cu_q2t_ptq1_trit_q_at`).
(def (oracle-ptq1-trit-q-at (bp : :u8vector) (idx : :fixnum)) => :fixnum
  (when (or (fx< (u8vector-length bp) 28) (fx< idx 0) (fx>= idx 128))
    (error "oracle-ptq1-trit-q-at: block must be >= 28 bytes and idx in [0, 127]"
           (u8vector-length bp) idx))
  (let-values (((b n)
                (cond
                  ((fx< idx 80)
                   (values (u8vector-ref bp (fxand idx 15))
                           (fxarithmetic-shift-right idx 4)))
                  ((fx< idx 120)
                   (let ((r (fx- idx 80)))
                     (values (u8vector-ref bp (fx+ 16 (fxand r 7)))
                             (fxarithmetic-shift-right r 3))))
                  (else
                   (let ((r (fx- idx 120)))
                     (values (u8vector-ref bp (fx+ 24 (fxand r 1)))
                             (fxarithmetic-shift-right r 1)))))))
    (let ((pw (case n ((0) 1) ((1) 3) ((2) 9) ((3) 27) (else 81))))
      (fxarithmetic-shift-right (fx* (fxand (fx* b pw) #xff) 3) 8))))

;;; Repack one 28-byte `PTQ1_0` block into `(cons words-vec scale-f16-u16)` where
;;; `words-vec` holds 8 exact 32-bit integers (`q in {0, 1, 2}` at 2 bits each).
(def (oracle-ptq1-to-q2t-repack-block (bp : :u8vector))
  (when (fx< (u8vector-length bp) 28)
    (error "oracle-ptq1-to-q2t-repack-block: block must be >= 28 bytes"
           (u8vector-length bp)))
  (let ((words (make-vector 8 0))
        (scale-u16 (fxior (u8vector-ref bp 26)
                          (fxarithmetic-shift-left (u8vector-ref bp 27) 8))))
    (let wlp ((w 0))
      (when (fx< w 8)
        (let ((base (fx* w 16)))
          (let jlp ((j 0) (acc 0))
            (if (fx= j 16)
              (vector-set! words w acc)
              (let ((q (oracle-ptq1-trit-q-at bp (fx+ base j))))
                (jlp (fx+ j 1)
                     (bitwise-ior acc (arithmetic-shift q (fx* j 2))))))))
        (wlp (fx+ w 1))))
    (cons words scale-u16)))

;;; Exact canonical 128-weight Split-SoA Q2T block dot product matching
;;; `cu_q2t_dot16_f32` + scale multiplication in `cuda_q2t_fast.cuh`.
(def (oracle-q2t-block-dot-f32 (words : :vector) (scale-u16 : :fixnum) (x128 : :vector)) => :flonum
  (when (or (not (fx= (vector-length words) 8))
            (fx< (vector-length x128) 128))
    (error "oracle-q2t-block-dot-f32: requires 8 code words and >= 128 activations"
           (vector-length words) (vector-length x128)))
  (let ((scale (oracle-f16-bits->f32 scale-u16)))
    (let wlp ((w 0) (blk-sum 0.0))
      (if (fx= w 8)
        (* blk-sum scale)
        (let ((word (vector-ref words w))
              (base (fx* w 16)))
          (let glp ((g 0) (s0 0.0) (s1 0.0) (s2 0.0) (s3 0.0))
            (if (fx= g 4)
              (wlp (fx+ w 1) (+ blk-sum (+ (+ s0 s1) (+ s2 s3))))
              (let* ((bq (bitwise-and (arithmetic-shift word (fx- 0 (fx* g 8))) #xff))
                     (off (fx+ base (fx* g 4))))
                (glp (fx+ g 1)
                     (+ s0 (* (oracle-q2t-code-to-f32-magic (fxand bq 3)) (vector-ref x128 off)))
                     (+ s1 (* (oracle-q2t-code-to-f32-magic (fxand (fxarithmetic-shift-right bq 2) 3)) (vector-ref x128 (fx+ off 1))))
                     (+ s2 (* (oracle-q2t-code-to-f32-magic (fxand (fxarithmetic-shift-right bq 4) 3)) (vector-ref x128 (fx+ off 2))))
                     (+ s3 (* (oracle-q2t-code-to-f32-magic (fxand (fxarithmetic-shift-right bq 6) 3)) (vector-ref x128 (fx+ off 3)))))))))))))

;;; Total Split-SoA Q2T byte footprint for `n-blocks` 128-weight blocks:
;;; 32 B aligned codes + 2 B FP16 scale = 34 B/block (strictly 16B-aligned code array).
(def (oracle-q2t-total-bytes (n-blocks : :fixnum)) => :fixnum
  (if (fx<= n-blocks 0) 0 (fx* n-blocks 34)))

;;; =========================================================================
;;; 4. Hybrid Gated DeltaNet 64B-Aligned Slab Layout & CUDA DAG Custody
;;; =========================================================================

(def (oracle-align64 (x : :fixnum)) => :fixnum
  (if (fx<= x 0) 0 (fxand (fx+ x 63) (fxnot 63))))

;;; Matches `kont_model_ssm_snapshot_bytes` (`csrc/core/hybrid_ssm.c`).
(def (oracle-hybrid-ssm-snapshot-bytes (n-heads : :fixnum)
                                       (n-k-heads : :fixnum)
                                       (head-k : :fixnum)
                                       (head-v : :fixnum)
                                       (conv-k : :fixnum))
  => :fixnum
  (if (or (fx< n-heads 0) (fx< n-k-heads 0) (fx< head-k 0) (fx< head-v 0) (fx< conv-k 0))
    0
    (let* ((dk (fx* n-k-heads head-k))
           (dv (fx* n-heads head-v))
           (dqkv (fx+ (fx* 2 dk) dv))
           (conv-elems (if (fx> conv-k 1) (fx* (fx- conv-k 1) dqkv) 0))
           (state-elems (fx* (fx* n-heads head-k) head-v)))
      (oracle-align64 (fx* (fx+ conv-elems state-elems) 4)))))

;;; Matches `kont_hybrid_ssm_recompute_slab_layout` total 64B-aligned slab bytes
;;; across `n-ssm` DeltaNet slots and `n-gqa` GQA slots (including looped passes).
(def (oracle-hybrid-ssm-slab-bytes (n-ssm : :fixnum)
                                   (ssm-snap-bytes : :fixnum)
                                   (n-gqa : :fixnum)
                                   (tokens-per-block : :fixnum)
                                   (kv-slot-bytes : :fixnum))
  => :fixnum
  (if (or (fx< n-ssm 0) (fx< ssm-snap-bytes 0) (fx< n-gqa 0)
          (fx< tokens-per-block 0) (fx< kv-slot-bytes 0))
    0
    (let ((gqa-layer-b (oracle-align64 (fx* tokens-per-block kv-slot-bytes))))
      (fx+ (fx* n-ssm ssm-snap-bytes) (fx* n-gqa gqa-layer-b)))))

;;; FastCommodity FP16 Gated DeltaNet recurrent state byte size (exact 2x HBM BW halving
;;; relative to FP32 `4 * H * Dk * Dv` while keeping recurrence arithmetic in FP32).
(def (oracle-gdn-state-f16-bytes (n-heads : :fixnum)
                                 (head-k : :fixnum)
                                 (head-v : :fixnum))
  => :fixnum
  (if (or (fx< n-heads 0) (fx< head-k 0) (fx< head-v 0))
    0
    (fx* (fx* (fx* n-heads head-k) head-v) 2)))

;;; Fail-closed CUDA Split-SoA Q2T & FP16 GDN State Compute DAG predicates
;;; mirroring `kont_dag_cuda_ptq1_q2t_allowed` and `kont_dag_cuda_gdn_state_f16_allowed`.
(def (oracle-cuda-ptq1-q2t-allowed? (flags : :integer)
                                    (dtype : :fixnum)
                                    (cols : :fixnum))
  => :boolean
  (if (and (>= flags 0)
           (not (= (bitwise-and flags 1048576) 0))
           (fx= dtype 11)
           (fx>= cols 128)
           (fx= (fxand cols 127) 0))
    #t #f))

(def (oracle-cuda-gdn-state-f16-allowed? (flags : :integer)
                                         (deterministic-gemm? : :boolean))
  => :boolean
  (if (and (>= flags 0)
           (not deterministic-gemm?)
           (= (bitwise-and flags 1024) 0)
           (not (= (bitwise-and flags 2097152) 0)))
    #t #f))
