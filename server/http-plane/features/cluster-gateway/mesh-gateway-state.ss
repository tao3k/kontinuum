;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   MeshGatewayState
;;;
;;; Native Gerbil `:std/sync/atomic` and `:std/sync/mutex-guard` state controller
;;; for the dual-model mesh serving gateway:
;;;   - Four-state CAS HTTP lifecycle (`idle -> starting -> running -> stopping -> idle`)
;;;     plus exact-once terminal `closed` transition (zero double-start socket leaks,
;;;     zero post-close resurrection).
;;;   - Wait-free bounded connection admission (`active-conns <= max-conns`) with
;;;     saturating floor-at-zero CAS decrement and `:std/sync/completion` drain signal.
;;;   - Exception-safe `mesh-gateway-with-gpu-lock` via `:std/sync/mutex-guard`
;;;     (`with-completion-fifo-gate`) eliminating all mutex abandonment deadlocks.
;;;   - Tear-free immutable telemetry snapshot publication via `atomic-box`
;;;     guaranteeing `total-requests == served-qwen + served-gemma`, monotonic peaks,
;;;     anti-monotonic headroom, and zero reloads.
;;;   - Reverse-order partial-init unwind helper (`mesh-gateway-unwind-resources!`).
;;; Pure-Scheme, ZERO raw mutex locking, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export +mesh-gateway-phase-idle+
        +mesh-gateway-phase-starting+
        +mesh-gateway-phase-running+
        +mesh-gateway-phase-stopping+
        +mesh-gateway-phase-closed+
        mesh-gateway-stats-snap
        mesh-gateway-stats-snap?
        mesh-gateway-stats-snap-total-requests
        mesh-gateway-stats-snap-total-tokens
        mesh-gateway-stats-snap-endo-invocations
        mesh-gateway-stats-snap-endo-early-exits
        mesh-gateway-stats-snap-endo-escalations
        mesh-gateway-stats-snap-model-reloads
        mesh-gateway-stats-snap-served-qwen
        mesh-gateway-stats-snap-served-gemma
        mesh-gateway-stats-snap-served-by-model
        mesh-gateway-stats-snap-peak-phys-mb
        mesh-gateway-stats-snap-peak-mtl-mb
        mesh-gateway-stats-snap-min-headroom-mb
        mesh-gateway-stats-snap-last-resident-mb
        mesh-gateway-stats-snap-anon-slab-bytes
        mesh-gateway-stats-snap-total-nan-inf
        mesh-gateway-stats-snap-neon-lm-head-used
        mesh-gateway-stats-snap-last-endo-us
        mesh-gateway-ctrl
        mesh-gateway-ctrl?
        new-mesh-gateway-ctrl
        mesh-gateway-active-models
        mesh-gateway-set-active-models!
        mesh-gateway-attach-dynamic-config!
        mesh-gateway-dynamic-config
        mesh-gateway-dynamic-config-gen
        mesh-gateway-dynamic-config-syncs
        mesh-gateway-sync-dynamic-config!
        mesh-gateway-stability-bridge
        mesh-gateway-stability-enabled?
        mesh-gateway-stability-config-gen
        mesh-gateway-attach-stability-bridge!
        mesh-gateway-sync-stability-config!
        mesh-gateway-default-model-id
        mesh-gateway-find-model-spec
        mesh-gateway-phase
        mesh-gateway-closed?
        mesh-gateway-max-conns
        mesh-gateway-active-conns
        mesh-gateway-rejected-conns
        mesh-gateway-gpu-lock-acquires
        mesh-gateway-gpu-lock-faults
        mesh-gateway-gpu-lock-inflight
        mesh-gateway-sse-offlock-chunks
        mesh-gateway-lifecycle-epoch
        mesh-gateway-close-count
        mesh-gateway-try-begin-start!
        mesh-gateway-finish-start!
        mesh-gateway-abort-start!
        mesh-gateway-try-begin-stop!
        mesh-gateway-finish-stop!
        mesh-gateway-try-begin-close!
        mesh-gateway-try-enter-conn!
        mesh-gateway-leave-conn!
        mesh-gateway-wait-drain!
        mesh-gateway-with-gpu-lock
        mesh-gateway-record-sse-offlock-chunks!
        mesh-gateway-stats-snapshot
        mesh-gateway-record-inference-stats!
        mesh-gateway-record-probe-stats!
        mesh-gateway-sync-telemetry-alist
        mesh-gateway-unwind-resources!
        UnifiedMeshServingGateway.
        mesh-gateway-state-fault-count reset-mesh-gateway-state-fault-count!)

(import (only-in :clan/poo/object .def .@)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/profiles/config/dynamical-stability
                 dynamical-stability-desc?
                 dynamical-stability-desc-enabled
                 dynamical-stability-desc-auto-enable-abliterated)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-abliterated?)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-predicate!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec)

(def *mesh-gateway-state-fault-count* (make-atomic-fxbox 0))
(def (mesh-gateway-state-fault-count) (atomic-fxbox-ref *mesh-gateway-state-fault-count* (memory-order acquire)))
(def (reset-mesh-gateway-state-fault-count!) (atomic-fxbox-set! *mesh-gateway-state-fault-count* 0 (memory-order release)) (void))
(def (%mesh-gateway-state-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-gateway-state-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def +mesh-gateway-phase-idle+     0)
(def +mesh-gateway-phase-starting+ 1)
(def +mesh-gateway-phase-running+  2)
(def +mesh-gateway-phase-stopping+ 3)
(def +mesh-gateway-phase-closed+   4)

;; Immutable tear-free snapshot of gateway telemetry metrics (dynamic per-model counts).
(defstruct mesh-gateway-stats-snap
  (total-requests
   total-tokens
   endo-invocations
   endo-early-exits
   endo-escalations
   model-reloads
   served-qwen
   served-gemma
   served-by-model
   peak-phys-mb
   peak-mtl-mb
   min-headroom-mb
   last-resident-mb
   anon-slab-bytes
   total-nan-inf
   neon-lm-head-used
   last-endo-us)
  transparent: #t)

;; Native `:std/sync/atomic` + `:std/sync/completion` controller bound to a gateway.
(defstruct mesh-gateway-ctrl
  (phase-ab
   max-conns
   active-conns-ab
   rejected-conns-ab
   gpu-lock-acquires-ab
   gpu-lock-faults-ab
   gpu-lock-inflight-ab
   sse-offlock-chunks-ab
   lifecycle-epoch-ab
   close-count-ab
   active-models-ab
   dynamic-config-ab
   dynamic-config-gen-af
   dynamic-config-syncs-af
   stability-bridge-ab
   stability-enabled-ab
   stability-config-gen-af
   stats-snap-ab
   stats-publish-mtx
   drain-comp-ab)
  transparent: #t)

(def (new-mesh-gateway-ctrl
       max-conns:        (max-conns +mesh-gateway-default-max-conns+)
       active-models:    (active-models '())
       init-phys-mb:     (init-phys 0)
       init-mtl-mb:      (init-mtl 0)
       init-headroom-mb: (init-hr 0)
       init-resident-mb: (init-res 0))
  (let* ((cap (if (and (fixnum? max-conns) (fx> max-conns 0))
                max-conns
                +mesh-gateway-default-max-conns+))
         (models (if (list? active-models) active-models '()))
         (snap (make-mesh-gateway-stats-snap
                 0 0 0 0 0 0 0 0 '()
                 init-phys init-mtl init-hr init-res
                 0 0 0 0)))
    (make-mesh-gateway-ctrl
      (make-atomic-fxbox +mesh-gateway-phase-idle+)
      cap
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      (make-atomic-fxbox 0)
      (make-atomic-box models)
      (make-atomic-box #f)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-fxbox 0)
      (make-atomic-box snap)
      (make-completion-fifo-gate 'mesh-gateway-stats-publish)
      (make-atomic-box #f))))

;; Profile-configured active model catalog accessors (wait-free atomic reads).
(def (mesh-gateway-active-models ctrl)
  (atomic-box-ref (mesh-gateway-ctrl-active-models-ab ctrl)))

(def (mesh-gateway-set-active-models! ctrl models)
  (atomic-box-set! (mesh-gateway-ctrl-active-models-ab ctrl)
                   (if (list? models) models '())))

(def (mesh-gateway-dynamic-config ctrl)
  (atomic-box-ref (mesh-gateway-ctrl-dynamic-config-ab ctrl) (memory-order acquire)))

(def (mesh-gateway-dynamic-config-gen ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-dynamic-config-gen-af ctrl) (memory-order acquire)))

(def (mesh-gateway-dynamic-config-syncs ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-dynamic-config-syncs-af ctrl) (memory-order acquire)))

(def (mesh-gateway-stability-bridge ctrl)
  (atomic-box-ref (mesh-gateway-ctrl-stability-bridge-ab ctrl) (memory-order acquire)))

(def (mesh-gateway-stability-enabled? ctrl) => :boolean
  (and (atomic-box-ref (mesh-gateway-ctrl-stability-enabled-ab ctrl) (memory-order acquire))
       ((.@ (.@ IdwrMeshGatewayFeatures. dynamical-stability) bridge?) (mesh-gateway-stability-bridge ctrl))
       #t))

(def (mesh-gateway-stability-config-gen ctrl) => :fixnum
  (atomic-fxbox-ref (mesh-gateway-ctrl-stability-config-gen-af ctrl) (memory-order acquire)))

(def (mesh-gateway-attach-stability-bridge! ctrl br (enabled? #t)) => :boolean
  (if (not ((.@ (.@ IdwrMeshGatewayFeatures. dynamical-stability) bridge?) br))
    #f
    (begin
      (atomic-box-set! (mesh-gateway-ctrl-stability-bridge-ab ctrl) br (memory-order release))
      (atomic-box-set! (mesh-gateway-ctrl-stability-enabled-ab ctrl) (and enabled? #t) (memory-order release))
      #t)))

;; Sync opt-in `'dynamical-stability` domain from attached `dynamic-config-runtime` (`ADS-8`).
(def (mesh-gateway-sync-stability-config! ctrl) => :boolean
  (let ((rt (mesh-gateway-dynamic-config ctrl))
        (gr (.@ IdwrMeshGatewayFeatures. governed-reload))
        (ds (.@ IdwrMeshGatewayFeatures. dynamical-stability)))
    (if (not (and ((.@ gr dynamic-config-runtime?) rt)
                  (memq 'dynamical-stability ((.@ gr dynamic-config-domain-ids) rt))))
      #f
      (let ((cur-gen ((.@ gr dynamic-config-active-gen) rt 'dynamical-stability))
            (old-gen (mesh-gateway-stability-config-gen ctrl)))
        (if (fx<= cur-gen old-gen)
          #f
          (and (with-completion-fifo-gate (mesh-gateway-ctrl-stats-publish-mtx ctrl)
                 (let* ((rt2      (mesh-gateway-dynamic-config ctrl))
                        (cur-gen2 (if (and ((.@ gr dynamic-config-runtime?) rt2)
                                           (memq 'dynamical-stability ((.@ gr dynamic-config-domain-ids) rt2)))
                                    ((.@ gr dynamic-config-active-gen) rt2 'dynamical-stability)
                                    -1))
                        (old-gen2 (mesh-gateway-stability-config-gen ctrl)))
                   (if (or (not ((.@ gr dynamic-config-runtime?) rt2)) (fx<= cur-gen2 old-gen2))
                     #f
                     (let ((desc ((.@ gr dynamic-config-active-desc) rt2 'dynamical-stability)))
                       (when (dynamical-stability-desc? desc)
                         (let* ((auto-ab? (and (dynamical-stability-desc-auto-enable-abliterated desc)
                                               (let lp ((ms (mesh-gateway-active-models ctrl)))
                                                 (and (pair? ms)
                                                      (let* ((pid (mesh-gateway-model-spec-profile-id (car ms)))
                                                             (prf (and (symbol? pid) (resolve-model-profile pid))))
                                                        (or (model-profile-abliterated? prf)
                                                            (lp (cdr ms))))))))
                                (en? (or (dynamical-stability-desc-enabled desc) auto-ab?)))
                           (if en?
                             (let ((br (or (mesh-gateway-stability-bridge ctrl)
                                           ((.@ ds create)))))
                               (when ((.@ ds sync-config-desc!) br desc)
                                 (atomic-box-set! (mesh-gateway-ctrl-stability-bridge-ab ctrl) br (memory-order release))
                                 (atomic-box-set! (mesh-gateway-ctrl-stability-enabled-ab ctrl) #t (memory-order release))))
                             (atomic-box-set! (mesh-gateway-ctrl-stability-enabled-ab ctrl) #f (memory-order release)))))
                       (atomic-fxbox-set! (mesh-gateway-ctrl-stability-config-gen-af ctrl) cur-gen2 (memory-order release))
                       #t))))
               #t))))))

;; Serialized monotonic generation check: refreshes active model catalog & opt-in
;; `dynamical-stability` domain whenever their generations strictly advance.
(def (mesh-gateway-sync-dynamic-config! ctrl (path-bindings '())) => :boolean
  (let* ((stab-synced? (mesh-gateway-sync-stability-config! ctrl))
         (rt (mesh-gateway-dynamic-config ctrl))
         (gr (.@ IdwrMeshGatewayFeatures. governed-reload))
         (models-synced?
           (if (not ((.@ gr dynamic-config-runtime?) rt))
             #f
             (let ((cur-gen ((.@ gr dynamic-config-active-gen) rt 'models))
                   (old-gen (mesh-gateway-dynamic-config-gen ctrl)))
               (if (fx<= cur-gen old-gen)
                 #f
                 (and (with-completion-fifo-gate (mesh-gateway-ctrl-stats-publish-mtx ctrl)
                        (let* ((rt2      (mesh-gateway-dynamic-config ctrl))
                               (cur-gen2 (if ((.@ gr dynamic-config-runtime?) rt2)
                                           ((.@ gr dynamic-config-active-gen) rt2 'models)
                                           -1))
                               (old-gen2 (mesh-gateway-dynamic-config-gen ctrl)))
                          (if (or (not ((.@ gr dynamic-config-runtime?) rt2)) (fx<= cur-gen2 old-gen2))
                            #f
                            (let ((next-models (mesh-gateway-models-from-dynamic-config
                                                 rt2 path-bindings (mesh-gateway-active-models ctrl))))
                              (if (pair? next-models)
                                (begin
                                  (mesh-gateway-set-active-models! ctrl next-models)
                                  (atomic-fxbox-set! (mesh-gateway-ctrl-dynamic-config-gen-af ctrl) cur-gen2 (memory-order release))
                                  (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-dynamic-config-syncs-af ctrl) 1 (memory-order relaxed))
                                  #t)
                                #f)))))
                      #t))))))
    (or models-synced? stab-synced?)))

(def (mesh-gateway-attach-dynamic-config! ctrl rt (path-bindings '())) => :boolean
  (if (not ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) dynamic-config-runtime?) rt))
    #f
    (begin
      (atomic-box-set! (mesh-gateway-ctrl-dynamic-config-ab ctrl) rt (memory-order release))
      (atomic-fxbox-set! (mesh-gateway-ctrl-dynamic-config-gen-af ctrl) -1 (memory-order release))
      (atomic-fxbox-set! (mesh-gateway-ctrl-stability-config-gen-af ctrl) -1 (memory-order release))
      (mesh-gateway-sync-dynamic-config! ctrl path-bindings))))

(def (mesh-gateway-default-model-id ctrl)
  (let ((ms (mesh-gateway-active-models ctrl)))
    (if (pair? ms)
      (mesh-gateway-model-spec-id (car ms))
      #f)))

(def (%str-ci-eq? a b) => :boolean
  (if (and (string? a) (string? b)
           (string=? (string-downcase a) (string-downcase b)))
    #t
    #f))

(def (%str-ci-contains? hay needle) => :boolean
  (if (and (string? hay) (string? needle) (fx> (string-length needle) 0))
    (let* ((h (string-downcase hay))
           (n (string-downcase needle))
           (hl (string-length h))
           (nl (string-length n)))
      (if (fx> nl hl)
        #f
        (if (let lp ((i 0))
              (if (fx> (fx+ i nl) hl)
                #f
                (if (string=? (substring h i (fx+ i nl)) n)
                  #t
                  (lp (fx+ i 1)))))
          #t
          #f)))
    #f))

(def (mesh-gateway-find-model-spec ctrl model-str)
  (let ((ms (mesh-gateway-active-models ctrl)))
    (if (null? ms)
      #f
      (or (and (string? model-str)
               (let lp ((xs ms))
                 (cond
                  ((null? xs) #f)
                  ((or (%str-ci-eq? (mesh-gateway-model-spec-id (car xs)) model-str)
                       (%str-ci-eq? (mesh-gateway-model-spec-profile-id (car xs)) model-str)
                       (%str-ci-eq? (mesh-gateway-model-spec-family (car xs)) model-str))
                   (car xs))
                  (else (lp (cdr xs))))))
          (and (string? model-str)
               (let lp ((xs ms))
                 (cond
                  ((null? xs) #f)
                  ((or (%str-ci-contains? (mesh-gateway-model-spec-id (car xs)) model-str)
                       (%str-ci-contains? model-str (mesh-gateway-model-spec-family (car xs)))
                       (%str-ci-contains? (mesh-gateway-model-spec-label (car xs)) model-str))
                   (car xs))
                  (else (lp (cdr xs))))))
          (car ms)))))

;; Wait-free atomic readers
(def (mesh-gateway-phase ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-phase-ab ctrl)))

(def (mesh-gateway-closed? ctrl) => :boolean
  (fx= (atomic-fxbox-ref (mesh-gateway-ctrl-phase-ab ctrl))
       +mesh-gateway-phase-closed+))

(def (mesh-gateway-max-conns ctrl)
  (mesh-gateway-ctrl-max-conns ctrl))

(def (mesh-gateway-active-conns ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-active-conns-ab ctrl)))

(def (mesh-gateway-rejected-conns ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-rejected-conns-ab ctrl)))

(def (mesh-gateway-gpu-lock-acquires ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-gpu-lock-acquires-ab ctrl)))

(def (mesh-gateway-gpu-lock-faults ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-gpu-lock-faults-ab ctrl)))

(def (mesh-gateway-gpu-lock-inflight ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-gpu-lock-inflight-ab ctrl)))

(def (mesh-gateway-sse-offlock-chunks ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-sse-offlock-chunks-ab ctrl)))

(def (mesh-gateway-lifecycle-epoch ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-lifecycle-epoch-ab ctrl)))

(def (mesh-gateway-close-count ctrl)
  (atomic-fxbox-ref (mesh-gateway-ctrl-close-count-ab ctrl)))

;; ============================================================================
;; Four-State Atomic CAS HTTP & Terminal Close Lifecycle
;; ============================================================================

(def (mesh-gateway-try-begin-start! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (if (fx= (atomic-fxbox-compare-and-swap!
               ab +mesh-gateway-phase-idle+ +mesh-gateway-phase-starting+)
             +mesh-gateway-phase-idle+)
      (begin
        (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-lifecycle-epoch-ab ctrl) 1)
        #t)
      #f)))

(def (mesh-gateway-finish-start! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (if (fx= (atomic-fxbox-compare-and-swap!
               ab +mesh-gateway-phase-starting+ +mesh-gateway-phase-running+)
             +mesh-gateway-phase-starting+)
      (begin
        (atomic-box-set! (mesh-gateway-ctrl-drain-comp-ab ctrl) #f)
        #t)
      #f)))

(def (mesh-gateway-abort-start! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (fx= (atomic-fxbox-compare-and-swap!
           ab +mesh-gateway-phase-starting+ +mesh-gateway-phase-idle+)
         +mesh-gateway-phase-starting+)))

(def (mesh-gateway-try-begin-stop! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (if (fx= (atomic-fxbox-compare-and-swap!
               ab +mesh-gateway-phase-running+ +mesh-gateway-phase-stopping+)
             +mesh-gateway-phase-running+)
      (begin
        (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-lifecycle-epoch-ab ctrl) 1)
        (let ((comp (make-completion)))
          (atomic-box-set! (mesh-gateway-ctrl-drain-comp-ab ctrl) comp)
          (when (fx= (mesh-gateway-active-conns ctrl) 0)
            (with-exception-catcher %mesh-gateway-state-record-fault-false!
              (lambda () (completion-post! comp #t)))))
        #t)
      #f)))

(def (mesh-gateway-finish-stop! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (fx= (atomic-fxbox-compare-and-swap!
           ab +mesh-gateway-phase-stopping+ +mesh-gateway-phase-idle+)
         +mesh-gateway-phase-stopping+)))

;; Exact-once atomic CAS transition from any non-closed phase to terminal closed.
(def (mesh-gateway-try-begin-close! ctrl) => :boolean
  (let ((ab (mesh-gateway-ctrl-phase-ab ctrl)))
    (if (let lp ()
          (let ((cur (atomic-fxbox-ref ab)))
            (if (fx= cur +mesh-gateway-phase-closed+)
              #f
              (if (fx= (atomic-fxbox-compare-and-swap! ab cur +mesh-gateway-phase-closed+) cur)
                (begin
                  (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-close-count-ab ctrl) 1)
                  (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-lifecycle-epoch-ab ctrl) 1)
                  (let ((comp (make-completion)))
                    (atomic-box-set! (mesh-gateway-ctrl-drain-comp-ab ctrl) comp)
                    (when (fx= (mesh-gateway-active-conns ctrl) 0)
                      (with-exception-catcher %mesh-gateway-state-record-fault-false!
                        (lambda () (completion-post! comp #t)))))
                  #t)
                (lp)))))
      #t
      #f)))

;; ============================================================================
;; Wait-Free Bounded Connection Admission & Saturating Floor-at-Zero Decrement
;; ============================================================================

(def (mesh-gateway-try-enter-conn! ctrl) => :boolean
  (let ((pab (mesh-gateway-ctrl-phase-ab ctrl))
        (aab (mesh-gateway-ctrl-active-conns-ab ctrl))
        (cap (mesh-gateway-ctrl-max-conns ctrl)))
    (if (let lp ()
          (if (not (fx= (atomic-fxbox-ref pab) +mesh-gateway-phase-running+))
            (begin
              (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-rejected-conns-ab ctrl) 1)
              #f)
            (let ((cur (atomic-fxbox-ref aab)))
              (if (fx>= cur cap)
                (begin
                  (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-rejected-conns-ab ctrl) 1)
                  #f)
                (if (fx= (atomic-fxbox-compare-and-swap! aab cur (fx+ cur 1)) cur)
                  ;; Re-verify phase after reservation so stopping/closed never accepts new handlers.
                  (if (fx= (atomic-fxbox-ref pab) +mesh-gateway-phase-running+)
                    #t
                    (begin
                      (mesh-gateway-leave-conn! ctrl)
                      (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-rejected-conns-ab ctrl) 1)
                      #f))
                  (lp))))))
      #t
      #f)))

(def (mesh-gateway-leave-conn! ctrl)
  (let ((aab (mesh-gateway-ctrl-active-conns-ab ctrl)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref aab)))
        (if (fx<= cur 0)
          0
          (let ((nxt (fx- cur 1)))
            (if (fx= (atomic-fxbox-compare-and-swap! aab cur nxt) cur)
              (begin
                (when (and (fx= nxt 0)
                           (fx>= (mesh-gateway-phase ctrl) +mesh-gateway-phase-stopping+))
                  (let ((comp (atomic-box-ref (mesh-gateway-ctrl-drain-comp-ab ctrl))))
                    (when comp
                      (with-exception-catcher %mesh-gateway-state-record-fault-false!
                        (lambda () (completion-post! comp #t))))))
                nxt)
              (lp))))))))

(def (mesh-gateway-wait-drain! ctrl (max-wait-ms 200)) => :boolean
  (if (fx= (mesh-gateway-active-conns ctrl) 0)
    #t
    (let ((latch (create-event-latch 'mesh-gateway-drain)))
      (event-latch-wait-predicate!
        latch
        (lambda () (fx= (mesh-gateway-active-conns ctrl) 0))
        (/ (exact->inexact (fxmax 1 max-wait-ms)) 1000.0)
        0.002))))

;; ============================================================================
;; Exception-Safe GPU/EMMU Mutex Acquisition via Native `:std/sync/mutex-guard`
;; ============================================================================

(def (mesh-gateway-with-gpu-lock gw thunk)
  (let* ((mtx  (.@ gw gpu-mutex))
         (ctrl (.@ gw ctrl)))
    (with-completion-fifo-gate mtx
      (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-gpu-lock-acquires-ab ctrl) 1)
      (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-gpu-lock-inflight-ab ctrl) 1)
      (with-exception-catcher
        (lambda (e)
          (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-gpu-lock-faults-ab ctrl) 1)
          (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-gpu-lock-inflight-ab ctrl) -1)
          (raise e))
        (lambda ()
          (let ((res (thunk)))
            (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-gpu-lock-inflight-ab ctrl) -1)
            res))))))

(def (mesh-gateway-record-sse-offlock-chunks! ctrl count)
  (when (and (fixnum? count) (fx> count 0))
    (atomic-fxbox-fetch-add! (mesh-gateway-ctrl-sse-offlock-chunks-ab ctrl) count)))

;; ============================================================================
;; Tear-Free Immutable Telemetry Snapshot Publication
;; ============================================================================

(def (mesh-gateway-stats-snapshot ctrl)
  (atomic-box-ref (mesh-gateway-ctrl-stats-snap-ab ctrl) (memory-order acquire)))

(def (%alist-inc-model alist model-id)
  (let lp ((xs alist) (acc '()) (found? #f))
    (cond
     ((null? xs)
      (reverse (if found? acc (cons (cons model-id 1) acc))))
     ((string=? (caar xs) model-id)
      (lp (cdr xs) (cons (cons model-id (+ (cdar xs) 1)) acc) #t))
     (else
      (lp (cdr xs) (cons (car xs) acc) found?)))))

(def (%models-total-gb active-models)
  (let lp ((ms active-models) (acc 0.0))
    (if (null? ms)
      (/ (round (* acc 100.0)) 100.0)
      (lp (cdr ms) (+ acc (mesh-gateway-model-spec-size-gb (car ms)))))))

(def (mesh-gateway-record-inference-stats!
       ctrl model-id-or-flag nemit early-exit? escalated?
       phys mtl hr resm anon-delta nan-delta neon-used? endo-us)
  (with-completion-fifo-gate (mesh-gateway-ctrl-stats-publish-mtx ctrl)
    (let* ((old    (atomic-box-ref (mesh-gateway-ctrl-stats-snap-ab ctrl)))
           (mid    (cond
                    ((string? model-id-or-flag) model-id-or-flag)
                    (model-id-or-flag "primary-model")
                    (else "secondary-model")))
           (is-qw? (if (boolean? model-id-or-flag)
                     model-id-or-flag
                     (%str-ci-contains? mid "qwen")))
           (tot    (+ (mesh-gateway-stats-snap-total-requests old) 1))
           (toks   (+ (mesh-gateway-stats-snap-total-tokens old) nemit))
           (einv   (+ (mesh-gateway-stats-snap-endo-invocations old) 1))
           (eext   (+ (mesh-gateway-stats-snap-endo-early-exits old) (if early-exit? 1 0)))
           (eesc   (+ (mesh-gateway-stats-snap-endo-escalations old) (if escalated? 1 0)))
           (reld   (mesh-gateway-stats-snap-model-reloads old))
           (sqw    (+ (mesh-gateway-stats-snap-served-qwen old) (if is-qw? 1 0)))
           (sgm    (+ (mesh-gateway-stats-snap-served-gemma old) (if is-qw? 0 1)))
           (by-mdl (%alist-inc-model (mesh-gateway-stats-snap-served-by-model old) mid))
           (pph    (max (mesh-gateway-stats-snap-peak-phys-mb old) phys))
           (pmt    (max (mesh-gateway-stats-snap-peak-mtl-mb old) mtl))
           (mhr    (let ((prev (mesh-gateway-stats-snap-min-headroom-mb old)))
                     (if (or (<= prev 0) (< hr prev)) hr prev)))
           (anon   (+ (mesh-gateway-stats-snap-anon-slab-bytes old) anon-delta))
           (ninf   (+ (mesh-gateway-stats-snap-total-nan-inf old) nan-delta))
           (neon   (if neon-used? 1 (mesh-gateway-stats-snap-neon-lm-head-used old)))
           (nxt    (make-mesh-gateway-stats-snap
                     tot toks einv eext eesc reld sqw sgm by-mdl
                     pph pmt mhr resm anon ninf neon endo-us)))
      ;; Atomically publish the consistent immutable snapshot as sole authority.
      (atomic-box-set! (mesh-gateway-ctrl-stats-snap-ab ctrl) nxt (memory-order release))
      nxt)))

(def (mesh-gateway-record-probe-stats! ctrl qwen-delta gemma-delta phys mtl hr resm nan-delta)
  (with-completion-fifo-gate (mesh-gateway-ctrl-stats-publish-mtx ctrl)
    (let* ((old  (atomic-box-ref (mesh-gateway-ctrl-stats-snap-ab ctrl) (memory-order acquire)))
           (sqw  (+ (mesh-gateway-stats-snap-served-qwen old) qwen-delta))
           (sgm  (+ (mesh-gateway-stats-snap-served-gemma old) gemma-delta))
           (pph  (max (mesh-gateway-stats-snap-peak-phys-mb old) phys))
           (pmt  (max (mesh-gateway-stats-snap-peak-mtl-mb old) mtl))
           (mhr  (let ((prev (mesh-gateway-stats-snap-min-headroom-mb old)))
                   (if (or (<= prev 0) (< hr prev)) hr prev)))
           (ninf (+ (mesh-gateway-stats-snap-total-nan-inf old) nan-delta))
           (nxt  (make-mesh-gateway-stats-snap
                   (mesh-gateway-stats-snap-total-requests old)
                   (mesh-gateway-stats-snap-total-tokens old)
                   (mesh-gateway-stats-snap-endo-invocations old)
                   (mesh-gateway-stats-snap-endo-early-exits old)
                   (mesh-gateway-stats-snap-endo-escalations old)
                   (mesh-gateway-stats-snap-model-reloads old)
                   sqw sgm
                   (mesh-gateway-stats-snap-served-by-model old)
                   pph pmt mhr resm
                   (mesh-gateway-stats-snap-anon-slab-bytes old)
                   ninf
                   (mesh-gateway-stats-snap-neon-lm-head-used old)
                   (mesh-gateway-stats-snap-last-endo-us old))))
      (atomic-box-set! (mesh-gateway-ctrl-stats-snap-ab ctrl) nxt (memory-order release))
      nxt)))

(def (mesh-gateway-sync-telemetry-alist ctrl)
  (let* ((snap   (mesh-gateway-stats-snapshot ctrl))
         (models (mesh-gateway-active-models ctrl))
         (sqw    (mesh-gateway-stats-snap-served-qwen snap))
         (sgm    (mesh-gateway-stats-snap-served-gemma snap))
         (by-mdl (mesh-gateway-stats-snap-served-by-model snap))
         (dm     (if (pair? by-mdl)
                   (length by-mdl)
                   (+ (if (> sqw 0) 1 0) (if (> sgm 0) 1 0)))))
    `((co-resident-models       . ,(length models))
      (co-resident-gb           . ,(%models-total-gb models))
      (configured-models        . ,(map mesh-gateway-model-spec-id models))
      (served-by-model          . ,by-mdl)
      (aux-router-ram-mb        . 0)
      (total-requests           . ,(mesh-gateway-stats-snap-total-requests snap))
      (total-tokens-streamed    . ,(mesh-gateway-stats-snap-total-tokens snap))
      (endo-gate-invocations    . ,(mesh-gateway-stats-snap-endo-invocations snap))
      (endo-early-exits         . ,(mesh-gateway-stats-snap-endo-early-exits snap))
      (endo-ood-escalations     . ,(mesh-gateway-stats-snap-endo-escalations snap))
      (model-reload-count       . ,(mesh-gateway-stats-snap-model-reloads snap))
      (served-qwen-count        . ,sqw)
      (served-gemma-count       . ,sgm)
      (distinct-models-served   . ,dm)
      (peak-phys-mb             . ,(mesh-gateway-stats-snap-peak-phys-mb snap))
      (peak-mtl-mb              . ,(mesh-gateway-stats-snap-peak-mtl-mb snap))
      (darwin-headroom-mb       . ,(mesh-gateway-stats-snap-min-headroom-mb snap))
      (last-resident-mb         . ,(mesh-gateway-stats-snap-last-resident-mb snap))
      (anon-slab-bytes          . ,(mesh-gateway-stats-snap-anon-slab-bytes snap))
      (total-nan-inf            . ,(mesh-gateway-stats-snap-total-nan-inf snap))
      (neon-lm-head-used        . ,(mesh-gateway-stats-snap-neon-lm-head-used snap))
      (last-endo-us             . ,(mesh-gateway-stats-snap-last-endo-us snap))
      (http-phase               . ,(mesh-gateway-phase ctrl))
      (lifecycle-epoch          . ,(mesh-gateway-lifecycle-epoch ctrl))
      (active-conns             . ,(mesh-gateway-active-conns ctrl))
      (rejected-conns           . ,(mesh-gateway-rejected-conns ctrl))
      (gpu-lock-acquires        . ,(mesh-gateway-gpu-lock-acquires ctrl))
      (gpu-lock-faults          . ,(mesh-gateway-gpu-lock-faults ctrl))
      (sse-offlock-chunks       . ,(mesh-gateway-sse-offlock-chunks ctrl))
      (dynamic-config-gen       . ,(mesh-gateway-dynamic-config-gen ctrl))
      (dynamic-config-syncs     . ,(mesh-gateway-dynamic-config-syncs ctrl))
      (stability-enabled        . ,(mesh-gateway-stability-enabled? ctrl))
      (stability-config-gen     . ,(mesh-gateway-stability-config-gen ctrl))
      ,@(let ((br (mesh-gateway-stability-bridge ctrl)))
          (if ((.@ (.@ IdwrMeshGatewayFeatures. dynamical-stability) bridge?) br)
            (let* ((st ((.@ (.@ IdwrMeshGatewayFeatures. dynamical-stability) stats) br))
                   (g  (lambda (k d) (let ((p (assq k st))) (if p (cdr p) d)))))
              `((stability-waves            . ,(g 'waves-observed 0))
                (stability-rollbacks        . ,(g 'rollbacks-count 0))
                (stability-span-masks       . ,(g 'span-masks-count 0))
                (stability-vetoed-drafts    . ,(g 'vetoed-drafts-count 0))
                (stability-config-rejects   . ,(g 'config-rejects-count 0))
                (stability-committed-egress . ,(g 'committed-egress 0))
                (stability-invariant-ok     . ,(g 'invariant-ok? #t))))
            '((stability-waves            . 0)
              (stability-rollbacks        . 0)
              (stability-span-masks       . 0)
              (stability-vetoed-drafts    . 0)
              (stability-config-rejects   . 0)
              (stability-committed-egress . 0)
              (stability-invariant-ok     . #t)))))))

;; Fault-isolated reverse-order cleanup for partial initialization or teardown.
;; `cleanups` is a list of zero-arg thunks pushed in open order (LIFO unwind).
(def (mesh-gateway-unwind-resources! cleanups)
  (let ((count 0))
    (for-each
      (lambda (thunk)
        (when (procedure? thunk)
          (with-exception-catcher %mesh-gateway-state-record-fault-false!
            (lambda ()
              (thunk)
              (set! count (fx+ count 1))))))
      cleanups)
    count))

(.def (UnifiedMeshServingGateway. self)
  engine-id: 'unified-8d-serving-gateway
  role:      'dual-model-42g-endogenous-8d-openai-sse-gateway)

;; Eagerly materialize prototype POO slots at module load time so concurrent
;; fan-out Actors never race on lazy slot computation.
(let ((_e (.@ UnifiedMeshServingGateway. engine-id))
      (_r (.@ UnifiedMeshServingGateway. role)))
  (void))
