;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
;;; Feature:   `(concurrency +actor-worker-pool)` performance-lane placement hook
;;;            and zero-allocation multi-request speculative draft staging over
;;;            the single-authority persistent actor worker pool.
;;;
;;; Worker actors are placed on the host performance lane through
;;; `runtime/substrate-actuators/host-os-probe` at pool start, so no serving-plane
;;; adapter is needed. Strictly ZERO server imports, ZERO raw mutexes.

(import :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/std/algorithms/lineage-pool
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-silicon-lane-qos))

(export +actor-pool-performance-lane+
        actor-pool-pin-performance-lane!
        actor-pool-stage-spec-drafts!
        default-actor-pool-stage-spec-drafts!)

;; Host QoS lane identifier for latency-critical worker actors.
(def +actor-pool-performance-lane+ 0)

(def (actor-pool-pin-performance-lane!) => :boolean
  (fx= (host-os-silicon-lane-qos +actor-pool-performance-lane+) 1))

(actor-worker-pool-register-start-hook! actor-pool-pin-performance-lane!)

;; Zero-allocation multi-request speculative draft staging reusing the
;; per-worker pre-allocated `s32vector` scratch of the persistent pool.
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
