;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level AOT Zero-Allocation Benchmark Suite for Long-Horizon Execution
;;; (`benchmarks/long-horizon-resumable-branch-aot-bench.ss`):
;;;
;;; Keeps all hot-path microbenchmarks and end-to-end horizon throughput suites
;;; cleanly in top-level `benchmarks/` (zero benchmark pollution in `std/`).
;;;   1. Live Long-Horizon Coordinator (`Runtime.evolution`) 100k-vs-200k AOT
;;;      differential 0.0 B/op gate + H=10,000 flat-baseline dominance telemetry.
;;;   2. Wave-10E (`+long-horizon-resumable-branch-governor`, Ceilings XXII-XXIV):
;;;      - `resume-ring-append+crash+resume` (Ceiling XXII)
;;;      - `branch-gov-fork+m8-commit+replay` (Ceiling XXIII + Defect M8)
;;;      - `world-drift-shift+m9-block+reverify` (Ceiling XXIV + Defect M9)

(import :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/runtime/evolution/long-horizon-coordinator)

(export main run-long-horizon-aot-benchmarks)

(def (measure-aot-zero-alloc-gate label fn)
  (def (sample iters)
    (##gc)
    (let* ((s0 (##process-statistics))
           (t0 (f64vector-ref s0 2))
           (g0 (f64vector-ref s0 6))
           (b0 (f64vector-ref s0 7)))
      (fn iters)
      (let* ((s1 (##process-statistics))
             (t1 (f64vector-ref s1 2))
             (g1 (f64vector-ref s1 6))
             (b1 (f64vector-ref s1 7)))
        (values (- t1 t0) (- g1 g0) (- b1 b0)))))
  (let-values (((t1 g1 b1) (sample 100000))
               ((t2 g2 b2) (sample 200000)))
    (let ((db (- b2 b1))
          (dg (- g2 g1))
          (ns (/ (* (- t2 t1) 1e9) 100000.0)))
      (displayln "[AOT-BENCH] " label
                 " | b1=" b1 " b2=" b2
                 " | delta-bytes=" db " delta-gc=" dg
                 " | ns/op=" ns)
      (unless (and (= db 0.0) (= dg 0.0))
        (error "AOT zero-alloc gate failed" label db dg)))))

(def (run-long-horizon-aot-benchmarks)
  ;; 1. Live Long-Horizon Closed-Loop Coordinator (Ceilings XIX-XXI)
  (measure-aot-zero-alloc-gate "runtime-lh-coordinator-step-loop"
    (lambda (n)
      (let ((c (make-long-horizon-coordinator 8 3 4096 48 1 1000 4096 16)))
        (lh-coord-run-workload! c n))))
  ;; 2. Wave-10E Ceiling XXII: Hierarchical A/B Crash-Resumable Ring
  (let ((rr (resume-ring-create 8 256)))
    (measure-aot-zero-alloc-gate "w10e-resume-ring-append+crash+resume"
      (lambda (n)
        (let lp ((i 0))
          (when (fx< i n)
            (resume-ring-append-commit! rr #t)
            (resume-ring-crash-mid-write! rr 13)
            (resume-ring-atomic-resume! rr)
            (lp (fx+ i 1)))))))
  ;; 3. Wave-10E Ceiling XXIII: Speculative Parallel Branching + Defect M8
  (let ((bg (branch-gov-create 8)))
    (measure-aot-zero-alloc-gate "w10e-branch-gov-fork+m8-commit+replay"
      (lambda (n)
        (let lp ((i 0))
          (when (fx< i n)
            (branch-gov-fork! bg 4)
            (let ((ep (branch-gov-committed-epoch bg)))
              (branch-gov-commit-winner! bg ep #t #x05)
              (branch-gov-commit-winner! bg ep #t #x0a))
            (lp (fx+ i 1)))))))
  ;; 4. Wave-10E Ceiling XXIV: Open-World Drift + Defect M9 Surgical Reverify
  (let ((wd (world-drift-create #xffff)))
    (measure-aot-zero-alloc-gate "w10e-world-drift-shift+m9-block+reverify"
      (lambda (n)
        (let lp ((i 0))
          (when (fx< i n)
            (let ((old-ep (world-drift-epoch wd)))
              (world-drift-external-shift! wd #x0f)
              (world-drift-attempt-commit! wd old-ep #xffff)
              (world-drift-surgical-reverify! wd #x0f #t)
              (world-drift-attempt-commit! wd (world-drift-epoch wd) #xffff))
            (lp (fx+ i 1)))))))
  (displayln "ALL_4_TOP_LEVEL_LONG_HORIZON_AOT_ZERO_ALLOC_GATES_EXACT_0B_PASSED"))

(def (main . _args)
  (run-long-horizon-aot-benchmarks))
