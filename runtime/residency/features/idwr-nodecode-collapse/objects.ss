;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-nodecode-collapse)`.

(import (only-in :clan/poo/object .o object?)
        (only-in "./dfa-collapse-helpers.ss" slot-dfa-prewarm-shortlist-tapes!)
        (only-in "./nodecode-collapse.ss" slot-collapse-strategy? slot-collapse-encode-nodecode-strategy slot-collapse-encode-holedag-strategy slot-collapse-score-options-locked! slot-collapse-run-stream! slot-collapse-depth-exit-stats))

(export IdwrNodecodeCollapseExports
        EnableIdwrNodecodeCollapse)

(def IdwrNodecodeCollapseExports
  (.o (feature := 'residency-idwr-nodecode-collapse)
      (implementation := 'residency-idwr-quotient-dfa-and-holedag-nodecode-collapse)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/interface)
      (strategy? := slot-collapse-strategy?)
      (encode-nodecode-strategy := slot-collapse-encode-nodecode-strategy)
      (encode-holedag-strategy := slot-collapse-encode-holedag-strategy)
      (score-options-locked! := slot-collapse-score-options-locked!)
      (run-stream! := slot-collapse-run-stream!)
      (prewarm-shortlist-tapes! := slot-dfa-prewarm-shortlist-tapes!)
      (depth-exit-stats := slot-collapse-depth-exit-stats)))

(def (EnableIdwrNodecodeCollapse (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-nodecode-collapse := IdwrNodecodeCollapseExports)))
