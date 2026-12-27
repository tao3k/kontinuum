;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.weave-fabric`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export WeaveFabric)

(.def WeaveFabric
  identity: 'weave-fabric
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.weave-zero-trust-router
          kontinuum.cap.split-merkle-expert-affinity)
  core:
  (.o admissions: (.o)
      scope-contract: WeaveFabricRouterScopeType
      exports:
      (export-impl-slots impl.
        WeaveFabricRouterProto.
        weave-fabric-router-metrics
        reset-weave-fabric-router-metrics!
        weave-1d-prefix-lcp-blocks
        weave-split-merkle-reused-blocks
        weave-route-cluster-request!
        weave-recertify-fabric-policy!))
  features: (.o))
