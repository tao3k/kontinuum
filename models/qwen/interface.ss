;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export QwenModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def QwenModel
  identity: 'qwen
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.qwen)
  core:
  (.o admissions: (.o)
      scope-contract: QwenScopeType
      exports:
      (export-impl-slots impl.
        QwenBase.
        Qwen2Spec.
        Qwen25-3B-Instruct.
        Qwen3Spec.
        Qwen3-4B.
        Qwen3-8B.
        Qwen35Profile.
        Qwen2Profile.
        Qwen3Profile.
        Qwen4Profile.
        qwen25-3b-config
        qwen3-4b-config
        qwen3-8b-config
        qwen35-weight-binding-table))
  features: (.o))
