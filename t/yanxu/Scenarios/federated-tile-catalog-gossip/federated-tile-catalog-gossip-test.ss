;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Integration Test for `Scenarios.federated-tile-catalog-gossip`
;;; (`t/yanxu/Scenarios/federated-tile-catalog-gossip/federated-tile-catalog-gossip-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .get)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/scenarios/federated-tile-catalog-gossip/objects)

(export federated-tile-catalog-gossip-test)

(def federated-tile-catalog-gossip-test
  (test-suite "Scenarios.federated-tile-catalog-gossip 3-Node Homogeneous & R2-2 Heterogeneous Firewall Suite"

    (test-case "1. Yuanxu Scenarios mount exposes sealed FederatedTileCatalogGossip module"
      (def mod (.get Scenarios federated-tile-catalog-gossip))
      (check (procedure? (.get mod run-federated-tile-catalog-gossip-fixture!)) => #t)
      (check (procedure? (.get mod federated-catalog-gossip-report->json)) => #t))

    (test-case "2. 3-Node cluster mesh admits homogeneous Apple peer mid-turn with 0 tears & blocks CUDA/tamper/rogue/replay attacks"
      (let ((rep (run-federated-tile-catalog-gossip-fixture!
                   actuator-mode:     "mock"
                   use-loopback-tcp?: #t)))
        (check (element? FederatedCatalogGossipReportContract rep) => #t)
        (check (.@ rep ok?) => #t)
        (check (.@ rep alpha-platform-id) => 'macos-apple-pro)
        (check (.@ rep beta-platform-id) => 'macos-apple-pro)
        (check (.@ rep gamma-platform-id) => 'cuda-tensor)
        (check (>= (.@ rep promoted-unique-ops) 3) => #t)
        (check (.@ rep verified-backends-count) => 5)
        (check (.@ rep heterogeneous-cuda-blocked?) => #t)
        (check (.@ rep sram-ceiling-mismatch-blocked?) => #t)
        (check (.@ rep tampered-fnv-seal-blocked?) => #t)
        (check (.@ rep untrusted-rogue-did-403-blocked?) => #t)
        (check (.@ rep pareto-regression-blocked?) => #t)
      (check (.@ rep shadow-synthesis-five-backend-blocked?) => #t)
      (check (.@ rep homogeneous-cohort-routing-isolated?) => #t)
        (check (.@ rep duplicate-replay-deduplicated?) => #t)
        (check (.@ rep mid-turn-staged-without-tear?) => #t)
        (check (.@ rep quiescent-promoted-epoch) => 2)
        (check (.@ rep admitted-speedup-bps) => 12850)
        (check (.@ rep user-case-lock-preserved?) => #t)
        (check (.@ rep tcp-wire-federated-roundtrip-ok?) => #t)
        (check (.@ rep coupled-status-and-rollback-ok?) => #t)
        (check (.@ rep weight-reloads) => 0)
        (check (.@ rep torn-reads) => 0)))))
