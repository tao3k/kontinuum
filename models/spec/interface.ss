;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export ModelSpec
        (import: "types.ss")
        (import: "objects.ss"))

(.def ModelSpec
  identity: 'spec
  tags: '(kontinuum kontinuum.layer.model kontinuum.cap.model-spec)
  core:
  (.o admissions: (.o)
      scope-contract: ModelSpecScopeType
      exports:
      (export-impl-slots impl.
        ModelSpec.
        TransformerSpec.
        model-spec->config
        model-spec-kv-block-bytes
        model-spec-tensor-bindings
        model-spec-resolve-tensor-name))
  features: (.o))
