;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.spec-forest-risk-governor`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export SpecForestRiskGovernor)

(.def SpecForestRiskGovernor
  identity: 'spec-forest-risk-governor
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.conformal-risk-ledger-conservation
          kontinuum.cap.multi-tenant-spec-forest-isolation
          kontinuum.cap.spec-tree-wave-governor)
  core:
  (.o admissions: (.o)
      scope-contract: RouterSpecForestRiskGovernorScopeType
      exports:
      (export-impl-slots impl.
        RouterSpecForestRiskGovernorProto.
        router-spec-forest-risk-governor-metrics
        reset-router-spec-forest-risk-governor-metrics!
        router-govern-spec-forest-risk!
        router-recertify-spec-forest-risk-policy!))
  features: (.o))
