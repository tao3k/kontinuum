;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export LoopedSelfSpecDynamicDepthDescriptor
        LoopedSelfSpecDynamicDepthFunflow)

(.def LoopedSelfSpecDynamicDepthDescriptor
  model-id: 'looped-self-spec-dynamic-depth
  spec-file: "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth.qnt"
  adversarial-file: "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth_adversarial.qnt"
  invariants: '(invZeroExtraDraftRam
                invZeroRefoldOnFastToggle
                invDecoupledSsmPreserved
                invAcceptanceBoundsAndLossless
                invEscalationWatermarkExact
                invAll))

(def LoopedSelfSpecDynamicDepthFunflow
  (make-formal-proof-funflow
    identity: 'looped-self-spec-dynamic-depth
    scope-paths: '("csrc/core/spec_frontier.c"
                   "csrc/core/spec_frontier_wave.c"
                   "csrc/core/spec_frontier_looped.c"
                   "csrc/core/spec_frontier_looped_batch.c"
                   "csrc/core/looped_self_spec.c"
                   "csrc/core/looped_depth.c"
                   "csrc/core/speculative.c"
                   "csrc/core/spec_batch.c"
                   "kernel/tile-pipeline/features/unary-quant-ast/unary-quant-alg-ast.ss"
                   "csrc/backends/metal/metal_frontier_fusion.m"
                   "csrc/formats/gguf.c"
                   "server/scheduler-plane/features/speculative-cascade/self-spec.ss")
    quint-spec: "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth.qnt"
    quint-adversarial: "dev/proofs/quint/looped-self-spec-dynamic-depth/looped_self_spec_dynamic_depth_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/LoopedSelfSpecAndDynamicDepth.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/looped-self-spec-c11/harness.c")))
