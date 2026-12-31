;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Tri-Tier Zero-Miss Rate-Distortion Residency Pyramid
;;; (`Q4 + Q3_NU32 + Q2_0_OPT`), Row-0 Sanctity & `B=16` Mode-A 1-CB, K-Major
;;; SIMDGROUP MMA `Q3/Q2` Coalesced Dispatch, Live HTTP `.kdfl` DFlash Attach,
;;; and LUMI `FR-Spec 88K` Prewarm Parity (`TTP-1..TTP-5`).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
                 emit-graph-batch-core-ast))

(export tri-tier-zero-miss-pyramid-mma-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (def hn (string-length hay))
  (def nn (string-length needle))
  (let lp ((i 0))
    (cond
      ((fx> (fx+ i nn) hn) #f)
      ((let cmp ((j 0))
         (cond ((fx>= j nn) #t)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (cmp (fx1+ j)))
               (else #f))) #t)
      (else (lp (fx1+ i))))))

(def tri-tier-zero-miss-pyramid-mma-pbt-test
  (test-suite "Runtime.Wavefront Tri-Tier Zero-Miss Pyramid, K-Major Q3/Q2 MMA & P4 PBT"
    (test-case "POO prototype composition & inherited invariants"
      (check (object? ewm.TriTierZeroMissPyramidPolicy.) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. tri-tier-full-coverage-enabled?) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. q3q2-kmajor-mma-enabled?) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. live-http-kdfl-attach-enabled?) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. lumi-shortlist-prewarm-parity?) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. zero-ulp-q2-strict-isolation?) => #t)
      (check (.@ ewm.TriTierZeroMissPyramidPolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "TTP-1: Calm hardware-adaptive convex Q3-first Tri-Tier 100% pyramid & strict conservation"
      ;; Gemma-4-26B on 32 GiB calm UMA (avail=12.8 GiB, base-floor=3.6 GiB, base-cap=12):
      ;; targets full 100% Q3_NU32 (`0` Q2_0_OPT!) within 70% avail = 8960 MiB!
      (def b26 (ewm.ttp-pyramid-surge-budget-mib #t #t 32768 12800 3604 4552 12 30 128 3267 1815 0 0))
      (check (fx>= b26 8635) => #t)
      (check (fx<= b26 8960) => #t) ;; <= 70% of post-base 12800 MiB avail
      (let-values (((q4 q3 q2) (ewm.ttp-tri-tier-pyramid-partition #t #t b26 12 30 128 8 3267 2541 1815 116)))
        (check (fx+ 12 (fx+ q4 (fx+ q3 q2))) => 128)
        (check q2 => 0) ;; Convex optimality: ZERO Q2_0_OPT when full Q3_NU32 fits!
        (check (fx> q3 0) => #t)
        (check (<= (* 30 (+ (* q4 3267) (* q3 2541) (* q2 1815))) (* b26 1024)) => #t)
        (check (ewm.ttp-tier-swap-preserves-full-coverage? 12 q4 q3 q2 128) => #t))
      ;; Mildly busy UMA (`avail=11500 -> 70%=8050 MiB`): bounded <=25% Q2 cold tail + >=75% Q3!
      (def b26m (ewm.ttp-pyramid-surge-budget-mib #t #t 32768 11500 3604 4552 12 30 128 3267 1815 0 0))
      (check (fx<= b26m 8050) => #t)
      (let-values (((q4 q3 q2) (ewm.ttp-tri-tier-pyramid-partition #t #t b26m 12 30 128 8 3267 2541 1815 116)))
        (check (fx+ 12 (fx+ q4 (fx+ q3 q2))) => 128)
        (check q4 => 0)
        (check (<= (* 4 q2) 116) => #t))
      ;; Fail-closed under any OS pressure or swapout activity
      (check (ewm.ttp-pyramid-surge-budget-mib #t #t 32768 12800 3604 4552 12 30 128 3267 1815 1 0) => 4552)
      (check (ewm.ttp-pyramid-surge-budget-mib #t #t 32768 12800 3604 4552 12 30 128 3267 1815 0 1) => 4552)
      ;; Tight 16 GiB host: degrades cleanly to base surge without destructive >25% Q2
      (def b16 (ewm.ttp-pyramid-surge-budget-mib #t #t 16384 8192 3686 1024 16 30 128 3267 1815 0 0))
      (check b16 => 1024)
      ;; Randomized 2000-trial exact budget conservation & convex Q3-first sweep
      (def s 4242)
      (do ((i 0 (fx1+ i))) ((fx>= i 2000))
        (set! s (%lcg s))
        (def q3s? (fx> (fxmodulo s 5) 0))
        (set! s (%lcg s))
        (def q2s? (fx> (fxmodulo s 5) 0))
        (set! s (%lcg s))
        (def sm   (fx* 256 (fxmodulo s 48)))
        (set! s (%lcg s))
        (def bc   (fxmodulo s 32))
        (set! s (%lcg s))
        (def nl   (fx1+ (fxmodulo s 40)))
        (set! s (%lcg s))
        (def ne   (fx+ bc (fx1+ (fxmodulo s 140))))
        (set! s (%lcg s))
        (def tk   (fx1+ (fxmodulo s 16)))
        (set! s (%lcg s))
        (def q2k  (fx+ 64 (fxmodulo s 2048)))
        (set! s (%lcg s))
        (def q3k  (fx+ q2k (fx1+ (fxmodulo s 1024))))
        (set! s (%lcg s))
        (def q4k  (fx+ q3k (fx1+ (fxmodulo s 2048))))
        (set! s (%lcg s))
        (def ws   (fxmodulo s 160))
        (let-values (((q4 q3 q2) (ewm.ttp-tri-tier-pyramid-partition q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)))
          (check (<= (+ bc q4 q3 q2) ne) => #t)
          (check (<= (* nl (+ (* q4 q4k) (* q3 q3k) (* q2 q2k))) (* sm 1024)) => #t)
          (when (and q3s? (> ws 0) (>= (* sm 1024) (* (- ne bc) nl q3k)))
            (check (= (+ bc q4 q3) ne) => #t)
            (check q2 => 0)))))

    (test-case "TTP-2: Full-Pyramid Row-0 Sanctity, B<=16 Mode-A 1-CB & tight entropy u-cap"
      ;; Full pyramid restores exact Row-0 floor = 65536 across B = 2..16 under BoundedKL
      (check (ewm.ttp-row0-root-floor-q16 #t 0 32768 8 128 128) => 65536)
      (check (ewm.ttp-row0-root-floor-q16 #t 0 32768 16 128 128) => 65536)
      ;; ZeroUlpExact always keeps 65536
      (check (ewm.ttp-row0-root-floor-q16 #t 2 65536 8 64 128) => 65536)
      ;; Mode-A 1-CB admitted up to B=16 on full pyramid, rejected for B>16
      (check (ewm.ttp-mode-a-full-single-cb-admissible? 128 128 128 #t #t 16 0) => #t)
      (check (ewm.ttp-mode-a-full-single-cb-admissible? 128 128 128 #t #t 17 5) => #f)
      ;; Partial pyramid still respects B<=8 gate
      (check (ewm.ttp-mode-a-full-single-cb-admissible? 80 80 128 #t #t 12 3) => #f)
      (check (ewm.ttp-mode-a-full-single-cb-admissible? 80 80 128 #t #t 8 1) => #t)
      ;; Full pyramid uses tight entropy union cap (<= 24 on B=8 K=8) instead of bloated 28
      (def u-full (ewm.ttp-tri-tier-spec-union-cap #t 32768 8 8 128 128 96 128 35))
      (check (and (fx> u-full 0) (fx<= u-full 24)) => #t))

    (test-case "TTP-3: K-Major SIMDGROUP MMA Q3/Q2 admissibility, weight reads & MSL emission"
      (check (ewm.ttp-q3q2-kmajor-mma-admissible? 8 2816 704) => #t)
      (check (ewm.ttp-q3q2-kmajor-mma-admissible? 16 2816 704) => #t)
      (check (ewm.ttp-q3q2-kmajor-mma-admissible? 1 2816 704) => #f)
      (check (ewm.ttp-q3q2-kmajor-mma-admissible? 17 2816 704) => #f)
      (check (ewm.ttp-q3q2-kmajor-mma-admissible? 8 2816 700) => #f)
      (do ((c 1 (fx1+ c))) ((fx> c 16))
        (check (ewm.ttp-q3q2-mma-weight-reads c) => 1))
      (check (ewm.ttp-q3q2-mma-weight-reads 0) => 0)
      (def msl (render-msl-ast (cons 'msl-unit (emit-graph-batch-core-ast))))
      (check (%str-contains? msl "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q3q2") => #t)
      (check (%str-contains? msl "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q3q2") => #t)
      (check (%str-contains? msl "mg_moe_gu_ind_coal_cold_q3q2") => #t)
      (check (%str-contains? msl "mg_moe_down_ind_coal_cold_q3q2") => #t))

    (test-case "TTP-4: Live HTTP immediate .kdfl attach & LUMI FR-Spec 88K prewarm parity"
      (check (ewm.ttp-live-http-dflash-attach-admissible? #f #t #t #t 0 0) => #t)
      ;; Already active, missing .kdfl, or OS pressure -> fail-closed
      (check (ewm.ttp-live-http-dflash-attach-admissible? #t #t #t #t 0 0) => #f)
      (check (ewm.ttp-live-http-dflash-attach-admissible? #f #t #f #t 0 0) => #f)
      (check (ewm.ttp-live-http-dflash-attach-admissible? #f #t #t #t 1 0) => #f)
      ;; LUMI surge-coal-ready? admitted for FR-Spec 88K shortlist prewarm under calm UMA
      (check (ewm.ttp-lumi-shortlist-prewarm-admissible? #f #t #f #t 88000 262144 0 0) => #t)
      (check (ewm.ttp-lumi-shortlist-prewarm-admissible? #t #f #f #t 88000 262144 0 0) => #t)
      ;; Yielded, tiny shortlist (< V/3), or pressure -> fail-closed
      (check (ewm.ttp-lumi-shortlist-prewarm-admissible? #f #t #t #t 88000 262144 0 0) => #f)
      (check (ewm.ttp-lumi-shortlist-prewarm-admissible? #f #t #f #t 16000 262144 0 0) => #f)
      (check (ewm.ttp-lumi-shortlist-prewarm-admissible? #f #t #f #t 88000 262144 1 0) => #f))))
