;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/residency/interface.ss`).
;;; Unifies multi-platform POO Residency features under one top-level runtime plane.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Residency)

(.def Residency
  identity: 'residency
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.execution-residency
          kontinuum.cap.sparse-expert-residency
          kontinuum.cap.wave-arbiter
          kontinuum.cap.memory-floor-guard
          kontinuum.cap.frontier-governance
          kontinuum.cap.epistemic-backbone
          kontinuum.cap.multi-platform-poo)
  core:
  (.o admissions: (.o)
      scope-contract: ResidencyScopeType
      exports: ResidencyModuleIdentity.)
  features: '(execution-residency
              sparse-expert-residency
              wave-arbiter
              memory-floor-guard
              frontier-governance
              epistemic-backbone
              residency-guard
              pareto-kdt-governor
              pressure-policy
              oopp-effect-handlers
              moe-strata-cache
              spec-tree-actors
              think-continuation-trap
              oopp-wave-bridge
              hole-dag-actors
              span-serving-actors
              bitplane-fastweight-actors
              memory-governor-policy
              checkpoint-protocol
              serving-session-records
              scheduler-credit
              memory-governor
              residency-wave-guard
              epistemic-serving-bridge
              online-cut-policy
              device-wave-drivers
              layer-stream-coherency
              spec-egress-broker
              quant-dispatch
              kernel-staging
              batch-prep-lanes
              ensemble-peer-tx
              ensemble-peer-rx
              semantic-repair-actor
              crucible-cadence
              ascent-policy-cone
              subspace-wavefront
              policy-proof-audit
              policy-timeline
              incremental-witness
              cartridge-plane
              trap-syscall
              lookahead-prefetch
              delta-strata-control
              ensemble-host
              shm-slab-lane
              offheap-data-lane
              silicon-concurrency
              triple-overlap-scheduler
              request-cascade
              idwr-context-folding
              idwr-tape-prewarm
              idwr-natural-fork
              idwr-nodecode-collapse
              idwr-span-stream
              idwr-mesh
              offheap-session
              expert-mesh
              epistemic-bridge
              subspace-head-bank
              manifest-converged-topology
              scheme-pure-boundary
              lineage-session
              prompt-prefix-cache
              kv-slice-worker
              kv-tiering
              kv-disk-store
              certified-orchestrator
              federated-fabric))
