;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production `kontinuum-serve` Native `:std/ensemble/network` Actor Listener
;;; (`server/actor-protocol/serve-ensemble.ss`):
;;;   - Optional dual-plane listener configured via environment variables:
;;;       * `KONTINUUM_ENSEMBLE_LISTEN`        (e.g., `127.0.0.1:0` or `0.0.0.0:9443`)
;;;       * `KONTINUUM_ENSEMBLE_KEYSTORE_DIR`  (persistent Ed25519 keystore path)
;;;       * `KONTINUUM_ENSEMBLE_UCAN_DB`       (UCAN SQLite capability store path)
;;;       * `KONTINUUM_ENSEMBLE_PASSPHRASE`    (optional keystore passphrase)
;;;       * `KONTINUUM_ENSEMBLE_ACTOR_NAME`    (optional, default `"kontinuum-engine"`)
;;;   - Shares the EXACT same single-writer `scheduler-loop!`, C11 COW KV Arena,
;;;     `ModelSpec` GPU/CPU engine, and `Audit0ULP`/`FastCommodity` custody as
;;;     the sealed 5-route OpenAI HTTP/1.1 + SSE server (`ProductionServeEnsembleDualPlane.lean`).
;;;   - Closes cleanly BEFORE `c-kont-arena-destroy` on `SIGTERM`/`SIGINT` with
;;;     zero polling sleeps and zero leaked COW slabs.

(import :std/actor
        :std/error
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-transport-string->address host-transport-address->string)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        :std/string/utf8
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-open-persistent-keystore
                 host-ensemble-keystore-list-keys
                 host-ensemble-keystore-close!
                 host-ensemble-open-capability-context
                 host-ensemble-capability-context-close!)
        (only-in :clan/poo/object .o .@ .call .mix .has? object?)
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/metrics-hooks
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/bridge
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-mesh-create)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 create-bucket-zero-gossip-state)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
                 staging-ensemble-wire-transport
                 staging-ensemble-wire-transport?
                 staging-ensemble-wire-transport-nm-scheduler
                 close-staging-ensemble-wire-transport!
                 staging-wire-transport-stats)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 still-telemetry-sink?
                 telemetry-sink-snapshot->alist)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
                 make-staging-transport-telemetry-sink
                 create-pd-staging-handoff-coordinator
                 pd-staging-handoff-coordinator-telemetry-sink)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/hardware-capability-probe
                 staging-hardware-capability?
                 open-staging-transport-from-probe
                 staging-hardware-capability-snapshot)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
                 staging-control-plane-registry?
                 create-staging-control-plane-for-transport
                 staging-control-plane-snapshot)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
                 staging-federation-session?
                 staging-federation-session-coordinator
                 create-staging-federation-session
                 federation-session-snapshot)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor
                 staging-control-actor?
                 spawn-staging-control-actor!
                 attach-staging-disconnect-failover-hook!
                 stop-staging-control-actor!
                 staging-control-actor-snapshot)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-gossip-cadence
                 staging-federation-cadence-state?
                 create-staging-federation-cadence-state
                 make-staging-federation-cadence-stage
                 staging-federation-cadence-snapshot)
        (only-in :tao3k/kontinuum/server/actor-protocol/cluster-placement
                 cluster-state?)
        (only-in :tao3k/kontinuum/server/actor-protocol/pd-handoff
                 cluster-register-staging-coordinator!
                 cluster-register-staging-federation-session!)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/cluster-staging-bridge
                 attach-cluster-staging-failover-bridge!)
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export serve-ensemble-handle
        make-serve-ensemble-handle
        serve-ensemble-handle?
        serve-ensemble-handle-did
        serve-ensemble-handle-listen-addr
        serve-ensemble-handle-ehost
        serve-ensemble-handle-strategy-inbox
        serve-ensemble-handle-staging-transport
        serve-ensemble-handle-staging-nm-scheduler
        serve-ensemble-handle-staging-hardware-probe
        serve-ensemble-handle-staging-control-plane
        serve-ensemble-handle-staging-federation-session
        serve-ensemble-handle-staging-control-actor
        serve-ensemble-handle-staging-federation-cadence
        parse-ensemble-listen-addr
        parse-ensemble-federated-peers-env
        attach-ensemble-federated-evolution!
        attach-serve-ensemble-staging-to-cluster!
        start-serve-ensemble-listener!
        stop-serve-ensemble-listener!
        serve-ensemble-teardown-fault-count
        reset-serve-ensemble-teardown-fault-count!)

(def %serve-ensemble-teardown-faults-b (make-atomic-fxbox 0))
(def %serve-ensemble-hardware-probe-ct (make-concurrent-table 32 eq? eq?-hash))
(def %serve-ensemble-control-plane-ct (make-concurrent-table 32 eq? eq?-hash))
(def %serve-ensemble-federation-session-ct (make-concurrent-table 32 eq? eq?-hash))
(def %serve-ensemble-control-actor-ct (make-concurrent-table 32 eq? eq?-hash))
(def %serve-ensemble-federation-cadence-ct (make-concurrent-table 32 eq? eq?-hash))

(def (serve-ensemble-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %serve-ensemble-teardown-faults-b (memory-order acquire)) :fixnum))

(def (reset-serve-ensemble-teardown-fault-count!) => :void
  (atomic-fxbox-set! %serve-ensemble-teardown-faults-b 0 (memory-order release))
  (void))

(def (%ensemble-teardown-step! (stage-label : :string) (thunk : :procedure)) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %serve-ensemble-teardown-faults-b 1 (memory-order acquire-release))
      (display (string-append "[serve-ensemble] teardown " stage-label " fault: "
                              (error-message e) "\n")
               (host-console-error-port)))
    thunk)
  (void))

(defstruct serve-ensemble-handle
  ((did            : :string)
   (listen-addr    : :string)
   (actor-name     : :string)
   (keystore       : :t)
   (cap-ctx        : :t)
   (ehost          : ensemble-actor-host)
   (engine-peer    : Peer)
   (strategy-inbox    : :t)
   (gossip-actor      : :t)
   (staging-transport : :t))
  final: #t)

(def (serve-ensemble-handle-staging-nm-scheduler (hdl : serve-ensemble-handle))
  (let ((tr (serve-ensemble-handle-staging-transport hdl)))
    (and (staging-ensemble-wire-transport? tr)
         (staging-ensemble-wire-transport-nm-scheduler (:- tr staging-ensemble-wire-transport)))))

(def (serve-ensemble-handle-staging-hardware-probe (hdl : serve-ensemble-handle))
  (concurrent-table-ref %serve-ensemble-hardware-probe-ct hdl #f))

(def (serve-ensemble-handle-staging-control-plane (hdl : serve-ensemble-handle))
  (concurrent-table-ref %serve-ensemble-control-plane-ct hdl #f))

(def (serve-ensemble-handle-staging-federation-session (hdl : serve-ensemble-handle))
  (concurrent-table-ref %serve-ensemble-federation-session-ct hdl #f))

(def (serve-ensemble-handle-staging-control-actor (hdl : serve-ensemble-handle))
  (concurrent-table-ref %serve-ensemble-control-actor-ct hdl #f))

(def (serve-ensemble-handle-staging-federation-cadence (hdl : serve-ensemble-handle))
  (concurrent-table-ref %serve-ensemble-federation-cadence-ct hdl #f))
(def (alist-get/se al k (defval 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (parse-ensemble-listen-addr (s : :string))
  (let ((has-scheme?
         (or (and (fx>= (string-length s) 6) (equal? (substring s 0 6) "inet4:"))
             (and (fx>= (string-length s) 6) (equal? (substring s 0 6) "inet6:"))
             (and (fx>= (string-length s) 5) (equal? (substring s 0 5) "unix:")))))
    (host-transport-string->address (if has-scheme? s (string-append "inet4:" s)))))

;; Start the native `:std/ensemble/network` `EngineActor` listener if
;; `KONTINUUM_ENSEMBLE_LISTEN` is configured. Returns `#f` when disabled.
(def (start-serve-ensemble-listener! (st : server-state))
  (let ((listen-str (host-env-get "KONTINUUM_ENSEMBLE_LISTEN" #f)))
    (if (not (and (string? listen-str) (fx> (string-length listen-str) 0)))
      #f
      (let* ((ks-dir (host-env-get "KONTINUUM_ENSEMBLE_KEYSTORE_DIR" #f))
             (ucan-db (host-env-get "KONTINUUM_ENSEMBLE_UCAN_DB" #f))
             (pass-str (or (host-env-get "KONTINUUM_ENSEMBLE_PASSPHRASE" #f)
                           "kontinuum-ensemble-default-pass"))
             (actor-name (or (host-env-get "KONTINUUM_ENSEMBLE_ACTOR_NAME" #f)
                             "kontinuum-engine")))
        (unless (and (string? ks-dir) (fx> (string-length ks-dir) 0)
                     (string? ucan-db) (fx> (string-length ucan-db) 0))
          (error "KONTINUUM_ENSEMBLE_LISTEN requires KONTINUUM_ENSEMBLE_KEYSTORE_DIR and KONTINUUM_ENSEMBLE_UCAN_DB"))
        (let* ((pass-u8 (string->utf8 pass-str))
               (ks (host-ensemble-open-persistent-keystore ks-dir pass-u8))
               (keys (host-ensemble-keystore-list-keys ks))
               (_ (unless (pair? keys)
                    (host-ensemble-keystore-close! ks)
                    (error "Ensemble keystore has no Ed25519 identity key" ks-dir)))
               (did (car keys))
               (cap (host-ensemble-open-capability-context ucan-db ks))
               (ehost (open-ensemble-actor-host did cap))
               (ahost (ensemble-host-actor-host ehost))
               (bound-addr (ensemble-host-listen! ehost (parse-ensemble-listen-addr listen-str)))
               (bound-str (host-transport-address->string bound-addr))
               (peer (start-engine-actor! st actor-host: ahost actor-name: actor-name
                                          rx-pool: (ensemble-host-rx-pool ehost)
                                          ensemble-host: ehost))
               (fed-enabled? #t)
               (sinbox (and fed-enabled? (new-federated-strategy-inbox did 5)))
               (gact   (and sinbox
                            (spawn-federated-strategy-gossip-actor!
                              ehost "fed-strategy-gossip" sinbox))))
          (let-values (((st-tr st-hw) (open-staging-transport-from-probe did fallback-host: ehost)))
            (let* ((st-cp  (and (staging-ensemble-wire-transport? st-tr)
                                (create-staging-control-plane-for-transport st-tr)))
                   (st-fs  (and (staging-ensemble-wire-transport? st-tr)
                                (staging-control-plane-registry? st-cp)
                                (create-staging-federation-session
                                  did
                                  (create-pd-staging-handoff-coordinator
                                    st-tr
                                    gossip-state: (create-bucket-zero-gossip-state 64 1)
                                    epistemic-mesh: (byzantine-mesh-create did 3 1 2048)
                                    telemetry-sink: (make-staging-transport-telemetry-sink))
                                  st-cp)))
                   (st-ca  (and (staging-federation-session? st-fs)
                                (spawn-staging-control-actor!
                                  ehost st-fs local-hw-cap: st-hw)))
                   (st-cad (and (staging-federation-session? st-fs)
                                (create-staging-federation-cadence-state
                                  ehost st-fs
                                  local-hw-cap: st-hw
                                  static-peers: (parse-ensemble-federated-peers-env))))
                   (hdl (make-serve-ensemble-handle did bound-str actor-name ks cap ehost peer sinbox gact st-tr)))
              (when (staging-hardware-capability? st-hw)
                (concurrent-table-set! %serve-ensemble-hardware-probe-ct hdl st-hw))
              (when (staging-control-plane-registry? st-cp)
                (concurrent-table-set! %serve-ensemble-control-plane-ct hdl st-cp))
              (when (staging-federation-session? st-fs)
                (concurrent-table-set! %serve-ensemble-federation-session-ct hdl st-fs))
              (when (staging-control-actor? st-ca)
                (concurrent-table-set! %serve-ensemble-control-actor-ct hdl st-ca)
                (attach-staging-disconnect-failover-hook! ehost st-ca))
              (when (staging-federation-cadence-state? st-cad)
                (concurrent-table-set! %serve-ensemble-federation-cadence-ct hdl st-cad))
              (when (and sinbox (current-cadence-orchestrator))
                (.call (current-cadence-orchestrator) .register-stage!
                       (.mix (.o name: 'federated-inbox-observer
                                 trigger-every: 0
                                 .snapshot: (lambda () (inbox-stats sinbox)))
                             CadenceStageProto.)))
              (when (and (staging-federation-cadence-state? st-cad) (current-cadence-orchestrator))
                (.call (current-cadence-orchestrator) .register-stage!
                       (make-staging-federation-cadence-stage st-cad)))
              (register-ensemble-health-provider!
                (lambda ()
                  (let ((est (ensemble-host-stats ehost)))
                    (hash ("enabled" #t)
                          ("protocol" proto:/kontinuum-engine)
                          ("did" did)
                          ("listen_addr" bound-str)
                          ("actor_name" actor-name)
                          ("connected_peers" (alist-get/se est 'connected-peers 0))
                          ("frames_sent" (alist-get/se est 'frames-sent 0))
                          ("frames_recv" (alist-get/se est 'frames-recv 0))
                          ("disconnect_wakeups" (alist-get/se est 'disconnect-wakeups 0))
                          ("federated_strategy_inbox" (if sinbox (inbox-stats sinbox) #f))
                          ("staging_transport"
                           (if (staging-ensemble-wire-transport? st-tr)
                             (append
                               (staging-wire-transport-stats st-tr)
                               (if (staging-hardware-capability? st-hw)
                                 `((hardware-probe . ,(staging-hardware-capability-snapshot st-hw)))
                                 '())
                               (if (staging-control-plane-registry? st-cp)
                                 `((control-plane . ,(staging-control-plane-snapshot st-cp)))
                                 '())
                               (if (staging-federation-session? st-fs)
                                 (let ((tsink (pd-staging-handoff-coordinator-telemetry-sink
                                                (staging-federation-session-coordinator st-fs))))
                                   (append
                                     `((federation-session . ,(federation-session-snapshot st-fs)))
                                     (if (still-telemetry-sink? tsink)
                                       `((telemetry . ,(telemetry-sink-snapshot->alist tsink)))
                                       '())))
                                 '())
                               (if (staging-control-actor? st-ca)
                                 `((control-actor . ,(staging-control-actor-snapshot st-ca)))
                                 '())
                               (if (staging-federation-cadence-state? st-cad)
                                 `((federation-cadence . ,(staging-federation-cadence-snapshot st-cad)))
                                 '()))
                             #f))))))
              hdl)))))))

;; Strict `SIGTERM` teardown ordering (`ProductionServeEnsembleDualPlane.lean` Thm 4):
;; stop gossip & EngineActor and close EnsembleActorHost/UCAN/Keystore BEFORE destroying C11 arena.
(def (stop-serve-ensemble-listener! hdl)
  => :void
  (register-ensemble-health-provider! #f)
  (when (serve-ensemble-handle? hdl)
    (using (h hdl :- serve-ensemble-handle)
      (when (current-cadence-orchestrator)
        (%ensemble-teardown-step! "unregister-cadence-stage"
          (lambda () (.call (current-cadence-orchestrator) .unregister-stage! 'federated-inbox-observer)))
        (%ensemble-teardown-step! "unregister-staging-cadence-stage"
          (lambda () (.call (current-cadence-orchestrator) .unregister-stage! 'staging-federation-cadence))))
      (when h.gossip-actor
        (%ensemble-teardown-step! "stop-gossip-actor"
          (lambda () (stop-federated-strategy-gossip-actor! h.gossip-actor))))
      (%ensemble-teardown-step! "stop-engine-actor"
        (lambda ()
          (engine-actor-call h.engine-peer 'stop timeout: 2.0)))
      (when (LocalActor? h.engine-peer)
        (%ensemble-teardown-step! "join-engine-actor"
          (lambda ()
            (host-thread-join! (LocalActor-thread h.engine-peer) 2.0))))
      (let ((st-ca (concurrent-table-ref %serve-ensemble-control-actor-ct hdl #f)))
        (when (staging-control-actor? st-ca)
          (%ensemble-teardown-step! "stop-staging-control-actor"
            (lambda () (stop-staging-control-actor! st-ca)))))
      (concurrent-table-delete! %serve-ensemble-federation-cadence-ct hdl)
      (concurrent-table-delete! %serve-ensemble-control-actor-ct hdl)
      (concurrent-table-delete! %serve-ensemble-federation-session-ct hdl)
      (concurrent-table-delete! %serve-ensemble-control-plane-ct hdl)
      (concurrent-table-delete! %serve-ensemble-hardware-probe-ct hdl)
      (%ensemble-teardown-step! "close-ensemble-host"
        (lambda () (ensemble-host-close! h.ehost)))
      (%ensemble-teardown-step! "close-capability-context"
        (lambda () (host-ensemble-capability-context-close! h.cap-ctx)))
      (%ensemble-teardown-step! "close-keystore"
        (lambda () (host-ensemble-keystore-close! h.keystore)))
      (when (staging-ensemble-wire-transport? h.staging-transport)
        (%ensemble-teardown-step! "close-staging-transport"
          (lambda () (close-staging-ensemble-wire-transport! h.staging-transport))))))
  (void))

(def (%trim-ws (s : :string)) => :string (str-trim s))

;; Parse optional comma-separated peer DIDs from `KONTINUUM_ENSEMBLE_FEDERATED_PEERS`.
(def (parse-ensemble-federated-peers-env (raw #f)) => :list
  (let ((s (or raw (host-env-get "KONTINUUM_ENSEMBLE_FEDERATED_PEERS" #f))))
    (if (not (and (string? s) (fx> (string-length s) 0)))
      '()
      (%dedup-peer-dids (map %trim-ws (string-split s #\,))))))

(def (%dedup-peer-dids (xs : :list)) => :list
  (let ((seen (make-hash-table)))
    (let lp ((rest xs) (acc '() :- :list))
      => :list
      (if (null? rest)
        (reverse acc)
        (let ((d (car rest)))
          (if (and (string? d) (fx> (string-length d) 0) (not (hash-key? seen d)))
            (begin (hash-put! seen d #t) (lp (cdr rest) (cons d acc)))
            (lp (cdr rest) acc)))))))

;; One-call MoE/Dense + Ensemble Federated Self-Evolution bootstrap:
;; Couples a live `serve-ensemble-handle`'s encrypted mTLS `ehost` & verified
;; `federated-strategy-inbox` directly onto ANY `CausalAscentGovernorProto.` or
;; standalone `self-evolution-controller` + `CadenceOrchestratorProto.`.
;; Dynamically discovers live connected mTLS peers on every broadcast (zero static config!).
(def (attach-ensemble-federated-evolution! (ens-hdl : serve-ensemble-handle)
                                           gov-or-ctrl
                                           (orch #f)
                                           (peer-dids : :list := '())
                                           (epoch-fn (lambda () 0))
                                           (gossip-every-events : :fixnum := 2)
                                           (regime-mem #f))
  => :boolean
  (let ((sinbox (serve-ensemble-handle-strategy-inbox ens-hdl))
        (ehost  (serve-ensemble-handle-ehost ens-hdl))
        (did    (serve-ensemble-handle-did ens-hdl)))
    (if (not (federated-strategy-inbox? sinbox))
      #f
      (let ((ctrl (if (self-evolution-controller? gov-or-ctrl)
                    gov-or-ctrl
                    (:- (.@ gov-or-ctrl evo-controller) self-evolution-controller)))
            (eff-orch (or orch (current-cadence-orchestrator)))
            (static-peers (if (pair? peer-dids) peer-dids (parse-ensemble-federated-peers-env)))
            (reg-fn (and regime-mem
                         (lambda () (hash-get (.call regime-mem .snapshot) "last_regime")))))
        (self-evolution-register-mutator!
          ctrl (make-federated-shadow-mutator sinbox epoch-fn 'federated-shadow-eval 4 16 50 regime-mem))
        (when eff-orch
          (unless (.call eff-orch .find-stage 'federated-inbox-observer)
            (.call eff-orch .register-stage!
                   (.mix (.o name: 'federated-inbox-observer
                             trigger-every: 0
                             .snapshot: (lambda () (inbox-stats sinbox)))
                         CadenceStageProto.)))
          (unless (.call eff-orch .find-stage 'federated-strategy-gossip)
            (let ((gstage
                   (make-federated-gossip-stage
                     ctrl did
                     (lambda (prop)
                       (let ((targets (%dedup-peer-dids
                                        (append static-peers
                                                (ensemble-host-connected-peer-dids ehost)))))
                         (when (pair? targets)
                           (publish-federated-strategy-over-mesh!
                             ehost targets "fed-strategy-gossip" prop))))
                     epoch-fn gossip-every-events 'federated-strategy-gossip #f reg-fn regime-mem 2)))
              (.call eff-orch .register-stage! gstage)
              (let ((evo-st (.call eff-orch .find-stage 'self-evolution)))
                (when (and (object? evo-st) (.has? evo-st .set-on-rollback!))
                  (.call evo-st .set-on-rollback!
                         (lambda (failed rsig)
                           (.call gstage .enqueue-negative-evidence! failed rsig 70 2))))))))
        #t))))

;; One-call production hookup coupling a live `serve-ensemble-handle`'s authenticated
;; `staging-federation-session`, `pd-staging-handoff-coordinator`, and `staging-control-actor`
;; directly onto a live `cluster-state` (P/D handoff + automatic disconnect failover).
(def (attach-serve-ensemble-staging-to-cluster! (ens-hdl : serve-ensemble-handle) cs) => :list
  (let* ((fs    (serve-ensemble-handle-staging-federation-session ens-hdl))
         (ca    (serve-ensemble-handle-staging-control-actor ens-hdl))
         (coord (and (staging-federation-session? fs)
                     (staging-federation-session-coordinator fs))))
    (if (not (cluster-state? cs))
      `((attached? . #f) (reason . invalid-cluster-state))
      (begin
        (when (staging-federation-session? fs)
          (cluster-register-staging-federation-session! cs fs))
        (when coord
          (cluster-register-staging-coordinator! cs coord))
        (let ((bridge-ok? (and (staging-control-actor? ca)
                               (attach-cluster-staging-failover-bridge!
                                 cs (serve-ensemble-handle-ehost ens-hdl) ca))))
          `((attached?           . ,(or (staging-federation-session? fs) (and bridge-ok? #t)))
            (federation-session? . ,(staging-federation-session? fs))
            (coordinator?        . ,(and coord #t))
            (failover-bridge?    . ,(and bridge-ok? #t))))))))
