;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types, layout constants, and `:std/interface` contract for
;;; `(decode +epistemic-slot-slab)`
;;; (`runtime/epistemic-collapse/features/epistemic-slot-slab/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  +EPISTEMIC-SLOT-CONE-BITS+
  +EPISTEMIC-SLOT-CONE-MASK-ALL+
  +EPISTEMIC-SLOT-PAD-WORDS+
  +EPISTEMIC-SLOT-STRIDE-WORDS+
  +EPISTEMIC-SLOT-OFF-CONE+
  +EPISTEMIC-SLOT-OFF-POLICY-EPOCH+
  +EPISTEMIC-SLOT-OFF-WORLD-EPOCH+
  (struct-out epistemic-slot-slab)
  (interface-out EpistemicSlotSlabIface)
  DecodeEpistemicSlotSlabFeatureContract)

(def +EPISTEMIC-SLOT-CONE-BITS+ 52)
(def +EPISTEMIC-SLOT-CONE-MASK-ALL+ #x000FFFFFFFFFFFFF)
(def +EPISTEMIC-SLOT-PAD-WORDS+ 15)
(def +EPISTEMIC-SLOT-STRIDE-WORDS+ 16)
(def +EPISTEMIC-SLOT-OFF-CONE+ 0)
(def +EPISTEMIC-SLOT-OFF-POLICY-EPOCH+ 1)
(def +EPISTEMIC-SLOT-OFF-WORLD-EPOCH+ 2)

(defstruct epistemic-slot-slab
  ((cap                   : :fixnum)
   (bit-epochs-base       : :fixnum)
   (slab-u64              : :u64vector)
   (slot-seqs             : :vector)
   (version-box           : :t)
   (seqlock-retries-box   : :t)
   (zombie-blocks-box     : :t)
   (post-fence-blocks-box : :t))
  final: #t)

(interface EpistemicSlotSlabIface
  (create-slab capacity)
  (bit-epoch ss bit-idx)
  (cone-fresh? ss cone slot-wep)
  (stamp-bit-epochs! ss mask new-wep)
  (write-seqlock! ss slot cone-mask policy-epoch world-epoch)
  (clear-seqlock! ss slot)
  (slot-cone-mask ss slot)
  (read-seqlock ss slot)
  (seq-unchanged? ss slot expected-seq)
  (seqlock-retries ss)
  (zombie-blocks ss)
  (post-fence-blocks ss))

(def DecodeEpistemicSlotSlabFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-slot-slab-feature
    'epistemic-slot-slab
    'decode-epistemic-slot-slab
    'decode-lockfree-seqlock-still-slot-slab
    required-export-slot: 'epistemic-slot-slab-iface))
