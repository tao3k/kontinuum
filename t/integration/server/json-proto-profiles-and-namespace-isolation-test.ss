;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Loopback TCP, Layering & Bit-Exact Profile Parity E2E Verification
;;; for ADR-0138 (`REQ-JPROTO-6..10`):
;;;   - REQ-JPROTO-6: Plane-1 `profiles/inference/json-proto-codec` promotion,
;;;     `ProtoSymbol` & `ProtoSymbolEnum`, transparent Plane-2 re-export, zero
;;;     upward mount imports (`PROFILES_IMPORTS_RUNTIME=0`).
;;;   - REQ-JPROTO-7: Cross-island `reserved-namespaces` isolation (`6+1+7=14`,
;;;     55 cross-island pairs), closing unused-subpath hijacking (`/v1/emmu/unused`).
;;;   - REQ-JPROTO-8: `REQ-IDWR-95` single-binary `kontinuum router` convergence
;;;     (`5` flags -> `31` total CLI flags), `ClusterRouterSurfaceProfile.`
;;;     (`11` entries / `12` live routes), strict single-segment lookup against
;;;     Audit F24, live `GET /v1/serving/protos` discovery projection.
;;;   - REQ-JPROTO-9: Bit-for-bit structural & FNV-64 digest parity for
;;;     `profiles/platforms/cuda-nvidia.ss` (nested `hardware` POO inheritance)
;;;     and `profiles/inference/openjev-compact.ss` (5 POO prototypes).
;;;   - REQ-JPROTO-10: `scan-json-proto!` tracks all 17 canonical zero-digit
;;;     L1 JSON prototypes + permanent modularity & zero-digit hygiene gate.

(export json-proto-profiles-and-namespace-isolation-test)

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .ref .slot?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/multi-island-route-and-fingerprint-policy
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum
        "./manifest-contract-test-kit.ss")

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0138" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0138" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def json-proto-profiles-and-namespace-isolation-test
  (test-suite "ADR-0138 Plane-1 json-proto Codec, Reserved Namespaces, Router CLI & Profile Migration"

    (test-case "REQ-JPROTO-6: Plane-1 ProtoSymbol/ProtoSymbolEnum & transparent Plane-2 re-export"
      ;; Single canonical Plane-1 codec (legacy Plane-2 forwarding shim deleted)
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      (let* ((c (ProtoRecord
                  (list (list 'id   ProtoSymbol 'base)
                        (list 'mode (ProtoSymbolEnum '(fast audit any)) 'any))))
             (o (json-proto-text c "{\"id\":\"cuda-sm89\",\"mode\":\"audit\"}"))
             (h (proto->json-hash c o)))
        (check (.ref o 'id) => 'cuda-sm89)
        (check (symbol? (.ref o 'id)) => #t)
        (check (.ref o 'mode) => 'audit)
        (check (hash-get h "id") => "cuda-sm89")
        (check (hash-get h "mode") => "audit")
        ;; Fail-closed symbol validation
        (check-exception (json-proto-text c "{\"id\":\"\"}") true)
        (check-exception (json-proto-text c "{\"id\":123}") true)
        (check-exception (json-proto-text c "{\"mode\":\"bogus\"}") true)
        (check-exception (ProtoSymbolEnum '()) true)))

    (test-case "REQ-JPROTO-7: Cross-island reserved-namespaces (6+1+7=14) closes unused-subpath hijack"
      (check (length (proto-island-reserved-namespaces "microkernel")) => 6)
      (check (length (proto-island-reserved-namespaces "emmu")) => 1)
      (check (length (proto-island-reserved-namespaces "idwr")) => 7)
      (check (length (proto-all-reserved-namespaces)) => 14)
      (let ((ns-rep (verify-reserved-namespace-isolation))
            (ver    (verify-manifest-disjoint-and-ordered)))
        (check (hash-get ns-rep "isolated") => #t)
        (check (hash-get ns-rep "violation_count") => 0)
        (check (hash-get ns-rep "namespace_count") => 14)
        (check (hash-get ver "namespaces_isolated") => #t)
        (check (hash-get ver "reserved_namespace_count") => 14))
      ;; Phase 86 self-reflection gap: Island 3 injecting unused `/v1/emmu/unused` MUST fail-closed!
      (let-values (((ok-emmu _c1 r1)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "hijack-emmu-unused")
                            ("extra-routes"
                             (list (hash ("path" "/v1/emmu/unused")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0138")))))))
                   ((ok-cluster _c2 r2)
                    (validate-island-manifest-extension
                      IslandEmmuProfile.
                      (hash ("island-id" "hijack-cluster-unused")
                            ("extra-routes"
                             (list (hash ("path" "/v1/cluster/hijack")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0138")))))))
                   ((ok-ns-overlap _c3 r3)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "hijack-emmu-ns")
                            ("extra-reserved-namespaces" '("/v1/emmu/shadow/")))))
                   ((ok-concrete _c4 r4)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "concrete-emmu-collision")
                            ("extra-routes"
                             (list (hash ("path" "/v1/emmu/unified-wave/hijack")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0138")))))))
                   ((ok-valid _c5 r5)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "valid-cloud-ns")
                            ("extra-reserved-namespaces" '("/v1/cloud/"))
                            ("extra-routes"
                             (list (hash ("path" "/v1/cloud/probe")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0138"))))))))
        (check ok-emmu => #f)
        (check (hash-get r1 "error") => "reserved-namespace-violation")
        (check ok-cluster => #f)
        (check (hash-get r2 "error") => "reserved-namespace-violation")
        (check ok-ns-overlap => #f)
        (check (hash-get r3 "error") => "reserved-namespace-violation")
        ;; Concrete prefix collision retains higher precedence over namespace error
        (check ok-concrete => #f)
        (check (hash-get r4 "error") => "cross-island-prefix-collision")
        ;; Disjoint extension + namespace succeeds cleanly
        (check ok-valid => #t)
        (check (hash-get r5 "island_reserved_namespace_count") => 8)))

    (test-case "REQ-JPROTO-8: REQ-IDWR-95 router CLI, surface parity, Audit F24 single-segment & live TCP"
      ;; Single-binary `kontinuum router` / `cluster-router` dispatch & flags (monotonic wrt future overlays)
      (let ((rflags (proto-cli-router-canonical-flags)))
        (for-each
          (lambda (fl) (check (and (member fl rflags) #t) => #t))
          '("--host" "--port" "--backends" "--router-policy-file" "--admin-token"))
        (check (>= (length rflags) 5) => #t))
      (check (>= (+ (length (proto-cli-serve-flag-env-alist))
                    (length (proto-cli-mesh-all-flags))
                    (length (proto-cli-router-all-flags)))
                 31)
             => #t)
      (let-values (((m1 r1) (parse-kontinuum-cli-command '("router" "--backends" "http://127.0.0.1:19591")))
                   ((m2 r2) (parse-kontinuum-cli-command '("cluster-router" "--port" "19590"))))
        (check m1 => 'router)
        (check r1 => '("--backends" "http://127.0.0.1:19591"))
        (check m2 => 'router)
        (check r2 => '("--port" "19590")))
      (let ((usage (kontinuum-usage-string)))
        (for-each
          (lambda (tok)
            (check (str-contains? usage tok) => #t))
          '("kontinuum router" "--host" "--port" "--backends" "--router-policy-file" "--admin-token")))
      ;; Cluster router surface summary (base floor + arithmetic invariant, decoupled from child overlays)
      (let ((sum (proto-cluster-router-surface-summary)))
        (check (>= (hash-get sum "manifest_entries") 22) => #t)
        (check (>= (hash-get sum "post_count") 12) => #t)
        (check (>= (hash-get sum "get_count") 10) => #t)
        (check (hash-get sum "delete_count") => 1)
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "post_count") (hash-get sum "get_count") (hash-get sum "delete_count")))
        (check (>= (hash-get sum "order_constraint_count") 2) => #t)
        (check (hash-get sum "order_constraints_ok") => #t))
      (check (proto-cluster-router-route-lookup "GET" "/v1/cluster/policy") => 'none)
      (check (proto-cluster-router-route-lookup "GET" "/admin/cluster/nodes") => 'admin-bearer)
      (check (proto-cluster-router-route-lookup "POST" "/admin/cluster/reload-policy") => 'admin-bearer)
      (check (proto-cluster-router-route-lookup "POST" "/v1/responses?stream=1") => 'optional-u32)
      (check (proto-cluster-router-route-lookup "GET" "/v1/responses/resp_n0_1") => 'none)
      (check (proto-cluster-router-route-lookup "DELETE" "/v1/responses/resp_n0_1") => 'none)
      (check (proto-cluster-router-route-lookup "POST" "/v1/responses/resp_n0_1") => #f)
      (check (proto-cluster-router-route-lookup "GET" "/v1/responses/") => #f)
      (check (proto-cluster-router-route-lookup "GET" "/v1/responses/a/b") => #f)
      (check (proto-cluster-router-route-lookup "GET" "/v1/protocols/openai-responses-v1") => 'none)
      (check (proto-cluster-router-route-lookup "GET" "/v1/protocols/") => #f)
      (check (proto-cluster-router-route-lookup "GET" "/v1/protocols/../../admin/cluster/nodes") => #f)
      ;; Cross-parity against upstream `server/http-plane/features/cluster-gateway/protocols/cluster-router-policy.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/http-plane/features/cluster-gateway/protocols/cluster-router-policy.json"
                     (lambda (p) (read-line p #f))))
             (pol  (string->json txt opts)))
        (check (and (proto-cluster-router-route-lookup "GET" (hash-get pol "health-endpoint")) #t) => #t)
        (check (and (proto-cluster-router-route-lookup "GET" (hash-get pol "protocol-discovery-endpoint")) #t) => #t)
        (check (proto-island-three-route-lookup "POST" (hash-get pol "probe-endpoint")) => 'optional-u32))
      ;; Live loopback TCP check on `GET /v1/serving/protos`
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (gw   (new-unified-serving-gateway wt))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((code _h body) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
            (check code => 200)
            (let ((j (tl-parse-json body)))
              (check (hash-get j "ok") => #t)
              (check (hash-get (hash-get j "reserved_namespaces") "total") => 14)
              (check (hash-get (hash-get (hash-get j "cluster_router") "summary") "total_live_routes")
                     => (hash-get (proto-cluster-router-surface-summary) "total_live_routes"))
              (check (length (hash-get (hash-get (hash-get j "cli") "router") "flags"))
                     => (length (proto-cli-router-all-flags)))
              (check (hash-get (hash-get j "verification") "namespaces_isolated") => #t)))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-9: Bit-exact CUDA (nested hardware POO) & OpenJev-4B L1 JSON parity"
      ;; CUDA SM89 / SM90 exact counts, nested partial hardware inheritance & FNV-64 digest parity
      (check (.ref CudaHopperProfile. 'extends) => "cuda-ada")
      (check (length +cuda-sm89-q2t-rules+) => 12)
      (check (length +cuda-sm90-h100-rules+) => 12)
      (check (length +cuda-nvidia-staged-specs+) => 11)
      (check (equal? (car (reverse +cuda-sm89-q2t-rules+)) +genesis-0ulp-kernel-rule+) => #t)
      (check (equal? (car (reverse +cuda-sm90-h100-rules+)) +genesis-0ulp-kernel-rule+) => #t)
      ;; Hardware structs bit-identical (Hopper inherits `backend='cuda` & `max-sram-bytes=49152`)
      (check (equal? +ref-hw-cuda-sm89-24gb+
                     (make-hardware-profile-desc 'cuda-sm89-rtx4090-24gb 'cuda 'cuda-sm89 49152 24576 3072 512 16384 8))
             => #t)
      (check (equal? +ref-hw-cuda-sm90-80gb+
                     (make-hardware-profile-desc 'cuda-sm90-h100-80gb 'cuda 'cuda-sm90 49152 81920 16384 2048 65536 16))
             => #t)
      ;; Overlay equivalence: `overlay-kernel-profile` produces bit-identical record & FNV-64 digest
      (let ((ref-sm90 (overlay-kernel-profile
                        +kernel-profile-cuda-sm89+ 'cuda-sm90
                        silicon-target: 'cuda-sm90
                        replace-rules: +cuda-sm90-h100-rules+)))
        (check (equal? +kernel-profile-cuda-sm90+ ref-sm90) => #t)
        (check (kernel-profile-digest-fnv64 +kernel-profile-cuda-sm90+)
               => (kernel-profile-digest-fnv64 ref-sm90)))
      ;; Spot-check key SM89 & SM90 dispatch rules and staged specs
      (check (equal? (car +cuda-sm89-q2t-rules+)
                     (make-kernel-dispatch-rule 'linear 'q2t 'fast 2 65536 1 1048576 4096 #f 201 "cuda_q2t_gemm_bm8_float4"))
             => #t)
      (check (equal? (list-ref +cuda-sm90-h100-rules+ 9)
                     (make-kernel-dispatch-rule 'deltanet-ssm 'any 'fast 1 65536 1 1048576 24576 #f 211 "cuda_sm90_ssm_gdn_f16_fast"))
             => #t)
      (check (equal? (car (reverse +cuda-nvidia-staged-specs+))
                     (make-staged-kernel-spec 'qwen35-gdn-v-perm-0ulp 'hidden 4 4 8 #t #t))
             => #t)
      ;; OpenJev-4B 5 POO prototypes parity & absent-slot inheritance
      (check (.slot? DecisionRouterTransportPolicy. 'rpc-opcode) => #f)
      (check (.@ DecisionRouterTransportPolicy. mode) => 'single-host-unified)
      (check (.@ DecisionRouterTransportPolicy. openjev-quant) => 'mxfp4)
      (check (.@ DecisionRouterTransportPolicy. shared-tokenizer?) => #t)
      (check (.@ DecisionRouterTransportPolicy. tau-escape-milli) => 550)
      (check (.@ DecisionRouterTransportPolicy. lambda-fault) => 1.0)
      (check (.@ DecisionRouterTransportPolicy. lambda-burn) => 0.25)
      (check (.@ EnsembleDecisionRouterPolicy. mode) => 'ensemble-rpc-op16)
      (check (.@ EnsembleDecisionRouterPolicy. rpc-opcode) => 16)
      (check (.@ EnsembleDecisionRouterPolicy. tau-up-milli) => 750)
      (check (.@ EnsembleDecisionRouterPolicy. max-prefetch-mb) => 512)
      (check (.@ OpenJev4bDecisionProfile. profile-id) => 'openjev-4b-decision)
      (check (.@ OpenJev4bDecisionProfile. weight-dtype) => 'mxfp4)
      (check (.@ OpenJev4bDecisionProfile. n-layers) => 32)
      (check (.@ OpenJev4bDecisionProfile. hidden-dim) => 2560)
      (check (.@ OpenJev4bDecisionProfile. ssm-slot-bytes) => 4194304)
      (check (.@ OpenJev4bDecisionProfile. emmu-adaptive-custody?) => #t)
      (check (.@ OpenJev4bQ4DecisionProfile. profile-id) => 'openjev-4b-decision-q4)
      (check (.@ OpenJev4bQ4DecisionProfile. weight-dtype) => 'q4_0)
      (check (.@ OpenJev4bQ4DecisionProfile. n-layers) => 32)
      (check (.@ OpenJev4bQ2tDecisionProfile. profile-id) => 'openjev-4b-decision-q2t)
      (check (.@ OpenJev4bQ2tDecisionProfile. weight-dtype) => 'q2t)
      (check (.@ OpenJev4bQ2tDecisionProfile. writeback-bytes) => 96)
      ;; Plan bytecode emitter remains functional & fail-closed on bounds
      (check (and (openjev-4b-decision-plan-program 12 256) #t) => #t)
      (check-exception (openjev-4b-decision-plan-program 1 256) true))

    (test-case "REQ-JPROTO-10: Dirty-closure tracking across 17 JSON protos, layering & zero-digit gate"
      (let* ((hyg       (audit-repo-modularity-hygiene))
             (m-jsons   (sexp-scan-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (c-jsons   (sexp-scan-json-protos "profiles/platforms/cuda-nvidia.ss"))
             (o-jsons   (sexp-scan-json-protos "profiles/inference/openjev-compact.ss"))
             (all-jsons (append m-jsons c-jsons o-jsons))
             (m-disk    (hash-get hyg "manifest_disk_jsons")))
        (check (>= (length m-jsons) 10) => #t)
        (check (length m-jsons) => m-disk)
        (check (length c-jsons) => 2)
        (check (length o-jsons) => 5)
        (check (length all-jsons) => (+ (length m-jsons) 7))
        (for-each (lambda (f) (check (file-exists? f) => #t)) all-jsons))
      (let* ((hyg         (audit-repo-modularity-hygiene))
             (prof-rt     (hash-get hyg "prof_imp_rt"))
             (rt-srv      (hash-get hyg "rt_srv"))
             (exec-digits (hash-get hyg "exec_digits"))
             (json-digits (hash-get hyg "json_digits"))
             (top-srv-ss  (hash-get hyg "top_srv_ss"))
             (top-bin     (hash-get hyg "top_bin"))
             (exe-slots   (hash-get hyg "exe_slots"))
             (max-loc     (hash-get hyg "max_server_loc")))
        (displayln "ADR-0138-MODULARITY-GATE | prof_imp_rt=" prof-rt
                   " | rt_srv=" rt-srv
                   " | exec_digits=" exec-digits
                   " | json_digits=" json-digits
                   " | top_srv_ss=" top-srv-ss
                   " | top_bin=" top-bin
                   " | exe_slots=" exe-slots
                   " | max_server_loc=" max-loc)
        (check prof-rt => 0)
        (check json-digits => 0)
        (check (structural-zero-digit-hygiene-ok?
                 exec-digits top-srv-ss top-bin exe-slots rt-srv max-loc 0)
               => #t)))))
