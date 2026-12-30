;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/federated-boot
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Declarative POO Live
;;;            Federation Boot Preflight (`BFL-4`), Optional Zero-Overhead Peer
;;;            Attachment/Teardown, and `Std.Telemetry` Collector for `/metrics`
;;;            and `/health`.
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, `0` extra HTTP routes, `< 240 LOC`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        "./types.ss"
        "./objects.ss")

(export
  FederationBootConfigProto.
  (struct-out live-federation-boot-config)
  resolve-live-federation-boot-config
  default-l0-morphism-gateway-telemetry-sink
  L0MorphismGatewayTelemetryCollector.
  l0-morphism-gateway-sync-telemetry-sink!
  l0-morphism-gateway-metrics-hash
  boot-and-attach-live-federation-peer!
  detach-and-close-live-federation-peer!
  active-live-federation-peer)

(declare (block) (standard-bindings) (extended-bindings))

;; Canonical POO defaults for declarative live HTTP epistemic federation attachment.
(.def (FederationBootConfigProto. @ [])
  shm-path:          ""
  local-did:         "did:kontinuum:http-plane-primary"
  eps-hw-milli:      15
  cut-interval:      8
  tail-limit:        16
  lease-max-retries: 8
  vocab-digest:      248320)
(force-object FederationBootConfigProto.)

(defstruct live-federation-boot-config
  ((enabled?          : :boolean)
   (admitted?         : :boolean)
   (status-code       : :fixnum)   ; 0=reject, 1=admitted-disabled, 2=admitted-enabled
   (shm-path          : :string)
   (local-did         : :string)
   (eps-hw-milli      : :fixnum)
   (cut-interval      : :fixnum)
   (tail-limit        : :fixnum)
   (lease-max-retries : :fixnum)
   (vocab-digest      : :fixnum))
  id: tao3k/kontinuum/server/http-plane#live-federation-boot-config
  final: #t)

(def (%env-nonempty-str (env-fn : :procedure) (key : :string) (fallback : :string)) => :string
  (let ((v (env-fn key)))
    (if (and (string? v) (fx> (string-length (:- v :string)) 0))
      (:- v :string)
      fallback)))

(def (%env-int (env-fn : :procedure) (key : :string) (fallback : :fixnum)) => :fixnum
  (let ((v (env-fn key)))
    (if (and (string? v) (fx> (string-length (:- v :string)) 0))
      (let ((n (string->number (:- v :string))))
        (if (and (integer? n) (exact? n) (fixnum? n)) (:- n :fixnum) fallback))
      fallback)))

;; Resolve declarative POO live federation boot parameters and validate via Lean Law `BFL-4`.
(def (resolve-live-federation-boot-config
       env-lookup: (env-fn : :procedure := (lambda (k) (host-env-get k #f)))
       base-proto: (proto : :t := FederationBootConfigProto.)) => live-federation-boot-config
  (let* ((shm  (%env-nonempty-str env-fn "KONTINUUM_FEDERATION_SHM" (:- (.@ proto shm-path) :string)))
         (did  (%env-nonempty-str env-fn "KONTINUUM_FEDERATION_DID" (:- (.@ proto local-did) :string)))
         (eps  (%env-int env-fn "KONTINUUM_FEDERATION_EPS_HW_MILLI" (:- (.@ proto eps-hw-milli) :fixnum)))
         (ci   (%env-int env-fn "KONTINUUM_BUCKET3_CUT_INTERVAL" (:- (.@ proto cut-interval) :fixnum)))
         (tl   (%env-int env-fn "KONTINUUM_BUCKET3_TAIL_LIMIT" (:- (.@ proto tail-limit) :fixnum)))
         (lr   (%env-int env-fn "KONTINUUM_BUCKET3_LEASE_MAX_RETRIES" (:- (.@ proto lease-max-retries) :fixnum)))
         (vdig (%env-int env-fn "KONTINUUM_FEDERATION_VOCAB_DIGEST" (:- (.@ proto vocab-digest) :fixnum)))
         (has? (fx> (string-length shm) 0))
         (code (qsm.live-federation-boot-admitted has? ci tl eps lr)))
    (make-live-federation-boot-config
      (fx= code 2) (fx> code 0) code shm did eps ci tl lr vdig)))

;; ── Wait-Free `Std.Telemetry` Collector for `/metrics` & Prometheus Exposition ──

(def default-l0-morphism-gateway-telemetry-sink
  (make-still-telemetry-sink
    9 '(l0-morphism-gateway-hits
        l0-morphism-gateway-cache-hits
        l0-morphism-gateway-fresh-distills
        l0-morphism-gateway-gpu-wave-dispatches
        l0-morphism-gateway-epoch-fenced
        l0-morphism-gateway-federated-promoted
        l0-morphism-gateway-federated-rejected
        l0-morphism-gateway-federated-hits
        l0-morphism-gateway-tlb-entries)))

(.def (L0MorphismGatewayTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'http-l0-morphism-gateway-telemetry
  implementation-name: 'still-slab-backed-l0-morphism-gateway-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-l0-morphism-gateway-telemetry-sink)
(force-object L0MorphismGatewayTelemetryCollector.)

(def (%sync-slot-gauge! (slot : :fixnum) (val : :fixnum)) => :void
  (let-values (((_c cur _mx _lv)
                (telemetry-sink-read-slot default-l0-morphism-gateway-telemetry-sink slot)))
    (let ((diff (fx- val cur)))
      (when (fx> diff 0)
        (telemetry-sink-record-slot! default-l0-morphism-gateway-telemetry-sink slot diff))))
  (void))

(def (l0-morphism-gateway-sync-telemetry-sink! (gw-opt #f)) => :void
  (let* ((gw    (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
         (stats (l0-morphism-gateway-stats gw))
         (g     (lambda (k) (let ((p (assq k stats))) (if p (:- (cdr p) :fixnum) 0)))))
    (%sync-slot-gauge! 0 (g 'l0-hits))
    (%sync-slot-gauge! 1 (g 'l0-cache-hits))
    (%sync-slot-gauge! 2 (g 'l0-fresh-distills))
    (%sync-slot-gauge! 3 (g 'gpu-wave-dispatches))
    (%sync-slot-gauge! 4 (g 'epoch-fenced))
    (%sync-slot-gauge! 5 (g 'federated-promoted))
    (%sync-slot-gauge! 6 (g 'federated-rejected))
    (%sync-slot-gauge! 7 (g 'federated-hits))
    (%sync-slot-gauge! 8 (g 'tlb-entries))
    (void)))

(def (%alist->string-key-hash (al : :list))
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! h (symbol->string (car kv)) (cdr kv)))
      al)
    h))

;; JSON-serializable live metrics payload for `/metrics` and `/health`.
(def (l0-morphism-gateway-metrics-hash (gw-opt #f))
  (let* ((gw       (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
         (_sync    (l0-morphism-gateway-sync-telemetry-sink! gw))
         (stats    (l0-morphism-gateway-stats gw))
         (g        (lambda (k) (let ((p (assq k stats))) (if p (cdr p) 0))))
         (attached (atomic-box-ref (l0-morphism-gateway-attached-peer-box gw) (memory-order acquire)))
         (peer-obj (and (pair? attached) (efed.epistemic-federation-peer? (car attached)) (car attached))))
    (hash ("dred_epoch"           (g 'dred-epoch))
          ("plasticity_epoch"     (g 'plasticity-epoch))
          ("l0_hits"              (g 'l0-hits))
          ("l0_cache_hits"        (g 'l0-cache-hits))
          ("l0_fresh_distills"    (g 'l0-fresh-distills))
          ("gpu_wave_dispatches"  (g 'gpu-wave-dispatches))
          ("epoch_fenced"         (g 'epoch-fenced))
          ("federated_promoted"   (g 'federated-promoted))
          ("federated_rejected"   (g 'federated-rejected))
          ("federated_hits"       (g 'federated-hits))
          ("last_hit_ns"          (g 'last-hit-ns))
          ("tlb_entries"          (g 'tlb-entries))
          ("peer_attached"        (if peer-obj #t #f))
          ("peer_stats"           (if peer-obj
                                    (%alist->string-key-hash (efed.epistemic-federation-peer-stats peer-obj))
                                    #f)))))

;; ── Live Boot & Graceful Teardown of Optional `MAP_SHARED` Epistemic Federation Peer ──

(def %active-live-fed-peer-box (make-atomic-box #f))

(def (active-live-federation-peer)
  (atomic-box-ref %active-live-fed-peer-box (memory-order acquire)))

;; Boot and attach an optional `(actor-protocol +epistemic-federation)` peer onto `gw`.
;; When `KONTINUUM_FEDERATION_SHM` is unset (`status-code == 1`), returns `#f` immediately
;; with zero runtime overhead. When set with invalid bounds (`status-code == 0`), fails closed!
(def (boot-and-attach-live-federation-peer!
       env-lookup:     (env-fn : :procedure := (lambda (k) (host-env-get k #f)))
       vocab-digest:   (vdig-ov : :t := #f)
       recv-margin-fn: (rm-fn : :procedure := (lambda (_p _l) 0))
       gateway:        (gw-opt #f))
  (let ((cfg (resolve-live-federation-boot-config env-lookup: env-fn)))
    (unless (live-federation-boot-config-admitted? cfg)
      (error "Fail-closed BFL-4 invalid live federation boot configuration"
             (live-federation-boot-config-shm-path cfg)
             (live-federation-boot-config-cut-interval cfg)
             (live-federation-boot-config-tail-limit cfg)
             (live-federation-boot-config-eps-hw-milli cfg)
             (live-federation-boot-config-lease-max-retries cfg)))
    (if (not (live-federation-boot-config-enabled? cfg))
      #f
      (let* ((gw   (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
             (vdig (if (fixnum? vdig-ov) (:- vdig-ov :fixnum) (live-federation-boot-config-vocab-digest cfg)))
             (peer (efed.epistemic-federation-peer-create
                     (live-federation-boot-config-local-did cfg)
                     shm-path:     (live-federation-boot-config-shm-path cfg)
                     vocab-digest: vdig
                     eps-hw-milli: (live-federation-boot-config-eps-hw-milli cfg))))
        (l0-morphism-gateway-attach-federation-peer! gw peer rm-fn)
        (atomic-box-set! %active-live-fed-peer-box peer (memory-order release))
        peer))))

(def (detach-and-close-live-federation-peer! (gw-opt #f)) => :void
  (let ((gw   (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
        (peer (atomic-box-swap! %active-live-fed-peer-box #f (memory-order acquire-release))))
    (l0-morphism-gateway-attach-federation-peer! gw #f #f)
    (when (efed.epistemic-federation-peer? peer)
      (efed.epistemic-federation-peer-close! peer))
    (void)))
