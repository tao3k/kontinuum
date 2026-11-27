;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/continuation/objects)
(export continuation-test)

(def continuation-test
  (test-suite "Runtime.continuation"
    (test-case "delimited continuation reset/shift multi-shot capture"
      (let* ((mod (.get Runtime continuation))
             (eff (reset (let ((x (fork-branches! '(10 20 30)))) (+ x 5))))
             (k (fork-effect-k eff))
             (vals (map k (fork-effect-branches eff))))
        (check (procedure? (.get mod reset-thunk)) => #t)
        (check vals => '(15 25 35))))))
