;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free CAS COW Tiered KV Block Pool (`REQ-DELC-69`).
;;; Strictly ZERO mutexes, ZERO O(N) lock-held table scans, ID-guarded hash index
;;; (ABA immune), and HBM-capacity spillover admission (`'hbm` -> `'dram`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o object?))

(export TierBlockPoolPolicy.
        (struct-out tier-kv-block)
        (struct-out tier-pool-snapshot)
        create-tier-pool-box
        tier-pool-snapshot-ref
        tier-pool-hbm-used
        tier-pool-block-tier
        tier-pool-set-tier!
        tier-pool-alloc-or-reuse!
        tier-pool-retain-blocks!
        tier-pool-release-blocks!
        tier-pool-stats
        TierBlockPoolExports
        EnableTierBlockPool)

(declare (block) (standard-bindings) (extended-bindings))

(.def (TierBlockPoolPolicy. self)
  feature-name:          'tier-block-pool
  zero-mutex?:           #t
  constant-time-stats?:  #t
  id-guarded-hash-idx?:  #t
  enforce-hbm-capacity?: #t)

;; Immutable COW block descriptor (never mutated in place).
(defstruct tier-kv-block
  ((id           : :fixnum)
   (content-hash : :string)
   (refcount     : :fixnum)
   (tier         : :symbol)
   (bytes        : :fixnum))
  transparent: #t
  final: #t)

;; Immutable COW pool snapshot swapped atomically via CAS.
(defstruct tier-pool-snapshot
  ((next-id         : :fixnum)
   (blocks          : :list)     ;; alist `((id . tier-kv-block) ...)`
   (hash-index      : :list)     ;; alist `((content-hash . id) ...)`
   (hbm-capacity    : :fixnum)
   (live-blocks     : :fixnum)
   (hbm-blocks      : :fixnum)
   (dram-blocks     : :fixnum)
   (rdma-blocks     : :fixnum)
   (alloc-count     : :fixnum)
   (dedup-hits      : :fixnum)
   (cow-forks       : :fixnum)
   (reclaimed-count : :fixnum)
   (offload-count   : :fixnum)
   (prefetch-count  : :fixnum))
  transparent: #t
  final: #t)

(def (create-tier-pool-box (hbm-capacity : :fixnum := 64))
  (let ((cap (fxmax 0 hbm-capacity)))
    (make-atomic-box
      (make-tier-pool-snapshot 1 '() '() cap 0 0 0 0 0 0 0 0 0 0))))

(def (tier-pool-snapshot-ref state-box) => tier-pool-snapshot
  (:- (atomic-box-ref state-box (memory-order acquire)) tier-pool-snapshot))

(def (%valid-tier? (tier : :symbol)) => :boolean
  (or (eq? tier 'hbm) (eq? tier 'dram) (eq? tier 'rdma)))

(def (%blocks-get (blks : :list) (id : :fixnum))
  (let lp ((xs blks))
    (cond
      ((null? xs) #f)
      ((fx= (:- (caar xs) :fixnum) id) (cdar xs))
      (else (lp (cdr xs))))))

(def (%blocks-set (blks : :list) (id : :fixnum) (blk : tier-kv-block)) => :list
  (let lp ((xs blks) (acc '()) (found? #f))
    (if (null? xs)
      (let ((res (reverse acc)))
        (if found? res (cons (cons id blk) res)))
      (let ((p (car xs)))
        (if (fx= (:- (car p) :fixnum) id)
          (lp (cdr xs) (cons (cons id blk) acc) #t)
          (lp (cdr xs) (cons p acc) found?))))))

(def (%blocks-remove (blks : :list) (id : :fixnum)) => :list
  (let lp ((xs blks) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((p (car xs)))
        (if (fx= (:- (car p) :fixnum) id)
          (lp (cdr xs) acc)
          (lp (cdr xs) (cons p acc)))))))

(def (%hash-get (hidx : :list) (h : :string))
  (let lp ((xs hidx))
    (cond
      ((null? xs) #f)
      ((string=? (:- (caar xs) :string) h) (cdar xs))
      (else (lp (cdr xs))))))

(def (%hash-set (hidx : :list) (h : :string) (id : :fixnum)) => :list
  (let lp ((xs hidx) (acc '()) (found? #f))
    (if (null? xs)
      (let ((res (reverse acc)))
        (if found? res (cons (cons h id) res)))
      (let ((p (car xs)))
        (if (string=? (:- (car p) :string) h)
          (lp (cdr xs) (cons (cons h id) acc) #t)
          (lp (cdr xs) (cons p acc) found?))))))

;; ID-guarded hash removal: NEVER deletes a reallocated block with a different ID (ABA immune).
(def (%hash-remove-guarded (hidx : :list) (h : :string) (expected-id : :fixnum)) => :list
  (let lp ((xs hidx) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((p (car xs)))
        (if (and (string=? (:- (car p) :string) h)
                 (fx= (:- (cdr p) :fixnum) expected-id))
          (lp (cdr xs) acc)
          (lp (cdr xs) (cons p acc)))))))

;; O(1) wait-free read (ZERO mutexes, ZERO table scans!).
(def (tier-pool-hbm-used state-box) => :fixnum
  (:- (tier-pool-snapshot-hbm-blocks (tier-pool-snapshot-ref state-box)) :fixnum))

(def (tier-pool-block-tier state-box (block-id : :fixnum)) => (Maybe :symbol)
  (let* ((snap (tier-pool-snapshot-ref state-box))
         (blk (%blocks-get (tier-pool-snapshot-blocks snap) block-id)))
    (if blk (:- (tier-kv-block-tier (:- blk tier-kv-block)) :symbol) #f)))

;; CAS tier migration with HBM capacity guard & O(1) counter conservation.
(def (tier-pool-set-tier! state-box (block-id : :fixnum) (new-tier : :symbol)) => :void
  (when (%valid-tier? new-tier)
    (let lp ()
      (let* ((old (tier-pool-snapshot-ref state-box))
             (raw (%blocks-get (tier-pool-snapshot-blocks old) block-id)))
        (when raw
          (let* ((b (:- raw tier-kv-block))
                 (ot (tier-kv-block-tier b)))
            (when (and (fx> (tier-kv-block-refcount b) 0)
                       (not (eq? ot new-tier))
                       (or (not (eq? new-tier 'hbm))
                           (fx< (tier-pool-snapshot-hbm-blocks old)
                                (tier-pool-snapshot-hbm-capacity old))))
              (let* ((nb (make-tier-kv-block
                           (tier-kv-block-id b)
                           (tier-kv-block-content-hash b)
                           (tier-kv-block-refcount b)
                           new-tier
                           (tier-kv-block-bytes b)))
                     (dh (fx- (if (eq? new-tier 'hbm) 1 0) (if (eq? ot 'hbm) 1 0)))
                     (dd (fx- (if (eq? new-tier 'dram) 1 0) (if (eq? ot 'dram) 1 0)))
                     (dr (fx- (if (eq? new-tier 'rdma) 1 0) (if (eq? ot 'rdma) 1 0)))
                     (off? (and (eq? ot 'hbm) (not (eq? new-tier 'hbm))))
                     (pre? (and (not (eq? ot 'hbm)) (eq? new-tier 'hbm)))
                     (nxt (make-tier-pool-snapshot
                            (tier-pool-snapshot-next-id old)
                            (%blocks-set (tier-pool-snapshot-blocks old) block-id nb)
                            (tier-pool-snapshot-hash-index old)
                            (tier-pool-snapshot-hbm-capacity old)
                            (tier-pool-snapshot-live-blocks old)
                            (fx+ (tier-pool-snapshot-hbm-blocks old) dh)
                            (fx+ (tier-pool-snapshot-dram-blocks old) dd)
                            (fx+ (tier-pool-snapshot-rdma-blocks old) dr)
                            (tier-pool-snapshot-alloc-count old)
                            (tier-pool-snapshot-dedup-hits old)
                            (tier-pool-snapshot-cow-forks old)
                            (tier-pool-snapshot-reclaimed-count old)
                            (fx+ (tier-pool-snapshot-offload-count old) (if off? 1 0))
                            (fx+ (tier-pool-snapshot-prefetch-count old) (if pre? 1 0)))))
                (unless (eq? (atomic-box-compare-and-swap! state-box old nxt (memory-order acquire-release)) old)
                  (lp)))))))))
  (void))

;; CAS alloc-or-reuse with HBM capacity spillover (`'hbm` if `< cap`, else `'dram`).
(def (tier-pool-alloc-or-reuse! state-box
                                (content-hash : :string)
                                (bytes : :fixnum := 4096)) => :fixnum
  (let lp ()
    (let* ((old (tier-pool-snapshot-ref state-box))
           (existing-id (%hash-get (tier-pool-snapshot-hash-index old) content-hash))
           (existing-blk (and existing-id
                              (%blocks-get (tier-pool-snapshot-blocks old)
                                           (:- existing-id :fixnum)))))
      (if (and existing-blk
               (fx> (tier-kv-block-refcount (:- existing-blk tier-kv-block)) 0))
        (let* ((eb (:- existing-blk tier-kv-block))
               (eid (tier-kv-block-id eb))
               (nb (make-tier-kv-block
                     eid
                     (tier-kv-block-content-hash eb)
                     (fx+ (tier-kv-block-refcount eb) 1)
                     (tier-kv-block-tier eb)
                     (tier-kv-block-bytes eb)))
               (nxt (make-tier-pool-snapshot
                      (tier-pool-snapshot-next-id old)
                      (%blocks-set (tier-pool-snapshot-blocks old) eid nb)
                      (tier-pool-snapshot-hash-index old)
                      (tier-pool-snapshot-hbm-capacity old)
                      (tier-pool-snapshot-live-blocks old)
                      (tier-pool-snapshot-hbm-blocks old)
                      (tier-pool-snapshot-dram-blocks old)
                      (tier-pool-snapshot-rdma-blocks old)
                      (tier-pool-snapshot-alloc-count old)
                      (fx+ (tier-pool-snapshot-dedup-hits old) 1)
                      (tier-pool-snapshot-cow-forks old)
                      (tier-pool-snapshot-reclaimed-count old)
                      (tier-pool-snapshot-offload-count old)
                      (tier-pool-snapshot-prefetch-count old))))
          (if (eq? (atomic-box-compare-and-swap! state-box old nxt (memory-order acquire-release)) old)
            (:- eid :fixnum)
            (lp)))
        (let* ((id (tier-pool-snapshot-next-id old))
               (hbm-fit? (fx< (tier-pool-snapshot-hbm-blocks old)
                              (tier-pool-snapshot-hbm-capacity old)))
               (tier (if hbm-fit? 'hbm 'dram))
               (nb (make-tier-kv-block id content-hash 1 tier bytes))
               (nxt (make-tier-pool-snapshot
                      (fx+ id 1)
                      (%blocks-set (tier-pool-snapshot-blocks old) id nb)
                      (%hash-set (tier-pool-snapshot-hash-index old) content-hash id)
                      (tier-pool-snapshot-hbm-capacity old)
                      (fx+ (tier-pool-snapshot-live-blocks old) 1)
                      (fx+ (tier-pool-snapshot-hbm-blocks old) (if hbm-fit? 1 0))
                      (fx+ (tier-pool-snapshot-dram-blocks old) (if hbm-fit? 0 1))
                      (tier-pool-snapshot-rdma-blocks old)
                      (fx+ (tier-pool-snapshot-alloc-count old) 1)
                      (tier-pool-snapshot-dedup-hits old)
                      (tier-pool-snapshot-cow-forks old)
                      (tier-pool-snapshot-reclaimed-count old)
                      (tier-pool-snapshot-offload-count old)
                      (tier-pool-snapshot-prefetch-count old))))
          (if (eq? (atomic-box-compare-and-swap! state-box old nxt (memory-order acquire-release)) old)
            (:- id :fixnum)
            (lp)))))))

(def (tier-pool-retain-blocks! state-box (block-ids : :list)) => :void
  (let lp ()
    (let* ((old (tier-pool-snapshot-ref state-box))
           (blks (let inner ((ids block-ids) (acc (tier-pool-snapshot-blocks old)))
                   (if (null? ids)
                     acc
                     (let* ((id (:- (car ids) :fixnum))
                            (raw (%blocks-get acc id)))
                       (if (and raw (fx> (tier-kv-block-refcount (:- raw tier-kv-block)) 0))
                         (let* ((b (:- raw tier-kv-block))
                                (nb (make-tier-kv-block
                                      id
                                      (tier-kv-block-content-hash b)
                                      (fx+ (tier-kv-block-refcount b) 1)
                                      (tier-kv-block-tier b)
                                      (tier-kv-block-bytes b))))
                           (inner (cdr ids) (%blocks-set acc id nb)))
                         (inner (cdr ids) acc))))))
           (nxt (make-tier-pool-snapshot
                  (tier-pool-snapshot-next-id old)
                  blks
                  (tier-pool-snapshot-hash-index old)
                  (tier-pool-snapshot-hbm-capacity old)
                  (tier-pool-snapshot-live-blocks old)
                  (tier-pool-snapshot-hbm-blocks old)
                  (tier-pool-snapshot-dram-blocks old)
                  (tier-pool-snapshot-rdma-blocks old)
                  (tier-pool-snapshot-alloc-count old)
                  (tier-pool-snapshot-dedup-hits old)
                  (fx+ (tier-pool-snapshot-cow-forks old) 1)
                  (tier-pool-snapshot-reclaimed-count old)
                  (tier-pool-snapshot-offload-count old)
                  (tier-pool-snapshot-prefetch-count old))))
      (unless (eq? (atomic-box-compare-and-swap! state-box old nxt (memory-order acquire-release)) old)
        (lp))))
  (void))

(def (tier-pool-release-blocks! state-box (block-ids : :list)) => :fixnum
  (let lp ()
    (let* ((old (tier-pool-snapshot-ref state-box)))
      (let inner ((ids block-ids)
                  (blks (tier-pool-snapshot-blocks old))
                  (hidx (tier-pool-snapshot-hash-index old))
                  (live (:- (tier-pool-snapshot-live-blocks old) :fixnum))
                  (hbm  (:- (tier-pool-snapshot-hbm-blocks old) :fixnum))
                  (dram (:- (tier-pool-snapshot-dram-blocks old) :fixnum))
                  (rdma (:- (tier-pool-snapshot-rdma-blocks old) :fixnum))
                  (freed 0))
        (if (null? ids)
          (let ((nxt (make-tier-pool-snapshot
                       (tier-pool-snapshot-next-id old)
                       blks
                       hidx
                       (tier-pool-snapshot-hbm-capacity old)
                       live hbm dram rdma
                       (tier-pool-snapshot-alloc-count old)
                       (tier-pool-snapshot-dedup-hits old)
                       (tier-pool-snapshot-cow-forks old)
                       (fx+ (tier-pool-snapshot-reclaimed-count old) freed)
                       (tier-pool-snapshot-offload-count old)
                       (tier-pool-snapshot-prefetch-count old))))
            (if (eq? (atomic-box-compare-and-swap! state-box old nxt (memory-order acquire-release)) old)
              (:- freed :fixnum)
              (lp)))
          (let* ((id (:- (car ids) :fixnum))
                 (raw (%blocks-get blks id)))
            (if (and raw (fx> (tier-kv-block-refcount (:- raw tier-kv-block)) 0))
              (let* ((b (:- raw tier-kv-block))
                     (rc (fx- (tier-kv-block-refcount b) 1)))
                (if (fx= rc 0)
                  (let ((t (tier-kv-block-tier b)))
                    (inner (cdr ids)
                           (%blocks-remove blks id)
                           (%hash-remove-guarded hidx (tier-kv-block-content-hash b) id)
                           (fx- live 1)
                           (if (eq? t 'hbm) (fx- hbm 1) hbm)
                           (if (eq? t 'dram) (fx- dram 1) dram)
                           (if (eq? t 'rdma) (fx- rdma 1) rdma)
                           (fx+ freed 1)))
                  (let ((nb (make-tier-kv-block
                              id
                              (tier-kv-block-content-hash b)
                              rc
                              (tier-kv-block-tier b)
                              (tier-kv-block-bytes b))))
                    (inner (cdr ids) (%blocks-set blks id nb) hidx live hbm dram rdma freed))))
              (inner (cdr ids) blks hidx live hbm dram rdma freed))))))))

;; O(1) wait-free stats snapshot (ZERO mutexes, ZERO table scans!).
(def (tier-pool-stats state-box) => :list
  (let ((s (tier-pool-snapshot-ref state-box)))
    `((live-blocks  . ,(tier-pool-snapshot-live-blocks s))
      (hbm-blocks   . ,(tier-pool-snapshot-hbm-blocks s))
      (dram-blocks  . ,(tier-pool-snapshot-dram-blocks s))
      (rdma-blocks  . ,(tier-pool-snapshot-rdma-blocks s))
      (hbm-capacity . ,(tier-pool-snapshot-hbm-capacity s))
      (total-allocs . ,(tier-pool-snapshot-alloc-count s))
      (dedup-hits   . ,(tier-pool-snapshot-dedup-hits s))
      (cow-forks    . ,(tier-pool-snapshot-cow-forks s))
      (reclaimed    . ,(tier-pool-snapshot-reclaimed-count s))
      (offloads     . ,(tier-pool-snapshot-offload-count s))
      (prefetches   . ,(tier-pool-snapshot-prefetch-count s))
      (pool-mutexes . 0))))

(def TierBlockPoolExports
  (.o (feature := 'recurrent-state-tier-block-pool)
      (implementation := 'lock-free-cas-cow-tiered-kv-block-pool)
      (library := 'tao3k/kontinuum/runtime/recurrent-state/features/tier-block-pool/interface)
      (policy := TierBlockPoolPolicy.)
      (create-box := create-tier-pool-box)
      (hbm-used := tier-pool-hbm-used)
      (block-tier := tier-pool-block-tier)
      (set-tier! := tier-pool-set-tier!)
      (alloc-or-reuse! := tier-pool-alloc-or-reuse!)
      (retain-blocks! := tier-pool-retain-blocks!)
      (release-blocks! := tier-pool-release-blocks!)
      (stats := tier-pool-stats)))

(def (EnableTierBlockPool (inherited :~ object?))
  (.o (:: self inherited)
      (tier-block-pool := TierBlockPoolExports)))
