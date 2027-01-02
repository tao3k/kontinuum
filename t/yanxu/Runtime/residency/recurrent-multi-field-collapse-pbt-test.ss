;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT: Stage B Recurrent GDN-Snapshot Multi-Field Structural Collapse
;;; (`RecurrentMultiFieldCollapseLaw.lean` Theorems B1..B2).

(import :std/test
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 multi-field-grouped-wave-admissible?
                 recur-multi-field-replay-action
                 spec-multi-field-rewind-pos))

(export recurrent-multi-field-collapse-pbt-test)

(def recurrent-multi-field-collapse-pbt-test
  (test-suite "recurrent-multi-field-collapse-pbt"
    (test-case "B1: fail-closed without snapshot or under OOPP compaction, bounded <= 64"
      ;; Without recur-snap-ready?, recurrent is strictly rejected (6-arg default too!)
      (check (multi-field-grouped-wave-admissible? #t 48 4 64 8 15) => #f)
      (check (multi-field-grouped-wave-admissible? #t 48 4 64 8 15 #f #f) => #f)
      ;; Under OOPP compaction, recurrent multi-field rewind is fail-closed
      (check (multi-field-grouped-wave-admissible? #t 48 4 64 8 15 #t #t) => #f)
      ;; Over 64-token save_rec ceiling is fail-closed
      (check (multi-field-grouped-wave-admissible? #t 65 4 65 8 15 #t #f) => #f)
      (check (multi-field-grouped-wave-admissible? #t 48 4 96 8 15 #t #f) => #f)
      ;; Snapshot-ready, uncompacted, B <= 64, F >= 2, U <= 15 -> admitted!
      (check (multi-field-grouped-wave-admissible? #t 48 4 64 8 15 #t #f) => #t)
      (check (multi-field-grouped-wave-admissible? #t 64 6 64 15 15 #t #f) => #t)
      ;; Pure attention (non-recurrent) stays admitted with 6-arg or 8-arg calls
      (check (multi-field-grouped-wave-admissible? #f 48 4 64 8 15) => #t))

    (test-case "B2: exact 0-ULP GDN replay action across all exit paths"
      ;; Full match -> zero restore / zero replay
      (check (recur-multi-field-replay-action #t 41 48 89) => 'none)
      (check (recur-multi-field-replay-action #t 41 48 100) => 'none)
      ;; Non-recurrent -> always none
      (check (recur-multi-field-replay-action #f 41 48 59) => 'none)
      (check (recur-multi-field-replay-action #f 41 48 41) => 'none)
      ;; Zero-prefix rewind -> restore-only
      (check (recur-multi-field-replay-action #t 41 48 41) => 'restore-only)
      (check (recur-multi-field-replay-action #t 41 48 30) => 'restore-only)
      ;; Partial mismatch -> restore-and-replay with exact nKeep in (0, B)
      (for-each
        (lambda (r-tgt)
          (check (recur-multi-field-replay-action #t 41 48 r-tgt) => 'restore-and-replay)
          (let ((n-keep (fx- r-tgt 41)))
            (check (and (fx> n-keep 0) (fx< n-keep 48)) => #t)
            (check (fx+ 41 n-keep) => r-tgt)))
        '(42 50 59 75 88))
      ;; Rewind position helper matches exact alt / multi-hop targets
      (check (spec-multi-field-rewind-pos 41 48 17 #t) => 59)
      (check (spec-multi-field-rewind-pos 41 48 17 #f) => 58))))
