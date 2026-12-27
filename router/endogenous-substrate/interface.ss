;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.endogenous-substrate`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EndogenousSubstrate)

(.def EndogenousSubstrate
  identity: 'endogenous-substrate
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.endogenous-substrate-router
          kontinuum.cap.spectral-holographic-coactivation)
  core:
  (.o admissions: (.o)
      scope-contract: EndogenousSubstrateRouterScopeType
      exports:
      (export-impl-slots impl.
        EndogenousSubstrateRouterProto.
        endogenous-substrate-router-metrics
        reset-endogenous-substrate-router-metrics!
        create-endogenous-substrate-router
        router-compute-centered-spectral-sig256
        router-spectral-sig256-hamming
        router-spectral-neighborhood-match?
        router-age-expert-utility-x100
        router-probe-shallow-multimodal-hidden!
        router-infer-endogenous-experts
        router-record-deep-coactivation!
        router-recertify-endogenous-policy!))
  features: (.o))
