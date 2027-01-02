;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Reference Oracle Interface for `Models.Oracles`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "core-oracles.ss" co.))
(export ModelsOracles
        (import: "types.ss")
        (import: "objects.ss"))

(.def ModelsOracles
  identity: 'oracles
  tags: '(kontinuum
          kontinuum.layer.models
          kontinuum.cap.reference-oracles)
  core:
  (.o admissions: (.o)
      scope-contract: ModelsOraclesScopeType
      exports:
      (.o oracle-rmsnorm-f32:          co.oracle-rmsnorm-f32
          oracle-swiglu-f32:           co.oracle-swiglu-f32
          oracle-softmax-f32:          co.oracle-softmax-f32
          oracle-rope-neox-f32:        co.oracle-rope-neox-f32
          oracle-rope-interleaved-f32: co.oracle-rope-interleaved-f32
          oracle-f16-to-f32:           co.oracle-f16-to-f32
          oracle-f16-pack:             co.oracle-f16-pack
          oracle-fp8-e4m3-to-f32:      co.oracle-fp8-e4m3-to-f32
          oracle-fp8-e4m3-pack:        co.oracle-fp8-e4m3-pack))
  features: (.o))
