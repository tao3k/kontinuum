;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +epistemic-tlb)` (ADR-0191).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuEpistemicTlbFeatureContract)
        (only-in "./objects.ss" EnableEmmuEpistemicTlb))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuEpistemicTlb
  contract: EmmuEpistemicTlbFeatureContract)
