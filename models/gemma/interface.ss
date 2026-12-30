;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export GemmaModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def GemmaModel
  identity: 'gemma
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.gemma)
  core:
  (.o admissions: (.o)
      scope-contract: GemmaScopeType
      exports:
      (export-impl-slots impl.
        GemmaBase.
        Gemma4Profile.))
  features: (.o))
