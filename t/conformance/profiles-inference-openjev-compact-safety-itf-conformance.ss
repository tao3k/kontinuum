;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/openjev-compact.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/openjev-compact)

(include "conformance-funflow-runner.ss")

(def (%quant-for-code qc)
  (cond
    ((fx= qc 0) 'mxfp4)
    ((fx= qc 1) 'q4_0)
    (else 'q2t)))

(.def (ProfilesInferenceOpenjevCompactSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-openjev-compact-safety"
  source-path:          "profiles/inference/openjev-compact.ss"
  boundary-probe-id:    "profiles-inference-openjev-compact-safety:bounds"
  concurrency-probe-id: "profiles-inference-openjev-compact-safety:p8-storm"
  attack-probe-id:      "profiles-inference-openjev-compact-safety:attack:bad-brier-or-dim"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((qc    (cf-jint (cf-jref st "quantCode")))
           (brier (cf-jint (cf-jref st "brierDeltaMilli")))
           (q2ok  (cf-jbool (cf-jref st "q2tAdmitted")))
           (nopt  (cf-jint (cf-jref st "numOptions")))
           (dim   (cf-jint (cf-jref st "dim")))
           (q     (%quant-for-code qc))
           (prof  (openjev-select-decision-profile q brier))
           (prog  (openjev-4b-decision-plan-program nopt dim)))
      (cf-assert-eq! "replay-q2t-gate" (openjev-q2t-admissible? brier) q2ok)
      (cf-assert-true! "replay-prof-valid" (openjev-decision-profile-valid? prof))
      (cf-assert-true! "replay-prog-ok" (if prog #t #f))))

  boundary-check!:
  (lambda ()
    ;; 1. All 5 load-time validated prototypes
    (cf-assert-true! "trans-single-ok" (validate-openjev-transport-policy! DecisionRouterTransportPolicy.))
    (cf-assert-true! "trans-ens-ok" (validate-openjev-transport-policy! EnsembleDecisionRouterPolicy.))
    (cf-assert-true! "prof-mxfp4-ok" (validate-openjev-decision-profile! OpenJev4bDecisionProfile.))
    (cf-assert-true! "prof-q4-ok" (validate-openjev-decision-profile! OpenJev4bQ4DecisionProfile.))
    (cf-assert-true! "prof-q2t-ok" (validate-openjev-decision-profile! OpenJev4bQ2tDecisionProfile.))

    ;; 2. O(1) profile LUT & REQ-IDWR-5 Brier gate boundaries
    (cf-assert-true! "lut-mxfp4" (eq? (openjev-profile-for-quant 'mxfp4) OpenJev4bDecisionProfile.))
    (cf-assert-true! "lut-q4" (eq? (openjev-profile-for-quant 'q4_0) OpenJev4bQ4DecisionProfile.))
    (cf-assert-true! "lut-q2t" (eq? (openjev-profile-for-quant 'q2t) OpenJev4bQ2tDecisionProfile.))
    (cf-assert-false! "lut-bad" (openjev-profile-for-quant 'int3))
    (cf-assert-false! "lut-nonsym" (openjev-profile-for-quant "mxfp4"))

    (cf-assert-true! "q2t-brier-0" (openjev-q2t-admissible? 0))
    (cf-assert-true! "q2t-brier-15" (openjev-q2t-admissible? 15))
    (cf-assert-false! "q2t-brier-neg" (openjev-q2t-admissible? -1))
    (cf-assert-false! "q2t-brier-16" (openjev-q2t-admissible? 16))

    (cf-assert-true! "sel-mxfp4" (eq? (openjev-select-decision-profile 'mxfp4 99) OpenJev4bDecisionProfile.))
    (cf-assert-true! "sel-q4" (eq? (openjev-select-decision-profile 'q4_0 99) OpenJev4bQ4DecisionProfile.))
    (cf-assert-true! "sel-q2t-15" (eq? (openjev-select-decision-profile 'q2t 15) OpenJev4bQ2tDecisionProfile.))
    (cf-assert-true! "sel-q2t-16-throws" (cf-rejects-error? (lambda () (openjev-select-decision-profile 'q2t 16))))
    (cf-assert-true! "sel-bad-quant-throws" (cf-rejects-error? (lambda () (openjev-select-decision-profile 'bogus 0))))

    ;; 3. Transport policy fail-closed rejections
    (cf-assert-false! "trans-non-obj" (openjev-transport-policy-valid? 'bad))
    (cf-assert-false! "trans-missing-slot" (openjev-transport-policy-valid? (.o mode: 'single-host-unified)))
    (cf-assert-false! "trans-single-with-rpc"
      (openjev-transport-policy-valid? (.mix (.o rpc-opcode: 16) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-ens-zero-rpc"
      (openjev-transport-policy-valid? (.mix (.o rpc-opcode: 0) EnsembleDecisionRouterPolicy.)))
    (cf-assert-false! "trans-bad-quant"
      (openjev-transport-policy-valid? (.mix (.o openjev-quant: 'fp4) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-unshared-tok"
      (openjev-transport-policy-valid? (.mix (.o shared-tokenizer?: #f) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-extra-enc"
      (openjev-transport-policy-valid? (.mix (.o extra-encoder-stacks: 1) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-tau-up-lt-dn"
      (openjev-transport-policy-valid? (.mix (.o tau-up-milli: 400 tau-down-milli: 550) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-brier-gt-50"
      (openjev-transport-policy-valid? (.mix (.o max-brier-delta-milli: 51) DecisionRouterTransportPolicy.)))
    (cf-assert-false! "trans-zero-lambda"
      (openjev-transport-policy-valid? (.mix (.o lambda-fault: 0.0) DecisionRouterTransportPolicy.)))
    (cf-assert-true! "trans-validate-throws"
      (cf-rejects-error? (lambda () (validate-openjev-transport-policy! (.mix (.o extra-encoder-stacks: 2) DecisionRouterTransportPolicy.)))))

    ;; 4. Decision profile fail-closed rejections
    (cf-assert-false! "prof-non-obj" (openjev-decision-profile-valid? 'bad))
    (cf-assert-false! "prof-persist-kv"
      (openjev-decision-profile-valid? (.mix (.o option-persist-kv?: #t) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-ee-ge-nl"
      (openjev-decision-profile-valid? (.mix (.o early-exit-layer: 32) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-sd-indivisible"
      (openjev-decision-profile-valid? (.mix (.o set-dim: 513) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-bad-mopt-lo"
      (openjev-decision-profile-valid? (.mix (.o max-options: 1) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-bad-mopt-hi"
      (openjev-decision-profile-valid? (.mix (.o max-options: 21) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-bad-hwd"
      (openjev-decision-profile-valid? (.mix (.o head-weight-dtype: 'q4_0) OpenJev4bDecisionProfile.)))
    (cf-assert-false! "prof-bad-tok"
      (openjev-decision-profile-valid? (.mix (.o tokenizer-shared: 'other-tok) OpenJev4bDecisionProfile.)))
    (cf-assert-true! "prof-validate-throws"
      (cf-rejects-error? (lambda () (validate-openjev-decision-profile! (.mix (.o option-persist-kv?: #t) OpenJev4bDecisionProfile.)))))

    ;; 5. Plan bytecode O(1) cache hit + strict bounds on `num-options` and `dim`
    (let ((p1 (openjev-4b-decision-plan-program 12 256))
          (p2 (openjev-4b-decision-plan-program))
          (p3 (openjev-4b-decision-plan-program 2 16))
          (p4 (openjev-4b-decision-plan-program 20 4096)))
      (cf-assert-true! "plan-default-cache-eq" (eq? p1 p2))
      (cf-assert-true! "plan-min-cache-eq" (eq? p3 (openjev-4b-decision-plan-program 2 16)))
      (cf-assert-true! "plan-max-ok" (if p4 #t #f)))
    (cf-assert-true! "plan-nopt-1" (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program 1 256))))
    (cf-assert-true! "plan-nopt-21" (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program 21 256))))
    (cf-assert-true! "plan-dim-15" (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program 12 15))))
    (cf-assert-true! "plan-dim-unaligned" (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program 12 24))))
    (cf-assert-true! "plan-dim-4112" (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program 12 4112)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((p0 (openjev-4b-decision-plan-program 12 256))
           (p1 (openjev-4b-decision-plan-program 12 256))
           (q  (%quant-for-code (fxmodulo (fx+ tid iter) 3)))
           (pr (openjev-select-decision-profile q 10)))
      (cf-assert-true! "w-cache-eq" (eq? p0 p1))
      (cf-assert-true! "w-prof-valid" (openjev-decision-profile-valid? pr))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((brier (cf-jint (cf-jref final-st "brierDeltaMilli")))
           (nopt  (cf-jint (cf-jref final-st "numOptions")))
           (dim   (cf-jint (cf-jref final-st "dim")))
           (pkv   (cf-jbool (cf-jref final-st "optionPersistKv")))
           (eel   (cf-jint (cf-jref final-st "earlyExitLayer")))
           (bad-prof (.mix (.o option-persist-kv?: pkv early-exit-layer: eel) OpenJev4bDecisionProfile.)))
      (cf-assert-false! "attack-q2t-brier-reject" (openjev-q2t-admissible? brier))
      (cf-assert-true! "attack-select-q2t-throws"
        (cf-rejects-error? (lambda () (openjev-select-decision-profile 'q2t brier))))
      (cf-assert-true! "attack-bad-plan-bounds"
        (cf-rejects-error? (lambda () (openjev-4b-decision-plan-program nopt dim))))
      (cf-assert-false! "attack-bad-profile" (openjev-decision-profile-valid? bad-prof)))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceOpenjevCompactSpec. args))
