;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `std/ops/simd-kernels.ss`
;;; (Zero-FFI Pure-Gambit Quantized SIMD, GDN Chunked-WY, LM-Head & Q4K/Q6K Kernels).

(import :std/test
        :tao3k/kontinuum/std/ops/simd-kernels)

(export simd-kernels-pure-pbt-test)

(def (%approx? a b tol)
  (and (finite? a) (fl<= (flabs (fl- a b)) tol)))

(def (%put-u16-le! u8 off v)
  (u8vector-set! u8 off (fxand v #xFF))
  (u8vector-set! u8 (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def simd-kernels-pure-pbt-test
  (test-suite "simd-kernels-pure-pbt"

    (test-case "caps-prepack-bytes-and-q8-roundtrip"
      (let ((caps (make-u64vector 4 0))
            (caps2 (make-u64vector 2 0)))
        (check (substrate-framework-caps-u64! caps) => 1)
        (check (u64vector-ref caps 0) => 1)
        (check (u64vector-ref caps 1) => #x3F)
        (check (u64vector-ref caps 2) => 60)
        (check (u64vector-ref caps 3) => 128)
        (check (substrate-framework-caps-u64! caps2) => 1)
        (check (u64vector-ref caps2 1) => #x3F))
      ;; Q8 & Q8K byte sizing
      (check (simd-q8-prepack-bytes 0 0) => 36)
      (check (simd-q8-prepack-bytes 1 32) => 36)
      (check (simd-q8-prepack-bytes 2 33) => 144)
      (check (simd-q8k-prepack-bytes 2 64) => 144)
      ;; Prepack 2 rows (row 0 non-zero with neg/pos + partial tail, row 1 all zero)
      (let* ((k 33)
             (x (make-f32vector 66 0.0))
             (dst (make-u8vector (simd-q8-prepack-bytes 2 k) 0)))
        (f32vector-set! x 0 12.7)
        (f32vector-set! x 1 -6.35)
        (f32vector-set! x 32 2.0)
        (check (simd-q8-prepack-acts! x 2 k 0 dst) => 1)
        ;; Row 0 block 0: elem 0 -> +127 (0x7F), elem 1 -> -64 or -63 (negative i8 -> >= 128)
        (check (u8vector-ref dst 4) => 127)
        (check (fx>= (u8vector-ref dst 5) 128) => #t)
        ;; Row 0 block 1 (tail elem 32): quantized to 127, padding zeros
        (check (u8vector-ref dst (fx+ 36 4)) => 127)
        (check (u8vector-ref dst (fx+ 36 5)) => 0)
        ;; Row 1 all zeros -> scale bytes 0
        (check (u8vector-ref dst 72) => 0)
        (check (u8vector-ref dst 76) => 0)
        ;; Q8K wrapper matches
        (let ((dst2 (make-u8vector (simd-q8k-prepack-bytes 2 k) 0)))
          (check (simd-q8k-prepack-acts! x 2 k dst2) => 1)
          (check (u8vector-ref dst2 4) => 127))))

    (test-case "q4-q8-gemm-and-moe-bucket-q4-exact"
      ;; k = 32, m = 1, n-total = 2
      (let* ((k 32)
             (x (make-f32vector 32 1.0))
             (packed (make-u8vector (simd-q8-prepack-bytes 1 k) 0)))
        (simd-q8-prepack-acts! x 1 k 0 packed)
        ;; Q4_0 split-SoA: qs = 2 rows * 16B = 32B, scales = 2 rows * 2B = 4B
        (let ((w-q4 (make-u8vector 36 0))
              (y-q4 (make-f32vector 2 0.0)))
          ;; Row 0: nibble lo=9 (+1), hi=10 (+2), scale f16=+1.0 (0x3C00) => 16*(1+2)*1 = 48.0
          (do ((b 0 (fx+ b 1))) ((fx>= b 16))
            (u8vector-set! w-q4 b #xA9)
            ;; Row 1: nibble lo=7 (-1), hi=7 (-1), scale f16=-1.0 (0xBC00) => 16*(-2)*(-1) = 32.0
            (u8vector-set! w-q4 (fx+ 16 b) #x77))
          (%put-u16-le! w-q4 32 #x3C00)
          (%put-u16-le! w-q4 34 #xBC00)
          (check (simd-gemm-q4-prepacked-range! packed 1 w-q4 32 2 k 0 2 0 y-q4) => 1)
          (check (%approx? (f32vector-ref y-q4 0) 48.0 0.05) => #t)
          (check (%approx? (f32vector-ref y-q4 1) 32.0 0.05) => #t)
          ;; MoE bucket Q4: empty bucket + non-empty with s32vector & u32vector & offsets
          (let ((y-moe (make-f32vector 4 -9.0))
                (x2 (make-f32vector 64 1.0))
                (s32-ids (s32vector 0 99))
                (u32-ids (u32vector 1)))
            (check (simd-moe-bucket-q4! x2 2 s32-ids 0 0 w-q4 0 32 2 k 0 y-moe 0) => 1)
            (check (simd-moe-bucket-q4! x2 2 s32-ids 0 1 w-q4 0 32 2 k 0 y-moe 0) => 1)
            (check (%approx? (f32vector-ref y-moe 0) 48.0 0.05) => #t)
            (check (%approx? (f32vector-ref y-moe 1) 32.0 0.05) => #t)
            (check (simd-moe-bucket-q4! x2 2 u32-ids 0 1 w-q4 0 32 2 k 0 y-moe 2) => 1)
            (check (%approx? (f32vector-ref y-moe 2) 48.0 0.05) => #t)
            (check (%approx? (f32vector-ref y-moe 3) 32.0 0.05) => #t)))
        ;; Q8_0: 34B/row -> row 0 scale=1.0 (0x3C00) all +1 => 32.0; row 1 scale=0x0001 (subnormal > 0) all -1 (< 0); row 2 scale=0 => 0.0
        (let ((w-q8 (make-u8vector (fx* 3 34) 0))
              (y-q8 (make-f32vector 3 -1.0)))
          (%put-u16-le! w-q8 0 #x3C00)
          (do ((j 0 (fx+ j 1))) ((fx>= j 32)) (u8vector-set! w-q8 (fx+ 2 j) 1))
          (%put-u16-le! w-q8 34 #x0001)
          (do ((j 0 (fx+ j 1))) ((fx>= j 32)) (u8vector-set! w-q8 (fx+ 36 j) 255))
          (%put-u16-le! w-q8 68 #x0000)
          (check (simd-gemm-q8-prepacked-range! packed 1 w-q8 3 k 0 3 0 y-q8) => 1)
          (check (%approx? (f32vector-ref y-q8 0) 32.0 0.05) => #t)
          (check (fl< (f32vector-ref y-q8 1) 0.0) => #t)
          (check (fl= (f32vector-ref y-q8 2) 0.0) => #t))))

    (test-case "q4k-fused-glu-q6k-rmsnorm-and-lmhead-topk"
      (let* ((k 256)
             (x (make-f32vector k 1.0))
             (packed (make-u8vector (simd-q8-prepack-bytes 1 k) 0)))
        (simd-q8-prepack-acts! x 1 k 0 packed)
        ;; Q4_K (144B/block): d=1.0 (0x3C00), dmin=0.0, scales[0..3]=1, qs all 0x11 => 4*32*1 = 128.0
        (let ((w-q4k (make-u8vector 288 0))
              (y-q4k (make-f32vector 2 0.0))
              (y-swi (make-f32vector 2 0.0))
              (y-geg (make-f32vector 2 0.0)))
          (do ((row 0 (fx+ row 1))) ((fx>= row 2))
            (let ((off (fx* row 144)))
              (%put-u16-le! w-q4k off #x3C00)
              (%put-u16-le! w-q4k (fx+ off 2) #x0000)
              (do ((j 0 (fx+ j 1))) ((fx>= j 4)) (u8vector-set! w-q4k (fx+ off (fx+ 4 j)) 1))
              (u8vector-set! w-q4k (fx+ off 12) 1) ;; j=4 sub-block scale=1 -> total 5*32 = 160.0
              (do ((b 0 (fx+ b 1))) ((fx>= b 128)) (u8vector-set! w-q4k (fx+ off (fx+ 16 b)) #x11))))
          (check (simd-gemm-q4k-prepacked-range! packed 1 w-q4k 2 k 0 2 0 y-q4k) => 1)
          (check (%approx? (f32vector-ref y-q4k 0) 160.0 0.5) => #t)
          ;; Fused SwiGLU (act-kind=0) and GeGLU (act-kind=1, hits tanh saturation > 20)
          (check (simd-fused-glu-q4k-prepacked-range! packed 1 w-q4k w-q4k 2 k 0 2 0 0 y-swi) => 1)
          (check (fl> (f32vector-ref y-swi 0) 20000.0) => #t)
          (check (simd-fused-glu-q4k-prepacked-range! packed 1 w-q4k w-q4k 2 k 0 2 1 0 y-geg) => 1)
          (check (fl> (f32vector-ref y-geg 0) 20000.0) => #t))
        ;; Q6_K (210B/block) for 3 vocab rows with distinct positive scores: row0=1, row1=3, row2=2
        (let ((w-q6k (make-u8vector (fx* 3 210) 0))
              (res (f32vector 10.0 20.0 30.0))
              (y-q6 (make-f32vector 3 0.0))
              (y-q6r (make-f32vector 3 0.0))
              (top-ids (make-u32vector 2 0))
              (top-vals (make-f32vector 2 0.0))
              (top-cap (make-f32vector 2 0.0))
              (sp-vals (make-f32vector 2 0.0))
              (sp-cap (make-f32vector 2 0.0)))
          (for-each
            (lambda (row-sc)
              (let* ((row (car row-sc))
                     (sc  (cdr row-sc))
                     (off (fx* row 210)))
                ;; Set ql=1, qh=0xFF -> q = (1 | (3<<4)) - 32 = 49 - 32 = +17 -> strictly positive!
                (do ((i 0 (fx+ i 1))) ((fx>= i 128)) (u8vector-set! w-q6k (fx+ off i) #x11))
                (do ((i 0 (fx+ i 1))) ((fx>= i 64)) (u8vector-set! w-q6k (fx+ off (fx+ 128 i)) #xFF))
                (do ((i 0 (fx+ i 1))) ((fx>= i 16)) (u8vector-set! w-q6k (fx+ off (fx+ 192 i)) sc))
                (%put-u16-le! w-q6k (fx+ off 208) #x3C00)))
            '((0 . 1) (1 . 3) (2 . 2)))
          (check (simd-gemm-q6k-prepacked-range! packed 1 w-q6k 3 k 0 3 0 #f y-q6) => 1)
          (check (simd-gemm-q6k-prepacked-range! packed 1 w-q6k 3 k 0 3 0 res y-q6r) => 1)
          (check (%approx? (fl- (f32vector-ref y-q6r 0) (f32vector-ref y-q6 0)) 10.0 0.01) => #t)
          (check (fl> (f32vector-ref y-q6 1) (f32vector-ref y-q6 2)) => #t)
          (check (fl> (f32vector-ref y-q6 2) (f32vector-ref y-q6 0)) => #t)
          ;; LM-head stream top-2: raw & softcap
          (check (simd-lmhead-q6k-stream-topk-range! packed 1 w-q6k 3 k 0 3 2 0.0 0 top-ids top-vals) => 1)
          (check (u32vector-ref top-ids 0) => 1)
          (check (u32vector-ref top-ids 1) => 2)
          (check (simd-lmhead-q6k-stream-topk-range! packed 1 w-q6k 3 k 0 3 2 2.0 0 top-ids top-cap) => 1)
          (check (fl<= (f32vector-ref top-cap 0) 2.0) => #t)
          ;; LM-head sparse rows: raw & softcap
          (check (simd-lmhead-q6k-sparse-rows-range! packed 1 w-q6k 3 k (u32vector 2 0) 0 2 2 0.0 0 sp-vals) => 1)
          (check (%approx? (f32vector-ref sp-vals 0) (f32vector-ref y-q6 2) 0.01) => #t)
          (check (simd-lmhead-q6k-sparse-rows-range! packed 1 w-q6k 3 k (u32vector 2 0) 0 2 2 2.0 0 sp-cap) => 1)
          (check (fl<= (f32vector-ref sp-cap 0) 2.0) => #t)))
      ;; RMSNorm-to-Q8 range isolation + 2-block (k=64) scale boundary check (kills fxmin->fxmax in both RMSNorm & unpack!)
      (let* ((k 64)
             (x2 (make-f32vector 128 1.0))
             (w  (make-f32vector 64 1.0))
             (dst (make-u8vector (simd-q8-prepack-bytes 2 k) 0))
             (w-q8 (make-u8vector 68 0))
             (y-q8 (make-f32vector 2 0.0)))
        ;; Row 1 block 0 = 1.0, block 1 = 10.0 so per-block amax differs 10x!
        (do ((j 32 (fx+ j 1))) ((fx>= j 64))
          (f32vector-set! x2 (fx+ 64 j) 10.0))
        (check (simd-rmsnorm-to-q8-prepack-range! x2 w 2 k 1e-6 1 2 dst) => 1)
        ;; Row 0 untouched; Row 1 block 0 element 0 MUST quantize to 127 (its own block amax, NOT block 1's 10x amax!)
        (check (u8vector-ref dst 4) => 0)
        (check (u8vector-ref dst (fx+ 72 4)) => 127)
        ;; Also unpack multi-block k=64 through Q8 GEMM to verify block boundary k1 = fxmin(k, k0+32)
        (%put-u16-le! w-q8 0 #x3C00)
        (%put-u16-le! w-q8 34 #x3C00)
        (do ((j 0 (fx+ j 1))) ((fx>= j 32))
          (u8vector-set! w-q8 (fx+ 2 j) 1)
          (u8vector-set! w-q8 (fx+ 36 j) 1))
        (check (simd-gemm-q8-prepacked-range! dst 2 w-q8 1 k 0 1 0 y-q8) => 1)
        (check (%approx? (f32vector-ref y-q8 0) 0.0 1e-4) => #t)
        (check (fl> (f32vector-ref y-q8 1) 40.0) => #t))
      ;; Tail-block non-multiple-of-32 unpack check (k=33): kills fxmin->fxmax in %unpack-q8-row-f32!
      (let* ((k-odd 33)
             (x-odd (make-f32vector k-odd 1.0))
             (p-odd (make-u8vector (simd-q8-prepack-bytes 1 k-odd) 0))
             (w-odd (make-u8vector 34 0))
             (y-odd (make-f32vector 1 0.0)))
        (simd-q8-prepack-acts! x-odd 1 k-odd 0 p-odd)
        (%put-u16-le! w-odd 0 #x3C00)
        (do ((j 0 (fx+ j 1))) ((fx>= j 32)) (u8vector-set! w-odd (fx+ 2 j) 1))
        (check (simd-gemm-q8-prepacked-range! p-odd 1 w-odd 1 k-odd 0 1 0 y-odd) => 1)
        (check (%approx? (f32vector-ref y-odd 0) 32.0 0.05) => #t)))

    (test-case "gdn-chunked-wy-eval-commit-and-fused-head-isolation"
      ;; nh=2, chunk-c=2, accept-m=1, dk=2, dv=2 -> only head 0 updated!
      (let* ((s (f32vector 1.0 0.0 0.0 1.0   5.0 5.0 5.0 5.0))
             (q (f32vector 1.0 0.0 0.0 1.0   1.0 1.0 1.0 1.0))
             (k (f32vector 1.0 0.0 0.0 1.0   1.0 1.0 1.0 1.0))
             (v (f32vector 2.0 1.0 1.0 2.0   0.0 0.0 0.0 0.0))
             (al (f32vector 0.5 0.5  0.5 0.5))
             (be (f32vector 1.0 1.0  1.0 1.0))
             (out-d (make-f32vector 8 0.0))
             (out-y (make-f32vector 8 0.0)))
        (check (simd-gdn-wy-fused-heads-range! s q k v al be 2 0 1 2 1 2 2 out-d out-y) => 1)
        ;; Step t=0 head 0: a*S = [[0.5,0],[0,0.5]], sk=[0.5,0], delta=1*(v-sk)=[1.5,1.0]
        ;; S_after_t0 = [[0.5+1.5, 0+1.0], [0, 0.5]] = [[2.0, 1.0], [0.0, 0.5]]
        ;; y_t0 = S_after_t0^T * [1,0] = [2.0, 1.0]
        (check (%approx? (f32vector-ref out-d 0) 1.5 1e-4) => #t)
        (check (%approx? (f32vector-ref out-d 1) 1.0 1e-4) => #t)
        (check (%approx? (f32vector-ref out-y 0) 2.0 1e-4) => #t)
        (check (%approx? (f32vector-ref out-y 1) 1.0 1e-4) => #t)
        ;; Committed state S (accept-m=1) equals S_after_t0 on head 0, untouched 5.0 on head 1!
        (check (%approx? (f32vector-ref s 0) 2.0 1e-4) => #t)
        (check (%approx? (f32vector-ref s 1) 1.0 1e-4) => #t)
        (check (%approx? (f32vector-ref s 3) 0.5 1e-4) => #t)
        (check (%approx? (f32vector-ref s 4) 5.0 1e-4) => #t)))))
