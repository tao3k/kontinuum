;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.causal-clause-bitplane-governor`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export CausalClauseBitplaneGovernor)

(.def CausalClauseBitplaneGovernor
  identity: 'causal-clause-bitplane-governor
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.downward-emuu-clause-filtered-bitplane-cut
          kontinuum.cap.downward-oopp-super32-bitplane-attention
          kontinuum.cap.closed-loop-hardware-counter-pareto-superwave)
  core:
  (.o admissions: (.o)
      scope-contract: RouterCausalClauseBitplaneGovernorScopeType
      exports:
      (export-impl-slots impl.
        RouterCausalClauseBitplaneGovernorProto.
        router-causal-clause-bitplane-governor-metrics
        reset-router-causal-clause-bitplane-governor-metrics!
        router-execute-causal-clause-filtered-cut!
        router-dispatch-oopp-super32-bitplane-prefetch!
        create-router-hardware-counter-window
        router-record-hardware-counter-sample!
        router-synthesize-counter-cost-vector
        router-closed-loop-counter-pareto-step!
        router-recertify-causal-clause-bitplane-policy!))
  features: (.o))
