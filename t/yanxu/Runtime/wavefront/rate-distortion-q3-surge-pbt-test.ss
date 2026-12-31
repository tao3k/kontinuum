;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Rate-Distortion Optimal `Q3_NU32` / `Q2_0_OPT`
;;; Elastic Surge, IEEE-754 `half2` Cubic Lloyd-Max Decode & 2-Bit Top-Tag
;;; Isolation, Single-Read Multi-Row Reuse, Calm Elastic-Surge GDN Prefix
;;; Preservation, and Zero-Thrash Retained Surge Refresh (`RDQ-1..RDQ-5`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export rate-distortion-q3-surge-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def rate-distortion-q3-surge-pbt-test
  (test-suite "Runtime.Wavefront Rate-Distortion Q3_NU32 Surge & Calm GDN Prefix PBT"
    (test-case "POO prototype composition & inherited invariants"
      (check (object? ewm.RateDistortionQ3SurgePolicy.) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. q3-nu32-cubic-half2-enabled?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. single-read-split-mrow4?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. calm-surge-gdn-prefix-preserve?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. retained-refresh-epoch-dedup?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. compact-pure-q4-fidelity?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. zero-ulp-q2-strict-isolation?) => #t)
      (check (.@ ewm.RateDistortionQ3SurgePolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "RDQ-1: Rate-distortion optimal Q4 / Q3_NU32 / Q2_0_OPT selection & budget conservation"
      ;; Compact working set: 100% pure Q4, tier = 0, comp = 0
      (let-values (((tr q4 cp) (ewm.rdq-rate-distortion-tier-partition #t #t 2266 21 30 128 8 3267 2541 1815 20)))
        (check tr => 0)
        (check q4 => 20)
        (check cp => 0))
      ;; Wide Gemma-4-26B working set under calm budget -> selects Q3_NU32 with preserved exact Q4 hot core!
      (let-values (((tr q4 cp) (ewm.rdq-rate-distortion-tier-partition #t #t 2266 21 30 128 8 3267 2541 1815 70)))
        (check tr => 1)
        (check (fx>= q4 7) => #t)
        (check (fx>= (fx+ q4 cp) 28) => #t)
        (check (fx> cp 0) => #t)
        (check (<= (* 30 (+ (* q4 3267) (* cp 2541))) (* 2266 1024)) => #t))
      ;; Wide Qwen4-35B working set (Q4_K+Q6_K=1728 KiB, Q3_NU32=1168 KiB, Q2=834 KiB) -> Q3_NU32 + Q4 hot core!
      (let-values (((tr q4 cp) (ewm.rdq-rate-distortion-tier-partition #t #t 3800 28 40 256 8 1728 1168 834 84)))
        (check tr => 1)
        (check (fx>= q4 18) => #t)
        (check (fx>= (fx+ q4 cp) 60) => #t)
        (check (<= (* 40 (+ (* q4 1728) (* cp 1168))) (* 3800 1024)) => #t))
      ;; Extreme tight budget where total resident Q3 cannot reach 85% of Q2 coverage -> automatic Q2_0_OPT fallback!
      (let-values (((tr q4 cp) (ewm.rdq-rate-distortion-tier-partition #t #t 420 4 40 256 8 1728 1650 834 120)))
        (check tr => 2)
        (check (fx> cp 0) => #t)
        (check (<= (* 40 (+ (* q4 1728) (* cp 834))) (* 420 1024)) => #t))
      ;; Randomized 2000-trial exact budget conservation & capacity ceiling sweep
      (let ((s 9001))
        (do ((i 0 (fx+ i 1))) ((fx>= i 2000))
          (set! s (%lcg s))
          (let* ((q3s? (fx> (fxmodulo s 5) 0))
                 (_    (set! s (%lcg s)))
                 (q2s? (fx> (fxmodulo s 5) 0))
                 (_    (set! s (%lcg s)))
                 (sm   (fxmodulo s 8192))
                 (_    (set! s (%lcg s)))
                 (ne   (fx+ 1 (fxmodulo s 256)))
                 (_    (set! s (%lcg s)))
                 (bc   (fxmodulo s (fx+ ne 1)))
                 (_    (set! s (%lcg s)))
                 (nl   (fx+ 1 (fxmodulo s 48)))
                 (_    (set! s (%lcg s)))
                 (tk   (fx+ 1 (fxmodulo s 16)))
                 (_    (set! s (%lcg s)))
                 (q4k  (fx+ 256 (fxmodulo s 3072)))
                 (_    (set! s (%lcg s)))
                 (q3k  (fx+ 128 (fxmodulo s q4k)))
                 (_    (set! s (%lcg s)))
                 (q2k  (fx+ 64 (fxmodulo s q3k)))
                 (_    (set! s (%lcg s)))
                 (ws   (fxmodulo s (fx+ ne 32))))
            (let-values (((tr q4 cp)
                          (ewm.rdq-rate-distortion-tier-partition q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)))
              (let ((ck (cond ((fx= tr 1) q3k) ((fx= tr 2) q2k) (else 0))))
                (check (and (fx>= tr 0) (fx<= tr 2)) => #t)
                (check (<= (+ bc q4 cp) ne) => #t)
                (check (<= (* nl (+ (* q4 q4k) (* cp ck))) (* sm 1024)) => #t)))))))

    (test-case "RDQ-2: IEEE-754 half2 Q3_NU32 magic-bias bijection, slice KiB & 2-bit tag isolation"
      (do ((c 0 (fx+ c 1))) ((fx>= c 8))
        (check (ewm.rdq-q3-half2-magic-decode-offset c) => (fx* 2 c)))
      (check (fx> (ewm.rdq-q3-slice-kib 2816 704) 0) => #t)
      (check (fx> (ewm.rdq-q3-slice-kib 2048 512) 0) => #t)
      (check (ewm.rdq-q3-slice-kib 2817 704) => 0)
      ;; ZeroUlpExact strictly forbids BOTH Q3 (tag=1) and Q2 (tag=2)!
      (check (ewm.rdq-addr-tag-admissible? #t #t 0 0 65536) => #t)
      (check (ewm.rdq-addr-tag-admissible? #t #t 1 1 65536) => #f)
      (check (ewm.rdq-addr-tag-admissible? #t #t 2 2 65536) => #f)
      ;; BoundedKl admits matched Q3 (tag=1) & Q2 (tag=2), rejects mismatched Split-GU & tag>=3
      (check (ewm.rdq-addr-tag-admissible? #t #t 1 1 42598) => #t)
      (check (ewm.rdq-addr-tag-admissible? #t #t 2 2 42598) => #t)
      (check (ewm.rdq-addr-tag-admissible? #t #t 1 2 42598) => #f)
      (check (ewm.rdq-addr-tag-admissible? #t #t 3 3 42598) => #f))

    (test-case "RDQ-3/4/5: Single-read mrow4, calm GDN prefix coherence & zero-thrash refresh"
      (check (ewm.rdq-single-read-mrow-weight-loads 0) => 0)
      (check (ewm.rdq-single-read-mrow-weight-loads 4) => 1)
      ;; Calm Elastic Surge under 'warn (bp=1, prs=0, swp=0) admits 6 MiB GDN snapshot
      (check (ewm.rdq-calm-surge-gdn-snapshot-admissible? 1 #f #t 0 0) => #t)
      ;; Fail-closed on critical, OS pressure, or swapout
      (check (ewm.rdq-calm-surge-gdn-snapshot-admissible? 2 #t #t 0 0) => #f)
      (check (ewm.rdq-calm-surge-gdn-snapshot-admissible? 1 #f #t 1 0) => #f)
      (check (ewm.rdq-calm-surge-gdn-snapshot-admissible? 1 #f #t 0 1) => #f)
      ;; Post-speculative recurrent anchor coherence recovers clean prefill prefix, fails closed on compaction
      (check (ewm.rdq-recurrent-anchor-kv-coherent? #f 0 64 #t #f 64 90) => #t)
      (check (ewm.rdq-recurrent-anchor-kv-coherent? #f 0 64 #t #t 64 90) => #f)
      (check (ewm.rdq-recurrent-anchor-kv-coherent? #f 0 65 #t #f 64 90) => #f)
      ;; Epoch deduplication & bounded per-layer replacement cap
      (check (ewm.rdq-retained-refresh-admissible? 100 100 0 0) => #f)
      (check (ewm.rdq-retained-refresh-admissible? 101 100 0 0) => #t)
      (check (ewm.rdq-retained-refresh-admissible? 101 100 1 0) => #f)
      (check (ewm.rdq-layer-replace-budget 0) => 0)
      (check (ewm.rdq-layer-replace-budget 1) => 1)
      (check (ewm.rdq-layer-replace-budget 29) => 7))))
