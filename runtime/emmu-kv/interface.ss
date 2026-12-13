;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/emmu-kv/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EmmuKv)

(.def EmmuKv
  identity: 'emmu-kv
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.emmu
          kontinuum.cap.emmu-kv-tree
          kontinuum.cap.super-warp
          kontinuum.cap.stratified-gdn
          kontinuum.cap.actuator-boundary
          kontinuum.assurance.zero-c-shader-boundary)
  core:
  (.o admissions: (.o)
      scope-contract: EmmuKvScopeType
      exports:
      (export-impl-slots impl.
        audit-c-scheme-boundary
        assert-c-scheme-boundary!
        make-emmu-kv-tree
        tier-cow-parent
        tier-fast-elided
        tier-fast-q4
        tier-mid-q8
        tier-slow-fp16
        substrate-has-emmu-super32-attn?
        substrate-has-emmu-strat-gdn-wy?
        substrate-has-emmu-batched-super32?
        substrate-has-emmu-neon-strat-codec?
        substrate-has-emmu-fused-pipeline?
        substrate-has-emmu-fp16-kv-2d?
        substrate-has-emmu-int8-i8mm-kv?
        substrate-has-emmu-mixed-kv-1024x?
        substrate-has-emmu-tier-migrate-overlap?
        substrate-has-emmu-merkle-hybrid?
        substrate-has-emmu-spec-tree-i8mm-gdn?
        substrate-has-emmu-metal-async-ffn?))
  features: '(kv-planner
              strata-residency
              fabric-session
              mesh-serving-sync-governor
              dram-residency
              short-circuit-serving
              lockfree-arena-directory
              gguf-tensor-index
              bitplane-pager
              predictive-pager
              spectral-basis
              tensor-abi
              pingpong-lfu
              mesh-emmu-cache
              mesh-emmu-feedback
              packstore-integrity-guard
              emmu-scope-runtime
              epistemic-mmu
              subspace-head-bank
              branch-lease-lane
              slab-buffer-pool
              epoch-ledger
              super-warp
              strat-gdn
              pipeline
              half-precision-kv
              int-matmul-kv
              mixed-kv-tier
              async-overlap
              merkle-hybrid
              spec-tree-verify
              device-async-ffn
              batched-tree-emmu
              vpt-megawave
              tiered-pyramid-ring
              convergence-zerospill-wave
              unified-end-to-end-wave
              adaptive-serving-wave
              graded-sparse-serving
              ctx-governed-wave
              escape-residency-wave
              resumable-silicon-bank
              streaming-silicon-fabric
              durable-streaming-checkpoint
              graceful-drain-checkpoint
              observability-quota-drain
              audit-chain-policy-reload
              distributed-protocol-bridge
              distributed-handoff-mesh
              cluster-quorum-failover
              federated-quorum-reconciler
              manifest-converged-topology
              federated-bloom-inventory
              scheme-pure-boundary
              epistemic-tlb
              upward-compiler
              residual-state
              fault-elevator
              federated-fabric
              serving-lifecycle-governor
              silicon-bank-governor
              dag-sealing
              ascent-governance
              wire-frame-codec
              plas-epistemic-wavefront
              endogenous-self-gate
              pd-slab-stage
              packstore-ab-rotation
              protocol-registry
              kv-scope
              graph-kv-session
              lineage-session
              prompt-prefix-cache
              kv-slice-worker
              kv-tiering
              kv-disk-store
              certified-orchestrator))
