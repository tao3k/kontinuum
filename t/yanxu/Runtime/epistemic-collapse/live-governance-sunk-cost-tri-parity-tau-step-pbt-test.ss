;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Live HTTP Governance Convergence (Stage 1):
;;;   - Pillar S1: Isolated pure B=1 GPU latency (`b1-isolated-wave-us`)
;;;   - Pillar S2: Hardware-aligned monotone stepped `tau(B)` buckets
;;;   - Pillar S3: Two-stage In-RAM pre-draft gate (prefetch-preserving + canary-live)
;;;   - Pillar S4: Single certificate authority (`tri-parity` via `EntropyCertificateBridge.`)
;;;   - Pillar S5: 1-wave full-vocab overflow fast-lockout for `ExactBitplaneLmHeadPruner.`

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge)

(export live-governance-sunk-cost-tri-parity-tau-step-pbt-test)

(def live-governance-sunk-cost-tri-parity-tau-step-pbt-test
  (test-suite "Live HTTP Governance Convergence (Stage 1)"
    (test-case "Pillar S1: b1-isolated-wave-us is invariant to pre-step eblk/flush latency and >= 1ms"
      (check (fl= (b1-isolated-wave-us 15000.0 (+ 15000.0 23100.0)) 23100.0) => #t)
      (check (fl= (b1-isolated-wave-us 0.0 23100.0) 23100.0) => #t)
      (check (fl= (b1-isolated-wave-us 50000.0 50200.0) 1000.0) => #t)
      (check (fl= (b1-isolated-wave-us 50000.0 49000.0) 1000.0) => #t))

    (test-case "Pillar S2: Hardware-aligned stepped tau buckets eliminate off-by-one poisoning & B=6 under-pricing"
      (check (dflash-hw-tau-bucket 1) => 0)
      (check (dflash-hw-tau-bucket 2) => 2)
      (check (dflash-hw-tau-bucket 3) => 4)
      (check (dflash-hw-tau-bucket 4) => 4)
      (check (dflash-hw-tau-bucket 5) => 8)
      (check (dflash-hw-tau-bucket 6) => 8)
      (check (dflash-hw-tau-bucket 8) => 8)
      (check (dflash-hw-tau-bucket 9) => 16)
      (check (dflash-hw-tau-bucket 16) => 16)
      ;; Monotone stepped pricing: B=6 honestly priced at t8 (2.46), never (1.98+2.46)/2
      (check (fl= (dflash-stepped-tau-for-width 1 1.51 1.98 2.46 2.90) 1.0) => #t)
      (check (fl= (dflash-stepped-tau-for-width 2 1.51 1.98 2.46 2.90) 1.51) => #t)
      (check (fl= (dflash-stepped-tau-for-width 3 1.51 1.98 2.46 2.90) 1.98) => #t)
      (check (fl= (dflash-stepped-tau-for-width 4 1.51 1.98 2.46 2.90) 1.98) => #t)
      (check (fl= (dflash-stepped-tau-for-width 5 1.51 1.98 2.46 2.90) 2.46) => #t)
      (check (fl= (dflash-stepped-tau-for-width 6 1.51 1.98 2.46 2.90) 2.46) => #t)
      (check (fl= (dflash-stepped-tau-for-width 8 1.51 1.98 2.46 2.90) 2.46) => #t)
      (check (fl= (dflash-stepped-tau-for-width 9 1.51 1.98 2.46 2.90) 2.90) => #t)
      ;; Monotonicity holds across arbitrary unsorted inputs
      (let ((prev 1.0))
        (do ((b 1 (+ b 1))) ((> b 16))
          (let ((cur (dflash-stepped-tau-for-width b 2.40 1.80 2.90 2.10)))
            (check (fl>= cur prev) => #t)
            (set! prev cur)))))

    (test-case "Pillar S3: Two-stage In-RAM pre-draft gate preserves free prefetch & enforces canary liveness"
      ;; Free prefetch ALWAYS preserved even at extreme entropy
      (check (dflash-inram-unprefetched-predraft-admissible? #t #t 4500 0 4 #f) => #t)
      ;; Unprefetched high-entropy wave (> 2400 mbits) skipped when skips < canary
      (check (dflash-inram-unprefetched-predraft-admissible? #f #t 2401 0 4 #f) => #f)
      (check (dflash-inram-unprefetched-predraft-admissible? #f #t 3800 3 4 #f) => #f)
      ;; Canary wakeup guaranteed at skips >= 4
      (check (dflash-inram-unprefetched-predraft-admissible? #f #t 3800 4 4 #f) => #t)
      ;; Calm unprefetched wave (<= 2400 mbits) admitted immediately
      (check (dflash-inram-unprefetched-predraft-admissible? #f #t 2400 0 4 #f) => #t)
      ;; Uncalibrated / force-unthrottled admitted
      (check (dflash-inram-unprefetched-predraft-admissible? #f #f 9999 0 4 #f) => #t)
      (check (dflash-inram-unprefetched-predraft-admissible? #f #t 9999 0 4 #t) => #t))

    (test-case "Pillar S4: EntropyCertificateBridge reset maintains strict tri-parity across phase transitions"
      (let ((cb (create-entropy-certificate-bridge
                  caller-floor: BoundedKlCert.
                  span-guard-cert: ZeroUlpExactCert.
                  asym-root-exact?: #t)))
        (entropy-certificate-bridge-reset! cb ArgmaxInvariantCert.)
        (check (cdr (assq 'tri-parity? (entropy-certificate-bridge-stats cb))) => #t)
        (check (cdr (assq 'effective-cert (entropy-certificate-bridge-stats cb))) => 'argmax-invariant)
        (entropy-certificate-bridge-reset! cb BoundedKlCert.)
        (check (cdr (assq 'tri-parity? (entropy-certificate-bridge-stats cb))) => #t)
        (check (cdr (assq 'effective-cert (entropy-certificate-bridge-stats cb))) => 'bounded-kl)))

    (test-case "Pillar S5: ExactBitplaneLmHeadPruner full-vocab overflow fast-reject predicate"
      (check (pruner-full-vocab-overflow-fast-reject? #t 0 262144) => #t)
      (check (pruner-full-vocab-overflow-fast-reject? #f 262144 262144) => #t)
      (check (pruner-full-vocab-overflow-fast-reject? #f 262145 262144) => #t)
      (check (pruner-full-vocab-overflow-fast-reject? #f 512 262144) => #f)
      (check (pruner-full-vocab-overflow-fast-reject? #f 0 0) => #f))))
