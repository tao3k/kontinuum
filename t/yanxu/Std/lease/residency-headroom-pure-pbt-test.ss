;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for:
;;;   - `std/lease/residency-headroom.ss`
;;; Exercises platform-adaptive headroom policies, single-primary mutex, aux cap,
;;; OS pressure classification (`25%` / `15%`), SoC TDP QoS pacing, and live RAM
;;; headroom fail-closed boundaries.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/lease/residency-headroom
        :tao3k/kontinuum/std/lease/objects)

(export residency-headroom-pure-pbt-test)

(def residency-headroom-pure-pbt-test
  (test-suite "Std.Lease Platform-Adaptive Residency Headroom & Pressure Guard PBT"

    (test-case "1. Platform policies, OS reserve computation, single-primary mutex & aux cap"
      (let* ((st0 (make-residency-guard-state 16384 DesktopUnifiedMemoryPolicy.))
             (custom-pol (make-platform-headroom-policy
                           DesktopUnifiedMemoryPolicy.
                           policy-id: "custom-unified-30pct"
                           min-os-reserve-pct: 30
                           min-os-reserve-floor-mib: 4096
                           default-aux-cap-mib: 2048)))
        (check (residency-admission-state? st0) => #t)
        (check (residency-admission-state-os-reserve-mib st0) => 8192)
        (check (.call custom-pol .compute-os-reserve-mib custom-pol 16384) => 4916)
        (check (.call custom-pol .reserve-feasible? custom-pol 16384 4096) => #t)
        (check (.call custom-pol .reserve-feasible? custom-pol 16384 4095) => #f)
        ;; Reject non-positive size and unknown role
        (let ((d0 (evaluate-residency-admission st0 'primary 0))
              (du (evaluate-residency-admission st0 'unknown 512)))
          (check (residency-admission-decision-admitted? d0) => #f)
          (check (residency-admission-decision-reason d0) => 'invalid-model-size)
          (check (residency-admission-decision-admitted? du) => #f)
          (check (residency-admission-decision-reason du) => 'unknown-model-role))
        ;; Admit primary -> second primary blocked by mutex; aux within cap admitted -> second aux blocked
        (let* ((st1 (admit-model-residency st0 'primary 6000))
               (d-p2 (evaluate-residency-admission st1 'primary 512))
               (d-aux-big (evaluate-residency-admission st1 'aux-decision 5000))
               (st2 (admit-model-residency st1 'aux-decision 2048))
               (d-aux2 (evaluate-residency-admission st2 'aux-decision 512)))
          (check (residency-admission-state-wired-mib st1) => 6000)
          (check (residency-admission-state-active-primaries st1) => 1)
          (check (residency-admission-decision-admitted? d-p2) => #f)
          (check (residency-admission-decision-reason d-p2) => 'single-primary-mutex-violation)
          (check (residency-admission-decision-admitted? d-aux-big) => #f)
          (check (residency-admission-decision-reason d-aux-big) => 'aux-cap-exceeded)
          (check (residency-admission-state-wired-mib st2) => 8048)
          (check (residency-admission-state-active-aux st2) => 1)
          (check (residency-admission-decision-admitted? d-aux2) => #f)
          (check (residency-admission-decision-reason d-aux2) => 'aux-slot-occupied)
          ;; Release aux and primary restores wired MiB to 0
          (let* ((st3 (release-model-residency st2 'aux-decision 2048))
                 (st4 (release-model-residency st3 'primary 6000)))
            (check (residency-admission-state-wired-mib st4) => 0)
            (check (residency-admission-state-active-primaries st4) => 0)
            (check (residency-admission-state-active-aux st4) => 0)))))

    (test-case "2. OS pressure thresholds, warn/critical circuit-breakers, TDP pacing & live RAM gate"
      ;; Exact OS pressure boundaries: >=25 nominal, 15..24 warn, <15 critical
      (check (classify-os-pressure-from-avail-pct 25) => 'nominal)
      (check (classify-os-pressure-from-avail-pct 24) => 'warn)
      (check (classify-os-pressure-from-avail-pct 15) => 'warn)
      (check (classify-os-pressure-from-avail-pct 14) => 'critical)
      (let* ((st0  (make-residency-guard-state 16384 EdgeConstrainedMemoryPolicy.))
             (stw  (apply-os-pressure-sample st0 20))
             (stc  (apply-os-pressure-sample st0 10))
             (dw-a (evaluate-residency-admission stw 'aux-decision 512))
             (dw-p (evaluate-residency-admission stw 'primary 2048))
             (dc-p (evaluate-residency-admission stc 'primary 512))
             (d-ov (evaluate-residency-admission st0 'primary 15000)))
        (check (residency-admission-decision-admitted? dw-a) => #f)
        (check (residency-admission-decision-reason dw-a) => 'os-pressure-warn-deny-aux)
        (check (residency-admission-decision-admitted? dw-p) => #t)
        (check (residency-admission-decision-admitted? dc-p) => #f)
        (check (residency-admission-decision-reason dc-p) => 'os-pressure-critical-circuit-open)
        (check (residency-admission-decision-admitted? d-ov) => #f)
        (check (residency-admission-decision-reason d-ov) => 'os-headroom-budget-exceeded))
      ;; TDP QoS tier selection boundaries
      (check (select-tdp-paced-qos-tier 100 0) => 'utility-paced)
      (check (select-tdp-paced-qos-tier 100 100) => 'efficiency-background)
      (check (select-tdp-paced-qos-tier 150 100) => 'utility-paced)
      (check (select-tdp-paced-qos-tier 151 100) => 'interactive-performance)
      ;; Live available-RAM headroom gate exact boundaries
      (check (available-ram-admit? 2000 6096 4096 'nominal) => #t)
      (check (available-ram-admit? 2001 6096 4096 'nominal) => #f)
      (check (available-ram-admit? 2000 6096 4096 'critical) => #f)
      (check (available-ram-admit? 0 6096 4096 'nominal) => #f)
      (check (available-ram-admit? 500 4096 4096 'nominal) => #f)
      ;; Ledger integration through `make-residency-lease-ledger`
      (let* ((lg (make-residency-lease-ledger 16384 DedicatedVramServerPolicy.))
             (d1 (lease-ledger-acquire! lg 'pri-1 '(1 0 4000) #f
                                        '((pressure-level . nominal) (live-avail-mib . 12000))))
             (d2 (lease-ledger-acquire! lg 'aux-warn '(0 1 1000) #f
                                        '((pressure-level . warn) (live-avail-mib . 8000)))))
        (check (lease-decision-admitted? d1) => #t)
        (check (lease-decision-admitted? d2) => #f)
        (check (lease-ledger-release! lg (lease-decision-handle d1)) => #t)
        (check (lease-ledger-conserved? lg) => #t)))))
