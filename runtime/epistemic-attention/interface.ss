;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard Kontinuum Scope Module Facade for `runtime/epistemic-attention/`
;;; (`ADR-0097` Epistemic Next-Gen Attention, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EpistemicAttention)

(.def EpistemicAttention
  identity: 'epistemic-attention
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.epistemic-attention
          kontinuum.cap.super32-attention
          kontinuum.cap.chunked-wy-gdn)
  core:
  (.o admissions: (.o)
      scope-contract: EpistemicAttentionScopeType
      exports:
      (.o make-super32-attention-spec: impl.make-super32-attention-spec
          make-chunked-gdn-spec: impl.make-chunked-gdn-spec
          make-super32-attention-stage: impl.make-super32-attention-stage
          make-chunked-gdn-stage: impl.make-chunked-gdn-stage
          prototypes: (.o base-layer: impl.SequenceMixingLayer.
                          super32-attn: impl.Super32SparseAttention.
                          chunked-wy-gdn: impl.ChunkedWyGdnRecurrence.
                          actuator-port: impl.EpistemicAttentionActuatorPort.
                          boundary-contract: impl.EpistemicAttentionBoundaryContract.)
          contracts: (.o sequence-mixing-layer: impl.SequenceMixingLayerContract
                         dispatch-spec: impl.EpistemicAttnDispatchSpecType)))
  features: (.o))
