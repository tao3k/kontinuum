;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based Test Suite for Coherent Serving Lease Governor
;;; (`std/algorithms/coherent-serving-lease-governor.ss`):
;;;   1. 128B cache-line aligned immortal `still` slab creation & constructor clamps,
;;;   2. Dual-mask dirty-cone & stale-epoch install/serve fail-closed gates,
;;;   3. Resource-only GDN preservation vs semantic-cone epoch bump & CLOS-MOP contracts.

(import :std/test
        :std/interface
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor)

(export coherent-serving-lease-governor-pure-pbt-test)

(def coherent-serving-lease-governor-pure-pbt-test
  (test-suite "Std.Algorithms CoherentServingLeaseGovernor — Pure Slab, Dirty-Cone, Epoch & CLOS-MOP PBT"

    (test-case "1. 128B still slab creation, constructor clamps & StillSlabIface stride"
      (let* ((s-def  (coherent-lease-create))
             (s-clmp (coherent-lease-create #f -5 0))
             (iface  (cast StillSlabIface s-def)))
        (check (coherent-lease? s-def) => #t)
        (check (coherent-lease? 'not-a-slab) => #f)
        (check (fx= (StillSlabIface-stride-words iface) +CHBL-SLAB-WORDS+) => #t)
        (check (coherent-lease-policy-epoch s-def) => 1)
        (check (coherent-lease-active-thinking? s-def) => #t)
        (check (coherent-lease-active-proj-mode s-def) => 1)
        (check (coherent-lease-gdn-soft-limit s-def) => 8)
        (check (coherent-lease-safe? s-def) => #t)
        ;; Negative proj-mode clamped to 0, non-positive gdn-limit clamped to 1
        (check (coherent-lease-active-thinking? s-clmp) => #f)
        (check (coherent-lease-active-proj-mode s-clmp) => 0)
        (check (coherent-lease-gdn-soft-limit s-clmp) => 1)
        (check (coherent-lease-safe? s-clmp) => #t)))

    (test-case "2. Resource-only GDN preservation vs semantic-cone epoch bump & dual-mask gates"
      (let ((s (coherent-lease-create #t 1 8)))
        ;; Resource-only GDN change preserves warm policy-epoch = 1 and clamps <= 0 to 1
        (check (coherent-lease-apply-config! s #t 1 4) => 'resource-only-preserved)
        (check (coherent-lease-policy-epoch s) => 1)
        (check (coherent-lease-gdn-soft-limit s) => 4)
        (check (coherent-lease-apply-config! s #t 1 0) => 'resource-only-preserved)
        (check (coherent-lease-gdn-soft-limit s) => 1)
        ;; Semantic thinking flip bumps policy-epoch (1 -> 2), proj-mode flip bumps (2 -> 3)
        (check (coherent-lease-apply-config! s #f 1 4) => 'semantic-epoch-bumped)
        (check (coherent-lease-policy-epoch s) => 2)
        (check (coherent-lease-active-thinking? s) => #f)
        (check (coherent-lease-apply-config! s #f -3 4) => 'semantic-epoch-bumped)
        (check (coherent-lease-policy-epoch s) => 3)
        (check (coherent-lease-active-proj-mode s) => 0)
        ;; Install gate: dirty overlap fails, stale non-zero compile-world-epoch fails,
        ;; zero compile-world-epoch & matching clean epoch succeed!
        (check (coherent-lease-check-install! s #b101 #b001 5 5) => #f)
        (check (coherent-lease-check-install! s #b100 0 4 5) => #f)
        (check (coherent-lease-blocked-dirty-installs s) => 2)
        (check (coherent-lease-check-install! s #b100 0 0 5) => #t)
        (check (coherent-lease-check-install! s #b100 0 5 5) => #t)
        (check (coherent-lease-blocked-dirty-installs s) => 2)
        ;; Serve gate: req-cone dirty OR slot-cone dirty -> dirty-cone-blocked;
        ;; stale slot-policy-epoch -> config-epoch-stale; matching clean -> admit!
        (check (coherent-lease-check-serve! s #b10 0 #b10 3) => 'dirty-cone-blocked)
        (check (coherent-lease-check-serve! s 0 #b100 #b100 3) => 'dirty-cone-blocked)
        (check (coherent-lease-check-serve! s 0 #b100 0 2) => 'config-epoch-stale)
        (check (coherent-lease-blocked-config-stale s) => 1)
        (check (coherent-lease-check-serve! s 0 #b100 0 3) => 'admit)))

    (test-case "3. Monotonic telemetry counters, CLOS-MOP contract-and & regime specialization"
      (let ((s (coherent-lease-create #t 1 8)))
        (coherent-lease-record-constraint-block! s)
        (coherent-lease-record-cold-miss-release! s)
        (coherent-lease-record-stale-epoch-noop! s)
        (coherent-lease-inc-http-hits! s)
        (coherent-lease-inc-http-misses! s)
        (coherent-lease-inc-boot-blocks! s)
        (coherent-lease-inc-slab-commits! s)
        (coherent-lease-inc-slab-revocations! s 0)
        (coherent-lease-inc-slab-revocations! s -2)
        (coherent-lease-inc-slab-revocations! s 3)
        (coherent-lease-inc-spec-waves! s)
        (check (coherent-lease-blocked-constraints s) => 1)
        (check (coherent-lease-cold-miss-releases s) => 1)
        (check (coherent-lease-stale-epoch-noops s) => 1)
        (check (coherent-lease-http-hits s) => 1)
        (check (coherent-lease-http-misses s) => 1)
        (check (coherent-lease-boot-blocks s) => 1)
        (check (coherent-lease-slab-commits s) => 1)
        (check (coherent-lease-slab-revocations s) => 3)
        (check (coherent-lease-spec-waves s) => 1)
        (check (coherent-lease-unnecessary-wipes s) => 0)
        (let ((tel (coherent-lease-telemetry s)))
          (check (cdr (assq 'safe tel)) => #t)
          (check (cdr (assq 'slab-revocations tel)) => 3)))
      ;; Engine self-check, CLOS-MOP contract-and guard & 2-arg regime specialization
      (check ((.@ CoherentServingLeaseEngine. run-self-check)) => #t)
      (check (engine-contract-admissible? CoherentServingLeaseEngine. 'non-list) => #t)
      (check (engine-contract-admissible? CoherentServingLeaseEngine.
               '((req-cone-mask . 0) (slot-cone-mask . 4) (dirty-mask . 0)
                 (slot-policy-epoch . 2) (cur-policy-epoch . 2))) => #t)
      (check (engine-contract-admissible? CoherentServingLeaseEngine.
               '((req-cone-mask . 0) (slot-cone-mask . 4) (dirty-mask . 4)
                 (slot-policy-epoch . 2) (cur-policy-epoch . 2))) => #f)
      (check (engine-contract-admissible? CoherentServingLeaseEngine.
               '((req-cone-mask . 0) (slot-cone-mask . 4) (dirty-mask . 0)
                 (slot-policy-epoch . 1) (cur-policy-epoch . 2))) => #f)
      (check (cdr (assq 'regime (engine-specialize CoherentServingLeaseEngine. EpistemicServingRegime.)))
             => 'epistemic)
      (check (cdr (assq 'regime (engine-specialize CoherentServingLeaseEngine. ColdNoveltyServingRegime.)))
             => 'cold-novelty))))
