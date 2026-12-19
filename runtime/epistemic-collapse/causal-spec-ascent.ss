;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `:gerbil-ascent` Semi-Naive Datalog Speculative Tree Certifier
;;; (`runtime/epistemic-collapse/causal-spec-ascent.ss`).
;;;
;;; Registers `ascent-run-spec-tree-datalog` into `runtime/wavefront/causal-spec.ss`
;;; via idiomatic Gerbil module initialization (`register-spec-tree-ascent-runner!`),
;;; with zero `eval` or `load-module` upward coupling from `wavefront`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/runtime/wavefront/causal-spec
                 register-spec-tree-ascent-runner!)
        :gerbil-ascent/program/api)

(export ascent-run-spec-tree-datalog)

(def (%make-spec-tree-ascent-program)
  (relational-program
   (relation node_id (n) '())
   (relation parent_edge (child par) '())
   (relation retracted_seed (n) '())

   (relation ancestor (child anc))
   (relation cycle_node (n))
   (relation retracted_cone (n))
   (relation live_node (n))

   (rule (ancestor ?c ?p)
     (parent_edge ?c ?p))
   (rule (ancestor ?c ?a)
     (parent_edge ?c ?m)
     (ancestor ?m ?a))

   (rule (cycle_node ?n)
     (ancestor ?n ?n))

   (rule (retracted_cone ?x)
     (node_id ?x)
     (retracted_seed ?x))
   (rule (retracted_cone ?c)
     (parent_edge ?c ?p)
     (retracted_cone ?p))

   (rule (live_node ?n)
     (node_id ?n)
     (not (retracted_cone ?n)))

   (limits 256 4096 16384)))

(def %spec-tree-ascent-prog-mu (make-completion-fifo-gate 'kont-spec-tree-ascent-prog))
(def %spec-tree-ascent-prog-box (make-atomic-box #f))

(def (%get-spec-tree-ascent-prog)
  (or (atomic-box-ref %spec-tree-ascent-prog-box (memory-order acquire))
      (with-completion-fifo-gate %spec-tree-ascent-prog-mu
        (or (atomic-box-ref %spec-tree-ascent-prog-box (memory-order acquire))
            (let ((p (%make-spec-tree-ascent-program)))
              (atomic-box-set! %spec-tree-ascent-prog-box p (memory-order release))
              p)))))

(def (ascent-run-spec-tree-datalog node-rows edge-rows ret-rows)
  (let* ((prog (%get-spec-tree-ascent-prog))
         (sess (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((node_id        . ,node-rows)
        (parent_edge    . ,edge-rows)
        (retracted_seed . ,ret-rows)))
    (let ((res (relational-program-session-run sess)))
      (values
        (map car (relational-program-query res 'cycle_node))
        (map car (relational-program-query res 'retracted_cone))
        (relational-program-query res 'live_node)
        (relational-program-query res 'ancestor)))))

(register-spec-tree-ascent-runner! ascent-run-spec-tree-datalog)
