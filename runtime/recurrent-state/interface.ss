;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export RecurrentState)

(.def RecurrentState
  identity: 'recurrent-state
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.kv-cow
          kontinuum.cap.kv-tiering)
  core:
  (.o admissions: (.o)
      scope-contract: RecurrentStateScopeType
      exports:
      (.o create-kv-pool: impl.create-kv-pool
          kv-pool-stats: impl.kv-pool-stats
          make-initial-state: impl.make-initial-state
          state-fork: impl.state-fork
          state-append-token: impl.state-append-token
          state-reclaim!: impl.state-reclaim!
          state-offload-hbm!: impl.state-offload-hbm!
          state-prefetch-hbm!: impl.state-prefetch-hbm!
          prototypes: (.o base: impl.RecurrentState.
                          paged-kv: impl.PagedKVState.
                          mla-latent: impl.MLAState.
                          hybrid-ssm: impl.HybridSSMState.)
          contracts: (.o recurrent-state: impl.RecurrentStateContract)))
  features: '(tier-block-pool))
