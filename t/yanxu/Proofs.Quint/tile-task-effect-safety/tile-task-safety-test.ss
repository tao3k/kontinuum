;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export tile-task-effect-proof-test)

(def tile-task-effect-proof-test
  (test-suite "Proofs.Quint.tile-task-effect-safety"
    (test-case "Quint formal model descriptor binds tile-task effect-linearity spec and invariants"
      (let* ((mod (.get Proofs.Quint tile-task-effect-safety))
             (desc (.get mod descriptor)))
        (check (.@ desc model-id) => 'tile-task-effect-safety)
        (check (file-exists? (.@ desc spec-file)) => #t)
        (check (length (.@ desc invariants)) => 4)))))
