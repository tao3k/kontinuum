;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .ref)
        :tao3k/kontinuum/init)
(export tile-crucible-cas-coherency-test)

(def tile-crucible-cas-coherency-test
  (test-suite "Proofs.Quint tile-crucible-cas-coherency descriptor & FunFlow contract"
    (test-case "descriptor exposes 10 CAS + quiescent serving invariants and ADR-0045 FunFlow DAG"
      (def mod (.get Proofs.Quint tile-crucible-cas-coherency))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'tile-crucible-cas-coherency)
      (check (.get desc spec-file)
             => "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency_adversarial.qnt")
      (check (length (.get desc invariants)) => 10)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      ;; Verify ADR-0045 interface-mounted FunFlow unit (2 Quint + 3 Lean nodes = 5 PureCAS nodes)
      (check (.ref ff 'identity) => 'tile-crucible-cas-coherency)
      (check (length ((.ref ff 'node-specs))) => 5)
      (check ((.ref ff 'matches-paths?) '("runtime/evolution/quiescent-catalog-swap.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("server/http-plane/tile-crucible-serving.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("unrelated/file.ss")) => #f))))
