;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.progressive-cut-failover`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export ProgressiveCutFailover)

(.def ProgressiveCutFailover
  identity: 'progressive-cut-failover
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.progressive-cegar-split-merkle-cut
          kontinuum.cap.fused-vocab-quotient-epilogue-superwave
          kontinuum.cap.bucket3-pingpong-tombstone-failover)
  core:
  (.o admissions: (.o)
      scope-contract: RouterProgressiveCutFailoverScopeType
      exports:
      (export-impl-slots impl.
        RouterProgressiveCutFailoverProto.
        router-progressive-cut-failover-metrics
        reset-router-progressive-cut-failover-metrics!
        router-split-slab-cegar-bitplanes
        router-reconstruct-slab-from-bitplanes
        router-cegar-msb-certified-no-flip?
        router-build-progressive-cegar-cut-packet
        router-execute-progressive-cegar-subturn-cut!
        router-escalate-progressive-cut-to-exact-0ulp!
        router-schedule-fused-epilogue-superwave!
        router-snapshot-pingpong-quaternary-cut!
        router-execute-pingpong-sigkill-failover!
        router-recertify-progressive-failover-policy!))
  features: (.o))
