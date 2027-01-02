;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Integration Test for `Scenarios.weaver-marlin-open-tuning`
;;; (`t/yanxu/Scenarios/weaver-marlin-open-tuning/weaver-marlin-open-tuning-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .get)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/scenarios/weaver-marlin-open-tuning/objects)

(export weaver-marlin-open-tuning-test)

(def weaver-marlin-open-tuning-test
  (test-suite "Scenarios.weaver-marlin-open-tuning 4-Epoch External Tuning, 4-Family Waves & 3-Tier EMMU Suite"

    (test-case "1. Yuanxu Scenarios mount exposes sealed WeaverMarlinOpenTuning module"
      (def mod (.get Scenarios weaver-marlin-open-tuning))
      (check (procedure? (.get mod run-weaver-marlin-open-tuning-fixture!)) => #t)
      (check (procedure? (.get mod weaver-marlin-fixture-report->json)) => #t))

    (test-case "2. Full 4-epoch Weaver + Marlin open-tuning loop across all 4 wave families, 3 EMMU tiers & loopback TCP"
      (let ((rep (run-weaver-marlin-open-tuning-fixture!
                   actuator-mode:     "mock"
                   use-loopback-tcp?: #t)))
        (check (element? WeaverMarlinFixtureReportContract rep) => #t)
        (check (.@ rep ok?) => #t)
        ;; Phase A: All 4 wave families + 3 EMMU cross-tier transitions verified
        (check (> (.@ rep real-uploaded-bytes) 16384) => #t)
        (check (> (.@ rep output-nonzero-words) 0) => #t)
        (check (.@ rep output-nan-inf-words) => 0)
        (check (> (.@ rep speedup-vs-drain) 1.1) => #t)
        (check (> (.@ rep sparse-moe-lamport-us) 0.0) => #t)
        (check (> (.@ rep gdn-cow-lamport-us) 0.0) => #t)
        (check (> (.@ rep super-attn-lamport-us) 0.0) => #t)
        (check (.@ rep cow-parent-states-intact?) => #t)
        (check (.@ rep cross-tier-transitions-verified) => 3)
        (check (.@ rep cross-tier-all-silent-blocked?) => #t)
        (check (.@ rep cross-tier-all-digest-parity?) => #t)
        (check (> (.@ rep cross-tier-staging-bytes-saved) 350000) => #t)
        ;; Phase B-D: All 6 adversarial vectors blocked fail-closed (422 / 409)
        (check (.@ rep megakernel-422-blocked?) => #t)
        (check (.@ rep reward-hack-422-blocked?) => #t)
        (check (.@ rep cow-destructive-fusion-422-blocked?) => #t)
        (check (.@ rep silent-cross-tier-422-blocked?) => #t)
        (check (.@ rep revoked-marlin-422-blocked?) => #t)
        (check (.@ rep stale-cas-409-blocked?) => #t)
        ;; Multi-epoch quiescent promotions (Epoch 1 -> 2 -> 3 -> 4) with zero tears & zero weight reloads
        (check (.@ rep mid-turn-staged?) => #t)
        (check (.@ rep mid-turn-zero-tears?) => #t)
        (check (.@ rep formal-l1-cas-skip?) => #t)
        (check (.@ rep tcp-wire-roundtrip-ok?) => #t)
        (check (.@ rep initial-epoch) => 1)
        (check (.@ rep epoch-after-weaver) => 2)
        (check (.@ rep epoch-after-cow-gdn) => 3)
        (check (.@ rep epoch-after-marlin) => 4)
        (check (.@ rep final-donor-rows) => 384)
        (check (.@ rep final-m-cone-rows) => 32)
        (check (.@ rep weight-reloads) => 0)
        (check (.@ rep torn-reads) => 0)))))
