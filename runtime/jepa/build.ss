;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.Jepa`
;;; (Independent Joint-Embedding World, Quotient Coalescing & Duplex Provenance Framework).
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "quotient-manifold"
        "selective-discharge"
        "duplex-provenance"
        "action-rollout-planner"
        "duplex-session"
        "hierarchical-plastic-world"
        "speculative-draft-quotient"
        "interface")))
