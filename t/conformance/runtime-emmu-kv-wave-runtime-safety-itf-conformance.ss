;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/emmu-wave-runtime.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuKvWaveRuntimeSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-wave-runtime-safety"
  source-path:          "runtime/emmu-kv/emmu-wave-runtime.ss"
  boundary-probe-id:    "runtime-emmu-kv-wave-runtime-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-wave-runtime-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Fail-closed synthetic MTP head attachment & lookup
    (let ((tok-handle (gensym 'mtp-model)))
      (cf-assert-eq! "attach-false-rejected" (model-attach-synthetic-mtp-head! #f 42) 0)
      (cf-assert-eq! "has-false-zero"        (model-has-mtp-head #f) 0)
      (cf-assert-eq! "has-unattached-zero"   (model-has-mtp-head tok-handle) 0)
      (cf-assert-eq! "attach-ok"             (model-attach-synthetic-mtp-head! tok-handle 7788) 1)
      (cf-assert-eq! "has-attached-one"      (model-has-mtp-head tok-handle) 1)
      (cf-assert-eq! "attach-nonfix-seed"    (model-attach-synthetic-mtp-head! tok-handle #f) 1)
      (cf-assert-eq! "has-still-one"         (model-has-mtp-head tok-handle) 1))

    ;; 1b. Fail-closed logits buffer allocator (V > 0)
    (let ((lb (emmu-wave-alloc-logits-buf 8)))
      (cf-assert-true!  "logits-buf-pos" (and (f32vector? lb) (fx= (f32vector-length lb) 8)))
      (cf-assert-false! "logits-buf-0"   (emmu-wave-alloc-logits-buf 0))
      (cf-assert-false! "logits-buf-neg" (emmu-wave-alloc-logits-buf -4)))

    ;; 2. Fail-closed hidden-state seed extraction (NaN/Inf/bignum-safe)
    (cf-assert-eq! "seed-from-tag"      (emmu-wave-seed-from-hidden #f 1234) 1234)
    (cf-assert-eq! "seed-from-tag-mask" (emmu-wave-seed-from-hidden #f 70000) (fxand 70000 65535))
    (cf-assert-eq! "seed-default-17"    (emmu-wave-seed-from-hidden #f #f) 17)
    (cf-assert-eq! "seed-empty-vec"     (emmu-wave-seed-from-hidden (f32vector) 29) 29)
    (cf-assert-eq! "seed-finite-pos"    (emmu-wave-seed-from-hidden (f32vector 1.25) 17) 1250)
    (cf-assert-eq! "seed-finite-neg"    (emmu-wave-seed-from-hidden (f32vector -0.5) 17) 500)
    (cf-assert-eq! "seed-huge-clamped"  (emmu-wave-seed-from-hidden (f32vector 1.0e20) 17) 65535)
    (cf-assert-eq! "seed-nan-rejected"  (emmu-wave-seed-from-hidden (f32vector +nan.0) 17) -1)
    (cf-assert-eq! "seed-inf-rejected"  (emmu-wave-seed-from-hidden (f32vector +inf.0) 17) -1)
    (cf-assert-eq! "seed-ninf-rejected" (emmu-wave-seed-from-hidden (f32vector -inf.0) 17) -1)

    ;; 3. Fail-closed bounded MTP proposer: range, determinism, EOS stop, NaN reject
    (let ((b1 (make-s32vector 4 -1))
          (b2 (make-s32vector 4 -1)))
      (cf-assert-eq! "mtp-ok-4"   (emmu-wave-mtp-propose-bounded! 64 5 4 -1 #f 7788 b1) 4)
      (cf-assert-eq! "mtp-det-4"  (emmu-wave-mtp-propose-bounded! 64 5 4 -1 #f 7788 b2) 4)
      (let lp ((i 0))
        (when (fx< i 4)
          (let ((t1 (s32vector-ref b1 i))
                (t2 (s32vector-ref b2 i)))
            (cf-assert-eq!   "mtp-det-tok" t1 t2)
            (cf-assert-true! "mtp-ge-0"    (fx>= t1 0))
            (cf-assert-true! "mtp-lt-v"    (fx< t1 64)))
          (lp (fx+ i 1))))
      ;; EOS stop at second token
      (let* ((eos-target (s32vector-ref b1 1))
             (be (make-s32vector 4 -1)))
        (cf-assert-eq! "mtp-eos-stop" (emmu-wave-mtp-propose-bounded! 64 5 4 eos-target #f 7788 be) 1)
        (cf-assert-eq! "mtp-eos-t0"   (s32vector-ref be 0) (s32vector-ref b1 0)))
      ;; Fail-closed rejections: OOB root, non-positive vocab, zero steps, NaN hidden
      (cf-assert-eq! "mtp-oob-hi"   (emmu-wave-mtp-propose-bounded! 64 64 4 -1 #f 7788 b1) 0)
      (cf-assert-eq! "mtp-oob-neg"  (emmu-wave-mtp-propose-bounded! 64 -1 4 -1 #f 7788 b1) 0)
      (cf-assert-eq! "mtp-v-zero"   (emmu-wave-mtp-propose-bounded! 0 0 4 -1 #f 7788 b1) 0)
      (cf-assert-eq! "mtp-steps-0"  (emmu-wave-mtp-propose-bounded! 64 5 0 -1 #f 7788 b1) 0)
      (cf-assert-eq! "mtp-nan-hid"  (emmu-wave-mtp-propose-bounded! 64 5 4 -1 (f32vector +nan.0) 7788 b1) 0))

    ;; 4. Fail-closed co-execution wave plan validator
    (let ((cfg-min  (s32vector -1 2 1 0 0 0 0 0 0))
          (cfg-full (s32vector -1 2 1 0 0 0 0 2 2))
          (cfg-negh (s32vector -1 2 1 0 0 0 0 -1 0))
          (cfg-negb (s32vector -1 2 1 0 0 0 0 0 -1))
          (cfg-shrt (s32vector -1 2))
          (fp-ok    (f64vector 0.7 0.9 0.0 1.0 0.0 0.0))
          (fp-nan   (f64vector 0.7 +nan.0 0.0 1.0 0.0 0.0))
          (fp-shrt  (f64vector 0.7 0.9))
          (hbuf-ok  (s32vector 10 11))
          (ebids-ok (s32vector 3 4))
          (ebval-ok (f64vector 0.5 -0.5))
          (ebval-nf (f64vector 0.5 +inf.0)))
      (cf-assert-true!  "plan-min-ok"    (emmu-wave-coexec-plan-valid? cfg-min fp-ok #f #f #f))
      (cf-assert-true!  "plan-full-ok"   (emmu-wave-coexec-plan-valid? cfg-full fp-ok hbuf-ok ebids-ok ebval-ok))
      (cf-assert-false! "plan-non-vec"   (emmu-wave-coexec-plan-valid? #f fp-ok #f #f #f))
      (cf-assert-false! "plan-cfg-shrt"  (emmu-wave-coexec-plan-valid? cfg-shrt fp-ok #f #f #f))
      (cf-assert-false! "plan-fp-shrt"   (emmu-wave-coexec-plan-valid? cfg-min fp-shrt #f #f #f))
      (cf-assert-false! "plan-fp-nan"    (emmu-wave-coexec-plan-valid? cfg-min fp-nan #f #f #f))
      (cf-assert-false! "plan-neg-hlen"  (emmu-wave-coexec-plan-valid? cfg-negh fp-ok hbuf-ok #f #f))
      (cf-assert-false! "plan-neg-blen"  (emmu-wave-coexec-plan-valid? cfg-negb fp-ok #f ebids-ok ebval-ok))
      (cf-assert-false! "plan-no-hbuf"   (emmu-wave-coexec-plan-valid? cfg-full fp-ok #f ebids-ok ebval-ok))
      (cf-assert-false! "plan-ebval-inf" (emmu-wave-coexec-plan-valid? cfg-full fp-ok hbuf-ok ebids-ok ebval-nf))))

  state-check!:
  (lambda (st _idx)
    (let* ((v   (cf-jint  (cf-jref st "vocabSize")))
           (r   (cf-jint  (cf-jref st "rootTok")))
           (stp (cf-jint  (cf-jref st "proposedSteps")))
           (sb  (cf-jbool (cf-jref st "seedBounded")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (out (make-s32vector 4 -1))
           (got (emmu-wave-mtp-propose-bounded! v r stp -1 (f32vector 0.25) 7788 out)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sb"        sb)
      (cf-assert-eq!    "st-got-steps" got stp)
      (let lp ((i 0))
        (when (fx< i got)
          (let ((t (s32vector-ref out i)))
            (cf-assert-true! "st-tok-lo" (fx>= t 0))
            (cf-assert-true! "st-tok-hi" (fx< t v)))
          (lp (fx+ i 1))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((v   (fx+ 32 (fx* (fxmodulo (fx+ wid it) 4) 32)))
           (r   (fxmodulo (fx+ wid (fx* it 7)) v))
           (out (make-s32vector 4 -1))
           (got (emmu-wave-mtp-propose-bounded! v r 3 -1 (f32vector 0.5) (fx+ 100 wid) out)))
      (cf-assert-eq!   "w-got" got 3)
      (cf-assert-true! "w-t0"  (and (fx>= (s32vector-ref out 0) 0) (fx< (s32vector-ref out 0) v)))
      (cf-assert-eq!   "w-nan" (emmu-wave-seed-from-hidden (f32vector +nan.0) wid) -1)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((v   (cf-jint (cf-jref final-st "vocabSize")))
           (r   (cf-jint (cf-jref final-st "rootTok")))
           (out (make-s32vector 4 -1)))
      (cf-assert-eq! "attack-oob-root-rejected"
        (emmu-wave-mtp-propose-bounded! v r 4 -1 #f 7788 out) 0)
      (cf-assert-eq! "attack-nan-seed-rejected"
        (emmu-wave-mtp-propose-bounded! v 5 4 -1 (f32vector +nan.0) 7788 out) 0))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvWaveRuntimeSafetySpec. args))
