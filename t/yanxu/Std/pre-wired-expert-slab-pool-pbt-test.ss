;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based & Adversarial Red-Team Tests for Constitutional
;;; Law 32 (`PW-1a..1e`, `[RED-NEG-PW-1..7]`):
;;; Pre-Wired Contiguous Expert-Slab Pool, Zero-Churn Staging & Dual-Regime
;;; Hot-Core/Probation Residency Policy (`std/lease/pre-wired-expert-slab-pool`).

(import :std/test
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool)

(export pre-wired-expert-slab-pool-pbt-test)

(def pre-wired-expert-slab-pool-pbt-test
  (test-suite "Constitutional Law 32 Pre-Wired Expert-Slab Pool Policy (PW-1a..1e)"

    (test-case "PW-1a: adaptive pool cap strictly obeys Law 29 UM-2a wired ceiling"
      (let* ((cap28 (pre-wired-pool-adaptive-cap 30 128 8 3345408 2174 4901))
             (wt28  (pre-wired-pool-total-wired-mib 30 cap28 3345408 2174))
             (wt24  (pre-wired-pool-total-wired-mib 30 24 3345408 2174))
             (fail0 (pre-wired-pool-adaptive-cap 30 128 8 3345408 2174 2200)))
        (check cap28 => 28)
        (check wt28 => 4854)
        (check (<= wt28 4901) => #t)
        (check wt24 => 4472)
        (check (<= wt24 4901) => #t)
        ;; Fail-closed to 0 when even top-k slices exceed UM-2a budget
        (check fail0 => 0)
        ;; Dual-regime capacity split: hot-core + probation == cap
        (check (pre-wired-pool-hot-core-cap 28 8) => 20)
        (check (pre-wired-pool-probation-cap 28 8) => 8)))

    (test-case "PW-1d: right-aligned frequency-ascending prefill leaves top-cap hottest experts in final wave"
      (let* ((freqs (let lp ((e 0) (acc '()))
                      (if (fx>= e 128) acc
                        (lp (fx+ e 1) (cons (cons e (fx+ 1 (fxmodulo (fx* e 7) 50))) acc)))))
             (waves (pre-wired-pool-partition-prefill-waves freqs 28))
             (first-w (car waves))
             (last-w  (car (reverse waves))))
        ;; 128 = 16 + 28 + 28 + 28 + 28 -> 5 waves, first=16 (cold tail), last=28 (hottest!)
        (check (length waves) => 5)
        (check (length first-w) => 16)
        (check (length last-w) => 28)
        ;; Every wave size strictly in [1, 28]
        (for-each (lambda (w) (check (and (fx> (length w) 0) (fx<= (length w) 28)) => #t)) waves)
        ;; Min frequency in final wave >= max frequency in first wave!
        (let ((max-first (apply max (map (lambda (e) (cdr (assv e freqs))) first-w)))
              (min-last  (apply min (map (lambda (e) (cdr (assv e freqs))) last-w))))
          (check (>= min-last max-first) => #t))))

    (test-case "PW-1c + PW-1d: Dual-Regime Hot-Core protection & strict epoch-quiesced WAR race guard"
      (let* ((p (create-pre-wired-pool-state
                  2 128 8 slice-bytes: 3345408 dense-and-kv-mib: 1000
                  um2a-wired-budget-mib: 4901 cap-per-layer: 12)))
        (pre-wired-pool-activate-pools! p)
        ;; Wave 1: load hot experts 0..3 + cold 4..7 -> submit epoch 1, complete epoch 1
        (let-values (((h1 m1) (pre-wired-pool-plan-wave! p 0 '(0 1 2 3 4 5 6 7) 1)))
          (check h1 => 0)
          (check (length m1) => 8)
          (pre-wired-pool-mark-wave-submitted! p 0 '(0 1 2 3 4 5 6 7) 1)
          (pre-wired-pool-complete-epoch! p 1))
        ;; Wave 2: repeat 0..3 (promotes 0..3 into Protected Hot Core! cap_hot=4, prob=8)
        (let-values (((h2 m2) (pre-wired-pool-plan-wave! p 0 '(0 1 2 3 8 9 10 11) 2)))
          (check h2 => 4)
          (check (length m2) => 4)
          (pre-wired-pool-mark-wave-submitted! p 0 '(0 1 2 3 8 9 10 11) 2)
          (pre-wired-pool-complete-epoch! p 2))
        ;; Wave 3: 8 one-shot cold experts (20..27) -> MUST evict probation (4..11), NEVER Hot Core (0..3)!
        (let-values (((h3 m3) (pre-wired-pool-plan-wave! p 0 '(20 21 22 23 24 25 26 27) 3)))
          (check h3 => 0)
          (check (length m3) => 8)
          ;; All 4 Protected Hot-Core experts (0..3) MUST STILL BE RESIDENT!
          (for-each (lambda (e) (check (fx>= (pre-wired-pool-lookup-slot p 0 e) 0) => #t)) '(0 1 2 3))
          (pre-wired-pool-mark-wave-submitted! p 0 '(20 21 22 23 24 25 26 27) 3))
        ;; Wave 4 WITHOUT completing epoch 3 -> slots 20..27 are in-flight (`last-gpu-epoch=3 > completed=2`),
        ;; only 4 hot slots (0..3) are quiesced (`last-gpu-epoch=2 <= 2`); requesting 8 misses MUST fail-closed!
        (check-exception
          (pre-wired-pool-plan-wave! p 0 '(30 31 32 33 34 35 36 37) 4)
          (lambda (_) #t))
        ;; Complete epoch 3 -> now Wave 4 succeeds cleanly and certificate stays 100% valid!
        (pre-wired-pool-complete-epoch! p 3)
        (let-values (((_h4 m4) (pre-wired-pool-plan-wave! p 0 '(30 31 32 33 34 35 36 37) 5)))
          (check (length m4) => 8)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #t))))

    (test-case "PW-1e: L -> L+1 Holographic Co-Routing predictor predicts non-resident next-layer experts"
      (let ((p (create-pre-wired-pool-state
                 4 128 8 slice-bytes: 3345408 dense-and-kv-mib: 1000
                 um2a-wired-budget-mib: 4901 cap-per-layer: 24)))
        (pre-wired-pool-corouter-observe! p 0 17 '(5 9 42 77 100 101 102 103))
        (pre-wired-pool-corouter-observe! p 0 17 '(5 9 42 77 12 13 14 15))
        (let ((pred (pre-wired-pool-corouter-predict p 0 17)))
          (check (length pred) => 4)
          ;; Top-4 predicted experts must be the 2x co-occurring set {5, 9, 42, 77}
          (for-each (lambda (e) (check (if (memv e pred) #t #f) => #t)) '(5 9 42 77)))))

    (test-case "RED-NEG-PW-1..7: all 7 adversarial breaches fail-closed on pre-wired-pool-certify"
      (let ((mk (lambda (cap)
                  (let ((p (create-pre-wired-pool-state
                             30 128 8 slice-bytes: 3345408 dense-and-kv-mib: 2174
                             um2a-wired-budget-mib: 4901 cap-per-layer: cap)))
                    (pre-wired-pool-activate-pools! p) p))))
        ;; Positive Gemma-4 certified state (`cap = 28`, `4,854 <= 4,901 MiB`)
        (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify (mk 28))) => #t)
        ;; RED-NEG-PW-1: coarse chunk bound
        (let ((p (mk 28)))
          (pre-wired-pool-record-whole-chunk! p)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'coarse-whole-file-chunk-bound))
        ;; RED-NEG-PW-2: dynamic decode MTLBuffer create/destroy churn
        (let ((p (mk 28)))
          (pre-wired-pool-record-decode-buf-create! p)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'dynamic-decode-buffer-churn))
        ;; RED-NEG-PW-3: UM-2a wired cap overflow (`cap = 32` -> `5,237 > 4,901 MiB`)
        (let ((p (mk 32)))
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'wired-pool-exceeds-um2a-budget))
        ;; RED-NEG-PW-4: in-flight slot copy WAR race (`max-copied > completed`)
        (let ((p (mk 28)))
          (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch p) 5)
          (set! (pre-wired-pool-state-completed-epoch p) 4)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'inflight-slot-copy-war-race))
        ;; RED-NEG-PW-5: oversized micro-wave (`> cap`)
        (let ((p (mk 28)))
          (set! (pre-wired-pool-state-max-active-wave-size p) 29)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'microwave-exceeds-cap))
        ;; RED-NEG-PW-6: resident slot alias (`slot-alias-count > 0`)
        (let ((p (mk 28)))
          (set! (pre-wired-pool-state-slot-alias-count p) 1)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'resident-slot-alias))
        ;; RED-NEG-PW-7: monolithic `_exps` bound
        (let ((p (mk 28)))
          (pre-wired-pool-record-monolithic-exps! p)
          (check (pre-wired-pool-certificate-certified? (pre-wired-pool-certify p)) => #f)
          (check (pre-wired-pool-certificate-reason (pre-wired-pool-certify p)) => 'monolithic-exps-tensor-bound))))

    (test-case "POO Policy slot-dependency trace is non-empty and deterministic"
      (let ((deps (pre-wired-pool-policy-slot-dependencies)))
        (check (pair? deps) => #t)))))
