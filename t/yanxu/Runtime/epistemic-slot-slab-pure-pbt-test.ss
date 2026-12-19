;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for `epistemic-slot-slab`
;;; (`runtime/epistemic-collapse/features/epistemic-slot-slab/slab.ss`).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-slot-slab/slab)

(export epistemic-slot-slab-pure-pbt-test)

(def epistemic-slot-slab-pure-pbt-test
  (test-suite "epistemic-slot-slab-pure-pbt"

    (test-case "capacity floor, StillSlabIface layout, and bit-epoch bounds"
      (let* ((ss-min (epistemic-slot-slab-create 4))
             (ss-32  (epistemic-slot-slab-create 32))
             (iface  (StillSlabIface ss-min)))
        ;; Capacity floors at 16, preserves >= 16
        (check (epistemic-slot-slab-cap ss-min) => 16)
        (check (epistemic-slot-slab-cap ss-32)  => 32)
        ;; StillSlabIface geometry: pad=15, stride=16, 128B/slot + 64 tail words
        (check (StillSlabIface-slot-count iface) => 16)
        (check (StillSlabIface-pad-words iface) => +EPISTEMIC-SLOT-PAD-WORDS+)
        (check (StillSlabIface-stride-words iface) => +EPISTEMIC-SLOT-STRIDE-WORDS+)
        (check (u64vector? (StillSlabIface-slab-vector iface)) => #t)
        (check (StillSlabIface-byte-footprint iface)
               => (fx* (fx+ +EPISTEMIC-SLOT-PAD-WORDS+
                            (fx* 16 +EPISTEMIC-SLOT-STRIDE-WORDS+)
                            64)
                       8))
        (check (StillSlabIface-seqlock-version iface) => 0)
        ;; Bit-epoch OOB queries fail closed to 0; in-bounds 0 and 51 stamp cleanly
        (check (epistemic-slot-slab-bit-epoch ss-min -1) => 0)
        (check (epistemic-slot-slab-bit-epoch ss-min +EPISTEMIC-SLOT-CONE-BITS+) => 0)
        (let ((mask (bitwise-ior (arithmetic-shift 1 0)
                                 (arithmetic-shift 1 7)
                                 (arithmetic-shift 1 51))))
          (epistemic-slot-slab-stamp-bit-epochs! ss-min mask 42)
          (check (StillSlabIface-seqlock-version iface) => 1)
          (check (epistemic-slot-slab-bit-epoch ss-min 0) => 42)
          (check (epistemic-slot-slab-bit-epoch ss-min 7) => 42)
          (check (epistemic-slot-slab-bit-epoch ss-min 51) => 42)
          (check (epistemic-slot-slab-bit-epoch ss-min 1) => 0))))

    (test-case "O(popcount) causal cone freshness boundary and high-bit masking"
      (let ((ss (epistemic-slot-slab-create 16)))
        (epistemic-slot-slab-stamp-bit-epochs! ss (arithmetic-shift 1 3) 10)
        (epistemic-slot-slab-stamp-bit-epochs! ss (arithmetic-shift 1 9) 25)
        ;; Empty cone is always fresh
        (check (epistemic-slot-slab-cone-fresh? ss 0 0) => #t)
        ;; Exact equality `slot-wep == bep` is fresh; `slot-wep < bep` is stale
        (check (epistemic-slot-slab-cone-fresh? ss (arithmetic-shift 1 3) 9) => #f)
        (check (epistemic-slot-slab-cone-fresh? ss (arithmetic-shift 1 3) 10) => #t)
        (check (epistemic-slot-slab-cone-fresh? ss (arithmetic-shift 1 3) 11) => #t)
        ;; Multi-bit cone with first bit fresh (10 <= 20) and second bit stale (25 > 20)
        (let ((multi (bitwise-ior (arithmetic-shift 1 3) (arithmetic-shift 1 9))))
          (check (epistemic-slot-slab-cone-fresh? ss multi 20) => #f)
          (check (epistemic-slot-slab-cone-fresh? ss multi 25) => #t))
        ;; Bits above 51 are masked out by +EPISTEMIC-SLOT-CONE-MASK-ALL+
        (check (epistemic-slot-slab-cone-fresh? ss (arithmetic-shift 1 55) 0) => #t)))

    (test-case "SRFI-230 seqlock write/read/clear, negative clamping, OOB, and odd contention"
      (let ((ss (epistemic-slot-slab-create 16)))
        ;; OOB write/read/cone-mask/seq-unchanged fail closed without mutating version
        (epistemic-slot-slab-write-seqlock! ss -1 #xF 1 1)
        (epistemic-slot-slab-write-seqlock! ss 16 #xF 1 1)
        (check (atomic-fxbox-ref (epistemic-slot-slab-version-box ss)) => 0)
        (check (epistemic-slot-slab-slot-cone-mask ss -1) => 0)
        (check (epistemic-slot-slab-slot-cone-mask ss 16) => 0)
        (check (epistemic-slot-slab-seq-unchanged? ss -1 0) => #f)
        (check (epistemic-slot-slab-seq-unchanged? ss 16 0) => #f)
        (let-values (((ok1 s1 c1 p1 w1) (epistemic-slot-slab-read-seqlock ss -1))
                     ((ok2 s2 c2 p2 w2) (epistemic-slot-slab-read-seqlock ss 16)))
          (check (list ok1 s1 c1 p1 w1) => '(#f 0 0 0 0))
          (check (list ok2 s2 c2 p2 w2) => '(#f 0 0 0 0)))

        ;; Valid slot 0 & slot 15 writes clamp negative epochs to 0 and keep seq even
        (epistemic-slot-slab-write-seqlock! ss 0 (bitwise-ior #x55 (arithmetic-shift 1 54)) -7 19)
        (epistemic-slot-slab-write-seqlock! ss 15 #xAA 12 -3)
        (check (epistemic-slot-slab-slot-cone-mask ss 0) => #x55)
        (check (epistemic-slot-slab-slot-cone-mask ss 15) => #xAA)
        (let-values (((ok0 seq0 cm0 pe0 we0) (epistemic-slot-slab-read-seqlock ss 0))
                     ((okf seqf cmf pef wef) (epistemic-slot-slab-read-seqlock ss 15)))
          (check (list ok0 seq0 cm0 pe0 we0) => '(#t 2 #x55 0 19))
          (check (list okf seqf cmf pef wef) => '(#t 2 #xAA 12 0))
          (check (epistemic-slot-slab-seq-unchanged? ss 0 seq0) => #t)
          ;; Clear bumps seq by 2 and zeroes metadata
          (epistemic-slot-slab-clear-seqlock! ss 0)
          (check (epistemic-slot-slab-seq-unchanged? ss 0 seq0) => #f)
          (let-values (((okc seqc cmc pec wec) (epistemic-slot-slab-read-seqlock ss 0)))
            (check (list okc seqc cmc pec wec) => '(#t 4 0 0 0))))

        ;; Odd in-flight seqlock forces bounded 4 retries and fail-closed #f
        (let ((sb2 (vector-ref (epistemic-slot-slab-slot-seqs ss) 2)))
          (atomic-fxbox-fetch-add! sb2 1 (memory-order release))
          (let-values (((ok? s c p w) (epistemic-slot-slab-read-seqlock ss 2)))
            (check (list ok? s c p w) => '(#f 0 0 0 0))
            (check (epistemic-slot-slab-seqlock-retries ss) => 4))
          ;; Restoring even parity allows clean read again
          (atomic-fxbox-fetch-add! sb2 1 (memory-order release))
          (let-values (((ok? s _c _p _w) (epistemic-slot-slab-read-seqlock ss 2)))
            (check ok? => #t)
            (check s => 2)))))

    (test-case "zombie/post-fence counters and EpistemicSlotSlabIface adapter"
      (let* ((iface (make-epistemic-slot-slab-iface))
             (ss    (EpistemicSlotSlabIface-create-slab iface 20)))
        (check (epistemic-slot-slab-zombie-blocks ss) => 0)
        (check (epistemic-slot-slab-post-fence-blocks ss) => 0)
        (check (epistemic-slot-slab-inc-zombie-blocks! ss) => 1)
        (check (epistemic-slot-slab-inc-zombie-blocks! ss) => 2)
        (check (epistemic-slot-slab-inc-post-fence-blocks! ss) => 1)
        (check (EpistemicSlotSlabIface-zombie-blocks iface ss) => 2)
        (check (EpistemicSlotSlabIface-post-fence-blocks iface ss) => 1)
        (EpistemicSlotSlabIface-stamp-bit-epochs! iface ss #x4 11)
        (check (EpistemicSlotSlabIface-bit-epoch iface ss 2) => 11)
        (check (EpistemicSlotSlabIface-cone-fresh? iface ss #x4 10) => #f)
        (check (EpistemicSlotSlabIface-cone-fresh? iface ss #x4 11) => #t)
        (EpistemicSlotSlabIface-write-seqlock! iface ss 4 #x12 3 11)
        (check (EpistemicSlotSlabIface-slot-cone-mask iface ss 4) => #x12)
        (let-values (((ok? seq cm pe we) (EpistemicSlotSlabIface-read-seqlock iface ss 4)))
          (check (list ok? seq cm pe we) => '(#t 2 #x12 3 11))
          (check (EpistemicSlotSlabIface-seq-unchanged? iface ss 4 seq) => #t))
        (EpistemicSlotSlabIface-clear-seqlock! iface ss 4)
        (check (EpistemicSlotSlabIface-slot-cone-mask iface ss 4) => 0)
        (check (EpistemicSlotSlabIface-seqlock-retries iface ss) => 0)))))
