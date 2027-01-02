;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Calibrated Exact-Margin Pruner Surprisal Parity,
;;; Full-Pyramid Zero-Miss Resident DFlash Equivalence, Uncontaminated `tau(16)`
;;; Calibration, Unbiased `B = 16` Horizon Probe, and Resident Coalesced `tau(16)`
;;; Priors (`ZPR-1..ZPR-3`, `ZeroPingPongCalibratedPrunerAndResidentDflashLaw.lean`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export calibrated-pruner-and-resident-dflash-pbt-test)

(def (%lcg-next (st : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand st #x7FFFFF) 1103515245) 12345) #x3FFFFFFF))

(def calibrated-pruner-and-resident-dflash-pbt-test
  (test-suite "Calibrated Pruner Surprisal Parity & Zero-Miss Resident DFlash PBT"
    (test-case "POO prototype CalibratedPrunerAndResidentDflashPolicy. inherits TriTierZeroMissPyramidPolicy."
      (check (.@ ewm.CalibratedPrunerAndResidentDflashPolicy. calibrated-pruner-surprisal?) => #t)
      (check (.@ ewm.CalibratedPrunerAndResidentDflashPolicy. resident-full-pyramid-dflash?) => #t)
      (check (.@ ewm.CalibratedPrunerAndResidentDflashPolicy. uncontaminated-tau16-obs?) => #t)
      (check (.@ ewm.CalibratedPrunerAndResidentDflashPolicy. unbiased-b16-probe-enabled?) => #t)
      (check (.@ ewm.CalibratedPrunerAndResidentDflashPolicy. tri-tier-full-coverage-enabled?) => #t))

    (test-case "ZPR-1: Fail-closed invalid/tie, strictly antitone, zero false spikes for m >= 1.0 nat"
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #f 0) => 16000)
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #f 5000) => 16000)
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #t -1) => 16000)
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #t 0) => 4500)
      (check (> (ewm.zpr-pruner-calibrated-entropy-mbits #t 0) 3500) => #t)
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #t 1200) => 434)
      (check (< (ewm.zpr-pruner-calibrated-entropy-mbits #t 1200) 1950) => #t)
      (check (ewm.zpr-pruner-calibrated-entropy-mbits #t 6000) => 0)
      (check (ewm.zpr-pruner-calibrated-entropy-bits +nan.0) => 16.0)
      (check (ewm.zpr-pruner-calibrated-entropy-bits -0.5) => 16.0)
      (check (ewm.zpr-pruner-calibrated-entropy-bits 0.0) => 4.5)
      (check (fl< (ewm.zpr-pruner-calibrated-entropy-bits 1.0) 1.0) => #t)
      (let lp ((m 0))
        (when (fx< m 6500)
          (let ((h1 (ewm.zpr-pruner-calibrated-entropy-mbits #t m))
                (h2 (ewm.zpr-pruner-calibrated-entropy-mbits #t (fx+ m 17))))
            (check (fx<= h2 h1) => #t)
            (when (fx>= m 1000)
              (check (fx<= h1 562) => #t)
              (check (fx< h1 1950) => #t)
              (check (fx< h1 3500) => #t)))
          (lp (fx+ m 17)))))

    (test-case "ZPR-2: Full-Pyramid Resident DFlash Equivalence & 35B Partial-Surge Fail-Closed Safety"
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #t #f #f 2 2 10) => #t)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #f #t 0 0 0) => #f)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #t 0 0 0) => #t)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #t 1 0 0) => #t)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #t 2 0 0) => #f)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #t 0 1 0) => #f)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #t 0 0 1) => #f)
      (check (ewm.zpr-zero-miss-resident-dflash-regime? #f #t #f 0 0 0) => #f))

    (test-case "ZPR-3a..3c: Uncontaminated tau16 obs, unbiased B=16 probe, and monotone coalesced priors"
      (check (ewm.zpr-tau16-obs-valid? #f #f 8 9) => #f)
      (check (ewm.zpr-tau16-obs-valid? #f #f 8 10) => #f)
      (check (ewm.zpr-tau16-obs-valid? #t #f 16 12) => #f)
      (check (ewm.zpr-tau16-obs-valid? #f #t 16 12) => #f)
      (check (ewm.zpr-tau16-obs-valid? #f #f 16 8) => #f)
      (check (ewm.zpr-tau16-obs-valid? #f #f 16 9) => #t)
      (check (ewm.zpr-tau16-obs-valid? #f #f 16 16) => #t)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #f 2 #t 700 4 0) => #t)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #t 2 #t 700 4 0) => #f)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #f 2 #f 700 4 0) => #f)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #f 2 #t 649 4 0) => #f)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #f 2 #t 700 4 8) => #f)
      (check (ewm.zpr-wide-horizon-probe-admissible? 16 8 #f 2 #t 700 4 16) => #t)
      (let lp ((i 0) (st 1337))
        (when (fx< i 256)
          (let* ((s1  (%lcg-next st))
                 (sl? (fx= (fxand s1 1) 1))
                 (t8  (fx+ 1200 (fxmodulo (fxarithmetic-shift-right s1 1) 1400)))
                 (t16 (fx+ 2800 (fxmodulo (fxarithmetic-shift-right s1 5) 1600)))
                 (p0  (ewm.zpr-resident-coal-init-tau16-milli sl? 0 t8 t16))
                 (p1  (ewm.zpr-resident-coal-init-tau16-milli sl? 1 t8 t16))
                 (p2  (ewm.zpr-resident-coal-init-tau16-milli sl? 2 t8 t16)))
            (check (fx<= t8 p0) => #t)
            (check (fx<= p0 p1) => #t)
            (check (fx<= p1 p2) => #t)
            (check p2 => t16)
            (lp (fx+ i 1) s1)))))))
