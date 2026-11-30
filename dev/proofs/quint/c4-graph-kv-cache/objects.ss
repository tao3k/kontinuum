;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export C4GraphKvCacheDescriptor)

(.def C4GraphKvCacheDescriptor
  model-id: 'c4-graph-kv-cache
  spec-file: "dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache.qnt"
  adversarial-file: "dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache_adversarial.qnt"
  invariants: '(invSinkAnchorPinned
                invC4SuffixPrefixStable
                invNoStaleStatePoisoning
                invTier2IndependenceGate
                invEpochRebaseZeroLeak))
