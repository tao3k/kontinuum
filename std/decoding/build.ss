;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Std.Decoding`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "rules"
        "funcs"
        "syntax"
        "core-laws-kv-and-shortlist"
        "core-laws"
        "tile-cliff-and-ast-laws"
        "objects"
        "features/bpat-governor/types"
        "features/bpat-governor/objects"
        "features/bpat-governor/interface"
        "features/dflash/types"
        "features/dflash/tree-calibration"
        "features/dflash/tree-builder"
        "features/dflash/governance-horizon-and-shortlist"
        "features/dflash/governance"
        "features/dflash/objects"
        "features/dflash/interface"
        "features/eagle3/types"
        "features/eagle3/objects"
        "features/eagle3/interface"
        "features/eagle4/types"
        "features/eagle4/objects"
        "features/eagle4/interface"
        "features/jacobi/types"
        "features/jacobi/objects"
        "features/jacobi/interface"
        "features/concept-quotient/types"
        "features/concept-quotient/objects"
        "features/concept-quotient/interface"
        "features/latent-bellman/types"
        "features/latent-bellman/objects"
        "features/latent-bellman/interface"
        "interface")))
