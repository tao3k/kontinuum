;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.disaggregated-failover`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export DisaggregatedFailover)

(.def DisaggregatedFailover
  identity: 'disaggregated-failover
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.bucket3-pingpong-sigkill-zero-reprefill-failover
          kontinuum.cap.optical-cxl-ub-chained-256b-dma-recovery
          kontinuum.cap.write-ahead-tombstone-monotonicity)
  core:
  (.o admissions: (.o)
      scope-contract: RouterDisaggregatedFailoverScopeType
      exports:
      (export-impl-slots impl.
        RouterDisaggregatedFailoverProto.
        router-disaggregated-failover-metrics
        reset-router-disaggregated-failover-metrics!
        router-stage-bucket3-pingpong-disaggregated-cut!
        router-execute-bucket3-disaggregated-sigkill-failover!
        router-recertify-disaggregated-failover-policy!))
  features: (.o))
