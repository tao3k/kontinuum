;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed POO Receipt & Scope Contracts for `Dev.paper`
;;; (`dev/paper/types.ss`, `< 400 LOC`, strictly zero `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/number Integer Real)
        (only-in :clan/poo/type define-type Record Symbol String Bool List Or Function.)
        "./crucible-config.ss")

(export
  (import: "./crucible-config.ss")
  EmpiricalReceiptType
  ShannonChannelRowType
  ShannonAblationStageRowType
  ShannonAblationReceiptType
  CheckType
  MilestoneType
  ReferenceType
  IdeaType
  PaperScopeType)

(define-type ShannonChannelRowType
  (.cc (Record
         substrate-id:             [Symbol]
         interconnect-driver:      [Symbol]
         logical-bytes:            [Integer]
         shannon-physical-bytes:   [Integer]
         shannon-coding-gain:      [Real]
         degenerate-roofline-cost: [Integer]
         shannon-channel-cost:     [Integer]
         breaks-roofline-ceiling?: [Bool]
         narrow-wave-path:         [Symbol]
         wide-wave-path:           [Symbol]
         pingpong-zero-hbm?:       [Bool])
       sealed: #t))

(define-type ShannonAblationStageRowType
  (.cc (Record
         tier-id:              [Symbol]
         ordered-spine-0ulp?:  [Bool]
         physical-dram-bytes:  [Integer]
         shannon-coding-gain:  [Real]
         tail-wait-us:         [Integer]
         energy-uj:            [Integer]
         conformal-risk-mnats: [Integer]
         federation-codecs:    [Integer])
       sealed: #t))

(define-type ShannonAblationReceiptType
  (.cc (Record
         strict-pareto-chain?:                  [Bool]
         roofline-subsumed-all-3?:              [Bool]
         envelope-selective-recert-ok?:         [Bool]
         zero-ulp-spine-all-tiers?:             [Bool]
         live-neural-cfms-0ulp?:                [Bool]
         live-split-merkle-0ulp?:               [Bool]
         live-two-sided-spacetime-ok?:          [Bool]
         live-heterogeneous-cartridge?:         [Bool]
         live-jepa-neural-quotient-0ulp?:       [Bool]
         live-jepa-multi-horizon-ok?:           [Bool]
         live-jepa-cfms-quotient-ok?:           [Bool]
         live-conformal-spacetime-ok?:          [Bool]
         live-actor-nm-mesh-0ulp?:              [Bool]
         live-duplex-director-ok?:              [Bool]
         live-self-accelerating-ok?:            [Bool]
         live-federated-refinement-ok?:         [Bool]
         live-hjepa-plastic-world-ok?:          [Bool]
         live-jepa-actor-mesh-0ulp?:            [Bool]
         live-jepa-spec-cascade-ok?:            [Bool]
         live-jepa-crystal-federation-ok?:      [Bool]
         live-speculative-tree-0ulp?:           [Bool]
         live-weave-router-ok?:                 [Bool]
         live-online-jepa-plasticity-ok?:       [Bool]
         live-jepa-causal-rollout-ok?:          [Bool]
         live-jepa-pyramidal-dred-ok?:          [Bool]
         live-closed-loop-spec-0ulp?:           [Bool]
         live-weave-jepa-epoch-router-ok?:      [Bool]
         live-atomic-dred-4store-ok?:           [Bool]
         live-router-kernel-superwave-ok?:      [Bool]
         live-weave-epistemic-gateway-ok?:      [Bool]
         live-hoisted-batch-smp-tree-ok?:       [Bool]
         live-unified-batched-spec-tree-ok?:    [Bool]
         live-weave-subturn-migration-0ulp?:    [Bool]
         live-weave-pareto-forest-ok?:          [Bool]
         live-persistent-spec-tree-arena-ok?:   [Bool]
         live-mla-flatkv-tombstone-cluster-ok?: [Bool]
         live-quiescent-superwave-ok?:          [Bool]
         live-http-weave-forest-ok?:            [Bool]
         live-thinking-convergence-cot-ok?:     [Bool]
         live-cot-pathology-resolution-ok?:     [Bool]
         live-virtual-prefix-cot-align-ok?:     [Bool]
         live-ssm-cot-and-disk-span-ok?:        [Bool]
         live-causal-prefill-think-0ulp?:       [Bool]
         live-tiled-online-attn-smp-m1-0ulp?:   [Bool]
         live-metal-resident-uma-dataplane-ok?: [Bool]
         live-metal-superblock-coalescing-ok?:  [Bool]
         live-metal-whole-model-1cb-ok?:        [Bool]
         live-metal-deferred-kv-fp16-ok?:       [Bool]
         live-metal-prebaked-tape-argmax-ok?:   [Bool]
         live-metal-whole-model-moe-tiled-ok?:  [Bool]
         live-progressive-cegar-cut-ok?:        [Bool]
         live-http-pingpong-failover-ok?:       [Bool]
         live-spacetime-thinking-governor-ok?:  [Bool]
         live-http-bucket1-cartridge-l0-ok?:    [Bool]
         live-causal-clause-bitplane-cut-ok?:   [Bool]
         live-http-counter-pareto-superwave-ok?: [Bool]
         live-kernel-bitplane-dma-pack-ok?:     [Bool]
         live-http-federated-counter-gossip-ok?: [Bool]
         live-cxl-ub-chained-dma-ok?:           [Bool]
         live-bucket3-disaggregated-failover-ok?: [Bool]
         live-vocab-centroid-epilogue-ok?:      [Bool]
         live-tri-fabric-scheduler-ok?:         [Bool]
         live-wavefront-epilogue-lowering-ok?:  [Bool]
         live-wavefront-fabric-orchestrator-ok?: [Bool]
         live-spec-tree-wave-lowering-ok?:      [Bool]
         live-spec-forest-risk-governor-ok?:    [Bool]
         live-superblock-tape-bridge-ok?:       [Bool]
         live-compound-shannon-autotuner-ok?:   [Bool]
         live-multilayer-superblock-stitcher-ok?: [Bool]
         live-declarative-policy-pipeline-ok?:  [Bool]
         live-cuda-blind-tape-actuator-ok?:     [Bool]
         live-cuda-dynamic-shannon-probe-ok?:   [Bool]
         live-cuda-tensorcore-oopp-ok?:         [Bool]
         live-cuda-whole-model-1cb-graph-ok?:   [Bool]
         live-cuda-35b-ceiling-saturation-ok?:  [Bool]
         live-cuda-35b-spec-tc-prefill-ok?:     [Bool]
         live-cuda-vce2-autonomous-spec-ok?:    [Bool]
         live-cuda-multiturn-prefix-prefill-ok?: [Bool]
         live-cuda-zero-replay-gdn-ok?:         [Bool]
         live-cuda-overvram-72b-shannon-ok?:    [Bool]
         live-cfms-shannon-gain:                [Real]
         live-split-merkle-wire-gain:           [Real]
         live-jepa-quotient-layer-gain:         [Real]
         live-jepa-cem-dram-gain:               [Real]
         live-conformal-engine-gain:            [Real]
         live-actor-canonical-gain:             [Real]
         live-duplex-director-gain:             [Real]
         live-self-accelerating-gain:           [Real]
         live-eora-mse-reduction-pct:           [Real]
         live-hjepa-hierarchy-gain:             [Real]
         live-jepa-actor-layer-gain:            [Real]
         live-jepa-spec-verify-gain:            [Real]
         live-speculative-tree-gain:            [Real]
         live-weave-router-gain:                [Real]
         live-online-jepa-mse-drop-pct:         [Real]
         live-jepa-causal-rollout-gain:         [Real]
         live-closed-loop-spec-gain:            [Real]
         live-weave-jepa-epoch-gain:            [Real]
         live-closed-loop-mse-drop-pct:         [Real]
         live-router-kernel-superwave-gain:     [Real]
         live-weave-gateway-l0-gain:            [Real]
         live-hoisted-batch-tree-gain:          [Real]
         live-unified-batched-spec-tree-gain:   [Real]
         live-weave-subturn-handoff-gain:       [Real]
         live-weave-pareto-forest-gain:         [Real]
         live-persistent-spec-tree-arena-gain:  [Real]
         live-mla-flatkv-spec-tree-gain:        [Real]
         live-quiescent-superwave-gain:         [Real]
         live-http-weave-forest-gain:           [Real]
         live-thinking-convergence-cot-gain:    [Real]
         live-cot-pathology-resolution-gain:    [Real]
         live-virtual-prefix-cot-align-gain:    [Real]
         live-ssm-cot-and-disk-span-gain:       [Real]
         live-causal-prefill-lm-elision-gain:   [Real]
         live-tiled-kv-read-reduction-gain:     [Real]
         live-metal-resident-weight-reuse-gain: [Real]
         live-progressive-cegar-cut-gain:       [Real]
         live-http-pingpong-epilogue-gain:      [Real]
         live-spacetime-thinking-governor-gain: [Real]
         live-http-bucket1-cartridge-l0-gain:   [Real]
         live-causal-clause-bitplane-wire-gain: [Real]
         live-http-counter-pareto-wait-gain:    [Real]
         live-kernel-bitplane-dma-shannon-gain: [Real]
         live-http-federated-counter-wait-gain: [Real]
         live-cxl-ub-chained-dma-gain:          [Real]
         live-bucket3-disaggregated-failover-gain: [Real]
         live-metal-superblock-cb-collapse-gain: [Real]
         live-metal-whole-model-1cb-gain:        [Real]
         live-metal-deferred-kv-fp16-gain:       [Real]
         live-metal-prebaked-tape-argmax-gain:   [Real]
         live-metal-whole-model-moe-tiled-gain:  [Real]
         live-vocab-centroid-epilogue-gain:     [Real]
         live-tri-fabric-scheduler-gain:        [Real]
         live-wavefront-epilogue-lowering-gain: [Real]
         live-wavefront-fabric-orchestrator-gain: [Real]
         live-spec-tree-wave-lowering-gain:     [Real]
         live-spec-forest-risk-governor-gain:   [Real]
         live-superblock-tape-bridge-gain:      [Real]
         live-compound-shannon-autotuner-gain:  [Real]
         live-multilayer-superblock-stitcher-gain: [Real]
         live-declarative-policy-pipeline-gain: [Real]
         live-cuda-blind-tape-actuator-gain:    [Real]
         live-cuda-dynamic-shannon-probe-gain:  [Real]
         live-cuda-tensorcore-oopp-gain:        [Real]
         live-cuda-whole-model-1cb-graph-gain:  [Real]
         live-cuda-35b-ceiling-saturation-gain: [Real]
         live-cuda-35b-spec-tc-prefill-gain:    [Real]
         live-cuda-vce2-autonomous-spec-gain:   [Real]
         live-cuda-multiturn-prefix-prefill-gain: [Real]
         live-cuda-zero-replay-gdn-gain:        [Real]
         live-cuda-overvram-72b-shannon-gain:   [Real]
         live-cuda-hybrid-spec-tree-gain:       [Real]
         live-cuda-overvram-m16-autospec-gain:  [Real]
         live-cuda-shannon-feature-prefix-gain: [Real]
         live-cuda-compound-multiturn-tree-gain: [Real]
         live-cuda-pcie-pinned-shannon-gain:    [Real]
         live-cuda-coop-oopp-longctx-gain:      [Real]
         peak-shannon-coding-gain:              [Real]
         conformal-risk-mnats:                  [Integer]
         tau-cert-mnats:                        [Integer]
         ablation-rows:                         [(List ShannonAblationStageRowType)]
         silicon-channel-rows:                  [(List ShannonChannelRowType)]
         summary:                               [String])
       sealed: #t))

(define-type EmpiricalReceiptType
  (.cc (Record
         id:                      [Symbol]
         zero-ulp-parity?:        [Bool]
         strict-dominance?:       [Bool]
         zero-counter-violations: [Integer]
         conformal-risk-mnats:    [Integer]
         tau-cert-mnats:          [Integer]
         proof-cert-mask:         [Integer]
         required-cert-mask:      [Integer]
         primary-metric-label:    [String]
         primary-metric-value:    [String]
         summary:                 [String])
       sealed: #t))

(define-type CheckType
  (.cc (Record
         kind:     [Symbol]
         study-id: [Symbol]
         argv:     [(List String)]
         markers:  [(List String)])
       sealed: #t))

(define-type MilestoneType
  (.cc (Record
         stage:     [Symbol]
         artifacts: [(List String)]
         checks:    [(List CheckType)])
       sealed: #t))

(define-type ReferenceType
  (.cc (Record
         path:         [String]
         declarations: [(List String)])
       sealed: #t))

(define-type IdeaType
  (.cc (Record
         id:         [Symbol]
         title:      [String]
         source:     [String]
         monograph:  [String]
         claim:      [String]
         coverage:   [String]
         next:       [String]
         sysml:      [(Or ReferenceType (List ReferenceType))]
         lean:       [(Or ReferenceType (List ReferenceType))]
         quint:      [(Or ReferenceType (List ReferenceType))]
         cbmc:       [(Or ReferenceType (List ReferenceType))]
         milestones: [(List MilestoneType)])
       sealed: #t))

(define-type PaperScopeType
  (.cc (Record
         ideas:                [(List IdeaType)]
         crucible-config:      [EdvmPaperCrucibleConfigType]
         run-crucible:         [(.cc Function. inputs: [Symbol] outputs: [EmpiricalReceiptType])]
         run-all-crucibles:    [(.cc Function. inputs: [] outputs: [(List EmpiricalReceiptType)])]
         run-shannon-ablation: [(.cc Function. inputs: [] outputs: [ShannonAblationReceiptType])]
         report:               [(.cc Function. inputs: [String] outputs: [String])]
         verify-idea:          [(.cc Function. inputs: [Symbol] outputs: [Symbol])])
       identity: 'paper/scope
       sealed: #t))
