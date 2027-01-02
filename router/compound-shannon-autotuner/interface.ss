;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.compound-shannon-autotuner`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export CompoundShannonAutotuner)

(.def CompoundShannonAutotuner
  identity: 'compound-shannon-autotuner
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.data-driven-compound-shannon-autotuner
          kontinuum.cap.conformal-risk-ledger-conservation
          kontinuum.cap.superblock-1cb-tape-orchestration)
  core:
  (.o admissions: (.o)
      scope-contract: RouterCompoundShannonAutotunerScopeType
      exports:
      (export-impl-slots impl.
        RouterCompoundShannonAutotunerProto.
        router-compound-shannon-autotuner-metrics
        reset-router-compound-shannon-autotuner-metrics!
        router-autotune-compound-shannon-operating-point!
        router-recertify-compound-autotuner-policy!))
  features: (.o))
