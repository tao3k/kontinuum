;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.emmu` Yuanxu DI Module Interface (`ADR-0097`).
;;; Mirrors `poo-flow/modules/sandbox/interface.ss`: EMMU owns its own Runtime DI
;;; folder and composes `+super-warp`, `+strat-gdn`, and `+pipeline` explicitly under
;;; `./features/` via `mode: explicit` in `init.ss`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Emmu
        (import: "types.ss")
        (import: "objects.ss"))

(.def Emmu
  identity: 'emmu
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.emmu
          kontinuum.cap.super-warp
          kontinuum.cap.stratified-gdn)
  core: (.o admissions: (.o)
            scope-contract: EmmuScopeType
            exports: EmmuExports.)
  features: '(super-warp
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
              silicon-bank-governor))
