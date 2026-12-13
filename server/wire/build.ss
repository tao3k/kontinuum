;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("route-contract"
        "sidecar-capabilities"
        "epistemic-wire-codec"
        "http-json"
        "http-framing"
        "hw-calibration"
        "spec-prefix-admission"
        "spec-decode-step"
        "spec-pipeline"
        "layer-slice-continuation"
        "metrics-hooks"
        "agent-context-shield"
        "features/route-dispatch/types"
        "features/route-dispatch/objects"
        "features/route-dispatch/interface"
        "types"
        "objects"
        "interface")))
