;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.speculative-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("draft-provider"
        "runtime-profile"
        "mode-selector"
        "self-spec-core"
        "self-spec"
        "spec-verify"
        "self-spec-coalesced"
        "spec-wave-cascade"
        "spec-batch"
        "jepa-speculative-cascade"
        "closed-loop-jepa-tree-serving"
        "types"
        "objects"
        "interface")))
