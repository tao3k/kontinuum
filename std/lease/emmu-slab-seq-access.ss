;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Seqlock Read/Borrow Accessors & Decoupled SSM Sole-Owner Transfer Helpers
;;; (`std/lease/emmu-slab-seq-access.ss`).
;;; Split from `emmu-slab-arena.ss` under Vyzo `26.02` modularization while
;;; keeping all storage structs untouched in `emmu-slab-storage.ss` for 100%
;;; `.o1` struct ABI and export parity.

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-sharded-pool
        :tao3k/kontinuum/std/lease/emmu-slab-storage
        :tao3k/kontinuum/std/lease/shm-slab-engine)

(export
  %seq-upgrade-shared!
  %seq-claim-release!
  %seq-block-at-raw
  %seq-block-at-optimistic
  emmu-seq-block-count
  emmu-seq-block-at
  emmu-seq-shared-prefix-blocks
  emmu-seq-prefix-seg-refcount
  emmu-seq-read-blocks-batch!
  emmu-seq-borrow-read-blocks!
  emmu-seq-ssm-is-sole-owner
  emmu-seq-take-sole-ssm-slot!
  emmu-seq-restore-ssm-slot!
  emmu-seq-register-kv-sync-hook!
  emmu-seq-ensure-host-kv-synced!)

(def *emmu-seq-kv-sync-hook* (make-atomic-box #f))
(def (emmu-seq-register-kv-sync-hook! fn) => :void
  (atomic-box-set! *emmu-seq-kv-sync-hook* (if (procedure? fn) fn #f) (memory-order release)) (void))
(def (emmu-seq-ensure-host-kv-synced! seq) => :void
  (let ((fn (atomic-box-ref *emmu-seq-kv-sync-hook* (memory-order acquire))))
    (when (and (procedure? fn) (emmu-seq? seq)) (fn seq))) (void))

;; 3-state `emmu-seq-released-b` lifecycle: `0 = private-live`, `1 = released`, `2 = shared-under-mu`.
;; Any COW/mutator op upgrades `0 -> 2` atomically; `emmu-seq-release-all!` handles `0 -> 1` with 0 `a.mu`.
(def (%seq-upgrade-shared! (seq : emmu-seq)) => :boolean
  (let ((rb (:- (emmu-seq-released-b seq) AtomicFxBox)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref rb (memory-order acquire))))
        (cond
          ((##fx= cur 2) #t)
          ((##fx= cur 1) #f)
          ((##fx= (atomic-fxbox-compare-and-swap! rb 0 2 (memory-order acquire-release)) 0) #t)
          (else (lp)))))))

(def (%seq-claim-release! (seq : emmu-seq)) => :boolean
  (let ((rb (:- (emmu-seq-released-b seq) AtomicFxBox)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref rb (memory-order acquire))))
        (cond
          ((##fx= cur 1) #f)
          ((##fx= (atomic-fxbox-compare-and-swap! rb cur 1 (memory-order acquire-release)) cur) #t)
          (else (lp)))))))

(def (%seq-block-at-raw (seq : emmu-seq) (idx : :fixnum))
  (let ((pblks (emmu-seq-prefix-blocks seq)))
    (if (and (emmu-pt-seg? (emmu-seq-prefix-seg seq)) (fx< idx pblks))
      (s32vector-ref (emmu-pt-seg-block-ids (emmu-seq-prefix-seg seq)) idx)
      (s32vector-ref (emmu-seq-block-ids seq) idx))))

;; Torn-read-safe optimistic block-ID resolver for Seqlock read path (never throws OOB).
(def (%seq-block-at-optimistic (seq : emmu-seq) (idx : :fixnum)) => :fixnum
  (let ((seg   (emmu-seq-prefix-seg seq))
        (pblks (emmu-seq-prefix-blocks seq)))
    (if (and (emmu-pt-seg? seg) (##fx< idx pblks))
      (let ((sbids (emmu-pt-seg-block-ids (:- seg emmu-pt-seg))))
        (if (and (s32vector? sbids) (##fx>= idx 0) (##fx< idx (s32vector-length sbids)))
          (s32vector-ref sbids idx) -1))
      (let ((bids (emmu-seq-block-ids seq)))
        (if (and (s32vector? bids) (##fx>= idx 0) (##fx< idx (s32vector-length bids)))
          (s32vector-ref bids idx) -1)))))

(def (emmu-seq-block-count (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    0
    (let* ((s  (:- seq emmu-seq))
           (a  (emmu-seq-arena s))
           (ws (%arena-write-seq-af a))
           (s0 (atomic-fxbox-ref ws (memory-order acquire))))
      (if (##fx= (##fxand s0 1) 0)
        (let ((nb (if (%seq-released? s) 0 (emmu-seq-num-blocks s))))
          (if (##fx= (atomic-fxbox-ref ws (memory-order acquire)) s0) nb
            (:- (with-arena-lock (emmu-slab-arena-mu a)
                  (if (%seq-released? s) 0 (emmu-seq-num-blocks s))) :fixnum)))
        (:- (with-arena-lock (emmu-slab-arena-mu a)
              (if (%seq-released? s) 0 (emmu-seq-num-blocks s))) :fixnum)))))

(def (emmu-seq-block-at (seq : :t) (idx : :fixnum))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq) (fx< idx 0))
    -1
    (let* ((s  (:- seq emmu-seq))
           (a  (emmu-seq-arena s))
           (ws (%arena-write-seq-af a))
           (s0 (atomic-fxbox-ref ws (memory-order acquire))))
      (if (##fx= (##fxand s0 1) 0)
        (let ((b (if (or (%seq-released? s) (##fx>= idx (emmu-seq-num-blocks s)))
                   -1 (%seq-block-at-optimistic s idx))))
          (if (##fx= (atomic-fxbox-ref ws (memory-order acquire)) s0) b
            (:- (with-arena-lock (emmu-slab-arena-mu a)
                  (if (or (%seq-released? s) (fx>= idx (emmu-seq-num-blocks s)))
                    -1 (%seq-block-at-raw s idx))) :fixnum)))
        (:- (with-arena-lock (emmu-slab-arena-mu a)
              (if (or (%seq-released? s) (fx>= idx (emmu-seq-num-blocks s)))
                -1 (%seq-block-at-raw s idx))) :fixnum)))))

(def (emmu-seq-shared-prefix-blocks (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    0
    (let ((a (emmu-seq-arena seq)))
      (:- (with-arena-lock (emmu-slab-arena-mu a)
            (if (and (not (%seq-released? seq)) (emmu-pt-seg? (emmu-seq-prefix-seg seq)))
              (emmu-seq-prefix-blocks seq)
              0))
          :fixnum))))

(def (emmu-seq-prefix-seg-refcount (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    0
    (let ((a (emmu-seq-arena seq)))
      (:- (with-arena-lock (emmu-slab-arena-mu a)
            (let ((seg (emmu-seq-prefix-seg seq)))
              (if (and (not (%seq-released? seq)) (emmu-pt-seg? seg))
                (emmu-pt-seg-refcount seg)
                0)))
          :fixnum))))

;; Lock-free Seqlock Prefill-side `emmu-seq` batch extraction (`0` locks, `0` atomic writes on
;; uncontended reads; exact linearizable fallback to `a.mu` iff a concurrent writer overlaps).
(def (emmu-seq-read-blocks-batch!
       (seq : :t) (start-idx : :fixnum) (count : :fixnum)
       (dsts-vec : :vector) (lens-s32 : :s32vector)
       (out-bids-s32 : :t := #f)) => :fixnum
  (cond
    ((or (not (emmu-seq? seq)) (%seq-released? seq)
         (fx< start-idx 0) (fx< count 0)
         (not (vector? dsts-vec)) (not (s32vector? lens-s32))
         (fx> count (vector-length dsts-vec))
         (fx> count (s32vector-length lens-s32))
         (and out-bids-s32 (or (not (s32vector? out-bids-s32))
                               (fx< (s32vector-length (:- out-bids-s32 :s32vector)) count))))
     -1)
    ((fx= count 0)
     (let ((a (emmu-seq-arena (:- seq emmu-seq))))
       (if (not (%arena-open? a))
         -1
         (:- (with-arena-lock (emmu-slab-arena-mu a)
               (if (or (not (%arena-open? a)) (%seq-released? (:- seq emmu-seq))
                       (fx> start-idx (emmu-seq-num-blocks (:- seq emmu-seq))))
                 -1
                 0))
             :fixnum))))
    (else
     (emmu-seq-ensure-host-kv-synced! seq)
     (let* ((s    (:- seq emmu-seq))
            (a    (emmu-seq-arena s))
            (bids (if (s32vector? out-bids-s32)
                    (:- out-bids-s32 :s32vector)
                    (make-s32vector count -1)))
            (ws   (%arena-write-seq-af a))
            (s0   (atomic-fxbox-ref ws (memory-order acquire)))
            (seqlock-rc
             (if (not (##fx= (##fxand s0 1) 0))
               -2
               (let* ((ok-hdr? (and (%arena-open? a) (not (%seq-released? s))
                                    (##fx<= (##fx+ start-idx count) (emmu-seq-num-blocks s))))
                      (ok-ids? (if (not ok-hdr?) #f
                                 (let lp ((i 0))
                                   (if (##fx>= i count) #t
                                     (let ((b (%seq-block-at-optimistic s (##fx+ start-idx i))))
                                       (if (##fx< b 0) #f
                                         (begin (s32vector-set! bids i b) (lp (##fx+ i 1)))))))))
                      (s1 (atomic-fxbox-ref ws (memory-order acquire))))
                 (cond
                   ((not (##fx= s1 s0)) -2)
                   ((not ok-ids?) -1)
                   (else
                    (let ((rrc (%slab-read-batch-seqlock-try! a ws s0 bids 0 dsts-vec lens-s32 count)))
                      (if (##fx= rrc 0) count rrc))))))))
       (if (##fx= seqlock-rc -2)
         (if (not (%arena-open? a))
           -1
           (:- (with-arena-lock (emmu-slab-arena-mu a)
                 (if (or (not (%arena-open? a)) (%seq-released? s)
                         (fx> (fx+ start-idx count) (emmu-seq-num-blocks s)))
                   -1
                   (begin
                     (let lp ((i 0))
                       (when (fx< i count)
                         (s32vector-set! bids i (%seq-block-at-raw s (fx+ start-idx i)))
                         (lp (fx+ i 1))))
                     (if (fx= (%slab-read-batch-locked! a bids 0 dsts-vec lens-s32 count) 0)
                       count
                       -1))))
               :fixnum))
         seqlock-rc)))))

;; Zero-copy lock-free Seqlock Prefill-side `emmu-seq` borrow read.
(def (emmu-seq-borrow-read-blocks!
       (seq : :t) (start-idx : :fixnum) (count : :fixnum)
       (bids-buf : :s32vector) (read-fn : :procedure))
  (cond
    ((or (not (emmu-seq? seq)) (%seq-released? seq) (fx< start-idx 0) (fx<= count 0)
         (not (s32vector? bids-buf)) (fx< (s32vector-length bids-buf) count)) -1)
    (else
     (emmu-seq-ensure-host-kv-synced! seq)
     (let* ((s    (:- seq emmu-seq)) (a (emmu-seq-arena s))
            (brfn (%arena-borrow-read-fn a)) (sbuf (emmu-slab-arena-slab-u8 a))
            (ops  (emmu-slab-arena-ops a)))
       (if (not (or (u8vector? sbuf) (and (shm-mmap-ops? ops) (procedure? brfn)))) -2
         (let* ((ws   (%arena-write-seq-af a)) (pool (%arena-sharded-pool a))
                (maxb (emmu-slab-arena-max-blocks a)) (bpb (emmu-slab-arena-bytes-per-block a))
                (rcs  (emmu-slab-arena-refcounts a))
                (s0   (atomic-fxbox-ref ws (memory-order acquire))))
           (if (not (##fx= (##fxand s0 1) 0)) -2
             (let* ((ok-ids? (and (%arena-open? a) (not (%seq-released? s))
                                  (##fx<= (##fx+ start-idx count) (emmu-seq-num-blocks s))
                                  (let lp ((i 0))
                                    (if (##fx>= i count) #t
                                      (let ((b (%seq-block-at-optimistic s (##fx+ start-idx i))))
                                        (if (or (##fx< b 0) (##fx>= b maxb)) #f
                                          (begin (s32vector-set! bids-buf i b) (lp (##fx+ i 1)))))))))
                    (s1 (atomic-fxbox-ref ws (memory-order acquire))))
               (cond
                 ((not (##fx= s1 s0)) -2)
                 ((not ok-ids?) -1)
                 (else
                  (let-values (((samep psnap) (%slab-bids-seqlock-snapshot pool bids-buf 0 count)))
                    (if (##fx= samep -2) -2
                      (let ((live-ok?
                             (and (%arena-open? a)
                                  (let vlp ((i 0))
                                    (if (##fx>= i count) #t
                                      (if (##fx> (s32vector-ref rcs (s32vector-ref bids-buf i)) 0)
                                        (vlp (##fx+ i 1)) #f))))))
                        (cond
                          ((or (not (##fx= (atomic-fxbox-ref ws (memory-order acquire)) s0))
                               (not (%slab-bids-seqlock-unchanged? pool samep psnap bids-buf 0 count))) -2)
                          ((not live-ok?) -1)
                          (else
                           (let ((verify-fn
                                   (lambda ()
                                     (and (%arena-open? a) (not (%seq-released? s))
                                          (##fx= (atomic-fxbox-ref ws (memory-order acquire)) s0)
                                          (%slab-bids-seqlock-unchanged? pool samep psnap bids-buf 0 count)))))
                             (cond
                               ((and (shm-mmap-ops? ops) (procedure? brfn))
                                (brfn (emmu-slab-arena-slab-addr a) bpb bids-buf 0 count
                                      (lambda (backing boff bb bids _boff cnt)
                                        (read-fn backing boff bb bids cnt verify-fn))))
                               ((u8vector? sbuf)
                                (read-fn (:- sbuf :u8vector) 0 bpb bids-buf count verify-fn))
                               (else -2))))))))))))))))))

;; Atomic decoupled SSM sole-owner checks and race-free transfers (`a.mu -> sp.mu`).
(def (emmu-seq-ssm-is-sole-owner (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    #f
    (let ((a (emmu-seq-arena seq)))
      (if (not (%arena-open? a))
        #f
        (with-arena-lock (emmu-slab-arena-mu a)
          (if (or (not (%arena-open? a)) (%seq-released? seq))
            #f
            (let ((sid (emmu-seq-ssm-slot-id seq))
                  (sp (emmu-slab-arena-ssm-pool a)))
              (and (fx>= sid 0)
                   (emmu-slab-arena? sp)
                   (fx= (emmu-slab-refcount sp sid) 1)))))))))

(def (emmu-seq-take-sole-ssm-slot! (dst : :t) (src : :t))
  (if (or (not (emmu-seq? dst)) (not (emmu-seq? src))
          (eq? dst src)
          (not (eq? (emmu-seq-arena dst) (emmu-seq-arena src))))
    0
    (let ((a (emmu-seq-arena src)))
      (if (not (%arena-open? a))
        0
        (:- (with-arena-lock (emmu-slab-arena-mu a)
              (if (or (not (%arena-open? a))
                      (not (%seq-upgrade-shared! dst)) (not (%seq-upgrade-shared! src)))
                0
                (let ((sp (emmu-slab-arena-ssm-pool a))
                      (sid (emmu-seq-ssm-slot-id src)))
                  (if (or (not (emmu-slab-arena? sp)) (not (%arena-open? sp))
                          (fx< sid 0) (fx>= sid (emmu-slab-arena-max-blocks sp)))
                    0
                    (with-arena-lock (emmu-slab-arena-mu sp)
                      (if (or (not (%arena-open? sp))
                              (not (fx= (s32vector-ref (emmu-slab-arena-refcounts sp) sid) 1)))
                        0
                        (let ((old-dst (emmu-seq-ssm-slot-id dst)))
                          (when (fx>= old-dst 0)
                            (%slab-release-locked! sp old-dst))
                          (set! (emmu-seq-ssm-slot-id dst) sid)
                          (set! (emmu-seq-ssm-slot-id src) -1)
                          (atomic-fxbox-fetch-add! *ssm-inplace-borrows-b* 1
                                                   (memory-order acquire-release))
                          1)))))))
            :fixnum)))))

(def (emmu-seq-restore-ssm-slot! (dst : :t) (src : :t))
  (if (or (not (emmu-seq? dst)) (not (emmu-seq? src))
          (eq? dst src)
          (not (eq? (emmu-seq-arena dst) (emmu-seq-arena src))))
    0
    (let ((a (emmu-seq-arena src)))
      (if (not (%arena-open? a))
        0
        (:- (with-arena-lock (emmu-slab-arena-mu a)
              (if (or (not (%arena-open? a))
                      (not (%seq-upgrade-shared! dst)) (not (%seq-upgrade-shared! src)))
                0
                (let ((sp (emmu-slab-arena-ssm-pool a))
                      (sid (emmu-seq-ssm-slot-id src)))
                  (if (or (not (emmu-slab-arena? sp)) (not (%arena-open? sp))
                          (fx< sid 0) (fx>= sid (emmu-slab-arena-max-blocks sp)))
                    0
                    (with-arena-lock (emmu-slab-arena-mu sp)
                      (if (or (not (%arena-open? sp))
                              (fx<= (s32vector-ref (emmu-slab-arena-refcounts sp) sid) 0))
                        0
                        (let ((old-dst (emmu-seq-ssm-slot-id dst)))
                          (when (fx>= old-dst 0)
                            (%slab-release-locked! sp old-dst))
                          (set! (emmu-seq-ssm-slot-id dst) sid)
                          (set! (emmu-seq-ssm-slot-id src) -1)
                          1)))))))
            :fixnum)))))
