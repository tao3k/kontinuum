;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kernel Moat Phase-0.5:
;;;   - POO TileTaskDescriptor. & Structural Contract (zero Any)
;;;   - Gerbil-Ascent synthesis of:
;;;       1. Transitive SM dependency barriers (`barrier`)
;;;       2. Acyclicity verification (`cycle_node` must be empty!)
;;;       3. Topological execution wave depth (`task_wave`)
;;;       4. Batch-invariant deterministic reduction audit

(import :clan/poo/object
        (only-in :clan/poo/type Type. define-type String Bool Symbol Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :gerbil-ascent/program/api)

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
        synthesize-megakernel-schedule)

(define-type KernelBackendTier
  (Or (Exactly 'tier1-cuda-graph)
      (Exactly 'tier2-persistent-megakernel)))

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

(def TileTaskContract
  (.cc ObjectContract.
       identity: 'kontinuum.kernel.tile-task
       responsibilities:
       (.o task-id: Integer
           op-kind: TileOpKind
           warp-role: WarpRoleKind
           depends-on: Integer
           batch-invariant?: Bool)))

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

(def (tile-task-valid? task)
  => :boolean
  (:- (element? TileTaskContract task) :boolean))

;;; Use Gerbil-Ascent Datalog to synthesize transitive SM dependency barriers,
;;; detect illegal dependency cycles, and assign wave execution order.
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
    (.o backend-tier: 'tier2-persistent-megakernel
        deterministic-reduction?: all-det?
        acyclic?: (null? cycles)
        task-count: (length tasks)
        barrier-edges: barriers
        execution-waves: waves)))
