;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for Calm-Entry Backoff Sanctity, Dual-Sensor
;;; Non-Polluting Poll Ordering, Fused-Tail Tap Prefill Isolation, Roofline Survivor
;;; Pruner Gate, & Calibrated Resident Sunk-Cost `B = 2` Dominance (`EBC-1..EBC-4`).

(import :std/test
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
                 dflash-ebc-calm-backoff-wakeup-admissible?
                 dflash-ebc-tap-prefill-pending-admissible?
                 dflash-ebc-calibrated-sunk-cost-b2-admissible?))

(export entropy-backoff-sanctity-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def entropy-backoff-sanctity-pbt-test
  (test-suite "Entropy Backoff Sanctity, Dual-Sensor Parity & Pruner Coherence (EBC-1..EBC-4)"
    (test-case "POO prototype contract inherits PyramidConservingSwapPolicy."
      (let ((pol ewm.EntropyBackoffSanctityPolicy.))
        (check (.@ pol calm-backoff-sanctity?) => #t)
        (check (.@ pol dual-sensor-pruner-first?) => #t)
        (check (.@ pol fused-tail-tap-prefill-guard?) => #t)
        (check (.@ pol roofline-survivor-pruner-gate?) => #t)
        (check (.@ pol calibrated-sunk-cost-b2?) => #t)
        (check (.@ pol bijective-t1-q3-swap?) => #t)
        (check (.@ pol b-monotone-spec-union-cap?) => #t)))

    (test-case "EBC-1: Calm-entry backoff never cancels pause; genuine entropy drops wake"
      ;; Exact silicon counterexample (T2 w17 -> w18: bh=280 <= 900, lh=240)
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 3 3 #t 240 280) => #f)
      (check (dflash-ebc-calm-backoff-wakeup-admissible? 6 6 #t 170 240) => #f)
      ;; Marginal non-drop (< 250 mbits) stays paused
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 3 3 #t 850 950) => #f)
      ;; Genuine high-entropy spike -> calm transition wakes cleanly
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 3 3 #t 400 1500) => #t)
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 6 6 #t 500 1200) => #t)
      ;; Zero pause or invalid entropy never wakes
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 0 3 #t 400 1500) => #f)
      (check (ewm.ebc-calm-backoff-wakeup-admissible? 3 3 #f 400 1500) => #f)
      ;; EBC-1b: Bounded short pause (2 -> 3, never 6/12 sleep!)
      (check (ewm.ebc-resident-backoff-emit-pause #f 5 6) => 0)
      (check (ewm.ebc-resident-backoff-emit-pause #t 0 0) => 0)
      (check (ewm.ebc-resident-backoff-emit-pause #t 1 0) => 2)
      (check (ewm.ebc-resident-backoff-emit-pause #t 1 2) => 3)
      (check (ewm.ebc-resident-backoff-emit-pause #t 1 6) => 3)
      ;; 2000-sample randomized invariant check
      (let lp ((i 0) (st 9001))
        (when (fx< i 2000)
          (let* ((s1 (%lcg st)) (pr (fxmodulo s1 16))
                 (s2 (%lcg s1)) (bc (fxmodulo s2 16))
                 (s3 (%lcg s2)) (lv? (fx= (fxmodulo s3 2) 1))
                 (s4 (%lcg s3)) (lh (fxmodulo s4 3000))
                 (s5 (%lcg s4)) (bh (fxmodulo s5 3000))
                 (cap (ewm.ebc-wakeup-h-cap-mbits bc))
                 (w   (ewm.ebc-calm-backoff-wakeup-admissible? pr bc lv? lh bh)))
            (when (or (fx= pr 0) (not lv?) (fx<= bh cap))
              (check w => #f))
            (when w
              (check (fx> bh cap) => #t)
              (check (fx<= lh cap) => #t)
              (check (<= (+ lh 250) bh) => #t))
            (lp (fx+ i 1) s5)))))

    (test-case "EBC-2a/2b: Dual-sensor pruner-first poll & fused-tail tap prefill guard"
      ;; Pruner fresh wave -> 2 (never falsely polls logit-sensor!)
      (check (ewm.ebc-dual-sensor-poll-source #t #t 5 4) => 2)
      ;; Normal op-20 wave (pruner nonce unchanged) -> 1 (fail-closed logit-sensor!)
      (check (ewm.ebc-dual-sensor-poll-source #t #t 5 5) => 1)
      (check (ewm.ebc-dual-sensor-poll-source #t #f 0 0) => 1)
      ;; Neither sensor -> 0
      (check (ewm.ebc-dual-sensor-poll-source #f #f 0 0) => 0)
      (check (ewm.ebc-dual-sensor-poll-source #f #t 5 5) => 0)
      ;; Fused-tail pruner decode (`run-lm? = #f, B = 1, fused-tail? = #t`) NEVER sets prefill pending
      (check (ewm.ebc-tap-prefill-pending-admissible? #f 1 #t) => #f)
      (check (dflash-ebc-tap-prefill-pending-admissible? #f 1 #t) => #f)
      ;; Genuine prefill (`run-lm? = #f, B = 32, fused-tail? = #f`) sets prefill pending
      (check (ewm.ebc-tap-prefill-pending-admissible? #f 32 #f) => #t)
      ;; Normal op-20 decode (`run-lm? = #t`) never sets prefill pending
      (check (ewm.ebc-tap-prefill-pending-admissible? #t 8 #f) => #f))

    (test-case "EBC-3: Vocab-proportional roofline survivor gate rejects 15K-44K blowups"
      ;; 262K vocab: max roofline survivors = 4096; 256 admitted, 15515/21574/44437 rejected!
      (check (ewm.ebc-pruner-max-roofline-survivors 262144) => 4096)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 256 262144) => #t)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 4096 262144) => #t)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 15515 262144) => #f)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 44437 262144) => #f)
      ;; Overflow flag always rejected
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #t 128 262144) => #f)
      ;; Small vocab floor preserved at 1024
      (check (ewm.ebc-pruner-max-roofline-survivors 32768) => 1024)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 1024 32768) => #t)
      (check (ewm.ebc-pruner-roofline-survivor-admissible? #f 1025 32768) => #f))

    (test-case "EBC-4: Calibrated resident sunk-cost B=2 dominance subsumes ACP-4 and stays fail-closed"
      ;; Silicon witnesses (T3 w9 / T4 w38)
      (check (ewm.ebc-calibrated-sunk-cost-b2-admissible? #t #t 8 260 78958 1280 220) => #t)
      (check (dflash-ebc-calibrated-sunk-cost-b2-admissible? #t #t 8 260 78958 1280 220) => #t)
      ;; Noisy p1 < 200 strictly rejected even at max 1.25x calibration
      (check (ewm.ebc-calibrated-sunk-cost-b2-admissible? #t #t 8 199 81920 1100 220) => #f)
      ;; Fail-closed on Over-RAM (`resident-zero-miss? = #f`)
      (check (ewm.ebc-calibrated-sunk-cost-b2-admissible? #f #t 8 260 78958 1280 220) => #f)
      ;; Downward calibration (0.50x) strictly respected
      (check (ewm.ebc-calibrated-sunk-cost-b2-admissible? #t #t 8 280 32768 1200 200) => #f)
      ;; Conservative extension of ACP-4 at neutral calibration (65536)
      (let lp ((i 0) (st 7711))
        (when (fx< i 2000)
          (let* ((s1 (%lcg st)) (aw (fx+ 2 (fxmodulo s1 15)))
                 (s2 (%lcg s1)) (p1 (fx+ 300 (fxmodulo s2 701)))
                 (s3 (%lcg s2)) (t2 (fx+ 1000 (fxmodulo s3 600)))
                 (s4 (%lcg s3)) (co (fxmodulo s4 1200)))
            (when (ewm.acp-sunk-cost-b2-admissible? #t #t aw p1 t2 co)
              (check (ewm.ebc-calibrated-sunk-cost-b2-admissible? #t #t aw p1 65536 t2 co) => #t))
            (lp (fx+ i 1) s4)))))))
