;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0133:
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff
;;;   Engine (`server/http-plane/emmu-graceful-drain-serving.ss`).
;;;
;;; Aligned with `docs/30-39-architecture/31.01-kontinuum-architecture-and-runtime.org`
;;; and `docs/40-49-specs/41.01-emmu-kv-memory-and-residency.org`.
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/http-plane/features/microkernel-gateway/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 + strict SSE `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/sessions/durable-stream/drain/begin`
;;;   - `POST /v1/emmu/sessions/durable-stream/drain/handoff`
;;;   - `POST /v1/emmu/sessions/durable-stream/drain/admit`
;;;   - `GET  /v1/emmu/sessions/durable-stream/drain/telemetry`

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ object? force-object)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export EmmuGracefulDrainServingContract.
        emmu-graceful-drain-serving-sealed?
        gdc-route-admitted?
        dispatch-emmu-graceful-drain-route
        reset-emmu-graceful-drain-serving!
        current-emmu-graceful-drain-coordinator
        acquire-emmu-graceful-drain-serving!)

(def *gdc-serving-mu* (make-completion-fifo-gate 'gdc-serving-state))
(def *gdc-serving-coord-box* (make-atomic-box #f))

;; Closed O(1) route lookup table (path -> (expected-method . route-tag)).
(def +gdc-routes-lut+
  (let ((ht (make-hash-table)))
    (hash-put! ht "/v1/emmu/sessions/durable-stream/drain/telemetry" (cons "GET"  'telemetry))
    (hash-put! ht "/v1/emmu/sessions/durable-stream/drain/begin"     (cons "POST" 'begin))
    (hash-put! ht "/v1/emmu/sessions/durable-stream/drain/handoff"   (cons "POST" 'handoff))
    (hash-put! ht "/v1/emmu/sessions/durable-stream/drain/admit"     (cons "POST" 'admit))
    ht))

(def (gdc-route-admitted? method path) => :boolean
  (if (and (string? method) (string? path)
           (let ((spec (hash-ref +gdc-routes-lut+ path #f)))
             (and (pair? spec) (string=? method (car spec)))))
    #t #f))

(def (%gdc-json (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

(def (%gdc-parse-body body (allow-empty? #f))
  (cond
   ((not (string? body)) #f)
   ((and allow-empty? (fx= (string-length body) 0)) (hash))
   (else
    (let ((j (tl-parse-json body)))
      (if (hash-table? j) j #f)))))

(def (%gdc-handoff-err-json hcode hres)
  (%gdc-json #f hcode
             (hash ("error" (cdr (assq 'error hres)))
                   ("handoff_status" (symbol->string (cdr (assq 'handoff-status hres))))
                   ("source_fence_epoch" (cdr (assq 'source-fence-epoch hres)))
                   ("target_fence_epoch" (cdr (assq 'target-fence-epoch hres)))
                   ("rehydrated_count" (cdr (assq 'rehydrated-count hres))))))

(def (%gdc-handoff-ok-json hres)
  (%gdc-json #t 200
             (hash ("handoff_status" "ok")
                   ("source_fence_epoch" (cdr (assq 'source-fence-epoch hres)))
                   ("target_fence_epoch" (cdr (assq 'target-fence-epoch hres)))
                   ("lock_held" (cdr (assq 'lock-held? hres)))
                   ("drain_state" (symbol->string (cdr (assq 'drain-state hres))))
                   ("sealed_sessions_count" (cdr (assq 'sealed-sessions-count hres)))
                   ("rehydrated_count" (cdr (assq 'rehydrated-count hres)))
                   ("quarantined_sessions_count" (cdr (assq 'quarantined-sessions-count hres))))))

(def (%json-bool j k default)
  (if (hash-key? j k)
    (if (hash-get j k) #t #f)
    default))

(def (current-emmu-graceful-drain-coordinator)
  (atomic-box-ref *gdc-serving-coord-box* (memory-order acquire)))

(def (reset-emmu-graceful-drain-serving! coord: (custom-coord #f))
  (let ((prev (with-completion-fifo-gate *gdc-serving-mu*
                (atomic-box-swap! *gdc-serving-coord-box* custom-coord
                                  (memory-order acquire-release)))))
    (when (GracefulDrainCoordinator? prev)
      (release-graceful-drain-coordinator! prev)))
  custom-coord)

(def (acquire-emmu-graceful-drain-serving! store-dir)
  (let-values (((ok? code coord-or-err) (acquire-graceful-drain-coordinator! store-dir)))
    (if (not ok?)
      (values #f code coord-or-err)
      (begin
        (reset-emmu-graceful-drain-serving! coord: coord-or-err)
        (values #t 200 coord-or-err)))))

(def (%ensure-active-coord! store)
  (let ((c (current-emmu-graceful-drain-coordinator)))
    (if (GracefulDrainCoordinator? c)
      (values #t 200 c)
      (acquire-emmu-graceful-drain-serving! (DurableCheckpointStore-store-dir store)))))

(def (%gdc-tel->hash coord)
  (let* ((btel (dual-silicon-bank-telemetry (current-emmu-resumable-silicon-bank)))
         (rem-slots (+ (cdr (assq 'active-slots btel))
                       (cdr (assq 'opening-slots btel))
                       (cdr (assq 'idle-slots btel))))
         (rem-handles (max 0 (- (cdr (assq 'opened-total btel))
                                (cdr (assq 'closed-total btel))))))
    (if (not (GracefulDrainCoordinator? coord))
      (hash ("hardware_gdc_caps" (graceful-drain-checkpoint-caps))
            ("coordinator_active" #f)
            ("lock_held" #f)
            ("drain_state" "uninitialized")
            ("bank_active_slots" rem-slots)
            ("bank_open_handles" rem-handles))
      (let ((tel (graceful-drain-telemetry coord)))
        (hash ("hardware_gdc_caps" (cdr (assq 'caps tel)))
              ("coordinator_active" #t)
              ("checkpoint_dir" (cdr (assq 'checkpoint-dir tel)))
              ("lock_held" (cdr (assq 'lock-held? tel)))
              ("owner_pid" (cdr (assq 'owner-pid tel)))
              ("writer_fence_epoch" (cdr (assq 'writer-fence-epoch tel)))
              ("committed_dir_epoch" (cdr (assq 'committed-dir-epoch tel)))
              ("directory_digest" (number->string (cdr (assq 'directory-digest tel))))
              ("drain_state" (symbol->string (cdr (assq 'drain-state tel))))
              ("inflight_waves" (cdr (assq 'inflight-waves tel)))
              ("rejected_draining_count" (cdr (assq 'rejected-draining-count tel)))
              ("rejected_lock_count" (cdr (assq 'rejected-lock-count tel)))
              ("rejected_stale_epoch_count" (cdr (assq 'rejected-stale-epoch-count tel)))
              ("sealed_on_drain_count" (cdr (assq 'sealed-on-drain-count tel)))
              ("handoffs_completed" (cdr (assq 'handoffs-completed tel)))
              ("handoffs_rejected" (cdr (assq 'handoffs-rejected tel)))
              ("bank_active_slots" rem-slots)
              ("bank_open_handles" rem-handles))))))

(def (dispatch-emmu-graceful-drain-route
       method path body
       firewall-quarantined?-fn: (_fw-fn #f))
  (let ((spec (and (string? method) (string? path)
                   (hash-ref +gdc-routes-lut+ path #f))))
    (if (not (and (pair? spec) (string=? method (car spec))))
      #f
      (case (cdr spec)
       ((telemetry)
        (%gdc-json #t 200 (%gdc-tel->hash (current-emmu-graceful-drain-coordinator))))

       ((begin)
        (let ((j (%gdc-parse-body body #t)))
          (if (not j)
            (%gdc-json #f 400 (hash ("error" "invalid-json-body")))
            (let* ((store (current-emmu-durable-checkpoint-store))
                   (bank  (current-emmu-resumable-silicon-bank)))
              (let-values (((ok? code coord-or-err) (%ensure-active-coord! store)))
                (if (not ok?)
                  (%gdc-json #f code
                             (hash ("error" (cdr (assq 'error coord-or-err)))
                                   ("lock_status" (symbol->string (cdr (assq 'lock-status coord-or-err))))))
                  (let-values (((dok? dcode dres) (begin-graceful-drain-and-seal! coord-or-err store bank)))
                    (if (not dok?)
                      (%gdc-json #f dcode (hash ("error" (cdr (assq 'error dres)))))
                      (let ((ticket (cdr (assq 'ticket dres))))
                        (%gdc-json #t 200
                                   (hash ("drain_state" (symbol->string (cdr (assq 'drain-state dres))))
                                         ("lock_held" (cdr (assq 'lock-held? dres)))
                                         ("source_fence_epoch" (cdr (assq 'source-fence-epoch dres)))
                                         ("target_min_epoch" (cdr (assq 'target-min-epoch dres)))
                                         ("sealed_sessions_count" (cdr (assq 'sealed-sessions-count dres)))
                                         ("quarantined_sessions_count" (cdr (assq 'quarantined-sessions-count dres)))
                                         ("remaining_active_slots" (cdr (assq 'remaining-active-slots dres)))
                                         ("remaining_open_handles" (cdr (assq 'remaining-open-handles dres)))
                                         ("handoff_ticket" (handoff-ticket->hash ticket)))))))))))))

       ((handoff)
        (let ((j (%gdc-parse-body body #f)))
          (if (not j)
            (%gdc-json #f 400 (hash ("error" "invalid-json-body")))
            (let* ((th     (hash-get j "handoff_ticket"))
                   (ticket (hash->handoff-ticket th))
                   (takeover? (%json-bool j "standby_takeover" #t))
                   (max-slots (rc-opt-exact-int j "max_slots" 4 1 +rc-max-u32+)))
              (cond
               ((eq? max-slots 'invalid)
                (%gdc-json #f 400 (hash ("error" "invalid-drain-params"))))
               ((not (GracefulHandoffTicket? ticket))
                (%gdc-json #f 400 (hash ("error" "missing-or-invalid-handoff-ticket"))))
               (else
                ;; Verify ticket structural & SHA-256 seal BEFORE touching
                ;; live serving singletons or acquiring OS flock; stage takeover into
                ;; isolated candidate store/coord and commit ONLY after acceptance!
                (let-values (((seal-ok? seal-st seal-code)
                              (graceful-drain-verify-ticket-seal-pure ticket)))
                  (if (not seal-ok?)
                    (%gdc-json #f seal-code
                               (hash ("error" (string-append "handoff-" (symbol->string seal-st)))
                                     ("handoff_status" (symbol->string seal-st))
                                     ("source_fence_epoch" (GracefulHandoffTicket-source-fence-epoch ticket))
                                     ("target_fence_epoch" 0)
                                     ("rehydrated_count" 0)))
                    (let* ((old-store (current-emmu-durable-checkpoint-store))
                           (sdir      (DurableCheckpointStore-store-dir old-store)))
                      (if takeover?
                        (let-values (((acq-ok? acq-code staged-coord-or-err)
                                      (acquire-graceful-drain-coordinator! sdir)))
                          (if (not acq-ok?)
                            (%gdc-json #f acq-code
                                       (hash ("error" (cdr (assq 'error staged-coord-or-err)))
                                             ("lock_status" (symbol->string (cdr (assq 'lock-status staged-coord-or-err))))))
                            (let ((staged-store (make-durable-checkpoint-store sdir)))
                              (let-values (((hok? hcode hres)
                                            (accept-graceful-handoff! staged-coord-or-err staged-store ticket)))
                                (if (not hok?)
                                  (begin
                                    ;; Fail-closed: release staged flock while leaving live bank/store/coord intact!
                                    (release-graceful-drain-coordinator! staged-coord-or-err)
                                    (%gdc-handoff-err-json hcode hres))
                                  (begin
                                    ;; Atomic takeover commit ONLY after cryptographic & Merkle handoff succeeds!
                                    (reset-emmu-resumable-silicon-serving!
                                      bank: (make-dual-silicon-bank max-slots: (max 1 max-slots)))
                                    (reset-emmu-durable-checkpoint-serving! store-dir: sdir store: staged-store)
                                    (reset-emmu-graceful-drain-serving! coord: staged-coord-or-err)
                                    (%gdc-handoff-ok-json hres)))))))
                        (let-values (((acq-ok? acq-code coord-or-err) (%ensure-active-coord! old-store)))
                          (if (not acq-ok?)
                            (%gdc-json #f acq-code
                                       (hash ("error" (cdr (assq 'error coord-or-err)))
                                             ("lock_status" (symbol->string (cdr (assq 'lock-status coord-or-err))))))
                            (let-values (((hok? hcode hres)
                                          (accept-graceful-handoff! coord-or-err old-store ticket)))
                              (if (not hok?)
                                (%gdc-handoff-err-json hcode hres)
                                (%gdc-handoff-ok-json hres)))))))))))))))

       ((admit)
        (let ((j (%gdc-parse-body body #f)))
          (if (not j)
            (%gdc-json #f 400 (hash ("error" "invalid-json-body")))
            (let* ((store (current-emmu-durable-checkpoint-store))
                   (new-start? (%json-bool j "is_new_start" #t))
                   (req-ep (rc-opt-exact-int j "req_fence_epoch" 0 0 +rc-max-ts-ms+))
                   (action (hash-get j "action")))
              (if (eq? req-ep 'invalid)
                (%gdc-json #f 400 (hash ("error" "invalid-drain-params")))
                (let-values (((ok? code coord-or-err) (%ensure-active-coord! store)))
                  (if (not ok?)
                    (%gdc-json #f code (hash ("error" (cdr (assq 'error coord-or-err)))))
                    (if (and (string? action) (string=? action "leave"))
                      (let ((rem (graceful-drain-leave-request! coord-or-err)))
                        (%gdc-json #t 200 (hash ("inflight_waves" rem))))
                      (let-values (((aok? acode ares)
                                    (graceful-drain-admit-request! coord-or-err new-start? req-fence-epoch: req-ep)))
                        (if (not aok?)
                          (%gdc-json #f acode
                                     (hash ("error" (cdr (assq 'error ares)))
                                           ("admission" (symbol->string (cdr (assq 'admission ares))))
                                           ("writer_fence_epoch" (cdr (assq 'writer-fence-epoch ares)))
                                           ("committed_dir_epoch" (cdr (assq 'committed-dir-epoch ares)))
                                           ("drain_state" (symbol->string (cdr (assq 'drain-state ares))))))
                          (begin
                            (unless (%json-bool j "hold_inflight" #f)
                              (graceful-drain-leave-request! coord-or-err))
                            (%gdc-json #t 200
                                       (hash ("admission" "ok")
                                             ("writer_fence_epoch" (cdr (assq 'writer-fence-epoch ares)))
                                             ("drain_state" (symbol->string (cdr (assq 'drain-state ares)))))))))))))))))

       (else #f)))))

(.def EmmuGracefulDrainServingContract.
  identity: 'server/http-plane/emmu-graceful-drain-serving-contract
  route-count: 4
  o1-route-lut?: #t
  staged-atomic-takeover?: #t
  fail-closed-body-parse?: #t)

(force-object EmmuGracefulDrainServingContract.)

(def (emmu-graceful-drain-serving-sealed?) => :boolean
  (if (and (object? EmmuGracefulDrainServingContract.)
           (fx= (.@ EmmuGracefulDrainServingContract. route-count) 4)
           (.@ EmmuGracefulDrainServingContract. staged-atomic-takeover?))
    #t #f))
