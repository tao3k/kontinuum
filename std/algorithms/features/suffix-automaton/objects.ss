;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/suffix-automaton)
(export StdSuffixAutomatonExports EnableStdSuffixAutomaton)

(def StdSuffixAutomatonExports
  (.o (feature := 'suffix-tree-drafter)
      (implementation := 'unboxed-ngram-suffix-automaton-and-trie-tree-drafter)
      (prototype := SuffixTreeDrafter.)
      (create := make-suffix-drafter)
      (reset! := suffix-drafter-reset!)
      (ingest! := suffix-drafter-ingest!)
      (propose-into! := suffix-drafter-propose-into!)
      (propose := suffix-drafter-propose)
      (propose-tree := suffix-drafter-propose-tree)))

(def (EnableStdSuffixAutomaton (inherited :~ object?))
  (.o (:: self inherited)
      (suffix-automaton := StdSuffixAutomatonExports)))
