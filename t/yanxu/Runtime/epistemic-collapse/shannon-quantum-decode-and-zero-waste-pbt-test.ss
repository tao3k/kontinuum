;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Property-Based Tests for `ShannonQuantumDecodeAndZeroWasteLaw` (`SQ-1..SQ-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter)

(export shannon-quantum-decode-and-zero-waste-pbt-test)

(def shannon-quantum-decode-and-zero-waste-pbt-test
  (test-suite "ShannonQuantumDecodeAndZeroWasteLaw (SQ-1..SQ-4)"

    (test-case "SQ-1: DFlash-owned MoE v_n=1 routes to pure-B=1 without Jacobi padding"
      ;; Refutes Jacobi effN=3 padding on DFlash-owned MoE waves when budget > 0 and slot = #f
      (check (dflash-moe-pure-b1-admissible? 1 #f 2 #f #f #t #t #f) => #t)
      (check (dflash-moe-pure-b1-admissible? 1 #f 4 #f #f #t #t #f) => #t)
      ;; Never forces speculative (v_n >= 2) or escape waves onto pure-b1
      (check (dflash-moe-pure-b1-admissible? 2 #f 2 #f #f #t #t #f) => #f)
      (check (dflash-moe-pure-b1-admissible? 8 #f 0 #f #f #t #t #f) => #f)
      (check (dflash-moe-pure-b1-admissible? 1 #t 0 #f #f #t #t #f) => #f)
      ;; Non-DFlash non-slot MoE with budget > 0 preserves existing Jacobi eligibility
      (check (dflash-moe-pure-b1-admissible? 1 #f 2 #f #f #t #f #f) => #f))

    (test-case "SQ-2a: Conditional-entropy adaptive fork budget is antitone in p0[1]"
      (check (dflash-adaptive-max-forks 950 #t) => 1)
      (check (dflash-adaptive-max-forks 920 #t) => 1)
      (check (dflash-adaptive-max-forks 750 #t) => 2)
      (check (dflash-adaptive-max-forks 700 #t) => 2)
      (check (dflash-adaptive-max-forks 699 #t) => 3)
      (check (dflash-adaptive-max-forks 200 #t) => 3)
      (check (dflash-adaptive-max-forks 200 #f) => 0)
      (check (fl= (dflash-adaptive-fork-prob-floor 950 #t) 0.16) => #t)
      (check (fl= (dflash-adaptive-fork-prob-floor 750 #t) 0.12) => #t)
      (check (fl= (dflash-adaptive-fork-prob-floor 400 #t) 0.10) => #t))

    (test-case "SQ-2b/2c: Hardware-quantum dark-slot filling refutes B=4 starvation and guards Over-RAM"
      ;; Flat BM=8 quantum (tau(8)/tau(4) = 2150/2090 = 1.028 <= 1.08) promotes 4 -> 8
      (check (dflash-quantum-fill-width 4 16 2090 2150 3000 3600 250 10800) => 8)
      (check (dflash-quantum-fill-width 3 8  2090 2150 2500 3300 250 10800) => 8)
      ;; Flat BM=16 quantum promotes 12 -> 16
      (check (dflash-quantum-fill-width 12 16 2970 3070 6200 7400 250 10800) => 16)
      ;; Non-flat Over-RAM (tau(8)/tau(4) = 3100/2050 = 1.51 > 1.08) refuses promotion
      (check (dflash-quantum-fill-width 4 16 2050 3100 3000 3600 250 10800) => 4)
      ;; Double-monotone flat-quantum priors
      (for-each
        (lambda (lane)
          (let ((t2  (dflash-init-tau-for-regime #t #t lane 2))
                (t4  (dflash-init-tau-for-regime #t #t lane 4))
                (t8  (dflash-init-tau-for-regime #t #t lane 8))
                (t16 (dflash-init-tau-for-regime #t #t lane 16)))
            (check (fl<= t2 t4) => #t)
            (check (fl<= t4 t8) => #t)
            (check (fl<= t8 t16) => #t)))
        '(0 1 2))
      (check (fl<= (dflash-init-tau-for-regime #t #t 0 8) 1.70) => #t)
      ;; End-to-end tree builder under lock-in (p0[1]=0.94) bounds forks <= 1 while filling B>=8
      (let* ((bd 16)
             (ht (make-u32vector (* bd 2) 0))
             (hm (make-f32vector (* bd 4) 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1)))
        (do ((r 1 (+ r 1))) ((>= r bd))
          (u32vector-set! ht (* r 2) (+ 100 r))
          (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hm (* r 4) (if (= r 1) 0.94 0.80))
          (f32vector-set! hm (+ (* r 4) 1) 0.14))
        (let-values (((vn br el)
                      (dflash-build-entropy-tree!
                        42 ht hm bd ot op 16 5.0 21.6
                        (lambda (B) (dflash-init-tau-for-regime #t #t 0 B))
                        #t #f 0.02 0.60 1.0 98304 #f #t)))
          (check (>= vn 8) => #t)
          (check (<= br 1) => #t))))

    (test-case "SQ-3: Wide-vocab LM-Head reduction penalty favors BN=64 without perturbing narrow linear"
      (check (tile-solver-lmhead-tg-overhead-penalty 'lm-head 262144 32 20) => 1.15)
      (check (tile-solver-lmhead-tg-overhead-penalty 'lm-head 262144 64 20) => 1.0)
      (check (tile-solver-lmhead-tg-overhead-penalty 'linear  2816   32 20) => 1.0)
      (let* ((prof (.@ (active-machine-profile) hardware))
             (lm3  (solve-tile-dispatch-plan prof 'lm-head 'q6_k 3 262144 2816 #t #t))
             (lm4  (solve-tile-dispatch-plan prof 'lm-head 'q6_k 4 262144 2816 #t #t))
             (lm8  (solve-tile-dispatch-plan prof 'lm-head 'q6_k 8 262144 2816 #t #t)))
        (check (tile-dispatch-plan-pso-name lm3) => "mg_lmhead_pk_v8_f16_q6_k")
        (check (tile-dispatch-plan-pso-name lm4) => "mg_lmhead_pk_v8_f16_q6_k")
        (check (tile-dispatch-plan-pso-name lm8) => "mg_lmhead_pk_v8_f16_q6_k")))

    (test-case "SQ-4: Isolated B=1 FIFO pre-drain guard"
      (check (dflash-b1-pre-drain-required? #t #t #f) => #t)
      (check (dflash-b1-pre-drain-required? #t #f #t) => #t)
      (check (dflash-b1-pre-drain-required? #t #f #f) => #f)
      (check (dflash-b1-pre-drain-required? #f #t #t) => #f))))
