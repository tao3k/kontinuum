;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Persistent Megakernel `TileTaskDescriptor.` Contracts, Prototypes &
;;; Gerbil-Ascent Barrier Synthesis (`kernel/tile-schedule/task-descriptor.ss`).
;;;
;;; Extracted per Vyzo `26.02` modularization rules; keeps all 9 Exo-2/Legion
;;; `defstruct`s in `kernel/tile-schedule/objects.ss` for `.o1` ABI parity.

(import :clan/poo/object
        (only-in :clan/poo/type Type. Record define-type Bool Symbol Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :gerbil-ascent/program/api)

(declare (block) (standard-bindings) (extended-bindings))

(export KernelBackendTier
        DeterminismFlag
        PositiveTileCount
        TileOpKind
        WarpRoleKind
        TileTaskContract
        TileTaskDescriptor.
        RMSNormTile.
        QKVProjectionTile.
        TreeAttentionTile.
        SSMStepTile.
        tile-task-valid?
        tile-schedule-cut-policy-valid?
        tile-schedule-dispatch-width-valid?
        tile-schedule-tile-dims-valid?
        tile-schedule-objects-sealed?
        synthesize-megakernel-schedule)

(define-type KernelBackendTier
  (Or (Exactly 'graph-capture)
      (Exactly 'persistent-megakernel)))

(define-type DeterminismFlag Bool)

(define-type (PositiveTileCount @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (>= v 1))))

(define-type TileOpKind
  (Or (Exactly 'rmsnorm)
      (Exactly 'qkv-proj)
      (Exactly 'tree-attention)
      (Exactly 'ssm-step)))

(define-type WarpRoleKind
  (Or (Exactly 'tma-producer)
      (Exactly 'mma-consumer)
      (Exactly 'reduction-epilogue)))

(define-type TileTaskContract
  (.cc (Record task-id: [Integer]
               op-kind: [TileOpKind]
               warp-role: [WarpRoleKind]
               depends-on: [Integer]
               batch-invariant?: [Bool])
       identity: 'kontinuum.kernel.tile-task))

(.def TileTaskDescriptor.
  task-id: 1
  op-kind: 'rmsnorm
  warp-role: 'tma-producer
  depends-on: 0
  batch-invariant?: #t)

(.def (RMSNormTile. @ TileTaskDescriptor.)
  task-id: 1
  op-kind: 'rmsnorm
  warp-role: 'tma-producer
  depends-on: 0
  batch-invariant?: #t)

(.def (QKVProjectionTile. @ TileTaskDescriptor.)
  task-id: 2
  op-kind: 'qkv-proj
  warp-role: 'mma-consumer
  depends-on: 1
  batch-invariant?: #t)

(.def (TreeAttentionTile. @ TileTaskDescriptor.)
  task-id: 3
  op-kind: 'tree-attention
  warp-role: 'reduction-epilogue
  depends-on: 2
  batch-invariant?: #t)

(.def (SSMStepTile. @ TileTaskDescriptor.)
  task-id: 4
  op-kind: 'ssm-step
  warp-role: 'mma-consumer
  depends-on: 1
  batch-invariant?: #t)

(def (tile-task-valid? task) => :boolean
  (:- (element? TileTaskContract task) :boolean))

(def (tile-schedule-cut-policy-valid? policy) => :boolean
  (or (eq? policy 'keep) (eq? policy 'replay)))

(def (tile-schedule-dispatch-width-valid? width) => :boolean
  (or (eq? width 'serial) (eq? width 'paired)))

(def (tile-schedule-tile-dims-valid? tile-m tile-n) => :boolean
  (and (fixnum? tile-m) (fx> tile-m 0)
       (fixnum? tile-n) (fx> tile-n 0)))

(def (synthesize-megakernel-schedule (tasks :~ (list-of? tile-task-valid?) :- :list))
  (let* ((task-rows (map (lambda (t) (list (.@ t task-id))) tasks))
         (root-rows
          (let loop ((rest tasks) (acc '()))
            (if (null? rest)
              (reverse acc)
              (let ((t (car rest)))
                (loop (cdr rest)
                      (if (= (.@ t depends-on) 0)
                        (cons (list (.@ t task-id)) acc)
                        acc))))))
         (edge-rows
          (let loop ((rest tasks) (acc '()))
            (if (null? rest)
              (reverse acc)
              (let* ((t (car rest))
                     (tid (.@ t task-id))
                     (dep (.@ t depends-on)))
                (loop (cdr rest)
                      (if (> dep 0) (cons (list dep tid) acc) acc))))))
         (prog
          (relational-program
           (relation task_node (tid) task-rows)
           (relation root_node (tid) root-rows)
           (relation dep_edge (src dst) edge-rows)
           (relation barrier (src dst))
           (relation cycle_node (tid))
           (relation wave_candidate (tid wave))
           (relation task_wave (tid max_wave))
           (rule (barrier ?a ?b) (dep_edge ?a ?b))
           (rule (barrier ?a ?c) (barrier ?a ?b) (dep_edge ?b ?c))
           (rule (cycle_node ?a) (barrier ?a ?a))
           (rule (wave_candidate ?r 0) (root_node ?r))
           (rule (wave_candidate ?dst ?w2)
             (wave_candidate ?src ?w1)
             (dep_edge ?src ?dst)
             (where (< ?w1 16))
             (compute ?w2 (+ ?w1 1)))
           (rule (task_wave ?t ?mw)
             (task_node ?t)
             (reduce ?mw (max ?w) (wave_candidate ?t ?w)))
           (limits 32 512 2048)))
         (sess (relational-open-program-session prog))
         (res (relational-program-session-run sess))
         (barriers (relational-program-query res 'barrier))
         (cycles (relational-program-query res 'cycle_node))
         (waves (relational-program-query res 'task_wave))
         (all-det? (andmap (lambda (t) (.@ t batch-invariant?)) tasks)))
    (.o backend-tier: 'persistent-megakernel
        deterministic-reduction?: all-det?
        acyclic?: (null? cycles)
        task-count: (length tasks)
        barrier-edges: barriers
        execution-waves: waves)))

(def (tile-schedule-objects-sealed?) => :boolean
  (and (tile-task-valid? RMSNormTile.)
       (tile-task-valid? QKVProjectionTile.)
       (tile-task-valid? TreeAttentionTile.)
       (tile-task-valid? SSMStepTile.)
       (tile-schedule-cut-policy-valid? 'keep)
       (tile-schedule-cut-policy-valid? 'replay)
       (not (tile-schedule-cut-policy-valid? 'bogus))
       (tile-schedule-dispatch-width-valid? 'serial)
       (tile-schedule-dispatch-width-valid? 'paired)
       (not (tile-schedule-dispatch-width-valid? 'invalid))
       (tile-schedule-tile-dims-valid? 32 64)
       (not (tile-schedule-tile-dims-valid? 0 64))))

(force-object TileTaskDescriptor.)
(force-object RMSNormTile.)
(force-object QKVProjectionTile.)
(force-object TreeAttentionTile.)
(force-object SSMStepTile.)
