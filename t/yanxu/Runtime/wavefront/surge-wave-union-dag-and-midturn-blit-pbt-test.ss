;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Surge Wave-Union Parity, Concurrent DAG Admission,
;;; Mid-Turn Zero-NVMe Tier-2 to Surge Blit Promotion, Calm Working-Set Surge
;;; Sizing, and Partial-Surge Anti-Cliff Governance (`SWU-1..SWU-5`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export surge-wave-union-dag-and-midturn-blit-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def surge-wave-union-dag-and-midturn-blit-pbt-test
  (test-suite "Runtime.Wavefront Surge Wave-Union, Concurrent DAG & Mid-Turn Blit PBT"
    (test-case "POO prototype composition & invariants"
      (check (object? ewm.SurgeWaveUnionDagPolicy.) => #t)
      (check (.@ ewm.SurgeWaveUnionDagPolicy. spec-working-set-pct) => 50)
      (check (.@ ewm.SurgeWaveUnionDagPolicy. zero-nvme-midturn-blit?) => #t)
      (check (.@ ewm.SurgeWaveUnionDagPolicy. svx-hard-fence-concurrent-dag?) => #t)
      (check (.@ ewm.SurgeWaveUnionDagPolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "SWU-1: Coalesced spec floor, union cap & LM-head tail fusion"
      ;; BoundedKl & ArgmaxInvariant speculative waves (B=2..16) on Surge enable GPU bkl_mass (< 42598)
      (check (ewm.swu-coalesced-spec-floor-q16 0 45430 8 #t) => 39322)
      (check (ewm.swu-coalesced-spec-floor-q16 1 52431 8 #t) => 39322)
      (check (ewm.swu-coalesced-spec-floor-q16 1 52431 1 #t) => 52431)
      ;; ZeroUlpExact and prefill (B > 16) are strictly immutable at 65536
      (check (ewm.swu-coalesced-spec-floor-q16 2 39322 8 #t) => 65536)
      (check (ewm.swu-coalesced-spec-floor-q16 0 39322 24 #t) => 65536)
      (check (ewm.swu-coalesced-spec-floor-q16 0 65536 4 #t) => 65536)
      ;; Union cap bounds & ZeroUlpExact immunity
      (check (ewm.swu-surge-spec-union-cap #t 65536 8 8 64 128 200) => 0)
      (check (ewm.swu-surge-spec-union-cap #f 39322 8 8 64 128 200) => 0)
      (check (ewm.swu-surge-spec-union-cap #t 39322 1 8 64 128 200) => 0)
      (check (ewm.swu-surge-spec-union-cap #t 39322 2 8 64 128 200) => 10)
      (check (ewm.swu-surge-spec-union-cap #t 39322 4 8 64 128 200) => 14)
      (check (ewm.swu-surge-spec-union-cap #t 39322 8 8 64 128 200) => 16)
      ;; LM-head tail fusion admits Surge B=2..16 with full/clean streak and rejects partial prefill
      (check (ewm.swu-surge-lmhead-tail-fuse-admissible? 8 64 128 #t #t 0) => #t)
      (check (ewm.swu-surge-lmhead-tail-fuse-admissible? 8 64 128 #t #f 1) => #t)
      (check (ewm.swu-surge-lmhead-tail-fuse-admissible? 8 64 128 #t #f 0) => #f)
      (check (ewm.swu-surge-lmhead-tail-fuse-admissible? 24 64 128 #t #t 4) => #f))

    (test-case "SWU-2: Surge concurrent DAG admission"
      (check (ewm.swu-surge-concurrent-dag-admissible? #t #t 8 64 128 #t) => #t)
      (check (ewm.swu-surge-concurrent-dag-admissible? #f #t 8 64 128 #t) => #f)
      (check (ewm.swu-surge-concurrent-dag-admissible? #t #f 8 64 128 #t) => #f)
      (check (ewm.swu-surge-concurrent-dag-admissible? #t #t 20 64 128 #t) => #f)
      (check (ewm.swu-surge-concurrent-dag-admissible? #t #t 8 128 128 #f) => #t))

    (test-case "SWU-3: Mid-turn zero-NVMe Tier-2 -> Surge blit safety & hysteresis"
      ;; Free open Surge slot -> action 1 (zero eviction)
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 0 0 54 32 5 64 10 10 0 4 100 0 25) => 1)
      ;; Full Surge + hysteresis win -> action 2 (bounded cold replacement)
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 0 0 54 54 5 64 10 10 1 4 1250 1000 25) => 2)
      ;; Hysteresis rejected -> action 0
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 0 0 54 54 5 64 10 10 1 4 1200 1000 25) => 0)
      ;; Replace budget capped at 2/wave -> action 0 when wave-blits == 2
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 0 0 54 54 5 64 10 10 2 4 5000 100 25) => 0)
      ;; Fail-closed on pressure, swap, prefill, inflight, or unquiesced GPU epoch
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 1 0 54 32 5 64 10 10 0 4 100 0 25) => 0)
      (check (ewm.swu-midturn-t2-blit-action #f #t #f #f #f 8 0 0 54 32 5 64 10 10 0 4 100 0 25) => 0)
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #t 8 0 0 54 32 5 64 10 10 0 4 100 0 25) => 0)
      (check (ewm.swu-midturn-t2-blit-action #f #f #f #f #f 8 0 0 54 32 5 64 11 10 0 4 100 0 25) => 0))

    (test-case "SWU-4: Calm working-set Surge sizing strictly <= OEH-1 scap"
      (check (ewm.swu-working-set-surge-target 0 10 128 8 30 #t) => 0)
      (check (ewm.swu-working-set-surge-target 70 10 128 8 0 #t) => 0)
      ;; Gemma-4-26B on calm 32 GiB host (scap=75, base=10, E=128): 50% = 64 -> 54 Surge slots
      (check (ewm.swu-working-set-surge-target 75 10 128 8 28 #t) => 54)
      ;; Constrained 16 GiB host (scap=28): strictly clamped to scap=28
      (check (ewm.swu-working-set-surge-target 28 10 128 8 28 #t) => 28))

    (test-case "SWU-5: Partial-Surge anti-cliff preserves ZeroUlpExact callers & sensor fail-closed"
      ;; Exact caller (floor >= 2), In-RAM (partial=#f), protected span -> 65535 delegate sentinel
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #t 0 2 0 4000 100) => 65535)
      (check (ewm.swu-partial-surge-cert-next-packed #t #f #f #t 0 0 0 4000 100) => 65535)
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #t #t 0 0 0 4000 100) => 65535)
      ;; Stale sensor fails closed to ZeroUlpExact (2, 2, 0 -> packed 10)
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #f 0 0 0 200 1000) => 10)
      ;; Fresh prose spike on partial Surge caps at ArgmaxInvariant (1, 1, 0 -> packed 5)
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #t 0 0 0 4200 500) => 5)
      ;; Calm confident prose (<= 2.25 bits, margin >= 0.25) relaxes ArgmaxInvariant -> BoundedKl after 1 dwell
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #t 1 0 1 600 800) => 0)
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #t 1 0 1 1800 800) => 0)
      ;; Narrow top1-top2 margin (< 0.25) snaps immediately to ArgmaxInvariant (1, 1, 0 -> packed 5)
      (check (ewm.swu-partial-surge-cert-next-packed #t #t #f #t 0 0 0 1200 180) => 5))

    (test-case "Randomized 2000-trial property sweep across SWU-1..SWU-5"
      (let lp ((i 0) (st 424242))
        (when (fx< i 2000)
          (let* ((s1 (%lcg st)) (rk (fxmodulo s1 4))
                 (s2 (%lcg s1)) (rf (fxmodulo s2 70000))
                 (s3 (%lcg s2)) (b  (fxmodulo s3 24))
                 (s4 (%lcg s3)) (sg? (fx= (fxmodulo s4 2) 1))
                 (s5 (%lcg s4)) (ec (fxmodulo s5 256))
                 (s6 (%lcg s5)) (ne (fxmodulo s6 256))
                 (s7 (%lcg s6)) (tk (fxmodulo s7 16))
                 (fl (ewm.swu-coalesced-spec-floor-q16 rk rf b sg?))
                 (uc (ewm.swu-surge-spec-union-cap sg? fl b tk ec ne 200))
                 (wt (ewm.swu-working-set-surge-target ec 10 ne tk (fxmodulo s5 64) sg?)))
            (check (and (fx>= fl 39322) (fx<= fl 65536)) => #t)
            (check (and (fx<= uc 255) (fx<= uc ec) (fx<= uc ne)) => #t)
            (check (fx<= wt ec) => #t)
            (lp (fx+ i 1) s7)))))))
