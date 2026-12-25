;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for `runtime/concurrency/continuation-watch-index.ss`
;;; (bound to `dev/proofs/lean/InvertedWatchIndexSafety.lean`).

(import :std/test
        :tao3k/kontinuum/runtime/concurrency/continuation-watch-index)

(export continuation-watch-index-pure-pbt-test)

(def continuation-watch-index-pure-pbt-test
  (test-suite "continuation-watch-index pure PBT"
    (test-case "inverted watch index add/remove/dedup/logical-close and opaque fast-skip"
      (let ((idx (new-fact-watch-index 16)))
        (check (watch-index-key-count idx) => 0)
        (check (watch-index-opaque-count idx) => 0)
        (check (watch-index-has-key? idx 'k1) => #f)
        (check (watch-index-collect-candidates idx '(k1)) => '())
        ;; Register watcher 1 on k1 & k2, watcher 2 on k1, watcher 3 on k3
        (watch-index-add! idx 1 'actor-1 '(k1 k2) #f)
        (watch-index-add! idx 2 'actor-2 '(k1) #f)
        (watch-index-add! idx 3 'actor-3 '(k3) #f)
        (check (watch-index-key-count idx) => 3)
        (check (watch-index-has-key? idx 'k1) => #t)
        (check (watch-index-has-key? idx 'k2) => #t)
        (check (watch-index-has-key? idx 'k-miss) => #f)
        ;; Multi-key retraction deduplicates actor-1 appearing in both k1 and k2
        (let ((c12 (watch-index-collect-candidates idx '(k1 k2))))
          (check (length c12) => 2)
          (check (and (memq 'actor-1 c12) #t) => #t)
          (check (and (memq 'actor-2 c12) #t) => #t)
          (check (memq 'actor-3 c12) => #f))
        ;; Empty retraction returns empty even when keys exist
        (check (watch-index-collect-candidates idx '()) => '())
        ;; Opaque watcher registration is idempotent on duplicate ID
        (watch-index-add! idx 90 'opaque-90 '() #t)
        (watch-index-add! idx 90 'opaque-90 '() #t)
        (check (watch-index-opaque-count idx) => 1)
        ;; Empty retraction MUST return empty even when opaque actors exist (Lean Thm 1)
        (check (watch-index-collect-candidates idx '()) => '())
        ;; Non-empty retraction on unrelated key still returns opaque actor
        (check (watch-index-collect-candidates idx '(k-unknown)) => '(opaque-90))
        ;; Non-empty retraction on k1 returns actor-1, actor-2, AND opaque-90 (deduped)
        (let ((c1 (watch-index-collect-candidates idx '(k1))))
          (check (length c1) => 3)
          (check (and (memq 'actor-1 c1) #t) => #t)
          (check (and (memq 'actor-2 c1) #t) => #t)
          (check (and (memq 'opaque-90 c1) #t) => #t))
        ;; Non-emptying remove on k1 keeps bucket open for actor-2
        (watch-index-remove! idx 1 '(k1 k2) #f)
        (check (watch-index-has-key? idx 'k1) => #t)
        (check (watch-index-has-key? idx 'k2) => #f)
        (check (watch-index-key-count idx) => 2)
        ;; Emptying remove on k1 logically closes and unlinks bucket
        (watch-index-remove! idx 2 '(k1) #f)
        (check (watch-index-has-key? idx 'k1) => #f)
        (check (watch-index-key-count idx) => 1)
        ;; Re-adding to previously unlinked k1 installs fresh bucket cleanly
        (watch-index-add! idx 4 'actor-4 '(k1) #f)
        (check (watch-index-has-key? idx 'k1) => #t)
        (let ((c-re (watch-index-collect-candidates idx '(k1))))
          (check (length c-re) => 2)
          (check (and (memq 'actor-4 c-re) #t) => #t)
          (check (and (memq 'opaque-90 c-re) #t) => #t))
        ;; Removing opaque watcher is idempotent and restores opaque-count = 0
        (watch-index-remove! idx 90 '() #t)
        (watch-index-remove! idx 90 '() #t)
        (check (watch-index-opaque-count idx) => 0)
        (check (watch-index-collect-candidates idx '(k-unknown)) => '())
        ;; Removing absent key watcher is a safe no-op
        (watch-index-remove! idx 999 '(k-unknown) #f)
        (check (watch-index-key-count idx) => 2)))

    (test-case "O(1) per-shard refcounted epoch tracker exact min & recompute"
      (let ((tr (new-shard-epoch-tracker)))
        (check (epoch-tracker-min-fast tr) => -1)
        (check (epoch-tracker-distinct-count-locked tr) => 0)
        ;; Add epochs in non-monotone order with duplicates
        (epoch-tracker-add-locked! tr 20)
        (check (epoch-tracker-min-fast tr) => 20)
        (check (epoch-tracker-distinct-count-locked tr) => 1)
        (epoch-tracker-add-locked! tr 5)
        (epoch-tracker-add-locked! tr 5)
        (epoch-tracker-add-locked! tr 12)
        (check (epoch-tracker-min-fast tr) => 5)
        (check (epoch-tracker-distinct-count-locked tr) => 3)
        ;; Removing one of two pins at min epoch 5 preserves min = 5
        (epoch-tracker-remove-locked! tr 5)
        (check (epoch-tracker-min-fast tr) => 5)
        (check (epoch-tracker-distinct-count-locked tr) => 3)
        ;; Removing second pin at min epoch 5 triggers exact recompute -> 12
        (epoch-tracker-remove-locked! tr 5)
        (check (epoch-tracker-min-fast tr) => 12)
        (check (epoch-tracker-distinct-count-locked tr) => 2)
        ;; Removing non-min epoch 20 preserves min = 12
        (epoch-tracker-remove-locked! tr 20)
        (check (epoch-tracker-min-fast tr) => 12)
        (check (epoch-tracker-distinct-count-locked tr) => 1)
        ;; Removing unknown epoch is a no-op
        (epoch-tracker-remove-locked! tr 77)
        (check (epoch-tracker-min-fast tr) => 12)
        ;; Draining final epoch 12 returns -1
        (epoch-tracker-remove-locked! tr 12)
        (check (epoch-tracker-min-fast tr) => -1)
        (check (epoch-tracker-distinct-count-locked tr) => 0)))

    (test-case "zero-hop mailbox wake helper delivers tagged decision to thread"
      (let* ((wfn (make-mailbox-wake-fn (current-thread)))
             (ok  (wfn 'rewind-to-cut)))
        (check ok => #t)
        (check (thread-receive) => '(kont-fact-invalidated . rewind-to-cut))))))
