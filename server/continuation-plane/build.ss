;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.continuation-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("effect-syntax"
        "effect-handlers"
        "serving-effects"
        "think-continuation-trap"
        "hole-dag-effects"
        "bitplane-fastweight-effects"
        "oopp-effect-handlers"
        "oopp-hybrid-wave-effects"
        "continuation-demand-ascent"
        "continuation-vm-branches"
        "continuation-vm-prefill"
        "continuation-vm-spec"
        "continuation-vm"
        "layer-stream-coherency"
        "layer-slice-continuation"
        "rollback-engine")))
