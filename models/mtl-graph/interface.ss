;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Declarative Model Graph Interface for `Models.MtlGraph`.
(import (only-in :clan/poo/object .def .o force-object)
        "types.ss"
        (prefix-in "registry.ss" reg.))
(export MtlGraph)

(.def MtlGraph
  identity: 'models-mtl-graph
  tags: '(kontinuum
          kontinuum.layer.models
          kontinuum.cap.mtl-graph)
  core:
  (.o admissions: (.o)
      scope-contract: MtlGraphScopeType
      exports:
      (.o register-model-arch!:            reg.register-model-arch!
          register-model-proto!:           reg.register-model-proto!
          register-model-json-file!:       reg.register-model-json-file!
          registered-model-arches:         reg.registered-model-arches
          open-model-session:              reg.open-model-session
          open-model-session-for-platform: reg.open-model-session-for-platform
          model-session-close!:            reg.model-session-close!
          model-session-reset!:            reg.model-session-reset!
          model-session-begin-chat!:       reg.model-session-begin-chat!
          model-session-next-piece!:       reg.model-session-next-piece!))
  features: '())

(force-object MtlGraph)
