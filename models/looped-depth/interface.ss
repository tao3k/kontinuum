;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export LoopedDepthModel
        (import: "types.ss")
        (import: "objects.ss"))

(.def LoopedDepthModel
  identity: 'looped-depth
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.looped-depth)
  core:
  (.o admissions: (.o)
      scope-contract: LoopedDepthScopeType
      exports:
      (export-impl-slots impl.
        LoopedRecurrentDepthSpec.
        LoopedQwen38-27B-Spec.
        build-looped-depth-config
        looped-total-cache-slots
        looped-slot-for-layer
        looped-hybrid-slab-bytes
        looped-pass-escalation-admissible?
        looped-27b-memory-budget-mb
        qwen35-hybrid-cow-budget-mb
        ptq1-quantize-block-oracle
        ptq1-dequant-block-oracle
        ptq1-lut-equivalence-oracle
        fwht-block-oracle
        qwen35-gdn-v-perm-oracle
        qwen35-attn-qg-split-gate-oracle
        qwen35-partial-rope-oracle
        workspace-entry-oracle
        cross-pass-mixer-oracle
        loop-cd-hidden-oracle
        emit-ptq1-kernel-descriptor))
  features: (.o))
