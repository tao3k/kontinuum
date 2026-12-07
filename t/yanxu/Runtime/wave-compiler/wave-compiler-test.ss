;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Owner Qualification Test for independent `Runtime.wave-compiler` DI Module (ADR-0097):
;;; Verifies `(wave-compiler +int-matmul +heterogeneous-glu +mixed-quant +vocab-head +gdn-chunk)`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)

(export wave-compiler-test)

(def wave-compiler-test
  (test-suite "Runtime.wave-compiler Explicit DI Module & Features"
    (test-case "Runtime.wave-compiler exposes all 5 quantized/heterogeneous wave features"
      (let ((wc (.get Runtime wave-compiler)))
        (check (object? wc) => #t)
        (check ((.get wc substrate-has-i8mm?)) => #t)
        (for-each
          (lambda (feat)
            (let ((fobj (.ref wc feat)))
              (check (object? fobj) => #t)
              (check (.ref fobj 'feature) => feat)))
          '(int-matmul heterogeneous-glu mixed-quant vocab-head gdn-chunk))))))
