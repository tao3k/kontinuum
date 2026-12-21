;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Idiomatic Gerbil-POO + `:clan/poo/mop` 8-Axis Profile System
;;; (`profiles/inference/configs.ss`):
;;;
;;;   Follows `docs/architecture/poo-mop-coding-style.org`:
;;;     - Native `(.def (Name self [Parent.]) ...)` prototypes with open-recursive
;;;       method slots (`.contract`, `.validate`, `.validated`, `.lower`, `.lowered`,
;;;       `.derive`, `.admit`, `.explain`, `.patch`). Zero redundant `def*-*` macros.
;;;     - Unified `:clan/poo/mop` `.defgeneric` / `.defmethod` for single-receiver
;;;       slot dispatch and multi-argument CLOS dispatch.
;;;     - Construction-time fail-closed `ObjectContract.` enforcement via `.new/checked`
;;;       on every axis (`*ProfileClass`).
;;;     - POO-lowered AOT lowering into `final: #t` structs for Plane-3 `server/` hot paths.

(import (only-in :clan/poo/object .def .o .@ .cc .call .has? .mix object? object<-alist force-object)
        (only-in :clan/poo/type define-type Type. element?)
        (only-in :clan/poo/mop .defgeneric .defmethod .new/checked prototype-instance?)
        (only-in :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
                 ExpertBaseCorePolicy.)
        "runtime-core.ss"
        "kernel-profile.ss"
        "spec-profile.ss"
        "types.ss")

(export ProfileBase.
        UncensoredModelStabilityMixin.
        ;; Canonical 8-Axis Self-Bound Prototypes
        ModelProfile.
        HardwareProfile.
        KernelDispatchProfile.
        KernelProfile.
        SpeculationProfile.
        GqaCodeEditSpecProfile.
        HybridSsmSpecProfile.
        TightMem4GBSpecProfile.
        ServingProfile.
        ConcurrencyProfile.
        MemoryEnvelopeProfile.
        ProfileBundle.
        ;; Backwards-Compatible `*Config.` Prototype Aliases
        ModelConfig.
        HardwareConfig.
        KernelDispatchConfig.
        SpeculationConfig.
        GqaCodeEditSpecConfig.
        HybridSsmSpecConfig.
        TightMem4GBSpecConfig.
        ServingConfig.
        ConcurrencyConfig.
        MemoryEnvelopeConfig.
        ;; Construction-Time Checked Classes (`.new/checked` / `make-instance`)
        make-checked-profile-class
        ModelProfileClass
        HardwareProfileClass
        KernelDispatchProfileClass
        KernelProfileClass
        SpeculationProfileClass
        HybridSsmSpecProfileClass
        ServingProfileClass
        ConcurrencyProfileClass
        MemoryEnvelopeProfileClass
        ProfileBundleClass
        ;; Unified `:clan/poo/mop` Generics
        profile-validated
        profile-lowered
        profile-derive
        profile-admit
        spec-profile-lowered
        spec-profile-admit
        select-spec-profile-for-arch
        admit-spec-profile-for-regime
        ;; Bundle & Schema Helpers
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
;;; 0. Root POO Profile Mixin & Checked-Class Factory
;;; =========================================================================

(def (state-kind-sym->code (sym : :symbol)) => :fixnum
  (case sym
    ((paged-kv)     0)
    ((mla-latent)   1)
    ((ssm-snapshot) 2)
    (else (error "Unknown profile state-kind symbol" sym))))

(def (%check-patch-alist-unique-keys! patch-alist) => :void
  (unless (list? patch-alist)
    (error "Invalid profile config patch: expected alist" patch-alist))
  (let ((seen '()))
    (for-each
      (lambda (entry)
        (unless (and (pair? entry) (symbol? (car entry)))
          (error "Invalid profile config patch entry" entry))
        (when (memq (car entry) seen)
          (error "Duplicate key in profile config patch" (car entry)))
        (set! seen (cons (car entry) seen)))
      patch-alist))
  (void))

;; Open-recursive root mixin inherited by ALL 8 profile axes.
;; Eliminates external `cond` dispatch chains: every prototype owns its own
;; `.contract`, `.validate`, `.validated`, `.lower`, `.lowered`, and `.derive`.
(.def (ProfileBase. self [])
  .contract: #f
  .validate: (lambda ()
               (let ((c (.@ self .contract)))
                 (unless (and c (element? c self))
                   (error "ProfileContract violation"
                          (if (and c (object? c) (.has? c identity))
                            (.@ c identity)
                            (or c 'missing-contract))))
                 self))
  .validated: (.call self .validate)
  .lowered:   (.call self .lower)
  .derive:    (lambda (patch-alist)
                (%check-patch-alist-unique-keys! patch-alist)
                (let ((res (validate-profile-patch-alist patch-alist #f)))
                  (unless (eq? res 'ok)
                    (error "Invalid profile config patch" res)))
                (let ((derived (.mix (object<-alist patch-alist) self)))
                  (.call derived .validate))))

;; Plain Scheme constructor for `.new/checked`-compatible POO `Type.` descriptors.
(def (make-checked-profile-class proto contract (label 'profile-contract))
  (.cc Type.
       sexp: label
       proto: proto
       .element?: (lambda (x) (element? contract x))
       .validate: (lambda (x)
                    (if (element? contract x)
                      x
                      (error "Construction-time ProfileContract violation"
                             label (if (and (object? contract) (.has? contract identity))
                                     (.@ contract identity)
                                     contract))))))

;;; =========================================================================
;;; 1. All 8 Self-Bound Declarative POO Profile Prototypes
;;; =========================================================================

(def (%lower-model-runtime-config cfg) => model-profile-desc
  (unless (element? ModelRuntimeConfigContract cfg)
    (error "Profile contract violation" 'kontinuum.model-runtime-config))
  (model-profile-desc
    (.@ cfg profile-id)
    (.@ cfg family)
    (state-kind-sym->code (.@ cfg state-kind))
    (.@ cfg decoupled-ssm?)
    (.@ cfg ssm-slot-bytes)
    (.@ cfg kv-block-bytes)
    (.@ cfg n-layers)
    (.@ cfg weight-dtype)
    (.@ cfg prefix-publish-policy)
    (.@ cfg tier3-cartridge-mode)
    (.@ cfg default-spec-window)
    (.@ cfg default-prefill-chunk)
    '(tok-embed rms-final)))

;; Model-agnostic POO mixin for ANY uncensored / abliterated model profile (`SB-35`):
;; declaratively activates `Runtime.DynamicalStability` + `cjk-stability` feature
;; across Gemma-4-26B, Qwen4-35B, Llama4, DeepSeek, or any future uncensored model
;; without hardcoding a single model family ID.
(.def (UncensoredModelStabilityMixin. self [])
  abliterated: #t
  dynamical-stability-policy-id: 'dynamical-stability-default
  dynamical-stability-features:
    '(budget-envelope
      phase-governor
      speculative-loop-veto
      novelty-conservation
      scoped-endorser
      wavefront-bridge
      cjk-stability)
  cjk-stability-enabled?: #t)

(.def (ModelProfile. self [ProfileBase.])
  .contract: ModelRuntimeConfigContract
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
  default-prefill-chunk: 512
  expert-residency-profile: ExpertBaseCorePolicy.
  abliterated: #f
  ;; Open-recursive POO derivation (`SB-35`): ANY descendant whose JSON or POO layer
  ;; sets `abliterated: #t` automatically receives `Runtime.DynamicalStability` +
  ;; `cjk-stability`, while standard models remain zero-overhead (`'()` / `#f`, `ADS-9`).
  dynamical-stability-policy-id:
    (if (.@ self abliterated) 'dynamical-stability-default #f)
  dynamical-stability-features:
    (if (.@ self abliterated)
      '(budget-envelope
        phase-governor
        speculative-loop-veto
        novelty-conservation
        scoped-endorser
        wavefront-bridge
        cjk-stability)
      '())
  cjk-stability-enabled?:
    (if (and (.@ self abliterated)
             (memq 'cjk-stability (.@ self dynamical-stability-features)))
      #t #f)
  cjk-shortlist-ratio-pct:   24
  ascii-shortlist-ratio-pct: 72
  .lower: (lambda ()
            (.call self .validate)
            (%lower-model-runtime-config self)))

(.def (HardwareProfile. self [ProfileBase.])
  .contract: HardwareProfileContract
  profile-id: 'portable-cpu-32gb
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  max-sram-bytes: 32768
  ram-mib: 32768
  ssm-pool-mib: 4096
  ssm-ring-max-mib: 512
  tier3-disk-mib: 8192
  host-workers: 8
  .lower: (lambda ()
            (.call self .validate)
            (hardware-profile-desc
              (.@ self profile-id)
              (.@ self backend)
              (.@ self silicon-target)
              (.@ self max-sram-bytes)
              (.@ self ram-mib)
              (.@ self ssm-pool-mib)
              (.@ self ssm-ring-max-mib)
              (.@ self tier3-disk-mib)
              (.@ self host-workers))))

(.def (KernelDispatchProfile. self [ProfileBase.])
  .contract: KernelDispatchProfileContract
  profile-id: 'portable-cpu-dispatch
  silicon-target: 'cpu-simd
  dispatch-rules: +portable-cpu-rules+
  .lower: (lambda ()
            (.call self .validate)
            (make-kernel-profile-desc
              (.@ self profile-id)
              'portable-cpu
              (.@ self silicon-target)
              -1
              'any
              (.@ self dispatch-rules)
              '()
              #f
              32768)))

(.def (KernelProfile. self [ProfileBase.])
  .contract: KernelProfileContract
  profile-id: 'default-kernel-profile
  backend: 'portable-cpu
  silicon-target: 'cpu-simd
  state-kind: 'any
  weight-dtype: 'any
  dispatch-rules: +portable-cpu-rules+
  staged-specs: '()
  require-audit-0ulp?: #t
  max-sram-bytes: 32768
  .lower: (lambda ()
            (.call self .validate)
            (let ((sk-sym (.@ self state-kind)))
              (make-kernel-profile-desc
                (.@ self profile-id)
                (.@ self backend)
                (.@ self silicon-target)
                (if (eq? sk-sym 'any) -1 (state-kind-sym->code sk-sym))
                (.@ self weight-dtype)
                (.@ self dispatch-rules)
                (.@ self staged-specs)
                (.@ self require-audit-0ulp?)
                (.@ self max-sram-bytes)))))

;; Helper lowering validated SpeculationProfile. slots into POO-lowered AOT `spec-policy-desc`.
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
    ssm-ring-write-ms-per-mb: (if (and (object? sp) (.has? sp ssm-ring-write-ms-per-mb)) (.@ sp ssm-ring-write-ms-per-mb) 0.0)
    ssm-rollback-ms-per-mb: (if (and (object? sp) (.has? sp ssm-rollback-ms-per-mb)) (.@ sp ssm-rollback-ms-per-mb) 0.0)
    ssm-sync-ms: (if (and (object? sp) (.has? sp ssm-sync-ms)) (.@ sp ssm-sync-ms) 0.0)
    cohort-gate-pct: (.@ sp cohort-gate-pct)
    cohort-hi-prob: (if (and (object? sp) (.has? sp cohort-hi-prob)) (.@ sp cohort-hi-prob) 0.70)
    allow-hetero-hijack?: (if (.@ sp allow-hetero-hijack?) 'true 'false)
    w-candidates: (if (and (object? sp) (.has? sp w-candidates)) (.@ sp w-candidates) '())
    deep-mlen-thresh: (if (and (object? sp) (.has? sp deep-mlen-thresh)) (.@ sp deep-mlen-thresh) 8)
    deep-prior-weight: (if (and (object? sp) (.has? sp deep-prior-weight)) (.@ sp deep-prior-weight) 0.85)
    normal-prior-weight: (if (and (object? sp) (.has? sp normal-prior-weight)) (.@ sp normal-prior-weight) 0.60)
    max-verify-rows: (.@ sp max-verify-rows)
    fair-share-concurrent?: (if (.@ sp fair-share-concurrent?) 'true 'false)))

(.def (SpeculationProfile. self [ProfileBase.])
  .contract: SpeculationProfileContract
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
  max-verify-rows: +spec-verify-rows-gqa+
  fair-share-concurrent?: #t
  .lower: (lambda ()
            (.call self .validate)
            (let ((pol (lower-spec-profile-slots self)))
              (validate-spec-policy! pol 0)
              pol))
  .admit: (lambda (ssm-slot-bytes)
            (unless (and (fixnum? ssm-slot-bytes) (fx>= ssm-slot-bytes 0))
              (error "SpeculationProfile .admit requires non-negative fixnum ssm-slot-bytes" ssm-slot-bytes))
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
  allow-hetero-hijack?: #f
  max-verify-rows: +spec-verify-rows-ssm+)

(.def (TightMem4GBSpecProfile. @ HybridSsmSpecProfile.)
  profile-id: 'spec-tight-4gb
  max-w: 15
  ssm-ring-max-mib: 256
  max-verify-rows: 64
  ;; Native POO `=>` slot refinement over inherited `w-candidates` using sibling `max-w`.
  w-candidates: => (lambda (ws) (filter (lambda (w) (<= w max-w)) ws)))

(.def (ServingProfile. self [ProfileBase.])
  .contract: ServingProfileContract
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
  require-formal-proof?: #f
  .lower: (lambda ()
            (.call self .validate)
            (serving-profile-desc
              (.@ self profile-id)
              (.@ self weight-mem-mode)
              (.@ self kv-dtype)
              (.@ self ssm-state-dtype)
              (.@ self spec-window)
              (.@ self prefill-chunk-tokens)
              (.@ self tier3-enabled?)
              (.@ self ssm-ring-max-mib)
              (.@ self reserved-active-ssm-slots)
              (.@ self require-poo-contract?)
              (.@ self require-audit-0ulp?)
              (.@ self require-formal-proof?))))

(.def (ConcurrencyProfile. self [ProfileBase.])
  .contract: ConcurrencyProfileContract
  profile-id: 'default-fanout-4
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
  cont-vm-quanta-per-tick: 1
  .lower: (lambda ()
            (.call self .validate)
            (make-concurrency-profile-desc
              (.@ self profile-id)
              (.@ self pool-workers)
              (.@ self pool-scratch-cap)
              (.@ self min-batch-tokenize)
              (.@ self min-batch-c4-compile)
              (.@ self min-batch-cold-dfa)
              (.@ self min-batch-warm-dfa)
              (.@ self min-batch-sample)
              (.@ self min-batch-spec-verify)
              (.@ self kv-slice-slabs)
              (.@ self io-prefetch-lanes)
              (.@ self cont-vm-quanta-per-tick))))

(.def (MemoryEnvelopeProfile. self [ProfileBase.])
  .contract: MemoryEnvelopeContract
  profile-id: 'mem-unbounded
  max-unified-mb: 0
  soft-pct: 80
  hard-pct: 92
  crit-pct: 98
  probe-interval-ms: 250
  preempt-on-hard?: #t
  rolling-cold-layers: 0
  .lower: (lambda ()
            (.call self .validate)
            (make-memory-envelope-desc
              (.@ self profile-id)
              (.@ self max-unified-mb)
              (.@ self soft-pct)
              (.@ self hard-pct)
              (.@ self crit-pct)
              (.@ self probe-interval-ms)
              (.@ self preempt-on-hard?)
              (.@ self rolling-cold-layers))))

(def (filter-patch-by-axes (patch-alist : :list) (axes : :list)) => :list
  (filter (lambda (entry)
            (let ((m (profile-slot-schema-lookup (car entry))))
              (and m (memq (profile-slot-meta-axis m) axes))))
          patch-alist))

(.def (ProfileBundle. self [ProfileBase.])
  .contract: ProfileBundleContract
  model-profile: ModelProfile.
  hardware-profile: HardwareProfile.
  kernel-profile: KernelDispatchProfile.
  serving-profile: ServingProfile.
  concurrency-profile: ConcurrencyProfile.
  memory-envelope: MemoryEnvelopeProfile.
  governance-floor: (.o require-poo-contract?: #t
                        require-audit-0ulp?: #f
                        require-formal-proof?: #f)
  actual-ssm-pool-slots: -1
  generation: 1
  .lower: (lambda ()
            (.call self .validate)
            (let ((mp (.@ self model-profile))
                  (hp (.@ self hardware-profile))
                  (kp (.@ self kernel-profile))
                  (sp (.@ self serving-profile))
                  (cp (.@ self concurrency-profile))
                  (me (.@ self memory-envelope))
                  (fl (.@ self governance-floor)))
              (compose-runtime-profile
                (if (.has? mp .lower) (.call mp .lower) (%lower-model-runtime-config mp))
                (.call hp .lower)
                (.@ kp dispatch-rules)
                (.call sp .lower)
                (.@ fl require-poo-contract?)
                (.@ fl require-audit-0ulp?)
                (.@ fl require-formal-proof?)
                (.@ self actual-ssm-pool-slots)
                (.@ self generation)
                (.call cp .lower)
                (.call me .lower))))
  .explain: (lambda ()
              (explain-compiled-runtime-profile (.call self .lower)))
  .patch: (lambda (patch-alist)
            (.call self .validate)
            (%check-patch-alist-unique-keys! patch-alist)
            (let ((res (validate-profile-patch-alist patch-alist #t)))
              (unless (eq? res 'ok)
                (error "Hot-swap tuning patch rejected" res)))
            (let* ((srv-patch  (filter-patch-by-axes patch-alist '(serving assurance)))
                   (conc-patch (filter-patch-by-axes patch-alist '(concurrency)))
                   (mem-patch  (filter-patch-by-axes patch-alist '(memory-envelope)))
                   (routed-len (fx+ (length srv-patch) (fx+ (length conc-patch) (length mem-patch)))))
              (unless (fx= routed-len (length patch-alist))
                (error "Hot-swap tuning patch contains unroutable axis slots" patch-alist))
              (let* ((next-srv   (if (null? srv-patch)
                                   (.@ self serving-profile)
                                   (.call (.@ self serving-profile) .derive srv-patch)))
                     (next-conc  (if (null? conc-patch)
                                   (.@ self concurrency-profile)
                                   (.call (.@ self concurrency-profile) .derive conc-patch)))
                     (next-mem   (if (null? mem-patch)
                                   (.@ self memory-envelope)
                                   (.call (.@ self memory-envelope) .derive mem-patch)))
                     (cur-gen    (.@ self generation))
                     (next-gen   (if (and (fixnum? cur-gen) (fx>= cur-gen 0))
                                   (fx+ cur-gen 1)
                                   (error "Invalid bundle generation" cur-gen)))
                     (next-b     (.mix (.o serving-profile: next-srv
                                           concurrency-profile: next-conc
                                           memory-envelope: next-mem
                                           generation: next-gen)
                                       self))
                     (cp         (.call next-b .lower))
                     (chk        (validate-compiled-runtime-profile cp)))
                (unless (eq? chk 'ok)
                  (error "Lowered hot-swap bundle rejected fail-closed" chk))
                next-b))))

;; Backwards-compatible `*Config.` aliases so all existing models/platforms inherit upgraded MOP.
(def ModelConfig. ModelProfile.)
(def HardwareConfig. HardwareProfile.)
(def KernelDispatchConfig. KernelDispatchProfile.)
(def SpeculationConfig. SpeculationProfile.)
(def GqaCodeEditSpecConfig. GqaCodeEditSpecProfile.)
(def HybridSsmSpecConfig. HybridSsmSpecProfile.)
(def TightMem4GBSpecConfig. TightMem4GBSpecProfile.)
(def ServingConfig. ServingProfile.)
(def ConcurrencyConfig. ConcurrencyProfile.)
(def MemoryEnvelopeConfig. MemoryEnvelopeProfile.)

;;; =========================================================================
;;; 2. Construction-Time Checked Classes (`.new/checked` / `make-instance`)
;;; =========================================================================

(def ModelProfileClass
  (make-checked-profile-class ModelProfile. ModelRuntimeConfigContract 'ModelProfileClass))
(def HardwareProfileClass
  (make-checked-profile-class HardwareProfile. HardwareProfileContract 'HardwareProfileClass))
(def KernelDispatchProfileClass
  (make-checked-profile-class KernelDispatchProfile. KernelDispatchProfileContract 'KernelDispatchProfileClass))
(def KernelProfileClass
  (make-checked-profile-class KernelProfile. KernelProfileContract 'KernelProfileClass))
(def SpeculationProfileClass
  (make-checked-profile-class SpeculationProfile. SpeculationProfileContract 'SpeculationProfileClass))
(def HybridSsmSpecProfileClass
  (make-checked-profile-class HybridSsmSpecProfile. SpeculationProfileContract 'HybridSsmSpecProfileClass))
(def ServingProfileClass
  (make-checked-profile-class ServingProfile. ServingProfileContract 'ServingProfileClass))
(def ConcurrencyProfileClass
  (make-checked-profile-class ConcurrencyProfile. ConcurrencyProfileContract 'ConcurrencyProfileClass))
(def MemoryEnvelopeProfileClass
  (make-checked-profile-class MemoryEnvelopeProfile. MemoryEnvelopeContract 'MemoryEnvelopeProfileClass))
(def ProfileBundleClass
  (make-checked-profile-class ProfileBundle. ProfileBundleContract 'ProfileBundleClass))

;;; =========================================================================
;;; 3. Unified `:clan/poo/mop` Single- & Multi-Argument Generics
;;; =========================================================================

(.defgeneric (profile-validated profile) slot: .validated)
(.defgeneric (profile-lowered profile) slot: .lowered)
(.defgeneric (profile-derive profile patch-alist) slot: .derive)
(.defgeneric (profile-admit profile arg) slot: .admit)

(.defgeneric (spec-profile-lowered profile) slot: .lowered)
(.defgeneric (spec-profile-admit profile ssm-slot-bytes) slot: .admit)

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

;;; =========================================================================
;;; 4. Schema Inspection & Functional Facades (Delegating to POO Methods)
;;; =========================================================================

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

;; Zero `cond` branches: delegates directly to prototype `.derive` method slot!
(def (derive-config base-cfg (patch-alist : :list))
  (profile-derive base-cfg patch-alist))

;; Zero `with-catch` probing: delegates directly to `KernelProfile.` / `KernelDispatchProfile.` `.lower`!
(def (lower-kernel-profile kp) => kernel-profile-desc
  (:- (.call kp .lower) kernel-profile-desc))

(def (lower-spec-profile sp) => spec-policy-desc
  (if (prototype-instance? SpeculationProfile. sp)
    (:- (.call sp .lower) spec-policy-desc)
    (begin
      (unless (element? SpeculationProfileContract sp)
        (error "Invalid SpeculationProfile config" 'kontinuum.speculation-profile-config))
      (let ((pol (lower-spec-profile-slots sp)))
        (validate-spec-policy! pol 0)
        pol))))

(def (lower-bundle bundle) => compiled-runtime-profile
  (:- (.call bundle .lower) compiled-runtime-profile))

(def (patch-bundle bundle (patch-alist : :list))
  (.call bundle .patch patch-alist))

(def (%strict-bool-meet (a : :t) (b : :t) (label : :symbol)) => :boolean
  (unless (and (boolean? a) (boolean? b))
    (error "compose-bundle: governance flag must be strictly boolean" label a b))
  (or a b))

(def (compose-bundle model-p hw-p kernel-p serving-p floor-p
                     (conc-p ConcurrencyProfile.)
                     (mem-p MemoryEnvelopeProfile.))
  (unless (and (object? model-p) (object? hw-p) (object? kernel-p)
               (object? serving-p) (object? floor-p)
               (object? conc-p) (object? mem-p))
    (error "compose-bundle: all profile axes and governance floor must be POO objects"))
  (let* ((req-poo   (%strict-bool-meet (.@ floor-p require-poo-contract?)
                                       (.@ serving-p require-poo-contract?)
                                       'require-poo-contract?))
         (req-audit (%strict-bool-meet (.@ floor-p require-audit-0ulp?)
                                       (.@ serving-p require-audit-0ulp?)
                                       'require-audit-0ulp?))
         (req-proof (%strict-bool-meet (.@ floor-p require-formal-proof?)
                                       (.@ serving-p require-formal-proof?)
                                       'require-formal-proof?)))
    (unless req-poo
      (error "compose-bundle: Band-5 monotonic floor forbids require-poo-contract? = #f"))
    (let* ((eff-floor (.o require-poo-contract?: req-poo
                          require-audit-0ulp?:   req-audit
                          require-formal-proof?: req-proof))
           (bundle    (.mix (.o model-profile: model-p
                                hardware-profile: hw-p
                                kernel-profile: kernel-p
                                serving-profile: serving-p
                                concurrency-profile: conc-p
                                memory-envelope: mem-p
                                governance-floor: eff-floor)
                            ProfileBundle.)))
      (.call bundle .validate))))

(def (validate-bundle bundle)
  (if (not (element? ProfileBundleContract bundle))
    (list 'invalid 'profile-bundle-contract 'kontinuum.profile-bundle-config)
    (validate-compiled-runtime-profile (.call bundle .lower))))

(def (explain-bundle bundle) => :list
  (:- (.call bundle .explain) :list))

(for-each force-object
  (list ModelProfile.
        HardwareProfile.
        KernelDispatchProfile.
        KernelProfile.
        SpeculationProfile.
        GqaCodeEditSpecProfile.
        HybridSsmSpecProfile.
        TightMem4GBSpecProfile.
        ServingProfile.
        ConcurrencyProfile.
        MemoryEnvelopeProfile.
        ProfileBundle.
        ModelProfileClass
        HardwareProfileClass
        KernelDispatchProfileClass
        KernelProfileClass
        SpeculationProfileClass
        HybridSsmSpecProfileClass
        ServingProfileClass
        ConcurrencyProfileClass
        MemoryEnvelopeProfileClass
        ProfileBundleClass))
