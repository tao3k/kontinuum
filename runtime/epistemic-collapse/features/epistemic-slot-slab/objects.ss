;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +epistemic-slot-slab)`.

(import (only-in :clan/poo/object .o object?)
        "./slab.ss")

(export DecodeEpistemicSlotSlabExports
        EnableDecodeEpistemicSlotSlab)

(def DecodeEpistemicSlotSlabExports
  (.o (feature := 'decode-epistemic-slot-slab)
      (implementation := 'decode-lockfree-seqlock-still-slot-slab)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/interface)
      (epistemic-slot-slab-iface := (make-epistemic-slot-slab-iface))
      (create-slab := epistemic-slot-slab-create)
      (cone-fresh? := epistemic-slot-slab-cone-fresh?)
      (stamp-bit-epochs! := epistemic-slot-slab-stamp-bit-epochs!)
      (write-seqlock! := epistemic-slot-slab-write-seqlock!)
      (read-seqlock := epistemic-slot-slab-read-seqlock)
      (seq-unchanged? := epistemic-slot-slab-seq-unchanged?)))

(def (EnableDecodeEpistemicSlotSlab (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-slot-slab := DecodeEpistemicSlotSlabExports)))
