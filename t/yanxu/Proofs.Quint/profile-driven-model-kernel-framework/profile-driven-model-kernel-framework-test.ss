;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .o .mix object<-alist)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/inference-profiles/runtime-core
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon)
(export profile-driven-model-kernel-framework-test)

(def profile-driven-model-kernel-framework-test
  (test-suite "Proofs.Quint profile-driven-model-kernel-framework contract & POO PBT"
    (test-case "descriptor & mounted PureCAS. funflow expose Quint, Lean 4 & CBMC proofs"
      (def mod (.get Proofs.Quint profile-driven-model-kernel-framework))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'profile-driven-model-kernel-framework)
      (check (.get desc spec-file)
             => "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/profile-driven-model-kernel-framework/profile_driven_model_kernel_framework_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      (check (.get ff identity) => 'profile-driven-model-kernel-framework)
      (check (eq? (.get ff effect-class) PureCAS.) => #t)
      (check ((.get ff matches-paths?) '("dev/architecture/runtime/profile-driven-model-kernel-framework.org")) => #t)
      (check ((.get ff matches-paths?) '("profiles/inference-profiles/runtime-core.ss")) => #t)
      (check ((.get ff matches-paths?) '("profiles/inference-profiles/configs.ss")) => #t)
      (check ((.get ff matches-paths?) '("csrc/core/weight_binding.c")) => #t)
      (check ((.get ff matches-paths?) '("models/profile/objects.ss")) => #t)
      (check ((.get ff matches-paths?) '("server/runtime-profile.ss")) => #t)
      (check ((.get ff matches-paths?) '("project.sysml")) => #t)
      (check ((.get ff matches-paths?) '("README.org")) => #f))

    (test-case "PBT (Lean Thms 2 & 5): Kernel Dispatch Audit0ULP/SRAM custody & Band-5 governance floor (80 cases)"
      (let* ((pmod    (.get Profiles inference-profiles))
             (q35mod  (.get Models qwen35))
             (lower   (.get pmod lower-bundle))
             (m27b    (.get q35mod Qwen35Profile.))
             (h-m2    (.mix (.o profile-id: 'apple8-m2pro-32gb
                                backend: 'apple-metal
                                silicon-target: 'apple8-m2pro)
                            (.get pmod HardwareConfig.)))
             (k-m2    (.mix (.o profile-id: 'apple8-m2pro-q2t
                                silicon-target: 'apple8-m2pro
                                dispatch-rules: +apple8-m2pro-q2t-rules+)
                            (.get pmod KernelDispatchConfig.)))
             (s-fast  (.mix (.o profile-id: 'serving-fast
                                ssm-state-dtype: 'q8_0
                                require-audit-0ulp?: #f)
                            (.get pmod ServingConfig.)))
             (b-base  (.mix (.o model-profile: m27b
                                hardware-profile: h-m2
                                kernel-profile: k-m2
                                serving-profile: s-fast)
                            (.get pmod ProfileBundle.)))
             (gen-cfg
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 32)       ;; B
                      (gen.generator-integer-range 256 248320) ;; N
                      (gen.generator-integer-range 0 1)        ;; floor-0ulp?
                      (gen.generator-integer-range 0 1))))     ;; regime: 0=fast 1=audit
             (spec-cfg
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-cfg
                (lambda (tup)
                  (let* ((B      (list-ref tup 0))
                         (N      (list-ref tup 1))
                         (f0?    (= (list-ref tup 2) 1))
                         (reg    (if (= (list-ref tup 3) 1) 'audit 'fast))
                         (flr    (.o require-poo-contract?: #t
                                     require-audit-0ulp?: f0?
                                     require-formal-proof?: #f))
                         (b      (.mix (.o governance-floor: flr) b-base))
                         (cp     (lower b))
                         (rule   (select-kernel-dispatch-rule
                                   (compiled-runtime-profile-dispatch-rules cp)
                                   'fused-swiglu 'q2t reg B N
                                   (compiled-runtime-profile-max-sram-bytes cp)
                                   (compiled-runtime-profile-require-audit-0ulp? cp))))
                    (and (eq? (validate-compiled-runtime-profile cp) 'ok)
                         (compiled-runtime-profile-require-poo-contract? cp)
                         (or (not f0?) (compiled-runtime-profile-require-audit-0ulp? cp))
                         (or (not f0?) (eq? (compiled-runtime-profile-ssm-state-dtype cp) 'f32))
                         (<= (kernel-dispatch-rule-sram-bytes rule)
                             (compiled-runtime-profile-max-sram-bytes cp))
                         (or (not f0?) (kernel-dispatch-rule-audit-0ulp-ok? rule)))))
                spec-cfg
                name: 'kernel-dispatch-and-band5-custody-pbt
                cases: 80 seed: 20260601)))
        (require-passed rep)))

    (test-case "PBT (Lean Thms 1 & 4): SSM memory budget conservation & arch-label invariance (80 cases)"
      (let* ((pmod    (.get Profiles inference-profiles))
             (q35mod  (.get Models qwen35))
             (derive  (.get pmod derive-config))
             (lower   (.get pmod lower-bundle))
             (m27b    (.get q35mod Qwen35Profile.))
             (h-m2    (.mix (.o profile-id: 'apple8-m2pro-32gb
                                backend: 'apple-metal
                                silicon-target: 'apple8-m2pro)
                            (.get pmod HardwareConfig.)))
             (k-m2    (.mix (.o profile-id: 'apple8-m2pro-q2t
                                silicon-target: 'apple8-m2pro
                                dispatch-rules: +apple8-m2pro-q2t-rules+)
                            (.get pmod KernelDispatchConfig.)))
             (s-aud   (.get pmod ServingConfig.))
             (b-base  (.mix (.o model-profile: m27b
                                hardware-profile: h-m2
                                kernel-profile: k-m2)
                            (.get pmod ProfileBundle.)))
             (gen-cfg
              (gen.generator-sequence
                (list (gen.generator-integer-range 64 2048)  ;; ring budget MiB
                      (gen.generator-integer-range 1 32)     ;; reserved active slots
                      (gen.generator-integer-range 8 128)    ;; actual pool slots
                      (gen.generator-integer-range 1 9999))));; label rename salt
             (spec-cfg
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-cfg
                (lambda (tup)
                  (let* ((ring-mb  (list-ref tup 0))
                         (res-act  (list-ref tup 1))
                         (pool-sl  (list-ref tup 2))
                         (salt     (list-ref tup 3))
                         (s-patch  (derive s-aud `((ssm-ring-max-mib . ,ring-mb)
                                                   (reserved-active-ssm-slots . ,res-act))))
                         (m-ren    (.mix (object<-alist
                                           (list (cons 'profile-id (string->symbol (string-append "renamed-" (number->string salt))))
                                                 (cons 'family 'opaque-alias)))
                                         m27b))
                         (b1       (.mix (.o serving-profile: s-patch actual-ssm-pool-slots: pool-sl) b-base))
                         (b2       (.mix (.o model-profile: m-ren serving-profile: s-patch actual-ssm-pool-slots: pool-sl) b-base))
                         (cp1      (lower b1))
                         (cp2      (lower b2))
                         (eff-mb   (compiled-runtime-profile-ssm-ring-max-mib cp1))
                         (rows     (compiled-runtime-profile-ssm-ring-max-rows cp1))
                         (slot-b   (compiled-runtime-profile-ssm-slot-bytes cp1))
                         (sp-cap   (compiled-runtime-profile-spine-ssm-slot-cap cp1)))
                    (and (eq? (validate-compiled-runtime-profile cp1) 'ok)
                         (<= (* rows slot-b) (* eff-mb 1024 1024))
                         (<= sp-cap pool-sl)
                         (= (compiled-runtime-profile-bundle-digest cp1)
                            (compiled-runtime-profile-bundle-digest cp2)))))
                spec-cfg
                name: 'ssm-budget-and-label-invariance-pbt
                cases: 80 seed: 20260602)))
        (require-passed rep)))))
