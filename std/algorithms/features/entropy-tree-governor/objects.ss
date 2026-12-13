;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../entropy-tree-governor.ss")

(export entropy-tree-governor-feature EnableEntropyTreeGovernor)

(.def entropy-tree-governor-feature
  feature: 'shannon-predictive-entropy-tree-governor
  implementation: 'exact-linearity-bpat-maxwell-demon-governor
  (EntropyTreeGovernor. := EntropyTreeGovernor.)
  (create-entropy-tree-governor := create-entropy-tree-governor)
  (shannon-entropy-bits-from-probs := shannon-entropy-bits-from-probs)
  (shannon-entropy-bits-from-logits := shannon-entropy-bits-from-logits)
  (classify-entropy-tier := classify-entropy-tier)
  (entropy-observer-admissible? := entropy-observer-admissible?)
  (entropy-governor-select-width := entropy-governor-select-width)
  (entropy-governor-bpat-bytes := entropy-governor-bpat-bytes)
  (entropy-governor-bpat-gb := entropy-governor-bpat-gb))

(def (EnableEntropyTreeGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (entropy-tree-governor := entropy-tree-governor-feature)))
