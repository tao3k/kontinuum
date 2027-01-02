;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/deepseek-mla.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/inference/deepseek-mla)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ProfilesInferenceDeepseekMlaSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-deepseek-mla-safety"
  source-path:          "profiles/inference/deepseek-mla.ss"
  boundary-probe-id:    "profiles-inference-deepseek-mla-safety:bounds"
  concurrency-probe-id: "profiles-inference-deepseek-mla-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. MLA + Sparse-MoE coherence on all 3 canonical DeepSeek-V3 variants
    (cf-assert-true! "base-coh"  (deepseek-v3-profile-coherent? DeepSeekV3ModelProfile.))
    (cf-assert-true! "q4-coh"    (deepseek-v3-profile-coherent? DeepSeekV3Q4ModelProfile.))
    (cf-assert-true! "mxfp4-coh" (deepseek-v3-profile-coherent? DeepSeekV3Mxfp4ModelProfile.))
    (cf-assert-true! "spec-coh"  (deepseek-v3-spec-profile-coherent? DeepSeekV3SpecProfile.))

    ;; 2. Fail-closed rejection of incoherent MLA/MoE & speculative profiles
    (let ((bad-sk  (.o state-kind: 'kv n-layers: 61 kv-lora-rank: 512 qk-nope-dim: 128
                       qk-rope-dim: 64 n-kv-heads: 1 n-routed-experts: 256 n-experts-per-tok: 8 vocab-size: 129280))
          (bad-nkv (.o state-kind: 'mla-latent n-layers: 61 kv-lora-rank: 512 qk-nope-dim: 128
                       qk-rope-dim: 64 n-kv-heads: 8 n-routed-experts: 256 n-experts-per-tok: 8 vocab-size: 129280))
          (bad-exp (.o state-kind: 'mla-latent n-layers: 61 kv-lora-rank: 512 qk-nope-dim: 128
                       qk-rope-dim: 64 n-kv-heads: 1 n-routed-experts: 8 n-experts-per-tok: 16 vocab-size: 129280))
          (bad-sp1 (.o max-w: 4 default-window: 5 max-window: 4 max-verify-rows: 64
                       moe-unique-expert-cap: 32 w-candidates: '(2 4)))
          (bad-sp2 (.o max-w: 4 default-window: 4 max-window: 4 max-verify-rows: 64
                       moe-unique-expert-cap: 32 w-candidates: '(2 8))))
      (cf-assert-false! "bad-sk-no"   (deepseek-v3-profile-coherent? bad-sk))
      (cf-assert-false! "bad-nkv-no"  (deepseek-v3-profile-coherent? bad-nkv))
      (cf-assert-false! "bad-exp-no"  (deepseek-v3-profile-coherent? bad-exp))
      (cf-assert-false! "bad-nil-no"  (deepseek-v3-profile-coherent? #f))
      (cf-assert-false! "bad-sp1-no"  (deepseek-v3-spec-profile-coherent? bad-sp1))
      (cf-assert-false! "bad-sp2-no"  (deepseek-v3-spec-profile-coherent? bad-sp2))
      (cf-assert-false! "bad-spn-no"  (deepseek-v3-spec-profile-coherent? #f)))

    ;; 3. O(1) cached lowered descriptors return identical immutable structs across calls
    (let ((lb1 (deepseek-v3-profile-lowered DeepSeekV3ModelProfile.))
          (lb2 (deepseek-v3-profile-lowered))
          (lq1 (deepseek-v3-profile-lowered DeepSeekV3Q4ModelProfile.))
          (lm1 (deepseek-v3-profile-lowered DeepSeekV3Mxfp4ModelProfile.))
          (ls1 (deepseek-v3-spec-profile-lowered))
          (ls2 (deepseek-v3-spec-profile-lowered)))
      (cf-assert-true! "lower-base-eq" (eq? lb1 lb2))
      (cf-assert-eq!   "lower-base-nl" (model-profile-desc-n-layers lb1) 61)
      (cf-assert-eq!   "lower-q4-dt"   (model-profile-desc-weight-dtype lq1) 'q4_0)
      (cf-assert-eq!   "lower-mxfp-dt" (model-profile-desc-weight-dtype lm1) 'mxfp4)
      (cf-assert-true! "lower-spec-eq" (eq? ls1 ls2))
      (cf-assert-eq!   "lower-spec-mw" (spec-policy-desc-max-w ls1) 4))

    ;; 4. Weight-binding table & plan-program O(1) eq?-set validation + fail-closed rejection
    (cf-assert-true!  "wbt-ok"       (and (deepseek-v3-weight-binding-table DeepSeekV3ModelProfile. 2) #t))
    (cf-assert-rejects! "wbt-gen-0"  (lambda () (deepseek-v3-weight-binding-table DeepSeekV3ModelProfile. 0)))
    (cf-assert-true!  "pp-ok-def"    (deepseek-v3-plan-params-valid? #f 'apple-metal #t 'mixed 1))
    (cf-assert-true!  "pp-ok-cpu"    (deepseek-v3-plan-params-valid? 3 'cpu-c11 #f 'decode 2))
    (cf-assert-false! "pp-nl-0"      (deepseek-v3-plan-params-valid? 0 'apple-metal #t 'mixed 1))
    (cf-assert-false! "pp-nl-hi"     (deepseek-v3-plan-params-valid? 257 'apple-metal #t 'mixed 1))
    (cf-assert-false! "pp-bad-bk"    (deepseek-v3-plan-params-valid? 1 'bogus-gpu #t 'mixed 1))
    (cf-assert-false! "pp-bad-rg"    (deepseek-v3-plan-params-valid? 1 'apple-metal #t 'bogus-reg 1))
    (cf-assert-false! "pp-bad-gen"   (deepseek-v3-plan-params-valid? 1 'apple-metal #t 'mixed 0))
    (cf-assert-true!  "plan-ok"      (and (deepseek-v3-plan-program DeepSeekV3ModelProfile. 1 'apple-metal #t 'mixed 1) #t))
    (cf-assert-rejects! "plan-bad-b" (lambda () (deepseek-v3-plan-program DeepSeekV3ModelProfile. 1 'bogus-gpu #t 'mixed 1)))
    (cf-assert-rejects! "plan-bad-n" (lambda () (deepseek-v3-plan-program DeepSeekV3ModelProfile. 0 'apple-metal #t 'mixed 1)))
    (cf-assert-rejects! "plan-bad-g" (lambda () (deepseek-v3-plan-program DeepSeekV3ModelProfile. 1 'apple-metal #t 'mixed 0))))

  state-check!:
  (lambda (st _idx)
    (let* ((vi   (cf-jint  (cf-jref st "variantIdx")))
           (nl   (cf-jint  (cf-jref st "nLayers")))
           (gen  (cf-jint  (cf-jref st "generation")))
           (ok   (cf-jbool (cf-jref st "mlaCoherent")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (prof (vector-ref (vector DeepSeekV3ModelProfile.
                                     DeepSeekV3Q4ModelProfile.
                                     DeepSeekV3Mxfp4ModelProfile.)
                             vi)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-ok"        ok)
      (cf-assert-true!  "st-coh"       (deepseek-v3-profile-coherent? prof))
      (cf-assert-true!  "st-pp"        (deepseek-v3-plan-params-valid? nl 'apple-metal #t 'mixed gen))
      (cf-assert-eq!    "st-lower-nl"  (model-profile-desc-n-layers (deepseek-v3-profile-lowered prof)) 61)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((profs (vector DeepSeekV3ModelProfile.
                          DeepSeekV3Q4ModelProfile.
                          DeepSeekV3Mxfp4ModelProfile.))
           (p     (vector-ref profs (fxmodulo (fx+ wid it) 3))))
      (cf-assert-true! "w-coh"   (deepseek-v3-profile-coherent? p))
      (cf-assert-eq!   "w-nl"    (model-profile-desc-n-layers (deepseek-v3-profile-lowered p)) 61)
      (cf-assert-true! "w-pp"    (deepseek-v3-plan-params-valid? 3 'apple-metal #t 'decode (fx+ 1 (fxmodulo it 4))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nl  (cf-jint (cf-jref final-st "nLayers")))
          (gen (cf-jint (cf-jref final-st "generation"))))
      (cf-assert-false! "attack-nl-0-rejected"
        (deepseek-v3-plan-params-valid? nl 'apple-metal #t 'mixed 1))
      (cf-assert-false! "attack-gen-0-rejected"
        (deepseek-v3-plan-params-valid? 1 'apple-metal #t 'mixed gen))
      (cf-assert-rejects! "attack-bad-backend-rejected"
        (lambda () (deepseek-v3-plan-program DeepSeekV3ModelProfile. 1 'bogus-gpu #t 'mixed 1))))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceDeepseekMlaSafetySpec. args))
