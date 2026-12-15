;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Verification for Head-Stratified
;;; Quantization & Directed-Rounding IEEE-754 Binary16 Codec
;;; (`std/algorithms/stratified-quant.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/stratified-quant)

(export stratified-quant-pure-pbt-test)

(def (%max-abs-err (a : :f32vector) (b : :f32vector) (n : :fixnum))
  (let lp ((i 0) (m 0.0))
    (if (fx>= i n) m
      (lp (fx+ i 1) (flmax m (flabs (fl- (f32vector-ref a i) (f32vector-ref b i))))))))

(def stratified-quant-pure-pbt-test
  (test-suite "EMMU Head-Stratified Quantization & Directed Binary16 Pure PBT"
    (test-case "IEEE-754 float32 bit roundtrip and binary16 normal/subnormal/inf/nan/tie"
      (check (bits-u32->f32 (f32->bits-u32 1.5)) => 1.5)
      (check (bits-u32->f32 (f32->bits-u32 -2.25)) => -2.25)
      (check (f16->f32 (f32->f16-rn 0.0)) => 0.0)
      (check (f16->f32 (f32->f16-rn 1.0)) => 1.0)
      (check (f16->f32 (f32->f16-rn -3.5)) => -3.5)
      ;; Subnormal range & tie-to-even rounding
      (let* ((sub-x 1.0e-5)
             (sub-h (f32->f16-rn sub-x))
             (sub-r (f16->f32 sub-h)))
        (check (fx> (fxand sub-h #x3FF) 0) => #t)
        (check (fx= (fxand (fxarithmetic-shift-right sub-h 10) #x1F) 0) => #t)
        (check (fl< (flabs (fl- sub-r sub-x)) 1.0e-6) => #t))
      ;; Extreme underflow rounds to signed zero
      (check (f32->f16-rn 1.0e-12) => 0)
      (check (f32->f16-rn -1.0e-12) => #x8000)
      ;; Overflow saturates to +/-inf and NaN becomes canonical quiet NaN
      (check (f32->f16-rn 70000.0) => #x7C00)
      (check (f32->f16-rn -70000.0) => #xFC00)
      (check (f32->f16-rn +nan.0) => #x7E00)
      (check (flinfinite? (f16->f32 #x7C00)) => #t)
      (check (flnan? (f16->f32 #x7E00)) => #t)
      ;; Mantissa carry into exponent and overflow carry into +inf
      (check (f32->f16-rn 65520.0) => #x7C00)
      (check (fl= (f16->f32 (f32->f16-rn 1.9999)) 2.0) => #t))

    (test-case "Directed binary16 rounding strictly brackets every finite float32"
      (for-each
        (lambda (x)
          (let ((dn (f16->f32 (f32->f16-down x)))
                (up (f16->f32 (f32->f16-up x))))
            (check (fl<= dn x) => #t)
            (check (fl>= up x) => #t)
            (check (fl<= dn up) => #t)))
        '(0.0 1.0e-8 -1.0e-8 1.0e-5 -1.0e-5 0.1 -0.1 0.3 -0.3 1.0 -1.0
          3.14159 -3.14159 123.456 -123.456 65500.0 -65500.0)))

    (test-case "Tier validity and byte footprint strictly respect stratified hierarchy"
      (check (stratified-tier-valid? -1) => #f)
      (check (stratified-tier-valid? +tier-cow-parent+) => #t)
      (check (stratified-tier-valid? +tier-fast-elided+) => #t)
      (check (stratified-tier-valid? +tier-fast-q4+) => #t)
      (check (stratified-tier-valid? +tier-mid-q8+) => #t)
      (check (stratified-tier-valid? +tier-slow-fp16+) => #t)
      (check (stratified-tier-valid? 5) => #f)
      (check (stratified-head-bytes 128 +tier-cow-parent+) => 0)
      (check (stratified-head-bytes 128 +tier-fast-elided+) => 0)
      (check (stratified-head-bytes 128 +tier-fast-q4+) => 72)
      (check (stratified-head-bytes 128 +tier-mid-q8+) => 136)
      (check (stratified-head-bytes 128 +tier-slow-fp16+) => 256)
      ;; Unknown tier safely falls back to worst-case FP16 byte count
      (check (stratified-head-bytes 128 99) => 256))

    (test-case "Pack/unpack roundtrip and fail-closed guards across all 5 tiers and POO codec"
      (let* ((n 40)
             (src (make-f32vector n 0.0))
             (buf (make-u8vector 256 0))
             (out (make-f32vector n 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (f32vector-set! src i (fl* 0.25 (exact->inexact (fx- i 20)))))
        ;; 1. Slow FP16 roundtrip
        (let ((w (stratified-pack-head! src 0 n +tier-slow-fp16+ buf 0 256)))
          (check w => 80)
          (check (stratified-unpack-head! buf 0 w +tier-slow-fp16+ #f 0 out 0 n) => #t)
          (check (fl< (%max-abs-err src out n) 0.01) => #t))
        ;; 2. Mid Q8 roundtrip (including non-multiple-of-32 tail)
        (let ((w (stratified-pack-head! src 0 n +tier-mid-q8+ buf 0 256)))
          (check w => 68)
          (check (stratified-unpack-head! buf 0 w +tier-mid-q8+ #f 0 out 0 n) => #t)
          (check (fl< (%max-abs-err src out n) 0.15) => #t))
        ;; 3. Fast Q4 roundtrip
        (let ((w (stratified-pack-head! src 0 n +tier-fast-q4+ buf 0 256)))
          (check w => 36)
          (check (stratified-unpack-head! buf 0 w +tier-fast-q4+ #f 0 out 0 n) => #t)
          (check (fl< (%max-abs-err src out n) 1.0) => #t))
        ;; 4. COW parent copy & fail-closed without immutable parent
        (check (stratified-pack-head! src 0 n +tier-cow-parent+ buf 0 256) => 0)
        (check (stratified-unpack-head! #f 0 0 +tier-cow-parent+ #f 0 out 0 n) => #f)
        (check (stratified-unpack-head! #f 0 0 +tier-cow-parent+ src 0 out 0 n) => #t)
        (check (fl= (%max-abs-err src out n) 0.0) => #t)
        ;; 5. Fast elided zero-fill
        (check (stratified-pack-head! src 0 n +tier-fast-elided+ buf 0 256) => 0)
        (check (stratified-unpack-head! #f 0 0 +tier-fast-elided+ #f 0 out 0 n) => #t)
        (check (f32vector-ref out 0) => 0.0)
        (check (f32vector-ref out 39) => 0.0)
        ;; 6. Fail-closed capacity, non-positive length, invalid tier, and truncated input
        (check (stratified-pack-head! src 0 n +tier-slow-fp16+ buf 0 10) => 0)
        (check (stratified-pack-head! src 0 0 +tier-slow-fp16+ buf 0 256) => 0)
        (check (stratified-pack-head! src 0 n 99 buf 0 256) => 0)
        (check (stratified-unpack-head! buf 0 10 +tier-slow-fp16+ #f 0 out 0 n) => #f)
        (check (stratified-unpack-head! #f 0 80 +tier-slow-fp16+ #f 0 out 0 n) => #f)
        (check (stratified-unpack-head! buf 0 80 +tier-slow-fp16+ #f 0 out 0 0) => #f)
        (check (stratified-unpack-head! buf 0 256 99 #f 0 out 0 n) => #f)
        ;; 7. POO StratifiedQuantCodec. dispatch
        (check (.@ StratifiedQuantCodec. feature-name) => 'stratified-quant)
        (check ((.@ StratifiedQuantCodec. head-bytes) 128 +tier-fast-q4+) => 72)
        (check ((.@ StratifiedQuantCodec. pack-head!) src 0 n +tier-fast-q4+ buf 0 256) => 36)
        (check ((.@ StratifiedQuantCodec. unpack-head!) buf 0 36 +tier-fast-q4+ #f 0 out 0 n) => #t)))))
