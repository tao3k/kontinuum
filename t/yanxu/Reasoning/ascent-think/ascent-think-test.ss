;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/reasoning/ascent-think/deduction)
(export ascent-think-test)

(def ascent-think-test
  (test-suite "Reasoning.ascent-think"
    (test-case "Yuanxu Reasoning.ascent-think mount exposes pure server-free Ascent deduction"
      (let* ((mod    (.get Reasoning ascent-think))
             (deduce (.get mod ascent-deduce-think-state))
             (decide (.get mod ascent-decide-from-receipts))
             (spec   (make-ascent-think-spec
                       '((x is_prime true))
                       '((is_prime satisfies_contract))
                       '()
                       '((x satisfies_contract true))))
             (v      (deduce spec '() #f)))
        (check (ascent-think-verdict-action v) => 'short-circuit-think)
        (check (decide '(0 1 2 3) '((0 1)) '((1 2)) '(0)) => 'forced-yes)
        (check (decide '(0 1 2 3) '((0 1)) '((1 2)) '(1 2)) => 'forced-no)
        (check (decide '(0 1 2 3) '((0 1)) '((1 2)) '(3)) => 'ambiguous)))))
