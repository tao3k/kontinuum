;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Models.MtlGraph`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("func"
        "session-lineage"
        "whitebox-repulsion-session"
        "mcone-tree-promotion"
        "mcone-beam-rollout"
        "mcone-autonomous-search"
        "mcone-multi-root-plan"
        "features/mcone/types"
        "features/mcone/draft"
        "features/mcone/scratch"
        "features/mcone/calibrator"
        "features/mcone/spine"
        "features/mcone/neural-spine"
        "features/mcone/func"
        "features/mcone/objects"
        "features/mcone/stream"
        "features/mcone/spacetime-unifier"
        "features/mcone/quaternary-cot-session"
        "mcone-zero-seed-frontier"
        "features/mcone/complete-exports"
        "features/mcone/interface"
        "dsl-primitives"
        "dsl-session-core"
        "dsl"
        "chat-templates"
        "compiler-hc-mtp-rollout"
        "compiler-hc-mtp"
        "compiler"
        "registry"
        "types"
        "objects"
        "interface")))
