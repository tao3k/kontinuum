;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Declarative Model Graph Interface for `Models.MtlGraph`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export MtlGraph
        (import: "types.ss")
        (import: "objects.ss"))

(.def MtlGraph
  identity: 'mtl-graph
  tags: '(kontinuum
          kontinuum.layer.models
          kontinuum.cap.mtl-graph
          kontinuum.cap.poo-shannon-manifold-session)
  core:
  (.o admissions: (.o)
      scope-contract: MtlGraphScopeType
      exports:
      (export-impl-slots impl.
        MtlGraphEngineProto.
        MtlGraphWithMcone.
        MtlGraphSessionProto.
        mtl-graph-engine-admissible?
        mtl-graph-engine-capabilities
        mtl-graph-session-admitted?
        unwrap-mtl-graph-session
        wrap-mtl-graph-poo-session
        open-mtl-graph-poo-session
        register-model-arch!
        register-model-proto!
        register-model-json-file!
        registered-model-arches
        open-model-session
        open-model-session-for-platform
        model-session-close!
        model-session-reset!
        model-session-begin-chat!
        model-session-next-piece!))
  features: '(mcone))
