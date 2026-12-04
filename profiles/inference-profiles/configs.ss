;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal Contract-Driven Profile Configs & Zero-POO Lowering
;;; (`profiles/inference-profiles/configs.ss`):
;;;
;;;   Profiles are plain declarative prototype configs constrained by explicit
;;;   `ObjectContract.`s (`types.ss`). Concrete models (such as
;;;   `models/qwen35/objects.ss`) and hardware targets simply mix/override the
;;;   slots that differ via `.mix` or `derive-config`, satisfy the contract,
;;;   and lower straight into zero-POO AOT `compiled-runtime-profile`.

(import (only-in :clan/poo/object .def .o .@ .call .mix object<-alist)
        (only-in :clan/poo/type define-type Type. element?)
        (only-in :clan/poo/mop .defgeneric .defmethod .new/checked prototype-instance?)
        (only-in :clan/poo/types/object-contract diagnose)
        "runtime-core.ss"
        "kernel-profile.ss"
        "spec-profile.ss"
        "types.ss")

(export ModelConfig.
        HardwareConfig.
        KernelDispatchConfig.
        KernelProfile.
        SpeculationProfile.
        GqaCodeEditSpecProfile.
        HybridSsmSpecProfile.
        TightMem4GBSpecProfile.
        SpeculationProfileClass
        HybridSsmSpecProfileClass
        spec-profile-lowered
        spec-profile-admit
        select-spec-profile-for-arch
        admit-spec-profile-for-regime
        SpeculationConfig.
        GqaCodeEditSpecConfig.
        HybridSsmSpecConfig.
        TightMem4GBSpecConfig.
        ServingConfig.
        ConcurrencyConfig.
        MemoryEnvelopeConfig.
        ProfileBundle.
        slot-schema
        derive-config
        compose-bundle
        validate-bundle
        explain-bundle
        lower-kernel-profile
        lower-spec-profile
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

(.def KernelProfile.
  profile-id: 'default-kernel-profile
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  state-kind: 'any
  weight-dtype: 'any
  dispatch-rules: +portable-cpu-rules+
  staged-specs: '()
  require-audit-0ulp?: #t
  max-sram-bytes: 32768)

;; Helper lowering validated SpeculationProfile. slots into zero-POO AOT `spec-policy-desc`.
(def (lower-spec-profile-slots sp) => spec-policy-desc
  (overlay-spec-policy
    +spec-policy-gqa-code-edit+
    (.@ sp profile-id)
    max-w: (.@ sp max-w)
    max-ngram: (.@ sp max-ngram)
    min-ngram: (.@ sp min-ngram)
    hash-probes: (.@ sp hash-probes)
    own-scans: (.@ sp own-scans)
    ssm-stride-low: (.@ sp ssm-stride-low)
    ssm-stride-high: (.@ sp ssm-stride-high)
    ssm-stride-thresh: (.@ sp ssm-stride-thresh)
    ssm-ring-max-mib: (.@ sp ssm-ring-max-mib)
    ssm-ring-write-ms-per-mb: (with-catch (lambda (_) 0.0) (lambda () (.@ sp ssm-ring-write-ms-per-mb)))
    ssm-rollback-ms-per-mb: (with-catch (lambda (_) 0.0) (lambda () (.@ sp ssm-rollback-ms-per-mb)))
    ssm-sync-ms: (with-catch (lambda (_) 0.0) (lambda () (.@ sp ssm-sync-ms)))
    cohort-gate-pct: (.@ sp cohort-gate-pct)
    cohort-hi-prob: (with-catch (lambda (_) 0.70) (lambda () (.@ sp cohort-hi-prob)))
    allow-hetero-hijack?: (if (.@ sp allow-hetero-hijack?) 'true 'false)
    w-candidates: (with-catch (lambda (_) '()) (lambda () (.@ sp w-candidates)))
    deep-mlen-thresh: (with-catch (lambda (_) 8) (lambda () (.@ sp deep-mlen-thresh)))
    deep-prior-weight: (with-catch (lambda (_) 0.85) (lambda () (.@ sp deep-prior-weight)))
    normal-prior-weight: (with-catch (lambda (_) 0.60) (lambda () (.@ sp normal-prior-weight)))))

;; Idiomatic POO Speculation Profile Prototype Hierarchy (ADR-0072 + poo-mop-coding-style.org):
;;   - Native `(.def (Name @ Parent.) ...)` with self-bound method slots (`.validate`, `.lower`, `.admit`).
;;   - Zero redundant wrapper macros; `=>` slot refinement preserves open recursion.
;;   - `:clan/poo/mop` `.defgeneric`/`.defmethod` for single- and multi-arg dispatch + `.new/checked` admission.
(.def (SpeculationProfile. self [])
  profile-id: 'spec-gqa-code-edit
  max-w: +spec-alloc-max-w+
  max-ngram: +spec-alloc-max-ngram+
  min-ngram: 2
  hash-probes: +spec-alloc-hash-probes+
  own-scans: +spec-alloc-own-scans+
  ssm-stride-low: 1
  ssm-stride-high: 1
  ssm-stride-thresh: 32
  ssm-ring-max-mib: 512
  ssm-ring-write-ms-per-mb: 0.0
  ssm-rollback-ms-per-mb: 0.0
  ssm-sync-ms: 0.0
  cohort-gate-pct: 0
  cohort-hi-prob: 0.70
  allow-hetero-hijack?: #t
  w-candidates: '(2 4 6 10 15 24 32 48 63)
  deep-mlen-thresh: 8
  deep-prior-weight: 0.85
  normal-prior-weight: 0.60
  .validate: (lambda ()
               (unless (element? SpeculationProfileContract self)
                 (error "SpeculationProfileContract violation"
                        (diagnose SpeculationProfileContract self)))
               self)
  .lower: (lambda ()
            (.call self .validate)
            (let ((pol (lower-spec-profile-slots self)))
              (validate-spec-policy! pol 0)
              pol))
  .lowered: (.call self .lower)
  .admit: (lambda (ssm-slot-bytes)
            (.call self .validate)
            (let ((pol (lower-spec-profile-slots self)))
              (validate-spec-policy! pol ssm-slot-bytes)
              pol)))

(.def (GqaCodeEditSpecProfile. @ SpeculationProfile.)
  profile-id: 'spec-gqa-code-edit)

(.def (HybridSsmSpecProfile. @ SpeculationProfile.)
  profile-id: 'spec-hybrid-ssm-27b
  ssm-stride-low: 4
  ssm-stride-high: 8
  ssm-stride-thresh: 32
  ssm-ring-max-mib: 512
  ssm-ring-write-ms-per-mb: 0.024
  ssm-rollback-ms-per-mb: 0.080
  ssm-sync-ms: 10.0
  cohort-gate-pct: 50
  cohort-hi-prob: 0.70
  allow-hetero-hijack?: #f)

(.def (TightMem4GBSpecProfile. @ HybridSsmSpecProfile.)
  profile-id: 'spec-tight-4gb
  max-w: 15
  ssm-ring-max-mib: 256
  ;; Native POO `=>` slot refinement over inherited `w-candidates` using sibling `max-w`.
  w-candidates: => (lambda (ws) (filter (lambda (w) (<= w max-w)) ws)))

;; Construction-time contract-checked classes for `.new/checked` / `make-instance`.
(define-type (SpeculationProfileClass @ Type.)
  proto: SpeculationProfile.
  .element?: (lambda (x) (element? SpeculationProfileContract x))
  .validate: (lambda (x)
               (if (element? SpeculationProfileContract x)
                 x
                 (error "SpeculationProfileContract violation"
                        (diagnose SpeculationProfileContract x)))))

(define-type (HybridSsmSpecProfileClass @ SpeculationProfileClass)
  proto: HybridSsmSpecProfile.)

;; Single-receiver `:clan/poo/mop` slot generics.
(.defgeneric (spec-profile-lowered profile) slot: .lowered)
(.defgeneric (spec-profile-admit profile ssm-slot-bytes) slot: .admit)

;; Multi-argument CLOS `:clan/poo/mop` generics across `(arch-kind, profile)` and `(regime, profile, ssm-slot-bytes)`.
(.defgeneric select-spec-profile-for-arch (arch-kind profile))
(.defmethod (select-spec-profile-for-arch (arch-kind (eql 'gqa-dense))
                                          (profile (prototype SpeculationProfile.)))
  (.call profile .admit 0))
(.defmethod (select-spec-profile-for-arch (arch-kind (eql 'hybrid-ssm))
                                          (profile (prototype HybridSsmSpecProfile.)))
  (.call profile .admit 44826624))
(.defmethod (select-spec-profile-for-arch (arch-kind (eql 'hybrid-ssm))
                                          (profile (prototype SpeculationProfile.)))
  ;; Fail-closed check: non-hybrid profile with stride-high < 8 on W > 32 is rejected by Lean Thm 9.
  (.call profile .admit 44826624))

(.defgeneric admit-spec-profile-for-regime (regime profile ssm-slot-bytes))
(.defmethod (admit-spec-profile-for-regime (regime (eql 'audit-0ulp))
                                           (profile (prototype SpeculationProfile.))
                                           ssm-slot-bytes)
  (.call profile .admit ssm-slot-bytes))
(.defmethod (admit-spec-profile-for-regime (regime (eql 'fast-commodity))
                                           (profile (prototype SpeculationProfile.))
                                           ssm-slot-bytes)
  (.call profile .admit ssm-slot-bytes))

;; Backwards-compatible aliases for callers referencing `*SpecConfig.`.
(def SpeculationConfig. SpeculationProfile.)
(def GqaCodeEditSpecConfig. GqaCodeEditSpecProfile.)
(def HybridSsmSpecConfig. HybridSsmSpecProfile.)
(def TightMem4GBSpecConfig. TightMem4GBSpecProfile.)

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

(.def ConcurrencyConfig.
  profile-id: 'default-smp-4
  pool-workers: 4
  pool-scratch-cap: 64
  min-batch-tokenize: 4
  min-batch-c4-compile: 4
  min-batch-cold-dfa: 4
  min-batch-warm-dfa: 64
  min-batch-sample: 2
  min-batch-spec-verify: 2
  kv-slice-slabs: 192
  io-prefetch-lanes: 1
  cont-vm-quanta-per-tick: 1)

(.def MemoryEnvelopeConfig.
  profile-id: 'mem-unbounded
  max-unified-mb: 0
  soft-pct: 80
  hard-pct: 92
  crit-pct: 98
  probe-interval-ms: 250
  preempt-on-hard?: #t
  rolling-cold-layers: 0)

(.def ProfileBundle.
  model-profile: ModelConfig.
  hardware-profile: HardwareConfig.
  kernel-profile: KernelDispatchConfig.
  serving-profile: ServingConfig.
  concurrency-profile: ConcurrencyConfig.
  memory-envelope: MemoryEnvelopeConfig.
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
     ((element? SpeculationProfileContract base-cfg)
      (unless (element? SpeculationProfileContract derived)
        (error "Derived SpeculationProfile violated contract" (diagnose SpeculationProfileContract derived))))
     ((element? ServingProfileContract base-cfg)
      (unless (element? ServingProfileContract derived)
        (error "Derived ServingConfig violated contract" (diagnose ServingProfileContract derived))))
     ((element? ConcurrencyProfileContract base-cfg)
      (unless (element? ConcurrencyProfileContract derived)
        (error "Derived ConcurrencyConfig violated contract" (diagnose ConcurrencyProfileContract derived))))
     ((element? MemoryEnvelopeContract base-cfg)
      (unless (element? MemoryEnvelopeContract derived)
        (error "Derived MemoryEnvelopeConfig violated contract" (diagnose MemoryEnvelopeContract derived))))
     ((element? ProfileBundleContract base-cfg)
      (unless (element? ProfileBundleContract derived)
        (error "Derived ProfileBundle violated contract" (diagnose ProfileBundleContract derived)))))
    derived))

;; Lower any `KernelProfile.` / `KernelDispatchConfig.` POO object to zero-POO AOT `kernel-profile-desc`.
(def (lower-kernel-profile kp) => kernel-profile-desc
  (unless (or (element? KernelProfileContract kp)
              (element? KernelDispatchProfileContract kp))
    (error "Invalid KernelProfile config" (diagnose KernelProfileContract kp)))
  (let* ((pid    (.@ kp profile-id))
         (stgt   (.@ kp silicon-target))
         (rules  (.@ kp dispatch-rules))
         (bk     (with-catch (lambda (_e) 'portable-cpu) (lambda () (.@ kp backend))))
         (sk-sym (with-catch (lambda (_e) 'any) (lambda () (.@ kp state-kind))))
         (sk     (if (eq? sk-sym 'any) -1 (state-kind-sym->code sk-sym)))
         (wd     (with-catch (lambda (_e) 'any) (lambda () (.@ kp weight-dtype))))
         (specs  (with-catch (lambda (_e) '())  (lambda () (.@ kp staged-specs))))
         (req0?  (with-catch (lambda (_e) #f)   (lambda () (.@ kp require-audit-0ulp?))))
         (sram   (with-catch (lambda (_e) 32768) (lambda () (.@ kp max-sram-bytes)))))
    (make-kernel-profile-desc pid bk stgt sk wd rules specs req0? sram)))

;; Lower any `SpeculationProfileContract`-conforming POO prototype to zero-POO AOT `spec-policy-desc`.
(def (lower-spec-profile sp) => spec-policy-desc
  (if (prototype-instance? SpeculationProfile. sp)
    (.call sp .lower)
    (begin
      (unless (element? SpeculationProfileContract sp)
        (error "Invalid SpeculationProfile config" (diagnose SpeculationProfileContract sp)))
      (let ((pol (lower-spec-profile-slots sp)))
        (validate-spec-policy! pol 0)
        pol))))

;; Lower any `ProfileBundleContract`-conforming config to zero-POO AOT `compiled-runtime-profile`.
(def (lower-bundle bundle) => compiled-runtime-profile
  (unless (element? ProfileBundleContract bundle)
    (error "Invalid ProfileBundle config" (diagnose ProfileBundleContract bundle)))
  (let* ((mp (.@ bundle model-profile))
         (hp (.@ bundle hardware-profile))
         (kp (.@ bundle kernel-profile))
         (sp (.@ bundle serving-profile))
         (cp (.@ bundle concurrency-profile))
         (me (.@ bundle memory-envelope))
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
                   (.@ sp require-formal-proof?)))
         (c-desc (make-concurrency-profile-desc
                   (.@ cp profile-id) (.@ cp pool-workers) (.@ cp pool-scratch-cap)
                   (.@ cp min-batch-tokenize) (.@ cp min-batch-c4-compile)
                   (.@ cp min-batch-cold-dfa) (.@ cp min-batch-warm-dfa)
                   (.@ cp min-batch-sample) (.@ cp min-batch-spec-verify)
                   (.@ cp kv-slice-slabs) (.@ cp io-prefetch-lanes)
                   (.@ cp cont-vm-quanta-per-tick)))
         (e-desc (make-memory-envelope-desc
                   (.@ me profile-id) (.@ me max-unified-mb)
                   (.@ me soft-pct) (.@ me hard-pct) (.@ me crit-pct)
                   (.@ me probe-interval-ms) (.@ me preempt-on-hard?)
                   (.@ me rolling-cold-layers))))
    (compose-runtime-profile
      m-desc h-desc (.@ kp dispatch-rules) s-desc
      (.@ fl require-poo-contract?)
      (.@ fl require-audit-0ulp?)
      (.@ fl require-formal-proof?)
      (.@ bundle actual-ssm-pool-slots)
      (.@ bundle generation)
      c-desc
      e-desc)))

(def (filter-patch-by-axes (patch-alist : :list) (axes : :list)) => :list
  (filter (lambda (entry)
            (let ((m (profile-slot-schema-lookup (car entry))))
              (and m (memq (profile-slot-meta-axis m) axes))))
          patch-alist))

;; Safe online hot-swap patch across serving, concurrency, and memory-envelope configs
;; (enforces hot-swappable? + contract constraints + Band-5 monotonic floor).
(def (patch-bundle bundle (patch-alist : :list))
  (unless (element? ProfileBundleContract bundle)
    (error "Invalid ProfileBundle config" (diagnose ProfileBundleContract bundle)))
  (let ((res (validate-profile-patch-alist patch-alist #t)))
    (unless (eq? res 'ok)
      (error "Hot-swap tuning patch rejected" res)))
  (let* ((srv-patch  (filter-patch-by-axes patch-alist '(serving assurance)))
         (conc-patch (filter-patch-by-axes patch-alist '(concurrency)))
         (mem-patch  (filter-patch-by-axes patch-alist '(memory-envelope)))
         (next-srv   (if (null? srv-patch)
                       (.@ bundle serving-profile)
                       (derive-config (.@ bundle serving-profile) srv-patch)))
         (next-conc  (if (null? conc-patch)
                       (.@ bundle concurrency-profile)
                       (derive-config (.@ bundle concurrency-profile) conc-patch)))
         (next-mem   (if (null? mem-patch)
                       (.@ bundle memory-envelope)
                       (derive-config (.@ bundle memory-envelope) mem-patch)))
         (next-gen   (fx+ (.@ bundle generation) 1))
         (next-b     (.mix (.o serving-profile: next-srv
                               concurrency-profile: next-conc
                               memory-envelope: next-mem
                               generation: next-gen)
                           bundle))
         (cp         (lower-bundle next-b))
         (chk        (validate-compiled-runtime-profile cp)))
    (unless (eq? chk 'ok)
      (error "Lowered hot-swap bundle rejected fail-closed" chk))
    next-b))

;;; =========================================================================
;;; 3. Self-Tuning Bundle Composition, Static Validation & Provenance
;;; =========================================================================

;; Composes orthogonal profile configs under the Band-5 monotonic governance floor
;; (monotonic `or` across floor + serving assurance slots; safety can only tighten).
(def (compose-bundle model-p hw-p kernel-p serving-p floor-p
                     (conc-p ConcurrencyConfig.)
                     (mem-p MemoryEnvelopeConfig.))
  (let* ((eff-floor (.o require-poo-contract?: (or (.@ floor-p require-poo-contract?)
                                                   (.@ serving-p require-poo-contract?))
                        require-audit-0ulp?:   (or (.@ floor-p require-audit-0ulp?)
                                                   (.@ serving-p require-audit-0ulp?))
                        require-formal-proof?: (or (.@ floor-p require-formal-proof?)
                                                   (.@ serving-p require-formal-proof?))))
         (bundle    (.mix (.o model-profile: model-p
                              hardware-profile: hw-p
                              kernel-profile: kernel-p
                              serving-profile: serving-p
                              concurrency-profile: conc-p
                              memory-envelope: mem-p
                              governance-floor: eff-floor)
                          ProfileBundle.)))
    (unless (element? ProfileBundleContract bundle)
      (error "Composed ProfileBundle violated contract" (diagnose ProfileBundleContract bundle)))
    bundle))

;; Fail-closed static gate verifying contract, SRAM ceiling, Audit0ULP custody,
;; weight-role completeness, and SSM conservation before lowering.
(def (validate-bundle bundle)
  (if (not (element? ProfileBundleContract bundle))
    (list 'invalid 'profile-bundle-contract (diagnose ProfileBundleContract bundle))
    (validate-compiled-runtime-profile (lower-bundle bundle))))

(def (explain-bundle bundle) => :list
  (explain-compiled-runtime-profile (lower-bundle bundle)))
