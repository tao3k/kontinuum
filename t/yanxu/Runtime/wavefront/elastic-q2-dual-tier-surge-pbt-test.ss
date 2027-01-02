;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Elastic Dual-Tier (`Q4` Hot Core + `Q2_0_OPT` Warm
;;; Tail) Quantized Surge Partition, Bit-63 Zero-ULP Isolation, Retained-Turn
;;; Dynamic Surge Expansion, Protected-Span Asymmetric Anti-Cliff, and Dual-Tier
;;; Speculative Wave-Union Fidelity (`EQD-1..EQD-5`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export elastic-q2-dual-tier-surge-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def elastic-q2-dual-tier-surge-pbt-test
  (test-suite "Runtime.Wavefront Elastic Dual-Tier Q2 Surge & DFlash Fidelity PBT"
    (test-case "POO prototype composition & inherited invariants"
      (check (object? ewm.ElasticQ2DualTierSurgePolicy.) => #t)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. q2-block-weights) => 32)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. q2-block-bytes) => 10)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. q4-hot-core-ram-share-pct) => 50)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. zero-ulp-q2-strict-isolation?) => #t)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. zero-nvme-q4-to-q2-demotion?) => #t)
      (check (.@ ewm.ElasticQ2DualTierSurgePolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "EQD-0: Exact Block-32 Q2_0_OPT slice KiB computation"
      ;; Gemma-4-26B: H=2816, ff_e=704 -> 1815 KiB
      (check (ewm.eqd-q2-slice-kib 2816 704) => 1815)
      ;; Qwen4-35B: H=2048, ff_e=512 -> 960 KiB
      (check (ewm.eqd-q2-slice-kib 2048 512) => 960)
      ;; Non-multiple-of-32 or non-positive -> 0 (fail-closed)
      (check (ewm.eqd-q2-slice-kib 2800 704) => 0)
      (check (ewm.eqd-q2-slice-kib 2816 700) => 0)
      (check (ewm.eqd-q2-slice-kib 0 704) => 0))

    (test-case "EQD-1: Shannon water-filling dual-tier partition budget & dominance"
      ;; Gemma-4-26B-Q4_0 calm Surge (~3447 MiB, nl=30, base=21, E=128, K=8, q4=3267, q2=1815)
      (let-values (((q4 q2) (ewm.eqd-dual-tier-surge-partition #t 3447 21 30 128 8 3267 1815)))
        (check (fx>= q4 16) => #t)
        (check (fx> q2 25) => #t)
        (check (fx> (fx+ q4 q2) 36) => #t)
        (check (<= (+ (* q4 30 3267) (* q2 30 1815)) (* 3447 1024)) => #t))
      ;; Gemma-4-26B-Q4_K_M calm Surge (~3078 MiB, nl=30, base=21, E=128, K=8, q4=3900, q2=1815)
      (let-values (((q4 q2) (ewm.eqd-dual-tier-surge-partition #t 3078 21 30 128 8 3900 1815)))
        (check (fx>= q4 13) => #t)
        (check (fx>= (fx+ 21 q4 q2) 60) => #t)
        (check (<= (+ (* q4 30 3900) (* q2 30 1815)) (* 3078 1024)) => #t))
      ;; Unsupported Q2 (e.g. split-GU Qwen4-35B) falls back strictly to Q4-only (`q2 == 0`)
      (let-values (((q4 q2) (ewm.eqd-dual-tier-surge-partition #f 3447 21 30 128 8 3267 1815)))
        (check q4 => 36)
        (check q2 => 0))
      ;; Zero Surge RAM -> (0, 0)
      (let-values (((q4 q2) (ewm.eqd-dual-tier-surge-partition #t 0 21 30 128 8 3267 1815)))
        (check q4 => 0)
        (check q2 => 0)))

    (test-case "EQD-2: Bit-63 Zero-ULP isolation & dual-tier mid-turn blit routing"
      ;; ZeroUlpExact (`floor >= 65536`) strictly rejects Bit-63 Q2 pointers
      (check (ewm.eqd-tagged-addr-admissible? #t #t 65536) => #f)
      (check (ewm.eqd-tagged-addr-admissible? #t #f 65536) => #t)
      (check (ewm.eqd-tagged-addr-admissible? #f #f 65536) => #f)
      ;; BoundedKl / ArgmaxInvariant accept non-zero Bit-63 Q2 pointers
      (check (ewm.eqd-tagged-addr-admissible? #t #t 39322) => #t)
      (check (ewm.eqd-tagged-addr-admissible? #t #t 52429) => #t)
      ;; Mid-turn blit priority: Q4 free (1) -> Q2 free (3) -> Q4 replace+demote (2) -> Q2 replace (4)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 0 0 12 10 48 20 3 64 10 10 0 8 500 100 100 25) => 1)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 0 0 12 12 48 20 3 64 10 10 0 8 500 100 100 25) => 3)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 0 0 12 12 48 48 3 64 10 10 0 8 500 200 100 25) => 2)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 0 0 12 12 48 48 3 64 10 10 0 8 500 450 100 25) => 4)
      ;; Strict ZeroUlpExact (`cert-rank == 2`) NEVER triggers Q2 actions 3 or 4!
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 2 8 0 0 12 12 48 20 3 64 10 10 0 8 500 450 100 25) => 0)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 2 8 0 0 12 12 48 48 3 64 10 10 0 8 500 450 100 25) => 0)
      ;; Pressure, swap, inflight, or unquiesced GPU epoch -> strictly NOOP (0)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 1 0 12 10 48 20 3 64 10 10 0 8 500 100 100 25) => 0)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #t 0 8 0 0 12 10 48 20 3 64 10 10 0 8 500 100 100 25) => 0)
      (check (ewm.eqd-midturn-dual-tier-blit-action #f #f #f #f #f #f 0 8 0 0 12 10 48 20 3 64 11 10 0 8 500 100 100 25) => 0))

    (test-case "EQD-3: Retained-turn dynamic surge expansion hysteresis"
      (check (ewm.eqd-retained-surge-resize-action #f #t 0 0 27 35) => 2)
      (check (ewm.eqd-retained-surge-resize-action #f #t 0 0 27 34) => 1)
      (check (ewm.eqd-retained-surge-resize-action #f #t 0 0 40 50) => 2)
      (check (ewm.eqd-retained-surge-resize-action #f #t 0 0 40 49) => 1)
      (check (ewm.eqd-retained-surge-resize-action #f #f 0 0 0 36) => 2)
      (check (ewm.eqd-retained-surge-resize-action #f #t 1 0 27 60) => 0)
      (check (ewm.eqd-retained-surge-resize-action #f #t 0 5 27 60) => 0)
      (check (ewm.eqd-retained-surge-resize-action #t #t 0 0 27 60) => 0))

    (test-case "EQD-4: Protected-span asymmetric anti-cliff on dual-tier surge"
      ;; Exact caller (floor >= 2) or non-asymmetric or non-partial -> 65535 sentinel
      (check (ewm.eqd-protected-span-cert-next-packed #t #t #t #t 1 2 0 1000 1500) => 65535)
      (check (ewm.eqd-protected-span-cert-next-packed #f #t #t #t 1 0 0 1000 1500) => 65535)
      (check (ewm.eqd-protected-span-cert-next-packed #t #f #t #t 1 0 0 1000 1500) => 65535)
      ;; Stale sensor snaps unconditionally to ZeroUlpExact (2) even inside protected span
      (let-values (((ng ne nd) (ewm.eqd-protected-span-cert-next-state 0 0 3 #t #f 500 2000)))
        (check (list ng ne nd) => '(2 2 0)))
      ;; High entropy / narrow margin inside protected span clamps to ArgmaxInvariant (1), NOT ZeroUlp cliff
      (let-values (((ng ne nd) (ewm.eqd-protected-span-cert-next-state 0 0 0 #t #t 1900 1500)))
        (check (list ng ne nd) => '(1 1 0)))
      (let-values (((ng ne nd) (ewm.eqd-protected-span-cert-next-state 0 0 0 #t #t 900 600)))
        (check (list ng ne nd) => '(1 1 0)))
      ;; Calm code span relaxes 1 -> 0 after dwell >= 1
      (let-values (((ng ne nd) (ewm.eqd-protected-span-cert-next-state 1 0 1 #t #t 900 1500)))
        (check (list ng ne nd) => '(0 0 0))))

    (test-case "EQD-5: Dual-tier speculative wave-union fidelity cap"
      ;; ZeroUlpExact strictly 0
      (check (ewm.eqd-dual-tier-spec-union-cap #t 65536 8 8 84 48 128 200) => 0)
      ;; Dual-tier Q2 active with >= 50% effective residency lifts B=4..8 cap from 14 -> 18..20!
      (check (fx>= (ewm.eqd-dual-tier-spec-union-cap #t 39322 4 8 78 48 128 200) 16) => #t)
      (check (fx>= (ewm.eqd-dual-tier-spec-union-cap #t 39322 8 8 78 48 128 200) 18) => #t)
      ;; Without Q2 (`q2-live == 0`), matches base SWU cap
      (check (ewm.eqd-dual-tier-spec-union-cap #t 39322 8 8 78 0 128 200)
             => (ewm.swu-surge-spec-union-cap #t 39322 8 8 78 128 200))
      ;; EQD-5b: Partial-Surge Row-0 floor strictly preserves ZeroUlpExact & In-RAM
      (check (ewm.eqd-surge-coalesced-root-floor-q16 #t 2 45430 8 68 128) => 65536)
      (check (ewm.eqd-surge-coalesced-root-floor-q16 #t 0 65536 8 68 128) => 65536)
      (check (ewm.eqd-surge-coalesced-root-floor-q16 #t 0 45430 8 128 128) => 65536)
      (check (ewm.eqd-surge-coalesced-root-floor-q16 #t 0 45430 8 68 128) => 39322)
      (check (ewm.eqd-surge-coalesced-root-floor-q16 #t 1 52431 8 68 128) => 45875))

    (test-case "Randomized 5000-sample PBT across EQD-1..EQD-5 invariants"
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
                 (q2?  (fx= (fxand s4 1) 0)))
            (let-values (((q4 q2) (ewm.eqd-dual-tier-surge-partition q2? smib bc nl ne tk q4k q2k)))
              (check (<= (+ (* q4 nl q4k) (* q2 nl q2k)) (* smib 1024)) => #t)
              (check (<= (+ bc q4 q2) ne) => #t)
              (when (not q2?) (check q2 => 0))
              (let-values (((q4o q2o) (ewm.eqd-dual-tier-surge-partition #f smib bc nl ne tk q4k q2k)))
                (check q2o => 0)
                (check (fx>= (fx+ q4 q2) q4o) => #t)))
            ;; EQD-5 strict ZeroUlpExact & bounds
            (let* ((B   (fx+ 1 (fxremainder s1 20)))
                   (ec  (fxremainder s2 (fx+ ne 1)))
                   (ql  (fxremainder s3 (fx+ ec 1)))
                   (uc  (ewm.eqd-dual-tier-spec-union-cap #t 39322 B tk ec ql ne 200))
                   (uex (ewm.eqd-dual-tier-spec-union-cap #t 65536 B tk ec ql ne 200)))
              (check uex => 0)
              (check (fx<= uc (fxmin 255 (fxmin ec ne))) => #t))
            (lp (fx+ i 1) s4)))))))
