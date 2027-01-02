;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export PiecewiseGraphCaptureCacheDescriptor)

(.def PiecewiseGraphCaptureCacheDescriptor
  model-id: 'piecewise-graph-capture-cache
  spec-file: "dev/proofs/quint/piecewise-graph-capture-cache/piecewise_graph_capture_cache.qnt"
  adversarial-file: "dev/proofs/quint/piecewise-graph-capture-cache/piecewise_graph_capture_cache_adversarial.qnt"
  invariants: '(invHandleConservation
                invZeroDoubleFree
                invAuditNonAliasing
                invNoStalePlanReplay
                invCanonicalBucket
                invZeroUlpReplay))
