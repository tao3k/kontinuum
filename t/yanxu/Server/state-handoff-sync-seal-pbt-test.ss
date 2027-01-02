;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Server.IdwrMesh
;;; Feature:   StateHandoffSyncAndSealSafetyVerification
;;;
;;; Zero-GPU sub-second declarative `Std.Testing` verification suite for the
;;; modular Cross-Node EMMU State Handoff Protocol:
;;;   - Injective length-prefixed canonical SHA-256 seal (zero delimiter collision);
;;;   - Cross-tenant overwrite firewall (409 Conflict on tenant mismatch);
;;;   - Bounded FIFO resident store eviction & bounded inventory snapshots;
;;;   - Synchronized sleep-state export gating (200 vs 503);
;;;   - Admin reload path-traversal firewall & monotonic atomic `proto-epoch`;
;;;   - O(1) wait-free telemetry complexity law, hot-path benchmark, POO,
;;;     tracked CLOS-MOP `StateHandoffEngine.`, and `StateHandoffPipeline.`.

(export state-handoff-sync-seal-pbt-test
        state-handoff-extra-unit-test)

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .ref .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol)

(def (%make-mock-gw (port 19688) (node-id "mock-handoff-node-a"))
  (let ((lc (make-gateway-lifecycle-state "/tmp/mock_handoff_pack.kpack" -1)))
    (atomic-box-set! (.@ lc node-id-box) node-id)
    (.o port:       port
        lifecycle:  lc
        emmu-cache: #f)))

(def (%make-sealed-env rid dom prompt output (src "node-src-a"))
  (let* ((env (list->hash-table
                `(("schema_version"       . "1.0")
                  ("handoff_id"           . "mooncake-emmu-state-handoff-v1")
                  ("transport_mode"       . "packstore-spectral-envelope")
                  ("cache_engine"         . "emmu-cache")
                  ("source_node_id"       . ,src)
                  ("source_sleeping"      . #f)
                  ("response_id"          . ,rid)
                  ("tenant_domain"        . ,dom)
                  ("model"                . "qwen4-35b-a3b")
                  ("session_id"           . ,rid)
                  ("prompt_cache_key"     . "k-pbt")
                  ("previous_response_id" . "")
                  ("prompt_text"          . ,prompt)
                  ("output_text"          . ,output)
                  ("input_tokens"         . 4)
                  ("output_tokens"        . 4)
                  ("cached_tokens"        . 2)
                  ("created_at"           . 1700000000)
                  ("pack_generation"      . 1)
                  ("cluster_fingerprint"  . "0123456789abcdef"))))
         (seal (state-handoff-envelope-sha256 env)))
    (hash-put! env "envelope_sha256" seal)
    env))

(def (%import-body env)
  (http-json-encode (list->hash-table `(("envelope" . ,env)))))

(define-algorithm-spec StateHandoffSyncSealSpec. [AlgorithmVerificationSpec.]
  (engine: StateHandoffEngine.)
  (feature: 'state-handoff-sync-and-seal-safety)

  (properties
    (property "injective-length-prefixed-canonical-seal-eliminates-pipe-collisions" (spec)
      (trials: 40)
      (seed: 801)
      ((k (gen-fixnum-range 1 500)))
      (let* ((pfx   (string-append "alpha_" (number->string k)))
             (env-a (%make-sealed-env "resp_inj" 1001 (string-append pfx "|beta") "gamma"))
             (env-b (%make-sealed-env "resp_inj" 1001 pfx "beta|gamma"))
             (c-a   (state-handoff-envelope-canonical env-a))
             (c-b   (state-handoff-envelope-canonical env-b))
             (s-a   (hash-get env-a "envelope_sha256"))
             (s-b   (hash-get env-b "envelope_sha256")))
        (and (not (string=? c-a c-b))
             (not (string=? s-a s-b))
             (state-handoff-seal-valid? env-a s-a)
             (not (state-handoff-seal-valid? env-a s-b)))))

    (property "cross-tenant-import-returns-409-and-preserves-owner" (spec)
      (trials: 40)
      (seed: 802)
      ((d1 (gen-fixnum-range 1000 1999))
       (d2 (gen-fixnum-range 2000 2999)))
      (let* ((gw    (%make-mock-gw))
             (env-a (%make-sealed-env "resp_shared_ten" d1 "owner-prompt" "owner-out"))
             (env-b (%make-sealed-env "resp_shared_ten" d2 "attacker-prompt" "attacker-out"))
             (r1    (state-handoff-try-http-route! gw #f "POST /v1/cluster/state/import HTTP/1.1"
                                                   "/v1/cluster/state/import" (%import-body env-a)))
             (r2    (state-handoff-try-http-route! gw #f "POST /v1/cluster/state/import HTTP/1.1"
                                                   "/v1/cluster/state/import" (%import-body env-b)))
             (snap  (state-handoff-telemetry-snapshot gw))
             (store (atomic-box-ref (.@ (.@ gw lifecycle) responses-store-box)))
             (rec   (hash-get store "resp_shared_ten")))
        (and (string=? (car r1) "200 OK")
             (string=? (car r2) "409 Conflict")
             (string=? (hash-get (cadr r2) "error") "tenant_domain_conflict")
             (= (state-handoff-alist-ref snap 'tenant-conflict-rejects 0) 1)
             (= (state-handoff-alist-ref rec 'tenant-domain -1) d1)
             (string=? (state-handoff-alist-ref rec 'prompt-text "") "owner-prompt"))))

    (property "bounded-fifo-store-eviction-and-bounded-inventory-snapshot" (spec)
      (trials: 24)
      (seed: 803)
      ((cap     (gen-fixnum-range 4 12))
       (inv-cap (gen-fixnum-range 2 6))
       (extra   (gen-fixnum-range 2 10)))
      (let* ((gw    (%make-mock-gw))
             (total (+ cap extra)))
        (state-handoff-configure-max-entries! gw cap)
        (state-handoff-configure-max-inventory! gw inv-cap)
        (let lp ((i 0) (ok? #t))
          (if (>= i total)
            (let* ((inv  (state-handoff-try-http-route! gw #f "GET /v1/cluster/state/inventory HTTP/1.1"
                                                        "/v1/cluster/state/inventory" ""))
                   (body (cadr inv))
                   (snap (state-handoff-telemetry-snapshot gw)))
              (and ok?
                   (string=? (car inv) "200 OK")
                   (= (hash-get body "count") (min cap inv-cap))
                   (= (hash-get body "total_stored") cap)
                   (eq? (hash-get body "truncated") (> cap inv-cap))
                   (= (state-handoff-alist-ref snap 'stored-count 0) cap)
                   (= (state-handoff-alist-ref snap 'evictions 0) extra)))
            (let* ((rid (string-append "resp_burst_" (number->string i)))
                   (env (%make-sealed-env rid 1001 "p" "o"))
                   (res (state-handoff-try-http-route! gw #f "POST /v1/cluster/state/import HTTP/1.1"
                                                       "/v1/cluster/state/import" (%import-body env)))
                   (cnt (hash-length (atomic-box-ref (.@ (.@ gw lifecycle) responses-store-box)))))
              (lp (+ i 1)
                  (and ok?
                       (string=? (car res) "200 OK")
                       (<= cnt cap))))))))

    (property "admin-reload-firewall-blocks-traversal-and-advances-epoch-on-valid-spec" (spec)
      (trials: 24)
      (seed: 804)
      ((max-b (gen-fixnum-range 1024 65536)))
      (let* ((gw   (%make-mock-gw))
             (bad1 (state-handoff-try-http-route!
                     gw #f "POST /admin/cluster/state-handoff/load HTTP/1.1"
                     "/admin/cluster/state-handoff/load"
                     (http-json-encode (list->hash-table '(("path" . "/tmp/../etc/passwd.json"))))))
             (bad2 (state-handoff-try-http-route!
                     gw #f "POST /admin/cluster/state-handoff/load HTTP/1.1"
                     "/admin/cluster/state-handoff/load"
                     (http-json-encode (list->hash-table '(("path" . "/tmp/bad_ext.txt"))))))
             (ok1  (state-handoff-try-http-route!
                     gw #f "POST /admin/cluster/state-handoff/load HTTP/1.1"
                     "/admin/cluster/state-handoff/load"
                     (http-json-encode
                       (list->hash-table
                         `(("spec" . ,(list->hash-table
                                        `(("handoff-id" . "mooncake-emmu-state-handoff-reloaded")
                                          ("max-envelope-bytes" . ,max-b)))))))))
             (snap (state-handoff-telemetry-snapshot gw)))
        (and (string=? (car bad1) "400 Bad Request")
             (string=? (hash-get (cadr bad1) "error") "unsafe_handoff_policy_path")
             (string=? (car bad2) "400 Bad Request")
             (string=? (car ok1) "200 OK")
             (= (hash-get (cadr ok1) "proto_epoch") 2)
             (= (state-handoff-alist-ref snap 'proto-epoch 0) 2)
             (= (state-handoff-alist-ref snap 'firewall-rejects 0) 2)))))

  (complexity
    (law "wait-free state-handoff telemetry snapshot is O(1) across resident store sizes"
      (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let ((gw (%make-mock-gw)))
          (state-handoff-configure-max-entries! gw n)
          (let lp ((i 0))
            (when (< i n)
              (let ((rid (string-append "resp_sz_" (number->string i))))
                (state-handoff-store-import!
                  gw rid 1001 `((id . ,rid) (tenant-domain . 1001) (model . "qwen4-35b-a3b"))))
              (lp (+ i 1))))
          gw))
      (op: (gw _sz)
        (state-handoff-telemetry-snapshot gw))))

  (benchmarks
    (benchmark "hot-path wait-free telemetry and injective canonical framing"
      (spec)
      (iters: 600)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (let ((gw  (%make-mock-gw))
              (env (%make-sealed-env "resp_bench" 1001 "prompt|with|pipes" "output|ok")))
          (cons gw env)))
      (op: (pair)
        (state-handoff-telemetry-snapshot (car pair))
        (state-handoff-envelope-canonical (cdr pair))))))

(define-algorithm-test-suite state-handoff-sync-seal-pbt-test
  "Cross-Node State Handoff Native Std.Sync, Injective Seal & Firewall Spec"
  StateHandoffSyncSealSpec.)

(def state-handoff-extra-unit-test
  (test-suite "Cross-Node State Handoff Deterministic Unit Checks"
    (test-case "synchronized sleep export gating, tamper 409, CR/LF firewall, reimport and evict"
      (let* ((gw  (%make-mock-gw))
             (reg (make-protocol-registry))
             (env (%make-sealed-env "resp_unit" 1001 "hello|world" "answer"))
             (imp (state-handoff-try-http-route!
                    gw reg "POST /v1/cluster/state/import HTTP/1.1"
                    "/v1/cluster/state/import" (%import-body env))))
        (check (car imp) => "200 OK")
        (check (hash-get (cadr imp) "reimported") => #f)
        ;; Same-tenant reimport succeeds with reimported=#t
        (let ((reimp (state-handoff-try-http-route!
                       gw reg "POST /v1/cluster/state/import HTTP/1.1"
                       "/v1/cluster/state/import" (%import-body env))))
          (check (car reimp) => "200 OK")
          (check (hash-get (cadr reimp) "reimported") => #t))
        ;; Export while sleeping succeeds by default
        (atomic-fxbox-set! (.@ (.@ gw lifecycle) sleep-word-atomic) 1 'release)
        (let ((exp1 (state-handoff-try-http-route!
                      gw reg "POST /v1/cluster/state/export HTTP/1.1"
                      "/v1/cluster/state/export"
                      (http-json-encode (list->hash-table '(("response_id" . "resp_unit")
                                                            ("expected_tenant_domain" . 1001)))))))
          (check (car exp1) => "200 OK")
          (check (hash-get (cadr exp1) "source_sleeping") => #t))
        ;; Disable export while sleeping via admin reload -> export returns 503
        (let ((ov (state-handoff-try-http-route!
                    gw reg "POST /admin/cluster/state-handoff/load HTTP/1.1"
                    "/admin/cluster/state-handoff/load"
                    (http-json-encode
                      (list->hash-table
                        `(("spec" . ,(list->hash-table '(("allow-export-while-sleeping" . #f))))))))))
          (check (car ov) => "200 OK"))
        (let ((exp2 (state-handoff-try-http-route!
                      gw reg "POST /v1/cluster/state/export HTTP/1.1"
                      "/v1/cluster/state/export"
                      (http-json-encode (list->hash-table '(("response_id" . "resp_unit")))))))
          (check (car exp2) => "503 Service Unavailable"))
        ;; Tampered seal returns 409 Conflict
        (let* ((bad-env (%make-sealed-env "resp_tamp" 1001 "orig" "out")))
          (hash-put! bad-env "prompt_text" "mutated")
          (let ((tamp (state-handoff-try-http-route!
                        gw reg "POST /v1/cluster/state/import HTTP/1.1"
                        "/v1/cluster/state/import" (%import-body bad-env))))
            (check (car tamp) => "409 Conflict")
            (check (hash-get (cadr tamp) "error") => "envelope_sha256_mismatch")))
        ;; CR/LF header injection rejected fail-closed with 400
        (let* ((crlf-env (%make-sealed-env "resp_bad\r\nX-Evil: 1" 1001 "p" "o"))
               (crlf-res (state-handoff-try-http-route!
                           gw reg "POST /v1/cluster/state/import HTTP/1.1"
                           "/v1/cluster/state/import" (%import-body crlf-env))))
          (check (car crlf-res) => "400 Bad Request"))
        ;; Wrong-tenant evict returns 404, owning-tenant evict returns 200
        (let ((ev-bad (state-handoff-try-http-route!
                        gw reg "POST /v1/cluster/state/evict HTTP/1.1"
                        "/v1/cluster/state/evict"
                        (http-json-encode (list->hash-table '(("response_id" . "resp_unit")
                                                              ("expected_tenant_domain" . 2002))))))
              (ev-ok  (state-handoff-try-http-route!
                        gw reg "POST /v1/cluster/state/evict HTTP/1.1"
                        "/v1/cluster/state/evict"
                        (http-json-encode (list->hash-table '(("response_id" . "resp_unit")
                                                              ("expected_tenant_domain" . 1001)))))))
          (check (car ev-bad) => "404 Not Found")
          (check (car ev-ok) => "200 OK"))
        ;; Unified cluster interface discovery returns 200
        (let ((iface (state-handoff-try-http-route!
                       gw reg "GET /v1/cluster/interface HTTP/1.1"
                       "/v1/cluster/interface" "")))
          (check (car iface) => "200 OK")
          (check (hash-get (cadr iface) "ok") => #t))))

    (test-case "CLOS-MOP StateHandoffEngine., TelemetryCollector., and StateHandoffPipeline."
      (let* ((gw    (%make-mock-gw))
             (env   (%make-sealed-env "resp_pipe" 1001 "pipe-prompt" "pipe-out"))
             (seal  (hash-get env "envelope_sha256"))
             (ctx   `((gw . ,gw)
                      (envelope . ,env)
                      (seal . ,seal)
                      (response-id . "resp_pipe")
                      (tenant-domain . 1001)
                      (source-node-id . "node-src-a")
                      (admin-path . "/tmp/handoff_override.json")))
             (caps  (engine-capabilities StateHandoffEngine.))
             (spec  (engine-specialize StateHandoffEngine. EpistemicServingRegime.))
             (tele  ((.ref StateHandoffTelemetryCollector. 'collect) `((gw . ,gw))))
             (res   (.call StateHandoffPipeline. run ctx))
             (out   (pipeline-outcome-value res)))
        (check (engine-contract-admissible? StateHandoffEngine. ctx) => #t)
        (check (and (memq 'injective-length-prefixed-canonical-seal caps) #t) => #t)
        (check (state-handoff-alist-ref spec 'raw-mutex-sites -1) => 0)
        (check (state-handoff-alist-ref tele 'proto-epoch 0) => 1)
        (check (pipeline-outcome-status res) => 'completed)
        (check (state-handoff-alist-ref out 'admitted #f) => #t)
        (check (state-handoff-alist-ref out 'computed-seal "") => seal)))))
