;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Models.Oracles`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("container-and-lineage-oracles"
        "core-spec-sampler-oracles"
        "core-oracles"
        "dfa-and-lineage-mla-oracles"
        "frontier-tiered-and-cuda-oracles"
        "spec-and-looped-oracles"
        "spec-batch-oracles"
        "tokenizer-and-ternary-oracles"
        "types"
        "objects"
        "interface")))
