;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Machine-Adaptive DFlash Elastic Admission,
;;; Fused-MoE K-Scaled Shannon Single-CB, Surge-Backed DFlash Fastpath,
;;; and Partial-Surge Split-Ind MTP Width Cap (`ESD-1..ESD-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export elastic-surge-dflash-and-mtp-width-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def elastic-surge-dflash-and-mtp-width-pbt-test
  (test-suite "Elastic Surge DFlash, Fused Single-CB & Partial-Surge MTP Width (ESD-1..ESD-4)"
    (test-case "POO prototype inheritance and machine-adaptive contract properties"
      (check (.@ ewm.ElasticSurgeDflashAndMtpWidthPolicy. zero-hardcoded-dflash-floor?) => #t)
      (check (.@ ewm.ElasticSurgeDflashAndMtpWidthPolicy. zero-throughput-regression?) => #t)
      (check (.@ ewm.ElasticSurgeDflashAndMtpWidthPolicy. zero-extra-alloc-replace?) => #t)
      (check (.@ ewm.ElasticSurgeDflashAndMtpWidthPolicy. zero-hardcoded-ram-floor?) => #t))

    (test-case "ESD-1: machine-adaptive DFlash admission replaces hardcoded 6144 MiB cliff"
      ;; Calm 32 GiB desktop with 3686 MiB adaptive Base Floor admits 384 MiB DFlash!
      (check (ewm.esd-dflash-load-admissible? #t 32768 10240 3686 384 0 0) => #t)
      ;; Fails closed under OS pressure, swapout, ceiling overflow, or low avail headroom
      (check (ewm.esd-dflash-load-admissible? #t 32768 10240 3686 384 1 0) => #f)
      (check (ewm.esd-dflash-load-admissible? #t 32768 10240 3686 384 0 1) => #f)
      (check (ewm.esd-dflash-load-admissible? #t 32768 10240 21200 384 0 0) => #f)
      (check (ewm.esd-dflash-load-admissible? #t 32768 3500 3686 384 0 0) => #f)
      (check (ewm.esd-dflash-load-admissible? #f 32768 10240 3686 384 0 0) => #f))

    (test-case "ESD-2: Fused-MoE K-scaled Shannon working-set Single-CB closes 25% cliff"
      ;; 8 Base + 22 Surge = 30/128 (23.4% < 25%) admitted for B=1 and B=8 coalesced 1-CB
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #f #t 1 16 0 22 30 128 8) => #t)
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #f #t 8 16 0 22 30 128 8) => #t)
      ;; Rejects prefill (B > 16), recurrent, closed, cooldown, and contracted Surge
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #f #t 17 32 0 22 30 128 8) => #f)
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #t #t 8 16 0 22 30 128 8) => #f)
      (check (ewm.esd-fused-surge-single-cb-admissible? #t #f #t 8 16 0 22 30 128 8) => #f)
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #f #t 8 16 1 22 30 128 8) => #f)
      (check (ewm.esd-fused-surge-single-cb-admissible? #f #f #t 8 16 0 0 30 128 8) => #f))

    (test-case "ESD-3: Surge-backed DFlash fastpath admits calm Surge and fails closed on contract/pressure"
      (check (ewm.esd-surge-dflash-fastpath-admissible? #t #f #f 2 5 0 0 128 8) => #t)
      (check (ewm.esd-surge-dflash-fastpath-admissible? #f #t #t 0 0 22 30 128 8) => #t)
      (check (ewm.esd-surge-dflash-fastpath-admissible? #f #t #t 0 0 0 30 128 8) => #f)
      (check (ewm.esd-surge-dflash-fastpath-admissible? #f #t #t 1 0 22 30 128 8) => #f)
      (check (ewm.esd-surge-dflash-fastpath-admissible? #f #t #t 0 1 22 30 128 8) => #f)
      (check (ewm.esd-surge-dflash-fastpath-admissible? #f #t #f 0 0 22 30 128 8) => #f))

    (test-case "ESD-4: partial-Surge Split-Ind locks B=2 (rollout=1) and preserves calm EWMA"
      ;; 34/256 (13.3% < 25%) locks rollout to 1 (B=2 44ms 1-CB) instead of B=3 thrash
      (check (ewm.esd-surge-mtp-rollout-cap #t #t 2 2 26 34 256) => 1)
      ;; >= 25% residency (64/256) preserves B=3 exploration
      (check (ewm.esd-surge-mtp-rollout-cap #t #t 2 1 56 64 256) => 2)
      ;; In-RAM stays untouched
      (check (ewm.esd-surge-mtp-rollout-cap #f #t 2 3 0 256 256) => 3)
      ;; Cross-turn EWMA retention resets strictly on recal, pressure, or swapout
      (check (ewm.esd-mtp-preserve-ewma-on-begin-turn? #t #f 0 0) => #t)
      (check (ewm.esd-mtp-preserve-ewma-on-begin-turn? #t #t 0 0) => #f)
      (check (ewm.esd-mtp-preserve-ewma-on-begin-turn? #t #f 1 0) => #f)
      (check (ewm.esd-mtp-preserve-ewma-on-begin-turn? #t #f 0 1) => #f)
      (check (ewm.esd-mtp-preserve-ewma-on-begin-turn? #f #f 0 0) => #f))

    (test-case "ESD-5: K-scaled Shannon working-set Surge slot target prevents Turn-1 starvation"
      (check (ewm.esd-surge-working-set-slot-target 30 8 128 8 7) => 24)
      (check (ewm.esd-surge-working-set-slot-target 32 8 256 8 10) => 32)
      (check (ewm.esd-surge-working-set-slot-target 30 8 128 8 0) => 0)
      (check (ewm.esd-surge-working-set-slot-target 0 8 128 8 7) => 0)
      (check (ewm.esd-surge-working-set-slot-target 20 8 128 8 7) => 20))

    (test-case "Randomized property checks (500 trials): monotonicity, ceiling, fail-closed"
      (let lp ((i 0) (st 20261231))
        (when (fx< i 500)
          (let* ((s1 (%lcg st)) (s2 (%lcg s1)) (s3 (%lcg s2)) (s4 (%lcg s3))
                 (tr (fx+ 4096 (fx* 1024 (fxmodulo s1 64))))
                 (av (fxmodulo s2 (fx+ tr 1)))
                 (bf (fxmodulo s3 (fx+ tr 1)))
                 (df (fx+ 64 (fxmodulo s4 1024)))
                 (ok (ewm.esd-dflash-load-admissible? #t tr av bf df 0 0)))
            (when ok
              (check (<= (+ bf df) (quotient (* tr 65) 100)) => #t)
              (check (<= (+ df (quotient (* tr 10) 100)) av) => #t)
              (check (ewm.esd-dflash-load-admissible? #t tr (fx+ av 512) bf df 0 0) => #t))
            (check (ewm.esd-dflash-load-admissible? #t tr av bf df 1 0) => #f)
            (check (ewm.esd-dflash-load-admissible? #t tr av bf df 0 1) => #f)
            (let* ((ne (fx+ 16 (fxmodulo s1 241)))
                   (sl (fx+ 1 (fxmodulo s2 64)))
                   (ef (fxmin ne (fx+ sl (fxmodulo s3 64)))))
              (when (< (* ef 100) (* ne 25))
                (check (fx<= (ewm.esd-surge-mtp-rollout-cap #t #t 2 2 sl ef ne) 1) => #t)))
            (let* ((sc (fxmodulo s1 128))
                   (bc (fxmodulo s2 32))
                   (ne (fx+ 16 (fxmodulo s3 241)))
                   (tk (fx+ 1 (fxmodulo s4 12)))
                   (ob (fxmodulo s2 64))
                   (tg (ewm.esd-surge-working-set-slot-target sc bc ne tk ob)))
              (check (fx<= tg sc) => #t)
              (when (or (fx= sc 0) (fx= ob 0))
                (check tg => 0))
              (when (and (fx> ob 0) (<= (quotient (+ (* ne 25) 99) 100) (+ bc sc)))
                (check (<= (quotient (+ (* ne 25) 99) 100) (+ bc tg)) => #t)))
            (lp (fx+ i 1) s4)))))))
