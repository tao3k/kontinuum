;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export async-metal-pipeline-proof-test)

(def async-metal-pipeline-proof-test
  (test-suite "Proofs.Quint.async-metal-pipeline"
    (test-case "Quint P1 async Metal pipeline descriptor binds clean & adversarial specs and 5 invariants"
      (let* ((mod (.get Proofs.Quint async-metal-pipeline))
             (desc (.get mod descriptor)))
        (check (.@ desc model-id) => 'async-metal-pipeline)
        (check (file-exists? (.@ desc spec-file)) => #t)
        (check (file-exists? (.@ desc adversarial-file)) => #t)
        (check (length (.@ desc invariants)) => 5)))))
