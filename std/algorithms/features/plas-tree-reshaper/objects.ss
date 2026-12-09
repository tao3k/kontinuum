;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../plas-tree-reshaper.ss")

(export plas-tree-reshaper-feature EnablePlasTreeReshaper)

(.def plas-tree-reshaper-feature
  feature: 'plas-tree-reshaper
  implementation: 'unboxed-expert-bitset-greedy-canonical-tree-reshaper
  (PlasTreeReshaper. := PlasTreeReshaper.)
  (SingleUserConstantBudgetReshaper. := SingleUserConstantBudgetReshaper.)
  (CloudConfidenceTruncateReshaper. := CloudConfidenceTruncateReshaper.)
  (reshape-speculative-wave := reshape-speculative-wave)
  (canonical-sort-tree-nodes := canonical-sort-tree-nodes))

(def (EnablePlasTreeReshaper (inherited :~ object?))
  (.o (:: self inherited)
      (plas-tree-reshaper := plas-tree-reshaper-feature)))
