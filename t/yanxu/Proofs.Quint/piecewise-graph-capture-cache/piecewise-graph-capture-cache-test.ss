;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get)
        :tao3k/kontinuum/init)
(export piecewise-graph-capture-cache-test)

(def piecewise-graph-capture-cache-test
  (test-suite "Proofs.Quint piecewise-graph-capture-cache descriptor contract"
    (test-case "descriptor exposes ADR-0037 Quint Spec #45 files and 6 invariants"
      (def desc (.get (.get Proofs.Quint piecewise-graph-capture-cache) descriptor))
      (check (.get desc model-id) => 'piecewise-graph-capture-cache)
      (check (.get desc spec-file)
             => "dev/proofs/quint/piecewise-graph-capture-cache/piecewise_graph_capture_cache.qnt")
      (check (.get desc adversarial-file)
             => "dev/proofs/quint/piecewise-graph-capture-cache/piecewise_graph_capture_cache_adversarial.qnt")
      (check (length (.get desc invariants)) => 6)
      (check (file-exists? (.get desc spec-file)) => #t)
      (check (file-exists? (.get desc adversarial-file)) => #t))))
