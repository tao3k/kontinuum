;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for:
;;;   1. `Runtime.config` lock-free `*active-tile-catalog-snapshot-ab*` CLI bridge
;;;      and `kontinuum config status|reload|rollback` subcommands;
;;;   2. Coupled `/v1/admin/config/tile-catalog/{status,json,rollback}` HTTP admin
;;;      routes synchronizing `quiescent-catalog-coordinator` (`0` tears, `0` reloads);
;;;   3. Constitutional Law `R2-2` Homogeneous-Silicon `serve-ensemble` Federated
;;;      `tile-catalog` FNV-1a Capsule Gossip, 5-Backend Shadow Lowering, and
;;;      `UserCase > Evolution` Non-Clobbering (`crucible-federated-gossip.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .cc .call)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export tile-catalog-admin-and-federated-gossip-test)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json-str s)
  (string->json s %json-opts))

(def tile-catalog-admin-and-federated-gossip-test
  (test-suite "Coupled /v1/admin/config/tile-catalog & R2-2 homogeneous federated capsule gossip"

    (test-case "cli-bridge lock-free tile-catalog hot cache & config status/reload/rollback subcommands"
      (let* ((tmp-root "/tmp/kont-tc-cli-bridge-test")
             (cfg-dir  (path-expand "cfg" tmp-root))
             (bun-dir  (path-expand "bundle" tmp-root))
             (act      (make-deterministic-mock-tape-actuator))
             (adpt     (run-crucible-platform-adaptation!
                         EpistemicSuperAttentionCrucible.
                         platform-spec: 'macos-apple-pro
                         actuator: act warmup-iters: 0 timed-iters: 1))
             (bundle   (persist-crystallized-catalog-bundle! (list adpt) bun-dir)))
        (check (run-kontinuum-config-subcommand! (list "sync" "--config-dir" cfg-dir)) => 0)
        (check (run-kontinuum-config-subcommand!
                 (list "reload" "--config-dir" cfg-dir "--domain" "tile-catalog"
                       "--patch-json"
                       (json->string (hash ("catalog-bundle-dir" bun-dir)
                                           ("drift-threshold-bps" 10850)
                                           ("zero-shift-factor" 0.92)))))
               => 0)
        (let-values (((rt _loaded) (bootstrap-serve-dynamic-config! cfg-dir)))
          (check (not (not rt)) => #t)
          (check (active-tile-catalog-platform-id) => 'macos-apple-pro)
          (check (active-tile-catalog-sram-ceiling-bytes) => 32768)
          (let-values (((ok? _gen _info)
                        (dynamic-config-reload-json!
                          rt 'tile-catalog
                          (json->string (hash ("catalog-bundle-dir" bun-dir)
                                              ("drift-threshold-bps" 10750)
                                              ("coalesced-narrow-factor" 0.91))))))
            (check ok? => #t)
            (refresh-serve-dynamic-config-cache! rt)
            (check (active-tile-catalog-bundle-dir) => bun-dir)
            (check (active-tile-catalog-drift-threshold-bps) => 10750)
            (check (<= (abs (- (car (active-tile-catalog-calibration-factors)) 0.91)) 0.001) => #t)
            (let ((st (dynamic-config-active-tile-catalog-status-hash rt)))
              (check (hash-get st "ok") => #t)
              (check (hash-get (hash-get st "on_disk_bundle") "bundle_digest")
                     => (.@ bundle bundle-digest)))))))

    (test-case "coupled /v1/admin/config/tile-catalog HTTP routes synchronize quiescent-catalog-coordinator with 0 tears"
      (let* ((tmp-root "/tmp/kont-tc-http-coupled-test")
             (bun-dir  (path-expand "bundle" tmp-root))
             (act      (make-deterministic-mock-tape-actuator))
             (adpt     (run-crucible-platform-adaptation!
                         RecurrentGdnCowStateCrucible.
                         platform-spec: 'macos-apple-pro
                         actuator: act warmup-iters: 0 timed-iters: 1))
             (bundle   (persist-crystallized-catalog-bundle! (list adpt) bun-dir))
             (rt       (make-dynamic-config-runtime DefaultConfigInterface.))
             (coord    (make-quiescent-catalog-coordinator
                         initial-machine:       (load-machine-profile 'macos-apple-pro)
                         publish-process-wide?: #f)))
        ;; 1. Cold-slot online mutation (`target-platform-id`) MUST fail-closed with 422
        (let-values (((code _ct body)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/admin/config/tile-catalog/json"
                        (json->string (hash ("target-platform-id" "cuda-tensor")))
                        coordinator:    coord
                        dynamic-config: rt)))
          (check code => 422)
          (check (hash-get (%parse-json-str body) "ok") => #f))

        ;; 2. Open an active `<think>` serving turn, then hot-reload sealed `catalog-bundle-dir` via HTTP admin:
        ;;    pinned turn MUST observe zero tears (`staged_deferrals == 1`), then commit on turn close!
        (let ((pinned (quiescent-coord-open-turn! coord)))
          (quiescent-coord-stage-tool! coord 1)
          (let-values (((code _ct body)
                        (dispatch-tile-crucible-http-route
                          "POST" "/v1/admin/config/tile-catalog/json"
                          (json->string (hash ("catalog-bundle-dir" bun-dir)
                                              ("drift-threshold-bps" 10900)))
                          coordinator:    coord
                          dynamic-config: rt)))
            (check code => 200)
            (check (hash-get (%parse-json-str body) "ok") => #t)
            ;; Pinned turn snapshot remains untouched mid-turn!
            (check (eq? (quiescent-coord-active-machine coord)
                        (.@ pinned machine-profile)) => #t)
            (check (.@ (quiescent-coord-telemetry coord) has-pending?) => #t))
          (quiescent-coord-close-think! coord)
          (quiescent-coord-close-turn! coord))

        ;; 3. Verify `GET /v1/admin/config/tile-catalog/status` reports both sealed bundle & epoch 2 coordinator
        (let-values (((code _ct body)
                      (dispatch-tile-crucible-http-route
                        "GET" "/v1/admin/config/tile-catalog/status" ""
                        coordinator:    coord
                        dynamic-config: rt)))
          (let* ((res (%parse-json-str body))
                 (qc  (hash-get res "quiescent_coordinator"))
                 (odb (hash-get res "on_disk_bundle")))
            (check code => 200)
            (check (hash-get res "ok") => #t)
            (check (hash-get odb "bundle_digest") => (.@ bundle bundle-digest))
            (check (hash-get qc "active_epoch_id") => 2)
            (check (hash-get qc "weight_reloads") => 0)
            (check (hash-get qc "torn_reads") => 0)))

        ;; 4. Coupled `POST /v1/admin/config/tile-catalog/rollback` reverts both config & coordinator cleanly
        (let-values (((code _ct body)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/admin/config/tile-catalog/rollback" "{}"
                        coordinator:    coord
                        dynamic-config: rt)))
          (check code => 200)
          (check (hash-get (%parse-json-str body) "ok") => #t)
          (let ((tel (quiescent-coord-telemetry coord)))
            (check (.@ tel rollbacks) => 1)
            (check (.@ tel weight-reloads) => 0)
            (check (.@ tel torn-reads) => 0)))))

    (test-case "R2-2 homogeneous-silicon federated capsule gossip admits valid peer & blocks heterogeneous/tampered/rogue capsules"
      (let* ((tmp-root  "/tmp/kont-tc-fed-gossip-test")
             (bun-dir   (path-expand "peer-bundle" tmp-root))
             (act       (make-deterministic-mock-tape-actuator))
             (adpt      (run-crucible-platform-adaptation!
                          FusedSparseMoeGateUpCrucible.
                          platform-spec: 'macos-apple-pro
                          actuator: act warmup-iters: 0 timed-iters: 1))
             (bundle    (persist-crystallized-catalog-bundle! (list adpt) bun-dir))
             (peer-did  "did:kontinuum:apple-peer-beta")
             (local-did "did:kontinuum:apple-node-alpha")
             (cap       (export-federated-tile-catalog-capsule
                          bundle
                          sender-did:         peer-did
                          pareto-speedup-bps: 12600
                          epoch-id:           2))
             (rt        (make-dynamic-config-runtime DefaultConfigInterface.))
             (coord     (make-quiescent-catalog-coordinator
                          initial-machine:       (load-machine-profile 'macos-apple-pro)
                          publish-process-wide?: #f)))
        ;; Lock `zero-shift-factor = 1.25` in `UserCase` layer to verify `UserCase > Evolution` non-clobbering!
        (let-values (((ok? _g _i)
                      (dynamic-config-reload-case-json!
                        rt 'tile-catalog
                        (json->string (hash ("zero-shift-factor" 1.25))))))
          (check ok? => #t))

        ;; A. Reject untrusted rogue peer DID (HTTP 403)
        (let* ((rogue-cap (export-federated-tile-catalog-capsule
                            bundle
                            sender-did:         "did:kontinuum:rogue-mallory"
                            pareto-speedup-bps: 14000))
               (payload   (json->string
                            (hash ("capsule" (federated-tile-catalog-capsule->hash rogue-cap))
                                  ("local_did" local-did)
                                  ("trusted_peer_dids" (list peer-did))))))
          (let-values (((code _ct body)
                        (dispatch-tile-crucible-http-route
                          "POST" "/v1/tile-crucible/federated-capsule" payload
                          coordinator: coord dynamic-config: rt)))
            (check code => 403)
            (check (hash-get (%parse-json-str body) "outcome") => "untrusted-ensemble-peer-did")))

        ;; B. Reject heterogeneous `cuda-tensor` silicon capsule (`R2-2` firewall -> HTTP 422)
        (let ((het-ht (federated-tile-catalog-capsule->hash cap)))
          (hash-put! het-ht "target_platform_id" "cuda-tensor")
          (hash-put! het-ht "max_sram_ceiling_bytes" 49152)
          (let-values (((code _ct body)
                        (dispatch-tile-crucible-http-route
                          "POST" "/v1/tile-crucible/federated-capsule"
                          (json->string (hash ("capsule" het-ht)
                                              ("local_did" local-did)
                                              ("trusted_peer_dids" (list peer-did))))
                          coordinator: coord dynamic-config: rt)))
            (check code => 422)
            (check (hash-get (%parse-json-str body) "outcome")
                   => "heterogeneous-silicon-catalog-rejected")))

        ;; C. Reject tampered FNV-1a capsule seal (HTTP 422)
        (let ((tamp-ht (federated-tile-catalog-capsule->hash cap)))
          (hash-put! tamp-ht "pareto_speedup_bps" 19900)
          (let-values (((code _ct body)
                        (dispatch-tile-crucible-http-route
                          "POST" "/v1/tile-crucible/federated-capsule"
                          (json->string (hash ("capsule" tamp-ht)
                                              ("local_did" local-did)
                                              ("trusted_peer_dids" (list peer-did))))
                          coordinator: coord dynamic-config: rt)))
            (check code => 422)
            (check (hash-get (%parse-json-str body) "outcome")
                   => "federated-capsule-seal-mismatch")))

        ;; D. Admit authentic homogeneous `macos-apple-pro` capsule via Cadence stage inbox
        (let* ((inbox  (make-federated-tile-catalog-inbox local-did 8))
               (gstage (make-crucible-federated-gossip-stage
                         inbox
                         coordinator:         coord
                         dynamic-config-rt:   rt
                         trusted-peer-dids:   (list peer-did)
                         initial-speedup-bps: 10000)))
          (check (federated-catalog-inbox-enqueue!
                   inbox (federated-tile-catalog-capsule->json cap))
                 => #t)
          (check (.call gstage .on-fire! (make-hash-table)) => 'committed-quiescent)
          (let ((snap (.call gstage .snapshot))
                (tcfg (dynamic-config-active-proto rt 'tile-catalog)))
            (check (hash-get snap "capsules_admitted") => 1)
            (check (hash-get snap "local_baseline_speedup_bps") => 12600)
            (check (hash-get snap "weight_reloads") => 0)
            (check (hash-get snap "torn_reads") => 0)
            ;; `UserCase` lock (`zero-shift-factor == 1.25`) MUST NOT be clobbered by federated evolution!
            (check (<= (abs (- (.@ tcfg zero-shift-factor) 1.25)) 0.0001) => #t))
          ;; Replay of the exact same capsule seal is deduplicated cleanly
          (check (federated-catalog-inbox-enqueue!
                   inbox (federated-tile-catalog-capsule->json cap))
                 => #t)
          (check (.call gstage .on-fire! (make-hash-table)) => 'duplicate-capsule-replay-ignored))))))
