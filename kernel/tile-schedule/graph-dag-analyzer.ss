;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard-Library CSR Tarjan SCC Dependency, Critical-Path & Dirty-Cone Analyzer
;;; (`kernel/tile-schedule/graph-dag-analyzer.ss`).
;;;
;;; Formal Feature Name:        `csr-dag-analyzer`
;;; Formal Implementation Name: `csr-tarjan-scc-critical-path-and-dirty-cone`
;;;
;;; Built directly on Gerbil Actor-Fanout stdlib `:std/algorithm/graph` (`CompactGraph`)
;;; and `:std/algorithm/scc` (Tarjan SCC, topological ordering, critical-path weights),
;;; composed with `UnifiedTileEngine.`.

(import (only-in :clan/poo/object .def .@ .call)
        :std/algorithm/graph
        :std/algorithm/scc
        :tao3k/kontinuum/std/algorithms/csr-graph
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        "./tile-dispatch-solver.ss")

(export
  (struct-out op-dag-node)
  (struct-out critical-path-report)
  CsrSccGraphAnalyzer.
  build-op-dependency-graph
  analyze-profile-critical-path
  compute-dirty-op-cone
  certify-spec-tree-csr)

;; Lightweight model-blind op descriptor using canonical symbolic `op-kind` & `weight-dtype`.
(defstruct op-dag-node
  ((idx          : :fixnum)
   (op-kind      : :symbol)
   (weight-dtype : :symbol)
   (n-dim        : :fixnum)
   (k-dim        : :fixnum)
   (in-bufs      : :list)
   (out-bufs     : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#op-dag-node)

(defstruct critical-path-report
  ((feature-name        : :symbol)
   (implementation-name : :symbol)
   (acyclic?            : :boolean)
   (op-count            : :fixnum)
   (total-critical-us   : :flonum)
   (node-weights-us     : :vector)
   (topo-order          : :list)
   (bottleneck-idx      : :fixnum)
   (bottleneck-us       : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#critical-path-report)

(def (%seq->list x)
  (cond
    ((list? x) x)
    ((u32vector? x) (u32vector->list x))
    ((vector? x) (vector->list x))
    (else '())))

(def (%seq-len x)
  (cond
    ((list? x) (length x))
    ((u32vector? x) (u32vector-length x))
    ((vector? x) (vector-length x))
    (else 0)))

;; Build an O(V+E) CSR `CompactGraph` of `consumer -> producer` dependency edges across `nodes`
;; (matching `:std/algorithm/graph` + `:std/algorithm/scc` convention so topo-order is
;; producer-first and `compact-graph-dirty-cone` returns the exact downstream recomputation cone).
(def (build-op-dependency-graph (nodes : :vector))
  (let* ((n (vector-length nodes))
         (last-writer (make-hash-table))
         (adj (make-vector n '()))
         (ids (let lp ((i 0) (acc '()))
                (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (let ((nd (vector-ref nodes i)))
        (for-each
          (lambda (b)
            (let ((w (hash-get last-writer b)))
              (when (and w (not (fx= w i)))
                (let ((cur (vector-ref adj i)))
                  (unless (memv w cur)
                    (vector-set! adj i (cons w cur)))))))
          (op-dag-node-in-bufs nd))
        (for-each
          (lambda (b) (hash-put! last-writer b i))
          (op-dag-node-out-bufs nd))))
    (make-compact-graph ids (lambda (u) (reverse (vector-ref adj u))))))

;; Estimate each op's execution cost (us) under any `AcceleratorProfileContract`,
;; then compute exact DAG critical-path weights using `:std/algorithm/scc`.
(def (analyze-profile-critical-path (nodes : :vector) profile (B : :fixnum) (sxhalf? #t))
  => critical-path-report
  (let* ((n    (vector-length nodes))
         (g    (build-op-dependency-graph nodes))
         (acyc (compact-graph-acyclic-fast? g))
         (part (compact-graph-scc g))
         (wvec (make-vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (let* ((nd  (vector-ref nodes i))
             (sol (solve-tile-dispatch-plan
                    profile (op-dag-node-op-kind nd) (op-dag-node-weight-dtype nd)
                    B (op-dag-node-n-dim nd) (op-dag-node-k-dim nd) sxhalf? #t))
              ;; Non-GEMM elementwise/norm ops priced by memory transfer rate (~2*B*N*4B / rate)
              (us  (if sol
                     (tile-dispatch-plan-estimated-us sol)
                     (/ (* 8.0 (exact->inexact (max 1 B)) (exact->inexact (max 1 (op-dag-node-n-dim nd))) 1e-3)
                        (exact->inexact (max 1 (.@ profile bandwidth-gbps)))))))
        (vector-set! wvec i us)))
    (let* ((cp-vec (scc-critical-path-weights part wvec))
           (topo   (scc-partition-topo-order part))
           (tot-us (let lp ((i 0) (mx 0.0))
                     (if (fx>= i (vector-length cp-vec)) mx
                       (lp (fx+ i 1) (max mx (exact->inexact (vector-ref cp-vec i)))))))
           (bn-pair (if (fx= n 0)
                      (cons 0 0.0)
                      (let lp ((i 0) (bi 0) (bu -1.0))
                        (if (fx>= i n) (cons bi bu)
                          (let ((u (vector-ref wvec i)))
                            (if (> u bu) (lp (fx+ i 1) i u) (lp (fx+ i 1) bi bu))))))))
      (make-critical-path-report
        'csr-dag-analyzer
        'csr-tarjan-scc-critical-path-and-dirty-cone
        (and acyc (scc-partition-acyclic? part))
        n tot-us wvec
        (%seq->list topo)
        (car bn-pair) (cdr bn-pair)))))

;; Minimal transitive downstream dirty recomputation cone from invalidated op indices.
(def (compute-dirty-op-cone (nodes : :vector) (dirty-op-indices : :list))
  (let ((g (build-op-dependency-graph nodes)))
    (%seq->list (compact-graph-dirty-cone g dirty-op-indices))))

;; O(N) CSR certification for speculative parent trees (`pars-s32`, `n-nodes`):
;; proves DAG acyclicity AND that every node `0..n-1` is reachable from root `0`.
(def (certify-spec-tree-csr pars-s32 (n-nodes : :fixnum)) => :boolean
  (if (or (fx<= n-nodes 0)
          (not (s32vector? pars-s32))
          (fx> n-nodes (s32vector-length pars-s32))
          (not (fx= (s32vector-ref pars-s32 0) -1)))
    #f
    (let* ((children (make-vector n-nodes '()))
           (ids (let lp ((i 0) (acc '()))
                  (if (fx>= i n-nodes) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
           (valid? #t))
      (do ((i 1 (fx+ i 1))) ((fx= i n-nodes))
        (let ((p (s32vector-ref pars-s32 i)))
          (if (or (fx< p 0) (fx>= p n-nodes) (fx= p i))
            (set! valid? #f)
            (vector-set! children p (cons i (vector-ref children p))))))
      (if (not valid?)
        #f
        (let* ((g (make-compact-graph ids (lambda (u) (vector-ref children u))))
               (acyc (compact-graph-acyclic-fast? g))
               (reach (compact-graph-reachable g '(0))))
          (and acyc (fx= (%seq-len reach) n-nodes)))))))

(.def (CsrSccGraphAnalyzer. self [CsrGraphAnalyzerBase.])
  feature-name:        'csr-dag-analyzer
  implementation-name: 'csr-tarjan-scc-critical-path-and-dirty-cone
  zero-ulp-exact?:     #t
  .build-dag:          build-op-dependency-graph
  .critical-path:      analyze-profile-critical-path
  .dirty-cone:         compute-dirty-op-cone
  .certify-spec-tree:  certify-spec-tree-csr)
