;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export HybridSsmModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def HybridSsmModel
  identity: 'hybrid-ssm
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.hybrid-ssm)
  core:
  (.o admissions: (.o)
      scope-contract: HybridSsmScopeType
      exports:
      (export-impl-slots impl.
        GatedDeltaNetSpec.
        HybridDeltaNetGQASpec.
        HybridDeltaNetMoESpec.
        valid-layer-schedule?
        build-deltanet-ssm-config
        ssm-snapshot-bytes
        hybrid-slab-bytes))
  features: (.o))
