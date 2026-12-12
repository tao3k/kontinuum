;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export KvTierDramHbmAbaDescriptor
        KvTierDramHbmAbaFunflow)

(.def KvTierDramHbmAbaDescriptor
  model-id: 'kv-tier-dram-hbm-aba
  spec-file: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba.qnt"
  adversarial-file: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba_adversarial.qnt"
  invariants: '(invNoAbaPayloadCorruption
                invNoSelfDeadlock
                invLinkAndGenConsistent
                invTwoTierConservation
                invAll))

(def KvTierDramHbmAbaFunflow
  (make-formal-proof-funflow
    identity: 'kv-tier-dram-hbm-aba
    scope-paths: '("csrc/core/arena.c"
                   "csrc/core/arena_dram.c"
                   "csrc/verify/verify_kv_quant.c"
                   "server/http-plane/kontinuum-serve.ss"
                   "models/oracles/core-oracles.ss"
                   "runtime/concurrency/features/actor-worker-pool/pool.ss")
    quint-spec: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba.qnt"
    quint-adversarial: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FanoutMultiCallerPoolAndKvCodecSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/kv-tier-dram-hbm-pso/harness.c")))
