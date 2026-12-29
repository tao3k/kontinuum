;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.DelimitedControl Feature: AdaptiveActorPool
;;; (`server/http-plane/features/delimited-gateway/features/adaptive-actor-pool/objects.ss`).
;;;
;;; Canonical Yuanxu Feature owning the hardware-adaptive supervised `:std/actor`
;;; client pool bridge for `Server.delimited-control` gateways so pure HTTP gateway
;;; modules remain free of direct `runtime/concurrency` imports.

(import :gerbil/runtime/thread
        :std/actor
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor)

(export
  adaptive-actor-pool-start-into-box!
  adaptive-actor-pool-stop-in-box!
  adaptive-actor-pool-summary-from-box
  adaptive-actor-pool-dispatch-from-box!
  FeatureExports
  EnableFeature)

(def (adaptive-actor-pool-start-into-box! ab)
  (if (not ab)
    #f
    (let ((cur (atomic-box-ref ab (memory-order acquire))))
      (if (and (adaptive-actor-supervisor? cur) (not (adaptive-actor-supervisor-closed? cur)))
        cur
        (let* ((pool (start-adaptive-actor-supervisor!))
               (prev (atomic-box-compare-and-swap! ab cur pool (memory-order acquire-release))))
          (if (eq? prev cur)
            pool
            (begin
              (stop-adaptive-actor-supervisor! pool)
              (if (and (adaptive-actor-supervisor? prev)
                       (not (adaptive-actor-supervisor-closed? prev)))
                prev
                (atomic-box-ref ab (memory-order acquire))))))))))

(def (adaptive-actor-pool-stop-in-box! ab)
  (when ab
    (let ((cur (atomic-box-swap! ab 'closed (memory-order acquire-release))))
      (when (adaptive-actor-supervisor? cur)
        (stop-adaptive-actor-supervisor! cur)))))

(def (adaptive-actor-pool-summary-from-box ab)
  (let ((pool (and ab (atomic-box-ref ab (memory-order acquire)))))
    (if (adaptive-actor-supervisor? pool)
      (let ((pl (adaptive-actor-supervisor-plan pool)))
        (hash ("active" (not (adaptive-actor-supervisor-closed? pool)))
              ("escalated" (adaptive-actor-supervisor-escalated? pool))
              ("protocol" proto:/kontinuum-adaptive-actor-pool)
              ("strategy" (symbol->string (adaptive-actor-supervisor-strategy pool)))
              ("plan_gen" (adaptive-actor-plan-gen pl))
              ("pcores" (adaptive-actor-plan-pcores pl))
              ("ecores" (adaptive-actor-plan-ecores pl))
              ("avail_mib" (adaptive-actor-plan-avail-mib pl))
              ("pressure_level" (adaptive-actor-plan-pressure-level pl))
              ("shard_count" (adaptive-actor-plan-shard-count pl))
              ("mailbox_capacity" (adaptive-actor-plan-mailbox-capacity pl))
              ("max_inflight" (adaptive-actor-plan-max-inflight pl))
              ("reduction_quantum" (adaptive-actor-plan-reduction-quantum pl))
              ("inflight" (adaptive-actor-supervisor-inflight pool))
              ("restarts_total" (adaptive-actor-supervisor-restarts-total pool))
              ("shed_total" (adaptive-actor-supervisor-shed-total pool))))
      (hash ("active" #f)
            ("closed" (eq? pool 'closed))
            ("protocol" proto:/kontinuum-adaptive-actor-pool)))))

(def (adaptive-actor-pool-dispatch-from-box! ab thunk)
  (let ((pool (and ab (atomic-box-ref ab (memory-order acquire)))))
    (cond
     ((and (adaptive-actor-supervisor? pool) (not (adaptive-actor-supervisor-closed? pool)))
      (adaptive-actor-dispatch-cast! pool thunk))
     ((or (eq? pool 'closed) (adaptive-actor-supervisor? pool))
      #f)
     (else
      (spawn-actor
        (lambda ()
          (actor-local-state)
          (thunk))
        '()
        'kont-http-client-actor
        (make-detached-thread-group 'kont-http-client-actor))
      #t))))

(def FeatureExports
  (.o (feature := 'adaptive-actor-pool)
      (owner-module := 'delimited-control)
      (requirement-id := "DCDC-POOL")
      (summary := "Hardware-adaptive supervised actor pool feature for delimited-control HTTP gateways")
      (start-into-box! := adaptive-actor-pool-start-into-box!)
      (stop-in-box! := adaptive-actor-pool-stop-in-box!)
      (summary-from-box := adaptive-actor-pool-summary-from-box)
      (dispatch-from-box! := adaptive-actor-pool-dispatch-from-box!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (adaptive-actor-pool := FeatureExports)))
