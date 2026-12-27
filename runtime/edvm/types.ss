;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/types
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;; Strictly `< 400` LOC, ZERO C/FFI, ZERO `server/` imports, ZERO raw mutexes.

(import (only-in :clan/poo/object .cc object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List String Symbol)
        (only-in :clan/poo/number Integer))

(export
  +bt-max-lemma-capsule-bytes+ +bt-hard-budget-grace+ +bt-spin-boundary-grace+
  (struct-out beyond-transformer-policy) (struct-out beyond-transformer-lemma-capsule)
  (struct-out beyond-transformer-session) (struct-out beyond-transformer-verdict)
  BeyondTransformerPolicyType BeyondTransformerLemmaCapsuleType
  BeyondTransformerSessionType BeyondTransformerVerdictType
  EdvmScopeType BeyondTransformerScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(def +bt-max-lemma-capsule-bytes+ 2048)
(def +bt-hard-budget-grace+       128)
(def +bt-spin-boundary-grace+     2)

(defstruct beyond-transformer-policy
  ((mode : :symbol) (min-think-tokens : :fixnum) (max-think-budget : :fixnum)
   (spin-stall-threshold : :fixnum) (calm-entropy-mbits : :fixnum)
   (min-margin-milli : :fixnum) (tau-cert-milli : :fixnum)
   (depth-exit-enabled? : :boolean) (json-strict-bypass? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#policy)

(defstruct beyond-transformer-lemma-capsule
  ((cut-pos : :fixnum) (raw-think-tokens : :fixnum) (risk-milli : :fixnum)
   (reason : :symbol) (digest-u64 : :integer) (capsule-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#lemma-capsule)

(defstruct beyond-transformer-session
  ((policy : beyond-transformer-policy) (json-constrained? : :boolean) (in-think? : :boolean)
   (think-tokens : :fixnum) (waves-evaluated : :fixnum)
   (consec-calm-waves : :fixnum) (consec-spin-waves : :fixnum)
   (last-entropy-mbits : :fixnum) (last-margin-milli : :fixnum) (last-risk-milli : :fixnum)
   (folded-closed? : :boolean) (last-fold-cut-pos : :fixnum)
   (think-tokens-saved : :fixnum) (depth-exits-cert : :fixnum) (lemma-capsules : :list)
   (pieces-observed : :fixnum) (in-code-fence? : :boolean)
   (backtick-run : :fixnum) (at-clause-boundary? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#session)

(defstruct beyond-transformer-verdict
  ((action            : :symbol)   ;; 'continue | 'bypass | 'fold-close-think
   (reason            : :symbol)   ;; 'active | 'lossless-or-json | 'spin-loop | 'budget-bound | 'conformal-converged
   (should-close?     : :boolean)
   (risk-milli        : :fixnum)
   (folded-span-toks  : :fixnum)
   (lemma-opt         : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#verdict)

(define-type (BeyondTransformerPolicyType @ Type.) .element?: beyond-transformer-policy?)
(define-type (BeyondTransformerLemmaCapsuleType @ Type.) .element?: beyond-transformer-lemma-capsule?)
(define-type (BeyondTransformerSessionType @ Type.) .element?: beyond-transformer-session?)
(define-type (BeyondTransformerVerdictType @ Type.) .element?: beyond-transformer-verdict?)
(define-type (BeyondTransformerProcedureType @ Type.) .element?: procedure?)
(define-type (EdvmProtoObjectType @ Type.) .element?: object?)

(define-type EdvmScopeType
  (.cc (Record bt-think-fold-admissible?:
                 [(.cc Function. inputs: [Bool Bool Bool Bool Bool Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [Bool])]
               bt-boundary-safe-think-fold-admissible?:
                 [(.cc Function. inputs: [Bool Bool Bool Bool Bool Bool Bool Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [Bool])]
               bt-lemma-capsule-bytes-bounded?: [(.cc Function. inputs: [Integer] outputs: [Bool])]
               bt-depth-exit-admissible?: [(.cc Function. inputs: [Bool Integer Integer Integer Integer] outputs: [Bool])]
               bt-mcde-moe-admissible?: [(.cc Function. inputs: [Bool Bool Bool Integer Integer] outputs: [Bool])]
               bt-latent-loop-step-verdict:
                 [(.cc Function. inputs: [Bool Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [Symbol])]
               bt-dflash-tri-epoch-handoff: [(.cc Function. inputs: [List Integer] outputs: [List])]
               bt-minimax-cold-expert-offload?: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer] outputs: [Bool])]
               create-beyond-transformer-session: [(.cc Function. inputs: [] optional: [Bool Bool] outputs: [BeyondTransformerSessionType])]
               beyond-transformer-observe-piece!: [(.cc Function. inputs: [BeyondTransformerSessionType String] outputs: [Bool])]
               beyond-transformer-session-boundary-safe?: [(.cc Function. inputs: [BeyondTransformerSessionType] outputs: [Bool])]
               beyond-transformer-observe-wave!:
                 [(.cc Function. inputs: [BeyondTransformerSessionType Integer Bool Bool Bool Integer Integer Integer Integer] outputs: [BeyondTransformerVerdictType])]
               beyond-transformer-certify-depth-exit!:
                 [(.cc Function. inputs: [BeyondTransformerSessionType Integer Integer Integer Integer] outputs: [Bool])]
               beyond-transformer-evaluate-mcde-moe!:
                 [(.cc Function. inputs: [BeyondTransformerSessionType Integer Integer] outputs: [Bool])]
               beyond-transformer-metrics: [(.cc Function. inputs: [] outputs: [List])]
               beyond-transformer-component-sealed?: [(.cc Function. inputs: [] outputs: [Bool])]
               create-latent-loop-controller:          [BeyondTransformerProcedureType]
               latent-loop-controller-step!:           [BeyondTransformerProcedureType]
               latent-loop-handoff-to-dflash!:         [BeyondTransformerProcedureType]
               latent-loop-metrics:                    [BeyondTransformerProcedureType]
               reset-latent-loop-metrics!:             [BeyondTransformerProcedureType]
               oestm-orthogonal-admissible?:           [BeyondTransformerProcedureType]
               oestm-bank-create:                      [BeyondTransformerProcedureType]
               oestm-make-tx:                          [BeyondTransformerProcedureType]
               oestm-commit-tx!:                       [BeyondTransformerProcedureType]
               promise-key-coherent?:                  [BeyondTransformerProcedureType]
               linear-dma-pool-create:                 [BeyondTransformerProcedureType]
               single-flight-run-batch-srfi226!:       [BeyondTransformerProcedureType]
               oestm-single-flight-metrics:            [BeyondTransformerProcedureType]
               reset-oestm-single-flight-metrics!:     [BeyondTransformerProcedureType]
               run-preemptive-micro-quantum-schedule!: [BeyondTransformerProcedureType]
               evolution-vector-admissible?:           [BeyondTransformerProcedureType]
               pareto-strictly-better?:                [BeyondTransformerProcedureType]
               next-step-toward-shannon-floor:         [BeyondTransformerProcedureType]
               pareto-governor-create:                      [BeyondTransformerProcedureType]
               pareto-governor-propose-evolution!:          [BeyondTransformerProcedureType]
               micro-quantum-pareto-metrics:                [BeyondTransformerProcedureType]
               reset-micro-quantum-pareto-metrics!:         [BeyondTransformerProcedureType]
               SiliconChannelMixin.:                        [EdvmProtoObjectType]
               AppleUmaChannelProto.:                       [EdvmProtoObjectType]
               NvidiaHopperChannelProto.:                   [EdvmProtoObjectType]
               AscendDavinciChannelProto.:                  [EdvmProtoObjectType]
               silicon-route-compute-channel:               [BeyondTransformerProcedureType]
               silicon-plan-pingpong-superwave:             [BeyondTransformerProcedureType]
               EdvmShannonChannelRuntimeProto.:             [EdvmProtoObjectType]
               shannon-evaluate-prototype-channel-law:      [BeyondTransformerProcedureType]
               shannon-conformal-risk-ledger:               [BeyondTransformerProcedureType]
               shannon-evaluate-ablation-ladder:            [BeyondTransformerProcedureType]
               shannon-ablation-strict-pareto-chain?:       [BeyondTransformerProcedureType]
               shannon-verify-dynamic-envelope-isolation!:  [BeyondTransformerProcedureType]
               shannon-channel-metrics:                     [BeyondTransformerProcedureType]
               reset-shannon-channel-metrics!:              [BeyondTransformerProcedureType]
               EdvmCanonicalEmuuSubsumptionProto.:          [EdvmProtoObjectType]
               emuu-super32-columnar-dominance-audit:       [BeyondTransformerProcedureType]
               emuu-transport-rotary-pos:                   [BeyondTransformerProcedureType]
               emuu-transport-rotary-f32!:                  [BeyondTransformerProcedureType]
               emuu-canonical-pool-create:                  [BeyondTransformerProcedureType]
               emuu-canonical-pool-intern!:                 [BeyondTransformerProcedureType]
               emuu-canonical-pool-lookup:                  [BeyondTransformerProcedureType]
               emuu-canonical-nonprefix-dag-savings:        [BeyondTransformerProcedureType]
               emuu-split-merkle-build-delta-packet:        [BeyondTransformerProcedureType]
               emuu-split-merkle-hydrate-cut!:              [BeyondTransformerProcedureType]
               emuu-subsumption-selective-recertify!:       [BeyondTransformerProcedureType]
               canonical-cut-metrics:                       [BeyondTransformerProcedureType]
               reset-canonical-cut-metrics!:                [BeyondTransformerProcedureType]
               EdvmCompositionalServingProto.:              [EdvmProtoObjectType]
               cfms-l0-entry-admissible?:                   [BeyondTransformerProcedureType]
               cfms-single-flight-coalescable?:             [BeyondTransformerProcedureType]
               cfms-jepa-single-flight-coalescable?:        [BeyondTransformerProcedureType]
               cfms-vocab-quotient-admissible?:             [BeyondTransformerProcedureType]
               cfms-evaluate-shared-defeat-fence:           [BeyondTransformerProcedureType]
               cfms-serve-neural-batch!:                    [BeyondTransformerProcedureType]
               cfms-serve-jepa-quotient-neural-batch!:      [BeyondTransformerProcedureType]
               cfms-recertify-compositional-policy!:        [BeyondTransformerProcedureType]
               compositional-serving-metrics:               [BeyondTransformerProcedureType]
               reset-compositional-serving-metrics!:        [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-create:              [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-install-morphism!:   [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-resolve-or-short-circuit!: [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-dred-defeat!:        [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-fork-cone!:          [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-stage-cone!:         [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-abort-cone!:         [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-apply-cone-lora-wy:  [BeyondTransformerProcedureType]
               sgpt-plasticity-runtime-consolidate-cone!:   [BeyondTransformerProcedureType]
               sgpt-plasticity-metrics:                     [BeyondTransformerProcedureType]
               epistemic-federation-runtime-create:         [BeyondTransformerProcedureType]
               epistemic-federation-runtime-close!:         [BeyondTransformerProcedureType]
               epistemic-federation-register-sort!:         [BeyondTransformerProcedureType]
               epistemic-federation-send-envelope!:         [BeyondTransformerProcedureType]
               epistemic-federation-receive-and-mount!:     [BeyondTransformerProcedureType]
               epistemic-federation-snapshot-sigma-cut!:    [BeyondTransformerProcedureType]
               epistemic-federation-sigkill-hot-takeover!:  [BeyondTransformerProcedureType]
               epistemic-federation-metrics:                [BeyondTransformerProcedureType]
               holographic-evolution-runtime-create:        [BeyondTransformerProcedureType]
               holographic-evolution-register-clause-hologram!: [BeyondTransformerProcedureType]
               holographic-evolution-resolve-and-coroute!:  [BeyondTransformerProcedureType]
               holographic-evolution-dred-defeat-sync!:     [BeyondTransformerProcedureType]
               holographic-evolution-consolidate-and-bump!: [BeyondTransformerProcedureType]
               holographic-evolution-enter-wave!:           [BeyondTransformerProcedureType]
               holographic-evolution-exit-wave!:            [BeyondTransformerProcedureType]
               holographic-evolution-propose-superwave-swap!: [BeyondTransformerProcedureType]
               holographic-evolution-federated-evolve-superwave!: [BeyondTransformerProcedureType]
               holographic-evolution-active-entry:          [BeyondTransformerProcedureType]
               holographic-evolution-stats:                 [BeyondTransformerProcedureType]
               holographic-evolution-metrics:               [BeyondTransformerProcedureType]
               IntentMoeResidencyProto.:                    [EdvmProtoObjectType]
               intent-moe-residency-metrics:                [BeyondTransformerProcedureType]
               reset-intent-moe-residency-metrics!:         [BeyondTransformerProcedureType]
               intent-moe-admit-tail-prune?:                [BeyondTransformerProcedureType]
               intent-moe-resident-tier?:                   [BeyondTransformerProcedureType]
               intent-moe-demote-tier-once:                 [BeyondTransformerProcedureType]
               intent-moe-tier-bytes:                       [BeyondTransformerProcedureType]
               intent-moe-can-evict-or-unload?:             [BeyondTransformerProcedureType]
               intent-moe-admit-demand-hot-reload?:         [BeyondTransformerProcedureType]
               create-intent-moe-bank:                      [BeyondTransformerProcedureType]
               intent-moe-layer-live-count:                 [BeyondTransformerProcedureType]
               intent-moe-layer-hot-experts:                [BeyondTransformerProcedureType]
               intent-moe-slot-demote-step!:                [BeyondTransformerProcedureType]
               intent-moe-coexist-prewave-sync!:            [BeyondTransformerProcedureType]
               intent-moe-pin-expert!:                      [BeyondTransformerProcedureType]
               intent-moe-unpin-expert!:                    [BeyondTransformerProcedureType]
               intent-moe-hot-reload-expert!:               [BeyondTransformerProcedureType]
               intent-moe-bind-user-intent!:                [BeyondTransformerProcedureType]
               intent-moe-enter-reasoning-phase!:           [BeyondTransformerProcedureType]
               intent-moe-unload-reasoning-clause!:         [BeyondTransformerProcedureType]
               intent-moe-observe-coactivation!:            [BeyondTransformerProcedureType]
               intent-moe-predict-next-experts:             [BeyondTransformerProcedureType]
               intent-moe-route-adaptive!:                  [BeyondTransformerProcedureType]
               intent-moe-bank-stats:                       [BeyondTransformerProcedureType]
               OsCoexistentElasticMoeProto.:                [EdvmProtoObjectType]
               uma-coexistent-moe-metrics:                  [BeyondTransformerProcedureType]
               reset-uma-coexistent-moe-metrics!:           [BeyondTransformerProcedureType]
               uma-coexist-precision-lattice-valid?:        [BeyondTransformerProcedureType]
               uma-coexist-admit-lossy-precision?:          [BeyondTransformerProcedureType]
               uma-coexist-regime-rank:                     [BeyondTransformerProcedureType]
               uma-coexist-classify-regime:                 [BeyondTransformerProcedureType]
               uma-coexist-foreground-floor-mib:            [BeyondTransformerProcedureType]
               uma-coexist-target-budget-mib:               [BeyondTransformerProcedureType]
               uma-coexist-contraction-priority:            [BeyondTransformerProcedureType]
               uma-coexist-bank-resident-bytes:             [BeyondTransformerProcedureType]
               uma-coexist-bank-tier-counts:                [BeyondTransformerProcedureType]
               create-uma-coexistent-moe-governor:          [BeyondTransformerProcedureType]
               uma-coexist-attach-bank!:                    [BeyondTransformerProcedureType]
               uma-coexist-stream-cold-direct!:             [BeyondTransformerProcedureType]
               uma-coexist-sync-telemetry!:                 [BeyondTransformerProcedureType]
               uma-coexist-governor-stats:                  [BeyondTransformerProcedureType]
               PhysicalElasticMoeSlabProto.:                [EdvmProtoObjectType]
               physical-elastic-slab-metrics:               [BeyondTransformerProcedureType]
               reset-physical-elastic-slab-metrics!:        [BeyondTransformerProcedureType]
               elastic-slab-q2-bytes:                       [BeyondTransformerProcedureType]
               elastic-slab-q4-equiv-bytes:                 [BeyondTransformerProcedureType]
               elastic-slab-eora-factor-bytes:              [BeyondTransformerProcedureType]
               elastic-slab-eora-rank-admissible?:          [BeyondTransformerProcedureType]
               elastic-slab-select-exec-path:               [BeyondTransformerProcedureType]
               elastic-slab-matrix-live-bytes:              [BeyondTransformerProcedureType]
               elastic-slab-q2-u8-seal:                     [BeyondTransformerProcedureType]
               pack-matrix-q2-0-emmu:                       [BeyondTransformerProcedureType]
               verify-q2-eora-matrix-seal?:                 [BeyondTransformerProcedureType]
               fit-eora-residual!:                          [BeyondTransformerProcedureType]
               drop-eora-factors!:                          [BeyondTransformerProcedureType]
               dequant-q2-eora-matrix-f32:                  [BeyondTransformerProcedureType]
               q2-eora-matvec-scalar-ref-f32!:              [BeyondTransformerProcedureType]
               q2-eora-matvec-f32!:                         [BeyondTransformerProcedureType]
               q2-eora-matvec-batch-f32!:                   [BeyondTransformerProcedureType]
               elastic-slab-backend-tile-width:             [BeyondTransformerProcedureType]
               elastic-slab-plan-gpu-dispatch:              [BeyondTransformerProcedureType]
               elastic-slab-pack-gpu-dispatch-256b!:        [BeyondTransformerProcedureType]
               elastic-slab-pack-layer-moe-tape-256b!:      [BeyondTransformerProcedureType]
               create-physical-elastic-moe-store:           [BeyondTransformerProcedureType]
               physical-elastic-moe-store-close!:           [BeyondTransformerProcedureType]
               physical-elastic-moe-store-async-stage-cap:  [BeyondTransformerProcedureType]
               physical-elastic-moe-bind-model-weights!:    [BeyondTransformerProcedureType]
               physical-elastic-moe-slab-ref:               [BeyondTransformerProcedureType]
               physical-elastic-moe-slab-live-bytes:        [BeyondTransformerProcedureType]
               physical-elastic-moe-store-live-bytes:       [BeyondTransformerProcedureType]
               physical-elastic-moe-exact-window-live-bytes: [BeyondTransformerProcedureType]
               physical-elastic-moe-exact-window-invalidate!: [BeyondTransformerProcedureType]
               physical-elastic-moe-prefetch-exact-window!: [BeyondTransformerProcedureType]
               physical-elastic-moe-start-async-lookahead!: [BeyondTransformerProcedureType]
               physical-elastic-moe-await-async-lookahead!: [BeyondTransformerProcedureType]
               physical-elastic-moe-prewave-prepack-budget: [BeyondTransformerProcedureType]
               physical-elastic-moe-prepack-slot!:          [BeyondTransformerProcedureType]
               physical-elastic-moe-step-prewave-prepacks!: [BeyondTransformerProcedureType]
               physical-elastic-moe-prepack-all-hot!:       [BeyondTransformerProcedureType]
               physical-elastic-moe-transition-slot!:       [BeyondTransformerProcedureType]
               physical-elastic-moe-prewave-refinement-budget: [BeyondTransformerProcedureType]
               physical-elastic-moe-pending-refinements:    [BeyondTransformerProcedureType]
               physical-elastic-moe-step-refinement!:       [BeyondTransformerProcedureType]
               physical-elastic-moe-step-prewave-refinements!: [BeyondTransformerProcedureType]
               physical-elastic-moe-drain-refinements!:     [BeyondTransformerProcedureType]
               physical-elastic-moe-plan-gpu-dispatch:      [BeyondTransformerProcedureType]
               physical-elastic-moe-pack-gpu-dispatch-256b!: [BeyondTransformerProcedureType]
               physical-elastic-moe-pack-layer-tape-256b!:  [BeyondTransformerProcedureType]
               physical-elastic-moe-classify-group-path:    [BeyondTransformerProcedureType]
               physical-elastic-moe-classify-group-path-fast: [BeyondTransformerProcedureType]
               physical-elastic-moe-pin-exact-hit!:         [BeyondTransformerProcedureType]
               physical-elastic-moe-admit-and-pin-exact!:   [BeyondTransformerProcedureType]
               physical-elastic-moe-unpin-exact-slot!:      [BeyondTransformerProcedureType]
               physical-elastic-moe-exec-exact-weights-group!: [BeyondTransformerProcedureType]
               physical-elastic-moe-exec-readonly-group!:   [BeyondTransformerProcedureType]
               physical-elastic-moe-record-group-exec!:     [BeyondTransformerProcedureType]
               physical-elastic-moe-exec-expert!:           [BeyondTransformerProcedureType]
               physical-elastic-moe-exec-expert-batch!:     [BeyondTransformerProcedureType]
               physical-elastic-moe-store-stats:            [BeyondTransformerProcedureType]
               create-edvm-seq-manifold:                    [BeyondTransformerProcedureType]
               attach-edvm-manifold!:                       [BeyondTransformerProcedureType]
               seq-edvm-manifold:                           [BeyondTransformerProcedureType]
               edvm-seq-fork-with-manifold:                 [BeyondTransformerProcedureType]
               edvm-manifold-set-active-clause!:            [BeyondTransformerProcedureType]
               edvm-manifold-set-plasticity-cone!:          [BeyondTransformerProcedureType]
               edvm-manifold-bump-plasticity-epoch!:        [BeyondTransformerProcedureType]
               edvm-manifold-set-l0-tlb!:                   [BeyondTransformerProcedureType]
               edvm-manifold-set-moe-coroute-observer!:     [BeyondTransformerProcedureType]
               edvm-manifold-set-moe-residency-bank!:       [BeyondTransformerProcedureType]
               edvm-manifold-bind-intent!:                  [BeyondTransformerProcedureType]
               edvm-manifold-enter-reasoning-phase!:        [BeyondTransformerProcedureType]
               edvm-manifold-fold-think-unload!:            [BeyondTransformerProcedureType]
               edvm-manifold-dred-retract-clause!:          [BeyondTransformerProcedureType]
               edvm-manifold-sync-oestm-dred!:              [BeyondTransformerProcedureType]
               edvm-manifold-bind-jepa-runtime!:            [BeyondTransformerProcedureType]
               edvm-manifold-stats:                         [BeyondTransformerProcedureType]
               exec-edvm-gqa-attention!:                    [BeyondTransformerProcedureType]
               exec-edvm-ssm-layer!:                        [BeyondTransformerProcedureType]
               edvm-ssm-restitch-excised-chain!:            [BeyondTransformerProcedureType]
               EdvmTwoSidedSpacetimeProto.:                 [EdvmProtoObjectType]
               edvm-estimate-logits-shannon-stats:          [BeyondTransformerProcedureType]
               edvm-spine-preserving-subdepth-admissible?:  [BeyondTransformerProcedureType]
               edvm-run-neural-latent-loop!:                [BeyondTransformerProcedureType]
               edvm-step-spine-preserving-subdepth!:        [BeyondTransformerProcedureType]
               edvm-compare-subdepth-vs-naive-layerskip!:   [BeyondTransformerProcedureType]
               two-sided-spacetime-metrics:                 [BeyondTransformerProcedureType]
               reset-two-sided-spacetime-metrics!:          [BeyondTransformerProcedureType]
               EdvmHeterogeneousCartridgeProto.:            [EdvmProtoObjectType]
               edvm-emit-neural-lemma-cartridge!:           [BeyondTransformerProcedureType]
               edvm-attempt-cross-arch-isomorphic-cut!:     [BeyondTransformerProcedureType]
               edvm-graduate-cartridge-to-peer!:            [BeyondTransformerProcedureType]
               edvm-revoke-graduated-clause-dred!:          [BeyondTransformerProcedureType]
               edvm-recertify-spacetime-cartridge-policy!:  [BeyondTransformerProcedureType]
               cartridge-graduation-metrics:                [BeyondTransformerProcedureType]
               reset-cartridge-graduation-metrics!:         [BeyondTransformerProcedureType]
               EdvmConformalSpacetimeGovernorProto.:        [EdvmProtoObjectType]
               conformal-spacetime-metrics:                 [BeyondTransformerProcedureType]
               reset-conformal-spacetime-metrics!:          [BeyondTransformerProcedureType]
               create-conformal-spacetime-governor:         [BeyondTransformerProcedureType]
               conformal-spacetime-reset-ledger!:           [BeyondTransformerProcedureType]
               conformal-spacetime-ledger-conserved?:       [BeyondTransformerProcedureType]
               conformal-spacetime-audit-base-core-invariance: [BeyondTransformerProcedureType]
               conformal-spacetime-admit-lossy-stage!:      [BeyondTransformerProcedureType]
               conformal-spacetime-step-wave!:              [BeyondTransformerProcedureType]
               conformal-spacetime-recertify-policy!:       [BeyondTransformerProcedureType]
               EdvmActorEpistemicMeshProto.:                [EdvmProtoObjectType]
               actor-epistemic-mesh-metrics:                [BeyondTransformerProcedureType]
               reset-actor-epistemic-mesh-metrics!:         [BeyondTransformerProcedureType]
               make-actor-epistemic-task-spec:              [BeyondTransformerProcedureType]
               edvm-run-actor-epistemic-mesh!:              [BeyondTransformerProcedureType]
               edvm-verify-actor-mesh-vs-serial-0ulp!:      [BeyondTransformerProcedureType]
               EdvmDuplexEpistemicDirectorProto.:           [EdvmProtoObjectType]
               duplex-epistemic-director-metrics:           [BeyondTransformerProcedureType]
               reset-duplex-epistemic-director-metrics!:    [BeyondTransformerProcedureType]
               create-duplex-epistemic-director:            [BeyondTransformerProcedureType]
               duplex-director-register-peer-revocation-hook!: [BeyondTransformerProcedureType]
               duplex-director-step-turn!:                  [BeyondTransformerProcedureType]
               duplex-director-preempt-barge-in!:           [BeyondTransformerProcedureType]
               duplex-director-graduate-untainted-cartridge!: [BeyondTransformerProcedureType]
               duplex-director-recertify-policy!:           [BeyondTransformerProcedureType]
               EdvmSelfAcceleratingSessionProto.:           [EdvmProtoObjectType]
               self-accelerating-session-metrics:           [BeyondTransformerProcedureType]
               reset-self-accelerating-session-metrics!:    [BeyondTransformerProcedureType]
               create-self-accelerating-session:            [BeyondTransformerProcedureType]
               self-accelerating-session-lookup-crystal:    [BeyondTransformerProcedureType]
               self-accelerating-session-step!:             [BeyondTransformerProcedureType]
               self-accelerating-session-retract-premise!:  [BeyondTransformerProcedureType]
               self-accelerating-session-monotonic-staircase?: [BeyondTransformerProcedureType]
               self-accelerating-session-recertify-policy!: [BeyondTransformerProcedureType]
               EdvmFederatedAsyncRefinementMeshProto.:      [EdvmProtoObjectType]
               federated-refinement-mesh-metrics:           [BeyondTransformerProcedureType]
               reset-federated-refinement-mesh-metrics!:    [BeyondTransformerProcedureType]
               edvm-matrix-frobenius-sq-err:                [BeyondTransformerProcedureType]
               edvm-run-concurrent-async-eora-refinement!:  [BeyondTransformerProcedureType]
               edvm-run-federated-split-merkle-and-byzantine-handoff!: [BeyondTransformerProcedureType]
               edvm-recertify-federated-refinement-policy!: [BeyondTransformerProcedureType]
               EdvmJepaActorLookaheadMeshProto.:            [EdvmProtoObjectType]
               jepa-actor-mesh-metrics:                     [BeyondTransformerProcedureType]
               reset-jepa-actor-mesh-metrics!:              [BeyondTransformerProcedureType]
               make-jepa-actor-epistemic-task-spec:         [BeyondTransformerProcedureType]
               edvm-run-jepa-actor-quotient-mesh!:          [BeyondTransformerProcedureType]
               edvm-verify-jepa-actor-mesh-vs-serial-0ulp!: [BeyondTransformerProcedureType]
               edvm-stage-hjepa-moe-lookahead-and-step!:    [BeyondTransformerProcedureType]
               EdvmJepaCrystalFederationProto.:             [EdvmProtoObjectType]
               jepa-crystal-federation-metrics:             [BeyondTransformerProcedureType]
               reset-jepa-crystal-federation-metrics!:      [BeyondTransformerProcedureType]
               edvm-step-hjepa-self-accelerating-session!:  [BeyondTransformerProcedureType]
               edvm-federate-jepa-subgoal-crystal-to-peer!: [BeyondTransformerProcedureType]
               edvm-recertify-jepa-crystal-federation-policy!: [BeyondTransformerProcedureType])
       identity: 'edvm/scope
       sealed: #t))

(def BeyondTransformerScopeType EdvmScopeType)
