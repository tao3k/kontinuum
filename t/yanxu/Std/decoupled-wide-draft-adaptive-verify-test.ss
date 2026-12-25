;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Decoupled Wide-Block Async Drafting,
;;; Prefetch-Width Coherence, and Adaptive Verify-Width Selection
;;; (`t/yanxu/Std/decoupled-wide-draft-adaptive-verify-test.ss`).
;;;
;;; Mirrors `dev/proofs/lean/DecoupledWideDraftAdaptiveVerifyLaw.lean`
;;; and `dev/proofs/quint/decoupled_wide_draft_adaptive_verify_spec.qnt`.

(import :std/test
        (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/governance dfg.))

(export decoupled-wide-draft-adaptive-verify-test)

(def (prng-next s)
  (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def decoupled-wide-draft-adaptive-verify-test
  (test-suite "Decoupled wide-block async drafting & prefetch-width coherence"
    (test-case "prefetch reuse strictly enforces width coherence when req-bd > 0"
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 8 8) => #t)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 16 16) => #t)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 8 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 16 8) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 0 16) => #f)
      ;; Backward compatibility: omitted or zero req-bd preserves legacy call sites.
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f) => #t)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #f 8 0) => #t)
      ;; All orthogonal invalidation guards remain enforced.
      (check (dfg.prefetch-reuse-admissible? #f 42 7 0 42 7 0 #f #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 -1 42 7 0 #f #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 41 7 0 42 7 0 #f #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 6 0 42 7 0 #f #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 1 #f #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #t #f 16 16) => #f)
      (check (dfg.prefetch-reuse-admissible? #t 42 7 0 42 7 0 #f #t 16 16) => #f))

    (test-case "decoupled draft width locks to 16 iff in-RAM, max-blk >= 16, raw-cap > 8"
      (check (dfg.decoupled-wide-draft-admissible? #t 16 16) => #t)
      (check (dfg.decoupled-wide-draft-admissible? #t 16 9) => #t)
      (check (dfg.decoupled-wide-draft-admissible? #t 16 8) => #f)
      (check (dfg.decoupled-wide-draft-admissible? #f 16 16) => #f)
      (check (dfg.decoupled-wide-draft-admissible? #t 8 16) => #f)
      (check (dfg.decoupled-draft-block-size #t 16 8 16) => 16)
      (check (dfg.decoupled-draft-block-size #t 16 4 16) => 16)
      (check (dfg.decoupled-draft-block-size #f 16 8 16) => 8)
      (check (dfg.decoupled-draft-block-size #f 16 16 16) => 16)
      (check (dfg.decoupled-draft-block-size #t 8 8 16) => 8)
      (check (dfg.decoupled-draft-block-size #t 4 4 16) => 4))

    (test-case "decoupled verify cap unblocks renewal selector in-RAM without relaxing Over-RAM"
      ;; In-RAM bd=16 exposes full 16 slots even when stale cliff-cap = 8.
      (check (dfg.decoupled-verify-cap #t 16 16 8) => 16)
      (check (dfg.decoupled-verify-cap #t 16 12 8) => 12)
      ;; Never exceeds raw-cap or active-bd.
      (check (dfg.decoupled-verify-cap #t 16 8 8) => 8)
      (check (dfg.decoupled-verify-cap #t 8 16 8) => 8)
      ;; Over-RAM strictly preserves cliff-cap ceiling.
      (check (dfg.decoupled-verify-cap #f 16 16 8) => 8)
      (check (dfg.decoupled-verify-cap #f 16 6 8) => 6))

    (test-case "1000-trial randomized PBT over all decoupled width & coherence invariants"
      (let lp ((i 0) (s 20261224))
        (when (fx< i 1000)
          (let* ((s1 (prng-next s))
                 (s2 (prng-next s1))
                 (s3 (prng-next s2))
                 (s4 (prng-next s3))
                 (s5 (prng-next s4))
                 (ir? (fx= (modulo s1 2) 1))
                 (max-blk (vector-ref '#(4 8 16) (modulo s2 3)))
                 (cur-blk (vector-ref '#(4 8 16) (modulo s3 3)))
                 (raw-cap (fx+ 1 (modulo s4 20)))
                 (cliff-cap (fx+ 1 (modulo s5 16)))
                 (bd (dfg.decoupled-draft-block-size ir? max-blk cur-blk raw-cap))
                 (vcap (dfg.decoupled-verify-cap ir? bd raw-cap cliff-cap)))
            ;; Boundedness & soundness invariants from Lean 4 theorem suite.
            (check (and (fx>= bd 4) (fx<= bd max-blk)) => #t)
            (check (and (fx>= vcap 1) (fx<= vcap raw-cap)) => #t)
            (when (and ir? (fx>= max-blk 16) (fx> raw-cap 8))
              (check bd => 16)
              (check vcap => (fxmin raw-cap 16)))
            (when (not ir?)
              (check (fx<= vcap cliff-cap) => #t))
            ;; Prefetch width coherence: mismatched widths always rejected.
            (let ((pf-bd (if (fx= bd 16) 8 16)))
              (check (dfg.prefetch-reuse-admissible? #t 100 3 0 100 3 0 #f #f pf-bd bd) => #f)
              (check (dfg.prefetch-reuse-admissible? #t 100 3 0 100 3 0 #f #f bd bd) => #t))
            (lp (fx+ i 1) s5)))))))
