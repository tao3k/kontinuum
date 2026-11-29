;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ModelSpec)

(.def ModelSpec
  identity: 'spec
  tags: '(kontinuum kontinuum.layer.model kontinuum.cap.model-spec)
  core:
  (.o admissions: (.o)
      scope-contract: ModelSpecScopeType
      exports:
      (.o ModelSpec.: impl.ModelSpec.
          TransformerSpec.: impl.TransformerSpec.
          model-spec->config: impl.model-spec->config
          model-spec-kv-block-bytes: impl.model-spec-kv-block-bytes
          model-spec-tensor-bindings: impl.model-spec-tensor-bindings
          model-spec-resolve-tensor-name: impl.model-spec-resolve-tensor-name))
  features: (.o))
