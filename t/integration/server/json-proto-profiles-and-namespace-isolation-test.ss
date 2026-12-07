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
        (prefix-in :tao3k/kontinuum/profiles/inference/json-proto-codec p1.)
        :tao3k/kontinuum/runtime/residency/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/multi-island-route-and-fingerprint-policy
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum)

(def (%find-sub hay needle start)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i start))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring hay i (fx+ i nn)) needle) i)
       (else (lp (fx+ i 1)))))))

(def (%read-all-text port)
  (let ((buf (make-u8vector 4096))
        (chunks '()))
    (let lp ()
      (let ((n (read-subu8vector buf 0 4096 port)))
        (if (fx> n 0)
          (let ((slice (make-u8vector n)))
            (subu8vector-move! buf 0 n slice 0)
            (set! chunks (cons (bytes->string slice) chunks))
            (lp))
          (apply string-append (reverse chunks)))))))

(def (%tcp-roundtrip port method path (body ""))
  (let* ((body-bytes (string->bytes body))
         (req (string-append
                method " " path " HTTP/1.1\r\n"
                "Host: 127.0.0.1:" (number->string port) "\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length body-bytes)) "\r\n"
                "Connection: close\r\n\r\n"))
         (rbytes (string->bytes req))
         (conn (open-tcp-client (list server-address: "127.0.0.1"
                                      port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) conn)
      (when (fx> (u8vector-length body-bytes) 0)
        (write-subu8vector body-bytes 0 (u8vector-length body-bytes) conn))
      (force-output conn)
      (let* ((txt  (%read-all-text conn))
             (sep  (%find-sub txt "\r\n\r\n" 0))
             (hdr  (if sep (substring txt 0 sep) txt))
             (resp (if sep (substring txt (fx+ sep 4) (string-length txt)) ""))
             (sp1  (%find-sub hdr " " 0))
             (sp2  (and sp1 (%find-sub hdr " " (fx+ sp1 1))))
             (code (if (and sp1 sp2)
                     (string->number (substring hdr (fx+ sp1 1) sp2))
                     0)))
        (values code hdr resp))
      (finally
        (with-catch (lambda (_) #f) (lambda () (close-port conn)))))))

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

(def (%run-shell-trimmed cmd)
  (let* ((p (open-process
              (list path: "/bin/sh"
                    arguments: (list "-c" (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
                    stdout-redirection: #t
                    stderr-redirection: #f)))
         (out (read-line p #f)))
    (process-status p)
    (close-port p)
    (if (string? out)
      (let* ((s out)
             (n (string-length s)))
        (let lp-l ((l 0))
          (if (and (fx< l n) (char-whitespace? (string-ref s l)))
            (lp-l (fx+ l 1))
            (let lp-r ((r n))
              (if (and (fx> r l) (char-whitespace? (string-ref s (fx- r 1))))
                (lp-r (fx- r 1))
                (substring s l r))))))
      "")))

;; Mirror `dev/build-smp-serve.ss` `scan-json-proto!` discovery on a `.ss` file.
(def (%scan-file-json-protos (src-path : :string))
  (let ((dir (path-directory src-path))
        (found '()))
    (def (walk expr)
      (when (pair? expr)
        (if (and (eq? (car expr) 'json-proto)
                 (pair? (cdr expr))
                 (pair? (cddr expr))
                 (string? (caddr expr)))
          (set! found (cons (path-expand (caddr expr) dir) found))
          (begin (walk (car expr)) (walk (cdr expr))))))
    (call-with-input-file src-path
      (lambda (p)
        (let lp ((form (read p)))
          (unless (eof-object? form)
            (walk form)
            (lp (read p))))))
    (reverse found)))

(def json-proto-profiles-and-namespace-isolation-test
  (test-suite "ADR-0138 Plane-1 json-proto Codec, Reserved Namespaces, Router CLI & Profile Migration"

    (test-case "REQ-JPROTO-6: Plane-1 ProtoSymbol/ProtoSymbolEnum & transparent Plane-2 re-export"
      ;; Plane-2 re-exports exact same contract objects from Plane 1
      (check (eq? ProtoSymbol p1.ProtoSymbol) => #t)
      (check (eq? ProtoString p1.ProtoString) => #t)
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
            (check (and (%find-sub usage tok 0) #t) => #t))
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
      ;; Cross-parity against upstream `server/idwr-mesh/protocols/cluster-router-policy.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/idwr-mesh/protocols/cluster-router-policy.json"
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
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/serving/protos")))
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
      (let* ((m-jsons (%scan-file-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (c-jsons (%scan-file-json-protos "profiles/platforms/cuda-nvidia.ss"))
             (o-jsons (%scan-file-json-protos "profiles/inference/openjev-compact.ss"))
             (all-jsons (append m-jsons c-jsons o-jsons))
             (m-disk    (string->number (%run-shell-trimmed "fd -e json . runtime/residency/manifests | wc -l"))))
        (check (>= (length m-jsons) 10) => #t)
        (check (length m-jsons) => m-disk)
        (check (length c-jsons) => 2)
        (check (length o-jsons) => 5)
        (check (length all-jsons) => (+ (length m-jsons) 7))
        (for-each (lambda (f) (check (file-exists? f) => #t)) all-jsons))
      (let* ((prof-rt     (string->number
                            (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/(runtime|server)' profiles/ || true; } | wc -l")))
             (rt-srv      (string->number
                            (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/server' runtime/ || true; } | wc -l")))
             (exec-digits (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss . compiler kernel models profiles reasoning runtime scenarios server; fd -e ss -d 1 . csrc; } | { grep -E '[0-9]' || true; } | wc -l")))
             (json-digits (string->number
                            (%run-shell-trimmed
                              "fd -e json . runtime/residency/manifests profiles | { grep -E '[0-9]' || true; } | wc -l")))
             (top-srv-ss  (string->number
                            (%run-shell-trimmed "fd -d 1 -e ss . server | wc -l")))
             (top-bin     (if (file-exists? "bin") 1 0))
             (exe-slots   (string->number
                            (%run-shell-trimmed "{ rg -n '\\(exe:' server/*/build.ss || true; } | wc -l")))
             (max-loc     (string->number
                            (%run-shell-trimmed
                              "fd -e ss . server -X wc -l | awk '$2 != \"total\" {print $1}' | sort -rn | head -n 1"))))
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
