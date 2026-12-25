;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contract and `:std/interface` verification for the four converged
;;; batch-prep-lanes, ensemble-peer-tx, semantic-repair-actor, and
;;; crucible-cadence Yuanxu Features under `Runtime.residency`.

(import :std/test
        :std/interface
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/types
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/interface
                   (Feature BatchPrepLanesFeature))
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/types
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/interface
                   (Feature EnsemblePeerTxFeature))
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/types
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/interface
                   (Feature EnsemblePeerRxFeature))
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/types
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/interface
                   (Feature SemanticRepairActorFeature))
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/types
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/crucible-cadence/interface
                   (Feature CrucibleCadenceFeature)))

(export runtime-batch-prep-repair-peer-tx-crucible-features-pbt-test)

(def runtime-batch-prep-repair-peer-tx-crucible-features-pbt-test
  (test-suite "Runtime Batch-Prep, Peer-TX, Semantic-Repair & Crucible-Cadence Features"

    (test-case "All five Yuanxu Features satisfy their contracts and scope-qualified requires"
      (let* ((rs0 (.o (module := 'residency) (layer := 'runtime)))
             (rs1 (EnableResidencyBatchPrepLanes rs0))
             (rs2 (EnableResidencyEnsemblePeerTx rs1))
             (rs3 (EnableResidencyEnsemblePeerRx rs2))
             (rs4 (EnableResidencySemanticRepairActor rs3))
             (rs5 (EnableResidencyCrucibleCadence rs4)))
        (check (element? ResidencyBatchPrepLanesFeatureContract rs1) => #t)
        (check (element? ResidencyEnsemblePeerTxFeatureContract rs2) => #t)
        (check (element? ResidencyEnsemblePeerRxFeatureContract rs3) => #t)
        (check (element? ResidencySemanticRepairActorFeatureContract rs4) => #t)
        (check (element? ResidencyCrucibleCadenceFeatureContract rs5) => #t)
        (check (.@ BatchPrepLanesFeature requires) => '(concurrency/actor-worker-pool))
        (check (.@ EnsemblePeerTxFeature requires) => '(emmu-kv/wire-frame-codec))
        (check (.@ EnsemblePeerRxFeature requires) => '(residency/ensemble-peer-tx emmu-kv/wire-frame-codec))
        (check (.@ SemanticRepairActorFeature requires)
               => '(residency/serving-session-records residency/checkpoint-protocol))
        (check (.@ CrucibleCadenceFeature requires) => '())))

    (test-case "Native :std/interface static accessors work cleanly across all five Features"
      (let ((bp (make-batch-prep-lanes-iface))
            (tx (make-ensemble-peer-tx-iface))
            (rx (make-ensemble-peer-rx-iface))
            (sr (make-semantic-repair-actor-iface))
            (cc (make-crucible-cadence-iface)))
        (check (BatchPrepLanesIface? bp) => #t)
        (check (symbol? (BatchPrepLanesIface-runtime-kind bp)) => #t)
        (check (fixnum? (BatchPrepLanesIface-bitset-waves-count bp)) => #t)
        (check (fixnum? (BatchPrepLanesIface-sample-waves-count bp)) => #t)
        (check (fixnum? (BatchPrepLanesIface-span-hash-waves-count bp)) => #t)
        (check (fixnum? (BatchPrepLanesIface-c4-compile-waves-count bp)) => #t)
        (check (fixnum? (BatchPrepLanesIface-plas-waves-count bp)) => #t)
        (check (EnsemblePeerTxIface? tx) => #t)
        (check (> (EnsemblePeerTxIface-coalesce-max-frames tx) 0) => #t)
        (check (> (EnsemblePeerTxIface-coalesce-max-bytes tx) 0) => #t)
        (check (> (EnsemblePeerTxIface-scratch-cap-bytes tx) 0) => #t)
        (check (EnsemblePeerTxIface-channel? tx #f) => #f)
        (check (EnsemblePeerRxIface? rx) => #t)
        (check (EnsemblePeerRxIface-disconnect-workers rx 12 12 0) => 4)
        (check (EnsemblePeerRxIface-disconnect-workers rx 12 12 2) => 1)
        (check (> (EnsemblePeerRxIface-resolve-disconnect-workers rx) 0) => #t)
        (check (EnsemblePeerRxIface-remove-eq-item rx 'b '(a b c)) => '(a c))
        (check (SemanticRepairActorIface? sr) => #t)
        (check (CrucibleCadenceIface? cc) => #t)
        (check (CrucibleCadenceIface-classify-regime cc 1) => 'recurrent-register-stream)
        (check (CrucibleCadenceIface-classify-regime cc 16) => 'sparse-moe-verify)
        (check (CrucibleCadenceIface-classify-regime cc 64) => 'mega-moe-prefill)
        (check (pair? (CrucibleCadenceIface-federated-backends cc)) => #t)))

    (test-case "All superseded server and legacy roofline files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/compute-plane/batch-prep-core.ss"
          "server/compute-plane/batch-prep-lanes.ss"
          "server/actor-protocol/ensemble-peer-tx.ss"
          "server/actor-protocol/ensemble-peer-rx.ss"
          "server/actor-protocol/semantic-repair-actor.ss"
          "server/scheduler-plane/crucible-cadence-stage.ss"
          "server/scheduler-plane/crucible-federated-gossip.ss"
          "kernel/tile-pipeline/features/unary-quant-ast/unary-quant-roofline-ast.ss"
          "kernel/tile-schedule/features/roofline-tile-engine/interface.ss")))))
