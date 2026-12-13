;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.actor-protocol`.
(.def Build
  defbuild-script:
  (.o spec:
      '("serve-ensemble"
        "cluster-router"
        "idwr-mesh-actor"
        "idwr-formal-oracles"
        "idwr-triplane-tx"
        "idwr-nested-triplane"
        "serving-convergence-turn"
        "serving-convergence-actor")))
