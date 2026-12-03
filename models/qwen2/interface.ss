;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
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
      (export-impl-slots impl.
        Qwen2Spec.
        Qwen25-3B-Instruct.
        qwen25-3b-config))
  features: (.o))
