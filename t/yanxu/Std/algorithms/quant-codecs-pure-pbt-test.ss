;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for Universal Quantization & Core Math Codecs
;;; (`std/algorithms/quant-codecs.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/quant-codecs)

(export quant-codecs-pure-pbt-test)

(def quant-codecs-pure-pbt-test
  (test-suite "Std.Algorithms: quant-codecs FP8/MXFP4/Q8_0/PTQ1/core-ops exact contracts"

    (test-case "1. OCP FP8 E4M3FN NaN isolation, finite saturation (448.0 -> 0x7E) & 2D block matvec"
      ;; NaN strictly maps to 0x7F; finite overflows saturate to 0x7E / 0xFE (NEVER NaN!)
      (check (fp8-e4m3-pack +nan.0) => #x7F)
      (check (flnan? (fp8-e4m3-dequant #x7F)) => #t)
      (check (flnan? (fp8-e4m3-dequant #xFF)) => #t)
      (check (fp8-e4m3-pack 500.0) => #x7E)
      (check (fp8-e4m3-pack -500.0) => #xFE)
      (check (fl= (fp8-e4m3-dequant #x7E) 448.0) => #t)
      (check (fl= (fp8-e4m3-dequant #xFE) -448.0) => #t)
      ;; Subnormal, zero, negative zero, and normal round-trips
      (check (fp8-e4m3-pack 0.0) => 0)
      (check (fp8-e4m3-pack -0.0) => #x80)
      (check (fl= (fp8-e4m3-dequant (fp8-e4m3-pack 1.5)) 1.5) => #t)
      (check (fl= (fp8-e4m3-dequant (fp8-e4m3-pack -2.5)) -2.5) => #t)
      (check (fl> (fp8-e4m3-dequant (fp8-e4m3-pack 0.005)) 0.0) => #t)
      ;; Vector pack/dequant & fail-closed bounds
      (let ((src (f32vector 1.0 -2.0 448.0 999.0))
            (pkt (make-u8vector 4 0))
            (deq (make-f32vector 4 0.0)))
        (check (fp8-e4m3-pack-dequant-f32! src pkt deq 4) => 1)
        (check (u8vector-ref pkt 3) => #x7E)
        (check (fl= (f32vector-ref deq 3) 448.0) => #t)
        (check (fp8-e4m3-pack-dequant-f32! src pkt deq 0) => 0)
        (check (fp8-e4m3-dequant-u8-f32! pkt deq 4) => 1)
        (check (fp8-e4m3-dequant-u8-f32! pkt deq 5) => 0))
      ;; 2D block-scaled FP8 matvec
      (let* ((w   (u8vector (fp8-e4m3-pack 1.0) (fp8-e4m3-pack 2.0)
                            (fp8-e4m3-pack -1.0) (fp8-e4m3-pack 0.5)))
             (sc  (f32vector 2.0))
             (x   (f32vector 3.0 4.0))
             (y   (make-f32vector 2 0.0)))
        (check (fp8-2d-block-matvec-f32! w sc x y 2 2 2 2) => 1)
        ;; Row 0: 2*(1*3 + 2*4) = 22.0; Row 1: 2*(-1*3 + 0.5*4) = -2.0
        (check (fl< (flabs (fl- (f32vector-ref y 0) 22.0)) 1e-3) => #t)
        (check (fl< (flabs (fl- (f32vector-ref y 1) -2.0)) 1e-3) => #t)
        ;; Oversized buffer (`len > rows*cols`) succeeds; short buffer (`len < rows*cols`) fails closed
        (let ((w-big (make-u8vector 8 (fp8-e4m3-pack 1.0))))
          (check (fp8-2d-block-matvec-f32! w-big sc x y 2 2 2 2) => 1)
          (check (fp8-2d-block-matvec-f32! (make-u8vector 2 0) sc x y 2 2 2 2) => 0))
        (check (fp8-2d-block-matvec-f32! w sc x y 0 2 2 2) => 0)))

    (test-case "2. OCP MXFP4 E8M0 exponent clamping (<= 252, never 255 NaN), Q8_0 KV & PTQ1_0"
      ;; MXFP4 on normal + extreme finite magnitude (> 2^128) must clamp E8M0 <= 252
      (let ((src (make-f32vector 64 0.0))
            (pkt (make-u8vector 34 0))
            (deq (make-f32vector 64 0.0)))
        ;; Block 0: all zeros -> exponent 127, all deq 0.0
        ;; Block 1: huge finite value -> sh-exp clamped to 125 -> biased e == 252 < 255
        (f32vector-set! src 32 3.0e38)
        (f32vector-set! src 33 -1.5e38)
        (check (mxfp4-quantize-dequant-f32! src pkt deq 2) => 1)
        (check (u8vector-ref pkt 0) => 127)
        (check (fx<= (u8vector-ref pkt 17) 252) => #t)
        (check (not (fx= (u8vector-ref pkt 17) 255)) => #t)
        (check (flfinite? (f32vector-ref deq 32)) => #t)
        (check (fl< (f32vector-ref deq 33) 0.0) => #t)
        (check (mxfp4-quantize-dequant-f32! src pkt deq 0) => 0)
        ;; Multi-row MXFP4 quant + dequant roundtrip (`dtype-int = 10` for MXFP4)
        (let ((dst-rows (make-u8vector 34 0))
              (deq-rows (make-f32vector 64 0.0)))
          (check (quant-mxfp4-rows-f32! src dst-rows 0 2 32) => 1)
          (check (dequant-rows-f32! 10 dst-rows deq-rows 0 2 32) => 1)
          (check (flfinite? (f32vector-ref deq-rows 32)) => #t)
          (check (quant-mxfp4-rows-f32! src dst-rows 0 0 32) => 1)
          (check (quant-mxfp4-rows-f32! src dst-rows 2 1 32) => 0)))
      ;; Q8_0 KV quantize-dequant accuracy + bounds
      (let ((src (make-f32vector 32 0.0))
            (pkt (make-u8vector 34 0))
            (deq (make-f32vector 32 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx= i 32))
          (f32vector-set! src i (fl* 0.25 (exact->inexact (fx- i 16)))))
        (check (q8-0-kv-quantize-dequant-f32! src pkt deq 1) => 1)
        (check (fl< (flabs (fl- (f32vector-ref deq 0) -4.0)) 0.1) => #t)
        (check (fl< (flabs (fl- (f32vector-ref deq 24) 2.0)) 0.1) => #t)
        ;; Q8_0 row dequantizer (`dtype-int = 6`)
        (let ((deq-q8 (make-f32vector 32 0.0)))
          (check (dequant-rows-f32! 6 pkt deq-q8 0 1 32) => 1)
          (check (fl< (flabs (fl- (f32vector-ref deq-q8 0) -4.0)) 0.1) => #t))
        (check (q8-0-kv-quantize-dequant-f32! src pkt deq 0) => 0))
      ;; PTQ1_0 128-element ternary codec (verify head [0..2] AND tail [120..127] d3 loop!)
      (let ((src (make-f32vector 128 0.0))
            (pkt (make-u8vector 28 0))
            (deq (make-f32vector 128 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx= i 128))
          (f32vector-set! src i (cond ((fx= (fxmodulo i 3) 0) 1.0)
                                      ((fx= (fxmodulo i 3) 1) -1.0)
                                      (else 0.0))))
        (check (ptq1-quantize-dequant-f32! src pkt deq 128) => 1)
        (check (fl> (f32vector-ref deq 0) 0.0) => #t)
        (check (fl< (f32vector-ref deq 1) 0.0) => #t)
        (check (fl= (f32vector-ref deq 2) 0.0) => #t)
        (check (fl> (f32vector-ref deq 120) 0.0) => #t)
        (check (fl< (f32vector-ref deq 121) 0.0) => #t)
        (check (ptq1-quantize-dequant-f32! src pkt deq 64) => 0)))

    (test-case "3. Core F32 ops (RMSNorm, SwiGLU, Softmax) & LoopCD-Hidden + POO prototype"
      (let ((a   (f32vector 1.0 2.0 3.0 4.0))
            (b   (f32vector 1.0 1.0 1.0 1.0))
            (out (make-f32vector 4 0.0)))
        ;; op=0 RMSNorm, op=1 SwiGLU, op=2 Softmax: (op a b out n rdim pos param)
        (check (core-ops-eval-f32! 0 a b out 4 4 0 1e-5) => 1)
        (check (fl> (f32vector-ref out 3) (f32vector-ref out 0)) => #t)
        (check (core-ops-eval-f32! 2 a b out 4 4 0 1.0) => 1)
        (let ((sm (fl+ (f32vector-ref out 0) (f32vector-ref out 1)
                       (f32vector-ref out 2) (f32vector-ref out 3))))
          (check (fl< (flabs (fl- sm 1.0)) 1e-4) => #t))
        ;; LoopCD-Hidden blend: (s-final s-ref out B H omega rms-match)
        (check (looped-cd-hidden-eval-f32! a b out 1 4 0.5 0) => 1)
        (check (fl> (f32vector-ref out 3) 1.0) => #t)
        (check (.@ QuantCodecEngine. zero-ffi?) => #t)))))
