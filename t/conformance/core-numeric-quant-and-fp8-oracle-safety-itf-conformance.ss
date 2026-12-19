;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/oracles/core-oracles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/oracles/core-oracles)

(include "conformance-funflow-runner.ss")

(def (%vec-l2-sq (v : :vector))
  (let ((n (vector-length v)))
    (let lp ((i 0) (acc 0.0))
      (if (fx= i n) acc
        (let ((x (vector-ref v i)))
          (lp (fx+ i 1) (+ acc (* x x))))))))

(def (%approx= a b tol)
  (and (finite? a) (finite? b) (<= (abs (- a b)) tol)))

(.def (CoreNumericQuantFp8OracleSpec. @ ConformanceFunflowSpec.)
  target-name:          "core-numeric-quant-and-fp8-oracle-safety"
  source-path:          "models/oracles/core-oracles.ss"
  boundary-probe-id:    "core-numeric-quant-and-fp8-oracle-safety:rmsnorm-rope-mxfp4-f16-fp8-q8-and-2d-bounds"
  concurrency-probe-id: "core-numeric-quant-and-fp8-oracle-safety:concurrent-8thread-quant-rope-and-fp8-storm"
  attack-probe-id:      "core-numeric-quant-and-fp8-oracle-safety:attack:nan-logit-negative-eps-or-oob-fp8-scale-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((hd (cf-jint (cf-jref st "headDim")))
          (rd (cf-jint (cf-jref st "ropeDim")))
          (sc (cf-jint (cf-jref st "scaleCols")))
          (ci (cf-jint (cf-jref st "colIdx")))
          (bc (cf-jint (cf-jref st "blockCol")))
          (fi (cf-jref st "finiteInputs")))
      (cf-assert-true! "trace-hd-ge2" (fx>= hd 2))
      (cf-assert-true! "trace-rd-valid" (and (fx>= rd 0) (fx<= rd hd) (fx= (fxand rd 1) 0)))
      (cf-assert-true! "trace-col-in-bounds" (and (fx>= ci 0) (fx< (fxquotient ci bc) sc)))
      (cf-assert-true! "trace-finite" (eq? fi #t))
      (let* ((v (make-vector hd 1.0))
             (rn (oracle-rope-neox-f32 v rd 3 10000.0))
             (ri (oracle-rope-interleaved-f32 v rd 3 10000.0))
             (idx (oracle-fp8-2d-scale-index 0 ci 4 bc sc)))
        (cf-assert-true! "trace-neox-norm" (%approx= (%vec-l2-sq rn) (%vec-l2-sq v) 1e-6))
        (cf-assert-true! "trace-inter-norm" (%approx= (%vec-l2-sq ri) (%vec-l2-sq v) 1e-6))
        (cf-assert-true! "trace-idx-valid" (and (fx>= idx 0) (fx< idx sc))))))

  boundary-check!:
  (lambda ()
    ;; 1. RMSNorm, SwiGLU, Softmax exact checks & fail-closed hardening
    (let ((y (oracle-rmsnorm-f32 '#(3.0 4.0) '#(1.0 2.0) 0.0)))
      (cf-assert-true! "rmsnorm-val0" (%approx= (vector-ref y 0) (/ 3.0 (sqrt 12.5)) 1e-6))
      (cf-assert-true! "rmsnorm-val1" (%approx= (vector-ref y 1) (/ 8.0 (sqrt 12.5)) 1e-6)))
    (cf-assert-true! "rmsnorm-rejects-empty" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#() '#() 1e-5))))
    (cf-assert-true! "rmsnorm-rejects-mismatch" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#(1.0) '#(1.0 2.0) 1e-5))))
    (cf-assert-true! "rmsnorm-rejects-neg-eps" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#(1.0) '#(1.0) -1e-5))))
    (cf-assert-true! "rmsnorm-rejects-nan-eps" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#(1.0) '#(1.0) +nan.0))))
    (cf-assert-true! "rmsnorm-rejects-nan-x" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 (vector +nan.0) '#(1.0) 1e-5))))
    (cf-assert-true! "rmsnorm-rejects-zero-denom" (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#(0.0 0.0) '#(1.0 1.0) 0.0))))

    (let ((sw (oracle-swiglu-f32 '#(0.0 2.0 -2.0) '#(3.0 1.0 4.0))))
      (cf-assert-true! "swiglu-0" (%approx= (vector-ref sw 0) 0.0 1e-9))
      (cf-assert-true! "swiglu-pos" (> (vector-ref sw 1) 1.5))
      (cf-assert-true! "swiglu-neg" (< (vector-ref sw 2) 0.0)))
    (cf-assert-true! "swiglu-rejects-mismatch" (cf-rejects-error? (lambda () (oracle-swiglu-f32 '#(1.0) '#(1.0 2.0)))))
    (cf-assert-true! "swiglu-rejects-nan" (cf-rejects-error? (lambda () (oracle-swiglu-f32 (vector +nan.0) '#(1.0)))))

    (let ((sm1 (oracle-softmax-f32 '#(1.0 2.0 3.0)))
          (sm2 (oracle-softmax-f32 '#(1001.0 1002.0 1003.0))))
      (cf-assert-true! "softmax-sum1" (%approx= (+ (vector-ref sm1 0) (vector-ref sm1 1) (vector-ref sm1 2)) 1.0 1e-9))
      (cf-assert-true! "softmax-shift-inv" (%approx= (vector-ref sm1 2) (vector-ref sm2 2) 1e-9))
      (cf-assert-true! "softmax-mono" (< (vector-ref sm1 0) (vector-ref sm1 2))))
    (cf-assert-true! "softmax-rejects-empty" (cf-rejects-error? (lambda () (oracle-softmax-f32 '#()))))
    (cf-assert-true! "softmax-rejects-nan" (cf-rejects-error? (lambda () (oracle-softmax-f32 (vector 1.0 +nan.0)))))
    (cf-assert-true! "softmax-rejects-inf" (cf-rejects-error? (lambda () (oracle-softmax-f32 (vector 1.0 +inf.0)))))

    ;; 2. RoPE NeoX & Interleaved
    (let* ((v '#(1.0 -2.0 3.0 0.5 7.0 -4.0))
           (rn0 (oracle-rope-neox-f32 v 4 0 10000.0))
           (rn5 (oracle-rope-neox-f32 v 4 5 10000.0))
           (ri5 (oracle-rope-interleaved-f32 v 4 5 10000.0)))
      (cf-assert-true! "rope-pos0-id" (%approx= (vector-ref rn0 0) 1.0 1e-9))
      (cf-assert-true! "rope-neox-tail" (= (vector-ref rn5 5) -4.0))
      (cf-assert-true! "rope-inter-tail" (= (vector-ref ri5 4) 7.0))
      (cf-assert-true! "rope-neox-norm" (%approx= (%vec-l2-sq rn5) (%vec-l2-sq v) 1e-6))
      (cf-assert-true! "rope-inter-norm" (%approx= (%vec-l2-sq ri5) (%vec-l2-sq v) 1e-6)))
    (cf-assert-true! "rope-neox-rejects-odd" (cf-rejects-error? (lambda () (oracle-rope-neox-f32 '#(1.0 2.0 3.0 4.0) 3 1 10000.0))))
    (cf-assert-true! "rope-neox-rejects-theta0" (cf-rejects-error? (lambda () (oracle-rope-neox-f32 '#(1.0 2.0) 2 1 0.0))))
    (cf-assert-true! "rope-inter-rejects-neg-theta" (cf-rejects-error? (lambda () (oracle-rope-interleaved-f32 '#(1.0 2.0) 2 1 -10.0))))
    (cf-assert-true! "rope-inter-rejects-nan-vec" (cf-rejects-error? (lambda () (oracle-rope-interleaved-f32 (vector 1.0 +nan.0) 2 1 10000.0))))

    ;; 3. MXFP4, FP16, FP8 E4M3FN, Q8_0 roundtrips
    (cf-assert-true! "e8m0-127" (= (oracle-e8m0-to-f32 127) 1.0))
    (cf-assert-true! "e8m0-255-zero" (= (oracle-e8m0-to-f32 255) 0.0))
    (cf-assert-eq! "mxfp4-pack-nan" (oracle-mxfp4-pack-e2m1 +nan.0) 0)
    (cf-assert-eq! "mxfp4-pack-neg6" (oracle-mxfp4-pack-e2m1 -6.0) 15)
    (let* ((z32 (make-vector 32 0.0))
           (bz  (oracle-mxfp4-quantize-block z32))
           (x32 (make-vector 32 0.0)))
      (cf-assert-eq! "mxfp4-zero-exp" (vector-ref bz 0) 127)
      (vector-set! x32 0 3.0)
      (vector-set! x32 16 -6.0)
      (let* ((q (oracle-mxfp4-quantize-block x32))
             (d (oracle-mxfp4-dequant-block q)))
        (cf-assert-true! "mxfp4-rt-0" (%approx= (vector-ref d 0) 3.0 0.5))
        (cf-assert-true! "mxfp4-rt-16" (%approx= (vector-ref d 16) -6.0 0.5))))
    (cf-assert-true! "mxfp4-q-bad-len" (cf-rejects-error? (lambda () (oracle-mxfp4-quantize-block '#(1.0)))))
    (cf-assert-true! "mxfp4-d-bad-len" (cf-rejects-error? (lambda () (oracle-mxfp4-dequant-block '#(1)))))

    (cf-assert-eq! "f16-pack-1" (oracle-f16-pack 1.0) #x3c00)
    (cf-assert-true! "f16-to-f32-1" (= (oracle-f16-to-f32 #x3c00) 1.0))
    (cf-assert-eq! "f16-pack-nan" (oracle-f16-pack +nan.0) #x7e00)
    (cf-assert-eq! "f16-pack-ovf" (oracle-f16-pack 100000.0) #x7bff)
    (cf-assert-eq! "f16-pack-inf" (oracle-f16-pack +inf.0) #x7c00)
    (cf-assert-true! "f16-subnormal" (> (oracle-f16-to-f32 1) 0.0))
    (cf-assert-true! "fp8-nan" (nan? (oracle-fp8-e4m3-to-f32 #x7f)))
    (cf-assert-eq! "fp8-pack-nan" (oracle-fp8-e4m3-pack +nan.0) #x7f)
    (cf-assert-eq! "fp8-pack-clamp" (oracle-fp8-e4m3-pack 999.0) #x7e)
    (cf-assert-true! "fp8-rt-1.5" (%approx= (oracle-fp8-e4m3-to-f32 (oracle-fp8-e4m3-pack -1.5)) -1.5 1e-6))

    (let ((x32 (make-vector 32 0.0)))
      (vector-set! x32 0 12.7)
      (vector-set! x32 31 -6.35)
      (let* ((q8 (oracle-q8-0-quantize-block x32))
             (d8 (oracle-q8-0-dequant-block q8)))
        (cf-assert-true! "q8-rt-0" (%approx= (vector-ref d8 0) 12.7 0.2))
        (cf-assert-true! "q8-rt-31" (%approx= (vector-ref d8 31) -6.35 0.2))))
    (cf-assert-true! "q8-q-bad-len" (cf-rejects-error? (lambda () (oracle-q8-0-quantize-block '#(1.0)))))
    (cf-assert-true! "q8-d-bad-len" (cf-rejects-error? (lambda () (oracle-q8-0-dequant-block '#(1)))))

    ;; 4. 2D block-scaled FP8 index, GCD refinement, and matvec bounds hardening
    (cf-assert-eq! "fp8-idx-ok" (oracle-fp8-2d-scale-index 5 6 4 4 2) 3)
    (cf-assert-true! "fp8-idx-rejects-oob-col" (cf-rejects-error? (lambda () (oracle-fp8-2d-scale-index 0 8 4 4 2))))
    (cf-assert-true! "fp8-idx-rejects-neg" (cf-rejects-error? (lambda () (oracle-fp8-2d-scale-index -1 0 4 4 2))))
    (let-values (((g ref) (oracle-fp8-2d-gcd-refine-scales '#(2.0 3.0 4.0 5.0) 1 192 128 2)))
      (cf-assert-eq! "gcd-64" g 64)
      (cf-assert-eq! "gcd-len" (vector-length ref) 6)
      (cf-assert-true! "gcd-val0" (= (vector-ref ref 0) 2.0))
      (cf-assert-true! "gcd-val4" (= (vector-ref ref 4) 4.0)))
    (cf-assert-true! "gcd-rejects-short" (cf-rejects-error? (lambda () (oracle-fp8-2d-gcd-refine-scales '#(1.0) 1 192 128 2))))
    (cf-assert-true! "gcd-rejects-nan" (cf-rejects-error? (lambda () (oracle-fp8-2d-gcd-refine-scales (vector +nan.0 1.0 1.0 1.0) 1 192 128 2))))

    (let* ((w1 (oracle-fp8-e4m3-pack 1.0))
           (w2 (oracle-fp8-e4m3-pack 2.0))
           (mv (oracle-fp8-2d-block-matvec-f32 (vector w1 w2 w2 w1) '#(2.0 3.0) '#(1.0 4.0) 2 2 1 2)))
      (cf-assert-true! "mv-row0" (%approx= (vector-ref mv 0) 18.0 1e-6))
      (cf-assert-true! "mv-row1" (%approx= (vector-ref mv 1) 18.0 1e-6)))
    (cf-assert-true! "mv-rejects-short-scales"
      (cf-rejects-error? (lambda () (oracle-fp8-2d-block-matvec-f32 '#(0 0 0 0) '#(1.0) '#(1.0 1.0) 2 2 1 2))))
    (cf-assert-true! "mv-rejects-nan-x"
      (cf-rejects-error? (lambda () (oracle-fp8-2d-block-matvec-f32 '#(0 0 0 0) '#(1.0 1.0) (vector +nan.0 1.0) 2 2 1 2)))))

  properties:
  (list
    (cf-property 'softmax-simplex-conservation
      (gen-fixnum-range -20 20)
      (lambda (_spec k)
        (let* ((s (exact->inexact k))
               (p (oracle-softmax-f32 (vector s (+ s 1.0) (- s 1.0)))))
          (%approx= (+ (vector-ref p 0) (vector-ref p 1) (vector-ref p 2)) 1.0 1e-9)))
      trials: 32 seed: 31301)
    (cf-property 'f16-exact-integer-roundtrip
      (gen-fixnum-range -200 200)
      (lambda (_spec n)
        (= (oracle-f16-to-f32 (oracle-f16-pack (exact->inexact n))) (exact->inexact n)))
      trials: 32 seed: 31302))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((v (vector (exact->inexact (fx+ tid 1)) (exact->inexact (fx+ iter 1)) -1.5 2.5))
           (rn (oracle-rope-neox-f32 v 4 (fx+ tid iter) 10000.0))
           (sm (oracle-softmax-f32 v))
           (h  (oracle-f16-pack (exact->inexact (fx+ tid iter)))))
      (cf-assert-true! "conc-rope-norm" (%approx= (%vec-l2-sq rn) (%vec-l2-sq v) 1e-6))
      (cf-assert-true! "conc-softmax-ok" (%approx= (+ (vector-ref sm 0) (vector-ref sm 1) (vector-ref sm 2) (vector-ref sm 3)) 1.0 1e-9))
      (cf-assert-true! "conc-f16-ok" (= (oracle-f16-to-f32 h) (exact->inexact (fx+ tid iter))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((hd (cf-jint (cf-jref final-st "headDim")))
          (rd (cf-jint (cf-jref final-st "ropeDim")))
          (ci (cf-jint (cf-jref final-st "colIdx")))
          (sc (cf-jint (cf-jref final-st "scaleCols")))
          (bc (cf-jint (cf-jref final-st "blockCol")))
          (fi (cf-jref final-st "finiteInputs")))
      (and (or (fx> rd hd) (fx>= (fxquotient ci bc) sc) (not fi))
           (cf-rejects-error? (lambda () (oracle-softmax-f32 (vector 1.0 +nan.0))))
           (cf-rejects-error? (lambda () (oracle-rmsnorm-f32 '#(1.0) '#(1.0) -1e-5)))
           (cf-rejects-error? (lambda () (oracle-fp8-2d-scale-index 0 ci 4 bc sc)))))))

(def (main . args)
  (conformance-funflow-main! CoreNumericQuantFp8OracleSpec. args))
