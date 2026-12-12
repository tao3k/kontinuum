;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free Seqlock-Hardened Still-Slab Slot Metadata & Per-Bit Causal-Epoch
;;; Table (`runtime/decode/features/epistemic-slot-slab/slab.ss`).
;;;
;;; Consolidates slot cone masks, policy epochs, world epochs, and a trailing
;;; 52-word `bit-epochs[0..51]` causal-mutation table into one monolithic
;;; 128B-aligned `still` `u64vector` (`pad=15`, `stride=16` words = 128B/slot,
;;; zero false sharing), paired with per-slot SRFI-230 atomic seqlocks.

(declare (not safe) (block))

(import :std/sync/atomic
        :tao3k/kontinuum/std/types/objects
        "types.ss")

(export
  +EPISTEMIC-SLOT-CONE-BITS+
  +EPISTEMIC-SLOT-CONE-MASK-ALL+
  +EPISTEMIC-SLOT-PAD-WORDS+
  +EPISTEMIC-SLOT-STRIDE-WORDS+
  +EPISTEMIC-SLOT-OFF-CONE+
  +EPISTEMIC-SLOT-OFF-POLICY-EPOCH+
  +EPISTEMIC-SLOT-OFF-WORLD-EPOCH+
  (struct-out epistemic-slot-slab)
  epistemic-slot-slab-create
  epistemic-slot-slab-bit-epoch
  epistemic-slot-slab-cone-fresh?
  epistemic-slot-slab-stamp-bit-epochs!
  epistemic-slot-slab-write-seqlock!
  epistemic-slot-slab-clear-seqlock!
  epistemic-slot-slab-slot-cone-mask
  epistemic-slot-slab-read-seqlock
  epistemic-slot-slab-seq-unchanged?
  epistemic-slot-slab-seqlock-retries
  epistemic-slot-slab-zombie-blocks
  epistemic-slot-slab-post-fence-blocks
  epistemic-slot-slab-inc-zombie-blocks!
  epistemic-slot-slab-inc-post-fence-blocks!
  make-epistemic-slot-slab-iface)

;; Implement `Std.Types` `StillSlabIface` (`:std/interface` + `:std/iter`).
(defmethod {slab-vector epistemic-slot-slab} (lambda (self) (epistemic-slot-slab-slab-u64 self)))
(defmethod {slot-count epistemic-slot-slab} (lambda (self) (epistemic-slot-slab-cap self)))
(defmethod {pad-words epistemic-slot-slab} (lambda (_self) +EPISTEMIC-SLOT-PAD-WORDS+))
(defmethod {stride-words epistemic-slot-slab} (lambda (_self) +EPISTEMIC-SLOT-STRIDE-WORDS+))
(defmethod {byte-footprint epistemic-slot-slab}
  (lambda (self) (fx* (u64vector-length (epistemic-slot-slab-slab-u64 self)) 8)))
(defmethod {seqlock-version epistemic-slot-slab}
  (lambda (self) (atomic-fxbox-ref (epistemic-slot-slab-version-box self) (memory-order acquire))))

(def (%epistemic-slot-word-base (slot : :fixnum)) => :fixnum
  (fx+ +EPISTEMIC-SLOT-PAD-WORDS+ (fxarithmetic-shift-left slot 4)))

(def (epistemic-slot-slab-create (capacity : :fixnum)) => epistemic-slot-slab
  (let* ((cap      (fxmax 16 capacity))
         (bit-base (fx+ +EPISTEMIC-SLOT-PAD-WORDS+ (fx* cap +EPISTEMIC-SLOT-STRIDE-WORDS+)))
         (total-w  (fx+ bit-base 64)) ;; 52 bit-epochs + 12 words cache-line tail
         (slab     (##still-copy (make-u64vector total-w 0)))
         (seqs     (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-epistemic-slot-slab
      cap bit-base slab seqs
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (epistemic-slot-slab-bit-epoch (ss : epistemic-slot-slab) (bit-idx : :fixnum)) => :fixnum
  (if (and (fx>= bit-idx 0) (fx< bit-idx +EPISTEMIC-SLOT-CONE-BITS+))
    (:- (##u64vector-ref (epistemic-slot-slab-slab-u64 ss)
                         (fx+ (epistemic-slot-slab-bit-epochs-base ss) bit-idx))
        :fixnum)
    0))

;; Zero-alloc O(popcount(cone)) check: every set causal bit `b` in `cone`
;; must satisfy `bit-epochs[b] <= slot-world-epoch`.
(def (epistemic-slot-slab-cone-fresh? (ss : epistemic-slot-slab)
                                      (cone : :fixnum)
                                      (slot-wep : :fixnum)) => :boolean
  (let ((slab (epistemic-slot-slab-slab-u64 ss))
        (base (epistemic-slot-slab-bit-epochs-base ss)))
    (let lp ((m (fxand cone +EPISTEMIC-SLOT-CONE-MASK-ALL+) :- :fixnum)) => :boolean
      (if (fx= m 0)
        #t
        (let* ((b   (fxfirst-set-bit m))
               (bep (:- (##u64vector-ref slab (fx+ base b)) :fixnum)))
          (if (fx< slot-wep bep)
            #f
            (lp (fxand m (fx- m 1)))))))))

;; Writer-locked: stamp `bit-epochs[b] := new-wep` for every set bit `b` in `mask`
;; with release fence before clearing `dirty-mask`.
(def (epistemic-slot-slab-stamp-bit-epochs! (ss : epistemic-slot-slab)
                                            (mask : :fixnum)
                                            (new-wep : :fixnum)) => :void
  (let ((slab (epistemic-slot-slab-slab-u64 ss))
        (base (epistemic-slot-slab-bit-epochs-base ss)))
    (let lp ((m (fxand mask +EPISTEMIC-SLOT-CONE-MASK-ALL+) :- :fixnum))
      (when (not (fx= m 0))
        (let ((b (fxfirst-set-bit m)))
          (##u64vector-set! slab (fx+ base b) new-wep)
          (lp (fxand m (fx- m 1))))))
    (atomic-fence (memory-order release))
    (atomic-fxbox-fetch-add! (epistemic-slot-slab-version-box ss) 1 (memory-order release))
    (void)))

;; Writer-locked seqlock slot metadata update (odd before mutate, even on commit).
(def (epistemic-slot-slab-write-seqlock! (ss : epistemic-slot-slab)
                                         (slot : :fixnum)
                                         (cone-mask : :fixnum)
                                         (policy-epoch : :fixnum)
                                         (world-epoch : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot (epistemic-slot-slab-cap ss)))
    (let* ((slab (epistemic-slot-slab-slab-u64 ss))
           (wb   (%epistemic-slot-word-base slot))
           (sb   (vector-ref (epistemic-slot-slab-slot-seqs ss) slot))
           (s0   (atomic-fxbox-ref sb (memory-order relaxed))))
      (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
      (atomic-fence (memory-order release))
      (##u64vector-set! slab (fx+ wb +EPISTEMIC-SLOT-OFF-CONE+)
                        (fxand cone-mask +EPISTEMIC-SLOT-CONE-MASK-ALL+))
      (##u64vector-set! slab (fx+ wb +EPISTEMIC-SLOT-OFF-POLICY-EPOCH+) (fxmax 0 policy-epoch))
      (##u64vector-set! slab (fx+ wb +EPISTEMIC-SLOT-OFF-WORLD-EPOCH+) (fxmax 0 world-epoch))
      (atomic-fence (memory-order release))
      (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
      (atomic-fxbox-fetch-add! (epistemic-slot-slab-version-box ss) 1 (memory-order release))))
  (void))

(def (epistemic-slot-slab-clear-seqlock! (ss : epistemic-slot-slab) (slot : :fixnum)) => :void
  (epistemic-slot-slab-write-seqlock! ss slot 0 0 0))

;; Writer-locked helper for dirty-cone slot reclamation scan.
(def (epistemic-slot-slab-slot-cone-mask (ss : epistemic-slot-slab) (slot : :fixnum)) => :fixnum
  (if (and (fx>= slot 0) (fx< slot (epistemic-slot-slab-cap ss)))
    (:- (##u64vector-ref (epistemic-slot-slab-slab-u64 ss)
                         (fx+ (%epistemic-slot-word-base slot) +EPISTEMIC-SLOT-OFF-CONE+))
        :fixnum)
    0))

;; Lock-free SRFI-230 atomic seqlock reader (bounded 4 retries; fail-closed `#f` on contention).
;; Returns `(values ok? seq cone-mask policy-epoch world-epoch)`.
(def (epistemic-slot-slab-read-seqlock (ss : epistemic-slot-slab) (slot : :fixnum))
  (if (or (fx< slot 0) (fx>= slot (epistemic-slot-slab-cap ss)))
    (values #f 0 0 0 0)
    (let* ((slab (epistemic-slot-slab-slab-u64 ss))
           (wb   (%epistemic-slot-word-base slot))
           (sb   (vector-ref (epistemic-slot-slab-slot-seqs ss) slot)))
      (let lp ((tries 0 :- :fixnum))
        (if (fx>= tries 4)
          (values #f 0 0 0 0)
          (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
            (if (fxodd? s1)
              (begin
                (atomic-fxbox-fetch-add! (epistemic-slot-slab-seqlock-retries-box ss) 1 (memory-order relaxed))
                (lp (fx+ tries 1)))
              (let ((cm (:- (##u64vector-ref slab (fx+ wb +EPISTEMIC-SLOT-OFF-CONE+)) :fixnum))
                    (pe (:- (##u64vector-ref slab (fx+ wb +EPISTEMIC-SLOT-OFF-POLICY-EPOCH+)) :fixnum))
                    (we (:- (##u64vector-ref slab (fx+ wb +EPISTEMIC-SLOT-OFF-WORLD-EPOCH+)) :fixnum)))
                (atomic-fence (memory-order acquire))
                (let ((s2 (atomic-fxbox-ref sb (memory-order acquire))))
                  (if (fx= s1 s2)
                    (values #t s1 cm pe we)
                    (begin
                      (atomic-fxbox-fetch-add! (epistemic-slot-slab-seqlock-retries-box ss) 1 (memory-order relaxed))
                      (lp (fx+ tries 1)))))))))))))

;; Post-lookup seqlock double-check fence verifying no writer touched `slot`
;; between pre-read and handler execution.
(def (epistemic-slot-slab-seq-unchanged? (ss : epistemic-slot-slab)
                                         (slot : :fixnum)
                                         (expected-seq : :fixnum)) => :boolean
  (and (fx>= slot 0)
       (fx< slot (epistemic-slot-slab-cap ss))
       (begin
         (atomic-fence (memory-order acquire))
         (fx= expected-seq
              (atomic-fxbox-ref (vector-ref (epistemic-slot-slab-slot-seqs ss) slot)
                                (memory-order acquire))))))

(def (epistemic-slot-slab-seqlock-retries (ss : epistemic-slot-slab)) => :fixnum
  (atomic-fxbox-ref (epistemic-slot-slab-seqlock-retries-box ss) (memory-order acquire)))

(def (epistemic-slot-slab-zombie-blocks (ss : epistemic-slot-slab)) => :fixnum
  (atomic-fxbox-ref (epistemic-slot-slab-zombie-blocks-box ss) (memory-order acquire)))

(def (epistemic-slot-slab-post-fence-blocks (ss : epistemic-slot-slab)) => :fixnum
  (atomic-fxbox-ref (epistemic-slot-slab-post-fence-blocks-box ss) (memory-order acquire)))

(def (epistemic-slot-slab-inc-zombie-blocks! (ss : epistemic-slot-slab)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (epistemic-slot-slab-zombie-blocks-box ss) 1 (memory-order relaxed)) 1))

(def (epistemic-slot-slab-inc-post-fence-blocks! (ss : epistemic-slot-slab)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (epistemic-slot-slab-post-fence-blocks-box ss) 1 (memory-order relaxed)) 1))

;; ============================================================================
;; `:std/interface` Adapter for `EpistemicSlotSlabIface`
;; ============================================================================

(defstruct epistemic-slot-slab-adapter () final: #t)

(defmethod {create-slab epistemic-slot-slab-adapter}
  (lambda (_self capacity)
    (epistemic-slot-slab-create capacity)))

(defmethod {bit-epoch epistemic-slot-slab-adapter}
  (lambda (_self ss bit-idx)
    (epistemic-slot-slab-bit-epoch ss bit-idx)))

(defmethod {cone-fresh? epistemic-slot-slab-adapter}
  (lambda (_self ss cone slot-wep)
    (epistemic-slot-slab-cone-fresh? ss cone slot-wep)))

(defmethod {stamp-bit-epochs! epistemic-slot-slab-adapter}
  (lambda (_self ss mask new-wep)
    (epistemic-slot-slab-stamp-bit-epochs! ss mask new-wep)))

(defmethod {write-seqlock! epistemic-slot-slab-adapter}
  (lambda (_self ss slot cone-mask policy-epoch world-epoch)
    (epistemic-slot-slab-write-seqlock! ss slot cone-mask policy-epoch world-epoch)))

(defmethod {clear-seqlock! epistemic-slot-slab-adapter}
  (lambda (_self ss slot)
    (epistemic-slot-slab-clear-seqlock! ss slot)))

(defmethod {slot-cone-mask epistemic-slot-slab-adapter}
  (lambda (_self ss slot)
    (epistemic-slot-slab-slot-cone-mask ss slot)))

(defmethod {read-seqlock epistemic-slot-slab-adapter}
  (lambda (_self ss slot)
    (epistemic-slot-slab-read-seqlock ss slot)))

(defmethod {seq-unchanged? epistemic-slot-slab-adapter}
  (lambda (_self ss slot expected-seq)
    (epistemic-slot-slab-seq-unchanged? ss slot expected-seq)))

(defmethod {seqlock-retries epistemic-slot-slab-adapter}
  (lambda (_self ss)
    (epistemic-slot-slab-seqlock-retries ss)))

(defmethod {zombie-blocks epistemic-slot-slab-adapter}
  (lambda (_self ss)
    (epistemic-slot-slab-zombie-blocks ss)))

(defmethod {post-fence-blocks epistemic-slot-slab-adapter}
  (lambda (_self ss)
    (epistemic-slot-slab-post-fence-blocks ss)))

(def (make-epistemic-slot-slab-iface)
  (EpistemicSlotSlabIface (make-epistemic-slot-slab-adapter)))
