;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.wavefront-fabric-orchestrator`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export WavefrontFabricOrchestrator)

(.def WavefrontFabricOrchestrator
  identity: 'wavefront-fabric-orchestrator
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.quiescent-wavefront-champion-swap
          kontinuum.cap.thermal-pressure-zone0-tier-governor
          kontinuum.cap.tri-fabric-wavefront-orchestrator)
  core:
  (.o admissions: (.o)
      scope-contract: RouterWavefrontFabricOrchestratorScopeType
      exports:
      (export-impl-slots impl.
        RouterWavefrontFabricOrchestratorProto.
        router-wavefront-fabric-orchestrator-metrics
        reset-router-wavefront-fabric-orchestrator-metrics!
        router-orchestrate-wavefront-fabric!
        router-recertify-wavefront-orchestrator-policy!))
  features: (.o))
