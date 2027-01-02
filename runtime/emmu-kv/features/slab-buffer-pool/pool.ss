;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free 16-Shard Thread-Hash-Striped Bounded Reusable KV-Slab Buffer Pool
;;; & Atomic One-Shot Lease (`runtime/emmu-kv/features/slab-buffer-pool/pool.ss`).
;;;
;;; Eliminates 64 KiB GC heap allocation churn AND 12-core Apple Silicon global
;;; `LFQueue`/`AtomicFxBox` cache-line bouncing across Bit-31 raw KV-slab TX,
;;; RX, and disaggregated P/D staging (16 128B-isolated shards, exact quota sum
;;; `sum(cap_i) == max_pooled`, zero mutexes).
;;; Grounded in `dev/proofs/lean/ActorZeroGcPoolAndStripedMeshSafety.lean`
;;; & `dev/proofs/lean/FabricBackendsAndOneshotSafety.lean`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        "./types.ss")

(export (import: "./types.ss")
        slab-buffer-pool
        slab-buffer-pool?
        slab-buffer-pool-buf-bytes
        slab-buffer-pool-max-pooled
        make-slab-pool
        make-slab-pool-sharded
        slab-pool-acquire!
        slab-pool-release!
        slab-pool-stats
        slab-lease
        slab-lease?
        new-slab-lease
        slab-lease-buf
        slab-lease-len
        slab-lease-release!
        make-slab-buffer-pool-iface)

;; Topology-derived power-of-two shard count from live Gambit SMP processor count (0 hardcoded core count).
(def (%resolve-shard-count (req : :fixnum)) => :fixnum
  (let* ((raw (if (##fx> req 0) req (##current-vm-processor-count)))
         (tgt (fxmax 2 (fxmin 64 raw))))
    (let lp ((p 2)) (if (##fx>= p tgt) p (lp (##fxarithmetic-shift-left p 1))))))

;; Hardware-probed cache-line-isolated pinned `AtomicFxBox` (0 hardcoded cache-line size).
(def (%cacheline-words) => :fixnum
  (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))

(def (%make-padded-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((cell (##still-copy (make-vector (%cacheline-words) 0)))
         (b    (##still-copy (make-atomic-fxbox 0))))
    (##vector-set! cell 0 init)
    (##unchecked-structure-set! b cell 1 #f #f)
    (:- b AtomicFxBox)))

(defstruct slab-pool-shard
  ((cap        :- :fixnum)
   (q          : LFQueue)
   (pooled-b   : AtomicFxBox)
   (inflight-b : AtomicFxBox)
   (hits-b     : AtomicFxBox)
   (misses-b   : AtomicFxBox)
   (releases-b : AtomicFxBox)
   (drops-b    : AtomicFxBox))
  final: #t)

(defstruct slab-buffer-pool
  ((buf-bytes   :- :fixnum)
   (max-pooled  :- :fixnum)
   (shard-count :- :fixnum)
   (shard-mask  :- :fixnum)
   (shards      : :vector))
  final: #t)

(def (%slab-shard-idx (mask : :fixnum)) => :fixnum
  (##fxand (:- (eq?-hash (current-thread)) :fixnum) mask))

(def (make-slab-pool-sharded (buf-bytes : :fixnum)
                             (max-pooled : :fixnum := 512)
                             prewarm: (prewarm : :fixnum := 0)
                             shards: (shards-opt : :fixnum := 0))
  => slab-buffer-pool
  (let* ((cap    (fxmax 0 max-pooled))
         (nw     (fxmin cap (fxmax 0 prewarm)))
         (nsh    (%resolve-shard-count shards-opt))
         (smask  (##fx- nsh 1))
         (base-c (fxquotient cap nsh))
         (rem-c  (fxmodulo cap nsh))
         (shards (make-vector nsh #f)))
    (let lp ((i 0))
      (when (##fx< i nsh)
        (let ((sc (fx+ base-c (if (##fx< i rem-c) 1 0))))
          (##vector-set! shards i
            (make-slab-pool-shard
              sc (make-lf-queue)
              (%make-padded-fxbox 0) (%make-padded-fxbox 0)
              (%make-padded-fxbox 0) (%make-padded-fxbox 0)
              (%make-padded-fxbox 0) (%make-padded-fxbox 0))))
        (lp (##fx+ i 1))))
    ;; Distribute prewarmed slabs round-robin across shards with non-zero quota.
    (let pw ((k 0) (si 0))
      (when (##fx< k nw)
        (let find ((step 0))
          (when (##fx< step nsh)
            (let* ((idx (##fxand (##fx+ si step) smask))
                   (sh  (:- (##vector-ref shards idx) slab-pool-shard))
                   (cur (atomic-fxbox-ref (slab-pool-shard-pooled-b sh) (memory-order relaxed))))
              (if (##fx< cur (slab-pool-shard-cap sh))
                (begin
                  (lf-queue-enqueue! (slab-pool-shard-q sh) (make-u8vector buf-bytes))
                  (atomic-fxbox-fetch-add! (slab-pool-shard-pooled-b sh) 1 (memory-order release))
                  (atomic-fxbox-fetch-add! (slab-pool-shard-misses-b sh) 1 (memory-order relaxed))
                  (pw (##fx+ k 1) (##fxand (##fx+ idx 1) smask)))
                (find (##fx+ step 1))))))))
    (make-slab-buffer-pool buf-bytes cap nsh smask shards)))

(def (make-slab-pool (buf-bytes : :fixnum)
                     (max-pooled : :fixnum := 512)
                     prewarm: (prewarm : :fixnum := 0))
  => slab-buffer-pool
  (make-slab-pool-sharded buf-bytes max-pooled prewarm: prewarm shards: 0))

;; Acquire a reusable `u8vector` of size `p.buf-bytes` if `need-bytes <= p.buf-bytes`
;; (or exact `need-bytes` when `exact?: #t`). Returns `(values buf from-pool?)`.
(def (slab-pool-acquire! (p : slab-buffer-pool)
                         (need-bytes : :fixnum)
                         exact?: (exact? : :boolean := #f))
  (let ((fit? (if exact?
                (##fx= need-bytes p.buf-bytes)
                (and (##fx>= need-bytes 0) (##fx<= need-bytes p.buf-bytes)))))
    (if (not fit?)
      (values (make-u8vector need-bytes) #f)
      (let* ((shards p.shards)
             (nsh    p.shard-count)
             (smask  p.shard-mask)
             (s0     (%slab-shard-idx smask))
             (home   (:- (##vector-ref shards s0) slab-pool-shard)))
        (atomic-fxbox-fetch-add! (slab-pool-shard-inflight-b home) 1 (memory-order relaxed))
        ;; Fast path: local thread-striped shard (`0` cross-core bouncing).
        (let-values (((ok0? raw0) (lf-queue-try-dequeue! (slab-pool-shard-q home))))
          (if ok0?
            (begin
              (atomic-fxbox-fetch-add! (slab-pool-shard-pooled-b home) -1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! (slab-pool-shard-hits-b home) 1 (memory-order relaxed))
              (values (:- raw0 :u8vector) #t))
            ;; Steal path: scan neighbor shards with non-zero pooled count before allocating.
            (let steal ((step 1))
              (if (##fx>= step nsh)
                (begin
                  (atomic-fxbox-fetch-add! (slab-pool-shard-misses-b home) 1 (memory-order relaxed))
                  (values (make-u8vector p.buf-bytes) #t))
                (let* ((idx (##fxand (##fx+ s0 step) smask))
                       (sh  (:- (##vector-ref shards idx) slab-pool-shard)))
                  (if (##fx> (atomic-fxbox-ref (slab-pool-shard-pooled-b sh) (memory-order relaxed)) 0)
                    (let-values (((ok? raw) (lf-queue-try-dequeue! (slab-pool-shard-q sh))))
                      (if ok?
                        (begin
                          (atomic-fxbox-fetch-add! (slab-pool-shard-pooled-b sh) -1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! (slab-pool-shard-hits-b home) 1 (memory-order relaxed))
                          (values (:- raw :u8vector) #t))
                        (steal (##fx+ step 1))))
                    (steal (##fx+ step 1))))))))))))

(def (%try-push-shard! (sh : slab-pool-shard) (buf : :u8vector)) => :boolean
  (let ((cap (slab-pool-shard-cap sh))
        (pb  (slab-pool-shard-pooled-b sh)))
    (if (##fx<= cap 0)
      #f
      (let cas-lp ()
        => :boolean
        (let ((cur (atomic-fxbox-ref pb (memory-order acquire))))
          (if (##fx>= cur cap)
            #f
            (if (##fx= (atomic-fxbox-compare-and-swap! pb cur (##fx+ cur 1)
                         (memory-order acquire-release))
                       cur)
              (begin
                (lf-queue-enqueue! (slab-pool-shard-q sh) buf)
                #t)
              (cas-lp))))))))

;; Return a pooled `u8vector` to `p` strictly honoring `sum(pooled_i) <= sum(cap_i) == max-pooled`.
;; Excess buffers are cleanly dropped to GC (`drops-b`).
(def (slab-pool-release! (p : slab-buffer-pool) (buf : :u8vector)) => :boolean
  (if (not (##fx= (##u8vector-length buf) p.buf-bytes))
    #f
    (let* ((shards p.shards)
           (nsh    p.shard-count)
           (smask  p.shard-mask)
           (s0     (%slab-shard-idx smask))
           (home   (:- (##vector-ref shards s0) slab-pool-shard)))
      (atomic-fxbox-fetch-add! (slab-pool-shard-inflight-b home) -1 (memory-order relaxed))
      (let lp ((step 0))
        => :boolean
        (if (##fx>= step nsh)
          (begin
            (atomic-fxbox-fetch-add! (slab-pool-shard-drops-b home) 1 (memory-order relaxed))
            #f)
          (let* ((idx (##fxand (##fx+ s0 step) smask))
                 (sh  (:- (##vector-ref shards idx) slab-pool-shard)))
            (if (%try-push-shard! sh buf)
              (begin
                (atomic-fxbox-fetch-add! (slab-pool-shard-releases-b home) 1 (memory-order relaxed))
                #t)
              (lp (##fx+ step 1)))))))))

(def (slab-pool-stats (p : slab-buffer-pool)) => :list
  (let ((shards p.shards) (nsh p.shard-count)
        (pooled 0) (inflight 0) (hits 0) (misses 0) (releases 0) (drops 0))
    (let lp ((i 0))
      (when (##fx< i nsh)
        (let ((sh (:- (##vector-ref shards i) slab-pool-shard)))
          (set! pooled   (fx+ pooled   (atomic-fxbox-ref (slab-pool-shard-pooled-b sh)   (memory-order acquire))))
          (set! inflight (fx+ inflight (atomic-fxbox-ref (slab-pool-shard-inflight-b sh) (memory-order acquire))))
          (set! hits     (fx+ hits     (atomic-fxbox-ref (slab-pool-shard-hits-b sh)     (memory-order acquire))))
          (set! misses   (fx+ misses   (atomic-fxbox-ref (slab-pool-shard-misses-b sh)   (memory-order acquire))))
          (set! releases (fx+ releases (atomic-fxbox-ref (slab-pool-shard-releases-b sh) (memory-order acquire))))
          (set! drops    (fx+ drops    (atomic-fxbox-ref (slab-pool-shard-drops-b sh)    (memory-order acquire)))))
        (lp (##fx+ i 1))))
    `((buf-bytes . ,p.buf-bytes)
      (max-pooled . ,p.max-pooled)
      (shards . ,nsh)
      (pooled . ,(fxmax 0 pooled))
      (inflight . ,(fxmax 0 inflight))
      (hits . ,hits)
      (misses . ,misses)
      (releases . ,releases)
      (drops . ,drops))))

;; Atomic one-shot release lease (`0 -> 1` CAS prevents double-free / aliasing).
(defstruct slab-lease
  ((pool      : slab-buffer-pool)
   (buf       : :u8vector)
   (len       :- :fixnum)
   (claimed-b : AtomicFxBox))
  final: #t)

(def (new-slab-lease (pool : slab-buffer-pool) (buf : :u8vector) (len : :fixnum)) => slab-lease
  (make-slab-lease pool buf len (make-atomic-fxbox 0)))

(def (slab-lease-release! (ls : slab-lease)) => :boolean
  (if (fx= (atomic-fxbox-swap! ls.claimed-b 1 (memory-order acquire-release)) 0)
    (slab-pool-release! ls.pool ls.buf)
    #f))

(defstruct slab-buffer-pool-adapter () final: #t)

(defmethod {create-pool slab-buffer-pool-adapter}
  (lambda (_self buf-bytes max-pooled prewarm)
    (make-slab-pool buf-bytes max-pooled prewarm: prewarm)))

(defmethod {acquire! slab-buffer-pool-adapter}
  (lambda (_self pool need-bytes exact?)
    (slab-pool-acquire! pool need-bytes exact?: exact?)))

(defmethod {release! slab-buffer-pool-adapter}
  (lambda (_self pool buf)
    (slab-pool-release! pool buf)))

(defmethod {stats slab-buffer-pool-adapter}
  (lambda (_self pool)
    (slab-pool-stats pool)))

(defmethod {create-lease slab-buffer-pool-adapter}
  (lambda (_self pool buf len)
    (new-slab-lease pool buf len)))

(defmethod {release-lease! slab-buffer-pool-adapter}
  (lambda (_self lease)
    (slab-lease-release! lease)))

(def (make-slab-buffer-pool-iface)
  (SlabBufferPoolIface (make-slab-buffer-pool-adapter)))
