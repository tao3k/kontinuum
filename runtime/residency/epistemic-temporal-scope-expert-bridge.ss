;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin MOP/POO Downward-Dispatch Consumer for the Canonical Inference Context
;;; System Feature `(inference-context +temporal-scope-residency)`
;;; (`runtime/residency/epistemic-temporal-scope-expert-bridge.ss`).
;;;
;;; ZERO duplicated Org/GQL/Lineage/DRed/Ascent/Dusa logic: every operation
;;; dispatches directly through `InferenceContextSystem.temporal-scope-residency`
;;; via CLOS-MOP generics (`ics-residency-*`).

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-expert-scheduler
        :tao3k/kontinuum/runtime/inference-context/features/temporal-scope-residency/residency-projector
        :tao3k/kontinuum/runtime/inference-context/features/temporal-scope-residency/objects
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/objects)

(export
  EpistemicTemporalScopeExpertBridge.
  epistemic-causal-cut-plan-focal-scope-ids
  epistemic-extract-scope-causal-edges
  epistemic-extract-temporal-scope-descriptors
  epistemic-reconcile-temporal-expert-scopes!
  epistemic-temporal-scope-begin-turn!
  epistemic-temporal-scope-commit-turn!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%default-projector)
  (.@ (.@ InferenceContextSystem. temporal-scope-residency) projector))

(def (%resolve-sched target)
  (if (temporal-scope-scheduler? target) target (temporal-scope-scheduler-for-prog target)))

(.def EpistemicTemporalScopeExpertBridge.
  feature-name:        'epistemic-temporal-scope-expert-bridge
  implementation-name: 'ics-feature-mop-dispatch-consumer
  ics-feature:         (.@ InferenceContextSystem. temporal-scope-residency)
  zero-hardcoding?:    #t)

(def (epistemic-extract-scope-causal-edges idx projector: (projector #f))
  (ics-residency-extract-causal-edges (or projector (%default-projector)) idx))

(def (epistemic-causal-cut-plan-focal-scope-ids idx cplan-opt projector: (projector #f))
  (ics-residency-derive-focal-scope-ids (or projector (%default-projector)) idx cplan-opt))

(def (epistemic-extract-temporal-scope-descriptors
       idx ctx corpus-epoch default-demand-slots
       cplan-opt:        (cplan-opt #f)
       external-defeats: (external-defeats '())
       turn-ages-ht:     (turn-ages-ht #f)
       projector:        (projector #f))
  (ics-residency-project-temporal-scopes
    (or projector (%default-projector))
    idx ctx corpus-epoch default-demand-slots
    cplan-opt external-defeats turn-ages-ht))

(def (epistemic-reconcile-temporal-expert-scopes!
       target idx ctx corpus-epoch
       cplan-opt:        (cplan-opt #f)
       external-defeats: (external-defeats '())
       turn-ages-ht:     (turn-ages-ht #f)
       prewarm-lead-vt:  (prewarm-lead-vt #f)
       projector:        (projector #f))
  (let ((sched (%resolve-sched target)))
    (and sched
         (ics-residency-reconcile!
           (or projector (%default-projector))
           sched idx ctx corpus-epoch
           cplan-opt external-defeats turn-ages-ht prewarm-lead-vt))))

(def (epistemic-temporal-scope-begin-turn!
       target idx ctx corpus-epoch
       cplan-opt:        (cplan-opt #f)
       external-defeats: (external-defeats '())
       turn-ages-ht:     (turn-ages-ht #f)
       focal-scope-id:   (focal-scope-id #f)
       prewarm-lead-vt:  (prewarm-lead-vt #f)
       projector:        (projector #f))
  (let ((sched (%resolve-sched target)))
    (and sched
         (ics-residency-begin-turn!
           (or projector (%default-projector))
           sched idx ctx corpus-epoch
           cplan-opt external-defeats turn-ages-ht focal-scope-id prewarm-lead-vt))))

(def (epistemic-temporal-scope-commit-turn! target focal-scope-ids projector: (projector #f))
  (let ((sched (%resolve-sched target)))
    (if sched
      (ics-residency-commit-turn! (or projector (%default-projector)) sched focal-scope-ids)
      0)))
