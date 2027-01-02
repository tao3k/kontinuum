;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .ref)
        :tao3k/kontinuum/init)
(export tile-catalog-config-governance-test)

(def tile-catalog-config-governance-test
  (test-suite "Proofs.Quint tile-catalog-config-governance descriptor & FunFlow contract"
    (test-case "descriptor exposes 10 four-layer governance + R2-2 homogeneous federated gossip invariants and ADR-0045 FunFlow DAG"
      (def mod (.get Proofs.Quint tile-catalog-config-governance))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'tile-catalog-config-governance)
      (check (.get desc spec-file)
             => "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance_adversarial.qnt")
      (check (length (.get desc invariants)) => 10)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      ;; Verify ADR-0045 interface-mounted FunFlow unit (2 Quint + 2 Lean nodes = 4 PureCAS nodes)
      (check (.ref ff 'identity) => 'tile-catalog-config-governance)
      (check (length ((.ref ff 'node-specs))) => 4)
      (check ((.ref ff 'matches-paths?) '("profiles/config/tile-catalog.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("runtime/config/active-snapshot.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("runtime/config/dynamic-config-cli.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("server/scheduler-plane/crucible-federated-gossip.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("server/http-plane/tile-crucible-serving.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("unrelated/file.ss")) => #f))))
