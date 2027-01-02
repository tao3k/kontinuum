;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Test Suite for Constitutional Law 17
;;; (`reasoning/temporal-causality/epistemic-scale-free-closure-policy.ss`):
;;;   1. Scale-free O(|CausalCut|) selective cold-boot policy (`SC-1a..1c`),
;;;   2. Autonomous dual-sensor entropy continuum & `L_global <= 5` floor (`SC-2a..2c`),
;;;   3. Defeat-fenced multi-wave Org/GQL causal DAG gate & CLOS-MOP dispatch (`SC-3a..3c`).

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy)

(export epistemic-scale-free-closure-policy-pure-pbt-test)

(def epistemic-scale-free-closure-policy-pure-pbt-test
  (test-suite "Constitutional Law 17 — Pure Scale-Free Selective Cold-Cut, Dual-Sensor Floor & Defeat-Fenced Org DAG PBT"

    (test-case "1. Scale-free O(|CausalCut|) selective cold-boot gate & all 6 fail-closed rejections"
      ;; 100x scale-free admission (8KB out of 2MB -> 99.6% skip, scale-free-100x? = #t)
      (let ((v-ok (scale-free-check-cold-cut 2000 2000000 8 8000 0 0 0 8)))
        (check (scale-free-cold-cut-verdict-admitted? v-ok) => #t)
        (check (scale-free-cold-cut-verdict-reason v-ok) => 'scale-free-cold-cut-admitted)
        (check (scale-free-cold-cut-verdict-scale-free-100x? v-ok) => #t)
        (check (> (scale-free-cold-cut-verdict-cold-skip-pct v-ok) 99.0) => #t))
      ;; Below 100x skip ratio still admitted when valid, but scale-free-100x? = #f
      (let ((v-non100 (scale-free-check-cold-cut 100 10000 10 5000 0 0 0 10))
            (v-zero   (scale-free-check-cold-cut 0 0 0 0 0 0 0 0)))
        (check (scale-free-cold-cut-verdict-admitted? v-non100) => #t)
        (check (scale-free-cold-cut-verdict-scale-free-100x? v-non100) => #f)
        (check (scale-free-cold-cut-verdict-cold-skip-pct v-zero) => 0.0)
        (check (scale-free-cold-cut-verdict-scale-free-100x? v-zero) => #f))
      ;; All 6 fail-closed rejections + opt-out flag check
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 2000 2000000 8 8000 1 0 0 8))
             => 'full-manifest-deser-rejected)
      (check (scale-free-cold-cut-verdict-admitted?
               (scale-free-check-cold-cut 2000 2000000 8 8000 1 0 0 8 require-zero-full-manifest?: #f))
             => #t)
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 2000 2000000 8 8000 0 1 0 8))
             => 'defeated-zombie-in-cut-rejected)
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 2000 2000000 8 8000 0 0 3 8))
             => 'summary-loss-rejected)
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 5 2000000 8 8000 0 0 0 8))
             => 'cut-exceeds-total-vertices)
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 2000 4000 8 8000 0 0 0 8))
             => 'cut-exceeds-total-cold-bytes)
      (check (scale-free-cold-cut-verdict-reason (scale-free-check-cold-cut 2000 2000000 8 8000 0 0 0 7))
             => 'unseeded-drafter-cut-mismatch)
      ;; CLOS-MOP generic dispatch parity
      (let ((v-mop (scale-free-evaluate-cold-cut ScaleFreeColdCutPolicy. 2000 2000000 8 8000 0 0 0 8)))
        (check (scale-free-cold-cut-verdict-admitted? v-mop) => #t)))

    (test-case "2. Autonomous dual-sensor entropy continuum, L_global <= 5 floor, dwell & hysteresis"
      ;; Union-bound floor: 1..5 global layers -> rank 1; 0 or >= 6 -> rank 0
      (check (model-global-union-bound-floor-rank 0) => 0)
      (check (model-global-union-bound-floor-rank 1) => 1)
      (check (model-global-union-bound-floor-rank 5) => 1)
      (check (model-global-union-bound-floor-rank 6) => 0)
      (check (effective-entropy-floor-rank -1 5) => 1)
      (check (effective-entropy-floor-rank 5 0) => 2)
      (check (effective-entropy-floor-rank 0 24) => 0)
      ;; Zero-wave bifurcation spike (finite > h-hi AND non-finite +nan.0) -> rank 2 immediately
      (let ((d-spk (dual-sensor-compute-entropy-decision 4.2 1.5 3.5 0.25 0 4 0 0 24))
            (d-nan (dual-sensor-compute-entropy-decision +nan.0 1.5 3.5 0.25 0 4 0 0 24)))
        (check (dual-sensor-entropy-decision-effective-rank d-spk) => 2)
        (check (dual-sensor-entropy-decision-zero-wave-spike? d-spk) => #t)
        (check (dual-sensor-entropy-decision-reason d-spk) => 'zero-wave-bifurcation-tighten)
        (check (dual-sensor-entropy-decision-effective-rank d-nan) => 2))
      ;; Mid-entropy tighten (0 -> 1) and mid-entropy relax (2 -> 1 when dwell ok & h+hyst <= h-hi)
      (let ((d-up (dual-sensor-compute-entropy-decision 2.0 1.5 3.5 0.25 0 4 0 0 24))
            (d-dn (dual-sensor-compute-entropy-decision 2.0 1.5 3.5 0.25 5 4 2 0 24))
            (d-hd (dual-sensor-compute-entropy-decision 2.0 1.5 3.5 0.25 1 4 2 0 24)))
        (check (dual-sensor-entropy-decision-effective-rank d-up) => 1)
        (check (dual-sensor-entropy-decision-reason d-up) => 'mid-entropy-tightened)
        (check (dual-sensor-entropy-decision-effective-rank d-dn) => 1)
        (check (dual-sensor-entropy-decision-reason d-dn) => 'calm-hysteresis-relaxed)
        (check (dual-sensor-entropy-decision-effective-rank d-hd) => 2)
        (check (dual-sensor-entropy-decision-dwell-held? d-hd) => #t)
        (check (dual-sensor-entropy-decision-reason d-hd) => 'anti-thrash-dwell-held))
      ;; Calm entropy: L_global=24 relaxes 2->1 and 1->0; L_global=5 clamps nxt-g=0 up to eff=1!
      (let ((d-r21 (dual-sensor-compute-entropy-decision 0.5 1.5 3.5 0.25 6 4 2 0 24))
            (d-r10 (dual-sensor-compute-entropy-decision 0.5 1.5 3.5 0.25 6 4 1 0 24))
            (d-flr (dual-sensor-compute-entropy-decision 0.5 1.5 3.5 0.25 6 4 1 0 5))
            (d-std (dual-sensor-compute-entropy-decision 0.5 1.5 3.5 0.25 6 4 0 0 24))
            (d-mop (entropy-floor-resolve-wave DualSensorEntropyFloorPolicy. 0.5 1.5 3.5 0.25 6 4 1 0 5)))
        (check (dual-sensor-entropy-decision-effective-rank d-r21) => 1)
        (check (dual-sensor-entropy-decision-effective-rank d-r10) => 0)
        (check (dual-sensor-entropy-decision-reason d-r10) => 'calm-hysteresis-relaxed)
        (check (dual-sensor-entropy-decision-next-gov-rank d-flr) => 0)
        (check (dual-sensor-entropy-decision-effective-rank d-flr) => 1)
        (check (dual-sensor-entropy-decision-floor-clamped? d-flr) => #t)
        (check (dual-sensor-entropy-decision-reason d-flr) => 'floor-clamped-strict)
        (check (dual-sensor-entropy-decision-reason d-std) => 'steady-state)
        (check (dual-sensor-entropy-decision-effective-rank d-mop) => 1)))

    (test-case "3. Defeat-fenced multi-wave Org/GQL causal DAG gate, cycle rejection & MOP dispatch"
      ;; Acyclic surviving DAG strips defeated sections/anchors, deduplicates sections & filters edges
      (let ((p-ok (defeat-fenced-org-dag-filter
                    '("s1" "s2" "s2" "s-def" "s3")
                    '("s1" "s-def" "s3")
                    '(("s1" . "s2") ("s2" . "s3") ("s-def" . "s3") ("s1" . "s-def"))
                    '("s-def"))))
        (check (defeat-fenced-org-dag-plan-admitted? p-ok) => #t)
        (check (defeat-fenced-org-dag-plan-reason p-ok) => 'defeat-fenced-org-dag-admitted)
        (check (defeat-fenced-org-dag-plan-surviving-section-ids p-ok) => '("s1" "s2" "s3"))
        (check (defeat-fenced-org-dag-plan-stripped-defeated-ids p-ok) => '("s-def"))
        (check (defeat-fenced-org-dag-plan-surviving-anchor-ids p-ok) => '("s1" "s3"))
        (check (defeat-fenced-org-dag-plan-stripped-defeated-anchors p-ok) => '("s-def"))
        (check (defeat-fenced-org-dag-plan-surviving-edges p-ok) => '(("s1" . "s2") ("s2" . "s3")))
        (check (defeat-fenced-org-dag-plan-has-cycle? p-ok) => #f))
      ;; Self-loop and 2-node cycle both rejected fail-closed
      (let ((p-self (defeat-fenced-org-dag-filter '("a") '("a") '(("a" . "a")) '()))
            (p-cyc  (defeat-fenced-org-dag-filter '("a" "b") '("a") '(("a" . "b") ("b" . "a")) '()))
            (p-emp  (defeat-fenced-org-dag-filter '("d1") '("d1") '() '("d1")))
            (p-mop  (org-dag-filter-defeated-sections DefeatFencedOrgDagGate.
                      '("a" "b") '("a") '(("a" . "b")) '())))
        (check (defeat-fenced-org-dag-plan-admitted? p-self) => #f)
        (check (defeat-fenced-org-dag-plan-reason p-self) => 'cyclic-org-dag-rejected)
        (check (defeat-fenced-org-dag-plan-has-cycle? p-self) => #t)
        (check (defeat-fenced-org-dag-plan-admitted? p-cyc) => #f)
        (check (defeat-fenced-org-dag-plan-reason p-cyc) => 'cyclic-org-dag-rejected)
        (check (defeat-fenced-org-dag-plan-admitted? p-emp) => #f)
        (check (defeat-fenced-org-dag-plan-reason p-emp) => 'no-surviving-org-sections)
        (check (defeat-fenced-org-dag-plan-admitted? p-mop) => #t)))))
