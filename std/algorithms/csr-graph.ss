;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic CSR Graph, Tarjan SCC Critical-Path & Dirty-Cone Analyzer
;;; (`std/algorithms/csr-graph.ss`).
;;;
;;; Formal Feature Name:        'csr-graph-analyzer
;;; Formal Implementation Name: 'csr-tarjan-scc-critical-path-and-dirty-cone
;;;
;;; Built directly on Gerbil Actor-Fanout stdlib `:std/algorithm/graph` and
;;; `:std/algorithm/scc` and inherited via POO by `kernel/tile-schedule/`.

(import :std/algorithm/graph
        :std/algorithm/scc
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  csr-build-dag
  csr-dag-acyclic?
  csr-dag-topo-order
  csr-dag-dirty-cone
  csr-dag-critical-path
  csr-tree-parent-array-valid?
  CsrGraphAnalyzerBase.)

;; Build CSR compact graph from `n-nodes` and `(from . to)` edge pairs.
(def (csr-build-dag n-nodes edge-pairs)
  (let ((adj (make-vector n-nodes '()))
        (ids (let lp ((i (- n-nodes 1)) (acc '()))
               (if (< i 0) acc (lp (- i 1) (cons i acc))))))
    (for-each
      (lambda (e)
        (let ((u (car e)) (v (cdr e)))
          (when (and (>= u 0) (< u n-nodes) (>= v 0) (< v n-nodes) (not (= u v)))
            (let ((cur (vector-ref adj u)))
              (unless (memv v cur)
                (vector-set! adj u (cons v cur)))))))
      edge-pairs)
    (make-compact-graph ids (lambda (u) (reverse (vector-ref adj u))))))

(def (csr-dag-acyclic? g)
  (compact-graph-acyclic-fast? g))

(def (u32vector->list-fast u)
  (let ((n (u32vector-length u)))
    (let lp ((i (- n 1)) (acc '()))
      (if (< i 0) acc (lp (- i 1) (cons (u32vector-ref u i) acc))))))

;; Returns producer-first topological order list when edges point
;; `consumer -> producer`, or `#f` if the graph contains a cycle.
(def (csr-dag-topo-order g)
  (let ((part (compact-graph-scc g)))
    (and (scc-partition-acyclic? part)
         (u32vector->list-fast (scc-partition-topo-order part)))))

;; Returns sorted minimal downstream dirty recomputation cone from `root-nodes`.
(def (csr-dag-dirty-cone g root-nodes)
  (let ((cone (compact-graph-dirty-cone g root-nodes)))
    (cond ((u32vector? cone) (u32vector->list-fast cone))
          ((list? cone) cone)
          (else '()))))

;; Returns `(values acyclic? critical-path-weight node-finish-weights-vec)`.
(def (csr-dag-critical-path g weight-vec)
  (let ((part (compact-graph-scc g)))
    (if (not (scc-partition-acyclic? part))
      (values #f +inf.0 #f)
      (let* ((cp (scc-critical-path-weights part weight-vec))
             (n  (vector-length cp))
             (mx (let lp ((i 0) (best 0.0))
                   (if (>= i n) best
                     (lp (+ i 1) (max best (exact->inexact (vector-ref cp i))))))))
        (values #t mx cp)))))

;; O(N) certification that a speculative tree parent vector forms a valid
;; rooted DAG (`parent[0] = -1`, `0 <= parent[i] < i` for all `i > 0`, acyclic).
(def (csr-tree-parent-array-valid? parent-vec)
  (let ((n (vector-length parent-vec)))
    (and (> n 0)
         (= (vector-ref parent-vec 0) -1)
         (let lp ((i 1) (edges '()))
           (if (>= i n)
             (compact-graph-acyclic-fast? (csr-build-dag n edges))
             (let ((p (vector-ref parent-vec i)))
               (and (exact-integer? p) (>= p 0) (< p i)
                    (lp (+ i 1) (cons (cons i p) edges)))))))))

(.def (CsrGraphAnalyzerBase. self [AlgorithmEngineBase.])
  feature-name: 'csr-graph-analyzer
  implementation-name: 'csr-tarjan-scc-critical-path-and-dirty-cone
  zero-ulp-exact?: #t
  build-dag: (lambda (n-nodes edges) (csr-build-dag n-nodes edges))
  acyclic?: (lambda (g) (csr-dag-acyclic? g))
  topo-order: (lambda (g) (csr-dag-topo-order g))
  dirty-cone: (lambda (g roots) (csr-dag-dirty-cone g roots))
  critical-path: (lambda (g weights) (csr-dag-critical-path g weights))
  tree-valid?: (lambda (pvec) (csr-tree-parent-array-valid? pvec)))
