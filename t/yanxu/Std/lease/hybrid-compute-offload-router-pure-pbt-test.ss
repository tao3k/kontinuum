;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Conformance Suite for Hybrid Compute Offload Router
;;; (`std/lease/hybrid-compute-offload-router.ss`).
;;; Directly verifies integer CPU/GPU crossover cost model, bounded CPU lane cap,
;;; progressive Plane-0 -> Plane-1 bit-plane budget ledger, idempotence, shedding,
;;; and prefill GPU guard.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router)

(export hybrid-compute-offload-router-pure-pbt-test)

(def hybrid-compute-offload-router-pure-pbt-test
  (test-suite "HybridComputeOffloadRouter: Cost Crossover, CPU Lane Cap, Bit-Plane Budget Ledger & Prefill Guard"

    (test-case "Exact integer microsecond cost model and monotone crossover threshold"
      (let* ((c1 (hybrid-router-cpu-compute-us 1200000 1 60000 15 120))
             (c4 (hybrid-router-cpu-compute-us 1200000 4 60000 15 120))
             (g1 (hybrid-router-gpu-pagein-us 1200000 1 1 4000 200000 80 25 8))
             (xn (hybrid-router-crossover-tokens 1200000 1 8 60000 4000 200000 80 15 25 120 8)))
        (check c1 => 155)
        (check c4 => 515)
        (check g1 => 419)
        (check (< c1 g1) => #t)
        (check (> c4 g1) => #t)
        (check xn => 3)))

    (test-case "Bounded CPU compute lane cap enforces 0 <= cpu_inflight <= cpu_lane_cap"
      (let ((r (make-hybrid-compute-offload-router 2 4 1024 819 65536 cpu-lane-cap: 2 max-cpu-batch: 4)))
        (check (fx> (.@ r cpu-dispatch-us) 0) => #t)
        (check (hybrid-router-acquire-cpu-lane! r) => #t)
        (check (hybrid-router-acquire-cpu-lane! r) => #t)
        (check (hybrid-router-acquire-cpu-lane! r) => #f)
        (check (hash-ref (hybrid-router-telemetry r) "cpu_inflight") => 2)
        (check (hash-ref (hybrid-router-telemetry r) "cpu_cap_rejects") => 1)
        (check (hybrid-router-release-cpu-lane! r) => 1)
        (check (hybrid-router-release-cpu-lane! r) => 0)
        (check (hybrid-router-release-cpu-lane! r) => 0)))

    (test-case "Progressive bit-plane Plane-0 -> Plane-1 budget conservation, idempotence, demote, shed, and evict"
      (let ((r (make-hybrid-compute-offload-router 2 4 1000 800 3000)))
        ;; Invalid slot fails closed
        (check (hybrid-router-bitplane-state r -1 0) => 'invalid)
        (check (hybrid-router-register-bitplane-p0! r 2 0) => 'invalid-slot)
        (check (hybrid-router-upgrade-bitplane-p1! r 0 4) => 'invalid-slot)
        ;; Cold slot cannot upgrade directly to Plane-1
        (check (hybrid-router-upgrade-bitplane-p1! r 0 0) => 'plane0-not-resident)
        ;; Admit Plane-0 (1000B) + idempotent repeat
        (check (hybrid-router-register-bitplane-p0! r 0 0) => 'admitted-plane0)
        (check (hybrid-router-register-bitplane-p0! r 0 0) => 'already-resident)
        (check (hash-ref (hybrid-router-telemetry r) "resident_bitplane_bytes") => 1000)
        ;; Upgrade Plane-1 (+800B -> 1800B) + idempotent repeat (zero double-charge!)
        (check (hybrid-router-upgrade-bitplane-p1! r 0 0) => 'upgraded-plane1)
        (check (hybrid-router-upgrade-bitplane-p1! r 0 0) => 'already-plane0+1)
        (check (hash-ref (hybrid-router-telemetry r) "resident_bitplane_bytes") => 1800)
        (check (hash-ref (hybrid-router-telemetry r) "p1_idempotent_hits") => 1)
        ;; Second slot Plane-0 (+1000B -> 2800B <= 3000B), Plane-1 (+800B -> 3600B > 3000B REJECTED!)
        (check (hybrid-router-register-bitplane-p0! r 0 1) => 'admitted-plane0)
        (check (hybrid-router-upgrade-bitplane-p1! r 0 1) => 'budget-exceeded)
        (check (hash-ref (hybrid-router-telemetry r) "resident_bitplane_bytes") => 2800)
        (check (hash-ref (hybrid-router-telemetry r) "p1_budget_rejects") => 1)
        ;; Stage-A2 live shed drops ONLY Plane-1 residual (800B), preserving Plane-0!
        (check (hybrid-router-shed-plane1-bytes! r 500) => 800)
        (check (hybrid-router-bitplane-state r 0 0) => 'plane0)
        (check (hash-ref (hybrid-router-telemetry r) "resident_bitplane_bytes") => 2000)
        ;; Re-upgrade then explicit demote & evict returns ledger to exact 0
        (check (hybrid-router-upgrade-bitplane-p1! r 0 0) => 'upgraded-plane1)
        (check (hybrid-router-demote-bitplane-p1! r 0 0) => 800)
        (check (hybrid-router-evict-bitplane! r 0 0) => 1000)
        (check (hybrid-router-evict-bitplane! r 0 1) => 1000)
        (check (hash-ref (hybrid-router-telemetry r) "resident_bitplane_bytes") => 0)
        (check (hash-ref (hybrid-router-telemetry r) "plane0_slots") => 0)
        (check (hash-ref (hybrid-router-telemetry r) "plane01_slots") => 0)))

    (test-case "Heterogeneous routing decisions enforce prefill GPU guard, ExFold zero-I/O, and CPU-in-place crossover"
      (let ((r (make-hybrid-compute-offload-router 2 4 1000000 800000 10000000 cpu-lane-cap: 1 max-cpu-batch: 4)))
        ;; Large prefill (16 > max-cpu-batch=4) NEVER starves on CPU
        (let ((d-pf (hybrid-router-decide-expert r 0 0 16 pressure: 0)))
          (check (.@ d-pf route) => 'gpu-promote-q4)
          (check (.@ d-pf reason) => 'prefill-batch-gpu-guard))
        ;; Admissible ExFold donor routes zero-I/O
        (let ((d-ex (hybrid-router-decide-expert r 0 0 1 exfold-donor-ready?: #t)))
          (check (.@ d-ex route) => 'exfold-zero)
          (check (.@ d-ex zero-eviction?) => #t))
        ;; Small decode batch cold expert routes CPU-NEON in-place with zero eviction
        (let ((d-cpu (hybrid-router-decide-expert r 0 0 1 pressure: 0)))
          (check (.@ d-cpu route) => 'cpu-neon-in-place)
          (check (.@ d-cpu zero-eviction?) => #t))
        ;; Plane-0 resident with high router weight upgrades incrementally to Plane-1
        (hybrid-router-register-bitplane-p0! r 0 1)
        (let ((d-up (hybrid-router-decide-expert r 0 1 1 router-weight-bps: 8500 pressure: 0)))
          (check (.@ d-up route) => 'bitplane-upgrade-plane1))
        ;; Saturating CPU lane forces GPU amortized promotion: high weight + pressure>=1 -> bitplane-p0; pressure=0 -> q2-eora
        (hybrid-router-acquire-cpu-lane! r)
        (let ((d-cap-p1 (hybrid-router-decide-expert r 0 2 1 router-weight-bps: 8500 pressure: 1))
              (d-cap-p0 (hybrid-router-decide-expert r 0 2 1 router-weight-bps: 8500 pressure: 0)))
          (check (.@ d-cap-p1 route) => 'gpu-promote-bitplane-p0)
          (check (.@ d-cap-p1 reason) => 'gpu-amortized-promotion)
          (check (.@ d-cap-p0 route) => 'gpu-promote-q2-eora))
        (hybrid-router-release-cpu-lane! r)))))
