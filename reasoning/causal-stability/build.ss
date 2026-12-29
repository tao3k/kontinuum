;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.DynamicalStability`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "features/budget-envelope/types"
        (gxc: "features/budget-envelope/objects"
              (extra-inputs: ("reasoning/causal-stability/specs/dynamical-stability-default.json")))
        "features/budget-envelope/interface"
        "features/phase-governor/types"
        "features/phase-governor/objects"
        "features/phase-governor/interface"
        "features/speculative-loop-veto/types"
        "features/speculative-loop-veto/objects"
        "features/speculative-loop-veto/interface"
        "features/novelty-conservation/types"
        "features/novelty-conservation/objects"
        "features/novelty-conservation/interface"
        "features/scoped-endorser/types"
        "features/scoped-endorser/objects"
        "features/scoped-endorser/interface"
        "features/wavefront-stability/types"
        "features/wavefront-stability/objects"
        "features/wavefront-stability/interface"
        "features/cjk-stability/types"
        (gxc: "features/cjk-stability/objects"
              (extra-inputs: ("reasoning/causal-stability/specs/cjk-stability-default.json")))
        "features/cjk-stability/interface"
        "objects"
        "interface")))
