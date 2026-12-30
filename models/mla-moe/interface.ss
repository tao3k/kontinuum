;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export MlaMoeModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def MlaMoeModel
  identity: 'mla-moe
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.mla-moe)
  core:
  (.o admissions: (.o)
      scope-contract: MlaMoeScopeType
      exports:
      (export-impl-slots impl.
        MLASpec.
        SparseMLASpec.
        SparseMoESpec.
        MLAMoESpec.
        SparseMLAMoESpec.
        GQASparseMoESpec.
        build-mla-attention-config
        build-sparse-moe-config
        mla-latent-dim
        mla-latent-slot-bytes
        mla-compression-ratio-x100))
  features: (.o))
