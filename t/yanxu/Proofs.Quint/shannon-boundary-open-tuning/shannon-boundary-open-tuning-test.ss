;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .ref)
        :tao3k/kontinuum/init)
(export shannon-boundary-open-tuning-test)

(def shannon-boundary-open-tuning-test
  (test-suite "Proofs.Quint shannon-boundary-open-tuning descriptor & FunFlow contract"
    (test-case "descriptor exposes 10 Shannon boundary + anti-reward-hacking invariants and ADR-0045 FunFlow DAG"
      (def mod (.get Proofs.Quint shannon-boundary-open-tuning))
      (def desc (.get mod descriptor))
      (def ff (.get mod funflow))
      (check (.get desc model-id) => 'shannon-boundary-open-tuning)
      (check (.get desc spec-file)
             => "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning_adversarial.qnt")
      (check (length (.get desc invariants)) => 10)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t)
      ;; Verify ADR-0045 interface-mounted FunFlow unit (2 Quint + 2 Lean nodes = 4 PureCAS nodes)
      (check (.ref ff 'identity) => 'shannon-boundary-open-tuning)
      (check (length ((.ref ff 'node-specs))) => 4)
      (check ((.ref ff 'matches-paths?) '("kernel/tile-crucible/wave-boundary.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("kernel/tile-crucible/llm-feedback.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("server/http-plane/tile-crucible-serving.ss")) => #t)
      (check ((.ref ff 'matches-paths?) '("unrelated/file.ss")) => #f))))
