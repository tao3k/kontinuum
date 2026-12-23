;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme EMMU Slab Arena Storage Plane (Tier-1 SSOT `std/lease/emmu-slab-storage.ss`, ADR-0191 / ADR-0203).
;;;
;;; Zero direct FFI imports! Zero `Any`! Strictly < 800 lines.
;;; Provides:
;;;   - Typed `final: #t` structs `emmu-slab-arena`, `emmu-pt-seg`, `emmu-seq`.
;;;   - Zero-closure `unwind-protect` FIFO completion-gate guard `with-arena-lock`.
;;;   - Exact-once acquire-release atomic `closed-b` destroy with lock drain and
;;;     unlocked teardown callbacks.
;;;   - Bounds-checked slab byte I/O, pre-allocated zero-fill buffer with rollback
;;;     on write failure, signed-32-bit refcount overflow cap.
;;;   - Locked `emmu-arena-attach-ssm-pool!` swap.
;;;   - ADR-0203 `defmethod/tracked` `EmmuSlabArenaEngine.` prototype.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/lease/shm-slab-engine)

(export (struct-out emmu-slab-arena)
        (struct-out emmu-pt-seg)
        (struct-out emmu-seq)
        with-arena-lock
        with-arena-write-lock
        %arena-write-seq-af
        %slab-read-batch-seqlock-try!
        +page-align+
        +dir-to-mmap+
        +dir-from-mmap+
        +max-slab-refcount+
        +slab-arena-max-bytes+
        *ssm-inplace-borrows-b*
        %arena-open?
        %seq-released?
        emmu-slab-arena-closed?
        emmu-seq-released?
        %slab-alloc-locked!
        %slab-alloc-zeroed-locked!
        %slab-retain-locked!
        %slab-release-locked!
        %slab-read-bytes-locked!
        %slab-read-batch-locked!
        %slab-write-bytes-locked!
        %slab-copy-block-locked!
        emmu-arena-create
        emmu-arena-destroy!
        emmu-arena-open?
        emmu-arena-live-blocks
        emmu-arena-peak-live-blocks
        emmu-arena-cow-copy-blocks
        emmu-arena-cow-copy-bytes
        emmu-arena-reset-stats!
        emmu-arena-prefix-seg-live
        emmu-arena-high-water-live-index
        emmu-arena-attach-ssm-pool!
        emmu-arena-ssm-live-slots
        emmu-arena-ssm-capacity
        emmu-arena-ssm-inplace-borrows
        emmu-slab-alloc!
        emmu-slab-retain!
        emmu-slab-retain-if-live-gen!
        emmu-slab-release!
        emmu-slab-refcount
        emmu-slab-gen
        emmu-slab-set-tier!
        emmu-slab-get-tier
        emmu-slab-set-state-kind!
        emmu-slab-get-state-kind
        emmu-slab-read-bytes!
        emmu-slab-write-bytes!
        emmu-slab-copy-block!
        emmu-slab-alloc-and-write-batch!
        emmu-slab-alloc-and-fill-batch!
        emmu-arena-direct-fill-capable?
        emmu-slab-read-batch!
        emmu-slab-release-batch!
        EmmuSlabArenaEngine.)

(def +page-align+ 16384)
(def +dir-to-mmap+ 0)
(def +dir-from-mmap+ 1)
(def +max-slab-refcount+ #x3FFFFFFF)
(def +slab-arena-max-bytes+ #xFFFFC000)
(def *ssm-inplace-borrows-b* (make-atomic-fxbox 0))

;; Zero-closure exception-safe FIFO completion-gate guard & Seqlock write guard.
(defrule (with-arena-lock mu body ...)
  (with-completion-fifo-gate mu body ...))

(defstruct emmu-arena-batch-ctrl
  ((scatter-fn     : :t)
   (gather-fn      : :t)
   (write-seq-af   : :t)
   (borrow-fill-fn : :t)
   (free-stack     : :s32vector)
   (free-top       : :fixnum))
  final: #t)

(defstruct emmu-slab-arena
  ((ops              : :t)       ;; #f (pure u8vector) or shm-mmap-ops
   (max-blocks       : :fixnum)
   (bytes-per-block  : :fixnum)
   (slab-addr        : :t)       ;; uint64 mmap base address (0 when u8vector-backed)
   (slab-alloc-bytes : :fixnum)
   (slab-u8          : :t)       ;; u8vector when ops=#f, else #f
   (mu               : :t)
   (refcounts        : :t)       ;; s32vector [max-blocks]
   (gens             : :t)       ;; u64vector [max-blocks]
   (tiers            : :t)       ;; s32vector [max-blocks]
   (state-kinds      : :t)       ;; s32vector [max-blocks]
   (live-blocks      : :fixnum)
   (peak-live        : :fixnum)
   (scan-cursor      : :fixnum)
   (cow-copy-blocks  : :fixnum)
   (cow-copy-bytes   : :fixnum)
   (live-prefix-segs : :fixnum)
   (ssm-pool         : :t)       ;; #f or child emmu-slab-arena
   (dram-state       : :t)       ;; attached by tier-dram-bank.ss
   (c-view           : :t)       ;; optional cached POD pointer in ffi-engine
   (c-view-free-fn   : :t)
   (closed-b         : :t)       ;; single-source atomic-fxbox: 0=open, 1=closed
   (zero-u8          : :t)       ;; pre-allocated zero block buffer (0 B/op alloc zero-fill)
   (scatter-write-fn : :t))      ;; optional batch hook: `#f`, scatter proc, or `(cons scatter gather)`
  final: #t)

(def (%arena-write-seq-af (a : emmu-slab-arena))
  (emmu-arena-batch-ctrl-write-seq-af (:- (emmu-slab-arena-scatter-write-fn a) emmu-arena-batch-ctrl)))

(defrule (with-arena-write-lock a body ...)
  (let* ((%a a) (%ws (%arena-write-seq-af %a)))
    (with-completion-fifo-gate (emmu-slab-arena-mu %a)
      (atomic-fxbox-fetch-add! %ws 1 (memory-order acquire-release))
      (unwind-protect (begin body ...) (atomic-fxbox-fetch-add! %ws 1 (memory-order release))))))

;; Immutable persistent page-table prefix segment (`O(1)` logical COW fork).
(defstruct emmu-pt-seg
  ((arena         : emmu-slab-arena)
   (parent-seg    : :t)       ;; #f or emmu-pt-seg
   (parent-blocks : :fixnum)
   (owned-blocks  : :fixnum)
   (snap-blocks   : :fixnum)
   (block-ids     : :t)       ;; s32vector [snap-blocks]
   (refcount      : :fixnum))
  final: #t)

(defstruct emmu-seq
  ((arena         : emmu-slab-arena)
   (max-blocks    : :fixnum)
   (num-blocks    : :fixnum)
   (block-ids     : :t)       ;; s32vector [max-blocks]
   (prefix-seg    : :t)       ;; #f or emmu-pt-seg
   (prefix-blocks : :fixnum)
   (ssm-slot-id   : :fixnum)  ;; -1 when unallocated
   (ext-sess      : :t)       ;; opaque external model session pointer if any
   (ext-free-fn   : :t)
   (c-handle      : :t)       ;; optional POD view cached by ffi-engine
   (c-free-fn     : :t)
   (released-b    : :t))      ;; single-source atomic-fxbox: 0=live, 1=released
  final: #t)

(def (emmu-slab-arena-closed? (a : :t)) => :boolean
  (or (not (emmu-slab-arena? a))
      (not (fx= (atomic-fxbox-ref (emmu-slab-arena-closed-b a) (memory-order acquire)) 0))))

(def (emmu-seq-released? (seq : :t)) => :boolean
  (or (not (emmu-seq? seq))
      (not (fx= (atomic-fxbox-ref (emmu-seq-released-b seq) (memory-order acquire)) 0))))

(def (%arena-open? (a : emmu-slab-arena))
  (and (emmu-slab-arena? a)
       (fx= (atomic-fxbox-ref (emmu-slab-arena-closed-b a) (memory-order acquire)) 0)))

(def (%seq-released? (seq : emmu-seq))
  (emmu-seq-released? seq))

(def (emmu-arena-open? (a : :t))
  (and (emmu-slab-arena? a)
       (%arena-open? a)))

(def (%align-up (n : :fixnum) (a : :fixnum))
  (let ((rem (fxmodulo n a)))
    (if (fx= rem 0) n (fx+ n (fx- a rem)))))

(def (emmu-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum)
                        (ops : :t := #f) (scatter-write-fn : :t := #f)
                        (gather-read-fn : :t := #f) (borrow-fill-fn : :t := #f))
  (if (or (fx<= max-blocks 0) (fx<= bytes-per-block 0))
    #f
    (let* ((raw-bytes (* max-blocks bytes-per-block))
           (base-bytes (if (> raw-bytes +page-align+) raw-bytes +page-align+)))
      (if (or (> raw-bytes +slab-arena-max-bytes+)
              (> base-bytes +slab-arena-max-bytes+))
        #f
        (let* ((alloc-bytes (%align-up (:- base-bytes :fixnum) +page-align+))
               (gens (make-u64vector max-blocks 1))
               (zero-buf (make-u8vector bytes-per-block 0)))
          (if (> alloc-bytes +slab-arena-max-bytes+)
            #f
            (if (shm-mmap-ops? ops)
              (let* ((out (make-u64vector 2 0))
                     (rc ((shm-mmap-ops-open-fn ops) "" alloc-bytes 2 out))
                     (addr (u64vector-ref out 0)))
                (if (or (not (fixnum? rc)) (not (fx= rc 0)) (<= addr 0))
                  #f
                  (make-emmu-slab-arena
                   ops max-blocks bytes-per-block addr alloc-bytes #f
                   (make-completion-fifo-gate 'emmu-slab-arena)
                   (make-s32vector max-blocks 0) gens (make-s32vector max-blocks 0) (make-s32vector max-blocks 0)
                   0 0 0 0 0 0 #f #f #f #f (make-atomic-fxbox 0) zero-buf
                   (make-emmu-arena-batch-ctrl scatter-write-fn gather-read-fn (make-atomic-fxbox 0) borrow-fill-fn (make-s32vector max-blocks -1) 0))))
              (make-emmu-slab-arena
               #f max-blocks bytes-per-block 0 (:- raw-bytes :fixnum) (make-u8vector (:- raw-bytes :fixnum) 0)
               (make-completion-fifo-gate 'emmu-slab-arena) (make-s32vector max-blocks 0) gens
               (make-s32vector max-blocks 0) (make-s32vector max-blocks 0) 0 0 0 0 0 0 #f #f #f #f
               (make-atomic-fxbox 0) zero-buf
               (make-emmu-arena-batch-ctrl #f #f (make-atomic-fxbox 0) #f (make-s32vector max-blocks -1) 0)))))))))

;; Exact-once acquire-release atomic destroy with lock drain and unlocked teardown.
(def (emmu-arena-destroy! (a : :t))
  (when (and (emmu-slab-arena? a)
             (fx= (atomic-fxbox-swap! (emmu-slab-arena-closed-b a) 1 (memory-order acquire-release)) 0))
    (let ((cv #f) (cv-fn #f) (sp #f) (ops #f) (addr 0) (alloc-bytes 0))
      (with-arena-write-lock a
        (set! cv (emmu-slab-arena-c-view a))
        (set! cv-fn (emmu-slab-arena-c-view-free-fn a))
        (set! (emmu-slab-arena-c-view a) #f)
        (set! sp (emmu-slab-arena-ssm-pool a))
        (set! (emmu-slab-arena-ssm-pool a) #f)
        (set! ops (emmu-slab-arena-ops a))
        (set! addr (emmu-slab-arena-slab-addr a))
        (set! alloc-bytes (emmu-slab-arena-slab-alloc-bytes a))
        (set! (emmu-slab-arena-slab-addr a) 0)
        (set! (emmu-slab-arena-slab-u8 a) #f))
      (when (and cv cv-fn) (cv-fn cv))
      (when (emmu-slab-arena? sp) (emmu-arena-destroy! sp))
      (when (and (shm-mmap-ops? ops) (> addr 0))
        ((shm-mmap-ops-close-fn ops) addr alloc-bytes)))))

(def (emmu-arena-live-blocks (a : :t))
  (if (emmu-slab-arena? a) (:- (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-live-blocks a)) :fixnum) 0))
(def (emmu-arena-peak-live-blocks (a : :t))
  (if (emmu-slab-arena? a) (:- (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-peak-live a)) :fixnum) 0))
(def (emmu-arena-cow-copy-blocks (a : :t))
  (if (emmu-slab-arena? a) (:- (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-cow-copy-blocks a)) :fixnum) 0))
(def (emmu-arena-cow-copy-bytes (a : :t))
  (if (emmu-slab-arena? a) (:- (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-cow-copy-bytes a)) :fixnum) 0))

(def (emmu-arena-reset-stats! (a : :t))
  (when (emmu-slab-arena? a)
    (with-arena-lock (emmu-slab-arena-mu a)
      (set! (emmu-slab-arena-cow-copy-blocks a) 0)
      (set! (emmu-slab-arena-cow-copy-bytes a) 0)
      (set! (emmu-slab-arena-peak-live a) (emmu-slab-arena-live-blocks a)))))

(def (emmu-arena-prefix-seg-live (a : :t))
  (if (emmu-slab-arena? a)
    (:- (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-live-prefix-segs a)) :fixnum)
    0))

(def (emmu-arena-high-water-live-index (a : :t))
  (if (not (emmu-slab-arena? a))
    0
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (let ((rcs (emmu-slab-arena-refcounts a)))
            (let lp ((i (fx- (emmu-slab-arena-max-blocks a) 1)))
              (cond ((fx< i 0) 0)
                    ((fx> (s32vector-ref rcs i) 0) (fx+ i 1))
                    (else (lp (fx- i 1)))))))
        :fixnum)))

;; Race-free locked SSM pool attach with unlocked old-pool teardown.
(def (emmu-arena-attach-ssm-pool! (a : :t) (max-slots : :fixnum) (slot-bytes : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))
          (fx<= max-slots 0) (fx<= slot-bytes 0))
    -1
    (let ((sp (emmu-arena-create max-slots slot-bytes (emmu-slab-arena-ops a))))
      (if (not sp)
        -1
        (let ((detached #f)
              (ok? #f))
          (with-arena-lock (emmu-slab-arena-mu a)
            (when (%arena-open? a)
              (let ((old (emmu-slab-arena-ssm-pool a)))
                (unless (and (emmu-slab-arena? old) (fx> (emmu-arena-live-blocks old) 0))
                  (set! detached old)
                  (set! (emmu-slab-arena-ssm-pool a) sp)
                  (set! ok? #t)))))
          (if ok?
            (begin
              (when (emmu-slab-arena? detached) (emmu-arena-destroy! detached))
              0)
            (begin
              (emmu-arena-destroy! sp)
              -1)))))))

(def (emmu-arena-ssm-live-slots (a : :t))
  (if (not (emmu-slab-arena? a))
    0
    (let ((sp (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-ssm-pool a))))
      (if (emmu-slab-arena? sp) (emmu-arena-live-blocks sp) 0))))

(def (emmu-arena-ssm-capacity (a : :t))
  (if (not (emmu-slab-arena? a))
    0
    (let ((sp (with-arena-lock (emmu-slab-arena-mu a) (emmu-slab-arena-ssm-pool a))))
      (if (emmu-slab-arena? sp) (emmu-slab-arena-max-blocks sp) 0))))

(def (emmu-arena-ssm-inplace-borrows)
  (atomic-fxbox-ref *ssm-inplace-borrows-b* (memory-order acquire)))

;; --- Internal locked slab raw byte I/O (closed + bounds validated) ---
(def (%slab-rw-bytes-locked! (a : emmu-slab-arena) (bid : :fixnum) (u8 : :t)
                             (u8-off : :fixnum) (len : :fixnum) (dir : :fixnum))
  (if (or (not (%arena-open? a)) (not (u8vector? u8))
          (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)) (fx< u8-off 0))
    -1
    (let* ((bpb (emmu-slab-arena-bytes-per-block a)) (n (if (fx< len 0) bpb (fxmin len bpb))))
      (cond
        ((fx> (fx+ u8-off n) (u8vector-length u8)) -1)
        ((fx= n 0) 0)
        (else
         (let ((ops (emmu-slab-arena-ops a)))
           (if (shm-mmap-ops? ops)
             (let ((addr (emmu-slab-arena-slab-addr a)))
               (if (<= addr 0) -1
                 (let ((rc ((shm-mmap-ops-copy-u8-fn ops) (+ addr (* bid bpb)) u8 u8-off n dir)))
                   (if (and (fixnum? rc) (fx= rc 0)) 0 -1))))
             (let ((buf (emmu-slab-arena-slab-u8 a)))
               (if (not (u8vector? buf)) -1
                 (begin
                   (if (fx= dir +dir-from-mmap+)
                     (subu8vector-move! buf (* bid bpb) (+ (* bid bpb) n) u8 u8-off)
                     (subu8vector-move! u8 u8-off (+ u8-off n) buf (* bid bpb)))
                   0))))))))))

(def (%slab-read-bytes-locked! (a : emmu-slab-arena) (bid : :fixnum) (dst-u8 : :t) (dst-off : :fixnum) (len : :fixnum))
  (%slab-rw-bytes-locked! a bid dst-u8 dst-off len +dir-from-mmap+))
(def (%slab-write-bytes-locked! (a : emmu-slab-arena) (bid : :fixnum) (src-u8 : :t) (src-off : :fixnum) (len : :fixnum))
  (%slab-rw-bytes-locked! a bid src-u8 src-off len +dir-to-mmap+))

(def (%slab-copy-block-locked! (a : emmu-slab-arena) (dst-bid : :fixnum) (src-bid : :fixnum))
  (if (or (not (%arena-open? a))
          (fx< dst-bid 0) (fx>= dst-bid (emmu-slab-arena-max-blocks a))
          (fx< src-bid 0) (fx>= src-bid (emmu-slab-arena-max-blocks a)))
    -1
    (if (fx= dst-bid src-bid)
      0
      (let ((bpb (emmu-slab-arena-bytes-per-block a))
            (ops (emmu-slab-arena-ops a)))
        (if (shm-mmap-ops? ops)
          (let ((addr (emmu-slab-arena-slab-addr a)))
            (if (<= addr 0)
              -1
              (let ((rc ((shm-mmap-ops-memcpy-fn ops)
                         (+ addr (* dst-bid bpb))
                         (+ addr (* src-bid bpb))
                         bpb)))
                (if (and (fixnum? rc) (fx= rc 0)) 0 -1))))
          (let ((buf (emmu-slab-arena-slab-u8 a)))
            (if (not (u8vector? buf))
              -1
              (begin
                (subu8vector-move! buf (* src-bid bpb) (+ (* src-bid bpb) bpb)
                                   buf (* dst-bid bpb))
                0))))))))

(def (emmu-slab-read-bytes! (a : :t) (bid : :fixnum) (dst-u8 : :u8vector)
                            (dst-off : :fixnum := 0) (len : :fixnum := -1))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a)))
    -1
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (%slab-read-bytes-locked! a bid dst-u8 dst-off len))
        :fixnum)))

(def (emmu-slab-write-bytes! (a : :t) (bid : :fixnum) (src-u8 : :u8vector)
                             (src-off : :fixnum := 0) (len : :fixnum := -1))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a)))
    -1
    (:- (with-arena-write-lock a (%slab-write-bytes-locked! a bid src-u8 src-off len)) :fixnum)))

(def (emmu-slab-copy-block! (a : :t) (dst-bid : :fixnum) (src-bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a)))
    -1
    (:- (with-arena-write-lock a (%slab-copy-block-locked! a dst-bid src-bid)) :fixnum)))

;; --- Internal locked slab alloc/retain/release (O(1) LIFO free-stack fast path) ---
(def (%slab-alloc-locked! (a : emmu-slab-arena))
  (if (not (%arena-open? a)) -1
    (let* ((maxb (emmu-slab-arena-max-blocks a)) (rcs (emmu-slab-arena-refcounts a))
           (ctrl (:- (emmu-slab-arena-scatter-write-fn a) emmu-arena-batch-ctrl))
           (top  (emmu-arena-batch-ctrl-free-top ctrl))
           (idx  (let pop-lp ((t top))
                   (if (##fx> t 0)
                     (let* ((nt (##fx- t 1)) (cand (s32vector-ref (emmu-arena-batch-ctrl-free-stack ctrl) nt)))
                       (set! (emmu-arena-batch-ctrl-free-top ctrl) nt)
                       (if (and (##fx>= cand 0) (##fx< cand maxb) (##fx= (s32vector-ref rcs cand) 0)) cand (pop-lp nt)))
                     (let ((start (emmu-slab-arena-scan-cursor a)))
                       (let lp ((k 0))
                         (if (##fx>= k maxb) -1
                           (let ((i (let ((s (##fx+ start k))) (if (##fx>= s maxb) (##fx- s maxb) s))))
                             (if (##fx= (s32vector-ref rcs i) 0)
                               (begin (set! (emmu-slab-arena-scan-cursor a) (let ((n1 (##fx+ i 1))) (if (##fx>= n1 maxb) 0 n1))) i)
                               (lp (##fx+ k 1)))))))))))
      (if (##fx< idx 0) -1
        (begin
          (s32vector-set! rcs idx 1)
          (s32vector-set! (emmu-slab-arena-tiers a) idx 0)
          (s32vector-set! (emmu-slab-arena-state-kinds a) idx 0)
          (let ((live (##fx+ (emmu-slab-arena-live-blocks a) 1)))
            (set! (emmu-slab-arena-live-blocks a) live)
            (when (##fx> live (emmu-slab-arena-peak-live a)) (set! (emmu-slab-arena-peak-live a) live)))
          idx)))))

(def (%slab-retain-locked! (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (not (%arena-open? a))
          (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (let* ((rcs (emmu-slab-arena-refcounts a))
           (rc (s32vector-ref rcs bid)))
      (if (or (fx<= rc 0) (fx>= rc +max-slab-refcount+))
        -1
        (let ((nxt (fx+ rc 1)))
          (s32vector-set! rcs bid nxt)
          nxt)))))

(def (%slab-release-locked! (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (let* ((rcs (emmu-slab-arena-refcounts a))
           (rc (s32vector-ref rcs bid)))
      (if (fx<= rc 0)
        -1
        (let ((nxt (fx- rc 1)))
          (s32vector-set! rcs bid nxt)
          (when (fx= nxt 0)
            (let ((gens (emmu-slab-arena-gens a))
                  (ctrl (:- (emmu-slab-arena-scatter-write-fn a) emmu-arena-batch-ctrl)))
              (u64vector-set! gens bid (+ (u64vector-ref gens bid) 1))
              (let ((top (emmu-arena-batch-ctrl-free-top ctrl))
                    (stk (emmu-arena-batch-ctrl-free-stack ctrl)))
                (when (##fx< top (s32vector-length stk))
                  (s32vector-set! stk top bid)
                  (set! (emmu-arena-batch-ctrl-free-top ctrl) (##fx+ top 1)))))
            (set! (emmu-slab-arena-live-blocks a) (fx- (emmu-slab-arena-live-blocks a) 1)))
          nxt)))))

;; Allocate a block and zero-fill via pre-allocated `zero-u8`, rolling back on failure.
(def (%slab-alloc-zeroed-locked! (a : emmu-slab-arena))
  (let ((bid (%slab-alloc-locked! a)))
    (if (fx< bid 0)
      -1
      (let* ((bpb (emmu-slab-arena-bytes-per-block a))
             (rc (%slab-write-bytes-locked! a bid (emmu-slab-arena-zero-u8 a) 0 bpb)))
        (if (fx= rc 0)
          bid
          (begin
            (%slab-release-locked! a bid)
            -1))))))

(def (emmu-slab-alloc! (a : :t))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))) -1
    (:- (with-arena-write-lock a (%slab-alloc-zeroed-locked! a)) :fixnum)))

(def (emmu-slab-retain! (a : :t) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))) -1
    (:- (with-arena-write-lock a (%slab-retain-locked! a bid)) :fixnum)))

(def (emmu-slab-retain-if-live-gen! (a : :t) (bid : :fixnum) expected-gen)
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))
          (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (:- (with-arena-write-lock a
          (if (not (%arena-open? a)) 0
            (let ((rc (s32vector-ref (emmu-slab-arena-refcounts a) bid))
                  (gen (u64vector-ref (emmu-slab-arena-gens a) bid)))
              (if (and (fx> rc 0) (fx< rc +max-slab-refcount+) (= gen expected-gen))
                (begin (s32vector-set! (emmu-slab-arena-refcounts a) bid (fx+ rc 1)) 1)
                0))))
        :fixnum)))

(def (emmu-slab-release! (a : :t) (bid : :fixnum))
  (if (not (emmu-slab-arena? a)) -1
    (:- (with-arena-write-lock a (%slab-release-locked! a bid)) :fixnum)))

(def (%rollback-bids-locked! (ar : emmu-slab-arena) (bids : :s32vector) (off : :fixnum) (n : :fixnum)) => :void
  (let rb ((k 0))
    (when (##fx< k n)
      (%slab-release-locked! ar (s32vector-ref bids (##fx+ off k)))
      (s32vector-set! bids (##fx+ off k) -1)
      (rb (##fx+ k 1)))) (void))

(def (%alloc-private-bids-locked! (ar : emmu-slab-arena) (count : :fixnum) (out-bids : :s32vector) (out-off : :fixnum)) => :boolean
  (if (or (not (%arena-open? ar)) (fx> (fx+ (emmu-slab-arena-live-blocks ar) count) (emmu-slab-arena-max-blocks ar))) #f
    (let alp ((i 0))
      (if (##fx>= i count) #t
        (let ((bid (%slab-alloc-locked! ar)))
          (if (##fx< bid 0) (begin (%rollback-bids-locked! ar out-bids out-off i) #f)
            (begin (s32vector-set! out-bids (##fx+ out-off i) bid) (alp (##fx+ i 1)))))))))

(def (emmu-arena-direct-fill-capable? (a : :t)) => :boolean
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))) #f
    (let* ((ar (:- a emmu-slab-arena)) (ctrl (:- (emmu-slab-arena-scatter-write-fn ar) emmu-arena-batch-ctrl)))
      (or (u8vector? (emmu-slab-arena-slab-u8 ar))
          (and (shm-mmap-ops? (emmu-slab-arena-ops ar)) (procedure? (emmu-arena-batch-ctrl-borrow-fill-fn ctrl)))))))

;; Split metadata-alloc / lock-free disjoint scatter-write (`0` locks during `memcpy`, fail-closed rollback).
(def (emmu-slab-alloc-and-write-batch!
       (a : :t) (srcs-vec : :vector) (lens-s32 : :s32vector)
       (count : :fixnum) (out-bids-s32 : :s32vector) (out-off : :fixnum := 0)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (not (emmu-slab-arena? a)) (not (%arena-open? a)) (fx< count 0) (fx< out-off 0)
         (not (vector? srcs-vec)) (not (s32vector? lens-s32)) (not (s32vector? out-bids-s32))
         (fx> count (vector-length srcs-vec)) (fx> count (s32vector-length lens-s32))
         (fx> (fx+ out-off count) (s32vector-length out-bids-s32))) -1)
    (else
     (let* ((ar (:- a emmu-slab-arena)) (bpb (emmu-slab-arena-bytes-per-block ar)))
       (if (not (let vlp ((i 0))
                  (if (##fx>= i count) #t
                    (let ((src (##vector-ref srcs-vec i)) (len (s32vector-ref lens-s32 i)))
                      (if (or (not (u8vector? src)) (##fx< len 0) (##fx> len bpb) (##fx> len (u8vector-length (:- src :u8vector))))
                        #f (vlp (##fx+ i 1))))))) -1
         (let-values (((ok? ops addr sbuf sfn zbuf)
                       (with-arena-write-lock ar
                         (if (%alloc-private-bids-locked! ar count out-bids-s32 out-off)
                           (values #t (emmu-slab-arena-ops ar) (emmu-slab-arena-slab-addr ar) (emmu-slab-arena-slab-u8 ar)
                                   (emmu-arena-batch-ctrl-scatter-fn (:- (emmu-slab-arena-scatter-write-fn ar) emmu-arena-batch-ctrl))
                                   (:- (emmu-slab-arena-zero-u8 ar) :u8vector))
                           (values #f #f 0 #f #f #f)))))
           (if (not ok?) -1
             (let ((wrc (cond
                          ((and (shm-mmap-ops? ops) (procedure? sfn)) (sfn addr bpb out-bids-s32 out-off srcs-vec lens-s32 count zbuf))
                          ((u8vector? sbuf)
                           (let ((buf (:- sbuf :u8vector)))
                             (let wlp ((j 0))
                               (if (##fx>= j count) (if (%arena-open? ar) 0 -1)
                                 (let* ((bid (s32vector-ref out-bids-s32 (##fx+ out-off j))) (src (:- (##vector-ref srcs-vec j) :u8vector))
                                        (len (s32vector-ref lens-s32 j)) (off (##fx* bid bpb)))
                                   (when (##fx> len 0) (##subu8vector-move! src 0 len buf off))
                                   (when (##fx< len bpb) (##subu8vector-move! zbuf 0 (##fx- bpb len) buf (##fx+ off len)))
                                   (wlp (##fx+ j 1)))))))
                          (else
                           (with-arena-write-lock ar
                             (let wlp ((j 0))
                               (if (fx>= j count) 0
                                 (let* ((bid (s32vector-ref out-bids-s32 (fx+ out-off j))) (src (:- (vector-ref srcs-vec j) :u8vector)) (len (s32vector-ref lens-s32 j)))
                                   (if (or (and (fx> len 0) (not (fx= (%slab-write-bytes-locked! ar bid src 0 len) 0)))
                                           (and (fx< len bpb) (not (fx= ((shm-mmap-ops-copy-u8-fn ops) (+ (emmu-slab-arena-slab-addr ar) (* bid bpb) len) zbuf 0 (fx- bpb len) +dir-to-mmap+) 0))))
                                     -1 (wlp (fx+ j 1)))))))))))
               (if (and (fixnum? wrc) (##fx= wrc 0) (%arena-open? ar)) 0
                 (begin (with-arena-write-lock ar (%rollback-bids-locked! ar out-bids-s32 out-off count)) -1))))))))))

;; Zero-copy split-alloc direct-into-slab fill (`0` scratch buffer, `0` locks during fill, fail-closed rollback).
;; Returns `0` on ok, `-2` if backing does not support direct borrow-fill, `-1` on fault/arena full.
(def (emmu-slab-alloc-and-fill-batch!
       (a : :t) (count : :fixnum) (out-bids-s32 : :s32vector) (out-off : :fixnum) (fill-fn : :procedure)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (not (emmu-slab-arena? a)) (not (%arena-open? a)) (fx< count 0) (fx< out-off 0)
         (not (s32vector? out-bids-s32)) (fx> (fx+ out-off count) (s32vector-length out-bids-s32))) -1)
    (else
     (let* ((ar (:- a emmu-slab-arena)) (bpb (emmu-slab-arena-bytes-per-block ar)))
       (let-values (((ok? ops addr sbuf bffn zbuf)
                     (with-arena-write-lock ar
                       (let* ((ctrl (:- (emmu-slab-arena-scatter-write-fn ar) emmu-arena-batch-ctrl))
                              (bf (emmu-arena-batch-ctrl-borrow-fill-fn ctrl))
                              (su (emmu-slab-arena-slab-u8 ar)) (op (emmu-slab-arena-ops ar)))
                         (if (and (or (u8vector? su) (and (shm-mmap-ops? op) (procedure? bf)))
                                  (%alloc-private-bids-locked! ar count out-bids-s32 out-off))
                           (values #t op (emmu-slab-arena-slab-addr ar) su bf (:- (emmu-slab-arena-zero-u8 ar) :u8vector))
                           (values #f #f 0 #f #f #f))))))
         (if (not ok?) -1
           (let ((rc (cond
                       ((and (shm-mmap-ops? ops) (procedure? bffn)) (bffn addr bpb out-bids-s32 out-off count zbuf fill-fn))
                       ((u8vector? sbuf) (fill-fn (:- sbuf :u8vector) 0 bpb out-bids-s32 out-off count zbuf))
                       (else -2))))
             (if (and (fixnum? rc) (##fx= rc 0) (%arena-open? ar)) 0
               (begin (with-arena-write-lock ar (%rollback-bids-locked! ar out-bids-s32 out-off count))
                      (if (and (fixnum? rc) (##fx= rc -2)) -2 -1))))))))))

;; Internal locked liveness-checked batch gather-read (0 bytes mutated on validation error).
(def (%slab-read-batch-locked!
       (ar : emmu-slab-arena) (bids-s32 : :s32vector) (bids-off : :fixnum)
       (dsts-vec : :vector) (lens-s32 : :s32vector) (count : :fixnum)) => :fixnum
  (let ((maxb (emmu-slab-arena-max-blocks ar)) (bpb (emmu-slab-arena-bytes-per-block ar))
        (rcs (emmu-slab-arena-refcounts ar)))
    (if (not (%arena-open? ar)) -1
      (let vlp ((i 0))
        (if (fx< i count)
          (let ((bid (s32vector-ref bids-s32 (fx+ bids-off i))) (dst (vector-ref dsts-vec i)) (len (s32vector-ref lens-s32 i)))
            (if (or (fx< bid 0) (fx>= bid maxb) (fx<= (s32vector-ref rcs bid) 0)
                    (not (u8vector? dst)) (fx< len 0) (fx> len bpb) (fx> len (u8vector-length (:- dst :u8vector))))
              -1 (vlp (fx+ i 1))))
          (let* ((ops (emmu-slab-arena-ops ar))
                 (gfn (emmu-arena-batch-ctrl-gather-fn (:- (emmu-slab-arena-scatter-write-fn ar) emmu-arena-batch-ctrl))))
            (cond
              ((and (shm-mmap-ops? ops) (procedure? gfn))
               (let ((rc (gfn (emmu-slab-arena-slab-addr ar) bpb bids-s32 bids-off dsts-vec lens-s32 count)))
                 (if (and (fixnum? rc) (fx= rc 0)) 0 -1)))
              ((u8vector? (emmu-slab-arena-slab-u8 ar))
               (let ((buf (:- (emmu-slab-arena-slab-u8 ar) :u8vector)))
                 (let rlp ((j 0))
                   (if (fx>= j count) 0
                     (let* ((bid (s32vector-ref bids-s32 (fx+ bids-off j))) (dst (:- (vector-ref dsts-vec j) :u8vector))
                            (len (s32vector-ref lens-s32 j)) (off (fx* bid bpb)))
                       (when (fx> len 0) (subu8vector-move! buf off (fx+ off len) dst 0))
                       (rlp (fx+ j 1)))))))
              (else
               (let rlp ((j 0))
                 (if (fx>= j count) 0
                   (let* ((bid (s32vector-ref bids-s32 (fx+ bids-off j))) (dst (vector-ref dsts-vec j)) (len (s32vector-ref lens-s32 j)))
                     (if (or (fx= len 0) (fx= (%slab-read-bytes-locked! ar bid dst 0 len) 0)) (rlp (fx+ j 1)) -1))))))))))))

;; Optimistic 100% lock-free Seqlock gather-read (`0` locks, `0` atomic writes).
;; Returns `0` (linearizable ok), `-1` (linearizable reject, `0` bytes mutated), or `-2` (retry under `a.mu`).
(def (%slab-read-batch-seqlock-try!
       (ar : emmu-slab-arena) ws (s0 : :fixnum)
       (bids-s32 : :s32vector) (bids-off : :fixnum)
       (dsts-vec : :vector) (lens-s32 : :s32vector) (count : :fixnum)) => :fixnum
  (let* ((ops (emmu-slab-arena-ops ar))
         (gfn (emmu-arena-batch-ctrl-gather-fn (:- (emmu-slab-arena-scatter-write-fn ar) emmu-arena-batch-ctrl)))
         (sbuf (emmu-slab-arena-slab-u8 ar))
         (addr (emmu-slab-arena-slab-addr ar))
         (maxb (emmu-slab-arena-max-blocks ar))
         (bpb  (emmu-slab-arena-bytes-per-block ar))
         (rcs  (emmu-slab-arena-refcounts ar)))
    (if (and (shm-mmap-ops? ops) (not (procedure? gfn))) -2
      (let* ((valid?
              (and (%arena-open? ar)
                   (let vlp ((i 0))
                     (if (##fx>= i count) #t
                       (let ((bid (s32vector-ref bids-s32 (##fx+ bids-off i)))
                             (dst (##vector-ref dsts-vec i))
                             (len (s32vector-ref lens-s32 i)))
                         (if (or (##fx< bid 0) (##fx>= bid maxb) (##fx<= (s32vector-ref rcs bid) 0)
                                 (not (u8vector? dst)) (##fx< len 0) (##fx> len bpb)
                                 (##fx> len (u8vector-length (:- dst :u8vector))))
                           #f (vlp (##fx+ i 1))))))))
             (s1 (atomic-fxbox-ref ws (memory-order acquire))))
        (cond
          ((not (##fx= s1 s0)) -2)
          ((not valid?) -1)
          (else
           (let ((rrc (cond
                        ((and (shm-mmap-ops? ops) (procedure? gfn))
                         (gfn addr bpb bids-s32 bids-off dsts-vec lens-s32 count))
                        ((u8vector? sbuf)
                         (let ((b (:- sbuf :u8vector)))
                           (let rlp ((j 0))
                             (if (##fx>= j count) 0
                               (let* ((bid (s32vector-ref bids-s32 (##fx+ bids-off j)))
                                      (dst (:- (##vector-ref dsts-vec j) :u8vector))
                                      (len (s32vector-ref lens-s32 j))
                                      (off (##fx* bid bpb)))
                                 (when (##fx> len 0) (##subu8vector-move! b off (##fx+ off len) dst 0))
                                 (rlp (##fx+ j 1)))))))
                        (else -2))))
             (if (not (##fx= (atomic-fxbox-ref ws (memory-order acquire)) s0)) -2
               (if (and (fixnum? rrc) (##fx= rrc 0)) 0 -1)))))))))

;; Lock-free Seqlock batch slab read with linearizable fallback to `a.mu` on concurrent writes.
(def (emmu-slab-read-batch!
       (a : :t) (bids-s32 : :s32vector) (dsts-vec : :vector)
       (lens-s32 : :s32vector) (count : :fixnum) (bids-off : :fixnum := 0)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (not (emmu-slab-arena? a)) (not (%arena-open? a)) (fx< count 0) (fx< bids-off 0)
         (not (s32vector? bids-s32)) (not (vector? dsts-vec)) (not (s32vector? lens-s32))
         (fx> (fx+ bids-off count) (s32vector-length bids-s32))
         (fx> count (vector-length dsts-vec)) (fx> count (s32vector-length lens-s32))) -1)
    (else
     (let* ((ar (:- a emmu-slab-arena)) (ws (%arena-write-seq-af ar))
            (s0 (atomic-fxbox-ref ws (memory-order acquire)))
            (rc (if (##fx= (##fxand s0 1) 0)
                  (%slab-read-batch-seqlock-try! ar ws s0 bids-s32 bids-off dsts-vec lens-s32 count)
                  -2)))
       (if (##fx= rc -2)
         (:- (with-arena-lock (emmu-slab-arena-mu ar)
               (%slab-read-batch-locked! ar bids-s32 bids-off dsts-vec lens-s32 count)) :fixnum)
         rc)))))

;; Single-lock batch release of `count` slab IDs (`bid < 0` entries skipped cleanly).
(def (emmu-slab-release-batch!
       (a : :t) (bids-s32 : :s32vector) (count : :fixnum) (off : :fixnum := 0)) => :fixnum
  (cond
    ((fx= count 0) 0)
    ((or (not (emmu-slab-arena? a)) (not (s32vector? bids-s32))
         (fx< count 0) (fx< off 0) (fx> (fx+ off count) (s32vector-length bids-s32))) -1)
    (else
     (let ((ar (:- a emmu-slab-arena)))
       (:- (with-arena-write-lock ar
             (let lp ((i 0) (released 0))
               (if (fx>= i count) released
                 (let ((bid (s32vector-ref bids-s32 (fx+ off i))))
                   (lp (fx+ i 1) (if (and (fx>= bid 0) (fx>= (%slab-release-locked! ar bid) 0)) (fx+ released 1) released))))))
           :fixnum)))))

(def (emmu-slab-refcount (a : :t) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (s32vector-ref (emmu-slab-arena-refcounts a) bid))
        :fixnum)))

(def (emmu-slab-gen (a : :t) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (with-arena-lock (emmu-slab-arena-mu a)
      (u64vector-ref (emmu-slab-arena-gens a) bid))))

(def (emmu-slab-set-tier! (a : :t) (bid : :fixnum) (tier : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))
          (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (if (%arena-open? a)
            (begin (s32vector-set! (emmu-slab-arena-tiers a) bid tier) 0)
            -1))
        :fixnum)))

(def (emmu-slab-get-tier (a : :t) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (s32vector-ref (emmu-slab-arena-tiers a) bid))
        :fixnum)))

(def (emmu-slab-set-state-kind! (a : :t) (bid : :fixnum) (sk : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))
          (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (if (%arena-open? a)
            (begin (s32vector-set! (emmu-slab-arena-state-kinds a) bid sk) 0)
            -1))
        :fixnum)))

(def (emmu-slab-get-state-kind (a : :t) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (:- (with-arena-lock (emmu-slab-arena-mu a)
          (s32vector-ref (emmu-slab-arena-state-kinds a) bid))
        :fixnum)))

;; ADR-0203 Tracked CLOS-MOP Prototype & Regime Specialization (`REQ-ESAC-5`).
(.def (EmmuSlabArenaEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-slab-arena
  implementation-name: 'pure-scheme-emmu-slab-arena-cow
  zero-ffi?: #t
  zero-ulp-exact?: #t
  max-slab-refcount: +max-slab-refcount+
  max-arena-bytes: +slab-arena-max-bytes+)

(def (%emmu-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EmmuSlabArenaEngine.)) ctx)
  (qualifier contract-and)
  (let ((maxb   (%emmu-ctx-get ctx 'max-blocks 64))
        (bpb    (%emmu-ctx-get ctx 'bytes-per-block 4096))
        (open?  (%emmu-ctx-get ctx 'arena-open? #t))
        (cow?   (%emmu-ctx-get ctx 'atomic-cow-enabled? #t)))
    (and (fixnum? maxb) (fx> maxb 0)
         (fixnum? bpb) (fx> bpb 0)
         (<= (* maxb bpb) +slab-arena-max-bytes+)
         (boolean? open?) open?
         (boolean? cow?) cow?)))

(defmethod/tracked (engine-capabilities (eng (prototype EmmuSlabArenaEngine.)))
  (qualifier policy-append)
  '(exact-once-atomic-arena-destroy
    persistent-pt-seg-cow-fork
    atomic-seq-adopt-conservation
    lock-atomic-cow-copy-rollback
    race-free-ssm-sole-owner-borrow
    zero-alloc-zero-fill-slab-buffer))

(defmethod/tracked (engine-specialize (eng (prototype EmmuSlabArenaEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . persistent-pt-seg-cow-slab-arena)
    (atomic-cow? . #t)
    (ssm-sole-borrow? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EmmuSlabArenaEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . persistent-pt-seg-cow-slab-arena)
    (atomic-cow? . #t)
    (ssm-sole-borrow? . #t)))
