;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export continuation-kv-proof-test)

(def continuation-kv-proof-test
  (test-suite "Proofs.Quint.continuation-kv-lifecycle"
    (test-case "Quint formal model descriptor binds spec and safety invariants"
      (let* ((mod (.get Proofs.Quint continuation-kv-lifecycle))
             (desc (.get mod descriptor)))
        (check (.@ desc model-id) => 'continuation-kv-lifecycle)
        (check (file-exists? (.@ desc spec-file)) => #t)
        (check (length (.@ desc invariants)) => 4)))))
