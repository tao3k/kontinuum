;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-lazy
;;; Feature:   On-Demand Lazy Loader for `active-graph-pipeline-profile` so
;;;            Worker boot (`MOE_WORKER_READY`, `lazy=1`) avoids eagerly
;;;            `dlopen()`-ing 154 Metal shader C-AST codegen `.o1` modules before
;;;            any GPU model session is opened. In AOT binaries (`kontinuum.ss`),
;;;            `graph-pipeline-objects` is statically linked so `(hash-key? __modules ...)`
;;;            hits in O(1) with zero `load-module` overhead.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw boxes, ZERO silent catches.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-get-or-init!))

(export active-graph-pipeline-profile)

(def +graph-pipeline-objects-mod+
  "tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects")

(def *graph-pipeline-profile-fn-box* (make-atomic-box #f))

(def (active-graph-pipeline-profile)
  (let ((fn (atomic-box-get-or-init!
              *graph-pipeline-profile-fn-box*
              (lambda ()
                (unless (hash-key? __modules +graph-pipeline-objects-mod+)
                  (load-module +graph-pipeline-objects-mod+))
                (eval 'tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects#active-graph-pipeline-profile)))))
    (fn)))
