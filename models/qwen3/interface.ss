;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Qwen3Model)

(.def Qwen3Model
  identity: 'qwen3
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.qwen3)
  core:
  (.o admissions: (.o)
      scope-contract: Qwen3ScopeType
      exports:
      (.o Qwen3Spec.: impl.Qwen3Spec.
          Qwen3-4B.: impl.Qwen3-4B.
          Qwen3-8B.: impl.Qwen3-8B.
          qwen3-4b-config: impl.qwen3-4b-config
          qwen3-8b-config: impl.qwen3-8b-config))
  features: (.o))
