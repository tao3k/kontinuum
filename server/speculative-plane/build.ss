;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.speculative-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("spec-egress-broker"
        "spec-prefix-admission"
        "spec-decode-step"
        "spec-pipeline"
        "draft-provider"
        "external-draft"
        "self-spec-core"
        "self-spec-coalesced"
        "self-spec"
        "spec-batch"
        "spec-tree-actors"
        "spec-wave-cascade")))
