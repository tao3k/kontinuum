;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/interface
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Single unified Yuanxu top-level Runtime module consolidating ALL
;;; Beyond-Transformer EDVM mechanisms with zero duplicate wrapper layers:
;;;   - Conformal `<think>` WY-Fold, MCDE depth exit & dynamic envelopes (`objects`),
;;;   - Coordinate-pinned Bellman latent loop & DFlash handoff (`latent-loop-controller`),
;;;   - Wait-free OESTM & epoch-fenced SRFI-226 Single-Flight (`oestm-single-flight`),
;;;   - Preemptive Zero-GC SRFI-226 micro-quanta & 4D Pareto evolution (`micro-quantum-pareto-governor`),
;;;   - Cross-silicon Shannon channel dispatch & Ping-Pong SRAM (`silicon-channel`),
;;;   - SGPT virtual-memory attention, SI-Plasticity cones & L0 TLB (`sgpt-plasticity`),
;;;   - Cross-architecture Byzantine epistemic federation (`federation`),
;;;   - Plane-0 holographic MoE co-routing & quiescent Super-Wave swaps (`holographic-evolution`),
;;;   - Quaternary right-affine SSM + GQA forward manifold (`manifold-state`, `forward-manifold`, `ssm-algebra`, `ssm-manifold`).

(import (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (prefix-in "latent-loop-controller.ss" ll.)
        (prefix-in "oestm-single-flight.ss" osf.)
        (prefix-in "micro-quantum-pareto-governor.ss" mqp.)
        (prefix-in "silicon-channel.ss" sil.)
        (prefix-in "shannon-channel-ablation.ss" sca.)
        (prefix-in "canonical-cut-migration.ss" ccm.)
        (prefix-in "compositional-serving.ss" cfs.)
        (prefix-in "sgpt-plasticity.ss" sp.)
        (prefix-in "federation.ss" fed.)
        (prefix-in "holographic-evolution.ss" he.)
        (prefix-in "intent-moe-residency.ss" imr.)
        (prefix-in "uma-coexistent-moe-governor.ss" ucm.)
        (prefix-in "physical-elastic-moe-slab.ss" ems.)
        (prefix-in "manifold-state.ss" ms.)
        (prefix-in "forward-manifold.ss" fm.)
        (prefix-in "ssm-manifold.ss" sm.)
        (prefix-in "two-sided-spacetime.ss" tsp.)
        (prefix-in "cartridge-graduation.ss" cgr.)
        (prefix-in "conformal-spacetime-governor.ss" csg.)
        (prefix-in "actor-epistemic-mesh.ss" aem.)
        (prefix-in "duplex-epistemic-director.ss" ded.)
        (prefix-in "self-accelerating-session.ss" sas.)
        (prefix-in "federated-async-refinement-mesh.ss" frm.)
        (prefix-in "jepa-actor-lookahead-mesh.ss" jam.))

(export Edvm)

(.def Edvm
  identity: 'edvm
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.edvm
          kontinuum.cap.beyond-transformer
          kontinuum.cap.epistemic-wy-fold
          kontinuum.cap.margin-certified-depth-exit
          kontinuum.cap.oestm-single-flight
          kontinuum.cap.micro-quantum-pareto-governor
          kontinuum.cap.silicon-channel
          kontinuum.cap.shannon-source-channel-ablation
          kontinuum.cap.emuu-canonical-cut-migration
          kontinuum.cap.compositional-serving
          kontinuum.cap.sgpt-plasticity
          kontinuum.cap.epistemic-federation
          kontinuum.cap.holographic-evolution
          kontinuum.cap.intent-reasoning-moe-residency
          kontinuum.cap.os-coexistent-elastic-moe
          kontinuum.cap.physical-elastic-moe-slab
          kontinuum.cap.two-sided-neural-spacetime
          kontinuum.cap.heterogeneous-cartridge-graduation
          kontinuum.cap.conformal-spacetime-elastic-governor
          kontinuum.cap.actor-nm-epistemic-wave-mesh
          kontinuum.cap.full-duplex-epistemic-director
          kontinuum.cap.self-accelerating-epistemic-session
          kontinuum.cap.federated-async-refinement-mesh
          kontinuum.cap.quaternary-causal-manifold
          kontinuum.assurance.conformal-risk-semiring)
  core:
  (.o admissions: (.o)
      scope-contract: EdvmScopeType
      exports:
      (.mix
        (export-impl-slots impl.
          bt-think-fold-admissible?
          bt-boundary-safe-think-fold-admissible?
          bt-lemma-capsule-bytes-bounded?
          bt-depth-exit-admissible?
          bt-mcde-moe-admissible?
          bt-latent-loop-step-verdict
          bt-dflash-tri-epoch-handoff
          bt-minimax-cold-expert-offload?
          create-beyond-transformer-session
          beyond-transformer-observe-piece!
          beyond-transformer-session-boundary-safe?
          beyond-transformer-observe-wave!
          beyond-transformer-certify-depth-exit!
          beyond-transformer-evaluate-mcde-moe!
          beyond-transformer-metrics
          beyond-transformer-component-sealed?)
        (export-impl-slots ll.
          create-latent-loop-controller
          latent-loop-controller-step!
          latent-loop-handoff-to-dflash!
          latent-loop-metrics
          reset-latent-loop-metrics!)
        (export-impl-slots osf.
          oestm-orthogonal-admissible?
          oestm-bank-create
          oestm-make-tx
          oestm-commit-tx!
          promise-key-coherent?
          linear-dma-pool-create
          single-flight-run-batch-srfi226!
          oestm-single-flight-metrics
          reset-oestm-single-flight-metrics!)
        (export-impl-slots mqp.
          run-preemptive-micro-quantum-schedule!
          evolution-vector-admissible?
          pareto-strictly-better?
          next-step-toward-shannon-floor
          pareto-governor-create
          pareto-governor-propose-evolution!
          micro-quantum-pareto-metrics
          reset-micro-quantum-pareto-metrics!)
        (export-impl-slots sil.
          SiliconChannelMixin.
          AppleUmaChannelProto.
          NvidiaHopperChannelProto.
          AscendDavinciChannelProto.
          silicon-route-compute-channel
          silicon-plan-pingpong-superwave)
        (export-impl-slots sca.
          EdvmShannonChannelRuntimeProto.
          shannon-evaluate-prototype-channel-law
          shannon-conformal-risk-ledger
          shannon-evaluate-ablation-ladder
          shannon-ablation-strict-pareto-chain?
          shannon-verify-dynamic-envelope-isolation!
          shannon-channel-metrics
          reset-shannon-channel-metrics!)
        (export-impl-slots ccm.
          EdvmCanonicalEmuuSubsumptionProto.
          emuu-super32-columnar-dominance-audit
          emuu-transport-rotary-pos
          emuu-transport-rotary-f32!
          emuu-canonical-pool-create
          emuu-canonical-pool-intern!
          emuu-canonical-pool-lookup
          emuu-canonical-nonprefix-dag-savings
          emuu-split-merkle-build-delta-packet
          emuu-split-merkle-hydrate-cut!
          emuu-subsumption-selective-recertify!
          canonical-cut-metrics
          reset-canonical-cut-metrics!)
        (export-impl-slots cfs.
          EdvmCompositionalServingProto.
          cfms-l0-entry-admissible?
          cfms-single-flight-coalescable?
          cfms-jepa-single-flight-coalescable?
          cfms-vocab-quotient-admissible?
          cfms-evaluate-shared-defeat-fence
          cfms-serve-neural-batch!
          cfms-serve-jepa-quotient-neural-batch!
          cfms-recertify-compositional-policy!
          compositional-serving-metrics
          reset-compositional-serving-metrics!)
        (export-impl-slots sp.
          sgpt-plasticity-runtime-create
          sgpt-plasticity-runtime-install-morphism!
          sgpt-plasticity-runtime-resolve-or-short-circuit!
          sgpt-plasticity-runtime-dred-defeat!
          sgpt-plasticity-runtime-fork-cone!
          sgpt-plasticity-runtime-stage-cone!
          sgpt-plasticity-runtime-abort-cone!
          sgpt-plasticity-runtime-apply-cone-lora-wy
          sgpt-plasticity-runtime-consolidate-cone!
          sgpt-plasticity-metrics)
        (export-impl-slots fed.
          epistemic-federation-runtime-create
          epistemic-federation-runtime-close!
          epistemic-federation-register-sort!
          epistemic-federation-send-envelope!
          epistemic-federation-receive-and-mount!
          epistemic-federation-snapshot-sigma-cut!
          epistemic-federation-sigkill-hot-takeover!
          epistemic-federation-metrics)
        (export-impl-slots he.
          holographic-evolution-runtime-create
          holographic-evolution-register-clause-hologram!
          holographic-evolution-resolve-and-coroute!
          holographic-evolution-dred-defeat-sync!
          holographic-evolution-consolidate-and-bump!
          holographic-evolution-enter-wave!
          holographic-evolution-exit-wave!
          holographic-evolution-propose-superwave-swap!
          holographic-evolution-federated-evolve-superwave!
          holographic-evolution-active-entry
          holographic-evolution-stats
          holographic-evolution-metrics)
        (export-impl-slots imr.
          IntentMoeResidencyProto.
          intent-moe-residency-metrics
          reset-intent-moe-residency-metrics!
          intent-moe-admit-tail-prune?
          intent-moe-resident-tier?
          intent-moe-demote-tier-once
          intent-moe-tier-bytes
          intent-moe-can-evict-or-unload?
          intent-moe-admit-demand-hot-reload?
          create-intent-moe-bank
          intent-moe-layer-live-count
          intent-moe-layer-hot-experts
          intent-moe-slot-demote-step!
          intent-moe-coexist-prewave-sync!
          intent-moe-pin-expert!
          intent-moe-unpin-expert!
          intent-moe-hot-reload-expert!
          intent-moe-bind-user-intent!
          intent-moe-enter-reasoning-phase!
          intent-moe-unload-reasoning-clause!
          intent-moe-route-adaptive!
          intent-moe-bank-stats)
        (export-impl-slots ucm.
          OsCoexistentElasticMoeProto.
          uma-coexistent-moe-metrics
          reset-uma-coexistent-moe-metrics!
          uma-coexist-precision-lattice-valid?
          uma-coexist-admit-lossy-precision?
          uma-coexist-regime-rank
          uma-coexist-classify-regime
          uma-coexist-foreground-floor-mib
          uma-coexist-target-budget-mib
          uma-coexist-contraction-priority
          uma-coexist-bank-resident-bytes
          uma-coexist-bank-tier-counts
          create-uma-coexistent-moe-governor
          uma-coexist-attach-bank!
          uma-coexist-stream-cold-direct!
          uma-coexist-sync-telemetry!
          uma-coexist-governor-stats)
        (export-impl-slots ems.
          PhysicalElasticMoeSlabProto.
          physical-elastic-slab-metrics
          reset-physical-elastic-slab-metrics!
          elastic-slab-q2-bytes
          elastic-slab-q4-equiv-bytes
          elastic-slab-eora-factor-bytes
          elastic-slab-eora-rank-admissible?
          elastic-slab-select-exec-path
          elastic-slab-matrix-live-bytes
          elastic-slab-q2-u8-seal
          pack-matrix-q2-0-emmu
          verify-q2-eora-matrix-seal?
          fit-eora-residual!
          drop-eora-factors!
          dequant-q2-eora-matrix-f32
          q2-eora-matvec-scalar-ref-f32!
          q2-eora-matvec-f32!
          q2-eora-matvec-batch-f32!
          elastic-slab-backend-tile-width
          elastic-slab-plan-gpu-dispatch
          elastic-slab-pack-gpu-dispatch-256b!
          elastic-slab-pack-layer-moe-tape-256b!
          create-physical-elastic-moe-store
          physical-elastic-moe-store-close!
          physical-elastic-moe-bind-model-weights!
          physical-elastic-moe-slab-ref
          physical-elastic-moe-slab-live-bytes
          physical-elastic-moe-store-live-bytes
          physical-elastic-moe-exact-window-live-bytes
          physical-elastic-moe-exact-window-invalidate!
          physical-elastic-moe-prefetch-exact-window!
          physical-elastic-moe-start-async-lookahead!
          physical-elastic-moe-await-async-lookahead!
          physical-elastic-moe-prewave-prepack-budget
          physical-elastic-moe-prepack-slot!
          physical-elastic-moe-step-prewave-prepacks!
          physical-elastic-moe-prepack-all-hot!
          physical-elastic-moe-transition-slot!
          physical-elastic-moe-prewave-refinement-budget
          physical-elastic-moe-pending-refinements
          physical-elastic-moe-step-refinement!
          physical-elastic-moe-step-prewave-refinements!
          physical-elastic-moe-drain-refinements!
          physical-elastic-moe-plan-gpu-dispatch
          physical-elastic-moe-pack-gpu-dispatch-256b!
          physical-elastic-moe-pack-layer-tape-256b!
          physical-elastic-moe-classify-group-path
          physical-elastic-moe-exec-readonly-group!
          physical-elastic-moe-record-group-exec!
          physical-elastic-moe-exec-expert!
          physical-elastic-moe-exec-expert-batch!
          physical-elastic-moe-store-stats)
        (export-impl-slots ms.
          create-edvm-seq-manifold
          attach-edvm-manifold!
          seq-edvm-manifold
          edvm-seq-fork-with-manifold
          edvm-manifold-set-active-clause!
          edvm-manifold-set-plasticity-cone!
          edvm-manifold-bump-plasticity-epoch!
          edvm-manifold-set-l0-tlb!
          edvm-manifold-set-moe-coroute-observer!
          edvm-manifold-set-moe-residency-bank!
          edvm-manifold-bind-intent!
          edvm-manifold-enter-reasoning-phase!
          edvm-manifold-fold-think-unload!
          edvm-manifold-dred-retract-clause!
          edvm-manifold-sync-oestm-dred!
          edvm-manifold-bind-jepa-runtime!
          edvm-manifold-stats)
        (export-impl-slots fm.
          exec-edvm-gqa-attention!)
        (export-impl-slots sm.
          exec-edvm-ssm-layer!
          edvm-ssm-restitch-excised-chain!)
        (export-impl-slots tsp.
          EdvmTwoSidedSpacetimeProto.
          edvm-estimate-logits-shannon-stats
          edvm-spine-preserving-subdepth-admissible?
          edvm-run-neural-latent-loop!
          edvm-step-spine-preserving-subdepth!
          edvm-compare-subdepth-vs-naive-layerskip!
          two-sided-spacetime-metrics
          reset-two-sided-spacetime-metrics!)
        (export-impl-slots cgr.
          EdvmHeterogeneousCartridgeProto.
          edvm-emit-neural-lemma-cartridge!
          edvm-attempt-cross-arch-isomorphic-cut!
          edvm-graduate-cartridge-to-peer!
          edvm-revoke-graduated-clause-dred!
          edvm-recertify-spacetime-cartridge-policy!
          cartridge-graduation-metrics
          reset-cartridge-graduation-metrics!)
        (export-impl-slots csg.
          EdvmConformalSpacetimeGovernorProto.
          conformal-spacetime-metrics
          reset-conformal-spacetime-metrics!
          create-conformal-spacetime-governor
          conformal-spacetime-reset-ledger!
          conformal-spacetime-ledger-conserved?
          conformal-spacetime-audit-base-core-invariance
          conformal-spacetime-admit-lossy-stage!
          conformal-spacetime-step-wave!
          conformal-spacetime-recertify-policy!)
        (export-impl-slots aem.
          EdvmActorEpistemicMeshProto.
          actor-epistemic-mesh-metrics
          reset-actor-epistemic-mesh-metrics!
          make-actor-epistemic-task-spec
          edvm-run-actor-epistemic-mesh!
          edvm-verify-actor-mesh-vs-serial-0ulp!)
        (export-impl-slots ded.
          EdvmDuplexEpistemicDirectorProto.
          duplex-epistemic-director-metrics
          reset-duplex-epistemic-director-metrics!
          create-duplex-epistemic-director
          duplex-director-register-peer-revocation-hook!
          duplex-director-step-turn!
          duplex-director-preempt-barge-in!
          duplex-director-graduate-untainted-cartridge!
          duplex-director-recertify-policy!)
        (export-impl-slots sas.
          EdvmSelfAcceleratingSessionProto.
          self-accelerating-session-metrics
          reset-self-accelerating-session-metrics!
          create-self-accelerating-session
          self-accelerating-session-lookup-crystal
          self-accelerating-session-step!
          self-accelerating-session-retract-premise!
          self-accelerating-session-monotonic-staircase?
          self-accelerating-session-recertify-policy!)
        (export-impl-slots frm.
          EdvmFederatedAsyncRefinementMeshProto.
          federated-refinement-mesh-metrics
          reset-federated-refinement-mesh-metrics!
          edvm-matrix-frobenius-sq-err
          edvm-run-concurrent-async-eora-refinement!
          edvm-run-federated-split-merkle-and-byzantine-handoff!
          edvm-recertify-federated-refinement-policy!)
        (export-impl-slots jam.
          EdvmJepaActorLookaheadMeshProto.
          jepa-actor-mesh-metrics
          reset-jepa-actor-mesh-metrics!
          make-jepa-actor-epistemic-task-spec
          edvm-run-jepa-actor-quotient-mesh!
          edvm-verify-jepa-actor-mesh-vs-serial-0ulp!
          edvm-stage-hjepa-moe-lookahead-and-step!)))
  features: (.o))
