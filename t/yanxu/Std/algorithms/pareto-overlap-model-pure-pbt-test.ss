;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Latency-Hiding Overlap & Little's Law SRAM Occupancy
;;; Pareto Model (`std/algorithms/pareto-overlap-model.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model)

(export pareto-overlap-model-pure-pbt-test)

(def pareto-overlap-model-pure-pbt-test
  (test-suite "Std.Algorithms: Pure Pareto Overlap & VSync Microquantum Model PBT"

    (test-case "Overlap latency step: full overlap, serial, partial, and clamping floors"
      ;; bytes=400000 at 400 GB/s -> t_mem = 1.0 us; flops=400e6 at 10 TFLOPS -> t_comp = 40.0 us
      ;; Full overlap (1.0): max(1, 40) + 0 + 5 = 45.0 us
      ;; Serial (0.0): max(1, 40) + 1.0 * min(1, 40) + 5 = 46.0 us
      (let ((t-ov  (pareto-overlap-step-us 400000 400000000 400.0 10.0 1.0 5.0))
            (t-ser (pareto-overlap-step-us 400000 400000000 400.0 10.0 0.0 5.0))
            (t-hi  (pareto-overlap-step-us 400000 400000000 400.0 10.0 1.5 5.0))
            (t-lo  (pareto-overlap-step-us 400000 400000000 400.0 10.0 -0.5 5.0))
            (t-fl  (pareto-overlap-step-us 1000 50000 0.0 0.0 0.5 0.0)))
        (check (fl< (flabs (fl- t-ov 45.0)) 1.0e-6) => #t)
        (check (fl< (flabs (fl- t-ser 46.0)) 1.0e-6) => #t)
        ;; overlap clamped to [0, 1]
        (check (fl< (flabs (fl- t-hi t-ov)) 1.0e-6) => #t)
        (check (fl< (flabs (fl- t-lo t-ser)) 1.0e-6) => #t)
        ;; zero gbps/tflops safely floored to 1.0 GB/s and 0.05 TFLOPS -> t_mem=1.0, t_comp=1.0 -> 1.5
        (check (fl< (flabs (fl- t-fl 1.5)) 1.0e-6) => #t)))

    (test-case "Little's Law SRAM occupancy, effective bandwidth scale, and Pareto min-cost selector"
      (check (little-law-sram-occupancy 32768 0 8) => 8)
      (check (little-law-sram-occupancy 32768 -16 8) => 8)
      (check (little-law-sram-occupancy 32768 8192 8) => 4)
      (check (little-law-sram-occupancy 32768 1024 8) => 8)
      (check (little-law-sram-occupancy 0 1 8) => 1)
      (check (fl= (occupancy-effective-bw-scale 4 4) 1.0) => #t)
      (check (fl= (occupancy-effective-bw-scale 6 4) 1.0) => #t)
      (check (fl< (flabs (fl- (occupancy-effective-bw-scale 2 4) 0.5)) 1.0e-6) => #t)
      (check (fl< (flabs (fl- (occupancy-effective-bw-scale 0 4) 0.25)) 1.0e-6) => #t)
      (check (fl= (occupancy-effective-bw-scale 1 0) 1.0) => #t)
      (let-values (((b0 c0) (select-pareto-min-cost '() (lambda (x) x)))
                   ((b1 c1) (select-pareto-min-cost '(a b c d)
                              (lambda (x)
                                (cond ((eq? x 'a) #f)
                                      ((eq? x 'b) 12.5)
                                      ((eq? x 'c) 4.25)
                                      (else 9.0))))))
        (check b0 => #f)
        (check (fl= c0 +inf.0) => #t)
        (check b1 => 'c)
        (check (fl= c1 4.25) => #t)))

    (test-case "Two-sided VSync micro-quantum clamp [800, 1500] us, admissibility, tree-width clamp & L3 bypass"
      (check (clamp-vsync-slice-us 400) => 800)
      (check (clamp-vsync-slice-us 800) => 800)
      (check (clamp-vsync-slice-us 1100) => 1100)
      (check (clamp-vsync-slice-us 1500) => 1500)
      (check (clamp-vsync-slice-us 2400) => 1500)
      ;; Admissibility boundaries
      (check (vsync-microquantum-admissible? 800 1) => #t)
      (check (vsync-microquantum-admissible? 1500 2) => #t)
      (check (vsync-microquantum-admissible? 799 1) => #f)
      (check (vsync-microquantum-admissible? 1501 1) => #f)
      (check (vsync-microquantum-admissible? 1000 0) => #f)
      (check (vsync-microquantum-admissible? 1000 3) => #f)
      ;; Overhead > 10% (100 * 90 = 9000 > 10 * 800 = 8000) rejected
      (check (vsync-microquantum-admissible? 800 1 90 10 8333 5333) => #f)
      ;; Frame margin exceeded (2 * 1500 + 6000 = 9000 > 8333) rejected
      (check (vsync-microquantum-admissible? 1500 2 80 10 8333 6000) => #f)
      ;; Tree-width clamp: [1, 16] intersected with floor(1500 / per-branch-us)
      (check (vsync-tree-width-clamp 0 100) => 1)
      (check (vsync-tree-width-clamp 32 0) => 16)
      (check (vsync-tree-width-clamp 32 -5) => 16)
      (check (vsync-tree-width-clamp 32 250) => 6)
      (check (vsync-tree-width-clamp 4 250) => 4)
      (check (vsync-tree-width-clamp 8 5000) => 1)
      ;; L3 streaming No-Allocate bypass
      (check (l3-dispatch-no-allocate? 0) => #f)
      (check (l3-dispatch-no-allocate? -64) => #f)
      (check (l3-dispatch-no-allocate? 4096) => #t)
      ;; POO object surface
      (check (.@ ParetoOverlapOptimizer. zero-ulp-exact?) => #t)
      (check ((.@ ParetoOverlapOptimizer. clamp-vsync-slice) 2400) => 1500))))
