;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Runtime.temporal-causality`.
(import :std/test
        "../../../../runtime/temporal-causality/store.ss")
(export temporal-causality-test)

(def temporal-causality-test
  (test-suite "Runtime.temporal-causality bi-temporal fact store and causal cone"
    (test-case "bi-temporal cone stays clean on unrelated key and turns dirty on late knowledge_time retraction"
      (let ((fs (make-live-fact-store)))
        (fact-store-upsert! fs "101" #t #f #f 10 5)
        (fact-store-upsert! fs "999" #f #f #f 10 6)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 6) => #f)
        (fact-store-upsert! fs "102" #f #f #f 10 7)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 7) => #t)
        (fact-store-reset! fs #t)
        (check (fact-store-cone-dirty? fs '(101 102) 10 5 10 7) => #f)))))
