;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/federated-boot
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Declarative POO Live
;;;            Federation Boot Preflight (`BFL-4`), Zero-Interference `Tier-1`
;;;            Admission (`CHF-2`), Live `Bucket-3` Cadence Health (`CHF-3`),
;;;            Cold-Expert Trim Telemetry (`CHF-1`), and `Std.Telemetry`
;;;            Collector for `/metrics` and `/health`.
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, `0` extra HTTP routes, `< 350 LOC`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-vm-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        "./types.ss"
        "./objects.ss")

(export
  FederationBootConfigProto.
  (struct-out live-federation-boot-config)
  resolve-live-federation-boot-config
  validate-live-federation-dry-run-boot!
  default-l0-morphism-gateway-telemetry-sink
  L0MorphismGatewayTelemetryCollector.
  l0-morphism-gateway-sync-telemetry-sink!
  l0-morphism-gateway-metrics-hash
  active-live-federation-peer
  active-live-bucket3-cadence-controller
  attach-live-bucket3-cadence-controller!
  active-live-cold-expert-trim-governor
  attach-live-cold-expert-trim-governor!
  active-remote-cold-expert-trim-snapshot
  update-remote-cold-expert-trim-snapshot!
  live-federation-uses-default-stub-verifier?
  mark-live-federation-verifier-upgraded!
  live-federation-eps-hw-milli
  l0-morphism-gateway-bucket3-cadence-healthy?
  make-daemon-guarded-tier1-margin-fn
  boot-and-attach-live-federation-peer!
  detach-and-close-live-federation-peer!)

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

;; Zero-GPU `--dry-run-boot` preflight validator enforcing `BFL-4` fail-closed.
(def (validate-live-federation-dry-run-boot!
       env-lookup: (env-fn : :procedure := (lambda (k) (host-env-get k #f)))
       err-port:   (err-p : :t := #f)) => :boolean
  (let ((cfg (resolve-live-federation-boot-config env-lookup: env-fn)))
    (if (live-federation-boot-config-admitted? cfg)
      #t
      (let ((p (or err-p (host-console-error-port))))
        (display "Fail-closed BFL-4 invalid live federation boot configuration: " p)
        (display (list 'shm (live-federation-boot-config-shm-path cfg)
                       'cut_interval (live-federation-boot-config-cut-interval cfg)
                       'tail_limit (live-federation-boot-config-tail-limit cfg)
                       'eps_hw_milli (live-federation-boot-config-eps-hw-milli cfg)
                       'lease_max_retries (live-federation-boot-config-lease-max-retries cfg)) p)
        (newline p)
        (force-output p)
        #f))))

;; ── Live Atomic Attachments (`peer`, `Bucket-3` cadence, `cold-expert-trim`) ──

(def %active-live-fed-peer-box    (make-atomic-box #f))
(def %active-live-b3-cadence-box  (make-atomic-box #f))
(def %active-live-cold-trim-box   (make-atomic-box #f))
(def %remote-cold-trim-snap-box   (make-atomic-box #f))
(def %live-fed-default-stub-box   (make-atomic-box #f))
(def %live-fed-eps-hw-box         (make-atomic-fxbox 15))

(def (active-live-federation-peer)
  (atomic-box-ref %active-live-fed-peer-box (memory-order acquire)))

(def (active-live-bucket3-cadence-controller)
  (atomic-box-ref %active-live-b3-cadence-box (memory-order acquire)))

(def (attach-live-bucket3-cadence-controller! ctrl) => :void
  (atomic-box-set!
    %active-live-b3-cadence-box
    (if (efed.epistemic-bucket3-cadence-controller? ctrl) ctrl #f)
    (memory-order release))
  (void))

(def (active-live-cold-expert-trim-governor)
  (atomic-box-ref %active-live-cold-trim-box (memory-order acquire)))

(def (attach-live-cold-expert-trim-governor! gov) => :void
  (atomic-box-set!
    %active-live-cold-trim-box
    (if (qsm.cold-expert-trim-governor? gov) gov #f)
    (memory-order release))
  (void))

(def (active-remote-cold-expert-trim-snapshot)
  (atomic-box-ref %remote-cold-trim-snap-box (memory-order acquire)))

(def (live-federation-uses-default-stub-verifier?) => :boolean
  (and (atomic-box-ref %live-fed-default-stub-box (memory-order acquire)) #t))

(def (mark-live-federation-verifier-upgraded!) => :void
  (atomic-box-set! %live-fed-default-stub-box #f (memory-order release))
  (void))

(def (live-federation-eps-hw-milli) => :fixnum
  (:- (atomic-fxbox-ref %live-fed-eps-hw-box (memory-order acquire)) :fixnum))

(def (%snap-fx obj (sym-k : :symbol) (str-k : :string) (defv : :fixnum)) => :fixnum
  (let ((v (cond ((hash-table? obj) (hash-ref obj str-k #f))
                 ((list? obj) (let ((p (assq sym-k obj))) (and p (cdr p))))
                 (else #f))))
    (if (fixnum? v) (:- v :fixnum) defv)))

(def (%snap-bool obj (sym-k : :symbol) (str-k : :string)) => :boolean
  (let ((v (cond ((hash-table? obj) (hash-ref obj str-k #f))
                 ((list? obj) (let ((p (assq sym-k obj))) (and p (cdr p))))
                 (else #f))))
    (and v #t)))

;; Lean Law `WTC-2`: Monotonically merge a worker-resident `cold_expert_trim`
;; telemetry snapshot (alist or JSON hash) into the `0-MB-GPU` coordinator cache.
(def (update-remote-cold-expert-trim-snapshot! snap-obj) => :boolean
  (if (not (or (hash-table? snap-obj) (and (pair? snap-obj) (pair? (car snap-obj)))))
    #f
    (let* ((prev   (active-remote-cold-expert-trim-snapshot))
           (pt     (if (list? prev) (%alist-fx prev 'trims-executed 0) 0))
           (pb     (if (list? prev) (%alist-fx prev 'bytes-advised-mib 0) 0))
           (ps     (if (list? prev) (%alist-fx prev 'spans-evicted 0) 0))
           (ct     (%snap-fx snap-obj 'trims-executed "trims_executed" 0))
           (ca     (%snap-fx snap-obj 'async-trims "async_trims" 0))
           (cs     (%snap-fx snap-obj 'sync-trims "sync_trims" 0))
           (cu     (%snap-fx snap-obj 'urgent-trims "urgent_trims" 0))
           (cb     (%snap-fx snap-obj 'bytes-advised-mib "bytes_advised_mib" 0))
           (csp    (%snap-fx snap-obj 'spans-evicted "spans_evicted" 0)))
      (if (not (qsm.worker-trim-snapshot-accept? pt pb ps ct ca cs cu cb csp))
        #f
        (begin
          (atomic-box-set!
            %remote-cold-trim-snap-box
            `((is-moe            . ,(%snap-bool snap-obj 'is-moe "is_moe"))
              (expert-span-count . ,(%snap-fx snap-obj 'expert-span-count "expert_span_count" 0))
              (stride-k          . ,(%snap-fx snap-obj 'stride-k "stride_k" 2))
              (has-async-actor   . ,(%snap-bool snap-obj 'has-async-actor "has_async_actor"))
              (trims-executed    . ,ct)
              (async-trims       . ,ca)
              (sync-trims        . ,cs)
              (urgent-trims      . ,cu)
              (spans-evicted     . ,csp)
              (bytes-advised-mib . ,cb)
              (source            . "worker-resident"))
            (memory-order release))
          #t)))))

(def (%alist-fx (al : :list) (k : :symbol) (defv : :fixnum)) => :fixnum
  (let ((p (assq k al)))
    (if (and p (fixnum? (cdr p))) (:- (cdr p) :fixnum) defv)))

;; Lean Law `CHF-3`: continuous runtime health invariant over active `Bucket-3` cadence.
;; Returns `#t` when no cadence controller is attached (disabled = vacuous healthy) or
;; when attached controller satisfies `bucket3-cadence-telemetry-healthy?`.
(def (l0-morphism-gateway-bucket3-cadence-healthy? (ctrl-opt #f)) => :boolean
  (let ((ctrl (if (efed.epistemic-bucket3-cadence-controller? ctrl-opt)
                ctrl-opt
                (active-live-bucket3-cadence-controller))))
    (if (not (efed.epistemic-bucket3-cadence-controller? ctrl))
      #t
      (let ((st (efed.bucket3-cadence-stats ctrl)))
        (qsm.bucket3-cadence-telemetry-healthy?
          (%alist-fx st 'cut-interval 0)
          (%alist-fx st 'tail-limit 0)
          (%alist-fx st 'tokens-since-cut 0)
          (%alist-fx st 'max-tail-observed 0))))))

;; ── Wait-Free `Std.Telemetry` Collector for `/metrics` & Prometheus Exposition ──

(def default-l0-morphism-gateway-telemetry-sink
  (make-still-telemetry-sink
    13 '(l0-morphism-gateway-hits
         l0-morphism-gateway-cache-hits
         l0-morphism-gateway-fresh-distills
         l0-morphism-gateway-gpu-wave-dispatches
         l0-morphism-gateway-epoch-fenced
         l0-morphism-gateway-federated-promoted
         l0-morphism-gateway-federated-rejected
         l0-morphism-gateway-federated-hits
         l0-morphism-gateway-tlb-entries
         l0-morphism-gateway-cold-expert-trims
         l0-morphism-gateway-cold-expert-bytes-advised-mib
         l0-morphism-gateway-bucket3-cuts-emitted
         l0-morphism-gateway-bucket3-max-tail-observed)))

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
  (let* ((gw     (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
         (stats  (l0-morphism-gateway-stats gw))
         (g      (lambda (k) (%alist-fx stats k 0)))
         (b3c    (active-live-bucket3-cadence-controller))
         (b3-st  (if (efed.epistemic-bucket3-cadence-controller? b3c) (efed.bucket3-cadence-stats b3c) '()))
         (trim   (active-live-cold-expert-trim-governor))
         (rtrim  (active-remote-cold-expert-trim-snapshot))
         (tr-st  (cond ((qsm.cold-expert-trim-governor? trim) (qsm.cold-expert-trim-governor-stats trim))
                       ((list? rtrim) rtrim)
                       (else '()))))
    (%sync-slot-gauge! 0 (g 'l0-hits))
    (%sync-slot-gauge! 1 (g 'l0-cache-hits))
    (%sync-slot-gauge! 2 (g 'l0-fresh-distills))
    (%sync-slot-gauge! 3 (g 'gpu-wave-dispatches))
    (%sync-slot-gauge! 4 (g 'epoch-fenced))
    (%sync-slot-gauge! 5 (g 'federated-promoted))
    (%sync-slot-gauge! 6 (g 'federated-rejected))
    (%sync-slot-gauge! 7 (g 'federated-hits))
    (%sync-slot-gauge! 8 (g 'tlb-entries))
    (%sync-slot-gauge! 9 (%alist-fx tr-st 'trims-executed 0))
    (%sync-slot-gauge! 10 (%alist-fx tr-st 'bytes-advised-mib 0))
    (%sync-slot-gauge! 11 (%alist-fx b3-st 'cuts-emitted 0))
    (%sync-slot-gauge! 12 (%alist-fx b3-st 'max-tail-observed 0))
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
         (peer-obj (and (pair? attached) (efed.epistemic-federation-peer? (car attached)) (car attached)))
         (b3c      (active-live-bucket3-cadence-controller))
         (trim     (active-live-cold-expert-trim-governor))
         (rtrim    (active-remote-cold-expert-trim-snapshot))
         (tr-hash  (cond ((qsm.cold-expert-trim-governor? trim)
                          (%alist->string-key-hash (qsm.cold-expert-trim-governor-stats trim)))
                         ((list? rtrim)
                          (%alist->string-key-hash rtrim))
                         (else #f))))
    (hash ("dred_epoch"              (g 'dred-epoch))
          ("plasticity_epoch"        (g 'plasticity-epoch))
          ("l0_hits"                 (g 'l0-hits))
          ("l0_cache_hits"           (g 'l0-cache-hits))
          ("l0_fresh_distills"       (g 'l0-fresh-distills))
          ("gpu_wave_dispatches"     (g 'gpu-wave-dispatches))
          ("epoch_fenced"            (g 'epoch-fenced))
          ("federated_promoted"      (g 'federated-promoted))
          ("federated_rejected"      (g 'federated-rejected))
          ("federated_hits"          (g 'federated-hits))
          ("last_hit_ns"             (g 'last-hit-ns))
          ("tlb_entries"             (g 'tlb-entries))
          ("peer_attached"           (if peer-obj #t #f))
          ("peer_stats"              (if peer-obj
                                       (%alist->string-key-hash (efed.epistemic-federation-peer-stats peer-obj))
                                       #f))
          ("bucket3_cadence"         (if (efed.epistemic-bucket3-cadence-controller? b3c)
                                       (%alist->string-key-hash (efed.bucket3-cadence-stats b3c))
                                       #f))
          ("bucket3_cadence_healthy" (l0-morphism-gateway-bucket3-cadence-healthy? b3c))
          ("cold_expert_trim"        tr-hash))))

;; ── Zero-Interference `CHF-2` Daemon `Tier-1` Margin Callback Factory ──

;; Wraps an optional `Tier-1` GPU margin probe in Lean Law `CHF-2` (`daemon-tier1-verify-admission`).
;; Whenever the daemon is shutting down, under VM pressure (`> 0`), serving active user
;; requests (`> max-bg-active`), or executing inflight GPU waves (`> 0`), returns `0`
;; immediately (`0` GPU interference -> `Tier-0` Ascent proofs continue promoting at `0` GPU!).
(def (make-daemon-guarded-tier1-margin-fn
       tier1-probe-fn:  (probe-fn : :t := #f)
       shutting-down-fn: (sd-fn : :procedure := (lambda () #f))
       vm-pressure-fn:   (pr-fn : :procedure := (lambda () (:- (host-hw-vm-pressure-level) :fixnum)))
       active-reqs-fn:   (ar-fn : :procedure := (lambda () 0))
       inflight-gpu-fn:  (ig-fn : :procedure := (lambda () 0))
       max-bg-active:    (max-bg : :fixnum := 0)) => :procedure
  (let ((enabled? (procedure? probe-fn)))
    (lambda (prompt-utf8 lemma-utf8)
      (let ((admit (qsm.daemon-tier1-verify-admission
                     (if (sd-fn) #t #f)
                     enabled?
                     (:- (pr-fn) :fixnum)
                     (:- (ar-fn) :fixnum)
                     max-bg
                     (:- (ig-fn) :fixnum))))
        (if (not (fx= admit 2))
          0
          (let ((res  (probe-fn prompt-utf8 lemma-utf8))
                (trim (active-live-cold-expert-trim-governor)))
            (when (qsm.cold-expert-trim-governor? trim)
              (qsm.cold-expert-trim-governor-after-harvest!
                trim verifies-added: 1 active-decode-wave?: #f))
            (if (qsm.cross-vocab-seq-verify-result? res)
              res
              (if (fixnum? res) (:- res :fixnum) 0))))))))

;; ── Live Boot & Graceful Teardown of Optional `MAP_SHARED` Epistemic Federation Peer ──

;; Boot and attach an optional `(actor-protocol +epistemic-federation)` peer + `Bucket-3`
;; cadence controller onto `gw`. When `KONTINUUM_FEDERATION_SHM` is unset (`status-code == 1`),
;; returns `#f` immediately with zero runtime overhead. Fails closed on invalid `BFL-4` bounds!
(def (boot-and-attach-live-federation-peer!
       env-lookup:     (env-fn : :procedure := (lambda (k) (host-env-get k #f)))
       vocab-digest:   (vdig-ov : :t := #f)
       recv-margin-fn: (rm-fn : :t := #f)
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
      (let* ((gw       (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
             (vdig     (if (fixnum? vdig-ov) (:- vdig-ov :fixnum) (live-federation-boot-config-vocab-digest cfg)))
             (custom?  (procedure? rm-fn))
             (eff-fn   (if custom? (:- rm-fn :procedure) (lambda (_p _l) 0)))
             (eps-hw   (live-federation-boot-config-eps-hw-milli cfg))
             (peer     (efed.epistemic-federation-peer-create
                         (live-federation-boot-config-local-did cfg)
                         shm-path:     (live-federation-boot-config-shm-path cfg)
                         vocab-digest: vdig
                         eps-hw-milli: eps-hw))
             (b3c      (efed.create-bucket3-cadence-controller
                         cut-interval: (live-federation-boot-config-cut-interval cfg)
                         tail-limit:   (live-federation-boot-config-tail-limit cfg))))
        (l0-morphism-gateway-attach-federation-peer! gw peer eff-fn)
        (attach-live-bucket3-cadence-controller! b3c)
        (atomic-box-set! %live-fed-default-stub-box (not custom?) (memory-order release))
        (atomic-fxbox-set! %live-fed-eps-hw-box eps-hw (memory-order release))
        (atomic-box-set! %active-live-fed-peer-box peer (memory-order release))
        peer))))

(def (detach-and-close-live-federation-peer! (gw-opt #f)) => :void
  (let ((gw   (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
        (peer (atomic-box-swap! %active-live-fed-peer-box #f (memory-order acquire-release))))
    (l0-morphism-gateway-attach-federation-peer! gw #f #f)
    (attach-live-bucket3-cadence-controller! #f)
    (attach-live-cold-expert-trim-governor! #f)
    (atomic-box-set! %remote-cold-trim-snap-box #f (memory-order release))
    (atomic-box-set! %live-fed-default-stub-box #f (memory-order release))
    (atomic-fxbox-set! %live-fed-eps-hw-box 15 (memory-order release))
    (when (efed.epistemic-federation-peer? peer)
      (efed.epistemic-federation-peer-close! peer))
    (void)))
