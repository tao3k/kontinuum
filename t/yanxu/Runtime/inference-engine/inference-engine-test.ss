;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :tao3k/kontinuum/runtime/inference-engine/objects
                 tree-search-report-winner-branch
                 tree-search-report-pruned-branches
                 tree-search-report-kv-sharing-ratio
                 tree-search-report-kv-blocks-reclaimed
                 deep-tree-report-total-trajectories
                 deep-tree-report-tool-suspensions
                 deep-tree-report-kv-sharing-ratio
                 deep-tree-report-zero-leak?))
(export inference-engine-test)

(def inference-engine-test
  (test-suite "Runtime.inference-engine"
    (test-case "Multi-shot Continuation Tree Search shares KV prefix and prunes losers"
      (let* ((state-mod (.get Runtime recurrent-state))
             (engine-mod (.get Runtime inference-engine))
             (pool ((.get state-mod create-kv-pool) 128))
             (prompt '("p1" "p2" "p3" "p4" "p5" "p6"))
             (branches '((a "a1" "a2") (b "b1" "b2") (c "c1" "c2") (d "d1" "d2")))
             (scorer (lambda (lbl _toks) (if (eq? lbl 'c) 95 10)))
             (rep ((.get engine-mod run-continuation-tree-search) pool prompt branches scorer 50)))
        (check (tree-search-report-winner-branch rep) => 'c)
        (check (tree-search-report-pruned-branches rep) => 3)
        (check (> (tree-search-report-kv-sharing-ratio rep) 0.5) => #t)
        (check (tree-search-report-kv-blocks-reclaimed rep) => 6)))

    (test-case "Deep multi-level Continuation tree achieves >85% COW KV compression with zero block leaks"
      (let* ((state-mod (.get Runtime recurrent-state))
             (engine-mod (.get Runtime inference-engine))
             (pool ((.get state-mod create-kv-pool) 1024))
             (rep ((.get engine-mod run-deep-continuation-tree) pool 32 3 4)))
        (check (>= (deep-tree-report-total-trajectories rep) 48) => #t)
        (check (> (deep-tree-report-tool-suspensions rep) 0) => #t)
        (check (> (deep-tree-report-kv-sharing-ratio rep) 0.85) => #t)
        (check (deep-tree-report-zero-leak? rep) => #t)))))
