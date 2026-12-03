;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; 3-Axis Orthogonal Profile Namespace for Kontinuum (Yuanxu Design 165):
;;;   1. exec.*      — Execution backend tier (phase0-sim / tier1-cuda-graph / tier2-persistent-megakernel)
;;;   2. tiering.*   — KV & recurrent-state memory hierarchy policy (hbm-only / eta-predictive / disaggregated-rdma)
;;;   3. assurance.* — Monotonic verification & determinism floor (contract-verified / batch-invariant / formal-bounded)
(import :clan/poo/object
        (only-in :tao3k/yuanxu/module-system/convergence/types
                 make-slot-spec make-global-profile by-tag)
        "poo-profiles.ss")
(export KontinuumSlotSpecs
        KontinuumDefaultSlots
        KontinuumGovernanceFloor
        KontinuumExecProfiles
        KontinuumTieringProfiles
        KontinuumAssuranceProfiles
        KontinuumProfileRegistry
        KontinuumModelProfiles
        KontinuumHardwareProfiles
        KontinuumKernelDispatchProfiles
        KontinuumServingProfiles
        ProfileBundle.
        poo-profile-schema
        poo-derive-profile
        poo-diff-profiles
        poo-compose-profile-bundle
        poo-lower-profile-bundle
        poo-validate-profile-bundle
        poo-explain-profile
        poo-select-kernel-rule
        poo-apply-tuning-patch)

(def (monotonic-require-meet (a : :boolean) (b : :boolean))
  => :boolean
  (or a b))

(def KontinuumSlotSpecs
  (list
    (make-slot-spec 'backend-tier
      stage: 'assembly
      combiner: 'exclusive
      default: 'phase0-sim
      allowed: '(phase0-sim tier1-cuda-graph tier2-persistent-megakernel))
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
  (.o backend-tier: 'phase0-sim
      kv-tiering-mode: 'eta-predictive
      require-poo-contract?: #t
      require-batch-invariance?: #f
      require-formal-proof?: #f))

;;; Band-5 Monotonic Assurance Floor: POO contract validation can never be weakened.
(def KontinuumGovernanceFloor
  (.o require-poo-contract?: #t))

(def KontinuumExecProfiles
  (.o
    phase0-sim:
    (make-global-profile 'exec.phase0-sim
      (list (by-tag 'kontinuum))
      (.o backend-tier: 'phase0-sim))
    tier1-cuda-graph:
    (make-global-profile 'exec.tier1-cuda-graph
      (list (by-tag 'kontinuum))
      (.o backend-tier: 'tier1-cuda-graph))
    tier2-persistent-megakernel:
    (make-global-profile 'exec.tier2-persistent-megakernel
      (list (by-tag 'kontinuum.layer.kernel))
      (.o backend-tier: 'tier2-persistent-megakernel))))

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
      (cons 'exec.phase0-sim (.get KontinuumExecProfiles phase0-sim))
      (cons 'exec.tier1-cuda-graph (.get KontinuumExecProfiles tier1-cuda-graph))
      (cons 'exec.tier2-persistent-megakernel (.get KontinuumExecProfiles tier2-persistent-megakernel))
      (cons 'tiering.hbm-only (.get KontinuumTieringProfiles hbm-only))
      (cons 'tiering.eta-predictive (.get KontinuumTieringProfiles eta-predictive))
      (cons 'tiering.disaggregated-rdma (.get KontinuumTieringProfiles disaggregated-rdma))
      (cons 'assurance.contract-verified (.get KontinuumAssuranceProfiles contract-verified))
      (cons 'assurance.batch-invariant (.get KontinuumAssuranceProfiles batch-invariant))
      (cons 'assurance.formal-bounded (.get KontinuumAssuranceProfiles formal-bounded)))))

(def KontinuumModelProfiles
  (.o base: ModelProfile.
      qwen35-27b-ptq1: Qwen35Hybrid27BProfile.
      qwen25-3b-gqa: Qwen25Dense3BProfile.
      deepseek-mla-moe: DeepSeekMlaMoeProfile.
      llama-gqa: LlamaDenseGqaProfile.))

(def KontinuumHardwareProfiles
  (.o base: HardwareProfile.
      apple8-m2pro-32gb: AppleM2Pro32GProfile.
      apple9-m4max-128gb: AppleM4Max128GProfile.
      cuda-sm89-rtx4090-24gb: CudaRtx4090Profile.
      cuda-sm90-h100-80gb: CudaH100Profile.
      portable-cpu-32gb: PortableCpu32GProfile.))

(def KontinuumKernelDispatchProfiles
  (.o base: KernelDispatchProfile.
      apple8-m2pro-q2t: AppleM2ProQ2tDispatchProfile.
      cuda-sm89-q2t: CudaSm89Q2tDispatchProfile.
      portable-cpu: PortableCpuDispatchProfile.))

(def KontinuumServingProfiles
  (.o base: ServingProfile.
      audit-0ulp: Audit0UlpServingProfile.
      fast-commodity: FastCommodityServingProfile.))
