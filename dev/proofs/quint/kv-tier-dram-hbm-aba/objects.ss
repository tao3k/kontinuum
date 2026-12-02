;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export KvTierDramHbmAbaDescriptor)

(.def KvTierDramHbmAbaDescriptor
  model-id: 'kv-tier-dram-hbm-aba
  spec-file: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba.qnt"
  adversarial-file: "dev/proofs/quint/kv-tier-dram-hbm-aba/kv_tier_dram_hbm_aba_adversarial.qnt"
  invariants: '(invNoAbaPayloadCorruption
                invNoSelfDeadlock
                invLinkAndGenConsistent
                invTwoTierConservation
                invAll))
