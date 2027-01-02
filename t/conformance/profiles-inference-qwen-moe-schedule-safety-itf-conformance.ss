;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/qwen-moe.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/qwen-moe)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%regime-by-idx i)
  (cond ((fx= i 0) 'decode)
        ((fx= i 1) 'prefill)
        ((fx= i 2) 'mixed)
        (else 'bogus-regime)))

(def (%count-sym xs sym)
  (let lp ((ys xs) (c 0))
    (if (null? ys)
      c
      (lp (cdr ys) (if (eq? (car ys) sym) (fx+ c 1) c)))))

(.def (ProfilesQwenMoeSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-qwen-moe-schedule-safety"
  source-path:          "profiles/inference/qwen-moe.ss"
  boundary-probe-id:    "profiles-inference-qwen-moe-schedule-safety:bounds"
  concurrency-probe-id: "profiles-inference-qwen-moe-schedule-safety:p8-storm"
  attack-probe-id:      "profiles-inference-qwen-moe-schedule-safety:attack:bad-sched-or-gen"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nl  (cf-jint (cf-jref st "nLayers")))
           (qe  (cf-jint (cf-jref st "qsaEvery")))
           (qc  (cf-jint (cf-jref st "qsaCount")))
           (ple (cf-jint (cf-jref st "pleLayerId")))
           (ri  (cf-jint (cf-jref st "regimeIdx")))
           (gen (cf-jint (cf-jref st "generation")))
           (reg (%regime-by-idx ri))
           (sched (qwen4-moe-layer-schedule nl qe)))
      (cf-assert-eq! "replay-sched-len" (length sched) nl)
      (cf-assert-eq! "replay-qsa-count" (%count-sym sched 'hc-qsa) qc)
      (cf-assert-eq! "replay-ple" (qwen4-moe-resolve-ple-layer-id '(1) nl) ple)
      (cf-assert-true! "replay-regime" (qwen4-moe-regime-valid? reg))
      (cf-assert-true! "replay-plan" (and (qwen4-moe-plan-program Qwen4MoeModelProfile. nl 'apple-metal #t reg gen) #t))))

  boundary-check!:
  (lambda ()
    ;; 1. Canonical prototypes validated & O(1) cached pointer identity
    (for-each
      (lambda (prof)
        (cf-assert-true! "prof-valid" (validate-qwen4-moe-profile! prof))
        (let ((l1 (qwen4-moe-profile-lowered prof))
              (l2 (qwen4-moe-profile-lowered prof))
              (w1 (qwen4-moe-weight-binding-table prof 1))
              (w2 (qwen4-moe-weight-binding-table prof 1)))
          (cf-assert-true! "lowered-cached-eq" (eq? l1 l2))
          (cf-assert-true! "wbt-gen1-cached-eq" (eq? w1 w2))
          (cf-assert-eq! "lowered-layers" (model-profile-desc-n-layers l1) 40)))
      (list Qwen4MoeModelProfile. Qwen4MoeMxfp4ModelProfile. Qwen4MoePtq1ModelProfile.))
    (cf-assert-true! "spec-cached-eq"
      (eq? (qwen4-moe-spec-profile-lowered) (qwen4-moe-spec-profile-lowered)))
    (cf-assert-eq! "ptq-dtype"
      (model-profile-desc-weight-dtype (qwen4-moe-profile-lowered Qwen4MoePtq1ModelProfile.)) 'ptq1_0)

    ;; Non-canonical custom child lowering & gen>1 WBT path
    (let ((custom (.mix (.o profile-id: 'qwen4-custom-test n-layers: 8 qsa-every: 4 ple-layer-ids: '())
                        Qwen4MoeModelProfile.)))
      (cf-assert-true! "custom-valid" (qwen4-moe-profile-valid? custom))
      (cf-assert-eq! "custom-lowered" (model-profile-desc-n-layers (qwen4-moe-profile-lowered custom)) 8)
      (cf-assert-true! "custom-wbt-gen2" (and (qwen4-moe-weight-binding-table custom 2) #t))
      (cf-assert-true! "custom-plan-default-nl" (and (qwen4-moe-plan-program custom) #t)))

    ;; 2. Layer kind & single-pass zero-reverse schedule exactness
    (cf-assert-eq! "lk-0" (qwen4-moe-layer-kind-at 0 4) 'hc-gdn)
    (cf-assert-eq! "lk-2" (qwen4-moe-layer-kind-at 2 4) 'hc-gdn)
    (cf-assert-eq! "lk-3" (qwen4-moe-layer-kind-at 3 4) 'hc-qsa)
    (cf-assert-eq! "lk-7" (qwen4-moe-layer-kind-at 7 4) 'hc-qsa)
    (cf-assert-eq! "sched-4" (qwen4-moe-layer-schedule 4 4) '(hc-gdn hc-gdn hc-gdn hc-qsa))
    (cf-assert-eq! "sched-5-2" (qwen4-moe-layer-schedule 5 2) '(hc-gdn hc-qsa hc-gdn hc-qsa hc-gdn))
    (cf-assert-eq! "sched-40-qsa" (%count-sym (qwen4-moe-layer-schedule 40 4) 'hc-qsa) 10)
    (cf-assert-rejects! "lk-neg-idx" (lambda () (qwen4-moe-layer-kind-at -1 4)))
    (cf-assert-rejects! "lk-zero-stride" (lambda () (qwen4-moe-layer-kind-at 0 0)))
    (cf-assert-rejects! "sched-zero-nl" (lambda () (qwen4-moe-layer-schedule 0 4)))
    (cf-assert-rejects! "sched-zero-stride" (lambda () (qwen4-moe-layer-schedule 4 0)))

    ;; 3. PLE layer resolution boundaries
    (cf-assert-eq! "ple-hit-0" (qwen4-moe-resolve-ple-layer-id '(0) 1) 0)
    (cf-assert-eq! "ple-hit-1" (qwen4-moe-resolve-ple-layer-id '(1) 4) 1)
    (cf-assert-eq! "ple-oob" (qwen4-moe-resolve-ple-layer-id '(4) 4) -1)
    (cf-assert-eq! "ple-neg" (qwen4-moe-resolve-ple-layer-id '(-1) 4) -1)
    (cf-assert-eq! "ple-empty" (qwen4-moe-resolve-ple-layer-id '() 4) -1)
    (cf-assert-rejects! "ple-zero-nl" (lambda () (qwen4-moe-resolve-ple-layer-id '(1) 0)))

    ;; 4. Regimes & fail-closed guards on profile/WBT/plan-program
    (for-each (lambda (r) (cf-assert-true! "reg-ok" (qwen4-moe-regime-valid? r))) '(decode prefill mixed))
    (cf-assert-false! "reg-bad" (qwen4-moe-regime-valid? 'streaming))
    (cf-assert-true! "wbt-flags-pos" (fx> +qwen4-moe-wbt-meta-flags+ 0))

    (cf-assert-false! "bad-prof-non-obj" (qwen4-moe-profile-valid? 42))
    (for-each
      (lambda (ovr)
        (let ((bad (.mix ovr Qwen4MoeModelProfile.)))
          (cf-assert-false! "bad-prof" (qwen4-moe-profile-valid? bad))
          (cf-assert-rejects! "bad-prof-throw" (lambda () (validate-qwen4-moe-profile! bad)))))
      (list (.o profile-id: "not-sym")
            (.o n-layers: 0)
            (.o state-kind: "not-sym")
            (.o qsa-every: 0)
            (.o ple-layer-ids: '(-1))
            (.o ple-layer-ids: '("bad"))))

    (cf-assert-rejects! "wbt-zero-gen" (lambda () (qwen4-moe-weight-binding-table Qwen4MoeModelProfile. 0)))
    (cf-assert-rejects! "plan-zero-nl" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. 0 'apple-metal #t 'mixed 1)))
    (cf-assert-rejects! "plan-bad-nl" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. "4" 'apple-metal #t 'mixed 1)))
    (cf-assert-rejects! "plan-bad-bk" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. 4 "metal" #t 'mixed 1)))
    (cf-assert-rejects! "plan-bad-aud" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. 4 'apple-metal 1 'mixed 1)))
    (cf-assert-rejects! "plan-bad-reg" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. 4 'apple-metal #t 'bogus 1)))
    (cf-assert-rejects! "plan-zero-gen" (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. 4 'apple-metal #t 'mixed 0))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((prof (cond ((fx= (fxmodulo (fx+ tid iter) 3) 0) Qwen4MoeModelProfile.)
                       ((fx= (fxmodulo (fx+ tid iter) 3) 1) Qwen4MoeMxfp4ModelProfile.)
                       (else Qwen4MoePtq1ModelProfile.)))
           (reg  (%regime-by-idx (fxmodulo iter 3))))
      (cf-assert-true! "w-lower-eq" (eq? (qwen4-moe-profile-lowered prof) (qwen4-moe-profile-lowered prof)))
      (cf-assert-true! "w-wbt-eq" (eq? (qwen4-moe-weight-binding-table prof 1) (qwen4-moe-weight-binding-table prof 1)))
      (cf-assert-eq! "w-sched-len" (length (qwen4-moe-layer-schedule 8 4)) 8)
      (cf-assert-true! "w-plan" (and (qwen4-moe-plan-program prof 4 'apple-metal #t reg (fx+ iter 1)) #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nl  (cf-jint (cf-jref final-st "nLayers")))
          (qe  (cf-jint (cf-jref final-st "qsaEvery")))
          (ri  (cf-jint (cf-jref final-st "regimeIdx")))
          (gen (cf-jint (cf-jref final-st "generation"))))
      (cf-assert-rejects! "attack-sched" (lambda () (qwen4-moe-layer-schedule nl qe)))
      (cf-assert-false! "attack-regime" (qwen4-moe-regime-valid? (%regime-by-idx ri)))
      (cf-assert-rejects! "attack-plan"
        (lambda () (qwen4-moe-plan-program Qwen4MoeModelProfile. nl 'apple-metal #t (%regime-by-idx ri) gen))))))

(def (main . args)
  (conformance-funflow-main! ProfilesQwenMoeSpec. args))
