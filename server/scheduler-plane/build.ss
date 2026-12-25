;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.scheduler-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("cadence-evolution-bootstrap"
        "causal-dispatch"
        "online-profile-tuner"
        "scheduler-admission"
        "scheduler-ingress-admit"
        "scheduler-wave-exec"
        "scheduler-core"
        "features/delta-strata/types"
        "features/oopp-hybrid-wave/types"
        "features/sse-zero-rollback/types"
        "types"
        "features/delta-strata/objects"
        "features/oopp-hybrid-wave/objects"
        "features/sse-zero-rollback/objects"
        "objects"
        "features/delta-strata/interface"
        "features/oopp-hybrid-wave/interface"
        "features/sse-zero-rollback/interface"
        "interface")))
