;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Server Leaf Adapter (`server/actor-protocol/features/epistemic-control/program-verifiers.ss`).
;;; Single authoritative owner: `(decode +plan-repair-verifier)`
;;; (`runtime/epistemic-collapse/features/plan-repair-verifier/verifier.ss`).
;;; Bridges the compute-plane worker executor into `CandidateParallelExecutorIface`.

(import :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/verifier
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        (only-in :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/core fanout-adaptive-worker-count))

(export (import: :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/types)
        (import: :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/verifier)
        fanout-verify-candidates-parallel!)

(defstruct server-parallel-verifier-executor () final: #t)

(defmethod {pool-workers server-parallel-verifier-executor}
  (lambda (_self)
    (actor-exec-pool-workers)))

(defmethod {adaptive-worker-count server-parallel-verifier-executor}
  (lambda (_self (n : :fixnum) (min-per-worker : :fixnum) (max-workers : :fixnum))
    (fanout-adaptive-worker-count n min-per-worker max-workers)))

(defmethod {parallel-range! server-parallel-verifier-executor}
  (lambda (_self (tag : :symbol) (n : :fixnum) work-fn
                 (min-per-worker : :fixnum) (workers : :fixnum))
    (actor-exec-parallel-range! tag n work-fn min-per-worker workers)))

(def %server-verifier-executor
  (CandidateParallelExecutorIface (make-server-parallel-verifier-executor)))

(def (fanout-verify-candidates-parallel! (vspec : verifier-spec)
                                      (texts-vec : :vector)
                                      (max-workers : :fixnum := -1))
  => :vector
  (verify-candidates-parallel! vspec texts-vec max-workers %server-verifier-executor))
