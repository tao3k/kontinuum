;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.smp-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("smp-pool"
        "smp-executor"
        "smp-prep-core"
        "smp-prep-batch"
        "smp-prep"
        "smp-quant"
        "smp-spec-verify-lanes"
        "smp-spec-verify"
        "kernel-staging")))
