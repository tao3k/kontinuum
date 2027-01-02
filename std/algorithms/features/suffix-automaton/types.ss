;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdSuffixAutomatonFeatureContract)

(def StdSuffixAutomatonFeatureContract
  (make-feature-scope-contract
    'std/algorithms/suffix-automaton-feature
    'suffix-automaton
    'suffix-tree-drafter
    'unboxed-ngram-suffix-automaton-and-trie-tree-drafter
    required-export-slot: 'prototype))
