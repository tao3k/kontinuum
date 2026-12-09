;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free Seqlock-Hardened Still-Slab Slot Metadata & Per-Bit Causal-Epoch
;;; Table for `Server.scheduler-plane` (`post-bandwidth-slot-slab.ss`).
;;; Zero C/FFI, Zero `Any`.
;;;
;;; Consolidates the 3 GC-movable `s64vector` arrays (`slot-cone-masks`,
;;; `slot-policy-epochs`, `slot-world-epochs`) plus a trailing 52-word
;;; `bit-epochs[0..51]` causal-mutation table into ONE monolithic Gambit 8B
;;; header-padded 128B-aligned `still` `u64vector` (`pad=15`, `stride=16` words
;;; = 128B/slot, zero false sharing), paired with per-slot SRFI-230 atomic
;;; seqlocks (`slot-seqs`).

(declare (not safe) (block))

(import :std/sync/atomic
        :tao3k/kontinuum/std/types/objects)

(export
  +PB-SLOT-CONE-BITS+
  +PB-SLOT-CONE-MASK-ALL+
  +PB-SLOT-PAD-WORDS+
  +PB-SLOT-STRIDE-WORDS+
  +PB-SLOT-OFF-CONE+
  +PB-SLOT-OFF-POLICY-EPOCH+
  +PB-SLOT-OFF-WORLD-EPOCH+
  (struct-out pb-slot-slab)
  pb-slot-slab-create
  pb-slot-slab-bit-epoch
  pb-slot-slab-cone-fresh?
  pb-slot-slab-stamp-bit-epochs!
  pb-slot-slab-write-seqlock!
  pb-slot-slab-clear-seqlock!
  pb-slot-slab-slot-cone-mask
  pb-slot-slab-read-seqlock
  pb-slot-slab-seq-unchanged?
  pb-slot-slab-seqlock-retries
  pb-slot-slab-zombie-blocks
  pb-slot-slab-post-fence-blocks
  pb-slot-slab-inc-zombie-blocks!
  pb-slot-slab-inc-post-fence-blocks!)

(def +PB-SLOT-CONE-BITS+ 52)
(def +PB-SLOT-CONE-MASK-ALL+ #x000FFFFFFFFFFFFF)
(def +PB-SLOT-PAD-WORDS+ 15)
(def +PB-SLOT-STRIDE-WORDS+ 16)
(def +PB-SLOT-OFF-CONE+ 0)
(def +PB-SLOT-OFF-POLICY-EPOCH+ 1)
(def +PB-SLOT-OFF-WORLD-EPOCH+ 2)

(defstruct pb-slot-slab
  ((cap                   : :fixnum)
   (bit-epochs-base       : :fixnum)
   (slab-u64              : :u64vector)
   (slot-seqs             : :vector)
   (version-box           : :t)
   (seqlock-retries-box   : :t)
   (zombie-blocks-box     : :t)
   (post-fence-blocks-box : :t))
  final: #t)

;; Implement `Std.Types` `StillSlabIface` (`:std/interface` + `:std/iter`)!
(defmethod {slab-vector pb-slot-slab} (lambda (self) (pb-slot-slab-slab-u64 self)))
(defmethod {slot-count pb-slot-slab} (lambda (self) (pb-slot-slab-cap self)))
(defmethod {pad-words pb-slot-slab} (lambda (_self) +PB-SLOT-PAD-WORDS+))
(defmethod {stride-words pb-slot-slab} (lambda (_self) +PB-SLOT-STRIDE-WORDS+))
(defmethod {byte-footprint pb-slot-slab}
  (lambda (self) (fx* (u64vector-length (pb-slot-slab-slab-u64 self)) 8)))
(defmethod {seqlock-version pb-slot-slab}
  (lambda (self) (atomic-fxbox-ref (pb-slot-slab-version-box self) (memory-order acquire))))

(def (%pb-slot-word-base (slot : :fixnum)) => :fixnum
  (fx+ +PB-SLOT-PAD-WORDS+ (fxarithmetic-shift-left slot 4)))

(def (pb-slot-slab-create (capacity : :fixnum)) => pb-slot-slab
  (let* ((cap      (fxmax 16 capacity))
         (bit-base (fx+ +PB-SLOT-PAD-WORDS+ (fx* cap +PB-SLOT-STRIDE-WORDS+)))
         (total-w  (fx+ bit-base 64)) ;; 52 bit-epochs + 12 words cache-line tail
         (slab     (##still-copy (make-u64vector total-w 0)))
         (seqs     (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-pb-slot-slab
      cap bit-base slab seqs
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (pb-slot-slab-bit-epoch (ss : pb-slot-slab) (bit-idx : :fixnum)) => :fixnum
  (if (and (fx>= bit-idx 0) (fx< bit-idx +PB-SLOT-CONE-BITS+))
    (:- (##u64vector-ref (pb-slot-slab-slab-u64 ss)
                         (fx+ (pb-slot-slab-bit-epochs-base ss) bit-idx))
        :fixnum)
    0))

;; Zero-alloc O(popcount(cone)) check: every set causal bit `b` in `cone`
;; MUST have `bit-epochs[b] <= slot-world-epoch` (`0` pre-mutation zombies!).
(def (pb-slot-slab-cone-fresh? (ss : pb-slot-slab)
                               (cone : :fixnum)
                               (slot-wep : :fixnum)) => :boolean
  (let ((slab (pb-slot-slab-slab-u64 ss))
        (base (pb-slot-slab-bit-epochs-base ss)))
    (let lp ((m (fxand cone +PB-SLOT-CONE-MASK-ALL+) :- :fixnum)) => :boolean
      (if (fx= m 0)
        #t
        (let* ((b   (fxfirst-set-bit m))
               (bep (:- (##u64vector-ref slab (fx+ base b)) :fixnum)))
          (if (fx< slot-wep bep)
            #f
            (lp (fxand m (fx- m 1)))))))))

;; Writer-locked: stamp `bit-epochs[b] := new-wep` for every set bit `b` in `mask`
;; with ARM64 release fence BEFORE clearing `dirty-mask`!
(def (pb-slot-slab-stamp-bit-epochs! (ss : pb-slot-slab)
                                     (mask : :fixnum)
                                     (new-wep : :fixnum)) => :void
  (let ((slab (pb-slot-slab-slab-u64 ss))
        (base (pb-slot-slab-bit-epochs-base ss)))
    (let lp ((m (fxand mask +PB-SLOT-CONE-MASK-ALL+) :- :fixnum))
      (when (not (fx= m 0))
        (let ((b (fxfirst-set-bit m)))
          (##u64vector-set! slab (fx+ base b) new-wep)
          (lp (fxand m (fx- m 1))))))
    (atomic-fence (memory-order release))
    (atomic-fxbox-fetch-add! (pb-slot-slab-version-box ss) 1 (memory-order release))
    (void)))

;; Writer-locked seqlock slot metadata update (`odd` before mutate, `even` on commit).
(def (pb-slot-slab-write-seqlock! (ss : pb-slot-slab)
                                  (slot : :fixnum)
                                  (cone-mask : :fixnum)
                                  (policy-epoch : :fixnum)
                                  (world-epoch : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot (pb-slot-slab-cap ss)))
    (let* ((slab (pb-slot-slab-slab-u64 ss))
           (wb   (%pb-slot-word-base slot))
           (sb   (vector-ref (pb-slot-slab-slot-seqs ss) slot))
           (s0   (atomic-fxbox-ref sb (memory-order relaxed))))
      (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
      (atomic-fence (memory-order release))
      (##u64vector-set! slab (fx+ wb +PB-SLOT-OFF-CONE+)
                        (fxand cone-mask +PB-SLOT-CONE-MASK-ALL+))
      (##u64vector-set! slab (fx+ wb +PB-SLOT-OFF-POLICY-EPOCH+) (fxmax 0 policy-epoch))
      (##u64vector-set! slab (fx+ wb +PB-SLOT-OFF-WORLD-EPOCH+) (fxmax 0 world-epoch))
      (atomic-fence (memory-order release))
      (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
      (atomic-fxbox-fetch-add! (pb-slot-slab-version-box ss) 1 (memory-order release))))
  (void))

(def (pb-slot-slab-clear-seqlock! (ss : pb-slot-slab) (slot : :fixnum)) => :void
  (pb-slot-slab-write-seqlock! ss slot 0 0 0))

;; Writer-locked helper for dirty-cone slot reclamation scan.
(def (pb-slot-slab-slot-cone-mask (ss : pb-slot-slab) (slot : :fixnum)) => :fixnum
  (if (and (fx>= slot 0) (fx< slot (pb-slot-slab-cap ss)))
    (:- (##u64vector-ref (pb-slot-slab-slab-u64 ss)
                         (fx+ (%pb-slot-word-base slot) +PB-SLOT-OFF-CONE+))
        :fixnum)
    0))

;; Lock-free SRFI-230 atomic seqlock reader (bounded 4 retries; fail-closed `#f` on contention).
;; Returns `(values ok? seq cone-mask policy-epoch world-epoch)`.
(def (pb-slot-slab-read-seqlock (ss : pb-slot-slab) (slot : :fixnum))
  (if (or (fx< slot 0) (fx>= slot (pb-slot-slab-cap ss)))
    (values #f 0 0 0 0)
    (let* ((slab (pb-slot-slab-slab-u64 ss))
           (wb   (%pb-slot-word-base slot))
           (sb   (vector-ref (pb-slot-slab-slot-seqs ss) slot)))
      (let lp ((tries 0 :- :fixnum))
        (if (fx>= tries 4)
          (values #f 0 0 0 0)
          (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
            (if (fxodd? s1)
              (begin
                (atomic-fxbox-fetch-add! (pb-slot-slab-seqlock-retries-box ss) 1 (memory-order relaxed))
                (lp (fx+ tries 1)))
              (let ((cm (:- (##u64vector-ref slab (fx+ wb +PB-SLOT-OFF-CONE+)) :fixnum))
                    (pe (:- (##u64vector-ref slab (fx+ wb +PB-SLOT-OFF-POLICY-EPOCH+)) :fixnum))
                    (we (:- (##u64vector-ref slab (fx+ wb +PB-SLOT-OFF-WORLD-EPOCH+)) :fixnum)))
                (atomic-fence (memory-order acquire))
                (let ((s2 (atomic-fxbox-ref sb (memory-order acquire))))
                  (if (fx= s1 s2)
                    (values #t s1 cm pe we)
                    (begin
                      (atomic-fxbox-fetch-add! (pb-slot-slab-seqlock-retries-box ss) 1 (memory-order relaxed))
                      (lp (fx+ tries 1)))))))))))))

;; Post-lookup seqlock double-check fence (`Server.scheduler-plane`):
;; Verifies no writer touched `slot` between pre-read and handler execution.
(def (pb-slot-slab-seq-unchanged? (ss : pb-slot-slab)
                                  (slot : :fixnum)
                                  (expected-seq : :fixnum)) => :boolean
  (and (fx>= slot 0)
       (fx< slot (pb-slot-slab-cap ss))
       (begin
         (atomic-fence (memory-order acquire))
         (fx= expected-seq
              (atomic-fxbox-ref (vector-ref (pb-slot-slab-slot-seqs ss) slot)
                                (memory-order acquire))))))

(def (pb-slot-slab-seqlock-retries (ss : pb-slot-slab)) => :fixnum
  (atomic-fxbox-ref (pb-slot-slab-seqlock-retries-box ss) (memory-order acquire)))

(def (pb-slot-slab-zombie-blocks (ss : pb-slot-slab)) => :fixnum
  (atomic-fxbox-ref (pb-slot-slab-zombie-blocks-box ss) (memory-order acquire)))

(def (pb-slot-slab-post-fence-blocks (ss : pb-slot-slab)) => :fixnum
  (atomic-fxbox-ref (pb-slot-slab-post-fence-blocks-box ss) (memory-order acquire)))

(def (pb-slot-slab-inc-zombie-blocks! (ss : pb-slot-slab)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (pb-slot-slab-zombie-blocks-box ss) 1 (memory-order relaxed)) 1))

(def (pb-slot-slab-inc-post-fence-blocks! (ss : pb-slot-slab)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (pb-slot-slab-post-fence-blocks-box ss) 1 (memory-order relaxed)) 1))
