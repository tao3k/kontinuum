;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MlaMoeModel)

(.def MlaMoeModel
  identity: 'mla-moe
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.mla-moe)
  core:
  (.o admissions: (.o)
      scope-contract: MlaMoeScopeType
      exports:
      (.o MLASpec.: impl.MLASpec.
          SparseMLASpec.: impl.SparseMLASpec.
          SparseMoESpec.: impl.SparseMoESpec.
          MLAMoESpec.: impl.MLAMoESpec.
          SparseMLAMoESpec.: impl.SparseMLAMoESpec.
          GQASparseMoESpec.: impl.GQASparseMoESpec.
          build-mla-attention-config: impl.build-mla-attention-config
          build-sparse-moe-config: impl.build-sparse-moe-config
          mla-latent-dim: impl.mla-latent-dim
          mla-latent-slot-bytes: impl.mla-latent-slot-bytes
          mla-compression-ratio-x100: impl.mla-compression-ratio-x100))
  features: (.o))
