;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme COW KV/MLA/SSM Slab Arena & O(1) Persistent Prefix-Tree Sequences
;;; (Tier-1 SSOT `std/lease/emmu-slab-arena.ss`, ADR-0191).
;;;
;;; Zero direct FFI imports! Zero `Any`! Strictly < 800 lines.
;;; Re-exports all storage symbols from `emmu-slab-storage.ss` for 100% caller
;;; compatibility and implements lock-consistent persistent `emmu-pt-seg` COW
;;; sequences, exact-once atomic `emmu-seq-release-all!`, atomic `emmu-seq-adopt!`,
;;; lock-atomic COW `ensure-writable-block!` / `ensure-writable-ssm-slot!` with
;;; checked copy rollback, race-free decoupled SSM sole-owner borrow, and
;;; liveness-validated `emmu-seq-assemble-from-blocks`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/lease/emmu-slab-sharded-pool
        :tao3k/kontinuum/std/lease/emmu-slab-storage
        :tao3k/kontinuum/std/lease/shm-slab-engine)

(export (import: :tao3k/kontinuum/std/lease/emmu-slab-storage)
        emmu-arena-bench-cow-ops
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
;; Any COW/mutator op upgrades `0 -> 2` atomically; `emmu-seq-release-all!` fast-paths `0 -> 1` with 0 `a.mu`!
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

(def (%seq-detach-prefix-locked! (a : emmu-slab-arena) (seq : emmu-seq))
  (let ((seg (emmu-seq-prefix-seg seq))
        (pblks (emmu-seq-prefix-blocks seq))
        (bids (emmu-seq-block-ids seq)))
    (if (not (emmu-pt-seg? seg))
      #t
      (let ((sbids (emmu-pt-seg-block-ids seg)))
        (let lp ((i 0))
          (if (fx>= i pblks)
            (begin
              (set! (emmu-seq-prefix-seg seq) #f)
              (set! (emmu-seq-prefix-blocks seq) 0)
              (%pt-seg-release-locked! seg)
              #t)
            (let ((bid (s32vector-ref sbids i)))
              (if (fx< (%slab-retain-locked! a bid) 0)
                (begin
                  (let rb ((k 0))
                    (when (fx< k i)
                      (%slab-release-locked! a (s32vector-ref sbids k))
                      (rb (fx+ k 1))))
                  #f)
                (begin
                  (s32vector-set! bids i bid)
                  (lp (fx+ i 1)))))))))))

(def (emmu-seq-create (a : :t) (max-blocks : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a)) (fx<= max-blocks 0))
    #f
    (make-emmu-seq a max-blocks 0 (make-s32vector max-blocks -1) #f 0 -1
                   #f #f #f #f (make-atomic-fxbox 0))))

;; Lock-consistent O(1) logical COW fork via immutable persistent `pt-seg`.
;; Strict lock hierarchy: parent `a.mu` -> child `ssm-pool.mu`.
(def (emmu-seq-fork (parent : :t))
  (if (or (not (emmu-seq? parent)) (%seq-released? parent)) #f
    (let ((_ (emmu-seq-ensure-host-kv-synced! parent)) (a (emmu-seq-arena parent)))
      (if (not (%arena-open? a)) #f
        (with-arena-write-lock a
          (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! parent)))
            #f
            (let* ((nb (emmu-seq-num-blocks parent))
                   (maxb (emmu-seq-max-blocks parent))
                   (sid (emmu-seq-ssm-slot-id parent))
                   (sp (emmu-slab-arena-ssm-pool a))
                   (ssm-ok?
                    (if (and (fx>= sid 0) (emmu-slab-arena? sp))
                      (fx>= (emmu-slab-retain! sp sid) 0)
                      #t)))
              (if (not ssm-ok?)
                #f
                (let* ((pseg (emmu-seq-prefix-seg parent))
                       (pblks (emmu-seq-prefix-blocks parent))
                       (seg
                        (cond
                         ((fx= nb 0) #f)
                         ((and (emmu-pt-seg? pseg) (fx= pblks nb))
                          (set! (emmu-pt-seg-refcount pseg)
                                (fx+ (emmu-pt-seg-refcount pseg) 1))
                          pseg)
                         (else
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
                       (child-ssm (if (and (fx>= sid 0) (emmu-slab-arena? sp)) sid -1)))
                  (make-emmu-seq a maxb nb (make-s32vector maxb -1) seg nb child-ssm
                                 #f #f #f #f (make-atomic-fxbox 2)))))))))))

;; Lock-consistent prefix fork with SSM retain check & block rollback.
(def (emmu-seq-fork-prefix (parent : :t) (keep-blocks : :fixnum))
  (if (or (not (emmu-seq? parent)) (%seq-released? parent)) #f
    (let ((_ (emmu-seq-ensure-host-kv-synced! parent)) (a (emmu-seq-arena parent)))
      (if (not (%arena-open? a)) #f
        (with-arena-write-lock a
          (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! parent)))
            #f
            (let* ((nb (fxmin (fxmax 0 keep-blocks) (emmu-seq-num-blocks parent)))
                   (maxb (emmu-seq-max-blocks parent))
                   (sid (emmu-seq-ssm-slot-id parent))
                   (sp (emmu-slab-arena-ssm-pool a))
                   (has-ssm? (and (fx>= sid 0) (emmu-slab-arena? sp)))
                   (ssm-ok? (if has-ssm? (fx>= (emmu-slab-retain! sp sid) 0) #t)))
              (if (not ssm-ok?)
                #f
                (let ((bids (make-s32vector maxb -1)))
                  (let lp ((i 0))
                    (if (fx>= i nb)
                      (make-emmu-seq a maxb nb bids #f 0 (if has-ssm? sid -1)
                                     #f #f #f #f (make-atomic-fxbox (if has-ssm? 2 0)))
                      (let ((bid (%seq-block-at-raw parent i)))
                        (if (fx< (%slab-retain-locked! a bid) 0)
                          (begin
                            (let rb ((k 0))
                              (when (fx< k i)
                                (%slab-release-locked! a (s32vector-ref bids k))
                                (rb (fx+ k 1))))
                            (when has-ssm? (emmu-slab-release! sp sid))
                            #f)
                          (begin
                            (s32vector-set! bids i bid)
                            (lp (fx+ i 1))))))))))))))))

;; Checked eager clone with full rollback on alloc or copy failure.
(def (emmu-seq-clone-eager (parent : :t))
  (if (or (not (emmu-seq? parent)) (%seq-released? parent)) #f
    (let ((_ (emmu-seq-ensure-host-kv-synced! parent)) (a (emmu-seq-arena parent)))
      (if (not (%arena-open? a)) #f
        (with-arena-write-lock a
          (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! parent)))
            #f
            (let* ((nb (emmu-seq-num-blocks parent))
                   (maxb (emmu-seq-max-blocks parent))
                   (bids (make-s32vector maxb -1)))
              (let lp ((i 0))
                (if (fx>= i nb)
                  (make-emmu-seq a maxb nb bids #f 0 -1
                                 #f #f #f #f (make-atomic-fxbox 0))
                  (let* ((src-bid (%seq-block-at-raw parent i))
                         (dst-bid (%slab-alloc-locked! a)))
                    (if (or (fx< src-bid 0) (fx< dst-bid 0))
                      (begin
                        (when (fx>= dst-bid 0) (%slab-release-locked! a dst-bid))
                        (let rb ((k 0))
                          (when (fx< k i)
                            (%slab-release-locked! a (s32vector-ref bids k))
                            (rb (fx+ k 1))))
                        #f)
                      (if (not (fx= (%slab-copy-block-locked! a dst-bid src-bid) 0))
                        (begin
                          (%slab-release-locked! a dst-bid)
                          (let rb ((k 0))
                            (when (fx< k i)
                              (%slab-release-locked! a (s32vector-ref bids k))
                              (rb (fx+ k 1))))
                          #f)
                        (begin
                          (s32vector-set! bids i dst-bid)
                          (lp (fx+ i 1)))))))))))))))

;; Materialize any shared `pt-seg` into flat `block-ids` with exact retain-before-release
;; refcount conservation so C/Metal views always see flat `s32vector` page tables.
(def (emmu-seq-detach-prefix! (seq : :t))
  (when (and (emmu-seq? seq) (not (%seq-released? seq)))
    (let ((a (emmu-seq-arena seq)))
      (with-arena-write-lock a
        (when (and (%arena-open? a) (%seq-upgrade-shared! seq)
                   (emmu-pt-seg? (emmu-seq-prefix-seg seq)))
          (%seq-detach-prefix-locked! a seq))))))

(def (emmu-seq-append-new-block! (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    -1
    (let ((a (emmu-seq-arena seq)))
      (if (not (%arena-open? a))
        -1
        (:- (with-arena-write-lock a
              (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! seq))
                      (fx>= (emmu-seq-num-blocks seq) (emmu-seq-max-blocks seq)))
                -1
                (let ((bid (%slab-alloc-zeroed-locked! a)))
                  (if (fx< bid 0)
                    -1
                    (let ((idx (emmu-seq-num-blocks seq)))
                      (s32vector-set! (emmu-seq-block-ids seq) idx bid)
                      (set! (emmu-seq-num-blocks seq) (fx+ idx 1))
                      bid)))))
            :fixnum)))))

;; Lock-atomic grow (with OOM rollback) + prefix detach + COW with copy-failure rollback.
(def (emmu-seq-ensure-writable-block! (seq : :t) (blk-idx : :fixnum))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq)
          (fx< blk-idx 0) (fx>= blk-idx (emmu-seq-max-blocks seq)))
    -1
    (let ((a (emmu-seq-arena seq)))
      (if (not (%arena-open? a))
        -1
        (:- (with-arena-write-lock a
              (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! seq))
                      (fx< blk-idx 0) (fx>= blk-idx (emmu-seq-max-blocks seq)))
                -1
                (let* ((orig-nb (emmu-seq-num-blocks seq))
                       (bids (emmu-seq-block-ids seq))
                       (grew-ok?
                        (let grow ()
                          (let ((cur-nb (emmu-seq-num-blocks seq)))
                            (if (fx> cur-nb blk-idx)
                              #t
                              (let ((bid (%slab-alloc-zeroed-locked! a)))
                                (if (fx< bid 0)
                                  (begin
                                    (let rb ((k orig-nb))
                                      (when (fx< k cur-nb)
                                        (%slab-release-locked! a (s32vector-ref bids k))
                                        (s32vector-set! bids k -1)
                                        (rb (fx+ k 1))))
                                    (set! (emmu-seq-num-blocks seq) orig-nb)
                                    #f)
                                  (begin
                                    (s32vector-set! bids cur-nb bid)
                                    (set! (emmu-seq-num-blocks seq) (fx+ cur-nb 1))
                                    (grow)))))))))
                  (if (not grew-ok?)
                    -1
                    (let ((detach-ok?
                           (if (and (emmu-pt-seg? (emmu-seq-prefix-seg seq))
                                    (fx< blk-idx (emmu-seq-prefix-blocks seq)))
                             (%seq-detach-prefix-locked! a seq)
                             #t)))
                      (if (not detach-ok?)
                        -1
                        (let* ((old-bid (s32vector-ref bids blk-idx))
                               (rc (emmu-slab-refcount a old-bid)))
                          (cond
                           ((fx<= rc 0) -1)
                           ((fx= rc 1) old-bid)
                           (else
                            (let ((new-bid (%slab-alloc-locked! a)))
                              (if (fx< new-bid 0)
                                -1
                                (if (not (fx= (%slab-copy-block-locked! a new-bid old-bid) 0))
                                  (begin
                                    (%slab-release-locked! a new-bid)
                                    -1)
                                  (begin
                                    (%slab-release-locked! a old-bid)
                                    (set! (emmu-slab-arena-cow-copy-blocks a)
                                          (fx+ (emmu-slab-arena-cow-copy-blocks a) 1))
                                    (set! (emmu-slab-arena-cow-copy-bytes a)
                                          (+ (emmu-slab-arena-cow-copy-bytes a)
                                             (emmu-slab-arena-bytes-per-block a)))
                                    (s32vector-set! bids blk-idx new-bid)
                                    new-bid)))))))))))))
            :fixnum)))))

;; Lock-atomic SSM COW ensure-writable under strict `a.mu -> sp.mu` order with copy rollback.
(def (emmu-seq-ensure-writable-ssm-slot! (seq : :t))
  (if (or (not (emmu-seq? seq)) (%seq-released? seq))
    -1
    (let ((a (emmu-seq-arena seq)))
      (if (not (%arena-open? a))
        -1
        (:- (with-arena-lock (emmu-slab-arena-mu a)
              (if (or (not (%arena-open? a)) (not (%seq-upgrade-shared! seq)))
                -1
                (let ((sp (emmu-slab-arena-ssm-pool a)))
                  (if (or (not (emmu-slab-arena? sp)) (not (%arena-open? sp)))
                    -1
                    (with-arena-lock (emmu-slab-arena-mu sp)
                      (if (not (%arena-open? sp))
                        -1
                        (let ((sid (emmu-seq-ssm-slot-id seq)))
                          (cond
                           ((fx< sid 0)
                            (let ((ns (%slab-alloc-zeroed-locked! sp)))
                              (when (fx>= ns 0) (set! (emmu-seq-ssm-slot-id seq) ns))
                              ns))
                           ((or (fx>= sid (emmu-slab-arena-max-blocks sp))
                                (fx<= (s32vector-ref (emmu-slab-arena-refcounts sp) sid) 0))
                            -1)
                           ((fx= (s32vector-ref (emmu-slab-arena-refcounts sp) sid) 1)
                            sid)
                           (else
                            (let ((ns (%slab-alloc-locked! sp)))
                              (if (fx< ns 0)
                                -1
                                (if (not (fx= (%slab-copy-block-locked! sp ns sid) 0))
                                  (begin
                                    (%slab-release-locked! sp ns)
                                    -1)
                                  (begin
                                    (%slab-release-locked! sp sid)
                                    (set! (emmu-seq-ssm-slot-id seq) ns)
                                    ns)))))))))))))
            :fixnum)))))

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

;; Exact-once atomic release: lock-free 3-state `0 -> 1` fast path for private Decode/Relay
;; `emmu-seq`s (ZERO `a.mu`, ZERO `Completion`), full `with-arena-write-lock` for shared/COW seqs (`2 -> 1`).
(def (emmu-seq-release-all! (seq : :t))
  (if (not (emmu-seq? seq))
    0
    (let* ((s  (:- seq emmu-seq))
           (a  (emmu-seq-arena s))
           (rb (:- (emmu-seq-released-b s) AtomicFxBox))
           (st (atomic-fxbox-compare-and-swap! rb 0 1 (memory-order acquire-release))))
      (cond
        ((##fx= st 0)
         ;; Private-live `0 -> 1` won: guaranteed no `pseg`, no `ssm-slot`, no COW handles!
         (let ((nb   (emmu-seq-num-blocks s))
               (bids (:- (emmu-seq-block-ids s) :s32vector))
               (c-h  (emmu-seq-c-handle s)) (c-fn (emmu-seq-c-free-fn s))
               (q4-s (emmu-seq-ext-sess s)) (q4-fn (emmu-seq-ext-free-fn s)))
           (set! (emmu-seq-num-blocks s) 0)
           (set! (emmu-seq-c-handle s) #f)
           (set! (emmu-seq-ext-sess s) #f)
           (when (##fx> nb 0) (emmu-slab-release-batch! a bids nb 0))
           (when (and c-h c-fn) (c-fn c-h))
           (when (and q4-s q4-fn) (q4-fn q4-s))
           nb))
        ((##fx= st 1) 0)
        (else
         (let ((nb 0) (c-h #f) (c-fn #f) (q4-s #f) (q4-fn #f) (sid -1) (sp #f) (claimed? #f))
           (with-arena-write-lock a
             (when (##fx= (atomic-fxbox-compare-and-swap! rb 2 1 (memory-order acquire-release)) 2)
               (set! claimed? #t)
               (set! c-h (emmu-seq-c-handle s)) (set! c-fn (emmu-seq-c-free-fn s))
               (set! (emmu-seq-c-handle s) #f)
               (set! q4-s (emmu-seq-ext-sess s)) (set! q4-fn (emmu-seq-ext-free-fn s))
               (set! (emmu-seq-ext-sess s) #f)
               (set! sid (emmu-seq-ssm-slot-id s)) (set! sp (emmu-slab-arena-ssm-pool a))
               (set! (emmu-seq-ssm-slot-id s) -1)
               (let ((pseg (emmu-seq-prefix-seg s)) (pblks (emmu-seq-prefix-blocks s))
                     (cur-nb (emmu-seq-num-blocks s)) (bids (emmu-seq-block-ids s)))
                 (set! nb cur-nb)
                 (let lp ((i pblks))
                   (when (fx< i cur-nb) (%slab-release-locked! a (s32vector-ref bids i)) (lp (fx+ i 1))))
                 (when (emmu-pt-seg? pseg) (%pt-seg-release-locked! pseg))
                 (set! (emmu-seq-prefix-seg s) #f) (set! (emmu-seq-prefix-blocks s) 0)
                 (set! (emmu-seq-num-blocks s) 0))))
           (when claimed?
             (when (and c-h c-fn) (c-fn c-h))
             (when (and q4-s q4-fn) (q4-fn q4-s))
             (when (and (fx>= sid 0) (emmu-slab-arena? sp)) (emmu-slab-release! sp sid)))
           nb))))))

;; Atomic adopt — rejects self-adopt and released dst/src; releases old dst refs atomically.
(def (emmu-seq-adopt! (dst : :t) (src : :t))
  (if (or (not (emmu-seq? dst)) (not (emmu-seq? src))
          (eq? dst src)
          (not (eq? (emmu-seq-arena dst) (emmu-seq-arena src))))
    0
    (let ((a (emmu-seq-arena dst))
          (ok? #f)
          (old-ssm -1) (sp #f)
          (src-c #f) (src-cfn #f)
          (src-q4 #f) (src-q4fn #f))
      (with-arena-write-lock a
        (when (and (%arena-open? a)
                   (%seq-upgrade-shared! dst)
                   (%seq-claim-release! src))
          (let ((old-nb (emmu-seq-num-blocks dst))
                (old-bids (emmu-seq-block-ids dst))
                (old-seg (emmu-seq-prefix-seg dst))
                (old-pblks (emmu-seq-prefix-blocks dst)))
            (set! old-ssm (emmu-seq-ssm-slot-id dst))
            (set! sp (emmu-slab-arena-ssm-pool a))
            (set! src-c (emmu-seq-c-handle src))
            (set! src-cfn (emmu-seq-c-free-fn src))
            (set! src-q4 (emmu-seq-ext-sess src))
            (set! src-q4fn (emmu-seq-ext-free-fn src))
            (set! (emmu-seq-num-blocks dst) (emmu-seq-num-blocks src))
            (set! (emmu-seq-block-ids dst) (emmu-seq-block-ids src))
            (set! (emmu-seq-max-blocks dst) (emmu-seq-max-blocks src))
            (set! (emmu-seq-prefix-seg dst) (emmu-seq-prefix-seg src))
            (set! (emmu-seq-prefix-blocks dst) (emmu-seq-prefix-blocks src))
            (set! (emmu-seq-ssm-slot-id dst) (emmu-seq-ssm-slot-id src))
            (set! (emmu-seq-num-blocks src) 0)
            (set! (emmu-seq-prefix-seg src) #f)
            (set! (emmu-seq-prefix-blocks src) 0)
            (set! (emmu-seq-ssm-slot-id src) -1)
            (set! (emmu-seq-c-handle src) #f)
            (set! (emmu-seq-ext-sess src) #f)
            (let lp ((i old-pblks))
              (when (fx< i old-nb)
                (%slab-release-locked! a (s32vector-ref old-bids i))
                (lp (fx+ i 1))))
            (when (emmu-pt-seg? old-seg)
              (%pt-seg-release-locked! old-seg))
            (set! ok? #t))))
      (if ok?
        (begin
          (when (and src-c src-cfn) (src-cfn src-c))
          (when (and src-q4 src-q4fn) (src-q4fn src-q4))
          (when (and (fx>= old-ssm 0) (emmu-slab-arena? sp))
            (emmu-slab-release! sp old-ssm))
          1)
        0))))

;; Partition-fenced liveness-, bounds-, and refcount-capacity-validated assembly with
;; zero-leak tail release (`0` global `a.mu` locks, `0` `Completion` allocations).
(def (emmu-seq-assemble-from-blocks (a : :t) (max-blocks : :fixnum)
                                    (bids-s32 : :s32vector) (n-blocks : :fixnum))
  (if (or (not (emmu-slab-arena? a)) (not (%arena-open? a))
          (not (s32vector? bids-s32)) (fx<= max-blocks 0) (fx<= n-blocks 0))
    #f
    (let* ((ar    (:- a emmu-slab-arena))
           (total (fxmin n-blocks (s32vector-length bids-s32)))
           (lim   (fxmin max-blocks total))
           (prefix-len
            (slab-pool-validate-and-trim-assemble!
              (%arena-sharded-pool ar) (:- (emmu-slab-arena-closed-b ar) AtomicFxBox)
              (:- (emmu-slab-arena-refcounts ar) :s32vector)
              (:- (emmu-slab-arena-gens ar) :u64vector) bids-s32 total lim)))
      (if (fx= prefix-len 0)
        #f
        (let ((out-bids (make-s32vector max-blocks -1)))
          (let mv ((i 0))
            (when (##fx< i prefix-len)
              (s32vector-set! out-bids i (s32vector-ref bids-s32 i))
              (mv (##fx+ i 1))))
          (make-emmu-seq ar max-blocks prefix-len out-bids #f 0 -1
                         #f #f #f #f (make-atomic-fxbox 0)))))))

;; Torn-read-safe optimistic block-ID resolver for Seqlock fast path (never throws OOB).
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

;; Lock-free Seqlock Prefill-side `emmu-seq` batch extraction (`0` locks, `0` atomic writes on
;; uncontended reads; exact linearizable fallback to `a.mu` iff a concurrent writer overlaps).
;; Returns `count` on success (`>= 0`), or `-1` on any invalid/closed/released/bounds fault.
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
            (fast-rc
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
       (if (##fx= fast-rc -2)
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
         fast-rc)))))

;; Zero-copy lock-free Seqlock Prefill-side `emmu-seq` borrow read (`0` scratch copy, `0` locks,
;; `0` atomic writes on `arena`). Invokes `(read-fn backing-u8 base-off bpb bids count verify-fn)`
;; where `verify-fn` returns `#t` iff neither `global-ws` nor owning partition `ws` changed
;; since snapshot (Fail-Closed pre-post Seqlock fence!). Returns `read-fn`'s value, `-2` on
;; concurrent-write retry / unsupported backing, or `-1` on invalid/closed/bounds fault.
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
