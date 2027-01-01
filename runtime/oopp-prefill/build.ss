;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.OoppPrefill`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("active-shared-ctx-governor"
        "conv-pyramid-gate-compact"
        "convergence-skip-compact-act"
        "graded-k-block-sparse"
        "interface"
        "megawave-pyramid"
        "policies"
        "objects"
        "parallel-coalesce-zerospill"
        "six-law-prefill"
        "tiered-vpt-ring"
        "types"
        "vpt-migration-dag")))
