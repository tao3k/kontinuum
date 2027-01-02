;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for CSR Graph, Tarjan SCC Critical-Path & Dirty-Cone Analyzer
;;; (`std/algorithms/csr-graph.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/csr-graph)

(export csr-graph-pure-pbt-test)

(def csr-graph-pure-pbt-test
  (test-suite "Std.algorithms.csr-graph Pure CSR DAG & Speculative Tree PBT"

    (test-case "CSR DAG build filters invalid/self/dup edges, verifies acyclicity, topo, dirty-cone & critical path"
      ;; Diamond DAG (`consumer -> producer`): 3 -> 1, 3 -> 2, 1 -> 0, 2 -> 0,
      ;; plus OOB, self-loop & duplicate edges filtered out
      (let ((g (csr-build-dag 4 '((3 . 1) (3 . 1) (3 . 2) (1 . 0) (2 . 0)
                                  (0 . 0) (-1 . 2) (2 . 9) (4 . 1)))))
        (check (csr-dag-acyclic? g) => #t)
        (let ((topo (csr-dag-topo-order g)))
          (check (list? topo) => #t)
          (check (length topo) => 4))
        (let ((cone1 (csr-dag-dirty-cone g '(1)))
              (cone0 (csr-dag-dirty-cone g '(0))))
          (check (and (memv 1 cone1) (memv 3 cone1) (not (memv 2 cone1))) => #t)
          (check (length cone0) => 4))
        ;; Critical path weights: node 0=2, node 1=5, node 2=1, node 3=4 -> max path 0->1->3 = 11.0
        (let-values (((acyc? cp-max cp-vec) (csr-dag-critical-path g #(2.0 5.0 1.0 4.0))))
          (check acyc? => #t)
          (check (= cp-max 11.0) => #t)
          (check (vector-length cp-vec) => 4))))

    (test-case "Cyclic CSR graph fails closed across acyclicity, topo-order, and critical-path"
      (let ((cyc (csr-build-dag 3 '((0 . 1) (1 . 2) (2 . 0)))))
        (check (csr-dag-acyclic? cyc) => #f)
        (check (csr-dag-topo-order cyc) => #f)
        (let-values (((acyc? cp-max cp-vec) (csr-dag-critical-path cyc #(1.0 2.0 3.0))))
          (check acyc? => #f)
          (check (= cp-max +inf.0) => #t)
          (check cp-vec => #f))))

    (test-case "Speculative tree parent-array certification and POO engine surface"
      (check (csr-tree-parent-array-valid? #(-1 0 0 1 2)) => #t)
      (check (csr-tree-parent-array-valid? #(-1)) => #t)
      (check (csr-tree-parent-array-valid? #()) => #f)
      (check (csr-tree-parent-array-valid? #(0 0)) => #f)
      (check (csr-tree-parent-array-valid? #(-1 2 0)) => #f)
      (check (csr-tree-parent-array-valid? #(-1 1 0)) => #f)
      (check (csr-tree-parent-array-valid? #(-1 -2 0)) => #f)
      (check (.@ CsrGraphAnalyzerBase. zero-ulp-exact?) => #t)
      (check ((.@ CsrGraphAnalyzerBase. tree-valid?) #(-1 0 1)) => #t))))
