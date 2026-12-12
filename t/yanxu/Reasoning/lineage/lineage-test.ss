;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Reasoning.lineage` (Lineage Abstraction Layer).
(import :std/test
        :tao3k/kontinuum/reasoning/lineage/objects)
(export lineage-test)

(def lineage-test
  (test-suite "Reasoning.lineage abstraction layer (long-horizon coordinator & resumable governance)"
    (test-case "long-horizon coordinator steps, seals milestones, and tracks epoch monotonically"
      (let ((c (make-long-horizon-coordinator)))
        (check (lh-coord-epoch c) => 1)
        (lh-coord-step! c 16 1 1 #t)
        (lh-coord-seal-milestone! c #t 512)
        (check (>= (lh-coord-epoch c) 2) => #t)
        (check (s64vector? (lh-coord-summary c)) => #t)))

    (test-case "resumable long-horizon coordinator constructs cleanly under Reasoning.lineage"
      (let ((rc (make-lh-resumable-runtime)))
        (check (vector? rc) => #t)))))
