;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Falsification Test Suite for `ND-10a..10e`:
;;; User Demand x ISO GQL x Reasoning x Lineage-Driven Hot/Cold Expert Triggering
;;; and POO C4 Epoch-Fenced Zero-Alloc Tier-1 Hot-Core Hot-Reloading
;;; (`t/yanxu/Std/lineage-demand-expert-hot-reload-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .mix)
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload)

(export lineage-demand-expert-hot-reload-pbt-test)

(def lineage-demand-expert-hot-reload-pbt-test
  (test-suite "ND-10a..10e: GQL x Reasoning x Lineage Hot/Cold Expert Trigger & POO Hot-Reload"

    (test-case "ND-10a: Defeat-fenced tenant/epoch/branch isolation (RED-NEG-ND10-1, RED-NEG-ND10-2)"
      (check (nd10-lineage-trigger-admissible? 101 101 7 7 0 0 0 #f 4096) => #t)
      ;; RED-NEG-ND10-1: cross-tenant bleed fails closed
      (check (nd10-lineage-trigger-admissible? 101 202 7 7 0 0 0 #f 4096) => #f)
      ;; RED-NEG-ND10-2: stale epoch, cross-branch, defeated, stale-in-cut, zero score fail closed
      (check (nd10-lineage-trigger-admissible? 101 101 6 7 0 0 0 #f 4096) => #f)
      (check (nd10-lineage-trigger-admissible? 101 101 7 7 1 0 0 #f 4096) => #f)
      (check (nd10-lineage-trigger-admissible? 101 101 7 7 0 0 0 #t 4096) => #f)
      (check (nd10-lineage-trigger-admissible? 101 101 7 7 0 0 1 #f 4096) => #f)
      (check (nd10-lineage-trigger-admissible? 101 101 7 7 0 0 0 #f 0)    => #f))

    (test-case "ND-10b: POO .mix policy composition, demand scaling & fail-closed clamping (RED-NEG-ND10-3)"
      ;; Composing a vertical domain POO extension with demand mixin preserves floor & UMA safety
      (let* ((domain-ext (.o max-swaps-per-layer: 3
                             madvise-top-k-per-layer: 6
                             focal-section-weight-q16: 57344))
             (pol-cs (nd10-compose-trigger-policy LineageDemandExpertHotReloadPolicy.
                                                  (list ClosedSetTriggerMixin. domain-ext)))
             (pol-mc (nd10-compose-trigger-policy LineageDemandExpertHotReloadPolicy.
                                                  (list MconeHoleDagTriggerMixin. domain-ext)))
             (c-cs   (nd10-clamp-hot-reload-policy pol-cs 29 30 'closed-set-collapse))
             (c-mc   (nd10-clamp-hot-reload-policy pol-mc 29 30 'mcone-multi-hole))
             (c-pf   (nd10-clamp-hot-reload-policy pol-mc 29 30 'prefill-mount)))
        (check (nd10-clamped-policy-demand-swap-cap c-cs) => 1)
        (check (nd10-clamped-policy-demand-swap-cap c-mc) => 4)
        (check (nd10-clamped-policy-demand-swap-cap c-pf) => 0)
        (check (nd10-clamped-policy-focal-sec-w-q16 c-mc) => 57344)
        (check (nd10-clamped-policy-floor-protected? c-mc) => #t)
        (check (nd10-clamped-policy-uma-cap-protected? c-mc) => #t))
      ;; RED-NEG-ND10-3: Adversarial over-budget POO override is strictly clamped
      (let* ((adv-ext (.o max-swaps-per-layer: 64
                          max-total-swaps-per-switch: 5000
                          reload-hysteresis: 0
                          madvise-top-k-per-layer: 99
                          max-advise-layers: 999
                          max-total-advises-per-switch: 9999))
             (merged  (.mix adv-ext LineageDemandExpertHotReloadPolicy.))
             (clamped (nd10-clamp-hot-reload-policy merged 29 30 'mcone-multi-hole raw-cap-opt: 128)))
        (check (nd10-clamped-policy-eff-cap clamped) => 29)
        (check (nd10-clamped-policy-eff-swap-per-layer clamped) => 29)
        (check (nd10-clamped-policy-eff-max-total-swaps clamped) => 870)
        (check (nd10-clamped-policy-eff-hyst clamped) => +nd10-min-anti-thrash-hyst+)
        (check (nd10-clamped-policy-eff-madvise-k clamped) => +nd10-max-madvise-per-layer+)
        (check (nd10-clamped-policy-eff-max-total-advises clamped) => +nd10-max-total-advises-switch+)))

    (test-case "ND-10b: C4 precedence lineage stratum resolver excludes shadowed & defeated nodes"
      (let* ((clamped (nd10-clamp-hot-reload-policy LineageDemandExpertHotReloadPolicy. 29 30 'query-decode))
             (strata  (nd10-c4-resolve-lineage-stratum-weights
                        '("sec-delta-optical" "sec-obsolete" "sec-reactor-spec" "sec-reactor-spec" "sec-root")
                        '("sec-delta-optical")
                        '("sec-obsolete")
                        '("sec-root")
                        clamped)))
        (check (map car strata) => '("sec-delta-optical" "sec-reactor-spec"))
        (check (fx> (cdar strata) (cdadr strata)) => #t)))

    (test-case "ND-10c: Epoch-fenced, zero-aliasing, floor/desired-protected Tier-1 hot-reload (RED-NEG-ND10-4..6)"
      ;; Free-slot fill admissible & respects cap
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #t #f #f 0 14 0 16 20 0 2 0 4 0 60) => #t)
      (check (nd10-post-reload-live-slots 14 29 #t #t) => 15)
      (check (nd10-post-reload-live-slots 29 29 #t #t) => 29)
      ;; Quiesced replacement swap admissible & preserves live-slots
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #f #f 14 14 15 16 100 10 2 0 4 0 60) => #t)
      (check (nd10-post-reload-live-slots 29 29 #f #t) => 29)
      ;; RED-NEG-ND10-4: In-flight GPU slot (last-gpu-epoch 15 > completed 14) fails closed
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #f #f 15 14 10 16 100 10 2 0 4 0 60) => #f)
      ;; Active wave-pinned slot fails closed
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #f #f 10 14 16 16 100 10 2 0 4 0 60) => #f)
      ;; RED-NEG-ND10-5: Already-resident expert (slot aliasing) fails closed
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #t #t #f #f 10 14 10 16 100 10 2 0 4 0 60) => #f)
      ;; RED-NEG-ND10-6: Floor anchor or desired-set expert fails closed
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #t #f 10 14 10 16 100 10 2 0 4 0 60) => #f)
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #f #t 10 14 10 16 100 10 2 0 4 0 60) => #f)
      ;; Anti-thrash hysteresis violation fails closed
      (check (nd10-tier1-hot-reload-admissible? 3 29 42 128 #f #f #f #f 10 14 10 16 11 10 2 0 4 0 60) => #f))

    (test-case "ND-10d & ND-10e: 0-ULP byte-offset invariance & defeated commit fence (RED-NEG-ND10-7, RED-NEG-ND10-8)"
      (let ((o7 (nd10-expert-slice-byte-off 4096 7 1048576))
            (o8 (nd10-expert-slice-byte-off 4096 8 1048576)))
        (check (<= (+ o7 1048576) o8) => #t)
        (check (nd10-hot-reload-routing-invariant? o7 o7 #f 0) => #t)
        ;; RED-NEG-ND10-7
        (check (nd10-hot-reload-routing-invariant? o7 o8 #f 0) => #f)
        (check (nd10-hot-reload-routing-invariant? o7 o7 #t 0) => #f)
        (check (nd10-hot-reload-routing-invariant? o7 o7 #f 1) => #f))
      (check (nd10-madvise-total-cap 30 6) => +nd10-max-total-advises-switch+)
      (check (nd10-footprint-commit-admissible? #t 0 6 6 #f) => #t)
      ;; RED-NEG-ND10-8
      (check (nd10-footprint-commit-admissible? #t 0 5 6 #f) => #f)
      (check (nd10-footprint-commit-admissible? #t 0 6 6 #t) => #f)
      (check (nd10-footprint-commit-admissible? #t 1 6 6 #f) => #f)
      (check (nd10-footprint-commit-admissible? #f 0 6 6 #f) => #f))))
