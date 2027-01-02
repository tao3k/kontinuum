;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/logits-sampler.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuKvLogitsSamplerSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-logits-sampler-safety"
  source-path:          "runtime/emmu-kv/logits-sampler.ss"
  boundary-probe-id:    "runtime-emmu-kv-logits-sampler-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-logits-sampler-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Logprobs gate & effective top-N bounds
    (cf-assert-false! "need-lp-neg"  (sampler-need-logprobs? -1))
    (cf-assert-true!  "need-lp-zero" (sampler-need-logprobs? 0))
    (cf-assert-true!  "need-lp-pos"  (sampler-need-logprobs? 5))
    (cf-assert-eq! "eff-tn-neg"  (sampler-effective-top-n -3) 0)
    (cf-assert-eq! "eff-tn-zero" (sampler-effective-top-n 0) 0)
    (cf-assert-eq! "eff-tn-mid"  (sampler-effective-top-n 7) 7)
    (cf-assert-eq! "eff-tn-cap"  (sampler-effective-top-n 99) +sampler-max-top-logprobs+)

    ;; 2. NaN/Inf-proof bias clamping & FP64 param validation
    (cf-assert-false! "bias-nan"    (sampler-bias-clamp +nan.0))
    (cf-assert-false! "bias-pinf"   (sampler-bias-clamp +inf.0))
    (cf-assert-false! "bias-ninf"   (sampler-bias-clamp -inf.0))
    (cf-assert-false! "bias-int"    (sampler-bias-clamp 5))
    (cf-assert-eq! "bias-lo-clamp"  (sampler-bias-clamp -250.0) -100.0)
    (cf-assert-eq! "bias-hi-clamp"  (sampler-bias-clamp  250.0)  100.0)
    (cf-assert-eq! "bias-in-range"  (sampler-bias-clamp   12.5)   12.5)

    (cf-assert-true!  "fp-ok"       (sampler-fp-params-coherent? (f64vector 0.8 0.9 0.05 1.1 0.1 0.2)))
    (cf-assert-false! "fp-not-vec"  (sampler-fp-params-coherent? 'bad))
    (cf-assert-false! "fp-short"    (sampler-fp-params-coherent? (f64vector 0.8 0.9 0.0)))
    (cf-assert-false! "fp-neg-t"    (sampler-fp-params-coherent? (f64vector -0.1 1.0 0.0 1.0 0.0 0.0)))
    (cf-assert-false! "fp-nan-t"    (sampler-fp-params-coherent? (f64vector +nan.0 1.0 0.0 1.0 0.0 0.0)))
    (cf-assert-false! "fp-nan-tp"   (sampler-fp-params-coherent? (f64vector 0.8 +nan.0 0.0 1.0 0.0 0.0)))
    (cf-assert-false! "fp-nan-mp"   (sampler-fp-params-coherent? (f64vector 0.8 1.0 +nan.0 1.0 0.0 0.0)))
    (cf-assert-false! "fp-neg-rp"   (sampler-fp-params-coherent? (f64vector 0.8 1.0 0.0 -1.0 0.0 0.0)))
    (cf-assert-false! "fp-inf-rp"   (sampler-fp-params-coherent? (f64vector 0.8 1.0 0.0 +inf.0 0.0 0.0)))
    (cf-assert-false! "fp-nan-pp"   (sampler-fp-params-coherent? (f64vector 0.8 1.0 0.0 1.0 +nan.0 0.0)))
    (cf-assert-false! "fp-nan-frp"  (sampler-fp-params-coherent? (f64vector 0.8 1.0 0.0 1.0 0.0 +nan.0)))

    (cf-assert-true!  "lp-zero"     (sampler-logprob-valid? 0.0))
    (cf-assert-true!  "lp-neg"      (sampler-logprob-valid? -2.5))
    (cf-assert-false! "lp-pos"      (sampler-logprob-valid? 0.01))
    (cf-assert-false! "lp-nan"      (sampler-logprob-valid? +nan.0))
    (cf-assert-false! "lp-ninf"     (sampler-logprob-valid? -inf.0))

    ;; 3. Fail-closed invalid invocations -> -1
    (let ((lg (f32vector 1.0 2.0 3.0 4.0))
          (fp (f64vector 0.0 1.0 0.0 1.0 0.0 0.0))
          (mf (make-f64vector 2 9.0)))
      (cf-assert-eq! "bad-lg"   (sample-logits-ex-f32 #f 4 #f #f 0 fp 0 1 0 -1 #f #f 0 mf #f #f) -1)
      (cf-assert-eq! "mf-zero0" (f64vector-ref mf 0) 0.0)
      (cf-assert-eq! "bad-v0"   (sample-logits-ex-f32 lg 0 #f #f 0 fp 0 1 0 -1 #f #f 0 mf #f #f) -1)
      (cf-assert-eq! "bad-vbig" (sample-logits-ex-f32 lg 8 #f #f 0 fp 0 1 0 -1 #f #f 0 mf #f #f) -1)
      (cf-assert-eq! "bad-fp"   (sample-logits-ex-f32 lg 4 #f #f 0 (f64vector +nan.0 1.0 0.0 1.0 0.0 0.0) 0 1 0 -1 #f #f 0 mf #f #f) -1)
      (cf-assert-eq! "all-nan"  (sample-logits-ex-f32 (f32vector +nan.0 +inf.0) 2 #f #f 0 fp 0 1 0 -1 #f #f 0 mf #f #f) -1))

    ;; 4. Dense greedy fast path + top-N zero-CAS insertion with fast-reject & tiebreak
    (let* ((lg (f32vector 1.0 5.0 5.0 -2.0 3.0 -80.0))
           (fp (f64vector 0.0 1.0 0.0 1.0 0.0 0.0))
           (mf (make-f64vector 2 0.0))
           (ti (make-s32vector 3 -1))
           (tl (make-f64vector 3 1.0))
           (w0 (sample-logits-ex-f32 lg 6 #f #f 0 fp 0 42 0 -1 #f #f 0 mf #f #f))
           (w1 (sample-logits-ex-f32 lg 6 #f #f 0 fp 0 42 0 3 #f #f 0 mf ti tl)))
      (cf-assert-eq! "greedy-fast-win" w0 1)
      (cf-assert-eq! "greedy-topn-win" w1 1)
      (cf-assert-eq! "top0-id" (s32vector-ref ti 0) 1)
      (cf-assert-eq! "top1-id" (s32vector-ref ti 1) 2)
      (cf-assert-eq! "top2-id" (s32vector-ref ti 2) 4)
      (cf-assert-true! "mf0-valid" (sampler-logprob-valid? (f64vector-ref mf 0)))
      (cf-assert-true! "mf0-strict-neg" (fl< (f64vector-ref mf 0) -0.5))
      (cf-assert-eq! "mf1-cnt" (f64vector-ref mf 1) 3.0)
      (cf-assert-true! "tl0-valid" (sampler-logprob-valid? (f64vector-ref tl 0)))
      (cf-assert-true! "tl0-strict-neg" (fl< (f64vector-ref tl 0) -0.5))
      (cf-assert-true! "tl1-strict-neg" (fl< (f64vector-ref tl 1) -0.5)))

    ;; 5. Logit bias (NaN ignored, clamped, last-write-wins) + rep/pres/freq penalties
    (let* ((lg    (f32vector 10.0 2.0 -3.0 1.0))
           (fp    (f64vector 0.0 1.0 0.0 2.0 0.5 0.5))
           (hist  (s32vector 0 0 2 99))
           (bids  (s32vector 1 1 3 0))
           (bvals (f64vector 5.0 150.0 +nan.0 -200.0))
           (mf    (make-f64vector 2 0.0))
           (w     (sample-logits-ex-f32 lg 4 #f hist 4 fp 0 7 0 0 bids bvals 4 mf #f #f)))
      (cf-assert-eq! "bias-pen-win" w 1)
      (cf-assert-true! "bias-pen-lp" (sampler-logprob-valid? (f64vector-ref mf 0))))

    ;; 6. Bitset mask spanning low-32 & high-32 bits + stochastic top-k/top-p/min-p
    (let* ((lg (make-f32vector 40 -10.0))
           (mw (u64vector (bitwise-ior (arithmetic-shift 1 2)
                                       (arithmetic-shift 1 35))))
           (fp-st (f64vector 0.8 0.9 0.05 1.0 0.0 0.0))
           (mf (make-f64vector 2 0.0)))
      (f32vector-set! lg 2  3.0)
      (f32vector-set! lg 35 3.5)
      (let ((w-a (sample-logits-ex-f32 lg 40 mw #f 0 fp-st 2 12345 1 0 #f #f 0 mf #f #f))
            (w-b (sample-logits-ex-f32 lg 40 (list mw) #f 0 fp-st 2 12345 1 0 #f #f 0 mf #f #f)))
        (cf-assert-true! "mask-hi-lo-in" (or (fx= w-a 2) (fx= w-a 35)))
        (cf-assert-eq! "stoch-determ" w-a w-b)
        (cf-assert-true! "stoch-lp" (sampler-logprob-valid? (f64vector-ref mf 0)))))))

  state-check!:
  (lambda (st _idx)
    (let* ((t100 (cf-jint  (cf-jref st "tempX100")))
           (bc   (cf-jint  (cf-jref st "biasClamped")))
           (tn   (cf-jint  (cf-jref st "topN")))
           (fin  (cf-jbool (cf-jref st "paramsFinite")))
           (lpv  (cf-jbool (cf-jref st "logprobValid")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (fp   (f64vector (/ (exact->inexact t100) 100.0) 0.95 0.05 1.0 0.0 0.0))
           (lg   (f32vector 1.0 2.5 1.8 0.2))
           (mf   (make-f64vector 2 0.0)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-fin"       fin)
      (cf-assert-true!  "st-lpv"       lpv)
      (cf-assert-true!  "st-fp-coh"    (sampler-fp-params-coherent? fp))
      (cf-assert-eq! "st-eff-tn" (sampler-effective-top-n tn) tn)
      (cf-assert-eq! "st-bias-ok" (sampler-bias-clamp (exact->inexact bc)) (exact->inexact bc))
      (let ((tok (sample-logits-ex-f32 lg 4 #f #f 0 fp 3 99 1 tn #f #f 0 mf #f #f)))
        (cf-assert-true! "st-tok-range" (and (fx>= tok 0) (fx< tok 4)))
        (cf-assert-true! "st-mf0-ok" (sampler-logprob-valid? (f64vector-ref mf 0))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((lg (f32vector 0.5 2.0 1.5 2.0 -40.0 1.0))
           (fp (f64vector (if (fx= (fxmodulo (fx+ wid it) 2) 0) 0.0 0.7) 0.9 0.05 1.0 0.0 0.0))
           (mf (make-f64vector 2 0.0))
           (ti (make-s32vector 3 -1))
           (tl (make-f64vector 3 0.0))
           (tok (sample-logits-ex-f32 lg 6 #f #f 0 fp 3 (fx+ 100 wid) it 3 #f #f 0 mf ti tl)))
      (cf-assert-true! "w-tok-ok" (and (fx>= tok 0) (fx< tok 6)))
      (cf-assert-true! "w-lp-ok"  (sampler-logprob-valid? (f64vector-ref mf 0)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((t100 (cf-jint  (cf-jref final-st "tempX100")))
          (fin  (cf-jbool (cf-jref final-st "paramsFinite"))))
      (cf-assert-false! "attack-nan-bias-blocked" (sampler-bias-clamp +nan.0))
      (cf-assert-false! "attack-neg-temp-blocked"
        (and fin (sampler-fp-params-coherent?
                   (f64vector (/ (exact->inexact t100) 100.0) 1.0 0.0 1.0 0.0 0.0))))
      (let ((tok (sample-logits-ex-f32 (f32vector 1.0 2.0) 2 #f #f 0
                                       (f64vector +nan.0 1.0 0.0 1.0 0.0 0.0)
                                       0 1 0 0 #f #f 0 #f #f #f)))
        (cf-assert-eq! "attack-nan-fp-returns-neg1" tok -1))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvLogitsSamplerSafetySpec. args))
