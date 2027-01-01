;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Pyramid-Conserving Bijective `T1 <-> Q3/Q2` Swap,
;;; Unbiased `tau16` Calibration, Compact OOV-Backed Draft `FR-Spec` Shortlist,
;;; and Topic-Shift Calibration Hygiene (`PCS-1..PCS-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export pyramid-conserving-swap-pbt-test)

(def (%lcg-next (st : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand st #x7FFFFF) 1103515245) 12345) #x3FFFFFFF))

(def pyramid-conserving-swap-pbt-test
  (test-suite "Pyramid-Conserving Swap & Unbiased Tau16 Calibration PBT"
    (test-case "POO prototype PyramidConservingSwapPolicy. inherits AcceptancePreservingUnionCapPolicy."
      (check (.@ ewm.PyramidConservingSwapPolicy. bijective-t1-q3-swap?) => #t)
      (check (.@ ewm.PyramidConservingSwapPolicy. unbiased-tau16-calibration?) => #t)
      (check (.@ ewm.PyramidConservingSwapPolicy. compact-oov-draft-frspec?) => #t)
      (check (.@ ewm.PyramidConservingSwapPolicy. topic-shift-header-cal-reset?) => #t)
      (check (.@ ewm.PyramidConservingSwapPolicy. b-monotone-spec-union-cap?) => #t))

    (test-case "PCS-1: Bijective T1 <-> Q3/Q2 swap conserves full 128/128 pyramid and fails closed"
      ;; Full 9 T1 + 119 Q3 = 128/128: incoming Q3 slot 42 -> atomic swap (1) on BOTH decode and warm prefill!
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 0 #t #f #f 119 119 #t 42 #f) => 1)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 1 0 0 #t #f #f 119 119 #t 42 #f) => 1)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #t #t 0 0 0 #t #f #f 119 119 #t 42 #f) => 1)
      ;; Open Q3 slot (no incoming Q3 slot) -> spill into free slot (2) on decode, NOOP (0) on cold prefill
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 0 #t #f #f 119 110 #f 0 #t) => 2)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #t #t 0 0 0 #t #f #f 119 110 #f 0 #t) => 0)
      ;; Fail-closed on permanent ZeroUlpExact, OS pressure, swapout, closed slab, inQ4, inQ2
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 2 0 0 #t #f #f 119 119 #t 42 #f) => 0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 1 0 #t #f #f 119 119 #t 42 #f) => 0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 1 #t #f #f 119 119 #t 42 #f) => 0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #t #f #t 0 0 0 #t #f #f 119 119 #t 42 #f) => 0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 0 #t #t #f 119 119 #t 42 #f) => 0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 0 #t #f #t 119 119 #t 42 #f) => 0)
      ;; Out-of-bounds incoming slot with full Q3 -> NOOP (0)
      (check (ewm.pcs-t1-q3-atomic-swap-action #f #f #t 0 0 0 #t #f #f 119 119 #t 119 #f) => 0))

    (test-case "PCS-2: Unbiased tau16 damps upward first16 spikes and accepts fast silicon immediately"
      (check (ewm.pcs-unbiased-tau16-observe-milli #t 2130 2900 3400) => 3100)
      (check (ewm.pcs-unbiased-tau16-observe-milli #t 2130 2900 2620) => 2620)
      (check (ewm.pcs-unbiased-tau16-observe-milli #f 2130 3100 2600) => 2850)
      (check (ewm.pcs-unbiased-tau16-observe-milli #f 2130 2800 5000) => 2887)
      (let lp ((i 0) (st 271828))
        (when (fx< i 400)
          (let* ((s1  (%lcg-next st))
                 (t8  (fx+ 1000 (fxmodulo s1 2500)))
                 (s2  (%lcg-next s1))
                 (t16 (fxmin 6000 (fx+ t8 (fxmodulo s2 2500))))
                 (s3  (%lcg-next s2))
                 (obs (fx+ 500 (fxmodulo s3 6500)))
                 (y1  (ewm.pcs-unbiased-tau16-observe-milli #t t8 t16 obs))
                 (y2  (ewm.pcs-unbiased-tau16-observe-milli #f t8 t16 obs)))
            (check (and (fx>= y1 t8) (fx<= y1 6000)) => #t)
            (check (and (fx>= y2 t8) (fx<= y2 6000)) => #t)
            (check (fx<= y1 (fx+ t16 200)) => #t)
            (lp (fx+ i 1) s3)))))

    (test-case "PCS-3: Coverage-ratio-preserving (>= V/4) draft FR-Spec preserves 65536 on 262K & compacts 151K/131K"
      (check (ewm.pcs-compact-draft-frspec-k #t 88064 262144 65536) => 65536)
      (check (ewm.pcs-compact-draft-frspec-k #t 88064 151936 65536) => 38016)
      (check (ewm.pcs-compact-draft-frspec-k #t 65536 131072 65536) => 32768)
      (check (ewm.pcs-compact-draft-frspec-k #f 88064 151936 65536) => 65536)
      (check (ewm.pcs-compact-draft-frspec-k #t 88064 100000 65536) => 65536)
      (check (ewm.pcs-compact-draft-frspec-k #t 24000 262144 65536) => 24000)
      (check (ewm.pcs-compact-draft-frspec-k #t 88064 262144 16384) => 16384)
      (let lp ((i 0) (st 161803))
        (when (fx< i 300)
          (let* ((s1   (%lcg-next st))
                 (oov? (fx= (fxmodulo s1 2) 1))
                 (s2   (%lcg-next s1))
                 (kt   (fx+ 256 (fxmodulo s2 120000)))
                 (s3   (%lcg-next s2))
                 (vs   (fx+ 256 (fxmodulo s3 300000)))
                 (s4   (%lcg-next s3))
                 (bc   (fxmodulo s4 80000))
                 (y    (ewm.pcs-compact-draft-frspec-k oov? kt vs bc)))
            (check (fx<= y (fxmin kt vs)) => #t)
            (check (fx<= y 65536) => #t)
            (check (fx= (fxmodulo y 64) 0) => #t)
            (lp (fx+ i 1) s4)))))

    (test-case "PCS-4: Topic-shift boilerplate-header reset preserves multi-turn follow-ups"
      ;; Audit C Turn 4: saved=4/32 boilerplate header after oldPos=160 -> reset!
      (check (ewm.pcs-topic-shift-cal-reset-required? 4 160 32) => #t)
      ;; Zero-overlap fresh turn -> reset!
      (check (ewm.pcs-topic-shift-cal-reset-required? 0 120 20) => #t)
      ;; Cold first turn (oldPos=0) -> no reset
      (check (ewm.pcs-topic-shift-cal-reset-required? 0 0 32) => #f)
      (check (ewm.pcs-topic-shift-cal-reset-required? 4 0 32) => #f)
      ;; Genuine multi-turn follow-ups (Audit C Turn 2 saved=24, Turn 3 saved=39) -> preserved!
      (check (ewm.pcs-topic-shift-cal-reset-required? 24 123 64) => #f)
      (check (ewm.pcs-topic-shift-cal-reset-required? 39 159 65) => #f)
      ;; Tiny prompt where 4*saved > newPos -> preserved
      (check (ewm.pcs-topic-shift-cal-reset-required? 6 100 18) => #f))))
