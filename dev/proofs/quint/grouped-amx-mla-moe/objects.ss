;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export GroupedAmxMlaMoeDescriptor)

(.def GroupedAmxMlaMoeDescriptor
  model-id: 'grouped-amx-mla-moe
  spec-file: "dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe.qnt"
  adversarial-file: "dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe_adversarial.qnt"
  invariants: '(invGroupedTilesExactCoverage
                invInactiveExpertsZeroTiles
                invCanonicalRankReduceOrder
                invGroupedAmxSameTreeAsB1
                invAllEightDtypesNoSilentZero
                invSplit8MlaCanonicalMerge
                invNoHostSyncInLayerLoop))
