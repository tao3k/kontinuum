;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal Contract-Driven Gerbil-POO Profile Configs & Zero-POO Lowering
;;; (`profiles/inference-profiles/poo-profiles.ss`):
;;;
;;;   Profiles are plain declarative POO Config prototypes constrained by
;;;   explicit `ObjectContract.`s (`types.ss`). Concrete models (such as
;;;   `models/qwen35/objects.ss`) and hardware targets simply mix/override the
;;;   slots that differ via `.mix` or `derive-config`, satisfy the contract,
;;;   and lower straight into zero-POO AOT `compiled-runtime-profile`.

(import (only-in :clan/poo/object .def .o .@ .mix object<-alist)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/types/object-contract diagnose)
        "runtime-core.ss"
        "types.ss")

(export ModelConfig.
        HardwareConfig.
        KernelDispatchConfig.
        ServingConfig.
        ProfileBundle.
        slot-schema
        derive-config
        lower-bundle
        patch-bundle)

;;; =========================================================================
;;; 1. Five Base Declarative POO Config Prototypes (Zero Hardcoded Model Zoo)
;;; =========================================================================

(.def ModelConfig.
  profile-id: 'default
  family: 'gqa-dense
  state-kind: 'paged-kv
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 294912
  n-layers: 32
  weight-dtype: 'q4_0
  prefix-publish-policy: 'block-aligned
  tier3-cartridge-mode: 'kslab-only
  default-spec-window: 4
  default-prefill-chunk: 512)

(.def HardwareConfig.
  profile-id: 'portable-cpu-32gb
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  max-sram-bytes: 32768
  ram-mib: 32768
  ssm-pool-mib: 4096
  ssm-ring-max-mib: 512
  tier3-disk-mib: 8192
  smp-workers: 8)

(.def KernelDispatchConfig.
  profile-id: 'portable-cpu-dispatch
  silicon-target: 'cpu-simd
  dispatch-rules: +portable-cpu-rules+)

(.def ServingConfig.
  profile-id: 'serving-audit-0ulp
  weight-mem-mode: 'mmap-q2t
  kv-dtype: 'q8_0
  ssm-state-dtype: 'f32
  spec-window: 4
  prefill-chunk-tokens: 512
  tier3-enabled?: #t
  ssm-ring-max-mib: 512
  reserved-active-ssm-slots: 4
  require-poo-contract?: #t
  require-audit-0ulp?: #t
  require-formal-proof?: #f)

(.def ProfileBundle.
  model-profile: ModelConfig.
  hardware-profile: HardwareConfig.
  kernel-profile: KernelDispatchConfig.
  serving-profile: ServingConfig.
  governance-floor: (.o require-poo-contract?: #t
                        require-audit-0ulp?: #f
                        require-formal-proof?: #f)
  actual-ssm-pool-slots: -1
  generation: 1)

;;; =========================================================================
;;; 2. Four Contract-Checked Operations (Schema / Derive / Lower / Hot-Patch)
;;; =========================================================================

(def (state-kind-sym->code (sym : :symbol)) => :fixnum
  (case sym
    ((mla-latent) 1)
    ((ssm-snapshot) 2)
    (else 0)))

(def (slot-schema (axis : :symbol)) => :list
  (let ((all (map (lambda (m)
                    (using (s m :- profile-slot-meta)
                      `((name . ,s.name)
                        (axis . ,s.axis)
                        (type . ,s.value-type)
                        (domain . ,s.domain)
                        (unit . ,s.unit)
                        (combiner . ,s.combiner)
                        (hot-swappable? . ,s.hot-swappable?)
                        (description . ,s.doc))))
                  +runtime-profile-slot-schema+)))
    (if (eq? axis 'all)
      all
      (filter (lambda (a) (eq? (cdr (assq 'axis a)) axis)) all))))

;; Immutable C4 config derivation with schema bounds + contract check.
(def (derive-config base-cfg (patch-alist : :list))
  (let ((res (validate-profile-patch-alist patch-alist #f)))
    (unless (eq? res 'ok)
      (error "Invalid profile config patch" res)))
  (let ((derived (.mix (object<-alist patch-alist) base-cfg)))
    (cond
     ((element? ModelRuntimeConfigContract base-cfg)
      (unless (element? ModelRuntimeConfigContract derived)
        (error "Derived ModelConfig violated contract" (diagnose ModelRuntimeConfigContract derived))))
     ((element? HardwareProfileContract base-cfg)
      (unless (element? HardwareProfileContract derived)
        (error "Derived HardwareConfig violated contract" (diagnose HardwareProfileContract derived))))
     ((element? KernelDispatchProfileContract base-cfg)
      (unless (element? KernelDispatchProfileContract derived)
        (error "Derived KernelDispatchConfig violated contract" (diagnose KernelDispatchProfileContract derived))))
     ((element? ServingProfileContract base-cfg)
      (unless (element? ServingProfileContract derived)
        (error "Derived ServingConfig violated contract" (diagnose ServingProfileContract derived))))
     ((element? ProfileBundleContract base-cfg)
      (unless (element? ProfileBundleContract derived)
        (error "Derived ProfileBundle violated contract" (diagnose ProfileBundleContract derived)))))
    derived))

;; Lower any `ProfileBundleContract`-conforming config to zero-POO AOT `compiled-runtime-profile`.
(def (lower-bundle bundle) => compiled-runtime-profile
  (unless (element? ProfileBundleContract bundle)
    (error "Invalid ProfileBundle config" (diagnose ProfileBundleContract bundle)))
  (let* ((mp (.@ bundle model-profile))
         (hp (.@ bundle hardware-profile))
         (kp (.@ bundle kernel-profile))
         (sp (.@ bundle serving-profile))
         (fl (.@ bundle governance-floor))
         (m-desc (model-profile-desc
                   (.@ mp profile-id) (.@ mp family)
                   (state-kind-sym->code (.@ mp state-kind))
                   (.@ mp decoupled-ssm?) (.@ mp ssm-slot-bytes)
                   (.@ mp kv-block-bytes) (.@ mp n-layers) (.@ mp weight-dtype)
                   (.@ mp prefix-publish-policy) (.@ mp tier3-cartridge-mode)
                   (.@ mp default-spec-window) (.@ mp default-prefill-chunk)
                   '(tok-embed rms-final)))
         (h-desc (hardware-profile-desc
                   (.@ hp profile-id) (.@ hp backend) (.@ hp silicon-target)
                   (.@ hp max-sram-bytes) (.@ hp ram-mib) (.@ hp ssm-pool-mib)
                   (.@ hp ssm-ring-max-mib) (.@ hp tier3-disk-mib) (.@ hp smp-workers)))
         (s-desc (serving-profile-desc
                   (.@ sp profile-id) (.@ sp weight-mem-mode) (.@ sp kv-dtype)
                   (.@ sp ssm-state-dtype) (.@ sp spec-window)
                   (.@ sp prefill-chunk-tokens) (.@ sp tier3-enabled?)
                   (.@ sp ssm-ring-max-mib) (.@ sp reserved-active-ssm-slots)
                   (.@ sp require-poo-contract?) (.@ sp require-audit-0ulp?)
                   (.@ sp require-formal-proof?))))
    (compose-runtime-profile
      m-desc h-desc (.@ kp dispatch-rules) s-desc
      (.@ fl require-poo-contract?)
      (.@ fl require-audit-0ulp?)
      (.@ fl require-formal-proof?)
      (.@ bundle actual-ssm-pool-slots)
      (.@ bundle generation))))

;; Safe online hot-swap patch on a bundle's serving config (enforces hot-swappable? + Band-5 floor).
(def (patch-bundle bundle (patch-alist : :list))
  (unless (element? ProfileBundleContract bundle)
    (error "Invalid ProfileBundle config" (diagnose ProfileBundleContract bundle)))
  (let ((res (validate-profile-patch-alist patch-alist #t)))
    (unless (eq? res 'ok)
      (error "Hot-swap tuning patch rejected" res)))
  (let* ((next-srv (derive-config (.@ bundle serving-profile) patch-alist))
         (next-gen (fx+ (.@ bundle generation) 1))
         (next-b   (.mix (.o serving-profile: next-srv generation: next-gen) bundle)))
    ;; Validate lowered runtime profile fail-closed before returning next generation.
    (lower-bundle next-b)
    next-b))
