;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped PBT for `runtime/wavefront/features/elastic-wavefront-moe`
;;; (`Wavefront/ElasticSlabConvergenceSafety.lean` WF-1 & WF-2).

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence)

(export elastic-slab-convergence-pbt-test)

(def elastic-slab-convergence-pbt-test
  (test-suite "Wavefront Elastic Slab Convergence & Bounded-Renorm Prefill PBT"
    (test-case "WF-1 & RED-NEG-WF-1: Prefill bounded-renorm guard refutes 20x tail amplification"
      (check (slab-prefill-row-renorm-safe? 1 0.05 1.0 39322) => #f)
      (check (slab-prefill-row-renorm-safe? 1 0.40 1.0 39322) => #f)
      (check (slab-prefill-row-renorm-safe? 3 0.65 1.0 39322) => #t)
      (check (.call SlabConvergencePolicy. .prefill-row-renorm-safe? 1 0.05 1.0 39322) => #f)
      (check (.call SlabConvergencePolicy. .prefill-row-renorm-safe? 3 0.65 1.0 39322) => #t)
      ;; Single tiny resident tail (5% mass) + cold Top-1 (45%) MUST preserve Top-1
      ;; and keep all renormalized weights strictly bounded (< 0.90, never 20x!).
      (let* ((K 8) (E 128)
             (e2s (make-s32vector E -1))
             (ids (make-u32vector (fx* 2 K) 0))
             (ws  (make-f32vector (fx* 2 K) 0.0)))
        (do ((e 0 (fx+ e 1))) ((fx>= e 40)) (s32vector-set! e2s e e))
        (for-each (lambda (k e w) (u32vector-set! ids k e) (f32vector-set! ws k w))
                  '(0 1 2 3 4 5 6 7) '(1 120 121 122 123 124 125 126) '(0.05 0.45 0.15 0.10 0.08 0.07 0.06 0.04))
        (for-each (lambda (k e w) (u32vector-set! ids (fx+ 8 k) e) (f32vector-set! ws (fx+ 8 k) w))
                  '(0 1 2 3 4 5 6 7) '(2 3 110 111 112 113 114 115) '(0.20 0.15 0.15 0.12 0.11 0.10 0.09 0.08))
        (live-prefill-residency-union-compact! 2 K E ids ws e2s 16 2 39322 3 1)
        (let ((has-top1? (let lp ((k 0)) (and (fx< k K) (or (fx= (u32vector-ref ids k) 120) (lp (fx+ k 1)))))))
          (check has-top1? => #t))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (check (fl< (f32vector-ref ws k) 0.90) => #t))))

    (test-case "WF-2 & RED-NEG-WF-2: Batched B=1..16 checkpointed resume rejects recurrent & B>16"
      (check (slab-mode-a-checkpointed-resume-admissible? #f 1 0 30) => #t)
      (check (slab-mode-a-checkpointed-resume-admissible? #f 8 14 30) => #t)
      (check (slab-mode-a-checkpointed-resume-admissible? #f 16 29 30) => #t)
      (check (slab-mode-a-checkpointed-resume-admissible? #t 8 14 30) => #f)
      (check (slab-mode-a-checkpointed-resume-admissible? #f 17 14 30) => #f)
      (check (slab-mode-a-checkpointed-resume-admissible? #f 4 30 30) => #f)
      (check (.call SlabConvergencePolicy. .mode-a-checkpointed-resume-admissible? #f 16 14 30) => #t)
      (check (.call SlabConvergencePolicy. .mode-a-checkpointed-resume-admissible? #t 8 14 30) => #f))))
