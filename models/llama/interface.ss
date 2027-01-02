;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export LlamaModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def LlamaModel
  identity: 'llama
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.llama)
  core:
  (.o admissions: (.o)
      scope-contract: LlamaScopeType
      exports:
      (export-impl-slots impl.
        LlamaSpec.
        Llama31-8B-Instruct.
        llama31-8b-config))
  features: (.o))
