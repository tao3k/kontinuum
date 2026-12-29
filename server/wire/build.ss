;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("route-contract"
        "epistemic-wire-codec"
        "http-json"
        "features/token-codec/types"
        "features/token-codec/objects"
        "features/token-codec/interface"
        "http-framing"
        "hw-calibration"
        "spec-prefix-admission"
        "spec-decode-step"
        "spec-pipeline"
        "metrics-hooks"
        "agent-context-shield"
        "features/route-dispatch/types"
        "features/route-dispatch/objects"
        "features/route-dispatch/interface"
        "http-framework-ctx"
        "http-framework"
        "features/http-framework/types"
        "features/http-framework/objects"
        "features/http-framework/interface"
        "func"
        "types"
        "objects"
        "interface")))
