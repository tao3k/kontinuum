;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0144 (`REQ-JPROTO-21..25`) Actor-Fanout Integration & Parity Test:
;;;   - REQ-JPROTO-21: Table-driven `ADR-0139` + `ADR-0141` multi-node handoff
;;;                    mesh in `distributed-protocol-bridge.json` (10 entries:
;;;                    7 primary incl. 4 handoff + 3 fallback, 6 order constraints),
;;;                    zero hardcoded route literals across `microkernel-serving`,
;;;                    `unified-http-listener`, and `emmu-unified-serving-plane`,
;;;                    strict single-segment anti-smuggling directly on Island 2,
;;;                    and live loopback TCP enforcement.
;;;   - REQ-JPROTO-22: `REQ-IDWR-98` & `REQ-IDWR-99` route sync in
;;;                    `cluster-router-surface.json` (22 entries / 23 live routes)
;;;                    and `cluster-state-handoff-surface.json` (6 entries incl.
;;;                    `/v1/cluster/state/evict`), with live read-only 1:1 cross-
;;;                    parity against `server/http-plane/features/cluster-gateway/protocols/*.json`.
;;;   - REQ-JPROTO-23: Plane-1 `profiles/inference/headroom-overclock.ss` 4 zero-
;;;                    digit L1 JSON prototypes (13 dtype byte-rates + base/moe/
;;;                    dense presets, ratio sum = 100, `.bind`/`.allocate`/`.derive`,
;;;                    fail-closed ratio overflow rejection).
;;;   - REQ-JPROTO-24: Plane-1 `profiles/inference/concurrency-core.ss` 4 zero-
;;;                    digit L1 JSON prototypes (bit-exact fields & FNV-64 digests,
;;;                    fail-closed non-monotonic watermark & pool bound rejection).
;;;   - REQ-JPROTO-25: 50 canonical zero-digit JSON prototypes (0 orphans), zero
;;;                    `:clan/poo/mop` in lean core modules, and standing modularity
;;;                    & zero-digit gates.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .call .def .o .ref .slot?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/headroom-overclock
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        "./manifest-contract-test-kit.ss")

(export handoff-mesh-and-policy-json-proto-test)

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0144" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0144" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def handoff-mesh-and-policy-json-proto-test
  (test-suite "ADR-0144 Handoff Mesh, Traffic Governance & Plane-1 Policy json-proto Convergence"

    (test-case "REQ-JPROTO-21: Table-driven ADR-0139 + ADR-0141 distributed bridge & handoff mesh"
      (let ((sum (proto-protocol-bridge-surface-summary)))
        (check (>= (hash-get sum "manifest_entries") 10) => #t)
        (check (>= (hash-get sum "primary_count") 7) => #t)
        (check (hash-get sum "handoff_count") => 4)
        (check (>= (hash-get sum "quorum_count") 5) => #t)
        (check (hash-get sum "fallback_count") => 3)
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "post_count") (hash-get sum "get_count")))
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "primary_count") (hash-get sum "fallback_count")))
        (check (>= (hash-get sum "order_constraint_count") 6) => #t)
        (check (hash-get sum "order_constraints_ok") => #t))
      ;; O(1) handoff vs protocol path predicates & strict single-segment anti-smuggling
      (for-each
        (lambda (hp)
          (check (proto-protocol-bridge-role-path? 'handoff hp) => #t)
          (check (proto-protocol-bridge-role-path? 'handoff (string-append hp "?x=1")) => #t)
          (check (proto-protocol-bridge-role-path? 'protocol hp) => #f))
        '("/v1/protocols/handoff/telemetry"
          "/v1/protocols/handoff/export"
          "/v1/protocols/handoff/accept"
          "/v1/protocols/handoff/select-peer"))
      (for-each
        (lambda (pp)
          (check (proto-protocol-bridge-role-path? 'protocol pp) => #t)
          (check (proto-protocol-bridge-role-path? 'handoff pp) => #f))
        '("/v1/protocols"
          "/v1/protocols/telemetry"
          "/v1/protocols/load"
          "/v1/protocols/negotiate"
          "/v1/routing/cache-affinity"
          "/v1/protocols/kontinuum-emmu-handoff-mesh-v1"))
      (check (proto-protocol-bridge-role-path? 'protocol "/v1/protocols/") => #f)
      (check (proto-protocol-bridge-role-path? 'protocol "/v1/protocols/a/b") => #f)
      (check (proto-protocol-bridge-role-path? 'handoff "/v1/protocols/handoff/evil") => #f)
      ;; Direct Island-2 dispatch blocks embedded multi-segment traversal
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/a/b" "") => #f)
      ;; Primary lookup ignores idwr-present?; fallback yields when idwr-present?=#t
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/handoff/telemetry" #t) => 'none)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/protocols/handoff/export" #t) => 'required-u32)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/protocols/handoff/accept" #t) => 'required-u32)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/protocols/handoff/select-peer" #t) => 'required-u32)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/handoff/export" #f) => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/foo" #t) => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/foo" #f) => 'none)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/a/b" #f) => #f)
      ;; Cross-parity with read-only upstream `kontinuum-emmu-handoff-mesh.json`
      (let* ((hm  (read-json-file "server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-handoff-mesh.json"))
             (rts (hash-get hm "routes")))
        (check (length rts) => 4)
        (for-each
          (lambda (spec)
            (let-values (((meth path) (split-method-path spec)))
              (check (proto-protocol-bridge-primary-route? meth path) => #t)
              (check (proto-protocol-bridge-role-path? 'handoff path) => #t)))
          rts))
      ;; Zero hardcoded `/v1/protocols/handoff/` or `/v1/protocols/negotiate` AST string literals in all 3 server files
      (for-each
        (lambda (sf)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/handoff/") => #f)
          (check (sexp-file-has-string-literal? sf "/v1/protocols/negotiate") => #f)
          (check (sexp-file-has-string-literal? sf "/v1/protocols/load") => #f))
        '("server/http-plane/features/microkernel-gateway/microkernel-serving.ss"
          "server/http-plane/features/microkernel-gateway/unified-http-listener.ss"
          "server/http-plane/emmu-unified-serving-plane.ss"))
      ;; Live loopback TCP listener check on all 4 ADR-0141 handoff routes + /v1/serving/protos
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock-emmu (lambda (_m p _b)
                          (values 200 "application/json"
                                  (string-append "{\"ok\":true,\"path\":\"" p "\"}"))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((code _h body) (http-loopback-roundtrip port "GET" "/v1/protocols/handoff/telemetry")))
            (check code => 200)
            (check (hash-get (tl-parse-json body) "path") => "/v1/protocols/handoff/telemetry"))
          (for-each
            (lambda (ep)
              (let-values (((c-ok _h1 _b1) (http-loopback-roundtrip port "POST" ep "{\"tenant_domain\":17}")))
                (check c-ok => 200))
              (let-values (((c-no _h2 _b2) (http-loopback-roundtrip port "POST" ep "{}")))
                (check c-no => 403)))
            '("/v1/protocols/handoff/export"
              "/v1/protocols/handoff/accept"
              "/v1/protocols/handoff/select-peer"))
          (let-values (((c-bad _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/a/b")))
            (check c-bad => 404))
          (let-values (((code _h body) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
            (check code => 200)
            (let* ((j   (tl-parse-json body))
                   (pb  (hash-get (hash-get j "protocol_bridge") "summary"))
                   (cr  (hash-get (hash-get j "cluster_router") "summary"))
                   (sh  (hash-get (hash-get j "cluster_state_handoff") "summary"))
                   (ver (hash-get j "verification")))
              (let ((epb (proto-protocol-bridge-surface-summary))
                    (ecr (proto-cluster-router-surface-summary)))
                (check (hash-get j "total_manifest_entries") => 64)
                (check (hash-get pb "manifest_entries") => (hash-get epb "manifest_entries"))
                (check (hash-get pb "primary_count") => (hash-get epb "primary_count"))
                (check (hash-get pb "handoff_count") => 4)
                (check (hash-get pb "quorum_count") => 5)
                (check (hash-get pb "order_constraint_count") => (hash-get epb "order_constraint_count"))
                (check (hash-get cr "manifest_entries") => (hash-get ecr "manifest_entries"))
                (check (hash-get cr "total_live_routes") => (hash-get ecr "total_live_routes")))
              (check (hash-get sh "manifest_entries") => 6)
              (check (hash-get sh "total_live_routes") => 6)
              (check (hash-get ver "disjoint") => #t)
              (check (hash-get ver "namespaces_isolated") => #t)))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-22: REQ-IDWR-98 & REQ-IDWR-99 router & state-handoff cross-parity"
      (let ((cr (proto-cluster-router-surface-summary))
            (sh (proto-cluster-state-handoff-surface-summary)))
        (check (>= (hash-get cr "manifest_entries") 22) => #t)
        (check (>= (hash-get cr "post_count") 12) => #t)
        (check (>= (hash-get cr "get_count") 10) => #t)
        (check (hash-get cr "delete_count") => 1)
        (check (hash-get cr "total_live_routes")
               => (+ (hash-get cr "post_count") (hash-get cr "get_count") (hash-get cr "delete_count")))
        (check (>= (hash-get cr "order_constraint_count") 2) => #t)
        (check (hash-get cr "order_constraints_ok") => #t)
        (check (hash-get sh "manifest_entries") => 6)
        (check (hash-get sh "post_count") => 4)
        (check (hash-get sh "get_count") => 2)
        (check (hash-get sh "total_live_routes") => 6))
      ;; REQ-IDWR-98 protocol JSON cross-parity
      (let ((hr (read-json-file "server/http-plane/features/cluster-gateway/protocols/cluster-health-rebalance.json")))
        (for-each
          (lambda (k)
            (let ((ep (hash-get hr k)))
              (check (proto-cluster-router-route-lookup "POST" ep) => 'admin-bearer)
              (check (proto-cluster-router-route-lookup "GET" ep) => #f)))
          '("sweep-endpoint" "rebalance-endpoint" "watch-load-endpoint"))
        (let ((ev (hash-get hr "evict-endpoint")))
          (check ev => "/v1/cluster/state/evict")
          (check (proto-cluster-state-handoff-route-lookup "POST" ev) => 'admin-bearer)
          (check (proto-cluster-state-handoff-route-lookup "GET" ev) => #f)))
      ;; POO object method inheritance & dynamic `.extend` overlay (0 extra table builders!)
      (check (.call ClusterRouterSurfaceProfile. .lookup "POST" "/admin/cluster/traffic/canary") => 'admin-bearer)
      (check (.call ClusterStateHandoffSurfaceProfile. .lookup "POST" "/v1/cluster/state/evict") => 'admin-bearer)
      (check (.call DistributedProtocolBridgeProfile. .primary-route? "POST" "/v1/protocols/handoff/export") => #t)
      (check (hash-get (.call ClusterStateHandoffSurfaceProfile. .summary) "total_live_routes") => 6)
      (check (str-contains? (.call CliRouterFlagsProfile. .format-usage) "kontinuum router") => #t)
      (let* ((ov-datum (hash ("island-id" "router-overlay")
                             ("extra-routes"
                              (list (hash ("path" "/admin/cluster/custom/probe")
                                          ("match" "exact")
                                          ("methods" (list "POST"))
                                          ("tenant-seal" "admin-bearer")
                                          ("sse" #f)
                                          ("role" "cluster-admin-post")
                                          ("adr" "ADR-0144"))))))
             (base-n     (hash-get (.call ClusterRouterSurfaceProfile. .summary) "manifest_entries"))
             (ext-router (.call ClusterRouterSurfaceProfile. .extend ov-datum)))
        (check (.call ext-router .lookup "POST" "/admin/cluster/custom/probe") => 'admin-bearer)
        (check (.call ext-router .lookup "GET" "/healthz") => 'none)
        (check (hash-get (.call ext-router .summary) "manifest_entries") => (fx+ base-n 1))
        (check (hash-get (.call ClusterRouterSurfaceProfile. .summary) "manifest_entries") => base-n))
      ;; REQ-IDWR-99 protocol JSON cross-parity
      (let ((tg (read-json-file "server/http-plane/features/cluster-gateway/protocols/cluster-traffic-governance.json")))
        (for-each
          (lambda (k)
            (let ((ep (hash-get tg k)))
              (check (proto-cluster-router-route-lookup "POST" ep) => 'admin-bearer)
              (check (proto-cluster-router-route-lookup "GET" ep) => #f)))
          '("canary-endpoint" "fairness-endpoint" "governance-load-endpoint"))))

    (test-case "REQ-JPROTO-23: Plane-1 headroom-overclock 4 zero-digit L1 json-proto parity"
      ;; All 13 quantization dtype byte-rates + unknown fallback
      (check (length (.ref DtypeByteRateTableProfile. 'rates)) => 13)
      (for-each
        (lambda (pair)
          (check (dtype-bytes-per-1000-params (car pair)) => (cdr pair)))
        '((f32 . 4000) (f16 . 2000) (bf16 . 2000)
          (q8_0 . 1063) (fp8_e4m3 . 1063) (fp8 . 1063)
          (q6_k . 820) (q4_k_m . 580) (q4_0 . 563) (mxfp4 . 563)
          (q2_k . 320) (q2t . 320) (ptq1_0 . 160)
          (unknown-future-dtype . 1000)))
      ;; Exact inherited ratios & conservation (sum = 100) for all 3 presets
      (for-each
        (lambda (spec)
          (let* ((pol (car spec))
                 (pid (cadr spec))
                 (exp (caddr spec))
                 (got (list (.@ pol usable-ram-pct)
                            (.@ pol hot-expert-pct)
                            (.@ pol amx-pretrans-pct)
                            (.@ pol spec-tree-pct)
                            (.@ pol cow-prefix-pct)
                            (.@ pol lookahead-ring-pct)
                            (.@ pol cooldown-epochs)
                            (.@ pol rolling-cold-layers))))
            (check (.@ pol profile-id) => pid)
            (check got => exp)
            (check (+ (.@ pol hot-expert-pct) (.@ pol amx-pretrans-pct)
                      (.@ pol spec-tree-pct) (.@ pol cow-prefix-pct)
                      (.@ pol lookahead-ring-pct)) => 100)))
        (list (list HeadroomOverclockEngine.   'headroom-overclock-engine     '(88 25 25 18 18 14 4 0))
              (list MoeHeadroomOverclockPolicy. 'moe-headroom-overclock-policy '(88 26 26 18 17 13 4 0))
              (list DenseRollingFloorPolicy.   'dense-rolling-floor-policy    '(88 0  35 18 25 22 6 6))))
      ;; `.allocate`, `.bind`, `.derive` live actuation conservation
      (let* ((hw  (.o ram-mib: 32768))
             (mod (.o n-layers: 32 hidden-dim: 2048 vocab-size: 64000 weight-dtype: 'q4_0))
             (d1  (derive-headroom-overclock-desc MoeHeadroomOverclockPolicy. hw mod))
             (d2  (derive-headroom-overclock-desc DenseRollingFloorPolicy. hw mod))
             (alt (.call HeadroomOverclockEngine. .derive '((cooldown-epochs . 9))))
             (d3  (.call alt .allocate 20000 5000)))
        (check (headroom-overclock-desc-usable-mib d1) => 28835)
        (check (headroom-overclock-desc-rolling-cold-layers d2) => 6)
        (check (headroom-overclock-desc-cooldown-epochs d3) => 9)
        (check (headroom-overclock-desc-headroom-mib d3) => 15000))
      ;; Fail-closed rejection of overflow ratios, invalid usable-ram-pct, cooldown=0, unknown key
      (check (thunk-raises?
               (lambda ()
                 (validate-headroom-overclock-preset!
                   (.o profile-id: 'bad usable-ram-pct: 88
                       hot-expert-pct: 30 amx-pretrans-pct: 30 spec-tree-pct: 20
                       cow-prefix-pct: 20 lookahead-ring-pct: 5
                       cooldown-epochs: 4 rolling-cold-layers: 0))))
             => #t)
      (check (thunk-raises?
               (lambda ()
                 (validate-headroom-overclock-preset!
                   (.o profile-id: 'bad-cd usable-ram-pct: 88
                       hot-expert-pct: 25 amx-pretrans-pct: 25 spec-tree-pct: 18
                       cow-prefix-pct: 18 lookahead-ring-pct: 14
                       cooldown-epochs: 0 rolling-cold-layers: 0))))
             => #t)
      (check (thunk-raises?
               (lambda ()
                 (json-proto-text HeadroomOverclockPresetContract "{\"bogus_key\":1}")))
             => #t))

    (test-case "REQ-JPROTO-24: Plane-1 concurrency-core 4 zero-digit L1 json-proto parity"
      (let ((exp-cc  (make-concurrency-profile-desc 'default-fanout-4 4 64 4 4 4 64 2 2 192 1 1))
            (exp-unb (make-memory-envelope-desc 'mem-unbounded 0 80 92 98 250 #t 0))
            (exp-4g  (make-memory-envelope-desc 'mem-27b-4g 4096 80 92 98 150 #t 12))
            (exp-5g  (make-memory-envelope-desc 'mem-27b-5g 5120 82 92 98 200 #t 0)))
        (check +ref-concurrency-default+ => exp-cc)
        (check +ref-mem-envelope-unbounded+ => exp-unb)
        (check +ref-mem-envelope-27b-4g+ => exp-4g)
        (check +ref-mem-envelope-27b-5g+ => exp-5g)
        ;; Exact FNV-64 digest parity
        (check (mix-concurrency-profile-fnv64 14695981039346656037 +ref-concurrency-default+)
               => (mix-concurrency-profile-fnv64 14695981039346656037 exp-cc))
        (check (mix-memory-envelope-fnv64 14695981039346656037 +ref-mem-envelope-27b-4g+)
               => (mix-memory-envelope-fnv64 14695981039346656037 exp-4g))
        (check (mix-memory-envelope-fnv64 14695981039346656037 +ref-mem-envelope-27b-5g+)
               => (mix-memory-envelope-fnv64 14695981039346656037 exp-5g))
        ;; Genuine 4-field POO delta JSON inheritance (`tight-low` & `tight-high` omit shared slots)
        (let ((raw-low  (read-json-file "profiles/inference/specs/memory-envelope-tight-low.json"))
              (raw-high (read-json-file "profiles/inference/specs/memory-envelope-tight-high.json")))
          (check (hash-length raw-low) => 4)
          (check (hash-length raw-high) => 4)
          (check (hash-key? raw-low "hard-pct") => #f)
          (check (hash-key? raw-high "hard-pct") => #f)
          (check (hash-key? raw-high "rolling-cold-layers") => #f)
          (check (.ref MemoryEnvelopeTightLowProfile. 'hard-pct) => 92)
          (check (.ref MemoryEnvelopeTightHighProfile. 'rolling-cold-layers) => 0)
          (check (.call MemoryEnvelopeTightLowProfile. .to-desc) => exp-4g)
          (let* ((custom-env (.call MemoryEnvelopeTightLowProfile. .extend
                               (json-proto-text MemoryEnvelopePresetContract "{\"soft-pct\":85}")))
                 (cd (.call custom-env .to-desc)))
            (check (memory-envelope-desc-max-unified-mb cd) => 4096)
            (check (memory-envelope-desc-soft-pct cd) => 85)
            (check (memory-envelope-desc-hard-pct cd) => 92)
            (check (memory-envelope-desc-rolling-cold-layers cd) => 12)))
        ;; Round-trip `.to-json` / `proto->json-hash` parity
        (let ((jh (.call MemoryEnvelopeTightHighProfile. .to-json)))
          (check (hash-get jh "max-unified-mb") => 5120)
          (check (hash-get jh "soft-pct") => 82)
          (check (hash-get jh "hard-pct") => 92)
          (check (hash-get jh "crit-pct") => 98)))
      ;; Fail-closed watermark inversion, pool bounds, and unknown key rejection
      (check (thunk-raises?
               (lambda ()
                 (memory-envelope-preset-proto->desc
                   (json-proto-text MemoryEnvelopePresetContract
                     "{\"id\":\"bad\",\"max-unified-mb\":4096,\"soft-pct\":92,\"hard-pct\":92,\"crit-pct\":98,\"probe-interval-ms\":200,\"preempt-on-hard?\":true,\"rolling-cold-layers\":0}"))))
             => #t)
      (check (thunk-raises?
               (lambda ()
                 (memory-envelope-preset-proto->desc
                   (json-proto-text MemoryEnvelopePresetContract
                     "{\"id\":\"bad2\",\"max-unified-mb\":4096,\"soft-pct\":85,\"hard-pct\":98,\"crit-pct\":95,\"probe-interval-ms\":200,\"preempt-on-hard?\":true,\"rolling-cold-layers\":0}"))))
             => #t)
      (check (thunk-raises?
               (lambda ()
                 (concurrency-preset-proto->desc
                   (json-proto-text ConcurrencyPresetContract
                     "{\"id\":\"badw\",\"pool-workers\":0,\"pool-scratch-cap\":64,\"min-batch-tokenize\":4,\"min-batch-c4-compile\":4,\"min-batch-cold-dfa\":4,\"min-batch-warm-dfa\":64,\"min-batch-sample\":2,\"min-batch-spec-verify\":2,\"kv-slice-slabs\":192,\"io-prefetch-lanes\":1,\"cont-vm-quanta-per-tick\":1}"))))
             => #t)
      (check (thunk-raises?
               (lambda ()
                 (json-proto-text ConcurrencyPresetContract "{\"unknown_slot\":9}")))
             => #t))

    (test-case "REQ-JPROTO-25: 50 canonical zero-digit JSON prototypes, zero mop & modularity gates"
      ;; All 3 legacy forwarding shims purged (`ADR-0152`, `ADR-0155`, `ADR-0161`); sole canonical Plane-1 codec
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      (check (file-exists? "models/mtl-graph/json-proto.ss") => #f)
      (check (file-exists? "server/http-plane/features/cluster-gateway/protocol-json-proto.ss") => #f)
      (check (procedure? record-defaults) => #t)
      (check (procedure? record-extend) => #t)
      (check (procedure? json-proto-file) => #t)
      (check (procedure? json-proto-decode) => #t)
      ;; Zero `:clan/poo/mop` imports across active codec surfaces & lean core modules
      (for-each
        (lambda (f) (check (sexp-file-imports-mop? f) => #f))
        '("profiles/inference/json-proto-codec.ss"
          "profiles/inference/headroom-overclock.ss"
          "profiles/inference/concurrency-core.ss"
          "runtime/residency/serving-manifest-proto.ss"))
      ;; Comment-invariant AST scan across all canonical owners (0 orphans)
      (let-values (((m-js p-js _i-js all) (sexp-scan-canonical-json-protos)))
        (let* ((hyg         (audit-repo-modularity-hygiene))
               (h-js        (sexp-scan-json-protos "profiles/inference/headroom-overclock.ss"))
               (cc-js       (sexp-scan-json-protos "profiles/inference/concurrency-core.ss"))
               (sp-js       (sexp-scan-json-protos "profiles/inference/spec-profile.ss"))
               (on-disk     (hash-get hyg "on_disk_jsons"))
               (prof-rt     (hash-get hyg "prof_imp_rt"))
               (rt-srv      (hash-get hyg "rt_srv"))
               (exec-digits (hash-get hyg "exec_digits"))
               (json-digits (hash-get hyg "json_digits"))
               (top-srv-ss  (hash-get hyg "top_srv_ss"))
               (top-bin     (hash-get hyg "top_bin"))
               (exe-slots   (hash-get hyg "exe_slots"))
               (max-loc     (hash-get hyg "max_server_loc")))
          (check (>= (length m-js) 12) => #t)
          (check (length m-js) => (hash-get hyg "manifest_disk_jsons"))
          (check (length p-js) => 6)
          (check (length h-js) => 4)
          (check (length cc-js) => 4)
          (check (length sp-js) => 4)
          (check (length all) => on-disk)
          (for-each (lambda (f) (check (file-exists? f) => #t)) all)
          (displayln "ADR-0144-MODULARITY-GATE | canonical_jsons=" (length all) " | prof_imp_rt=" prof-rt
                     " | rt_srv=" rt-srv
                     " | exec_digits=" exec-digits
                     " | json_digits=" json-digits
                     " | top_srv_ss=" top-srv-ss
                     " | top_bin=" top-bin
                     " | exe_slots=" exe-slots
                     " | max_server_loc=" max-loc)
          (check prof-rt => 0)
          (check rt-srv => 0)
          (check exec-digits => 0)
          (check json-digits => 0)
          (check top-srv-ss => 0)
          (check top-bin => 0)
          (check exe-slots => 1)
          (check (fx< max-loc 800) => #t))))))
