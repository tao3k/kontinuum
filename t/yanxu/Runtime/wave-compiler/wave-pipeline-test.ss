;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Owner Qualification Test for `Runtime.wave-pipeline` (ADR-0097).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)

(export wave-pipeline-test)

(def wave-pipeline-test
  (test-suite "Runtime.wave-pipeline Explicit DI (ADR-0097)"
    (test-case "Runtime.wave-pipeline exposes Actor-Fanout Chase-Lev sync & async wave executors"
      (let ((wp (.get (.get Runtime wave-compiler) dynamic-pipeline)))
        (check (object? wp) => #t)
        (check (procedure? (.get wp create-worker-slab-pool)) => #t)
        (check (procedure? (.get wp dynamic-wave-execute-fanout!)) => #t)
        (check (procedure? (.get wp dynamic-wave-execute-async!)) => #t)
        (check (procedure? (.get wp dynamic-wave-await!)) => #t)))))
