;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/ngram-engram)
(export StdNgramEngramExports EnableStdNgramEngram)

(def StdNgramEngramExports
  (.o (feature := 'open-addressed-engram-prior)
      (implementation := 'zero-eviction-flat-fingerprint-ngram-prior)
      (prototype := OpenAddressedEngramPrior.)
      (create := make-engram-table-raw)
      (reset! := engram-reset!)
      (insert! := engram-insert!)
      (seed-sequence! := engram-insert-sequence!)
      (query-into! := engram-query-into!)
      (query := engram-query-list)))

(def (EnableStdNgramEngram (inherited :~ object?))
  (.o (:: self inherited)
      (ngram-engram := StdNgramEngramExports)))
