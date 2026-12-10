;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Serving-Plane Leaf Adapter for the Single-Authority Persistent
;;; Gerbil Actor Worker Pool (`runtime/thread-scheduler/actor-worker-pool.ss`).
;;;
;;; Registers core placement initialization via `silicon-pin-hot-p-core!`
;;; without introducing any runtime-to-server import dependency, re-exports the
;;; authoritative actor worker pool, borrow-fenced default-pool lease, and
;;; monotonic lane scratch registry operations, and retains thin bindings for
;;; existing compute-plane callers plus the speculative draft staging helper.
;;; Zero raw unguarded mutexes.

(import :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency)

(export (struct-out actor-worker-pool)
        (struct-out actor-pool-lease-slot)
        (struct-out lane-scratch-registry)
        actor-worker-pool-epoch
        actor-worker-pool-closed?
        actor-worker-pool-register-start-hook!
        create-actor-worker-pool
        actor-worker-pool-close!
        actor-pool-for-each-range!
        actor-pool-map-vector!
        actor-pool-stage-spec-drafts!
        default-actor-pool-stage-spec-drafts!
        create-actor-pool-lease-slot
        actor-pool-lease-slot-closed?
        actor-pool-lease-slot-active-workers
        actor-pool-lease-slot-inflight
        actor-pool-lease-slot-metrics
        actor-pool-lease-ensure-borrow!
        actor-pool-lease-ensure-handle!
        actor-pool-lease-shutdown!
        actor-pool-lease-close!
        *default-actor-pool-lease-slot*
        ensure-default-actor-pool!
        shutdown-default-actor-pool!
        with-default-actor-pool
        default-actor-pool-for-each-range!
        default-actor-pool-map-vector!
        create-lane-scratch-registry
        lane-scratch-registry-ensure!
        lane-scratch-registry-capacity
        lane-scratch-registry-grow-count
        ActorWorkerPoolCoordinator.
        ;; Thin bindings preserving existing caller entrypoints
        smp-worker-pool?
        smp-worker-pool-workers
        smp-worker-pool-epoch
        smp-worker-pool-closed?
        create-smp-worker-pool
        smp-worker-pool-close!
        smp-pool-for-each-range!
        smp-pool-map-vector!
        smp-pool-stage-spec-drafts!
        ensure-default-smp-pool!
        shutdown-default-smp-pool!)

;; Place persistent worker actors on performance cores while keeping
;; `runtime/thread-scheduler/` free of server imports.
(actor-worker-pool-register-start-hook! silicon-pin-hot-p-core!)

;; Zero-allocation multi-request speculative draft staging over a persistent
;; actor worker pool reusing per-worker pre-allocated `s32vector` scratch.
(def (actor-pool-stage-spec-drafts! (pool : actor-worker-pool)
                                    (jobs : :vector)
                                    (out-drafts : :s32vector)
                                    (out-lens : :s32vector)
                                    (stride : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (cap (if (fx> stride 0) stride 16)))
    (actor-pool-for-each-range!
      pool n
      (lambda (_tid sbuf lo hi)
        (let ((buf (if (fx>= (s32vector-length sbuf) cap) sbuf (make-s32vector cap 0))))
          (let lp ((idx lo))
            (when (fx< idx hi)
              (let ((job (vector-ref jobs idx)))
                (if (not job)
                  (s32vector-set! out-lens idx 0)
                  (let* ((hist (vector-ref job 0))
                         (hlen (vector-ref job 1))
                         (max-w (vector-ref job 2))
                         (lkey (vector-ref job 3))
                         (lpool (vector-ref job 4))
                         (mw (if (fx< max-w cap) max-w cap)))
                    (if (fx<= mw 0)
                      (s32vector-set! out-lens idx 0)
                      (let* ((nw (if (and lpool (> lkey 0))
                                   (lineage-pool-propose-ngram! lpool lkey hist hlen mw 2 buf)
                                   (spec-propose-ngram! hist hlen mw 2 buf)))
                             (clamped (cond ((fx< nw 0) 0) ((fx> nw cap) cap) (else nw)))
                             (base (fx* idx cap)))
                        (let cp ((k 0))
                          (when (fx< k clamped)
                            (s32vector-set! out-drafts (fx+ base k) (s32vector-ref buf k))
                            (cp (fx+ k 1))))
                        (s32vector-set! out-lens idx clamped))))))
              (lp (fx+ idx 1)))))))))

;; Borrow-fenced default-pool variant preventing concurrent resize or shutdown
;; from closing the pool while speculative draft staging is in flight.
(def (default-actor-pool-stage-spec-drafts! (workers : :fixnum)
                                            (jobs : :vector)
                                            (out-drafts : :s32vector)
                                            (out-lens : :s32vector)
                                            (stride : :fixnum))
  => :fixnum
  (:-
    (with-default-actor-pool
      workers
      (lambda (pool)
        (actor-pool-stage-spec-drafts! pool jobs out-drafts out-lens stride)))
    :fixnum))

;; Thin bindings preserving existing compute-plane and test call sites
(def smp-worker-pool? actor-worker-pool?)
(def smp-worker-pool-workers actor-worker-pool-workers)
(def smp-worker-pool-epoch actor-worker-pool-epoch)
(def smp-worker-pool-closed? actor-worker-pool-closed?)
(def create-smp-worker-pool create-actor-worker-pool)
(def smp-worker-pool-close! actor-worker-pool-close!)
(def smp-pool-for-each-range! actor-pool-for-each-range!)
(def smp-pool-map-vector! actor-pool-map-vector!)
(def smp-pool-stage-spec-drafts! actor-pool-stage-spec-drafts!)
(def ensure-default-smp-pool! ensure-default-actor-pool!)
(def shutdown-default-smp-pool! shutdown-default-actor-pool!)
