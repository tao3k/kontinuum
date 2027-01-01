;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Acceptance-Preserving Speculative Union Cap,
;;; Resident Speculative Row Mass Floor, Transient-Morph-Invariant Tau Residency,
;;; and Sunk-Cost Post-Diffusion `B = 2` Dominance (`ACP-1..ACP-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export acceptance-preserving-union-cap-pbt-test)

(def (%lcg-next (st : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand st #x7FFFFF) 1103515245) 12345) #x3FFFFFFF))

(def acceptance-preserving-union-cap-pbt-test
  (test-suite "Acceptance-Preserving Speculative Union Cap & Sunk-Cost B=2 Dominance PBT"
    (test-case "POO prototype AcceptancePreservingUnionCapPolicy. inherits CalibratedPrunerAndResidentDflashPolicy."
      (check (.@ ewm.AcceptancePreservingUnionCapPolicy. b-monotone-spec-union-cap?) => #t)
      (check (.@ ewm.AcceptancePreservingUnionCapPolicy. resident-spec-floor-elevated?) => #t)
      (check (.@ ewm.AcceptancePreservingUnionCapPolicy. transient-morph-tau-stable?) => #t)
      (check (.@ ewm.AcceptancePreservingUnionCapPolicy. sunk-cost-b2-dominance?) => #t)
      (check (.@ ewm.AcceptancePreservingUnionCapPolicy. calibrated-pruner-surprisal?) => #t))

    (test-case "ACP-1: ZeroUlpExact unbounded, strictly monotone in B/H/rank, B=16 never starves"
      (check (ewm.acp-spec-union-cap-pct 16 2 #t 500 200) => 0)
      (check (ewm.acp-spec-union-cap-pct 1 0 #t 500 200) => 0)
      (check (ewm.acp-spec-union-cap-pct 17 0 #t 500 200) => 0)
      (check (ewm.acp-spec-union-cap-pct 8 0 #t 500 0) => 0)
      (check (ewm.acp-spec-union-cap-pct 2 0 #t 500 100) => 150)
      (check (ewm.acp-spec-union-cap-pct 4 0 #t 500 100) => 225)
      (check (ewm.acp-spec-union-cap-pct 8 0 #t 500 100) => 275)
      (check (ewm.acp-spec-union-cap-pct 16 0 #t 500 100) => 350)
      (check (ewm.acp-spec-union-cap-pct 16 1 #t 3000 100) => 425)
      (check (ewm.acp-spec-union-cap-pct 16 1 #f 0 500) => 450)
      ;; Verify `acp-speculative-union-cap` maps 150..450% cleanly without legacy 300% clip
      (check (ewm.acp-speculative-union-cap #t 65536 16 8 128 350) => 0)
      (check (ewm.acp-speculative-union-cap #f 52431 16 8 128 350) => 0)
      (check (ewm.acp-speculative-union-cap #t 52431 2 8 128 150) => 12)
      (check (ewm.acp-speculative-union-cap #t 52431 8 8 128 275) => 22)
      (check (ewm.acp-speculative-union-cap #t 52431 16 8 128 350) => 28)
      (check (ewm.acp-speculative-union-cap #t 52431 16 8 128 400) => 32)
      (check (ewm.acp-speculative-union-cap #t 52431 16 8 128 450) => 36)
      (let lp ((i 0) (st 314159))
        (when (fx< i 400)
          (let* ((s1  (%lcg-next st))
                 (b1  (fx+ 2 (fxmodulo s1 15)))
                 (s2  (%lcg-next s1))
                 (b2  (fxmin 16 (fx+ b1 (fxmodulo s2 15))))
                 (s3  (%lcg-next s2))
                 (rk  (fxmodulo s3 2))
                 (s4  (%lcg-next s3))
                 (h1  (fxmodulo s4 4000))
                 (s5  (%lcg-next s4))
                 (h2  (fx+ h1 (fxmodulo s5 4000)))
                 (s6  (%lcg-next s5))
                 (bp  (fx+ 50 (fxmodulo s6 500)))
                 (u1  (ewm.acp-spec-union-cap-pct b1 rk #t h1 bp))
                 (u2  (ewm.acp-spec-union-cap-pct b2 rk #t h1 bp))
                 (uh2 (ewm.acp-spec-union-cap-pct b1 rk #t h2 bp))
                 (uiv (ewm.acp-spec-union-cap-pct b1 rk #f 0 bp))
                 (ur0 (ewm.acp-spec-union-cap-pct b1 0 #t h1 bp))
                 (ur1 (ewm.acp-spec-union-cap-pct b1 1 #t h1 bp)))
            (check (fx<= u1 u2) => #t)
            (check (fx<= u1 uh2) => #t)
            (check (fx<= u1 uiv) => #t)
            (check (fx<= ur0 ur1) => #t)
            (check (fx<= u2 450) => #t)
            (check (fx>= (ewm.acp-spec-union-cap-pct 16 0 #t h1 bp) 350) => #t)
            (lp (fx+ i 1) s6)))))

    (test-case "ACP-2: Resident spec floor >= 52431, ZeroUlpExact exact, partial-surge untouched"
      (check (ewm.acp-resident-spec-floor-q16 #t 2 8 39322) => 65536)
      (check (ewm.acp-resident-spec-floor-q16 #f 2 8 39322) => 65536)
      (check (ewm.acp-resident-spec-floor-q16 #f 0 8 39322) => 39322)
      (check (ewm.acp-resident-spec-floor-q16 #t 0 1 39322) => 39322)
      (check (ewm.acp-resident-spec-floor-q16 #t 0 8 39322) => 52431)
      (check (ewm.acp-resident-spec-floor-q16 #t 0 16 45430) => 52431)
      (check (ewm.acp-resident-spec-floor-q16 #t 1 8 55706) => 55706))

    (test-case "ACP-3: Transient-morph-invariant tau residency & permanent-exact/pressure fail-closed"
      (check (ewm.acp-resident-tau-regime-stable? #t #f #f 2 2 9) => #t)
      (check (ewm.acp-resident-tau-regime-stable? #f #t #t 0 0 0) => #t)
      (check (ewm.acp-resident-tau-regime-stable? #f #t #t 1 0 0) => #t)
      (check (ewm.acp-resident-tau-regime-stable? #f #t #t 2 0 0) => #f)
      (check (ewm.acp-resident-tau-regime-stable? #f #f #t 0 0 0) => #f)
      (check (ewm.acp-resident-tau-regime-stable? #f #t #t 0 1 0) => #f)
      (check (ewm.acp-resident-tau-regime-stable? #f #t #t 0 0 1) => #f))

    (test-case "ACP-4: Sunk-cost B=2 algebraic dominance & fail-closed safety"
      ;; tau2=1.37, cobs=0.22 -> p1=0.45 beats eblk by > +11%, p1=0.25 fails 30% floor
      (check (ewm.acp-sunk-cost-b2-admissible? #t #t 4 450 1370 220) => #t)
      (check (ewm.acp-sunk-cost-b2-admissible? #t #t 4 299 1370 220) => #f)
      (check (ewm.acp-sunk-cost-b2-admissible? #f #t 4 900 1370 220) => #f)
      (check (ewm.acp-sunk-cost-b2-admissible? #t #f 4 900 1370 220) => #f)
      (check (ewm.acp-sunk-cost-b2-admissible? #t #t 1 900 1370 220) => #f)
      ;; tau2=1.80, cobs=0.10 -> p1=0.40 fails algebraic dominance (1400*1100 < 1020*1900)
      (check (ewm.acp-sunk-cost-b2-admissible? #t #t 4 400 1800 100) => #f))))
