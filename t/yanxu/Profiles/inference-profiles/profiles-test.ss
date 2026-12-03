;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/inference-profiles/runtime-core)
(export inference-profiles-test)

(def inference-profiles-test
  (test-suite "Profiles.inference-profiles"
    (test-case "3-axis orthogonal profiles and Band-5 monotonic governance floor"
      (let ((mod (.get Profiles inference-profiles)))
        (check (.@ (.get mod governance-floor) require-poo-contract?) => #t)
        (check (.@ (.get mod default-slots) backend-tier) => 'phase0-sim)
        (check (.@ (.get mod default-slots) kv-tiering-mode) => 'eta-predictive)
        (check (pair? (.get mod slot-specs)) => #t)))

    (test-case "Contract-driven POO Profile Configs: Qwen35Profile x M2Pro -> Band-5 & 27B budgets"
      (let* ((mod        (.get Profiles inference-profiles))
             (q35-mod    (.get Models qwen35))
             (m27b       (.get q35-mod Qwen35Profile.))
             (hw-base    (.get mod HardwareConfig.))
             (kd-base    (.get mod KernelDispatchConfig.))
             (srv-base   (.get mod ServingConfig.))
             (bundle-0   (.get mod ProfileBundle.))
             (schema     (.get mod slot-schema))
             (derive     (.get mod derive-config))
             (lower      (.get mod lower-bundle))
             (patch!     (.get mod patch-bundle))
             ;; Declarative POO Config overrides (zero hardcoded class zoo!)
             (hw-m2pro   (.mix (.o profile-id: 'apple8-m2pro-32gb
                                   backend: 'apple-metal
                                   silicon-target: 'apple8-m2pro)
                               hw-base))
             (k-m2pro    (.mix (.o profile-id: 'apple8-m2pro-q2t
                                   silicon-target: 'apple8-m2pro
                                   dispatch-rules: +apple8-m2pro-q2t-rules+)
                               kd-base))
             (s-fast     (.mix (.o profile-id: 'serving-fast
                                   ssm-state-dtype: 'q8_0
                                   require-audit-0ulp?: #f)
                               srv-base))
             ;; Machine dynamically derives an immutable serving config via `derive-config`
             (s-tuned    (derive s-fast '((spec-window . 6) (ssm-ring-max-mib . 384)))))
        (check (>= (length (schema 'all)) 14) => #t)
        (check (>= (length (schema 'serving)) 8) => #t)
        ;; Base config stays 100% immutable!
        (check (.@ s-fast spec-window) => 4)
        (check (.@ s-tuned spec-window) => 6)
        (check (.@ s-tuned ssm-ring-max-mib) => 384)
        ;; Compose unified bundle directly via `.mix` onto `ProfileBundle.`
        (let* ((strict-floor (.o require-poo-contract?: #t
                                 require-audit-0ulp?: #t
                                 require-formal-proof?: #f))
               (bundle       (.mix (.o model-profile: m27b
                                       hardware-profile: hw-m2pro
                                       kernel-profile: k-m2pro
                                       serving-profile: s-tuned
                                       governance-floor: strict-floor)
                                   bundle-0))
               (cp           (lower bundle)))
          ;; Band-5 monotonic meet MUST keep Audit0ULP=#t and latch SSM state to f32!
          (check (compiled-runtime-profile-require-audit-0ulp? cp) => #t)
          (check (compiled-runtime-profile-ssm-state-dtype cp) => 'f32)
          ;; 384 MiB / 42.75 MiB (44826624 B) = 8 rows <= 384 MiB!
          (check (compiled-runtime-profile-ssm-ring-max-rows cp) => 8)
          (check (<= (* (compiled-runtime-profile-ssm-ring-max-rows cp)
                        (compiled-runtime-profile-ssm-slot-bytes cp))
                     (* 384 1024 1024)) => #t)
          ;; Audit0ULP kernel selection MUST pick certified 0-ULP BM=8 SwiGLU
          (let ((k5 (select-kernel-dispatch-rule
                      (compiled-runtime-profile-dispatch-rules cp)
                      'fused-swiglu 'q2t 'audit 5 17408 32768 #t))
                (k5-fast (select-kernel-dispatch-rule
                           (compiled-runtime-profile-dispatch-rules cp)
                           'fused-swiglu 'q2t 'fast 5 17408 32768 #t)))
            (check (kernel-dispatch-rule-audit-0ulp-ok? k5) => #t)
            (check (kernel-dispatch-rule-kernel-name k5) => "q2t_fused_swiglu_0ulp_b8")
            (check (kernel-dispatch-rule-audit-0ulp-ok? k5-fast) => #t))
          ;; Agent hot-swap tuning patch (bumps generation, cannot weaken Band-5 floor!)
          (let* ((b2  (patch! bundle '((spec-window . 3) (require-audit-0ulp? . #f))))
                 (cp2 (lower b2)))
            (check (compiled-runtime-profile-generation cp2) => 2)
            (check (compiled-runtime-profile-spec-window cp2) => 3)
            (check (compiled-runtime-profile-require-audit-0ulp? cp2) => #t)
            (check (not (= (compiled-runtime-profile-bundle-digest cp)
                           (compiled-runtime-profile-bundle-digest cp2))) => #t))
          ;; Fail-closed rejection of unknown slot, out-of-domain value, and non-hot-swappable slot
          (check-exception (derive s-fast '((nonexistent-knob . 1))) error?)
          (check-exception (derive s-fast '((spec-window . 999))) error?)
          (check-exception (patch! bundle '((kv-dtype . f16))) error?)
          ;; Model label / arch-name invariance (Lean Theorem 1)
          (let* ((m27b-renamed (.mix (.o profile-id: 'opaque-sha256-model family: 'custom-alias) m27b))
                 (b-ren        (.mix (.o model-profile: m27b-renamed) bundle))
                 (cp-ren       (lower b-ren)))
            (check (compiled-runtime-profile-bundle-digest cp-ren)
                   => (compiled-runtime-profile-bundle-digest cp))))))))
