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

    (test-case "Open POO self-tuning protocol: schema introspection, immutable derive, diff & 27B budgets"
      (let* ((mod        (.get Profiles inference-profiles))
             (schema-all ((.get mod profile-schema)))
             (schema-srv ((.get mod profile-schema) 'serving))
             (models     (.get mod models))
             (hardware   (.get mod hardware))
             (kernels    (.get mod kernels))
             (serving    (.get mod serving))
             (derive!    (.get mod derive-profile))
             (diff       (.get mod diff-profiles))
             (compose    (.get mod compose-bundle))
             (explain    (.get mod explain-bundle))
             (validate   (.get mod validate-bundle))
             (lower      (.get mod lower-bundle))
             (select-k   (.get mod select-kernel-rule))
             (patch!     (.get mod apply-tuning-patch))
             (m27b       (.get models qwen35-27b-ptq1))
             (hw-m2pro   (.get hardware apple8-m2pro-32gb))
             (k-m2pro    (.get kernels apple8-m2pro-q2t))
             (s-fast     (.get serving fast-commodity))
             ;; 1. Machine dynamically derives an immutable serving prototype via `.mix`
             (s-tuned    (derive! s-fast '((spec-window . 6) (ssm-ring-max-mib . 384))))
             (d-list     (diff s-fast s-tuned)))
        (check (>= (length schema-all) 14) => #t)
        (check (>= (length schema-srv) 8) => #t)
        ;; Base prototype MUST stay 100% immutable!
        (check (.@ s-fast spec-window) => 4)
        (check (.@ s-tuned spec-window) => 6)
        (check (.@ s-tuned ssm-ring-max-mib) => 384)
        (check (length d-list) => 2)
        ;; 2. Compose 27B x M2 Pro 32G under a strict Band-5 Audit0ULP governance floor
        (let* ((strict-floor (.o require-poo-contract?: #t
                                 require-audit-0ulp?: #t
                                 require-formal-proof?: #f))
               (bundle       (compose m27b hw-m2pro k-m2pro s-tuned
                                      governance-floor: strict-floor))
               (cp           (lower bundle))
               (exp-al       (explain bundle)))
          (check (validate bundle) => 'ok)
          (check (cdr (assq 'valid? exp-al)) => #t)
          ;; Band-5 monotonic meet MUST keep Audit0ULP=#t and latch SSM state to f32!
          (check (compiled-runtime-profile-require-audit-0ulp? cp) => #t)
          (check (compiled-runtime-profile-ssm-state-dtype cp) => 'f32)
          ;; 384 MiB / 42.75 MiB (44826624 B) = 8 rows <= 384 MiB!
          (check (compiled-runtime-profile-ssm-ring-max-rows cp) => 8)
          (check (<= (* (compiled-runtime-profile-ssm-ring-max-rows cp)
                        (compiled-runtime-profile-ssm-slot-bytes cp))
                     (* 384 1024 1024)) => #t)
          ;; Audit0ULP kernel selection MUST pick certified 0-ULP BM=8 SwiGLU (never FastCommodity!)
          (let ((k5 (select-k bundle 'fused-swiglu 'q2t 'audit 5 17408))
                (k5-fast-req (select-k bundle 'fused-swiglu 'q2t 'fast 5 17408)))
            (check (kernel-dispatch-rule-audit-0ulp-ok? k5) => #t)
            (check (kernel-dispatch-rule-kernel-name k5) => "q2t_fused_swiglu_0ulp_b8")
            ;; Even if caller asks for 'fast regime, Band-5 require-audit-0ulp? falls back to certified genesis!
            (check (kernel-dispatch-rule-audit-0ulp-ok? k5-fast-req) => #t))
          ;; 3. Agent hot-swap self-tuning patch (bumps generation, cannot weaken Band-5 floor!)
          (let-values (((b2 cp2) (patch! bundle '((spec-window . 3) (require-audit-0ulp? . #f)))))
            (check (validate b2) => 'ok)
            (check (compiled-runtime-profile-generation cp2) => 2)
            (check (compiled-runtime-profile-spec-window cp2) => 3)
            (check (compiled-runtime-profile-require-audit-0ulp? cp2) => #t)
            (check (not (= (compiled-runtime-profile-bundle-digest cp)
                           (compiled-runtime-profile-bundle-digest cp2))) => #t))
          ;; 4. Fail-closed rejection of unknown slot, out-of-domain value, and non-hot-swappable slot
          (check-exception (derive! s-fast '((nonexistent-knob . 1))) error?)
          (check-exception (derive! s-fast '((spec-window . 999))) error?)
          (check-exception (patch! bundle '((kv-dtype . f16))) error?)
          ;; 5. Model label / arch-name invariance (Lean Theorem 1)
          (let* ((m27b-renamed (.mix (object<-alist '((profile-id . opaque-sha256-model)
                                                      (family . custom-alias)))
                                     m27b))
                 (b-ren        (compose m27b-renamed hw-m2pro k-m2pro s-tuned
                                        governance-floor: strict-floor))
                 (cp-ren       (lower b-ren)))
            (check (compiled-runtime-profile-bundle-digest cp-ren)
                   => (compiled-runtime-profile-bundle-digest cp))))))))
