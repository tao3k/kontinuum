;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; 3-Axis Orthogonal Profile Namespace for Kontinuum (Yuanxu Design 165):
;;;   1. exec.*      — Execution backend tier (baseline-sim / graph-capture / persistent-megakernel)
;;;   2. tiering.*   — KV & recurrent-state memory hierarchy policy (hbm-only / eta-predictive / disaggregated-rdma)
;;;   3. assurance.* — Monotonic verification & determinism floor (contract-verified / batch-invariant / formal-bounded)
(import :clan/poo/object
        (only-in :tao3k/yuanxu/module-system/convergence/types
                 make-slot-spec make-global-profile by-tag)
        "configs.ss"
        "qwen-moe.ss"
        "deepseek-mla.ss"
        "llama-moe.ss"
        "gemma-family.ss"
        "openjev-compact.ss"
        "headroom-overclock.ss"
        "kernel-capability-matrix.ss")
(export KontinuumSlotSpecs
        KontinuumDefaultSlots
        KontinuumGovernanceFloor
        KontinuumExecProfiles
        KontinuumTieringProfiles
        KontinuumAssuranceProfiles
        KontinuumProfileRegistry
        monotonic-require-meet
        kontinuum-slot-value-valid?
        kontinuum-slots-satisfy-governance-floor?
        resolve-kontinuum-profile
        model-profile-catalog-unique-keys?
        resolve-model-profile/strict
        model-profile-checkpoint-dir
        model-profile-checkpoint-file
        model-profile-dflash-dir
        model-profile-checkpoint-relpath
        model-profile-decision-head-relpath
        model-profile-expert-residency-profile
        model-profile-abliterated?
        model-profile-dynamical-stability-policy-id
        model-profile-dynamical-stability-features
        model-profile-cjk-stability-enabled?
        model-profile-shortlist-ratios
        ProfileBase.
        UncensoredModelStabilityMixin.
        ModelProfile.
        HardwareProfile.
        KernelDispatchProfile.
        KernelProfile.
        SpeculationProfile.
        GqaCodeEditSpecProfile.
        HybridSsmSpecProfile.
        TightMem4GBSpecProfile.
        Qwen4MoeModelProfile.
        Qwen4MoeUncensoredModelProfile.
        Qwen4MoeMxfp4ModelProfile.
        Qwen4MoePtq1ModelProfile.
        Qwen4MoeSpecProfile.
        Qwen4MoeOverclockPolicy.
        Qwen4Moe35BExpertResidencyProfile.
        DeepSeekV3ModelProfile.
        DeepSeekV3Q4ModelProfile.
        DeepSeekV3Mxfp4ModelProfile.
        DeepSeekV3SpecProfile.
        Llama4MoeModelProfile.
        Llama4MoeF16ModelProfile.
        Llama4MoeMxfp4ModelProfile.
        Llama4MoeSpecProfile.
        Gemma4Moe26BModelProfile.
        Gemma4Moe26BQ4kmModelProfile.
        Gemma4Moe26BMxfp4ModelProfile.
        Gemma4Moe26BPtq1ModelProfile.
        Gemma4Dense31BModelProfile.
        Gemma4Dense31BMxfp4ModelProfile.
        Gemma4SpecProfile.
        Gemma4MoeOverclockPolicy.
        Gemma4DenseOverclockPolicy.
        Gemma4Moe26BExpertResidencyProfile.
        headroom-overclock-desc
        make-headroom-overclock-desc
        headroom-overclock-desc?
        headroom-overclock-desc-usable-mib
        headroom-overclock-desc-floor-mib
        headroom-overclock-desc-headroom-mib
        headroom-overclock-desc-amx-pretrans-mib
        headroom-overclock-desc-spec-tree-mib
        headroom-overclock-desc-cow-prefix-mib
        headroom-overclock-desc-lookahead-ring-mib
        overclock-actuator-plan
        overclock-actuator-plan?
        overclock-actuator-plan-amx-hot-expert-slots
        overclock-actuator-plan-spec-frontier-max-w
        overclock-actuator-plan-cow-prefix-slab-budget
        overclock-actuator-plan-lookahead-prefetch-depth
        overclock-actuator-plan-hot-expert-slots
        derive-overclock-actuator-plan
        dtype-bytes-per-1000-params
        estimate-model-emergent-floor-mib
        ResidencyStratum.
        stratum-append-floor
        stratum-prepend-dynamic
        HeadroomOverclockEngine.
        MoeHeadroomOverclockPolicy.
        DenseRollingFloorPolicy.
        derive-headroom-overclock-desc
        ModelProfileCatalog
        list-model-profiles
        resolve-model-profile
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
        ProfileBundleClass
        DtypeCapability.
        DtypeCapabilityClass
        TargetKernelMatrix.
        TargetKernelMatrixClass
        AppleM2ProCapabilityMatrix.
        AppleM4MaxCapabilityMatrix.
        CudaSm90CapabilityMatrix.
        PortableCpuCapabilityMatrix.
        profile-validated
        profile-lowered
        profile-derive
        profile-admit
        spec-profile-lowered
        spec-profile-admit
        select-spec-profile-for-arch
        admit-spec-profile-for-regime
        matrix-row-for-dtype
        matrix-supports?
        resolve-kernel-capability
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
        slot-schema
        derive-config
        compose-bundle
        validate-bundle
        explain-bundle
        lower-kernel-profile
        lower-spec-profile
        lower-bundle
        patch-bundle)

(def (monotonic-require-meet (a : :boolean) (b : :boolean))
  => :boolean
  (if (or a b) #t #f))

(def (kontinuum-slot-value-valid? (slot : :symbol) val) => :boolean
  (if (case slot
        ((backend-tier)
         (memq val '(baseline-sim graph-capture persistent-megakernel)))
        ((kv-tiering-mode)
         (memq val '(hbm-only eta-predictive disaggregated-rdma)))
        ((require-poo-contract? require-batch-invariance? require-formal-proof?)
         (boolean? val))
        (else #f))
    #t
    #f))

(def (kontinuum-slots-satisfy-governance-floor? slots) => :boolean
  (if (and (object? slots)
           (.has? slots backend-tier)
           (.has? slots kv-tiering-mode)
           (.has? slots require-poo-contract?)
           (.has? slots require-batch-invariance?)
           (.has? slots require-formal-proof?)
           (kontinuum-slot-value-valid? 'backend-tier (.@ slots backend-tier))
           (kontinuum-slot-value-valid? 'kv-tiering-mode (.@ slots kv-tiering-mode))
           (boolean? (.@ slots require-poo-contract?))
           (eq? (.@ slots require-poo-contract?) #t)
           (boolean? (.@ slots require-batch-invariance?))
           (boolean? (.@ slots require-formal-proof?)))
    #t
    #f))

(def KontinuumSlotSpecs
  (list
    (make-slot-spec 'backend-tier
      stage: 'assembly
      combiner: 'exclusive
      default: 'baseline-sim
      allowed: '(baseline-sim graph-capture persistent-megakernel))
    (make-slot-spec 'kv-tiering-mode
      stage: 'runtime
      combiner: 'exclusive
      default: 'eta-predictive
      allowed: '(hbm-only eta-predictive disaggregated-rdma))
    (make-slot-spec 'require-poo-contract?
      stage: 'assembly
      combiner: 'meet
      default: #t
      meet: monotonic-require-meet)
    (make-slot-spec 'require-batch-invariance?
      stage: 'assembly
      combiner: 'meet
      default: #f
      meet: monotonic-require-meet)
    (make-slot-spec 'require-formal-proof?
      stage: 'assembly
      combiner: 'meet
      default: #f
      meet: monotonic-require-meet)))

(def KontinuumDefaultSlots
  (.o backend-tier: 'baseline-sim
      kv-tiering-mode: 'eta-predictive
      require-poo-contract?: #t
      require-batch-invariance?: #f
      require-formal-proof?: #f))

;;; Band-5 Monotonic Assurance Floor: POO contract validation can never be weakened.
(def KontinuumGovernanceFloor
  (.o require-poo-contract?: #t))

(def KontinuumExecProfiles
  (.o
    baseline-sim:
    (make-global-profile 'exec.baseline-sim
      (list (by-tag 'kontinuum))
      (.o backend-tier: 'baseline-sim))
    graph-capture:
    (make-global-profile 'exec.graph-capture
      (list (by-tag 'kontinuum))
      (.o backend-tier: 'graph-capture))
    persistent-megakernel:
    (make-global-profile 'exec.persistent-megakernel
      (list (by-tag 'kontinuum.layer.kernel))
      (.o backend-tier: 'persistent-megakernel))))

(def KontinuumTieringProfiles
  (.o
    hbm-only:
    (make-global-profile 'tiering.hbm-only
      (list (by-tag 'kontinuum.layer.runtime))
      (.o kv-tiering-mode: 'hbm-only))
    eta-predictive:
    (make-global-profile 'tiering.eta-predictive
      (list (by-tag 'kontinuum.layer.runtime))
      (.o kv-tiering-mode: 'eta-predictive))
    disaggregated-rdma:
    (make-global-profile 'tiering.disaggregated-rdma
      (list (by-tag 'kontinuum.layer.runtime))
      (.o kv-tiering-mode: 'disaggregated-rdma))))

(def KontinuumAssuranceProfiles
  (.o
    contract-verified:
    (make-global-profile 'assurance.contract-verified
      (list (by-tag 'kontinuum))
      (.o require-poo-contract?: #t))
    batch-invariant:
    (make-global-profile 'assurance.batch-invariant
      (list (by-tag 'kontinuum.layer.kernel))
      (.o require-batch-invariance?: #t))
    formal-bounded:
    (make-global-profile 'assurance.formal-bounded
      (list (by-tag 'kontinuum.layer.proof))
      (.o require-formal-proof?: #t))))

(def KontinuumProfileRegistry
  (object<-alist
    (list
      (cons 'exec.baseline-sim (.get KontinuumExecProfiles baseline-sim))
      (cons 'exec.graph-capture (.get KontinuumExecProfiles graph-capture))
      (cons 'exec.persistent-megakernel (.get KontinuumExecProfiles persistent-megakernel))
      (cons 'tiering.hbm-only (.get KontinuumTieringProfiles hbm-only))
      (cons 'tiering.eta-predictive (.get KontinuumTieringProfiles eta-predictive))
      (cons 'tiering.disaggregated-rdma (.get KontinuumTieringProfiles disaggregated-rdma))
      (cons 'assurance.contract-verified (.get KontinuumAssuranceProfiles contract-verified))
      (cons 'assurance.batch-invariant (.get KontinuumAssuranceProfiles batch-invariant))
      (cons 'assurance.formal-bounded (.get KontinuumAssuranceProfiles formal-bounded)))))

(def +model-profile-entries+
  (list
    (cons 'qwen4-35b-a3b-moe             Qwen4MoeModelProfile.)
    (cons 'qwen4-35b-a3b-moe-uncensored  Qwen4MoeUncensoredModelProfile.)
    (cons 'qwen4-35b-a3b-moe-mxfp4       Qwen4MoeMxfp4ModelProfile.)
    (cons 'qwen4-35b-a3b-moe-ptq1        Qwen4MoePtq1ModelProfile.)
    (cons 'deepseek-v3-671b-mla-moe      DeepSeekV3ModelProfile.)
    (cons 'deepseek-v3-671b-mla-moe-q4   DeepSeekV3Q4ModelProfile.)
    (cons 'deepseek-v3-671b-mla-moe-mxfp4 DeepSeekV3Mxfp4ModelProfile.)
    (cons 'llama4-scout-17b-16e          Llama4MoeModelProfile.)
    (cons 'llama4-scout-17b-16e-f16      Llama4MoeF16ModelProfile.)
    (cons 'llama4-scout-17b-16e-mxfp4    Llama4MoeMxfp4ModelProfile.)
    (cons 'gemma4-26b-a4b-moe            Gemma4Moe26BModelProfile.)
    (cons 'gemma4-26b-a4b-moe-q4km       Gemma4Moe26BQ4kmModelProfile.)
    (cons 'gemma4-26b-a4b-moe-mxfp4      Gemma4Moe26BMxfp4ModelProfile.)
    (cons 'gemma4-26b-a4b-moe-ptq1       Gemma4Moe26BPtq1ModelProfile.)
    (cons 'gemma4-31b-dense              Gemma4Dense31BModelProfile.)
    (cons 'gemma4-31b-dense-mxfp4        Gemma4Dense31BMxfp4ModelProfile.)
    (cons 'openjev-4b-decision           OpenJev4bDecisionProfile.)
    (cons 'openjev-4b-decision-q4        OpenJev4bQ4DecisionProfile.)
    (cons 'openjev-4b-decision-q2t       OpenJev4bQ2tDecisionProfile.)))

(def ModelProfileCatalog
  (object<-alist +model-profile-entries+))

(def (list-model-profiles) => :list
  (map car +model-profile-entries+))

(def (resolve-kontinuum-profile key)
  (if (and (symbol? key) (.slot? KontinuumProfileRegistry key))
    (.ref KontinuumProfileRegistry key)
    #f))

(def (model-profile-checkpoint-dir prof)
  (and (object? prof)
       (.has? prof checkpoint-dir)
       (let ((d (.@ prof checkpoint-dir)))
         (and (string? d) (fx> (string-length d) 0) d))))

(def (model-profile-checkpoint-file prof)
  (and (object? prof)
       (.has? prof checkpoint-file)
       (let ((f (.@ prof checkpoint-file)))
         (and (string? f) (fx> (string-length f) 0) f))))

(def (model-profile-dflash-dir prof)
  (and (object? prof)
       (.has? prof dflash-dir)
       (let ((d (.@ prof dflash-dir)))
         (and (string? d) (fx> (string-length d) 0) d))))

(def (model-profile-checkpoint-relpath prof)
  (let ((d (model-profile-checkpoint-dir prof))
        (f (model-profile-checkpoint-file prof)))
    (cond
      ((and d f) (string-append d "/" f))
      (d d)
      (else #f))))

(def (model-profile-decision-head-relpath prof)
  (let ((d (model-profile-checkpoint-dir prof))
        (h (and (object? prof) (.has? prof decision-head-file)
                (let ((v (.@ prof decision-head-file)))
                  (and (string? v) (fx> (string-length v) 0) v)))))
    (and d h (string-append d "/" h))))

(def (model-profile-expert-residency-profile prof)
  (and (object? prof)
       (.has? prof expert-residency-profile)
       (let ((ep (.@ prof expert-residency-profile)))
         (and (object? ep) ep))))

(def (model-profile-abliterated? prof) => :boolean
  (and (object? prof)
       (.has? prof abliterated)
       (and (.@ prof abliterated) #t)))

(def (model-profile-dynamical-stability-policy-id prof)
  (and (object? prof)
       (.has? prof dynamical-stability-policy-id)
       (let ((pid (.@ prof dynamical-stability-policy-id)))
         (and (symbol? pid) pid))))

(def (model-profile-dynamical-stability-features prof) => :list
  (if (and (object? prof) (.has? prof dynamical-stability-features))
    (let ((fs (.@ prof dynamical-stability-features)))
      (if (list? fs) fs '()))
    '()))

(def (model-profile-cjk-stability-enabled? prof) => :boolean
  (and (object? prof)
       (or (and (.has? prof cjk-stability-enabled?)
                (and (.@ prof cjk-stability-enabled?) #t))
           (and (model-profile-abliterated? prof)
                (if (memq 'cjk-stability (model-profile-dynamical-stability-features prof)) #t #f)))))

(def (model-profile-shortlist-ratios prof) => :pair
  (let ((cjk (if (and (object? prof) (.has? prof cjk-shortlist-ratio-pct))
               (.@ prof cjk-shortlist-ratio-pct) 36))
        (asc (if (and (object? prof) (.has? prof ascii-shortlist-ratio-pct))
               (.@ prof ascii-shortlist-ratio-pct) 58)))
    (cons (/ (exact->inexact (if (fixnum? cjk) cjk 36)) 100.0)
          (/ (exact->inexact (if (fixnum? asc) asc 58)) 100.0))))

(def (model-profile-catalog-unique-keys?) => :boolean
  (if (let lp ((es +model-profile-entries+) (seen '()))
        (cond
          ((null? es) #t)
          ((not (pair? (car es))) #f)
          (else
            (let ((k (caar es)) (v (cdar es)))
              (and (symbol? k)
                   (not (memq k seen))
                   (object? v)
                   (lp (cdr es) (cons k seen)))))))
    #t
    #f))

(def (resolve-model-profile (key : :symbol))
  (let ((hit (assq key +model-profile-entries+)))
    (if hit
      (cdr hit)
      (case key
        ((qwen4-moe qwen4-35b-a3b)          Qwen4MoeModelProfile.)
        ((qwen4-moe-uncensored qwen4-35b-a3b-uncensored)
         Qwen4MoeUncensoredModelProfile.)
        ((deepseek-v3)                      DeepSeekV3ModelProfile.)
        ((llama4-moe)                       Llama4MoeModelProfile.)
        ((gemma4 gemma4-moe gemma-4-26b-a4b gemma-4-26b-a4b-uncensored)
         Gemma4Moe26BQ4kmModelProfile.)
        ((gemma4-dense gemma-4-31b)         Gemma4Dense31BModelProfile.)
        (else                               #f)))))

(def (resolve-model-profile/strict key)
  (unless (symbol? key)
    (error "resolve-model-profile/strict: model profile key must be a symbol" key))
  (let ((hit (resolve-model-profile key)))
    (unless hit
      (error "resolve-model-profile/strict: unknown model profile key" key))
    hit))

(for-each force-object
          (list KontinuumDefaultSlots
                KontinuumGovernanceFloor
                KontinuumExecProfiles
                KontinuumTieringProfiles
                KontinuumAssuranceProfiles
                KontinuumProfileRegistry
                ModelProfileCatalog))

(unless (kontinuum-slots-satisfy-governance-floor? KontinuumDefaultSlots)
  (error "profiles/inference/objects: KontinuumDefaultSlots violates Band-5 governance floor"))
(unless (model-profile-catalog-unique-keys?)
  (error "profiles/inference/objects: duplicate or invalid key in ModelProfileCatalog"))
