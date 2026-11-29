;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Qwen2Model)

(.def Qwen2Model
  identity: 'qwen2
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.qwen2)
  core:
  (.o admissions: (.o)
      scope-contract: Qwen2ScopeType
      exports:
      (.o Qwen2Spec.: impl.Qwen2Spec.
          Qwen25-0.5B-Instruct.: impl.Qwen25-0.5B-Instruct.
          Qwen25-3B-Instruct.: impl.Qwen25-3B-Instruct.
          qwen25-0.5b-config: impl.qwen25-0.5b-config
          qwen25-3b-config: impl.qwen25-3b-config))
  features: (.o))
