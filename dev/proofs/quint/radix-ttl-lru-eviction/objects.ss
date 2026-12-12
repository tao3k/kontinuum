;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export RadixTtlLruEvictionDescriptor
        RadixTtlLruEvictionFunflow)

(.def RadixTtlLruEvictionDescriptor
  model-id: 'radix-ttl-lru-eviction
  spec-file: "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction.qnt"
  adversarial-file: "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction_adversarial.qnt"
  invariants: '(invLiveEntriesExact
                invSlabRefConservation
                invTtlNoWrapAndNoPinnedEvict
                invAll))

(def RadixTtlLruEvictionFunflow
  (make-formal-proof-funflow
    identity: 'radix-ttl-lru-eviction
    scope-paths: '("csrc/core/scheduler.c"
                   "csrc/verify/verify_kv_quant.c"
                   "models/oracles/core-oracles.ss"
                   "runtime/concurrency/features/actor-worker-pool/pool.ss")
    quint-spec: "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction.qnt"
    quint-adversarial: "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/RadixTtlLruAndFp8GcdPrefixSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/radix-ttl-lru-c11/harness.c")))
