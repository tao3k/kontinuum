;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.scheduler-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("scheduler-admission"
        "scheduler-ingress-admit"
        "scheduler-wave-exec"
        "scheduler-core"
        "causal-dispatch"
        "online-profile-tuner"
        "cadence-evolution-bootstrap")))
