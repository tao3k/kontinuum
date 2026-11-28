;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export EnginePluginDispatchProof)

(.def EnginePluginDispatchProof
  identity: 'engine-plugin-dispatch
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.pluggable-engine-abi)
  core:
  (.o admissions: (.o)
      scope-contract: EnginePluginDispatchProofScopeType
      exports:
      (.o descriptor: impl.EnginePluginDispatchDescriptor))
  features: (.o))
