;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Strict Entropy-Monotone ZeroUlpExact Relaxation,
;;; Asymmetric Root-Exact Fast 2->1 Recovery, Certificate-Consistent Shortlist
;;; B=1 Baseline Calibration, and Shortlist-Aware Double-Monotone Tau Priors
;;; (`MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean` Theorems 1-18).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter)

(export monotone-cert-relax-shortlist-t1-and-tau-prior-pbt-test)

(def monotone-cert-relax-shortlist-t1-and-tau-prior-pbt-test
  (test-suite "monotone-cert-relax-shortlist-t1-and-tau-prior"

    (test-case "Theorem 1-3: Dead-zone refutation and strict entropy monotonicity"
      ;; Former dead zone (750, 1000] under ZeroUlpExact (rank 2) MUST be admissible
      (for-each
        (lambda (h)
          (check (std-decoding-cert-relax-h-admissible? 2 h) => #t))
        '(0 400 750 751 850 950 1000 1500 3250))
      (check (std-decoding-cert-relax-h-admissible? 2 3251) => #f)
      ;; ArgmaxInvariant (rank 1) strictly keeps h + 250 <= 1000 (h <= 750)
      (check (std-decoding-cert-relax-h-admissible? 1 750) => #t)
      (check (std-decoding-cert-relax-h-admissible? 1 751) => #f)
      (check (std-decoding-cert-relax-h-admissible? 1 900) => #f)
      ;; Non-asymmetric stream-next-cert-state advances dwell in (750, 1000] when c=2
      (let-values (((g1 e1 d1) (stream-next-cert-state 2 0 2 0 #f #t 850 600)))
        (check g1 => 2) (check e1 => 2) (check d1 => 1))
      (let-values (((g2 e2 d2) (stream-next-cert-state 2 0 2 2 #f #t 850 600)))
        (check g2 => 1) (check e2 => 1) (check d2 => 0)))

    (test-case "Theorem 4-9: Asymmetric fast 2->1 recovery and fail-closed safety"
      (check (std-decoding-cert-relax-dwell-threshold #t 2) => 1)
      (check (std-decoding-cert-relax-dwell-threshold #t 1) => 2)
      (check (std-decoding-cert-relax-dwell-threshold #f 2) => 2)
      ;; Asymmetric prose in (750, 1000] relaxes 2 -> 1 in 1 confirmation wave
      (let-values (((g0 e0 d0) (asymmetric-stream-next-cert-state #t 2 0 2 0 #f #t 850 600)))
        (check g0 => 2) (check e0 => 2) (check d0 => 1)
        (let-values (((g1 e1 d1) (asymmetric-stream-next-cert-state #t g0 0 2 d0 #f #t 900 600)))
          (check g1 => 1) (check e1 => 1) (check d1 => 0)))
      ;; Asymmetric protected span in (750, 1000] relaxes 2 -> 1 when margin >= 1000
      (let-values (((g0 e0 d0) (asymmetric-root-exact-span-next-cert-state #t 2 0 2 0 #t #t 850 1200)))
        (check g0 => 2) (check e0 => 2) (check d0 => 1)
        (let-values (((g1 e1 d1) (asymmetric-root-exact-span-next-cert-state #t g0 0 2 d0 #t #t 950 1200)))
          (check g1 => 1) (check e1 => 1) (check d1 => 0)))
      ;; 1 -> 0 strictly keeps 2-wave dwell and h <= 750
      (let-values (((g e d) (asymmetric-stream-next-cert-state #t 1 0 2 1 #f #t 850 600)))
        (check g => 1) (check e => 1) (check d => 0))
      (let-values (((g e d) (asymmetric-stream-next-cert-state #t 1 0 2 1 #f #t 500 600)))
        (check g => 1) (check e => 1) (check d => 2))
      ;; Stale sensor / high entropy / caller floor strictly fail-closed
      (let-values (((g e d) (asymmetric-stream-next-cert-state #t 0 0 2 5 #f #f 400 1500)))
        (check e => 2) (check d => 0))
      (let-values (((g e d) (asymmetric-stream-next-cert-state #t 0 0 2 5 #f #t 3600 1500)))
        (check e => 2) (check d => 0))
      (let-values (((g e d) (asymmetric-stream-next-cert-state #t 2 2 2 5 #f #t 500 1500)))
        (check e => 2)))

    (test-case "Theorem 10-14: Certificate-consistent shortlist B=1 t1 calibration"
      ;; Cold waves always skip
      (check (dflash-b1-t1-calibration-mode #t #t #t #f 0) => 'skip)
      (check (dflash-b1-t1-calibration-mode #t #f #f #f 0) => 'skip)
      ;; Non-shortlist / Over-RAM models preserve exact legacy parity
      (check (dflash-b1-t1-calibration-mode #f #f #f #f 0) => 'seed)
      (check (dflash-b1-t1-calibration-mode #f #f #f #f 3) => 'ewma)
      ;; Shortlist-capable: ZeroUlpExact full-vocab B=1 skips once calibrated (obs > 0)
      (check (dflash-b1-t1-calibration-mode #f #t #f #f 0) => 'seed)
      (check (dflash-b1-t1-calibration-mode #f #t #f #f 1) => 'skip)
      (check (dflash-b1-t1-calibration-mode #f #t #f #t 5) => 'skip)
      ;; First warm shortlist B=1 snaps immediately even after ZeroUlpExact bootstrap
      (check (dflash-b1-t1-calibration-mode #f #t #t #f 1) => 'seed)
      (check (dflash-b1-t1-calibration-mode #f #t #t #t 2) => 'ewma)
      ;; Stateful governor seed-t1! snaps directly without EWMA lag
      (let ((gov (create-entropy-tree-governor 2380000000.0 #t #f)))
        (entropy-governor-calibrate-t1! gov 24.6)
        (check (fl< (flabs (fl- (entropy-tree-governor-t1-ms-ewma gov) 24.6)) 1e-6) => #t)
        (entropy-governor-seed-t1! gov 16.5)
        (check (fl< (flabs (fl- (entropy-tree-governor-t1-ms-ewma gov) 16.5)) 1e-6) => #t)
        (check (fx>= (entropy-tree-governor-t1-obs-count gov) 2) => #t)))

    (test-case "Theorem 15-18: Shortlist-aware double-monotone tau priors and 4->8 quantum fill"
      ;; Legacy 4-arg parity
      (check (fl< (flabs (fl- (dflash-init-tau-for-regime #t #t 0 8) 1.65)) 1e-6) => #t)
      (check (fl< (flabs (fl- (dflash-init-tau-for-regime #t #t 0 8 #f) 1.65)) 1e-6) => #t)
      ;; Double monotonicity across widths and lanes for both regimes
      (for-each
        (lambda (sl?)
          (for-each
            (lambda (lane)
              (let ((t2  (dflash-init-tau-for-regime #t #t lane 2 sl?))
                    (t4  (dflash-init-tau-for-regime #t #t lane 4 sl?))
                    (t8  (dflash-init-tau-for-regime #t #t lane 8 sl?))
                    (t16 (dflash-init-tau-for-regime #t #t lane 16 sl?)))
                (check (fl<= t2 t4) => #t)
                (check (fl<= t4 t8) => #t)
                (check (fl<= t8 t16) => #t)))
            '(0 1 2))
          (for-each
            (lambda (w)
              (check (fl<= (dflash-init-tau-for-regime #t #t 0 w sl?)
                           (dflash-init-tau-for-regime #t #t 1 w sl?)) => #t)
              (check (fl<= (dflash-init-tau-for-regime #t #t 1 w sl?)
                           (dflash-init-tau-for-regime #t #t 2 w sl?)) => #t))
            '(2 4 8 16)))
        '(#f #t))
      ;; Strict shortlist dominance & 4->8 quantum fill admission on lanes 0 and 1
      (for-each
        (lambda (lane)
          (for-each
            (lambda (w)
              (check (fx<= (std-decoding-inram-coal-init-tau-milli #f lane w)
                           (std-decoding-inram-coal-init-tau-milli #t lane w)) => #t))
            '(2 4 8 16)))
        '(0 1 2))
      (check (<= (* (std-decoding-inram-coal-init-tau-milli #t 0 8) 10000)
                 (* (std-decoding-inram-coal-init-tau-milli #t 0 4) +std-decoding-quantum-4to8-max-bps+)) => #t)
      (check (<= (* (std-decoding-inram-coal-init-tau-milli #t 1 8) 10000)
                 (* (std-decoding-inram-coal-init-tau-milli #t 1 4) +std-decoding-quantum-4to8-max-bps+)) => #t)
      ;; Yuanxu Std.Decoding SSOT exports & POO prototypes wired
      (let ((ex (.@ (.@ Decoding core) exports)))
        (check (procedure? (.@ ex cert-relax-dwell)) => #t)
        (check (procedure? (.@ ex cert-relax-h-admit?)) => #t)
        (check (procedure? (.@ ex b1-t1-cal-mode)) => #t)
        (check (procedure? (.@ ex inram-coal-init-tau)) => #t)))))
