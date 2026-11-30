;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TileTaskEffectSafetyProof)

(.def TileTaskEffectSafetyProof
  identity: 'tile-task-effect-safety
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.effect-linearity)
  core:
  (.o admissions: (.o)
      scope-contract: TileTaskEffectProofScopeType
      exports:
      (.o descriptor: impl.TileTaskEffectSafetyDescriptor))
  features: (.o))
