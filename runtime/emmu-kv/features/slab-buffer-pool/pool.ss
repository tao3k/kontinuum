;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free Bounded Reusable KV-Slab Buffer Pool & Atomic One-Shot Lease
;;; (`runtime/emmu-kv/features/slab-buffer-pool/pool.ss`).
;;;
;;; Eliminates 64 KiB GC heap allocation churn across Bit-31 raw KV-slab TX,
;;; RX, and disaggregated P/D staging (`LFQueue` + `AtomicFxBox`, zero mutexes).
;;; Grounded in `dev/proofs/lean/ActorZeroGcPoolAndStripedMeshSafety.lean`.

(import :std/sync/atomic
        :std/sync/concurrent
        "./types.ss")

(export (import: "./types.ss")
        slab-buffer-pool
        slab-buffer-pool?
        slab-buffer-pool-buf-bytes
        slab-buffer-pool-max-pooled
        make-slab-pool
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

(defstruct slab-buffer-pool
  ((buf-bytes  :- :fixnum)
   (max-pooled :- :fixnum)
   (q          : LFQueue)
   (pooled-b   : AtomicFxBox)
   (inflight-b : AtomicFxBox)
   (hits-b     : AtomicFxBox)
   (misses-b   : AtomicFxBox)
   (releases-b : AtomicFxBox)
   (drops-b    : AtomicFxBox))
  final: #t)

(def (make-slab-pool (buf-bytes : :fixnum)
                     (max-pooled : :fixnum := 512)
                     prewarm: (prewarm : :fixnum := 0))
  => slab-buffer-pool
  (let* ((cap (fxmax 0 max-pooled))
         (nw  (fxmin cap (fxmax 0 prewarm)))
         (q   (make-lf-queue))
         (p   (make-slab-buffer-pool
                buf-bytes cap q
                (make-atomic-fxbox nw)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox nw)
                (make-atomic-fxbox 0)
                (make-atomic-fxbox 0))))
    (let lp ((i 0))
      (when (fx< i nw)
        (lf-queue-enqueue! q (make-u8vector buf-bytes))
        (lp (fx+ i 1))))
    p))

;; Acquire a reusable `u8vector` of size `p.buf-bytes` if `need-bytes <= p.buf-bytes`
;; (or exact `need-bytes` when `exact?: #t`). Returns `(values buf from-pool?)`.
(def (slab-pool-acquire! (p : slab-buffer-pool)
                         (need-bytes : :fixnum)
                         exact?: (exact? : :boolean := #f))
  (let ((fit? (if exact?
                (fx= need-bytes p.buf-bytes)
                (and (fx>= need-bytes 0) (fx<= need-bytes p.buf-bytes)))))
    (if (not fit?)
      (values (make-u8vector need-bytes) #f)
      (let-values (((ok? raw) (lf-queue-try-dequeue! p.q)))
        (atomic-fxbox-fetch-add! p.inflight-b 1 (memory-order relaxed))
        (if ok?
          (begin
            (atomic-fxbox-fetch-add! p.pooled-b -1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! p.hits-b 1 (memory-order relaxed))
            (values (:- raw :u8vector) #t))
          (begin
            (atomic-fxbox-fetch-add! p.misses-b 1 (memory-order relaxed))
            (values (make-u8vector p.buf-bytes) #t)))))))

(def (%dec-inflight-clamped! (b : AtomicFxBox)) => :void
  (let lp ()
    (let ((cur (atomic-fxbox-ref b (memory-order relaxed))))
      (when (fx> cur 0)
        (unless (fx= (atomic-fxbox-compare-and-swap! b cur (fx- cur 1)
                       (memory-order acquire-release))
                     cur)
          (lp)))))
  (void))

;; Return a pooled `u8vector` to `p` strictly honoring `pooled <= max-pooled`.
;; Excess buffers are cleanly dropped to GC (`drops-b`).
(def (slab-pool-release! (p : slab-buffer-pool) (buf : :u8vector)) => :boolean
  (if (not (fx= (u8vector-length buf) p.buf-bytes))
    #f
    (begin
      (%dec-inflight-clamped! p.inflight-b)
      (let cas-lp ()
        => :boolean
        (let ((cur (atomic-fxbox-ref p.pooled-b (memory-order acquire))))
          (if (fx>= cur p.max-pooled)
            (begin
              (atomic-fxbox-fetch-add! p.drops-b 1 (memory-order relaxed))
              #f)
            (if (fx= (atomic-fxbox-compare-and-swap! p.pooled-b cur (fx+ cur 1)
                       (memory-order acquire-release))
                     cur)
              (begin
                (lf-queue-enqueue! p.q buf)
                (atomic-fxbox-fetch-add! p.releases-b 1 (memory-order relaxed))
                #t)
              (cas-lp))))))))

(def (slab-pool-stats (p : slab-buffer-pool)) => :list
  `((buf-bytes . ,p.buf-bytes)
    (max-pooled . ,p.max-pooled)
    (pooled . ,(atomic-fxbox-ref p.pooled-b (memory-order acquire)))
    (inflight . ,(atomic-fxbox-ref p.inflight-b (memory-order acquire)))
    (hits . ,(atomic-fxbox-ref p.hits-b (memory-order acquire)))
    (misses . ,(atomic-fxbox-ref p.misses-b (memory-order acquire)))
    (releases . ,(atomic-fxbox-ref p.releases-b (memory-order acquire)))
    (drops . ,(atomic-fxbox-ref p.drops-b (memory-order acquire)))))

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
