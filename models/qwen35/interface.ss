;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Qwen35Model)

(.def Qwen35Model
  identity: 'qwen35
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.qwen35)
  core:
  (.o admissions: (.o)
      scope-contract: Qwen35ScopeType
      exports:
      (export-impl-slots impl.
        Qwen35Profile.
        qwen35-weight-binding-table))
  features: (.o))
