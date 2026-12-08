;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme COW KV/MLA/SSM Slab Arena & O(1) Persistent Prefix-Tree Sequences
;;; (`runtime/emmu-kv/emmu-slab-arena.ss`, ADR-0191).
;;;
;;; Zero direct FFI imports! Replaces `csrc/core/arena.c`, `arena_seq.c`, and
;;; `csrc/ffi-arena.ss` completely:
;;;   - Backing slab memory is allocated via injected `shm-mmap-ops` (for page-aligned
;;;     zero-copy Metal `newBufferWithBytesNoCopy:` & CPU slab visibility) OR pure
;;;     Scheme `u8vector` when running standalone without external mmap.
;;;   - All refcounts, generation tags, tiers, state kinds, COW stats, O(1) immutable
;;;     persistent `pt-seg` prefix trees, and decoupled SSM slot in-place borrows are
;;;     100% pure Gerbil/Gambit Scheme (`:std/sync/atomic` + `:std/sync/threads`).

(import :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine)

(export (struct-out emmu-slab-arena)
        (struct-out emmu-pt-seg)
        (struct-out emmu-seq)
        emmu-arena-create
        emmu-arena-destroy!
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
        emmu-arena-bench-cow-ops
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
        emmu-seq-create
        emmu-seq-fork
        emmu-seq-fork-prefix
        emmu-seq-clone-eager
        emmu-seq-append-new-block!
        emmu-seq-ensure-writable-block!
        emmu-seq-ensure-writable-ssm-slot!
        emmu-seq-detach-prefix!
        emmu-seq-block-count
        emmu-seq-block-at
        emmu-seq-shared-prefix-blocks
        emmu-seq-prefix-seg-refcount
        emmu-seq-release-all!
        emmu-seq-adopt!
        emmu-seq-assemble-from-blocks
        emmu-seq-ssm-is-sole-owner
        emmu-seq-take-sole-ssm-slot!
        emmu-seq-restore-ssm-slot!)

(def +page-align+ 16384)
(def +dir-to-mmap+ 0)
(def +dir-from-mmap+ 1)
(def *ssm-inplace-borrows-b* (make-atomic-fxbox 0))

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
   (closed?          : :boolean))
  final: #t)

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
   (block-ids     : :t)       ;; s32vector [max-blocks] (populated from [prefix-blocks..num-blocks-1] or full)
   (prefix-seg    : :t)       ;; #f or emmu-pt-seg
   (prefix-blocks : :fixnum)
   (ssm-slot-id   : :fixnum)  ;; -1 when unallocated
   (qwen4-sess    : :t)       ;; opaque external qwen4 session pointer if any
   (qwen4-free-fn : :t)
   (c-handle      : :t)       ;; optional POD view cached by ffi-engine
   (c-free-fn     : :t)
   (released?     : :boolean))
  final: #t)

(def (%align-up (n : :fixnum) (a : :fixnum))
  (let ((rem (fxmodulo n a)))
    (if (fx= rem 0) n (fx+ n (fx- a rem)))))

(def (emmu-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum) (ops : :t := #f))
  (if (or (fx<= max-blocks 0) (fx<= bytes-per-block 0))
    #f
    (let* ((raw-bytes (* max-blocks bytes-per-block))
           (alloc-bytes (%align-up (max raw-bytes +page-align+) +page-align+))
           (gens (make-u64vector max-blocks 1)))
      (if (shm-mmap-ops? ops)
        (let* ((out (make-u64vector 2 0))
               (rc ((shm-mmap-ops-open-fn ops) "" alloc-bytes 2 out))
               (addr (u64vector-ref out 0)))
          (if (or (not (fx= rc 0)) (= addr 0))
            #f
            (make-emmu-slab-arena
             ops max-blocks bytes-per-block addr alloc-bytes #f
             (make-mutex 'emmu-slab-arena)
             (make-s32vector max-blocks 0) gens
             (make-s32vector max-blocks 0) (make-s32vector max-blocks 0)
             0 0 0 0 0 0 #f #f #f #f #f)))
        (make-emmu-slab-arena
         #f max-blocks bytes-per-block 0 raw-bytes (make-u8vector raw-bytes 0)
         (make-mutex 'emmu-slab-arena)
         (make-s32vector max-blocks 0) gens
         (make-s32vector max-blocks 0) (make-s32vector max-blocks 0)
         0 0 0 0 0 0 #f #f #f #f #f)))))

(def (emmu-arena-destroy! (a : emmu-slab-arena))
  (when (and (emmu-slab-arena? a) (not (emmu-slab-arena-closed? a)))
    (set! (emmu-slab-arena-closed? a) #t)
    (when (and (emmu-slab-arena-c-view a) (emmu-slab-arena-c-view-free-fn a))
      ((emmu-slab-arena-c-view-free-fn a) (emmu-slab-arena-c-view a))
      (set! (emmu-slab-arena-c-view a) #f))
    (let ((sp (emmu-slab-arena-ssm-pool a)))
      (when (emmu-slab-arena? sp)
        (emmu-arena-destroy! sp)
        (set! (emmu-slab-arena-ssm-pool a) #f)))
    (let ((ops (emmu-slab-arena-ops a))
          (addr (emmu-slab-arena-slab-addr a)))
      (when (and (shm-mmap-ops? ops) (> addr 0))
        ((shm-mmap-ops-close-fn ops) addr (emmu-slab-arena-slab-alloc-bytes a))
        (set! (emmu-slab-arena-slab-addr a) 0)))
    (set! (emmu-slab-arena-slab-u8 a) #f)))

(def (emmu-arena-live-blocks (a : emmu-slab-arena))
  (if (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a) (lambda () (emmu-slab-arena-live-blocks a)))
    0))

(def (emmu-arena-peak-live-blocks (a : emmu-slab-arena))
  (if (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a) (lambda () (emmu-slab-arena-peak-live a)))
    0))

(def (emmu-arena-cow-copy-blocks (a : emmu-slab-arena))
  (if (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a) (lambda () (emmu-slab-arena-cow-copy-blocks a)))
    0))

(def (emmu-arena-cow-copy-bytes (a : emmu-slab-arena))
  (if (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a) (lambda () (emmu-slab-arena-cow-copy-bytes a)))
    0))

(def (emmu-arena-reset-stats! (a : emmu-slab-arena))
  (when (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a)
      (lambda ()
        (set! (emmu-slab-arena-cow-copy-blocks a) 0)
        (set! (emmu-slab-arena-cow-copy-bytes a) 0)
        (set! (emmu-slab-arena-peak-live a) (emmu-slab-arena-live-blocks a))))))

(def (emmu-arena-prefix-seg-live (a : emmu-slab-arena))
  (if (emmu-slab-arena? a)
    (with-lock (emmu-slab-arena-mu a) (lambda () (emmu-slab-arena-live-prefix-segs a)))
    0))

(def (emmu-arena-high-water-live-index (a : emmu-slab-arena))
  (if (not (emmu-slab-arena? a))
    0
    (with-lock (emmu-slab-arena-mu a)
      (lambda ()
        (let ((rcs (emmu-slab-arena-refcounts a)))
          (let lp ((i (fx- (emmu-slab-arena-max-blocks a) 1)))
            (cond ((fx< i 0) 0)
                  ((fx> (s32vector-ref rcs i) 0) (fx+ i 1))
                  (else (lp (fx- i 1))))))))))

(def (emmu-arena-attach-ssm-pool! (a : emmu-slab-arena) (max-slots : :fixnum) (slot-bytes : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx<= max-slots 0) (fx<= slot-bytes 0))
    -1
    (let ((old (emmu-slab-arena-ssm-pool a)))
      (if (and (emmu-slab-arena? old) (fx> (emmu-arena-live-blocks old) 0))
        -1
        (begin
          (when (emmu-slab-arena? old) (emmu-arena-destroy! old))
          (let ((sp (emmu-arena-create max-slots slot-bytes (emmu-slab-arena-ops a))))
            (if (not sp)
              -1
              (begin
                (set! (emmu-slab-arena-ssm-pool a) sp)
                0))))))))

(def (emmu-arena-ssm-live-slots (a : emmu-slab-arena))
  (let ((sp (and (emmu-slab-arena? a) (emmu-slab-arena-ssm-pool a))))
    (if (emmu-slab-arena? sp) (emmu-arena-live-blocks sp) 0)))

(def (emmu-arena-ssm-capacity (a : emmu-slab-arena))
  (let ((sp (and (emmu-slab-arena? a) (emmu-slab-arena-ssm-pool a))))
    (if (emmu-slab-arena? sp) (emmu-slab-arena-max-blocks sp) 0)))

(def (emmu-arena-ssm-inplace-borrows)
  (atomic-fxbox-ref *ssm-inplace-borrows-b*))

;; --- Slab raw byte I/O ---
(def (emmu-slab-read-bytes! (a : emmu-slab-arena) (bid : :fixnum) (dst-u8 : :u8vector)
                            (dst-off : :fixnum := 0) (len : :fixnum := -1))
  (let* ((bpb (emmu-slab-arena-bytes-per-block a))
         (n (if (fx< len 0) bpb (fxmin len bpb))))
    (if (or (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
      -1
      (let ((ops (emmu-slab-arena-ops a)))
        (if (shm-mmap-ops? ops)
          ((shm-mmap-ops-copy-u8-fn ops)
           (+ (emmu-slab-arena-slab-addr a) (* bid bpb))
           dst-u8 dst-off n +dir-from-mmap+)
          (begin
            (subu8vector-move! (emmu-slab-arena-slab-u8 a) (* bid bpb) (+ (* bid bpb) n) dst-u8 dst-off)
            0))))))

(def (emmu-slab-write-bytes! (a : emmu-slab-arena) (bid : :fixnum) (src-u8 : :u8vector)
                             (src-off : :fixnum := 0) (len : :fixnum := -1))
  (let* ((bpb (emmu-slab-arena-bytes-per-block a))
         (n (if (fx< len 0) bpb (fxmin len bpb))))
    (if (or (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
      -1
      (let ((ops (emmu-slab-arena-ops a)))
        (if (shm-mmap-ops? ops)
          ((shm-mmap-ops-copy-u8-fn ops)
           (+ (emmu-slab-arena-slab-addr a) (* bid bpb))
           src-u8 src-off n +dir-to-mmap+)
          (begin
            (subu8vector-move! src-u8 src-off (+ src-off n) (emmu-slab-arena-slab-u8 a) (* bid bpb))
            0))))))

(def (emmu-slab-copy-block! (a : emmu-slab-arena) (dst-bid : :fixnum) (src-bid : :fixnum))
  (let ((bpb (emmu-slab-arena-bytes-per-block a)))
    (if (or (fx< dst-bid 0) (fx>= dst-bid (emmu-slab-arena-max-blocks a))
            (fx< src-bid 0) (fx>= src-bid (emmu-slab-arena-max-blocks a)))
      -1
      (let ((ops (emmu-slab-arena-ops a)))
        (if (shm-mmap-ops? ops)
          ((shm-mmap-ops-memcpy-fn ops)
           (+ (emmu-slab-arena-slab-addr a) (* dst-bid bpb))
           (+ (emmu-slab-arena-slab-addr a) (* src-bid bpb))
           bpb)
          (let ((buf (emmu-slab-arena-slab-u8 a)))
            (subu8vector-move! buf (* src-bid bpb) (+ (* src-bid bpb) bpb) buf (* dst-bid bpb))
            0))))))

;; --- Internal locked slab alloc/retain/release ---
(def (%slab-alloc-locked! (a : emmu-slab-arena))
  (let* ((maxb (emmu-slab-arena-max-blocks a))
         (rcs (emmu-slab-arena-refcounts a))
         (start (emmu-slab-arena-scan-cursor a)))
    (let lp ((k 0))
      (if (fx>= k maxb)
        -1
        (let ((idx (fxmodulo (fx+ start k) maxb)))
          (if (fx= (s32vector-ref rcs idx) 0)
            (begin
              (s32vector-set! rcs idx 1)
              (s32vector-set! (emmu-slab-arena-tiers a) idx 0)
              (s32vector-set! (emmu-slab-arena-state-kinds a) idx 0)
              (set! (emmu-slab-arena-scan-cursor a) (fxmodulo (fx+ idx 1) maxb))
              (let ((live (fx+ (emmu-slab-arena-live-blocks a) 1)))
                (set! (emmu-slab-arena-live-blocks a) live)
                (when (fx> live (emmu-slab-arena-peak-live a))
                  (set! (emmu-slab-arena-peak-live a) live)))
              idx)
            (lp (fx+ k 1))))))))

(def (%slab-retain-locked! (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (let* ((rcs (emmu-slab-arena-refcounts a))
           (rc (s32vector-ref rcs bid)))
      (if (fx<= rc 0)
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
            (let ((gens (emmu-slab-arena-gens a)))
              (u64vector-set! gens bid (+ (u64vector-ref gens bid) 1)))
            (set! (emmu-slab-arena-live-blocks a) (fx- (emmu-slab-arena-live-blocks a) 1)))
          nxt)))))

(def (emmu-slab-alloc! (a : emmu-slab-arena))
  (if (not (emmu-slab-arena? a)) -1
      (let ((bid (with-lock (emmu-slab-arena-mu a) (lambda () (%slab-alloc-locked! a)))))
        (when (fx>= bid 0)
          ;; Zero newly allocated slab bytes for deterministic parity
          (let ((bpb (emmu-slab-arena-bytes-per-block a)))
            (emmu-slab-write-bytes! a bid (make-u8vector bpb 0) 0 bpb)))
        bid)))

(def (emmu-slab-retain! (a : emmu-slab-arena) (bid : :fixnum))
  (if (not (emmu-slab-arena? a)) -1
      (with-lock (emmu-slab-arena-mu a) (lambda () (%slab-retain-locked! a bid)))))

(def (emmu-slab-retain-if-live-gen! (a : emmu-slab-arena) (bid : :fixnum) expected-gen)
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (with-lock (emmu-slab-arena-mu a)
      (lambda ()
        (let ((rc (s32vector-ref (emmu-slab-arena-refcounts a) bid))
              (gen (u64vector-ref (emmu-slab-arena-gens a) bid)))
          (if (and (fx> rc 0) (= gen expected-gen))
            (begin (s32vector-set! (emmu-slab-arena-refcounts a) bid (fx+ rc 1)) 1)
            0))))))

(def (emmu-slab-release! (a : emmu-slab-arena) (bid : :fixnum))
  (if (not (emmu-slab-arena? a)) -1
      (with-lock (emmu-slab-arena-mu a) (lambda () (%slab-release-locked! a bid)))))

(def (emmu-slab-refcount (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (s32vector-ref (emmu-slab-arena-refcounts a) bid)))))

(def (emmu-slab-gen (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    0
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (u64vector-ref (emmu-slab-arena-gens a) bid)))))

(def (emmu-slab-set-tier! (a : emmu-slab-arena) (bid : :fixnum) (tier : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (s32vector-set! (emmu-slab-arena-tiers a) bid tier) 0))))

(def (emmu-slab-get-tier (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (s32vector-ref (emmu-slab-arena-tiers a) bid)))))

(def (emmu-slab-set-state-kind! (a : emmu-slab-arena) (bid : :fixnum) (sk : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (s32vector-set! (emmu-slab-arena-state-kinds a) bid sk) 0))))

(def (emmu-slab-get-state-kind (a : emmu-slab-arena) (bid : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx< bid 0) (fx>= bid (emmu-slab-arena-max-blocks a)))
    -1
    (with-lock (emmu-slab-arena-mu a)
      (lambda () (s32vector-ref (emmu-slab-arena-state-kinds a) bid)))))

;; --- O(1) Persistent Prefix-Segment COW Sequences ---
(def (%pt-seg-release-locked! (seg : emmu-pt-seg))
  (let lp ((cur seg))
    (when (emmu-pt-seg? cur)
      (let ((nxt (fx- (emmu-pt-seg-refcount cur) 1)))
        (set! (emmu-pt-seg-refcount cur) nxt)
        (when (fx= nxt 0)
          (let ((a (emmu-pt-seg-arena cur))
                (bids (emmu-pt-seg-block-ids cur))
                (lo (emmu-pt-seg-parent-blocks cur))
                (hi (emmu-pt-seg-owned-blocks cur)))
            (let rel ((i lo))
              (when (fx< i hi)
                (%slab-release-locked! a (s32vector-ref bids i))
                (rel (fx+ i 1))))
            (set! (emmu-slab-arena-live-prefix-segs a)
                  (fx- (emmu-slab-arena-live-prefix-segs a) 1))
            (lp (emmu-pt-seg-parent-seg cur))))))))

(def (%seq-block-at-raw (seq : emmu-seq) (idx : :fixnum))
  (let ((pblks (emmu-seq-prefix-blocks seq)))
    (if (and (emmu-pt-seg? (emmu-seq-prefix-seg seq)) (fx< idx pblks))
      (s32vector-ref (emmu-pt-seg-block-ids (emmu-seq-prefix-seg seq)) idx)
      (s32vector-ref (emmu-seq-block-ids seq) idx))))

(def (emmu-seq-create (a : emmu-slab-arena) (max-blocks : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (fx<= max-blocks 0))
    #f
    (make-emmu-seq a max-blocks 0 (make-s32vector max-blocks -1) #f 0 -1 #f #f #f #f #f)))

;; O(1) logical COW fork via immutable persistent `pt-seg`.
(def (emmu-seq-fork (parent : emmu-seq))
  (if (or (not (emmu-seq? parent)) (emmu-seq-released? parent))
    #f
    (let* ((a (emmu-seq-arena parent))
           (nb (emmu-seq-num-blocks parent))
           (maxb (emmu-seq-max-blocks parent)))
      (with-lock (emmu-slab-arena-mu a)
        (lambda ()
          (let* ((pseg (emmu-seq-prefix-seg parent))
                 (pblks (emmu-seq-prefix-blocks parent))
                 (seg
                  (cond
                   ((fx= nb 0) #f)
                   ((and (emmu-pt-seg? pseg) (fx= pblks nb))
                    (set! (emmu-pt-seg-refcount pseg) (fx+ (emmu-pt-seg-refcount pseg) 1))
                    pseg)
                   (else
                    ;; Seal parent's current [0..nb-1] into an immutable pt-seg owned by both!
                    (let ((snap (make-s32vector nb -1)))
                      (let cp ((i 0))
                        (when (fx< i nb)
                          (s32vector-set! snap i (%seq-block-at-raw parent i))
                          (cp (fx+ i 1))))
                      (let ((ns (make-emmu-pt-seg a pseg pblks nb nb snap 2)))
                        (set! (emmu-slab-arena-live-prefix-segs a)
                              (fx+ (emmu-slab-arena-live-prefix-segs a) 1))
                        (set! (emmu-seq-prefix-seg parent) ns)
                        (set! (emmu-seq-prefix-blocks parent) nb)
                        ns)))))
                 (child-ssm
                  (let ((sid (emmu-seq-ssm-slot-id parent))
                        (sp (emmu-slab-arena-ssm-pool a)))
                    (if (and (fx>= sid 0) (emmu-slab-arena? sp))
                      (begin (emmu-slab-retain! sp sid) sid)
                      -1))))
            (make-emmu-seq a maxb nb (make-s32vector maxb -1) seg nb child-ssm #f #f #f #f #f)))))))

(def (emmu-seq-fork-prefix (parent : emmu-seq) (keep-blocks : :fixnum))
  (if (or (not (emmu-seq? parent)) (emmu-seq-released? parent))
    #f
    (let* ((a (emmu-seq-arena parent))
           (nb (fxmin (fxmax 0 keep-blocks) (emmu-seq-num-blocks parent)))
           (maxb (emmu-seq-max-blocks parent))
           (bids (make-s32vector maxb -1)))
      (with-lock (emmu-slab-arena-mu a)
        (lambda ()
          (let lp ((i 0))
            (when (fx< i nb)
              (let ((bid (%seq-block-at-raw parent i)))
                (%slab-retain-locked! a bid)
                (s32vector-set! bids i bid))
              (lp (fx+ i 1))))
          (let ((child-ssm
                 (let ((sid (emmu-seq-ssm-slot-id parent))
                       (sp (emmu-slab-arena-ssm-pool a)))
                   (if (and (fx>= sid 0) (emmu-slab-arena? sp))
                     (begin (emmu-slab-retain! sp sid) sid)
                     -1))))
            (make-emmu-seq a maxb nb bids #f 0 child-ssm #f #f #f #f #f)))))))

(def (emmu-seq-clone-eager (parent : emmu-seq))
  (if (or (not (emmu-seq? parent)) (emmu-seq-released? parent))
    #f
    (let* ((a (emmu-seq-arena parent))
           (nb (emmu-seq-num-blocks parent))
           (child (emmu-seq-create a (emmu-seq-max-blocks parent))))
      (let lp ((i 0))
        (if (fx>= i nb)
          child
          (let ((src-bid (emmu-seq-block-at parent i))
                (dst-bid (emmu-slab-alloc! a)))
            (if (fx< dst-bid 0)
              (begin (emmu-seq-release-all! child) #f)
              (begin
                (emmu-slab-copy-block! a dst-bid src-bid)
                (s32vector-set! (emmu-seq-block-ids child) i dst-bid)
                (set! (emmu-seq-num-blocks child) (fx+ i 1))
                (lp (fx+ i 1))))))))))

;; Materialize any shared `pt-seg` into flat `block-ids` with exact retain-before-release
;; refcount conservation so C/Metal views always see flat `s32vector` page tables.
(def (emmu-seq-detach-prefix! (seq : emmu-seq))
  (when (and (emmu-seq? seq) (emmu-pt-seg? (emmu-seq-prefix-seg seq)))
    (let ((a (emmu-seq-arena seq)))
      (with-lock (emmu-slab-arena-mu a)
        (lambda ()
          (let ((seg (emmu-seq-prefix-seg seq))
                (pblks (emmu-seq-prefix-blocks seq))
                (bids (emmu-seq-block-ids seq)))
            (when (emmu-pt-seg? seg)
              (let ((sbids (emmu-pt-seg-block-ids seg)))
                (let lp ((i 0))
                  (when (fx< i pblks)
                    (let ((bid (s32vector-ref sbids i)))
                      (%slab-retain-locked! a bid)
                      (s32vector-set! bids i bid))
                    (lp (fx+ i 1)))))
              (set! (emmu-seq-prefix-seg seq) #f)
              (set! (emmu-seq-prefix-blocks seq) 0)
              (%pt-seg-release-locked! seg))))))))

(def (emmu-seq-append-new-block! (seq : emmu-seq))
  (if (or (not (emmu-seq? seq)) (emmu-seq-released? seq)
          (fx>= (emmu-seq-num-blocks seq) (emmu-seq-max-blocks seq)))
    -1
    (let ((bid (emmu-slab-alloc! (emmu-seq-arena seq))))
      (if (fx< bid 0)
        -1
        (let ((idx (emmu-seq-num-blocks seq)))
          (s32vector-set! (emmu-seq-block-ids seq) idx bid)
          (set! (emmu-seq-num-blocks seq) (fx+ idx 1))
          bid)))))

(def (emmu-seq-ensure-writable-block! (seq : emmu-seq) (blk-idx : :fixnum))
  (if (or (not (emmu-seq? seq)) (emmu-seq-released? seq)
          (fx< blk-idx 0) (fx>= blk-idx (emmu-seq-max-blocks seq)))
    -1
    (let ((a (emmu-seq-arena seq)))
      ;; Append missing blocks up to blk-idx
      (let grow ()
        (when (fx<= (emmu-seq-num-blocks seq) blk-idx)
          (if (fx< (emmu-seq-append-new-block! seq) 0)
            (set! blk-idx -1)
            (grow))))
      (if (fx< blk-idx 0)
        -1
        (begin
          (when (and (emmu-pt-seg? (emmu-seq-prefix-seg seq))
                     (fx< blk-idx (emmu-seq-prefix-blocks seq)))
            (emmu-seq-detach-prefix! seq))
          (let* ((old-bid (s32vector-ref (emmu-seq-block-ids seq) blk-idx))
                 (rc (emmu-slab-refcount a old-bid)))
            (if (fx<= rc 1)
              old-bid
              ;; COW copy!
              (let ((new-bid (emmu-slab-alloc! a)))
                (if (fx< new-bid 0)
                  -1
                  (begin
                    (emmu-slab-copy-block! a new-bid old-bid)
                    (with-lock (emmu-slab-arena-mu a)
                      (lambda ()
                        (%slab-release-locked! a old-bid)
                        (set! (emmu-slab-arena-cow-copy-blocks a)
                              (fx+ (emmu-slab-arena-cow-copy-blocks a) 1))
                        (set! (emmu-slab-arena-cow-copy-bytes a)
                              (+ (emmu-slab-arena-cow-copy-bytes a)
                                 (emmu-slab-arena-bytes-per-block a)))))
                    (s32vector-set! (emmu-seq-block-ids seq) blk-idx new-bid)
                    new-bid))))))))))

(def (emmu-seq-ensure-writable-ssm-slot! (seq : emmu-seq))
  (if (or (not (emmu-seq? seq)) (emmu-seq-released? seq))
    -1
    (let ((sp (emmu-slab-arena-ssm-pool (emmu-seq-arena seq))))
      (if (not (emmu-slab-arena? sp))
        -1
        (let ((sid (emmu-seq-ssm-slot-id seq)))
          (cond
           ((fx< sid 0)
            (let ((ns (emmu-slab-alloc! sp)))
              (when (fx>= ns 0) (set! (emmu-seq-ssm-slot-id seq) ns))
              ns))
           ((fx<= (emmu-slab-refcount sp sid) 1) sid)
           (else
            (let ((ns (emmu-slab-alloc! sp)))
              (if (fx< ns 0)
                -1
                (begin
                  (emmu-slab-copy-block! sp ns sid)
                  (emmu-slab-release! sp sid)
                  (set! (emmu-seq-ssm-slot-id seq) ns)
                  ns))))))))))

(def (emmu-seq-block-count (seq : emmu-seq))
  (if (emmu-seq? seq) (emmu-seq-num-blocks seq) 0))

(def (emmu-seq-block-at (seq : emmu-seq) (idx : :fixnum))
  (if (or (not (emmu-seq? seq)) (fx< idx 0) (fx>= idx (emmu-seq-num-blocks seq)))
    -1
    (%seq-block-at-raw seq idx)))

(def (emmu-seq-shared-prefix-blocks (seq : emmu-seq))
  (if (and (emmu-seq? seq) (emmu-pt-seg? (emmu-seq-prefix-seg seq)))
    (emmu-seq-prefix-blocks seq)
    0))

(def (emmu-seq-prefix-seg-refcount (seq : emmu-seq))
  (if (and (emmu-seq? seq) (emmu-pt-seg? (emmu-seq-prefix-seg seq)))
    (emmu-pt-seg-refcount (emmu-seq-prefix-seg seq))
    0))

(def (emmu-seq-release-all! (seq : emmu-seq))
  (if (or (not (emmu-seq? seq)) (emmu-seq-released? seq))
    0
    (let ((a (emmu-seq-arena seq)))
      (set! (emmu-seq-released? seq) #t)
      (when (and (emmu-seq-c-handle seq) (emmu-seq-c-free-fn seq))
        ((emmu-seq-c-free-fn seq) (emmu-seq-c-handle seq))
        (set! (emmu-seq-c-handle seq) #f))
      (when (and (emmu-seq-qwen4-sess seq) (emmu-seq-qwen4-free-fn seq))
        ((emmu-seq-qwen4-free-fn seq) (emmu-seq-qwen4-sess seq))
        (set! (emmu-seq-qwen4-sess seq) #f))
      (let ((sid (emmu-seq-ssm-slot-id seq))
            (sp (emmu-slab-arena-ssm-pool a)))
        (when (and (fx>= sid 0) (emmu-slab-arena? sp))
          (emmu-slab-release! sp sid)
          (set! (emmu-seq-ssm-slot-id seq) -1)))
      (with-lock (emmu-slab-arena-mu a)
        (lambda ()
          (let ((pseg (emmu-seq-prefix-seg seq))
                (pblks (emmu-seq-prefix-blocks seq))
                (nb (emmu-seq-num-blocks seq))
                (bids (emmu-seq-block-ids seq)))
            (let lp ((i pblks))
              (when (fx< i nb)
                (%slab-release-locked! a (s32vector-ref bids i))
                (lp (fx+ i 1))))
            (when (emmu-pt-seg? pseg)
              (%pt-seg-release-locked! pseg))
            (set! (emmu-seq-prefix-seg seq) #f)
            (set! (emmu-seq-prefix-blocks seq) 0)
            (set! (emmu-seq-num-blocks seq) 0)
            nb))))))

;; Atomically swap dst-seq's state with committed (taking ownership; releases old dst blocks).
(def (emmu-seq-adopt! (dst : emmu-seq) (src : emmu-seq))
  (if (or (not (emmu-seq? dst)) (not (emmu-seq? src))
          (not (eq? (emmu-seq-arena dst) (emmu-seq-arena src))))
    0
    (let ((old-nb (emmu-seq-num-blocks dst))
          (old-bids (emmu-seq-block-ids dst))
          (old-seg (emmu-seq-prefix-seg dst))
          (old-pblks (emmu-seq-prefix-blocks dst))
          (old-ssm (emmu-seq-ssm-slot-id dst)))
      (set! (emmu-seq-num-blocks dst) (emmu-seq-num-blocks src))
      (set! (emmu-seq-block-ids dst) (emmu-seq-block-ids src))
      (set! (emmu-seq-max-blocks dst) (emmu-seq-max-blocks src))
      (set! (emmu-seq-prefix-seg dst) (emmu-seq-prefix-seg src))
      (set! (emmu-seq-prefix-blocks dst) (emmu-seq-prefix-blocks src))
      (set! (emmu-seq-ssm-slot-id dst) (emmu-seq-ssm-slot-id src))
      ;; Put old dst resources into src and release src cleanly!
      (set! (emmu-seq-num-blocks src) old-nb)
      (set! (emmu-seq-block-ids src) old-bids)
      (set! (emmu-seq-prefix-seg src) old-seg)
      (set! (emmu-seq-prefix-blocks src) old-pblks)
      (set! (emmu-seq-ssm-slot-id src) old-ssm)
      (emmu-seq-release-all! src)
      1)))

(def (emmu-seq-assemble-from-blocks (a : emmu-slab-arena) (max-blocks : :fixnum)
                                    (bids-s32 : :s32vector) (n-blocks : :fixnum))
  (if (or (fx<= max-blocks 0) (fx<= n-blocks 0))
    #f
    (let* ((lim (fxmin n-blocks (fxmin max-blocks (s32vector-length bids-s32))))
           (prefix-len
            (let lp ((i 0))
              (if (and (fx< i lim) (fx>= (s32vector-ref bids-s32 i) 0))
                (lp (fx+ i 1))
                i))))
      ;; Release any speculative trailing blocks past the first miss/corrupt gap (zero leak).
      (let rel ((j prefix-len))
        (when (fx< j (fxmin n-blocks (s32vector-length bids-s32)))
          (let ((bid (s32vector-ref bids-s32 j)))
            (when (fx>= bid 0) (emmu-slab-release! a bid)))
          (rel (fx+ j 1))))
      (if (fx= prefix-len 0)
        #f
        (let ((seq (emmu-seq-create a max-blocks)))
          (if (not seq)
            (begin
              (let cl ((i 0))
                (when (fx< i prefix-len)
                  (emmu-slab-release! a (s32vector-ref bids-s32 i))
                  (cl (fx+ i 1))))
              #f)
            (begin
              ;; Move ownership of already-allocated blocks directly (no extra retain).
              (let mv ((i 0))
                (when (fx< i prefix-len)
                  (s32vector-set! (emmu-seq-block-ids seq) i (s32vector-ref bids-s32 i))
                  (mv (fx+ i 1))))
              (set! (emmu-seq-num-blocks seq) prefix-len)
              seq)))))))

(def (emmu-seq-ssm-is-sole-owner (seq : emmu-seq))
  (and (emmu-seq? seq)
       (fx>= (emmu-seq-ssm-slot-id seq) 0)
       (let ((sp (emmu-slab-arena-ssm-pool (emmu-seq-arena seq))))
         (and (emmu-slab-arena? sp)
              (fx= (emmu-slab-refcount sp (emmu-seq-ssm-slot-id seq)) 1)))))

(def (emmu-seq-take-sole-ssm-slot! (dst : emmu-seq) (src : emmu-seq))
  (if (and (emmu-seq? dst) (emmu-seq? src) (emmu-seq-ssm-is-sole-owner src))
    (let ((sp (emmu-slab-arena-ssm-pool (emmu-seq-arena src)))
          (old-dst (emmu-seq-ssm-slot-id dst)))
      (when (and (fx>= old-dst 0) (emmu-slab-arena? sp))
        (emmu-slab-release! sp old-dst))
      (set! (emmu-seq-ssm-slot-id dst) (emmu-seq-ssm-slot-id src))
      (set! (emmu-seq-ssm-slot-id src) -1)
      (atomic-fxbox-fetch-add! *ssm-inplace-borrows-b* 1)
      1)
    0))

(def (emmu-seq-restore-ssm-slot! (dst : emmu-seq) (src : emmu-seq))
  (if (and (emmu-seq? dst) (emmu-seq? src) (fx>= (emmu-seq-ssm-slot-id src) 0))
    (let ((sp (emmu-slab-arena-ssm-pool (emmu-seq-arena src)))
          (old-dst (emmu-seq-ssm-slot-id dst)))
      (when (and (fx>= old-dst 0) (emmu-slab-arena? sp))
        (emmu-slab-release! sp old-dst))
      (set! (emmu-seq-ssm-slot-id dst) (emmu-seq-ssm-slot-id src))
      (set! (emmu-seq-ssm-slot-id src) -1)
      1)
    0))

(def (emmu-arena-bench-cow-ops (ops : :fixnum))
  (let* ((a (emmu-arena-create 64 256))
         (root (emmu-seq-create a 16)))
    (emmu-seq-append-new-block! root)
    (let lp ((i 0) (acc 0))
      (if (fx>= i ops)
        (begin (emmu-seq-release-all! root) (emmu-arena-destroy! a) acc)
        (let ((c (emmu-seq-fork root)))
          (let ((b (emmu-seq-block-at c 0)))
            (emmu-seq-release-all! c)
            (lp (fx+ i 1) (fx+ acc (if (fx>= b 0) 1 0)))))))))
