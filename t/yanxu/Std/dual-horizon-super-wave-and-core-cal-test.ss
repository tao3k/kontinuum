;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test for Dual-Horizon Super-Wave Speculation, Core-Calibrated
;;; M=8 Hardware-Quantum Dark-Slot Fill, Deep-Verbatim Preemption, and Wide-Batch
;;; Pareto MoE Union Budgeting (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (only-in :tao3k/kontinuum/std/decoding/interface Decoding)
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/governance dfg.)
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder dft.))

(export dual-horizon-super-wave-and-core-cal-test)

(def dual-horizon-super-wave-and-core-cal-test
  (test-suite "Dual-Horizon Super-Wave and Core-Calibrated Quantum Laws"

    (test-case "Section 1: core-calibrated M=8 fill expands flat quantum and preserves bounds"
      ;; Flat M=8 quantum (<= 112% ratio) fills core-n in [3..7] -> min(added, 8)
      (check (dec.core-calibrated-m8-fill-width 4 8 2008 2008) => 8)
      (check (dec.core-calibrated-m8-fill-width 3 8 2008 2120) => 8)
      (check (dec.core-calibrated-m8-fill-width 4 8 1840 2000) => 8)
      (check (dec.core-calibrated-m8-fill-width 4 8 1880 2080) => 8)
      (check (dec.core-calibrated-m8-fill-width 5 7 2008 2008) => 7)
      ;; Non-flat (> 12% latency rise, e.g. full-vocab lane 2) or core-n < 3 does not expand
      (check (dec.core-calibrated-m8-fill-width 4 8 2000 2260) => 4)
      (check (dec.core-calibrated-m8-fill-width 4 8 2050 2380) => 4)
      (check (dec.core-calibrated-m8-fill-width 2 8 1320 1320) => 2)
      ;; Never crosses M=8 cliff when added > 8
      (check (dec.core-calibrated-m8-fill-width 6 16 2008 2008) => 8)
      ;; Unbiased core observation cap never exceeds core spine capacity
      (check (dec.core-calibrated-obs-count 8 4) => 4)
      (check (dec.core-calibrated-obs-count 3 4) => 3)
      (check (dec.core-calibrated-obs-count 1 4) => 1))

    (test-case "Section 1b: tree-builder records core horizon in scratch while filling M=8 quantum"
      (let* ((sc   (dft.create-tree-scratch 16 16))
             (ht   (make-u32vector 32 0))
             (hm   (make-f32vector 64 0.0))
             (ot   (make-s32vector 16 0))
             (op   (make-s32vector 16 -1))
             (tau  (lambda (B) (cond ((<= B 1) 1.0) ((<= B 2) 1.32) ((<= B 8) 2.01) (else 3.14)))))
        ;; Slot 1..3 high prob (admits core-n=4), slots 4..7 moderate/low prob
        (do ((r 1 (+ r 1))) ((>= r 8))
          (u32vector-set! ht (* r 2) (+ 100 r))
          (u32vector-set! ht (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hm (* r 4) (cond ((<= r 3) 0.90) (else 0.35)))
          (f32vector-set! hm (+ (* r 4) 1) 0.05))
        (let-values (((vn _br _el)
                      (dft.build-entropy-tree!
                        99 ht hm 8 ot op 8 0.0 22.0 tau #t #f 0.02 0.60 1.0 65536 #f #t sc 0.72 65536 #t)))
          (check vn => 8)
          (check (<= (dft.tree-scratch-last-core-n sc) vn) => #t)
          (check (>= (dft.tree-scratch-last-core-n sc) 3) => #t))))

    (test-case "Section 2: sustained-saturation B=16 escalation, B=8 demotion, and verify-cap unlock"
      ;; Rejects transient saturation (sat-streak < 3)
      (check (dfg.super-wave-block-size 16 8 8 4 1 16) => 8)
      (check (dfg.super-wave-block-size 16 8 8 4 2 16) => 8)
      ;; Escalates on sustained sat-streak >= 3 once obs-waves >= 2 and top == 16
      (check (dfg.super-wave-block-size 16 8 8 3 3 16) => 16)
      ;; Respects warmup obs-waves < 2
      (check (dfg.super-wave-block-size 16 8 8 1 3 16) => 8)
      ;; Instant fail-closed demotion on first wave whose realized demand fits B=8 (need-k <= 8)
      (check (dfg.super-wave-block-size 16 16 6 5 0 16) => 8)
      (check (dfg.super-wave-block-size 16 16 8 5 0 16) => 8)
      ;; Sustains B=16 when realized demand exceeds B=8 (need-k >= 9)
      (check (dfg.super-wave-block-size 16 16 9 5 0 16) => 16)
      ;; Respects dead-token-horizon-cap when max-verify-cap == 8
      (check (dfg.super-wave-block-size 16 8 8 5 3 8) => 8)
      ;; super-wave-verify-cap unlocks 16 when active-blk >= 16 and raw-cap >= 16
      (check (dec.super-wave-verify-cap 16 16 8) => 16)
      (check (dec.super-wave-verify-cap 8 16 8) => 8)
      (check (dec.super-wave-verify-cap 16 12 8) => 8))

    (test-case "Section 3: deep-context verbatim B=16 super-wave preemption"
      (check (dec.deep-verbatim-superwave-admissible? 16 6 16 #t) => #t)
      (check (dec.deep-verbatim-superwave-admissible? 12 8 16 #t) => #t)
      ;; Rejects short context matches or short drafts
      (check (dec.deep-verbatim-superwave-admissible? 16 5 16 #t) => #f)
      (check (dec.deep-verbatim-superwave-admissible? 10 8 16 #t) => #f)
      (check (dec.deep-verbatim-superwave-admissible? 16 8 16 #f) => #f)
      ;; Elevates match-rate prior to 8500 bps so cliff-cap admits B=16
      (let ((rbps (dec.deep-verbatim-effective-r-bps 16 6 16 4500 #t)))
        (check rbps => 8500)
        (check (dec.aux-verify-width-cliff-cap 16 16 rbps 2010 3140) => 16))
      (check (dec.deep-verbatim-effective-r-bps 16 4 16 4500 #t) => 4500))

    (test-case "Section 4: B=9..16 BoundedKl Pareto MoE union cap preserves ZeroUlpExact"
      ;; ZeroUlpExact strictly unbounded (0)
      (check (dec.mi-preserving-union-cap-pct 16 2 #t 500 200) => 0)
      (check (dec.mi-preserving-union-cap-pct 12 2 #f 0 200) => 0)
      ;; BoundedKl B=9..16 calm -> 150%, mid/high -> 175%
      (check (dec.mi-preserving-union-cap-pct 16 0 #t 800 200) => 150)
      (check (dec.mi-preserving-union-cap-pct 16 0 #t 2000 200) => 175)
      (check (dec.mi-preserving-union-cap-pct 12 0 #f 0 200) => 175)
      ;; B=8 preserves calm=200%, mid=225%, high=250%
      (check (dec.mi-preserving-union-cap-pct 8 0 #t 800 200) => 200)
      (check (dec.mi-preserving-union-cap-pct 8 0 #t 2000 200) => 225)
      ;; Feature interface exposes all 5 new Tier-1 laws
      (let ((ops (.@ (.@ Decoding core) exports)))
        (check (procedure? (.@ ops core-calibrated-m8-fill)) => #t)
        (check (procedure? (.@ ops core-calibrated-obs-count)) => #t)
        (check (procedure? (.@ ops super-wave-verify-cap)) => #t)
        (check (procedure? (.@ ops deep-verbatim-superwave?)) => #t)
        (check (procedure? (.@ ops deep-verbatim-r-bps)) => #t)))))
