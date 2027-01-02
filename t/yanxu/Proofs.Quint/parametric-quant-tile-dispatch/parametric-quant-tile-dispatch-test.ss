;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export parametric-quant-tile-dispatch-test)

(def parametric-quant-tile-dispatch-test
  (test-suite "Proofs.Quint parametric-quant-tile-dispatch descriptor contract"
    (test-case "descriptor exposes ADR-0021 Quint Spec #29 files and 7 invariants"
      (def desc (.get (.get Proofs.Quint parametric-quant-tile-dispatch) descriptor))
      (check (.get desc model-id) => 'parametric-quant-tile-dispatch)
      (check (.get desc spec-file)
             => "dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch_adversarial.qnt")
      (check (length (.get desc invariants)) => 7)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
