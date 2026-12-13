;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.continuation-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("continuation-vm-spec"
        "continuation-vm-prefill"
        "continuation-vm-branches"
        "continuation-vm"
        "device-graph-span-bridge"
        "device-span-wave-actuator"
        "prefill-coalescer"
        "rollback-engine"
        "types"
        "objects"
        "interface")))
