;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Scope Contract for `Runtime.residency`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object Symbol))

(export ResidencyScopeType)

(define-type ResidencyScopeType
  (.cc (Record
        module: [Symbol]
        layer: [Symbol]
        execution-residency: [Object optional: #t]
        sparse-expert-residency: [Object optional: #t]
        wave-arbiter: [Object optional: #t]
        memory-floor-guard: [Object optional: #t]
        frontier-governance: [Object optional: #t]
        epistemic-backbone: [Object optional: #t]
        residency-guard: [Object optional: #t]
        pareto-kdt-governor: [Object optional: #t]
        pressure-policy: [Object optional: #t]
        oopp-effect-handlers: [Object optional: #t]
        moe-strata-cache: [Object optional: #t]
        spec-tree-actors: [Object optional: #t]
        think-continuation-trap: [Object optional: #t]
        oopp-wave-bridge: [Object optional: #t]
        hole-dag-actors: [Object optional: #t]
        span-serving-actors: [Object optional: #t]
        bitplane-fastweight-actors: [Object optional: #t]
        memory-governor-policy: [Object optional: #t]
        checkpoint-protocol: [Object optional: #t]
        serving-session-records: [Object optional: #t]
        scheduler-credit: [Object optional: #t]
        memory-governor: [Object optional: #t]
        residency-wave-guard: [Object optional: #t]
        epistemic-serving-bridge: [Object optional: #t]
        online-cut-policy: [Object optional: #t]
        device-wave-drivers: [Object optional: #t]
        layer-stream-coherency: [Object optional: #t]
        spec-egress-broker: [Object optional: #t]
        quant-dispatch: [Object optional: #t]
        kernel-staging: [Object optional: #t]
        batch-prep-lanes: [Object optional: #t]
        ensemble-peer-tx: [Object optional: #t]
        ensemble-peer-rx: [Object optional: #t]
        semantic-repair-actor: [Object optional: #t]
        crucible-cadence: [Object optional: #t]
        ascent-policy-cone: [Object optional: #t]
        subspace-wavefront: [Object optional: #t]
        policy-proof-audit: [Object optional: #t]
        policy-timeline: [Object optional: #t]
        incremental-witness: [Object optional: #t]
        cartridge-plane: [Object optional: #t]
        trap-syscall: [Object optional: #t]
        lookahead-prefetch: [Object optional: #t]
        delta-strata-control: [Object optional: #t]
        ensemble-host: [Object optional: #t]
        shm-slab-lane: [Object optional: #t]
        offheap-data-lane: [Object optional: #t]
        silicon-concurrency: [Object optional: #t]
        triple-overlap-scheduler: [Object optional: #t]
        request-cascade: [Object optional: #t]
        idwr-mesh: [Object optional: #t]
        offheap-session: [Object optional: #t]
        expert-mesh: [Object optional: #t]
        epistemic-bridge: [Object optional: #t]
        subspace-head-bank: [Object optional: #t]
        manifest-converged-topology: [Object optional: #t]
        scheme-pure-boundary: [Object optional: #t]
        lineage-session: [Object optional: #t]
        prompt-prefix-cache: [Object optional: #t]
        kv-slice-worker: [Object optional: #t]
        kv-tiering: [Object optional: #t]
        kv-disk-store: [Object optional: #t]
        certified-orchestrator: [Object optional: #t]
        federated-fabric: [Object optional: #t])
       identity: 'residency/scope
       sealed: #t))
