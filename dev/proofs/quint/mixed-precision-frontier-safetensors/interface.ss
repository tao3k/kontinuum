;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MixedPrecisionFrontierSafetensorsProof)

(.def MixedPrecisionFrontierSafetensorsProof
  identity: 'mixed-precision-frontier-safetensors
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.mixed-precision-frontier-safetensors)
  core:
  (.o admissions: (.o)
      scope-contract: MixedPrecisionFrontierSafetensorsProofScopeType
      exports:
      (.o descriptor: impl.MixedPrecisionFrontierSafetensorsDescriptor))
  features: (.o))
