;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export DirectAFastDecodeRingDescriptor)

(.def DirectAFastDecodeRingDescriptor
  model-id: 'direct-a-and-fast-decode-ring
  spec-file: "dev/proofs/quint/direct-a-and-fast-decode-ring/direct_a_and_fast_decode_ring.qnt"
  adversarial-file: "dev/proofs/quint/direct-a-and-fast-decode-ring/direct_a_and_fast_decode_ring_adversarial.qnt"
  invariants: '(invRingBounded
                invLedgerMonotonic
                invAuditNonDowngrade
                invFastOnlyB1
                invDirAAligned
                invAll))
