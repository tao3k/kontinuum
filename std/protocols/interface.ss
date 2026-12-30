;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Protocols` (ADR-0202 Wave-15).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Protocols
        (import: "types.ss")
        (import: "objects.ss"))

(.def Protocols
  identity: 'protocols
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.mop-protocols
          kontinuum.cap.staged-dispatch)
  core:
  (.o admissions: (.o)
      scope-contract: StdProtocolsScopeType
      exports:
      (.o prototypes: (.o protocol-component-base: impl.ProtocolComponentBase.
                          lowered-snapshot-mixin: impl.LoweredSnapshotMixin.
                          pipeline-stage-base: impl.PipelineStageBase.)
          classes: (.o protocol-component: impl.ProtocolComponentClass
                       pipeline-stage: impl.PipelineStageClass
                       make-checked-protocol-class: impl.make-checked-protocol-class)
          generics: (.o protocol-component-id: impl.protocol-component-id
                        protocol-validated: impl.protocol-validated
                        lower-protocol: impl.lower-protocol
                        execute-stage-for-regime: impl.execute-stage-for-regime)
          dispatch-cache: (.o make: impl.clos-gen-cache-create
                              call-fast!: impl.clos-gen-cache-call-fast!
                              sync!: impl.clos-gen-cache-sync!
                              generation: impl.clos-gen-cache-generation
                              epoch: impl.clos-gen-cache-epoch
                              bump-epoch!: impl.clos-bump-epoch!
                              hits: impl.clos-gen-cache-hits
                              misses: impl.clos-gen-cache-misses
                              refreshes: impl.clos-gen-cache-refreshes
                              make-cached-stage: impl.make-cached-stage-handle)
          types: (.o protocol-component-record: ProtocolComponentRecordType
                     protocol-component-sealed: ProtocolComponentSealedRecordType
                     pipeline-stage-record: PipelineStageRecordType
                     pipeline-stage-sealed: PipelineStageSealedRecordType
                     protocol-component-contract: ProtocolComponentContract
                     pipeline-stage-contract: PipelineStageContract)))
  features: (.o))
