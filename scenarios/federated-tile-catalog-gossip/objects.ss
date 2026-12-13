;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Three-Node `serve-ensemble` Federated `tile-catalog` Capsule Gossip &
;;; Coupled Turn-Quiescent Admin Scenario Fixture
;;; (`scenarios/federated-tile-catalog-gossip/objects.ss`).
;;;
;;; Exercises a live 3-node cluster topology:
;;;   - Node-Alpha (`did:kontinuum:apple-node-alpha`, `macos-apple-pro`, `32,768 B` SRAM):
;;;     runs `Runtime.config` (`DefaultConfigInterface.`) with an explicit `UserCase`
;;;     lock (`zero-shift-factor = 1.2400`) and an active `<think>` + tool serving turn.
;;;   - Node-Beta (`did:kontinuum:apple-node-beta`, homogeneous `macos-apple-pro`, `32,768 B` SRAM):
;;;     crystallizes 3 Pareto operator families (`EpistemicSuperAttentionCrucible.`,
;;;     `RecurrentGdnCowStateCrucible.`, `FusedSparseMoeGateUpCrucible.`), persists a
;;;     sealed on-disk bundle, and broadcasts a dual-FNV-1a-sealed capsule (`12,850 bps`).
;;;   - Node-Gamma (`did:kontinuum:cuda-node-gamma`, heterogeneous `cuda-tensor`, `49,152 B` SRAM):
;;;     attempts to broadcast a valid CUDA capsule (`14,200 bps`) alongside SRAM-mismatch,
;;;     FNV-1a tamper, untrusted rogue-DID, Pareto-regression, and replay attacks.
;;;
;;; Proves `R2-2` homogeneous firewall, 5-backend `.emit-ast` shadow lowering,
;;; mid-turn zero-tear staging + quiescent promotion, `UserCase > Evolution`
;;; non-clobbering, loopback TCP HTTP/1.1 wire parity, and coupled rollback.

(import :std/encoding/json
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving
        "types.ss")

(export
  FederatedCatalogGossipReportContract
  run-federated-tile-catalog-gossip-fixture!
  federated-catalog-gossip-report->hash
  federated-catalog-gossip-report->json)

(def %fg-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%fg-json-decode (s : :string))
  (string->json s %fg-json-opts))

(def (%fg-tcp-post-json! (port : :fixnum) (path : :string) payload-ht)
  (let* ((body-s (json->string payload-ht))
         (body-b (string->bytes body-s))
         (req-s  (string-append
                   "POST " path " HTTP/1.1\r\n"
                   "Host: 127.0.0.1:" (number->string port) "\r\n"
                   "Content-Type: application/json\r\n"
                   "Content-Length: " (number->string (u8vector-length body-b)) "\r\n"
                   "Connection: close\r\n\r\n"))
         (req-b  (string->bytes req-s))
         (sock   (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (dynamic-wind
      void
      (lambda ()
        (write-subu8vector req-b 0 (u8vector-length req-b) sock)
        (write-subu8vector body-b 0 (u8vector-length body-b) sock)
        (force-output sock)
        (let* ((status-ln (read-line sock))
               (code      (let ((sp1 (let lp ((i 0) (n (string-length status-ln)))
                                       (cond ((fx>= i n) #f)
                                             ((char=? (string-ref status-ln i) #\space) i)
                                             (else (lp (fx+ i 1) n))))))
                            (or (and sp1 (string->number (substring status-ln (fx+ sp1 1) (fx+ sp1 4))))
                                500))))
          (let hdr-lp ()
            (let ((ln (read-line sock)))
              (when (and (string? ln) (> (string-length ln) 0) (not (string=? ln "\r")))
                (hdr-lp))))
          (let ((raw-body (read-line sock #f)))
            (values code (if (string? raw-body) (%fg-json-decode raw-body) (hash))))))
      (lambda ()
        (with-catch void (lambda () (close-port sock)))))))

(def (run-federated-tile-catalog-gossip-fixture!
       bundle-root:       (bundle-root "/tmp/kont-scenario-federated-gossip")
       actuator-mode:     (act-mode "mock")
       use-loopback-tcp?: (use-tcp? #t))
  (let* ((alpha-did   "did:kontinuum:apple-node-alpha")
         (beta-did    "did:kontinuum:apple-node-beta")
         (gamma-did   "did:kontinuum:cuda-node-gamma")
         (rogue-did   "did:kontinuum:rogue-mallory")
         (trusted     (list beta-did gamma-did))
         (eff-act     (if (and (string=? act-mode "hardware")
                               (fx= ((.@ LiveMetalTapeActuator. is-healthy)) 1))
                        LiveMetalTapeActuator.
                        (make-deterministic-mock-tape-actuator)))
         ;; 1. Node-Beta (`macos-apple-pro`, 32 KiB SRAM) crystallizes 3 Pareto operator families
         (beta-bdir   (path-expand "beta-apple-bundle" bundle-root))
         (adpt-sup    (run-crucible-platform-adaptation!
                        EpistemicSuperAttentionCrucible.
                        platform-spec: 'macos-apple-pro
                        actuator: eff-act warmup-iters: 0 timed-iters: 1))
         (adpt-gdn    (run-crucible-platform-adaptation!
                        RecurrentGdnCowStateCrucible.
                        platform-spec: (.@ adpt-sup adapted-machine)
                        actuator: eff-act warmup-iters: 0 timed-iters: 1))
         (adpt-moe    (run-crucible-platform-adaptation!
                        FusedSparseMoeGateUpCrucible.
                        platform-spec: (.@ adpt-gdn adapted-machine)
                        actuator: eff-act warmup-iters: 0 timed-iters: 1))
         (beta-bundle (persist-crystallized-catalog-bundle!
                        (list adpt-sup adpt-gdn adpt-moe) beta-bdir))
         ;; 2. Node-Gamma (`cuda-tensor`, 48 KiB SRAM) produces a validly sealed CUDA capsule
         (gamma-adpt  (run-crucible-platform-adaptation!
                        FusedRmsNormGemmCrucible.
                        platform-spec: 'cuda-tensor
                        actuator: (make-deterministic-mock-tape-actuator)
                        warmup-iters: 0 timed-iters: 1))
         (gamma-cap   (export-federated-tile-catalog-capsule
                        gamma-adpt
                        sender-did:         gamma-did
                        pareto-speedup-bps: 14200
                        epoch-id:           2))
         ;; 3. Node-Alpha boots `macos-apple-pro` + `Runtime.config` with `UserCase` lock `zero-shift-factor = 1.24`
         (alpha-rt    (make-dynamic-config-runtime DefaultConfigInterface.))
         (_lock-case  (let-values (((ok? _g _i)
                                    (dynamic-config-reload-case-json!
                                      alpha-rt 'tile-catalog
                                      (json->string (hash ("zero-shift-factor" 1.24))))))
                        (unless ok? (error "FederatedGossipFixture: failed to apply UserCase lock"))))
         (alpha-coord (make-quiescent-catalog-coordinator
                        initial-machine:       (load-machine-profile 'macos-apple-pro)
                        publish-process-wide?: #f))
         (alpha-inbox (make-federated-tile-catalog-inbox alpha-did 16))
         (beta-inbox  (make-federated-tile-catalog-inbox beta-did 16))
         ;; Wire Node-Beta `.publish-local-bundle!` directly to Node-Alpha's federated inbox!
         (beta-stage  (make-crucible-federated-gossip-stage
                        beta-inbox
                        coordinator: (make-quiescent-catalog-coordinator
                                       initial-machine: (.@ adpt-moe adapted-machine)
                                       publish-process-wide?: #f)
                        broadcast-fn: (lambda (cap)
                                        (federated-catalog-inbox-enqueue!
                                          alpha-inbox
                                          (federated-tile-catalog-capsule->json cap)))))
         (alpha-stage (make-crucible-federated-gossip-stage
                        alpha-inbox
                        coordinator:         alpha-coord
                        dynamic-config-rt:   alpha-rt
                        trusted-peer-dids:   trusted
                        initial-speedup-bps: 10000))
         (beta-cap    (.call beta-stage .publish-local-bundle! beta-bundle 12850))
         ;; Construct adversarial probe capsules
         (sram-bad-cap (export-federated-tile-catalog-capsule
                         beta-bundle
                         sender-did:         beta-did
                         pareto-speedup-bps: 13100
                         sram-ceiling-bytes: 49152))
         (rogue-cap    (export-federated-tile-catalog-capsule
                         beta-bundle
                         sender-did:         rogue-did
                         pareto-speedup-bps: 15000))
         (reg-cap      (export-federated-tile-catalog-capsule
                         beta-bundle
                         sender-did:         beta-did
                         pareto-speedup-bps: 9850))
         (tampered-ht  (let ((h (federated-tile-catalog-capsule->hash beta-cap)))
                         (hash-put! h "pareto_speedup_bps" 19999)
                         h))
         ;; Validly dual-FNV-1a-sealed homogeneous capsule carrying an oversized/illegal op spec -> Gate 5 block!
         (bad-spec-lst (list "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-mega\",\"prologue\":\"identity\",\"quant\":\"fp16\",\"epilogue\":\"swiglu\",\"profile\":\"mega-prefill-64\",\"overrides\":{\"bm\":64,\"bn\":128,\"bk\":512}}"))
         (bad-ck-lst   (list "deadbeef00005555"))
         (bad-bdig     (compute-federated-catalog-bundle-digest
                         'macos-apple-pro (.@ beta-cap dynamic-overlay-json)
                         (.@ beta-cap calibration-digest) bad-ck-lst bad-spec-lst))
         (bad-seal     (compute-federated-tile-catalog-capsule-seal
                         beta-did 'macos-apple-pro 32768 3 13400
                         (.@ beta-cap coalesced-narrow-factor)
                         (.@ beta-cap zero-shift-factor)
                         (.@ beta-cap fp32-epilogue-factor)
                         (.@ beta-cap dynamic-overlay-json)
                         (.@ beta-cap calibration-digest) bad-bdig
                         bad-ck-lst bad-spec-lst))
         (bad-ast-ht   (let ((h (federated-tile-catalog-capsule->hash beta-cap)))
                         (hash-put! h "epoch_id" 3)
                         (hash-put! h "pareto_speedup_bps" 13400)
                         (hash-put! h "promoted_content_keys" bad-ck-lst)
                         (hash-put! h "promoted_op_specs" bad-spec-lst)
                         (hash-put! h "bundle_digest" bad-bdig)
                         (hash-put! h "capsule_seal" bad-seal)
                         h))
         ;; 5-Backend / 6-Cohort heterogeneous ensemble peer directory
         (peer-mesh    (list (.o peer-did: alpha-did target-platform-id: 'macos-apple-pro max-sram-ceiling-bytes: 32768)
                             (.o peer-did: beta-did  target-platform-id: 'macos-apple-pro max-sram-ceiling-bytes: 32768)
                             (.o peer-did: "did:kontinuum:apple-max-64k" target-platform-id: 'macos-apple-pro max-sram-ceiling-bytes: 65536)
                             (.o peer-did: gamma-did target-platform-id: 'cuda-tensor     max-sram-ceiling-bytes: 49152)
                             (.o peer-did: "did:kontinuum:rocm-node"     target-platform-id: 'rocm-matrix     max-sram-ceiling-bytes: 65536)
                             (.o peer-did: "did:kontinuum:ascend-node"   target-platform-id: 'ascend-cube     max-sram-ceiling-bytes: 65536)
                             (.o peer-did: "did:kontinuum:vulkan-node"   target-platform-id: 'vulkan-coopmat  max-sram-ceiling-bytes: 32768)))
         (cohorts-ht   (partition-ensemble-peers-by-silicon-cohort peer-mesh))
         (apple-targets (route-federated-capsule-to-homogeneous-cohort beta-cap peer-mesh))
         (cuda-targets  (route-federated-capsule-to-homogeneous-cohort gamma-cap peer-mesh))
         (cohort-ok?   (and (fx= (hash-length cohorts-ht) 6)
                            (equal? apple-targets (list alpha-did))
                            (null? cuda-targets))))

    ;; Phase 1: Execute 5 adversarial attacks against Node-Alpha's HTTP/TCP control plane
    (let-values (((c-het ht-het tcp-het-ok?)
                  (let ((req (hash ("capsule" (federated-tile-catalog-capsule->hash gamma-cap))
                                   ("local_did" alpha-did)
                                   ("trusted_peer_dids" trusted))))
                    (if use-tcp?
                      (let ((srv (start-tile-crucible-http-server!
                                   port: 0 coordinator: alpha-coord dynamic-config: alpha-rt)))
                        (dynamic-wind
                          void
                          (lambda ()
                            (let-values (((sc sht)
                                          (%fg-tcp-post-json!
                                            (tile-crucible-http-server-port srv)
                                            "/v1/tile-crucible/federated-capsule"
                                            req)))
                              (values sc sht (fx= sc 422))))
                          (lambda () (stop-tile-crucible-http-server! srv))))
                      (let-values (((sc _ct sb)
                                    (dispatch-tile-crucible-http-route
                                      "POST" "/v1/tile-crucible/federated-capsule"
                                      (json->string req)
                                      coordinator: alpha-coord dynamic-config: alpha-rt)))
                        (values sc (%fg-json-decode sb) (fx= sc 422))))))
                 ((c-sram _t2 b-sram)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/federated-capsule"
                    (json->string (hash ("capsule" (federated-tile-catalog-capsule->hash sram-bad-cap))
                                        ("local_did" alpha-did)
                                        ("trusted_peer_dids" trusted)))
                    coordinator: alpha-coord dynamic-config: alpha-rt))
                 ((c-tamp _t3 b-tamp)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/federated-capsule"
                    (json->string (hash ("capsule" tampered-ht)
                                        ("local_did" alpha-did)
                                        ("trusted_peer_dids" trusted)))
                    coordinator: alpha-coord dynamic-config: alpha-rt))
                 ((c-rog _t4 b-rog)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/federated-capsule"
                    (json->string (hash ("capsule" (federated-tile-catalog-capsule->hash rogue-cap))
                                        ("local_did" alpha-did)
                                        ("trusted_peer_dids" trusted)))
                    coordinator: alpha-coord dynamic-config: alpha-rt))
                 ((c-reg _t5 b-reg)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/federated-capsule"
                    (json->string (hash ("capsule" (federated-tile-catalog-capsule->hash reg-cap))
                                        ("local_did" alpha-did)
                                        ("trusted_peer_dids" trusted)))
                    coordinator: alpha-coord dynamic-config: alpha-rt))
                 ((c-ast5 _t6 b-ast5)
                  (dispatch-tile-crucible-http-route
                    "POST" "/v1/tile-crucible/federated-capsule"
                    (json->string (hash ("capsule" bad-ast-ht)
                                        ("local_did" alpha-did)
                                        ("trusted_peer_dids" trusted)))
                    coordinator: alpha-coord dynamic-config: alpha-rt)))
      (let* ((het-ok?  (and (fx= c-het 422)
                            (equal? (hash-get ht-het "outcome")
                                    "heterogeneous-silicon-catalog-rejected")))
             (sram-ok? (and (fx= c-sram 422)
                            (equal? (hash-get (%fg-json-decode b-sram) "outcome")
                                    "sram-ceiling-mismatch-rejected")))
             (tamp-ok? (and (fx= c-tamp 422)
                            (equal? (hash-get (%fg-json-decode b-tamp) "outcome")
                                    "federated-capsule-seal-mismatch")))
             (rog-ok?  (and (fx= c-rog 403)
                            (equal? (hash-get (%fg-json-decode b-rog) "outcome")
                                    "untrusted-ensemble-peer-did")))
             (reg-ok?  (and (fx= c-reg 422)
                            (equal? (hash-get (%fg-json-decode b-reg) "outcome")
                                    "no-pareto-gain-over-local")))
             (ast5-ok? (and (fx= c-ast5 422)
                            (equal? (hash-get (%fg-json-decode b-ast5) "outcome")
                                    "local-shadow-synthesis-rejected")))
             (audit5   (audit-federated-op-5-backends
                         (.@ beta-cap promoted-op-specs)
                         (.@ (quiescent-coord-active-machine alpha-coord) hardware)
                         32768))
             (audit5-ok? (and (hash-get audit5 "admitted")
                              (equal? (hash-get audit5 "verified_backends")
                                      '("metal" "cuda" "rocm" "ascend" "vulkan"))))
             ;; Phase 2: Open an active `<think>` serving turn on Node-Alpha, then fire `alpha-stage`
             ;; to drain Node-Beta's homogeneous `12,850 bps` capsule -> MUST stage with 0 mid-turn tears!
             (pinned   (quiescent-coord-open-turn! alpha-coord))
             (_tool    (quiescent-coord-stage-tool! alpha-coord 1))
             (fire-out (.call alpha-stage .on-fire! (make-hash-table)))
             (mid-ok?  (and (eq? fire-out 'staged-for-quiescent-boundary)
                            (eq? (quiescent-coord-active-machine alpha-coord)
                                 (.@ pinned machine-profile))
                            (.@ (quiescent-coord-telemetry alpha-coord) has-pending?)))
             (_cth     (quiescent-coord-close-think! alpha-coord))
             (snap2    (quiescent-coord-close-turn! alpha-coord))
             (ep2      (.@ snap2 epoch-id))
             ;; Replay the exact same capsule -> MUST be deduplicated
             (_re-enq  (federated-catalog-inbox-enqueue!
                         alpha-inbox (federated-tile-catalog-capsule->json beta-cap)))
             (rep-out  (.call alpha-stage .on-fire! (make-hash-table)))
             (rep-ok?  (eq? rep-out 'duplicate-capsule-replay-ignored))
             ;; Verify `UserCase` lock `zero-shift-factor == 1.24` survived federated `evolution` writeback!
             (t-proto  (dynamic-config-active-proto alpha-rt 'tile-catalog))
             (case-ok? (<= (abs (- (.@ t-proto zero-shift-factor) 1.24)) 0.0001)))

        ;; Phase 3: Coupled `/v1/admin/config/tile-catalog/status` & `/rollback` verification
        (let-values (((c-st _t6 b-st)
                      (dispatch-tile-crucible-http-route
                        "GET" "/v1/admin/config/tile-catalog/status" ""
                        coordinator: alpha-coord dynamic-config: alpha-rt))
                     ((c-rb _t7 _b-rb)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/admin/config/tile-catalog/rollback" "{}"
                        coordinator: alpha-coord dynamic-config: alpha-rt)))
          (let* ((st-ht     (%fg-json-decode b-st))
                 (qc-ht     (hash-get st-ht "quiescent_coordinator"))
                 (tel-fin   (quiescent-coord-telemetry alpha-coord))
                 (admin-ok? (and (fx= c-st 200)
                                 (hash-get st-ht "ok")
                                 (fx= (hash-get qc-ht "active_epoch_id") 2)
                                 (fx= c-rb 200)
                                 (fx>= (.@ tel-fin rollbacks) 1)))
                 (all-ok?   (and het-ok? sram-ok? tamp-ok? rog-ok? reg-ok?
                                 ast5-ok? audit5-ok? cohort-ok?
                                 mid-ok? (fx= ep2 2) rep-ok? case-ok?
                                 tcp-het-ok? admin-ok?
                                 (fx= (.@ tel-fin weight-reloads) 0)
                                 (fx= (.@ tel-fin torn-reads) 0))))
            (.o ok?:                              all-ok?
                alpha-platform-id:                'macos-apple-pro
                beta-platform-id:                 (.@ beta-cap target-platform-id)
                gamma-platform-id:                (.@ gamma-cap target-platform-id)
                promoted-unique-ops:              (.@ beta-bundle unique-op-count)
                verified-backends-count:          (length +federated-tile-catalog-backends+)
                beta-bundle-digest:               (.@ beta-cap bundle-digest)
                beta-capsule-seal:                (.@ beta-cap capsule-seal)
                heterogeneous-cuda-blocked?:      het-ok?
                sram-ceiling-mismatch-blocked?:   sram-ok?
                tampered-fnv-seal-blocked?:       tamp-ok?
                untrusted-rogue-did-403-blocked?: rog-ok?
                pareto-regression-blocked?:       reg-ok?
                shadow-synthesis-five-backend-blocked?: (and ast5-ok? audit5-ok?)
                homogeneous-cohort-routing-isolated?: cohort-ok?
                duplicate-replay-deduplicated?:   rep-ok?
                mid-turn-staged-without-tear?:    mid-ok?
                quiescent-promoted-epoch:         ep2
                admitted-speedup-bps:             (.@ beta-cap pareto-speedup-bps)
                user-case-lock-preserved?:        case-ok?
                tcp-wire-federated-roundtrip-ok?: tcp-het-ok?
                coupled-status-and-rollback-ok?:  admin-ok?
                weight-reloads:                   (.@ tel-fin weight-reloads)
                torn-reads:                       (.@ tel-fin torn-reads))))))))

(def (federated-catalog-gossip-report->hash r)
  (hash ("ok"                               (.@ r ok?))
        ("alpha_platform_id"                (symbol->string (.@ r alpha-platform-id)))
        ("beta_platform_id"                 (symbol->string (.@ r beta-platform-id)))
        ("gamma_platform_id"                (symbol->string (.@ r gamma-platform-id)))
        ("promoted_unique_ops"              (.@ r promoted-unique-ops))
        ("verified_backends_count"          (.@ r verified-backends-count))
        ("beta_bundle_digest"               (.@ r beta-bundle-digest))
        ("beta_capsule_seal"                (.@ r beta-capsule-seal))
        ("heterogeneous_cuda_blocked"       (.@ r heterogeneous-cuda-blocked?))
        ("sram_ceiling_mismatch_blocked"    (.@ r sram-ceiling-mismatch-blocked?))
        ("tampered_fnv_seal_blocked"        (.@ r tampered-fnv-seal-blocked?))
        ("untrusted_rogue_did_403_blocked"  (.@ r untrusted-rogue-did-403-blocked?))
        ("pareto_regression_blocked"        (.@ r pareto-regression-blocked?))
        ("shadow_synthesis_five_backend_blocked" (.@ r shadow-synthesis-five-backend-blocked?))
        ("homogeneous_cohort_routing_isolated"   (.@ r homogeneous-cohort-routing-isolated?))
        ("duplicate_replay_deduplicated"    (.@ r duplicate-replay-deduplicated?))
        ("mid_turn_staged_without_tear"     (.@ r mid-turn-staged-without-tear?))
        ("quiescent_promoted_epoch"         (.@ r quiescent-promoted-epoch))
        ("admitted_speedup_bps"             (.@ r admitted-speedup-bps))
        ("user_case_lock_preserved"         (.@ r user-case-lock-preserved?))
        ("tcp_wire_federated_roundtrip_ok"  (.@ r tcp-wire-federated-roundtrip-ok?))
        ("coupled_status_and_rollback_ok"   (.@ r coupled-status-and-rollback-ok?))
        ("weight_reloads"                   (.@ r weight-reloads))
        ("torn_reads"                       (.@ r torn-reads))))

(def (federated-catalog-gossip-report->json r) => :string
  (:- (json->string (federated-catalog-gossip-report->hash r)) :string))
