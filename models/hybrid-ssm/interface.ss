;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HybridSsmModel)

(.def HybridSsmModel
  identity: 'hybrid-ssm
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.hybrid-ssm)
  core:
  (.o admissions: (.o)
      scope-contract: HybridSsmScopeType
      exports:
      (.o GatedDeltaNetSpec.: impl.GatedDeltaNetSpec.
          HybridDeltaNetGQASpec.: impl.HybridDeltaNetGQASpec.
          HybridDeltaNetMoESpec.: impl.HybridDeltaNetMoESpec.
          valid-layer-schedule?: impl.valid-layer-schedule?
          build-deltanet-ssm-config: impl.build-deltanet-ssm-config
          ssm-snapshot-bytes: impl.ssm-snapshot-bytes
          hybrid-slab-bytes: impl.hybrid-slab-bytes))
  features: (.o))
