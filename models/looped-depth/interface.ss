;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export LoopedDepthModel)

(.def LoopedDepthModel
  identity: 'looped-depth
  tags: '(kontinuum kontinuum.layer.model kontinuum.model.looped-depth)
  core:
  (.o admissions: (.o)
      scope-contract: LoopedDepthScopeType
      exports:
      (.o LoopedRecurrentDepthSpec.: impl.LoopedRecurrentDepthSpec.
          LoopedQwen38-27B-Spec.: impl.LoopedQwen38-27B-Spec.
          build-looped-depth-config: impl.build-looped-depth-config
          looped-total-cache-slots: impl.looped-total-cache-slots
          looped-slot-for-layer: impl.looped-slot-for-layer
          looped-hybrid-slab-bytes: impl.looped-hybrid-slab-bytes
          looped-pass-escalation-admissible?: impl.looped-pass-escalation-admissible?
          looped-27b-memory-budget-mb: impl.looped-27b-memory-budget-mb
          qwen35-hybrid-cow-budget-mb: impl.qwen35-hybrid-cow-budget-mb
          ptq1-quantize-block-oracle: impl.ptq1-quantize-block-oracle
          ptq1-dequant-block-oracle: impl.ptq1-dequant-block-oracle
          ptq1-lut-equivalence-oracle: impl.ptq1-lut-equivalence-oracle
          fwht-block-oracle: impl.fwht-block-oracle
          qwen35-gdn-v-perm-oracle: impl.qwen35-gdn-v-perm-oracle
          qwen35-attn-qg-split-gate-oracle: impl.qwen35-attn-qg-split-gate-oracle
          qwen35-partial-rope-oracle: impl.qwen35-partial-rope-oracle
          workspace-entry-oracle: impl.workspace-entry-oracle
          cross-pass-mixer-oracle: impl.cross-pass-mixer-oracle
          loop-cd-hidden-oracle: impl.loop-cd-hidden-oracle
          emit-ptq1-kernel-descriptor: impl.emit-ptq1-kernel-descriptor))
  features: (.o))
