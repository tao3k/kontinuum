;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed POO Contracts and Declarative Dynamic Envelope for `Dev.paper`
;;; (`dev/paper/types.ss`, strictly zero `Any`, zero hardcoded crucible thresholds).

(import (only-in :clan/poo/object .def .o .cc)
        (only-in :clan/poo/number Integer Real)
        (only-in :clan/poo/type define-type Record Symbol String Bool List Or Function.))

(export
  EdvmPaperCrucibleConfigType
  DefaultEdvmPaperCrucibleConfig.
  EmpiricalReceiptType
  ShannonChannelRowType
  ShannonAblationStageRowType
  ShannonAblationReceiptType
  CheckType
  MilestoneType
  ReferenceType
  IdeaType
  PaperScopeType)

(define-type EdvmPaperCrucibleConfigType
  (.cc (Record
         tau-cert-mnats:             [Integer]
         admitted-risk-mnats:        [Integer]
         breach-risk-mnats:          [Integer]
         full-obligation-mask:       [Integer]
         obligation-dep-masks:       [(List Integer)]
         hybrid-layers:              [Integer]
         hybrid-hidden-dim:          [Integer]
         hybrid-heads:               [Integer]
         hybrid-kv-heads:            [Integer]
         hybrid-ssm-heads:           [Integer]
         hybrid-ssm-k-dim:           [Integer]
         hybrid-ssm-v-dim:           [Integer]
         hybrid-conv-kernel:         [Integer]
         hybrid-schedule:            [String]
         hybrid-experts:             [Integer]
         hybrid-top-k:               [Integer]
         hybrid-ffn-dim:             [Integer]
         hybrid-expert-dim:          [Integer]
         hybrid-vocab-size:          [Integer]
         hybrid-block-toks:          [Integer]
         arena-block-cap:            [Integer]
         seq-block-cap:              [Integer]
         manifold-clause-cap:        [Integer]
         long-memory-a-scale:        [Real]
         seam-err-ceiling:           [Real]
         plasticity-rank:            [Integer]
         plasticity-trust-radius-q:  [Integer]
         plasticity-spec-cones:      [Integer]
         probe-vocab-size:           [Integer]
         probe-block-toks:           [Integer]
         sink-blocks:                [Integer]
         local-blocks:               [Integer]
         needle-theta-cutoff:        [Real]
         cegar-theta-cutoff:         [Real]
         cegar-score-err-budget:     [Real]
         cegar-margin-factor:        [Real]
         kv-bandwidth-ratio-cap-pct: [Integer]
         vq-vocab-size:              [Integer]
         vq-hidden-dim:              [Integer]
         vq-hot-count:               [Integer]
         vq-cold-clusters:           [Integer]
         vq-trials:                  [Integer]
         vq-min-row-reduction-pct:   [Real]
         bellman-verify-cost:        [Integer]
         bellman-step-cost:          [Integer]
         bellman-block-width:        [Integer]
         dflash-drift-milli:         [Integer]
         dflash-seed-radius-milli:   [Integer]
         dflash-seed-blocks:         [Integer]
         dflash-delta-blocks:        [Integer]
         dflash-total-blocks:        [Integer]
         tlb-capacity:               [Integer]
         quantum-cap-us:             [Integer]
         srfi226-switch-us:          [Integer]
         heavy-copy-switch-us:       [Integer]
         total-hydration-us:         [Integer]
         hydration-vector-len:       [Integer]
         interactive-slo-cap-us:     [Integer]
         single-flight-agents:       [Integer]
         per-wave-compute-bytes:     [Integer]
         corouted-compute-us:        [Integer]
         corouted-prefetch-us:       [Integer]
         corouted-residual-us:       [Integer]
         holo-base-core-cap:         [Integer]
         holo-total-s2-slots:        [Integer]
         holo-initial-waves:         [Integer]
         holo-candidate-waves:       [Integer]
         holo-sram-cap-bytes:        [Integer]
         pareto-dram-cap-bytes:      [Integer]
         pareto-energy-cap-uj:       [Integer]
         federation-family-count:    [Integer]
         federation-stake-bond:      [Integer]
         federation-tie-diff-milli:  [Integer]
         federation-eps-hw-milli:    [Integer]
         federation-byz-diff-milli:  [Integer]
         federation-uc-qps-overflow: [Integer]
         ablation-concept-span:      [Integer]
         ablation-total-pages:       [Integer]
         ablation-dred-live-pages:   [Integer]
         ablation-sgpt-mount-pages:  [Integer]
         ablation-full-bitplane-b:   [Integer]
         ablation-cegar-bitplane-b:  [Integer]
         ablation-framing-bytes:     [Integer]
         ablation-narrow-m-eff:      [Integer]
         ablation-wide-m-eff:        [Integer]
         ablation-superwave-stages:  [Integer]
         ablation-base-sram-bytes:   [Integer]
         ablation-stage-sram-bytes:  [Integer]
         ablation-act-bytes:         [Integer]
         ablation-codec-state-bytes: [Integer]
         envelope-tuned-capsule-b:    [Integer]
         envelope-overflow-capsule-b: [Integer])
       sealed: #t))

(.def DefaultEdvmPaperCrucibleConfig.
  tau-cert-mnats:             105
  admitted-risk-mnats:        72
  breach-risk-mnats:          140
  full-obligation-mask:       #b1111
  obligation-dep-masks:       '(#b0001 #b0010 #b0100 #b1000)
  hybrid-layers:              4
  hybrid-hidden-dim:          64
  hybrid-heads:               4
  hybrid-kv-heads:            2
  hybrid-ssm-heads:           4
  hybrid-ssm-k-dim:           8
  hybrid-ssm-v-dim:           8
  hybrid-conv-kernel:         4
  hybrid-schedule:            "SSSG"
  hybrid-experts:             4
  hybrid-top-k:               2
  hybrid-ffn-dim:             96
  hybrid-expert-dim:          48
  hybrid-vocab-size:          128
  hybrid-block-toks:          4
  arena-block-cap:            96
  seq-block-cap:              16
  manifold-clause-cap:        64
  long-memory-a-scale:        0.08
  seam-err-ceiling:           1.0e-5
  plasticity-rank:            4
  plasticity-trust-radius-q:  25
  plasticity-spec-cones:      8
  probe-vocab-size:           16
  probe-block-toks:           4
  sink-blocks:                2
  local-blocks:               2
  needle-theta-cutoff:        12.0
  cegar-theta-cutoff:         24.0
  cegar-score-err-budget:     4.0
  cegar-margin-factor:        2.0
  kv-bandwidth-ratio-cap-pct: 50
  vq-vocab-size:              256
  vq-hidden-dim:              32
  vq-hot-count:               32
  vq-cold-clusters:           14
  vq-trials:                  80
  vq-min-row-reduction-pct:   70.0
  bellman-verify-cost:        1200
  bellman-step-cost:          120
  bellman-block-width:        16
  dflash-drift-milli:         45
  dflash-seed-radius-milli:   16
  dflash-seed-blocks:         16
  dflash-delta-blocks:        4
  dflash-total-blocks:        1024
  tlb-capacity:               32
  quantum-cap-us:             250
  srfi226-switch-us:          5
  heavy-copy-switch-us:       42000
  total-hydration-us:         1500
  hydration-vector-len:       256
  interactive-slo-cap-us:     500
  single-flight-agents:       6
  per-wave-compute-bytes:     65536
  corouted-compute-us:        400
  corouted-prefetch-us:       320
  corouted-residual-us:       60
  holo-base-core-cap:         16
  holo-total-s2-slots:        64
  holo-initial-waves:         12
  holo-candidate-waves:       8
  holo-sram-cap-bytes:        131072
  pareto-dram-cap-bytes:      67108864
  pareto-energy-cap-uj:       50000
  federation-family-count:    6
  federation-stake-bond:      200
  federation-tie-diff-milli:  12
  federation-eps-hw-milli:    10
  federation-byz-diff-milli:  45
  federation-uc-qps-overflow: 10
  ablation-concept-span:      3
  ablation-total-pages:       64
  ablation-dred-live-pages:   36
  ablation-sgpt-mount-pages:  12
  ablation-full-bitplane-b:   4096
  ablation-cegar-bitplane-b:  2048
  ablation-framing-bytes:     512
  ablation-narrow-m-eff:      1
  ablation-wide-m-eff:        32
  ablation-superwave-stages:  4
  ablation-base-sram-bytes:   49152
  ablation-stage-sram-bytes:  65536
  ablation-act-bytes:         16384
  ablation-codec-state-bytes: 16384
  envelope-tuned-capsule-b:    8192
  envelope-overflow-capsule-b: 90000)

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
         strict-pareto-chain?:          [Bool]
         roofline-subsumed-all-3?:      [Bool]
         envelope-selective-recert-ok?: [Bool]
         zero-ulp-spine-all-tiers?:     [Bool]
         live-neural-cfms-0ulp?:          [Bool]
         live-split-merkle-0ulp?:         [Bool]
         live-two-sided-spacetime-ok?:    [Bool]
         live-heterogeneous-cartridge?:   [Bool]
         live-jepa-neural-quotient-0ulp?: [Bool]
         live-jepa-multi-horizon-ok?:     [Bool]
         live-jepa-cfms-quotient-ok?:     [Bool]
         live-conformal-spacetime-ok?:    [Bool]
         live-actor-nm-mesh-0ulp?:        [Bool]
         live-duplex-director-ok?:        [Bool]
         live-self-accelerating-ok?:      [Bool]
         live-federated-refinement-ok?:   [Bool]
         live-hjepa-plastic-world-ok?:    [Bool]
         live-jepa-actor-mesh-0ulp?:      [Bool]
         live-jepa-spec-cascade-ok?:      [Bool]
         live-jepa-crystal-federation-ok?: [Bool]
         live-speculative-tree-0ulp?:     [Bool]
         live-weave-router-ok?:           [Bool]
         live-online-jepa-plasticity-ok?: [Bool]
         live-jepa-causal-rollout-ok?:    [Bool]
         live-jepa-pyramidal-dred-ok?:    [Bool]
         live-closed-loop-spec-0ulp?:     [Bool]
         live-weave-jepa-epoch-router-ok?: [Bool]
         live-atomic-dred-4store-ok?:     [Bool]
         live-router-kernel-superwave-ok?: [Bool]
         live-weave-epistemic-gateway-ok?: [Bool]
         live-hoisted-batch-smp-tree-ok?: [Bool]
         live-unified-batched-spec-tree-ok?: [Bool]
         live-weave-subturn-migration-0ulp?: [Bool]
         live-weave-pareto-forest-ok?:    [Bool]
         live-persistent-spec-tree-arena-ok?: [Bool]
         live-mla-flatkv-tombstone-cluster-ok?: [Bool]
         live-quiescent-superwave-ok?:    [Bool]
         live-http-weave-forest-ok?:      [Bool]
         live-thinking-convergence-cot-ok?: [Bool]
         live-cot-pathology-resolution-ok?: [Bool]
         live-cfms-shannon-gain:          [Real]
         live-split-merkle-wire-gain:     [Real]
         live-jepa-quotient-layer-gain:   [Real]
         live-jepa-cem-dram-gain:         [Real]
         live-conformal-engine-gain:      [Real]
         live-actor-canonical-gain:       [Real]
         live-duplex-director-gain:       [Real]
         live-self-accelerating-gain:     [Real]
         live-eora-mse-reduction-pct:     [Real]
         live-hjepa-hierarchy-gain:       [Real]
         live-jepa-actor-layer-gain:      [Real]
         live-jepa-spec-verify-gain:      [Real]
         live-speculative-tree-gain:      [Real]
         live-weave-router-gain:          [Real]
         live-online-jepa-mse-drop-pct:   [Real]
         live-jepa-causal-rollout-gain:   [Real]
         live-closed-loop-spec-gain:      [Real]
         live-weave-jepa-epoch-gain:      [Real]
         live-closed-loop-mse-drop-pct:   [Real]
         live-router-kernel-superwave-gain: [Real]
         live-weave-gateway-l0-gain:      [Real]
         live-hoisted-batch-tree-gain:    [Real]
         live-unified-batched-spec-tree-gain: [Real]
         live-weave-subturn-handoff-gain: [Real]
         live-weave-pareto-forest-gain:   [Real]
         live-persistent-spec-tree-arena-gain: [Real]
         live-mla-flatkv-spec-tree-gain:  [Real]
         live-quiescent-superwave-gain:   [Real]
         live-http-weave-forest-gain:     [Real]
         live-thinking-convergence-cot-gain: [Real]
         live-cot-pathology-resolution-gain: [Real]
         peak-shannon-coding-gain:      [Real]
         conformal-risk-mnats:          [Integer]
         tau-cert-mnats:                [Integer]
         ablation-rows:                 [(List ShannonAblationStageRowType)]
         silicon-channel-rows:          [(List ShannonChannelRowType)]
         summary:                       [String])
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
         sysml:      [ReferenceType]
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
