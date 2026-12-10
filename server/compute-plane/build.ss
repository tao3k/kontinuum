;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.compute-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("worker-pool"
        "worker-io-lane"
        "worker-continuation-lane"
        "worker-executor"
        "batch-prep-core"
        "batch-prep-lanes"
        "batch-prep"
        "quant-dispatch"
        "spec-verify-lanes"
        "spec-verify"
        "kernel-staging"
        "device-stratum-actuator"
        "device-span-wave-actuator"
        "device-mcone-wave-driver"
        "device-graph-span-bridge")))
