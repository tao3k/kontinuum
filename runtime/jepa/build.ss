;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for independent `Runtime.Jepa`
;;; (`(jepa)` in `init.ss`, `JEPA_SIBLING_RUNTIME_IMPORTS = 0`).
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("world-contracts"
        "speculative-causal-contracts"
        "types"
        "quotient-manifold"
        "selective-discharge"
        "duplex-provenance"
        "action-rollout-planner"
        "duplex-session"
        "hierarchical-plastic-world"
        "speculative-draft-quotient"
        "causal-premise-rollout"
        "pyramidal-landmark-tree"
        "closed-loop-epoch-contracts"
        "objects"
        "interface")))
