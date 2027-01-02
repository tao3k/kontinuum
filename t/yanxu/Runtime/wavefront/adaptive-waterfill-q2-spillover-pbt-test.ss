;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Demand-Adaptive Water-Filling Dual-Tier Partition,
;;; Zero-NVMe Tier-1 Eviction-to-`Q2` Spillover & Promote Blit, Sensorless
;;; Pruner-Latch Guard & Surge DFlash Transient-Miss Shield, IEEE-754 `half2`
;;; Magic-Bias Exact Decode, and Split-GU Bit-63 Isolation (`AQS-1..AQS-5`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export adaptive-waterfill-q2-spillover-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def adaptive-waterfill-q2-spillover-pbt-test
  (test-suite "Runtime.Wavefront Adaptive Water-Filling Q2 Spillover & Split-GU PBT"
    (test-case "POO prototype composition & inherited invariants"
      (check (object? ewm.AdaptiveWaterfillQ2SpilloverPolicy.) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. compact-pure-q4-fidelity?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. t1-evict-zero-nvme-q2-spill?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. q4-surge-to-t1-zero-nvme-blit?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. corouter-empty-q2-backfill?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. sensorless-pruner-latch-guard?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. half2-magic-bias-q2-vectorized?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. split-gu-q2-dual-tier-enabled?) => #t)
      ;; Inherited from ElasticQ2DualTierSurgePolicy.
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. zero-ulp-q2-strict-isolation?) => #t)
      (check (.@ ewm.AdaptiveWaterfillQ2SpilloverPolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "AQS-1: Compact pure-Q4 fidelity, intermediate Q4 gain & wide 50% Q4 floor"
      ;; Compact working set (`ws=20 <= q4-only=23`): 100% pure Q4, zero Q2 quantization!
      (let-values (((q4 q2) (ewm.aqs-waterfill-dual-tier-partition #t 2266 21 30 128 8 3267 1815 20)))
        (check q4 => 20)
        (check q2 => 0))
      ;; Intermediate working set (`ws=29` at 2415 MiB): preserves exact Q4 >> EQD-1 (`12`)!
      (let-values (((q4 q2) (ewm.aqs-waterfill-dual-tier-partition #t 2415 21 30 128 8 3267 1815 29)))
        (check (fx= (fx+ q4 q2) 29) => #t)
        (check (fx>= q4 19) => #t)
        (check (<= (+ (* q4 30 3267) (* q2 30 1815)) (* 2415 1024)) => #t))
      ;; Wide working set (`ws=44`): protects >= 50% Q4 hot core (`>= 11`) and matches/beats EQD-1 (`33`)!
      (let-values (((q4 q2) (ewm.aqs-waterfill-dual-tier-partition #t 2266 21 30 128 8 3267 1815 44)))
        (check (fx>= q4 11) => #t)
        (check (fx>= (fx+ q4 q2) 33) => #t)
        (check (<= (+ (* q4 30 3267) (* q2 30 1815)) (* 2266 1024)) => #t))
      ;; Split-GU Qwen4-35B (`40L, 256E, K=8, q4=1728 KiB, q2=960 KiB`, 2800 MiB surge, wide ws=64):
      ;; protects >= 50% Q4 hot core (`q4 >= 20`) while adding 35+ Q2 slots inside budget!
      (let-values (((q4 q2) (ewm.aqs-waterfill-dual-tier-partition #t 2800 24 40 256 8 1728 960 64)))
        (check (fx>= q4 20) => #t)
        (check (fx> q2 35) => #t)
        (check (<= (+ (* q4 40 1728) (* q2 40 960)) (* 2800 1024)) => #t)))

    (test-case "AQS-2: Zero-NVMe Tier-1 eviction-to-Q2 spillover & promote blit priority"
      ;; Free Q2 slot -> 1
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 0 #t #f #f 32 10 0 6 500 100 25) => 1)
      ;; Full Q2 with hysteresis beat -> 2
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 0 #t #f #f 32 32 0 6 500 100 25) => 2)
      ;; Strict ZeroUlpExact (`cert-rank == 2`), pressure, swap, prefill, duplicate, or wave-cap -> 0
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 2 0 0 #t #f #f 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 1 0 #t #f #f 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 2 #t #f #f 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #t #t 0 0 0 #t #f #f 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 0 #t #t #f 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 0 #t #f #t 32 10 0 6 500 100 25) => 0)
      (check (ewm.aqs-t1-evict-q2-spill-action #f #f #t 0 0 0 #t #f #f 32 10 6 6 500 100 25) => 0)
      ;; Promote source: Q4-Surge (2) dominates T2 (1) dominates NVMe (0)
      (check (ewm.aqs-t1-promote-source #t #t) => 2)
      (check (ewm.aqs-t1-promote-source #f #t) => 2)
      (check (ewm.aqs-t1-promote-source #t #f) => 1)
      (check (ewm.aqs-t1-promote-source #f #f) => 0))

    (test-case "AQS-3: Sensorless pruner latch guard & Surge DFlash transient-miss shield"
      (check (ewm.aqs-pruner-entropy-feed-admissible? #f #t) => #f)
      (check (ewm.aqs-pruner-entropy-feed-admissible? #t #f) => #f)
      (check (ewm.aqs-pruner-entropy-feed-admissible? #t #t) => #t)
      ;; Transient miss shield active ONLY on calm Surge with monotone healing (`healed > 0`)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #f #t 0 0 3 2) => #t)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #f #t 0 0 3 0) => #f)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #f #t 0 0 0 2) => #f)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #t #t 0 0 3 2) => #f)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #f #t 1 0 3 2) => #f)
      (check (ewm.aqs-surge-dflash-transient-miss-burst? #f #t 0 1 3 2) => #f))

    (test-case "AQS-4 & AQS-5: Exact half2 magic-bias Q2 decode & Split-GU Bit-63 isolation"
      (check (ewm.aqs-q2-half2-magic-decode-signed 0) => -3)
      (check (ewm.aqs-q2-half2-magic-decode-signed 1) => -1)
      (check (ewm.aqs-q2-half2-magic-decode-signed 2) => 1)
      (check (ewm.aqs-q2-half2-magic-decode-signed 3) => 3)
      (check (ewm.aqs-split-gu-q2-slice-kib 2048 512) => 960)
      (check (ewm.aqs-split-gu-q2-slice-kib 2040 512) => 0)
      ;; ZeroUlpExact strictly rejects Bit-63 Q2 pointers; mismatched gate/up tags rejected always
      (check (ewm.aqs-split-ind-bit63-admissible? #t #t #t #t 65536) => #f)
      (check (ewm.aqs-split-ind-bit63-admissible? #t #t #f #f 65536) => #t)
      (check (ewm.aqs-split-ind-bit63-admissible? #t #t #t #t 39322) => #t)
      (check (ewm.aqs-split-ind-bit63-admissible? #t #t #t #f 39322) => #f)
      (check (ewm.aqs-split-ind-bit63-admissible? #t #t #f #t 39322) => #f)
      (check (ewm.aqs-split-ind-bit63-admissible? #f #t #f #f 39322) => #f))

    (test-case "Randomized 5000-sample PBT across AQS-1..AQS-5 invariants"
      (let lp ((i 0) (st 20261231))
        (when (fx< i 5000)
          (let* ((s1   (%lcg st))
                 (s2   (%lcg s1))
                 (s3   (%lcg s2))
                 (s4   (%lcg s3))
                 (smib (fxremainder s1 16384))
                 (nl   (fx+ 1 (fxremainder s2 48)))
                 (ne   (fx+ 16 (fxremainder s3 241)))
                 (bc   (fxremainder s4 (fx+ ne 1)))
                 (tk   (fx+ 1 (fxremainder (fxarithmetic-shift-right s1 5) 16)))
                 (q4k  (fx+ 512 (fxremainder (fxarithmetic-shift-right s2 5) 4096)))
                 (q2k  (fx+ 256 (fxremainder (fxarithmetic-shift-right s3 5) (fxmax 1 (fx- q4k 128)))))
                 (ws   (fxremainder (fxarithmetic-shift-right s4 3) (fx+ ne 16)))
                 (q2?  (fx= (fxand s4 1) 0))
                 (bud  (* smib 1024))
                 (q4l  (* nl q4k))
                 (q2l  (* nl q2k)))
            (let-values (((q4 q2) (ewm.aqs-waterfill-dual-tier-partition q2? smib bc nl ne tk q4k q2k ws)))
              ;; Budget conservation & disjoint capacity
              (check (<= (+ (* q4 q4l) (* q2 q2l)) bud) => #t)
              (check (<= (+ bc q4 q2) ne) => #t)
              (check (<= (+ q4 q2) ws) => #t)
              ;; Global Q4-optimality: whenever q2 > 0, converting 1 Q2 -> Q4 exceeds budget
              (when (and q2? (fx> q2 0))
                (check (> (+ (* (fx+ q4 1) q4l) (* (fx- q2 1) q2l)) bud) => #t))
              ;; Wide-demand dominance over static 50/50 EQD-1 when ws >= E - bc
              (when (and q2? (fx>= ws (fxmax 0 (fx- ne bc))))
                (let-values (((eq4 eq2) (ewm.eqd-dual-tier-surge-partition #t smib bc nl ne tk q4k q2k)))
                  (check (fx>= (fx+ q4 q2) (fx+ eq4 eq2)) => #t))))
            (lp (fx+ i 1) s4)))))))
