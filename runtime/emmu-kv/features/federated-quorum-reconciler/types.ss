;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +federated-quorum-reconciler)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
                 EvacuationPlanRecord?
                 SplitBrainResolutionRecord?
                 StreamReattachCheckpoint?
                 FederatedQuorumReconciler?))

(export EvacuationPlanRecordType
        SplitBrainResolutionRecordType
        StreamReattachCheckpointType
        FederatedQuorumReconcilerType
        EvacuationStatusType
        ReconcileOutcomeType
        StreamReattachStatusType
        FederatedQuorumReconcilerExportsType
        EmmuFederatedQuorumReconcilerFeatureContract)

(define-type (EvacuationPlanRecordType @ Type.)
  identity: 'emmu/evacuation-plan-record
  .element?: EvacuationPlanRecord?)

(define-type (SplitBrainResolutionRecordType @ Type.)
  identity: 'emmu/split-brain-resolution-record
  .element?: SplitBrainResolutionRecord?)

(define-type (StreamReattachCheckpointType @ Type.)
  identity: 'emmu/stream-reattach-checkpoint
  .element?: StreamReattachCheckpoint?)

(define-type (FederatedQuorumReconcilerType @ Type.)
  identity: 'emmu/federated-quorum-reconciler
  .element?: FederatedQuorumReconciler?)

(define-type (EvacuationStatusType @ Type.)
  identity: 'emmu/evacuation-status
  .element?: (lambda (x)
               (and (memq x '(planned
                              partial
                              deferred-none
                              rejected)) #t)))

(define-type (ReconcileOutcomeType @ Type.)
  identity: 'emmu/reconcile-outcome
  .element?: (lambda (x)
               (and (memq x '(select-a
                              select-b
                              converged
                              quarantine
                              rejected)) #t)))

(define-type (StreamReattachStatusType @ Type.)
  identity: 'emmu/stream-reattach-status
  .element?: (lambda (x)
               (and (memq x '(granted
                              stale-fence
                              seq-conflict
                              bad-seal
                              quarantined
                              rejected)) #t)))

(define-type FederatedQuorumReconcilerExportsType
  (.cc (Record
         feature: [(Exactly 'federated-quorum-reconciler)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/federated-quorum-reconciler/interface)]
         federated-quorum-reconciler-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-federated-quorum-reconciler?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-federated-quorum-reconciler: [(.cc Function. inputs: [String] outputs: [FederatedQuorumReconcilerType])]
         federated-reconciler-plan-evacuation!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String Integer List List] outputs: [Bool Integer EvacuationStatusType List List Integer])]
         federated-reconciler-reconcile-split-brain!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String Integer String Integer Integer String String String Integer Integer String String] outputs: [Bool Integer ReconcileOutcomeType String Integer Integer])]
         federated-reconciler-session-quarantined?: [(.cc Function. inputs: [FederatedQuorumReconcilerType String] outputs: [Bool])]
         federated-reconciler-clear-quarantine!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String] outputs: [Bool])]
         federated-reconciler-register-stream!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String Integer Integer Integer] outputs: [StreamReattachCheckpointType])]
         federated-reconciler-append-stream-chunk!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String String] outputs: [Integer])]
         federated-reconciler-compute-reattach-seal: [(.cc Function. inputs: [Integer String String Integer Integer Integer] outputs: [String])]
         federated-reconciler-verify-reattach-seal: [(.cc Function. inputs: [Integer String String Integer Integer Integer String] outputs: [Bool])]
         federated-reconciler-validate-stream-reattach!: [(.cc Function. inputs: [FederatedQuorumReconcilerType String Integer Integer Integer Integer String] outputs: [Bool Integer StreamReattachStatusType Integer Integer List])]
         federated-reconciler-telemetry: [(.cc Function. inputs: [FederatedQuorumReconcilerType] outputs: [List])])))

(define-type (EmmuFederatedQuorumReconcilerFeatureContract @ Type.)
  identity: 'emmu/federated-quorum-reconciler-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'federated-quorum-reconciler)
         (let ((exports (.ref x 'federated-quorum-reconciler)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         federated-quorum-reconciler-caps
                         emmu-has-federated-quorum-reconciler?
                         make-federated-quorum-reconciler
                         federated-reconciler-plan-evacuation!
                         federated-reconciler-reconcile-split-brain!
                         federated-reconciler-session-quarantined?
                         federated-reconciler-clear-quarantine!
                         federated-reconciler-register-stream!
                         federated-reconciler-append-stream-chunk!
                         federated-reconciler-compute-reattach-seal
                         federated-reconciler-verify-reattach-seal
                         federated-reconciler-validate-stream-reattach!
                         federated-reconciler-telemetry))
                (eq? (.ref exports 'feature) 'federated-quorum-reconciler)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/federated-quorum-reconciler/interface)
                (procedure? (.ref exports 'federated-quorum-reconciler-caps))
                (procedure? (.ref exports 'emmu-has-federated-quorum-reconciler?))
                (procedure? (.ref exports 'make-federated-quorum-reconciler))
                (procedure? (.ref exports 'federated-reconciler-plan-evacuation!))
                (procedure? (.ref exports 'federated-reconciler-reconcile-split-brain!))
                (procedure? (.ref exports 'federated-reconciler-session-quarantined?))
                (procedure? (.ref exports 'federated-reconciler-clear-quarantine!))
                (procedure? (.ref exports 'federated-reconciler-register-stream!))
                (procedure? (.ref exports 'federated-reconciler-append-stream-chunk!))
                (procedure? (.ref exports 'federated-reconciler-compute-reattach-seal))
                (procedure? (.ref exports 'federated-reconciler-verify-reattach-seal))
                (procedure? (.ref exports 'federated-reconciler-validate-stream-reattach!))
                (procedure? (.ref exports 'federated-reconciler-telemetry)))))))
