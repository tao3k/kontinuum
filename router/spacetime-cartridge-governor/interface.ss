;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.spacetime-cartridge-governor`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export SpacetimeCartridgeGovernor)

(.def SpacetimeCartridgeGovernor
  identity: 'spacetime-cartridge-governor
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.bellman-gdn-ro-spacetime-thinking
          kontinuum.cap.ephemeral-cot-kv-zero-bleed
          kontinuum.cap.bucket1-e-univ-zero-wave-cartridge)
  core:
  (.o admissions: (.o)
      scope-contract: RouterSpacetimeCartridgeGovernorScopeType
      exports:
      (export-impl-slots impl.
        RouterSpacetimeCartridgeGovernorProto.
        router-spacetime-cartridge-governor-metrics
        reset-router-spacetime-cartridge-governor-metrics!
        router-select-asymmetric-kernel-wave-channel
        router-execute-spacetime-thinking-turn!
        create-router-cartridge-governor-hub
        router-lookup-tenant-cartridge-crystal
        router-step-weave-cartridge-self-accel!
        router-serve-graduated-heterogeneous-peer-l0!
        router-retract-weave-cartridge-dred!
        router-recertify-spacetime-cartridge-governor-policy!))
  features: (.o))
