;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export AsyncPrefetchEnvelopeItlDescriptor)

(.def AsyncPrefetchEnvelopeItlDescriptor
  model-id: 'async-prefetch-envelope-itl
  spec-file: "dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl.qnt"
  adversarial-file: "dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl_adversarial.qnt"
  invariants: '(invDisjointPrefetchAndGpuSlabs
                invNoPrematureFreeWhileCopying
                invPrefetchCommit0UlpExact
                invExactDualTierAndReservedConservation
                invZeroLeakOnDrain
                invOperatorPinnedBudgetImmutable
                invItlBudgetBoundsAndMonotoneHeal
                invCorruptZeroSampleRejected))
