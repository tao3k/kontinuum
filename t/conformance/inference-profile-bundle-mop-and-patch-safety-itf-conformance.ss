;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/configs.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/inference/configs)

(include "conformance-funflow-runner.ss")

(def +strict-floor+
  (.o require-poo-contract?: #t
      require-audit-0ulp?: #t
      require-formal-proof?: #f))

(.def (InferenceProfileBundleMopSpec. @ ConformanceFunflowSpec.)
  target-name:          "inference-profile-bundle-mop-and-patch-safety"
  source-path:          "profiles/inference/configs.ss"
  boundary-probe-id:    "inference-profile-bundle-mop-and-patch-safety:mop-bundle-compose-lower-and-hotswap-bounds"
  concurrency-probe-id: "inference-profile-bundle-mop-and-patch-safety:concurrent-8thread-derive-compose-and-patch-storm"
  attack-probe-id:      "inference-profile-bundle-mop-and-patch-safety:attack:spoofed-floor-bool-dup-patch-or-unknown-state-kind-bypass"
  worker-threads:       8
  worker-iters:         5

  replay-state!:
  (lambda (st)
    (let ((gen  (cf-jint (cf-jref st "generation")))
          (sw   (cf-jint (cf-jref st "specWindow")))
          (rpoo (cf-jref st "requirePooContract"))
          (raud (cf-jref st "requireAudit0Ulp"))
          (dups (cf-jint (cf-jref st "duplicatePatchKeys"))))
      (cf-assert-true! "trace-gen-pos" (fx>= gen 1))
      (cf-assert-true! "trace-sw-range" (and (fx>= sw 1) (fx<= sw 16)))
      (cf-assert-true! "trace-rpoo" (eq? rpoo #t))
      (cf-assert-true! "trace-raud" (eq? raud #t))
      (cf-assert-eq! "trace-zero-dups" dups 0)
      (let* ((srv (derive-config ServingProfile. `((spec-window . ,sw))))
             (b   (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. srv +strict-floor+))
             (cp  (lower-bundle b)))
        (cf-assert-eq! "trace-validate-ok" (validate-bundle b) 'ok)
        (cf-assert-eq! "trace-sw-match" (compiled-runtime-profile-spec-window cp) sw)
        (cf-assert-eq! "trace-audit-latched" (compiled-runtime-profile-require-audit-0ulp? cp) #t))))

  boundary-check!:
  (lambda ()
    ;; 1. All 8 prototype `.validated` / `.lowered` / checked classes
    (cf-assert-true! "model-class-ok" (element? ModelProfileClass ModelProfile.))
    (cf-assert-true! "hw-class-ok" (element? HardwareProfileClass HardwareProfile.))
    (cf-assert-true! "kd-class-ok" (element? KernelDispatchProfileClass KernelDispatchProfile.))
    (cf-assert-true! "kp-class-ok" (element? KernelProfileClass KernelProfile.))
    (cf-assert-true! "spec-class-ok" (element? SpeculationProfileClass SpeculationProfile.))
    (cf-assert-true! "hssm-class-ok" (element? HybridSsmSpecProfileClass HybridSsmSpecProfile.))
    (cf-assert-true! "srv-class-ok" (element? ServingProfileClass ServingProfile.))
    (cf-assert-true! "conc-class-ok" (element? ConcurrencyProfileClass ConcurrencyProfile.))
    (cf-assert-true! "mem-class-ok" (element? MemoryEnvelopeProfileClass MemoryEnvelopeProfile.))
    (cf-assert-true! "bundle-class-ok" (element? ProfileBundleClass ProfileBundle.))
    (cf-assert-true! "tight-4gb-w-refined"
      (andmap (lambda (w) (<= w 15)) (.@ TightMem4GBSpecProfile. w-candidates)))

    ;; 2. KernelProfile state-kind lowering & unknown state-kind rejection
    (let* ((kp-any (lower-kernel-profile KernelProfile.))
           (kp-mla (lower-kernel-profile (.mix (.o state-kind: 'mla-latent) KernelProfile.)))
           (kp-ssm (lower-kernel-profile (.mix (.o state-kind: 'ssm-snapshot) KernelProfile.)))
           (kp-kv  (lower-kernel-profile (.mix (.o state-kind: 'paged-kv) KernelProfile.)))
           (kp-bad (.mix (.o state-kind: 'bogus-kind) KernelProfile.)))
      (cf-assert-true! "kp-any-ok" (kernel-profile-desc? kp-any))
      (cf-assert-true! "kp-mla-ok" (kernel-profile-desc? kp-mla))
      (cf-assert-true! "kp-ssm-ok" (kernel-profile-desc? kp-ssm))
      (cf-assert-true! "kp-kv-ok"  (kernel-profile-desc? kp-kv))
      (cf-assert-true! "kp-bad-rejected" (cf-rejects-error? (lambda () (lower-kernel-profile kp-bad)))))

    ;; 3. SpeculationProfile lowering, arch/regime dispatch & negative ssm-slot-bytes rejection
    (let ((sp1 (lower-spec-profile GqaCodeEditSpecProfile.))
          (sp2 (select-spec-profile-for-arch 'gqa-dense GqaCodeEditSpecProfile.))
          (sp3 (select-spec-profile-for-arch 'hybrid-ssm HybridSsmSpecProfile.))
          (sp4 (admit-spec-profile-for-regime 'audit-0ulp HybridSsmSpecProfile. 44826624))
          (sp5 (admit-spec-profile-for-regime 'fast-commodity GqaCodeEditSpecProfile. 0)))
      (cf-assert-true! "sp1-ok" (spec-policy-desc? sp1))
      (cf-assert-true! "sp2-ok" (spec-policy-desc? sp2))
      (cf-assert-true! "sp3-ok" (spec-policy-desc? sp3))
      (cf-assert-true! "sp4-ok" (spec-policy-desc? sp4))
      (cf-assert-true! "sp5-ok" (spec-policy-desc? sp5))
      (cf-assert-true! "admit-rejects-neg-ssm"
        (cf-rejects-error? (lambda () (admit-spec-profile-for-regime 'audit-0ulp GqaCodeEditSpecProfile. -1)))))

    ;; 4. derive-config immutability & duplicate/malformed patch rejection
    (let ((s1 (derive-config ServingProfile. '((spec-window . 6) (ssm-ring-max-mib . 256)))))
      (cf-assert-eq! "derive-immut-orig" (.@ ServingProfile. spec-window) 4)
      (cf-assert-eq! "derive-new-val" (.@ s1 spec-window) 6)
      (cf-assert-true! "derive-rejects-dup-key"
        (cf-rejects-error? (lambda () (derive-config ServingProfile. '((spec-window . 4) (spec-window . 6))))))
      (cf-assert-true! "derive-rejects-bad-entry"
        (cf-rejects-error? (lambda () (derive-config ServingProfile. '(not-a-pair)))))
      (cf-assert-true! "derive-rejects-unknown"
        (cf-rejects-error? (lambda () (derive-config ServingProfile. '((unknown-knob . 1)))))))

    ;; 5. compose-bundle strict boolean meet, Band-5 floor, explain, validate, and multi-axis patch-bundle
    (let* ((s-fast (.mix (.o require-audit-0ulp?: #f) ServingProfile.))
           (b1     (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. s-fast +strict-floor+))
           (cp1    (lower-bundle b1))
           (exp1   (explain-bundle b1)))
      (cf-assert-eq! "bundle-valid" (validate-bundle b1) 'ok)
      (cf-assert-eq! "bundle-audit-latched" (compiled-runtime-profile-require-audit-0ulp? cp1) #t)
      (cf-assert-true! "explain-nonempty" (pair? exp1))
      ;; Hot-swap across serving + concurrency + memory-envelope, preserving Band-5 floor
      (let* ((b2  (patch-bundle b1 '((spec-window . 5) (require-audit-0ulp? . #f)
                                     (min-batch-cold-dfa . 8) (max-unified-mb . 4096))))
             (cp2 (lower-bundle b2)))
        (cf-assert-eq! "patch-gen-2" (compiled-runtime-profile-generation cp2) 2)
        (cf-assert-eq! "patch-sw-5" (compiled-runtime-profile-spec-window cp2) 5)
        (cf-assert-eq! "patch-floor-preserved" (compiled-runtime-profile-require-audit-0ulp? cp2) #t))
      ;; Fail-closed rejections on patch-bundle & compose-bundle & validate-bundle
      (cf-assert-true! "patch-rejects-dup"
        (cf-rejects-error? (lambda () (patch-bundle b1 '((spec-window . 3) (spec-window . 5))))))
      (cf-assert-true! "patch-rejects-non-hotswap"
        (cf-rejects-error? (lambda () (patch-bundle b1 '((kv-dtype . f16))))))
      (cf-assert-true! "compose-rejects-spoofed-bool"
        (cf-rejects-error? (lambda ()
          (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. ServingProfile.
                          (.o require-poo-contract?: "false" require-audit-0ulp?: #f require-formal-proof?: #f)))))
      (cf-assert-true! "compose-rejects-poo-false"
        (cf-rejects-error? (lambda ()
          (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile.
                          (.mix (.o require-poo-contract?: #f) ServingProfile.)
                          (.o require-poo-contract?: #f require-audit-0ulp?: #f require-formal-proof?: #f)))))
      (cf-assert-true! "compose-rejects-non-obj"
        (cf-rejects-error? (lambda ()
          (compose-bundle #f HardwareProfile. KernelDispatchProfile. ServingProfile. +strict-floor+))))
      (cf-assert-true! "validate-non-obj-invalid"
        (and (pair? (validate-bundle #f)) (eq? (car (validate-bundle #f)) 'invalid))))

    ;; 6. slot-schema inspection
    (cf-assert-true! "schema-all-rich" (>= (length (slot-schema 'all)) 14))
    (cf-assert-true! "schema-serving-subset" (< (length (slot-schema 'serving)) (length (slot-schema 'all)))))

  properties:
  (list
    (cf-property 'hotswap-generation-and-floor-monotone
      (gen-fixnum-range 1 8)
      (lambda (_spec w)
        (let* ((b0 (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. ServingProfile. +strict-floor+))
               (b1 (patch-bundle b0 `((spec-window . ,w) (require-audit-0ulp? . #f))))
               (cp (lower-bundle b1)))
          (and (= (compiled-runtime-profile-generation cp) 2)
               (= (compiled-runtime-profile-spec-window cp) w)
               (compiled-runtime-profile-require-audit-0ulp? cp))))
      trials: 16 seed: 31401))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((w  (fx+ 1 (fxmodulo (fx+ tid iter) 8)))
           (b0 (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. ServingProfile. +strict-floor+))
           (b1 (patch-bundle b0 `((spec-window . ,w) (min-batch-cold-dfa . ,(fx+ 2 (fxmodulo tid 4))))))
           (cp (lower-bundle b1)))
      (cf-assert-eq! "conc-valid" (validate-bundle b1) 'ok)
      (cf-assert-eq! "conc-gen2" (compiled-runtime-profile-generation cp) 2)
      (cf-assert-eq! "conc-sw" (compiled-runtime-profile-spec-window cp) w)
      (cf-assert-eq! "conc-audit" (compiled-runtime-profile-require-audit-0ulp? cp) #t)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sw   (cf-jint (cf-jref final-st "specWindow")))
          (rpoo (cf-jref final-st "requirePooContract"))
          (dups (cf-jint (cf-jref final-st "duplicatePatchKeys"))))
      (and (or (fx<= sw 0) (not rpoo) (fx> dups 0))
           (cf-rejects-error? (lambda ()
             (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. ServingProfile.
                             (.o require-poo-contract?: "false" require-audit-0ulp?: #f require-formal-proof?: #f))))
           (cf-rejects-error? (lambda ()
             (patch-bundle (compose-bundle ModelProfile. HardwareProfile. KernelDispatchProfile. ServingProfile. +strict-floor+)
                           '((spec-window . 4) (spec-window . 6)))))
           (cf-rejects-error? (lambda ()
             (lower-kernel-profile (.mix (.o state-kind: 'bogus-kind) KernelProfile.))))))))

(def (main . args)
  (conformance-funflow-main! InferenceProfileBundleMopSpec. args))
