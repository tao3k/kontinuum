;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon)
(export inference-profiles-test)

(def inference-profiles-test
  (test-suite "Profiles.inference"
    (test-case "3-axis orthogonal profiles and Band-5 monotonic governance floor"
      (let ((mod (.get Profiles inference)))
        (check (.@ (.get mod governance-floor) require-poo-contract?) => #t)
        (check (.@ (.get mod default-slots) backend-tier) => 'phase0-sim)
        (check (.@ (.get mod default-slots) kv-tiering-mode) => 'eta-predictive)
        (check (pair? (.get mod slot-specs)) => #t)))

    (test-case "Contract-driven POO Profile Configs: Qwen35Profile x M2Pro -> Band-5 & 27B budgets"
      (let* ((mod        (.get Profiles inference))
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
                   => (compiled-runtime-profile-bundle-digest cp)))

          ;; ADR-0059 Stage X-1: ConcurrencyConfig. + MemoryEnvelopeConfig. contracts & multi-axis patch-bundle
          (let* ((conc-base (.get mod ConcurrencyConfig.))
                 (mem-base  (.get mod MemoryEnvelopeConfig.))
                 (conc-8    (derive conc-base '((pool-workers . 8) (kv-slice-slabs . 128) (io-prefetch-lanes . 2))))
                 (mem-4g    (derive mem-base  '((max-unified-mb . 4096) (soft-pct . 80) (hard-pct . 92) (crit-pct . 98)
                                                (rolling-cold-layers . 12))))
                 (b-27b-4g  (.mix (.o concurrency-profile: conc-8
                                      memory-envelope: mem-4g)
                                  bundle))
                 (cp-4g     (lower b-27b-4g)))
            (check (concurrency-profile-desc-pool-workers
                     (compiled-runtime-profile-concurrency-policy cp-4g)) => 8)
            (check (concurrency-profile-desc-kv-slice-slabs
                     (compiled-runtime-profile-concurrency-policy cp-4g)) => 128)
            (check (memory-envelope-desc-max-unified-mb
                     (compiled-runtime-profile-memory-envelope cp-4g)) => 4096)
            (check (memory-envelope-desc-rolling-cold-layers
                     (compiled-runtime-profile-memory-envelope cp-4g)) => 12)
            ;; Multi-axis atomic hot-swap across serving + concurrency + memory-envelope
            (let* ((b-hot  (patch! b-27b-4g
                                   '((spec-window . 5)
                                     (min-batch-cold-dfa . 8)
                                     (cont-vm-quanta-per-tick . 3)
                                     (max-unified-mb . 5120)
                                     (rolling-cold-layers . 0))))
                   (cp-hot (lower b-hot)))
              (check (compiled-runtime-profile-spec-window cp-hot) => 5)
              (check (concurrency-profile-desc-min-batch-cold-dfa
                       (compiled-runtime-profile-concurrency-policy cp-hot)) => 8)
              (check (concurrency-profile-desc-cont-vm-quanta-per-tick
                       (compiled-runtime-profile-concurrency-policy cp-hot)) => 3)
              (check (memory-envelope-desc-max-unified-mb
                       (compiled-runtime-profile-memory-envelope cp-hot)) => 5120)
              (check (memory-envelope-desc-rolling-cold-layers
                       (compiled-runtime-profile-memory-envelope cp-hot)) => 0))
            ;; Fail-closed contract checks: non-monotonic watermarks, out-of-range workers, non-hot-swappable slots
            (check-exception (derive mem-base '((soft-pct . 95) (hard-pct . 92))) error?)
            (check-exception (derive conc-base '((pool-workers . 0))) error?)
            (check-exception (patch! b-27b-4g '((pool-workers . 16))) error?)
            (check-exception (patch! b-27b-4g '((io-prefetch-lanes . 3))) error?))

          ;; Canonical Self-Tuning Bundle Protocol (`derive-config` / `compose-bundle` / `validate-bundle` / `explain-bundle` / `lower-bundle`)
          (let* ((p-compose  (.get mod compose-bundle))
                 (p-explain  (.get mod explain-bundle))
                 (p-validate (.get mod validate-bundle))
                 (s-agent    (derive s-fast '((spec-window . 5) (ssm-ring-max-mib . 256))))
                 (b-agent    (p-compose m27b hw-m2pro k-m2pro s-agent strict-floor))
                 (v-res      (p-validate b-agent))
                 (cp-agent   (lower b-agent))
                 (exp        (p-explain b-agent))
                 (budgets    (cdr (assq 'budgets exp)))
                 (clamps     (cdr (assq 'band5-clamps exp)))
                 (digests    (cdr (assq 'digests exp))))
            (check v-res => 'ok)
            (check (compiled-runtime-profile-require-audit-0ulp? cp-agent) => #t)
            (check (compiled-runtime-profile-spec-window cp-agent) => 5)
            (check (>= (cdr (assq 'sram-headroom-bytes budgets)) 0) => #t)
            (check (not (not (memq 'audit-0ulp-enforced clamps))) => #t)
            (check (> (cdr (assq 'policy-digest digests)) 0) => #t)
            (check (> (cdr (assq 'kdt-digest digests)) 0) => #t)
            (check (= (unified-profile-bundle-digest-fnv64
                        0 0
                        (cdr (assq 'kdt-digest digests))
                        (cdr (assq 'policy-digest digests))
                        #t)
                      (unified-profile-bundle-digest-fnv64
                        0 0
                        (cdr (assq 'kdt-digest digests))
                        (cdr (assq 'policy-digest digests))
                        #t)) => #t)))))

    (test-case "Objectified KernelProfile. & Platform POO Delta Extensions (macOS Apple Silicon + CUDA)"
      (let* ((mod        (.get Profiles inference))
             (plat       (.get Profiles platforms))
             (q35-mod    (.get Models qwen35))
             (m27b       (.get q35-mod Qwen35Profile.))
             (kp-base    (.get mod KernelProfile.))
             (lower-kp   (.get mod lower-kernel-profile))
             (lower-b    (.get mod lower-bundle))
             (hw-base    (.get mod HardwareConfig.))
             (srv-base   (.get mod ServingConfig.))
             (bundle-0   (.get mod ProfileBundle.))
             (mac-hyb    (.get plat MacOSAppleSiliconHybridSsmKernelProfile.))
             (mac-ptq1   (.get plat MacOSAppleSiliconPtq1RawKernelProfile.))
             (cuda-sm90  (.get plat CudaSm90KernelProfile.)))
        ;; Neutral base KernelProfile. stays 100% hardware-agnostic (zero apple8 hardcoding)
        (check (.@ kp-base backend) => 'portable-cpu)
        (check (.@ kp-base silicon-target) => 'cpu-simd)
        (check (.@ kp-base staged-specs) => '())
        ;; Platform POO delta inheritance extends KernelProfile. cleanly
        (let ((d-hyb  (lower-kp mac-hyb))
              (d-ptq1 (lower-kp mac-ptq1))
              (d-sm90 (lower-kp cuda-sm90)))
          (check (kernel-profile-desc-id d-hyb) => 'apple8-hybrid-ssm)
          (check (kernel-profile-desc-backend d-hyb) => 'apple-metal)
          (check (>= (length (kernel-profile-desc-staged-specs d-hyb)) 12) => #t)
          (check (kernel-profile-desc-id d-ptq1) => 'apple8-ptq1-raw)
          (check (kernel-profile-desc-require-audit-0ulp? d-ptq1) => #t)
          (check (length (kernel-profile-desc-staged-specs d-ptq1)) => 3)
          (check (kernel-profile-desc-id d-sm90) => 'cuda-sm90)
          (check (kernel-profile-desc-backend d-sm90) => 'cuda)
          (check (>= (length (kernel-profile-desc-staged-specs d-sm90)) 8) => #t)
          ;; Direct POO `.mix` delta override lowers deterministically
          (let* ((mac-custom (.mix (.o profile-id: 'apple8-m2pro-custom-ptq1) mac-ptq1))
                 (d-custom   (lower-kp mac-custom)))
            (check (kernel-profile-desc-id d-custom) => 'apple8-m2pro-custom-ptq1)
            (check (not (= (kernel-profile-digest-fnv64 d-custom)
                           (kernel-profile-digest-fnv64 d-ptq1))) => #t))
          ;; Platform HardwareProfile. + KernelProfile. plug straight into ProfileBundle.
          (let* ((mac-hw   (.get plat MacOSAppleSiliconHardwareProfile.))
                 (mac-m4   (.get plat MacOSAppleSiliconM4MaxHardwareProfile.))
                 (cu89-hw  (.get plat CudaSm89HardwareProfile.))
                 (cu90-hw  (.get plat CudaSm90HardwareProfile.))
                 (bundle   (.mix (.o model-profile: m27b
                                     hardware-profile: mac-hw
                                     kernel-profile: mac-hyb
                                     serving-profile: srv-base)
                                 bundle-0))
                 (cp       (lower-b bundle)))
            (check (.@ mac-hw silicon-target) => 'apple8-m2pro)
            (check (.@ mac-m4 ram-mib) => 131072)
            (check (.@ cu89-hw max-sram-bytes) => 49152)
            (check (.@ cu90-hw smp-workers) => 16)
            (check (compiled-runtime-profile-require-audit-0ulp? cp) => #t)
            (check (> (compiled-runtime-profile-bundle-digest cp) 0) => #t)))))

    (test-case "Modular single-file Qwen4-MoE POO ModelProfile & SpecProfile under Profiles.inference"
      (let* ((mod   (.get Profiles inference))
             (q4    (.get mod Qwen4MoeModelProfile.))
             (q4mx  (.get mod Qwen4MoeMxfp4ModelProfile.))
             (q4ptq (.get mod Qwen4MoePtq1ModelProfile.))
             (q4sp  (.get mod Qwen4MoeSpecProfile.)))
        (check (.@ q4 profile-id) => 'qwen4-35b-a3b-moe)
        (check (.@ q4 n-layers) => 40)
        (check (.@ q4 hc-count) => 4)
        (check (.@ q4 n-routed-experts) => 256)
        (check (.@ q4 has-mtp-head?) => #t)
        (check (.@ q4mx weight-dtype) => 'mxfp4)
        (check (.@ q4ptq weight-dtype) => 'ptq1_0)
        (check (.@ q4sp max-window) => 6)
        (check (.@ q4sp ple-prefetch-q-cap) => 16)
        (check (eq? (.call q4 .validate) q4) => #t)
        (check (eq? (.call q4mx .validate) q4mx) => #t)
        (check (eq? (.call q4ptq .validate) q4ptq) => #t)
        (check (eq? (.call q4sp .validate) q4sp) => #t)
        (check (model-profile-desc-n-layers (.call q4 .lower)) => 40)
        (check (spec-policy-desc-max-w (.call q4sp .lower)) => 6)))

    (test-case "O(1) ModelProfileCatalog, list-model-profiles & resolve-model-profile under Profiles.inference"
      (check (.has? Profiles inference) => #t)
      (check (.has? Profiles inference-profiles) => #f)
      (let* ((mod     (.get Profiles inference))
             (list-fn (.get mod list-model-profiles))
             (resolve (.get mod resolve-model-profile))
             (catalog (.get mod ModelProfileCatalog))
             (ids     (list-fn))
             (ds      (resolve 'deepseek-v3))
             (l4      (resolve 'llama4-moe))
             (g4m     (resolve 'gemma4-moe))
             (g4d     (resolve 'gemma4-dense)))
        (check (>= (length ids) 14) => #t)
        (for-each
          (lambda (pid) (check (not (not (memq pid ids))) => #t))
          '(qwen4-35b-a3b-moe deepseek-v3-671b-mla-moe llama4-scout-17b-16e
            gemma4-26b-a4b-moe gemma4-26b-a4b-moe-ptq1 gemma4-31b-dense))
        (check (resolve 'unknown-nonexistent-model) => #f)
        (check (eq? (resolve 'gemma4) g4m) => #t)
        (check (eq? (.get catalog deepseek-v3-671b-mla-moe) ds) => #t)
        (check (eq? (.get catalog llama4-scout-17b-16e) l4) => #t)
        (check (eq? (.get catalog gemma4-26b-a4b-moe) g4m) => #t)
        (check (eq? (.get catalog gemma4-31b-dense) g4d) => #t)
        (check (.@ g4m sliding-window) => 1024)
        (check (.@ g4m global-head-dim) => 512)
        (check (.@ g4m attention-k-eq-v?) => #t)
        (check (.@ g4d n-layers) => 60)))))
