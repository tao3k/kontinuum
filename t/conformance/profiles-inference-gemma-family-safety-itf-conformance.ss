;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/gemma-family.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/gemma-family)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%code->regime c)
  (cond ((fx= c 1) 'prefill) ((fx= c 2) 'decode) ((fx= c 3) 'mixed) (else 'bad-regime)))

(def (%code->backend c)
  (cond ((fx= c 1) 'cpu-c11) ((fx= c 2) 'apple-amx) ((fx= c 3) 'apple-metal) ((fx= c 4) 'cuda-sm90) (else 'bad-backend)))

(.def (ProfilesGemmaFamilySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-gemma-family-safety"
  source-path:          "profiles/inference/gemma-family.ss"
  boundary-probe-id:    "profiles-inference-gemma-family-safety:bounds"
  concurrency-probe-id: "profiles-inference-gemma-family-safety:p8-storm"
  attack-probe-id:      "profiles-inference-gemma-family-safety:attack:bad-nl-or-gen"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((is-moe (cf-jbool (cf-jref st "isMoe")))
           (nl     (cf-jint (cf-jref st "nLayers")))
           (gen    (cf-jint (cf-jref st "generation")))
           (reg    (%code->regime (cf-jint (cf-jref st "regimeCode"))))
           (bk     (%code->backend (cf-jint (cf-jref st "backendCode"))))
           (prof   (if is-moe Gemma4Moe26BModelProfile. Gemma4Dense31BModelProfile.)))
      (cf-assert-true! "replay-prof-valid" (gemma4-profile-valid? prof))
      (cf-assert-eq! "replay-nl" (model-profile-desc-n-layers (gemma4-profile-lowered prof)) nl)
      (cf-assert-true! "replay-wbt" (and (gemma4-weight-binding-table prof gen) #t))
      (cf-assert-true! "replay-plan" (and (gemma4-plan-program prof nl bk #t reg gen) #t))))

  boundary-check!:
  (lambda ()
    ;; 1. O(1) domain predicates
    (for-each (lambda (r) (cf-assert-true! "reg-ok" (gemma4-regime-valid? r))) '(prefill decode mixed))
    (cf-assert-false! "reg-bad" (gemma4-regime-valid? 'speculative-bogus))
    (for-each (lambda (b) (cf-assert-true! "bk-ok" (gemma4-backend-valid? b)))
              '(cpu-c11 apple-amx apple-metal cuda-sm90))
    (cf-assert-false! "bk-bad" (gemma4-backend-valid? 'vulkan))

    ;; 2. Pre-lowered immutable weight-binding constants & all 5 canonical profiles
    (cf-assert-true! "common-wb-nonempty" (pair? +gemma4-common-weight-bindings+))
    (cf-assert-true! "moe-wb-larger" (> (length +gemma4-moe-weight-bindings+) (length +gemma4-common-weight-bindings+)))
    (cf-assert-true! "dense-wb-larger" (> (length +gemma4-dense-weight-bindings+) (length +gemma4-common-weight-bindings+)))
    (cf-assert-true! "meta-flags-pos" (> +gemma4-wbt-meta-flags+ 0))

    (for-each
      (lambda (p)
        (cf-assert-true! "canon-valid" (gemma4-profile-valid? p))
        (cf-assert-true! "canon-validate-id" (eq? (validate-gemma4-profile! p) p))
        ;; O(1) eq-hash cache pointer identity for lowered & gen-1 WBT
        (cf-assert-true! "lowered-cached-eq" (eq? (gemma4-profile-lowered p) (gemma4-profile-lowered p)))
        (cf-assert-true! "wbt-gen1-cached-eq" (eq? (gemma4-weight-binding-table p 1) (gemma4-weight-binding-table p 1))))
      (list Gemma4Moe26BModelProfile.
            Gemma4Moe26BMxfp4ModelProfile.
            Gemma4Moe26BPtq1ModelProfile.
            Gemma4Dense31BModelProfile.
            Gemma4Dense31BMxfp4ModelProfile.))

    ;; Spec profile O(1) cached identity
    (cf-assert-true! "spec-cached-eq" (eq? (gemma4-spec-profile-lowered) (gemma4-spec-profile-lowered)))

    ;; Layer counts match Google Gemma-4-26B-A4B (30L) & Gemma-4-31B (60L)
    (cf-assert-eq! "moe-30l" (model-profile-desc-n-layers (gemma4-profile-lowered Gemma4Moe26BModelProfile.)) 30)
    (cf-assert-eq! "dense-60l" (model-profile-desc-n-layers (gemma4-profile-lowered Gemma4Dense31BModelProfile.)) 60)
    ;; Implicit ffn-kind inference when n-routed-experts > 0 (kills fx> -> fx< mutant at L183)
    (cf-assert-true! "inferred-moe-valid"
      (gemma4-profile-valid?
        (.o profile-id: 'gemma4-inferred-moe n-layers: 4 state-kind: 'hybrid-swa-global n-routed-experts: 8)))

    ;; Non-gen-1 WBT compiles cleanly without corrupting gen-1 cache
    (let ((w1 (gemma4-weight-binding-table Gemma4Dense31BModelProfile. 1))
          (w4 (gemma4-weight-binding-table Gemma4Dense31BModelProfile. 4)))
      (cf-assert-true! "wbt-gen4-ok" (and w4 #t))
      (cf-assert-false! "wbt-gen4-distinct" (eq? w1 w4)))

    ;; 3. Fail-closed invalid profiles & invalid explicit overrides
    (cf-assert-false! "non-obj" (gemma4-profile-valid? 'not-obj))
    (for-each
      (lambda (ov)
        (let ((bad (.mix ov Gemma4Moe26BModelProfile.)))
          (cf-assert-false! "bad-prof" (gemma4-profile-valid? bad))
          (cf-assert-rejects! "bad-prof-throws" (lambda () (validate-gemma4-profile! bad)))))
      (list (.o profile-id: '||)
            (.o n-layers: 0)
            (.o n-layers: -4)
            (.o ffn-kind: 'bogus-ffn)
            (.o ffn-kind: 'sparse-moe n-routed-experts: 0)
            (.o ffn-kind: 'dense-swiglu n-routed-experts: 16)))

    (cf-assert-rejects! "wbt-zero-gen" (lambda () (gemma4-weight-binding-table Gemma4Moe26BModelProfile. 0)))
    (cf-assert-rejects! "wbt-neg-gen" (lambda () (gemma4-weight-binding-table Gemma4Moe26BModelProfile. -1)))
    (cf-assert-rejects! "plan-zero-nl" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 0)))
    (cf-assert-rejects! "plan-bad-nl-sym" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 'bad)))
    (cf-assert-rejects! "plan-bad-bk" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 30 'vulkan)))
    (cf-assert-rejects! "plan-bad-0ulp" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 30 'apple-metal 'yes)))
    (cf-assert-rejects! "plan-bad-reg" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 30 'apple-metal #t 'bogus)))
    (cf-assert-rejects! "plan-zero-gen" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. 30 'apple-metal #t 'mixed 0)))

    ;; Valid default plan-program (#f n-layers uses profile's n-layers)
    (cf-assert-true! "plan-default-moe" (and (gemma4-plan-program Gemma4Moe26BModelProfile.) #t))
    (cf-assert-true! "plan-default-dense" (and (gemma4-plan-program Gemma4Dense31BModelProfile.) #t)))

  worker-step!:
  (lambda (_ctx tid iter)
    (let ((p (if (fx= (fxmodulo (fx+ tid iter) 2) 0)
               Gemma4Moe26BModelProfile.
               Gemma4Dense31BModelProfile.)))
      (cf-assert-true! "w-low-eq" (eq? (gemma4-profile-lowered p) (gemma4-profile-lowered p)))
      (cf-assert-true! "w-wbt-eq" (eq? (gemma4-weight-binding-table p 1) (gemma4-weight-binding-table p 1)))
      (cf-assert-true! "w-plan" (and (gemma4-plan-program p #f 'apple-metal #t 'mixed (fx+ 1 (fxmodulo iter 3))) #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((nl  (cf-jint (cf-jref final-st "nLayers")))
           (gen (cf-jint (cf-jref final-st "generation")))
           (reg (%code->regime (cf-jint (cf-jref final-st "regimeCode"))))
           (bk  (%code->backend (cf-jint (cf-jref final-st "backendCode")))))
      (cf-assert-false! "attack-bad-reg" (gemma4-regime-valid? reg))
      (cf-assert-false! "attack-bad-bk" (gemma4-backend-valid? bk))
      (cf-assert-rejects! "attack-bad-wbt" (lambda () (gemma4-weight-binding-table Gemma4Moe26BModelProfile. gen)))
      (cf-assert-rejects! "attack-bad-plan" (lambda () (gemma4-plan-program Gemma4Moe26BModelProfile. nl bk #t reg gen))))))

(def (main . args)
  (conformance-funflow-main! ProfilesGemmaFamilySpec. args))
