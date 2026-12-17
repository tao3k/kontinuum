;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/llama-moe.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        (only-in :tao3k/kontinuum/profiles/inference/spec-profile spec-policy-desc-max-w)
        :tao3k/kontinuum/profiles/inference/llama-moe)

(include "conformance-funflow-runner.ss")

(.def (ProfilesInferenceLlamaMoeSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-llama-moe-safety"
  source-path:          "profiles/inference/llama-moe.ss"
  boundary-probe-id:    "profiles-inference-llama-moe-safety:bounds"
  concurrency-probe-id: "profiles-inference-llama-moe-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) domain validators
    (for-each (lambda (b) (cf-assert-true! "bk-ok" (llama4-moe-backend-valid? b)))
              '(apple-metal cuda-sm90 cpu-c11 cpu-host))
    (cf-assert-false! "bk-bad-sym" (llama4-moe-backend-valid? 'vulkan-fake))
    (cf-assert-false! "bk-non-sym" (llama4-moe-backend-valid? "apple-metal"))

    (for-each (lambda (r) (cf-assert-true! "reg-ok" (llama4-moe-regime-valid? r)))
              '(decode prefill mixed))
    (cf-assert-false! "reg-bad-sym" (llama4-moe-regime-valid? 'speculative))
    (cf-assert-false! "reg-non-sym" (llama4-moe-regime-valid? "mixed"))

    ;; 2. Canonical profiles & custom POO extension validity
    (cf-assert-true!  "prof-base"  (llama4-moe-profile-valid? Llama4MoeModelProfile.))
    (cf-assert-true!  "prof-f16"   (llama4-moe-profile-valid? Llama4MoeF16ModelProfile.))
    (cf-assert-true!  "prof-mxfp4" (llama4-moe-profile-valid? Llama4MoeMxfp4ModelProfile.))
    (cf-assert-false! "prof-false" (llama4-moe-profile-valid? #f))
    (cf-assert-false! "prof-empty" (llama4-moe-profile-valid? (.o foo: 1)))

    ;; 3. Pre-lowered O(1) canonical LUT identity & custom POO lowering
    (let ((d-base  (llama4-moe-profile-lowered Llama4MoeModelProfile.))
          (d-base2 (llama4-moe-profile-lowered))
          (d-f16   (llama4-moe-profile-lowered Llama4MoeF16ModelProfile.))
          (d-mxfp  (llama4-moe-profile-lowered Llama4MoeMxfp4ModelProfile.))
          (d-spec  (llama4-moe-spec-profile-lowered)))
      (cf-assert-true! "lut-eq"      (eq? d-base d-base2))
      (cf-assert-eq!   "base-layers" (model-profile-desc-n-layers d-base) 48)
      (cf-assert-eq!   "f16-dtype"   (model-profile-desc-weight-dtype d-f16) 'f16)
      (cf-assert-eq!   "mxfp-dtype"  (model-profile-desc-weight-dtype d-mxfp) 'mxfp4)
      (cf-assert-true! "spec-eq"     (eq? d-spec (llama4-moe-spec-profile-lowered)))
      (cf-assert-eq!   "spec-max-w"  (spec-policy-desc-max-w d-spec) 6))

    ;; Custom valid subclass lowers cleanly; invalid profile errors fail-closed
    (let ((custom (.o (:: @ Llama4MoeModelProfile.) profile-id: 'llama4-custom)))
      (cf-assert-true! "custom-valid" (llama4-moe-profile-valid? custom))
      (cf-assert-eq!   "custom-nl"    (model-profile-desc-n-layers (llama4-moe-profile-lowered custom)) 48))
    (cf-assert-true! "lower-bad-err" (cf-rejects-error? (lambda () (llama4-moe-profile-lowered #f))))

    ;; 4. Weight-binding table fail-closed validation
    (let ((wbt1 (llama4-moe-weight-binding-table Llama4MoeModelProfile. 1))
          (wbt3 (llama4-moe-weight-binding-table Llama4MoeF16ModelProfile. 3)))
      (cf-assert-true! "wbt1-ok"     (and wbt1 #t))
      (cf-assert-true! "wbt3-ok"     (and wbt3 #t)))
    (cf-assert-true! "wbt-bad-prof"  (cf-rejects-error? (lambda () (llama4-moe-weight-binding-table #f 1))))
    (cf-assert-true! "wbt-gen-0"     (cf-rejects-error? (lambda () (llama4-moe-weight-binding-table Llama4MoeModelProfile. 0))))
    (cf-assert-true! "wbt-gen-neg"   (cf-rejects-error? (lambda () (llama4-moe-weight-binding-table Llama4MoeModelProfile. -1))))
    (cf-assert-true! "wbt-gen-str"   (cf-rejects-error? (lambda () (llama4-moe-weight-binding-table Llama4MoeModelProfile. "1"))))

    ;; 5. Plan program compilation & fail-closed rejections
    (let ((p-def (llama4-moe-plan-program Llama4MoeModelProfile. 4 'apple-metal #t 'mixed 1 'from-profile))
          (p-cpu (llama4-moe-plan-program Llama4MoeModelProfile. 2 'cpu-c11 #t 'decode 2 #f))
          (p-gpu (llama4-moe-plan-program Llama4MoeModelProfile. #f 'cuda-sm90 #f 'prefill 3 #t)))
      (cf-assert-true! "plan-def-ok" (and p-def #t))
      (cf-assert-true! "plan-cpu-ok" (and p-cpu #t))
      (cf-assert-true! "plan-gpu-ok" (and p-gpu #t)))
    (cf-assert-true! "plan-bad-prof" (cf-rejects-error? (lambda () (llama4-moe-plan-program #f 4 'apple-metal #t 'mixed 1))))
    (cf-assert-true! "plan-nl-0"     (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 0 'apple-metal #t 'mixed 1))))
    (cf-assert-true! "plan-nl-neg"   (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. -2 'apple-metal #t 'mixed 1))))
    (cf-assert-true! "plan-nl-str"   (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. "4" 'apple-metal #t 'mixed 1))))
    (cf-assert-true! "plan-bad-bk"   (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'bad-gpu #t 'mixed 1))))
    (cf-assert-true! "plan-bad-0ulp" (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'apple-metal "yes" 'mixed 1))))
    (cf-assert-true! "plan-bad-reg"  (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'apple-metal #t 'bad-reg 1))))
    (cf-assert-true! "plan-gen-0"    (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'apple-metal #t 'mixed 0))))
    (cf-assert-true! "plan-bad-qk"   (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'apple-metal #t 'mixed 1 'yes)))))

  state-check!:
  (lambda (st _idx)
    (let* ((nl  (cf-jint  (cf-jref st "nLayers")))
           (gen (cf-jint  (cf-jref st "generation")))
           (pok (cf-jbool (cf-jref st "profileValid")))
           (bok (cf-jbool (cf-jref st "backendValid")))
           (rok (cf-jbool (cf-jref st "regimeValid")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (p   (llama4-moe-plan-program Llama4MoeModelProfile. nl 'apple-metal #t 'mixed gen 'from-profile)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-pok"       pok)
      (cf-assert-true!  "st-bok"       bok)
      (cf-assert-true!  "st-rok"       rok)
      (cf-assert-true!  "st-plan-ok"   (and p #t))))

  concurrency-step!:
  (lambda (wid it)
    (let ((d   (llama4-moe-profile-lowered Llama4MoeModelProfile.))
          (sp  (llama4-moe-spec-profile-lowered))
          (gen (fx+ 1 (fxmodulo (fx+ wid it) 4))))
      (cf-assert-eq!   "w-nl"  (model-profile-desc-n-layers d) 48)
      (cf-assert-eq!   "w-mw"  (spec-policy-desc-max-w sp) 6)
      (cf-assert-true! "w-wbt" (and (llama4-moe-weight-binding-table Llama4MoeModelProfile. gen) #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nl  (cf-jint (cf-jref final-st "nLayers")))
          (gen (cf-jint (cf-jref final-st "generation"))))
      (cf-assert-true! "atk-nl-rej"  (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. nl 'apple-metal #t 'mixed 1))))
      (cf-assert-true! "atk-gen-rej" (cf-rejects-error? (lambda () (llama4-moe-weight-binding-table Llama4MoeModelProfile. gen))))
      (cf-assert-true! "atk-bk-rej"  (cf-rejects-error? (lambda () (llama4-moe-plan-program Llama4MoeModelProfile. 4 'rogue-backend #t 'mixed 1)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceLlamaMoeSafetySpec. args))
