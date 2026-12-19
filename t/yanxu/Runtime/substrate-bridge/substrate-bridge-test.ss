;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Owner Qualification Test for `Runtime.substrate-bridge` (ADR-0097).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)

(export substrate-bridge-test)

(def substrate-bridge-test
  (test-suite "Runtime.substrate-bridge Explicit DI (ADR-0097)"
    (test-case "Runtime.substrate-bridge verifies C substrate boundary & policy_bits == 0"
      (let ((sb (.get Runtime substrate-bridge)))
        (check (object? sb) => #t)
        (check ((.get sb substrate-framework-boundary-admissible?)) => #t)
        (check ((.get sb substrate-has-emmu-fused-pipeline?)) => #t)))))
