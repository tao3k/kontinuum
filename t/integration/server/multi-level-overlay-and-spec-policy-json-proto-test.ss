;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0146 (`REQ-JPROTO-26..30`) True-SMP Integration & Parity Test:
;;;   - REQ-JPROTO-26: Lossless multi-level POO overlay accumulation
;;;                    (`compose-island-overlay`) across 3+ hops without
;;;                    parent mutation, explicit base-slot override reset,
;;;                    and `validate-island-manifest-extension` preservation.
;;;   - REQ-JPROTO-27: Zero-digit child delta overlay manifests for upstream
;;;                    `REQ-IDWR-100` (`cluster-router-rollout-overlay.json`,
;;;                    22 -> 27 entries / 28 live) and `ADR-0143`
;;;                    (`protocol-bridge-quorum-overlay.json`, 10 -> 15 entries,
;;;                    12 primary incl. 4 handoff + 5 quorum, 11 order constraints),
;;;                    immutable flat parent manifests, 1:1 upstream JSON parity,
;;;                    zero hardcoded route literals across all 3 server files,
;;;                    and live loopback TCP enforcement.
;;;   - REQ-JPROTO-28: Lazy POO subtype index lift on `IslandEmmuCoreProfile.`
;;;                    and `IslandMeshCoreProfile.` with isolated dynamic `.extend`.
;;;   - REQ-JPROTO-29: Plane-1 `profiles/inference/spec-profile.ss` 3-level delta
;;;                    JSON inheritance (`25 -> 9 -> {5, 5}` fields, 56 saved),
;;;                    bit-exact FNV-64 digests & u32vector parity, fail-closed
;;;                    ABI / Lean Thm 9 rejection, and `concurrency-core.ss`
;;;                    single-source schema-derived range validation.
;;;   - REQ-JPROTO-30: 56 canonical zero-digit JSON prototypes (0 orphans), zero
;;;                    `:clan/poo/mop` imports, and standing modularity gates.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .call .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener)

(export multi-level-overlay-and-spec-policy-json-proto-test)

(def (%trim-ws (s : :string))
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (char-whitespace? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (substring s lo hi)))

(def (%run-shell-trimmed (cmd : :string))
  (let* ((p (open-process
              (list path: "/bin/sh"
                    arguments: (list "-c" (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
                    stdout-redirection: #t
                    stderr-redirection: #f)))
         (out (read-line p #f)))
    (process-status p)
    (close-port p)
    (%trim-ws (if (string? out) out ""))))

(def (%find-sub (hay : :string) (ndl : :string) (start : :fixnum))
  (let ((hn (string-length hay))
        (nn (string-length ndl)))
    (let lp ((i start))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring hay i (fx+ i nn)) ndl) i)
       (else (lp (fx+ i 1)))))))

(def (%scan-file-json-protos (file-path : :string))
  (let* ((txt (call-with-input-file file-path (lambda (p) (read-line p #f))))
         (dir (path-directory file-path)))
    (let lp ((i 0) (acc '()))
      (let ((hit (%find-sub txt "(json-proto " i)))
        (if (not hit)
          (reverse acc)
          (let ((q1 (%find-sub txt "\"" hit)))
            (if (not q1)
              (reverse acc)
              (let ((q2 (%find-sub txt "\"" (fx+ q1 1))))
                (if (not q2)
                  (reverse acc)
                  (let ((rel (substring txt (fx+ q1 1) q2)))
                    (if (and (fx> (string-length rel) 5)
                             (string=? (substring rel (fx- (string-length rel) 5) (string-length rel)) ".json"))
                      (lp (fx+ q2 1) (cons (path-expand rel dir) acc))
                      (lp (fx+ q2 1) acc))))))))))))

(def (%raises? thunk)
  (try (begin (thunk) #f)
       (catch (_e) #t)))

(def (%read-json-file path)
  (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
         (txt  (call-with-input-file path (lambda (p) (read-line p #f)))))
    (string->json txt opts)))

(def (%sexp-has-symbol? expr target)
  (cond
   ((eq? expr target) #t)
   ((pair? expr) (or (%sexp-has-symbol? (car expr) target)
                     (%sexp-has-symbol? (cdr expr) target)))
   (else #f)))

(def (%imports-mop? path)
  (call-with-input-file path
    (lambda (p)
      (let lp ()
        (let ((form (read p)))
          (cond
           ((eof-object? form) #f)
           ((and (pair? form) (eq? (car form) 'import)
                 (%sexp-has-symbol? (cdr form) ':clan/poo/mop))
            #t)
           (else (lp))))))))

(def (%route-index-of routes path)
  (let lp ((xs routes) (i 0))
    (cond
     ((null? xs) #f)
     ((string=? (hash-get (car xs) "prefix") path) i)
     (else (lp (cdr xs) (fx+ i 1))))))

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0146" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0146" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%read-all-text port)
  (let ((buf (make-u8vector 4096))
        (chunks '()))
    (let lp ()
      (let ((n (read-subu8vector buf 0 4096 port)))
        (if (fx> n 0)
          (let ((slice (make-u8vector n)))
            (subu8vector-move! buf 0 n slice 0)
            (set! chunks (cons slice chunks))
            (lp))
          (let* ((ordered (reverse chunks))
                 (total (let sum ((xs ordered) (a 0))
                          (if (null? xs) a (sum (cdr xs) (fx+ a (u8vector-length (car xs)))))))
                 (out (make-u8vector total)))
            (let fill ((xs ordered) (off 0))
              (unless (null? xs)
                (let* ((v (car xs))
                       (k (u8vector-length v)))
                  (subu8vector-move! v 0 k out off)
                  (fill (cdr xs) (fx+ off k)))))
            (bytes->string out)))))))

(def (%tcp-roundtrip port method target (body ""))
  (let* ((bbytes (string->bytes body))
         (req    (string-append
                   method " " target " HTTP/1.1\r\n"
                   "Host: 127.0.0.1\r\n"
                   "Connection: close\r\n"
                   (if (fx> (u8vector-length bbytes) 0)
                     (string-append "Content-Type: application/json\r\n"
                                    "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n")
                     "Content-Length: 0\r\n")
                   "\r\n"))
         (rbytes (string->bytes req))
         (conn   (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) conn)
      (when (fx> (u8vector-length bbytes) 0)
        (write-subu8vector bbytes 0 (u8vector-length bbytes) conn))
      (force-output conn)
      (let* ((raw  (%read-all-text conn))
             (sep  (%find-sub raw "\r\n\r\n" 0))
             (hdr  (if sep (substring raw 0 sep) raw))
             (resp (if sep (substring raw (fx+ sep 4) (string-length raw)) ""))
             (sp1  (%find-sub hdr " " 0))
             (code (if (and sp1 (fx<= (fx+ sp1 4) (string-length hdr)))
                     (string->number (substring hdr (fx+ sp1 1) (fx+ sp1 4)))
                     0)))
        (values code hdr resp))
      (finally
        (with-catch (lambda (_) #f) (lambda () (close-port conn)))))))

(def (%mk-route path meth seal role)
  (hash ("path" path) ("match" "exact") ("methods" (list meth))
        ("tenant-seal" seal) ("sse" #f) ("role" role) ("adr" "ADR-0146")))

(def multi-level-overlay-and-spec-policy-json-proto-test
  (test-suite "ADR-0146 Multi-Level Overlay Accumulation, Rollout/Quorum & Spec Policy json-proto"

    (test-case "REQ-JPROTO-26: Lossless multi-level POO overlay accumulation & base-override reset"
      (let* ((surf-n (hash-get (.call ClusterRouterSurfaceProfile. .summary) "manifest_entries"))
             (hop2 (.call ClusterRouterSurfaceProfile. .extend
                     (hash ("island-id" "router-hop-two")
                           ("extra-routes" (list (%mk-route "/admin/cluster/custom/hop-two" "POST" "admin-bearer" "cluster-admin-post"))))))
             (hop3 (.call hop2 .extend
                     (hash ("island-id" "router-hop-three")
                           ("extra-routes" (list (%mk-route "/admin/cluster/custom/hop-three" "GET" "admin-bearer" "cluster-admin-get"))))))
             (reset (.call hop3 .extend
                      (hash ("island-id" "router-reset")
                            ("routes" (list (%mk-route "/healthz" "GET" "none" "probe-get")))
                            ("extra-routes" (list (%mk-route "/readyz" "GET" "none" "probe-get")))))))
        ;; Parent prototypes stay strictly immutable across hops (relative checks decoupled from newer overlays)
        (check (hash-get (.call ClusterRouterBaseProfile. .summary) "manifest_entries") => 22)
        (check (>= surf-n 27) => #t)
        (check (hash-get (.call ClusterRouterSurfaceProfile. .summary) "manifest_entries") => surf-n)
        ;; Every intermediate overlay (+ hop2 + hop3) preserved!
        (check (hash-get (.call hop2 .summary) "manifest_entries") => (fx+ surf-n 1))
        (check (hash-get (.call hop3 .summary) "manifest_entries") => (fx+ surf-n 2))
        (check (.call hop3 .lookup "GET" "/healthz") => 'none)
        (check (.call hop3 .lookup "POST" "/admin/cluster/rollout/start") => 'admin-bearer)
        (check (.call hop3 .lookup "POST" "/admin/cluster/custom/hop-two") => 'admin-bearer)
        (check (.call hop3 .lookup "GET" "/admin/cluster/custom/hop-three") => 'admin-bearer)
        (check (.call ClusterRouterSurfaceProfile. .lookup "POST" "/admin/cluster/custom/hop-two") => #f)
        (check (.call ClusterRouterBaseProfile. .lookup "POST" "/admin/cluster/rollout/start") => #f)
        ;; Serialized JSON reflects base 22 + accumulated `(surf-n - 22) + 2` extra-routes
        (let ((hj (.call hop3 .to-json)))
          (check (length (hash-get hj "routes")) => 22)
          (check (length (hash-get hj "extra-routes")) => (fx+ (fx- surf-n 22) 2)))
        ;; Explicit `routes` base override resets prior accumulated `extra-routes`
        (check (hash-get (.call reset .summary) "manifest_entries") => 2)
        (check (.call reset .lookup "POST" "/admin/cluster/rollout/start") => #f)
        (check (.call reset .lookup "GET" "/readyz") => 'none))
      ;; `validate-island-manifest-extension` returns a composed prototype retaining intermediate layers
      (let-values (((ok? comp rep)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "idwr-hop")
                            ("extends" "island-mesh-standard")
                            ("extra-routes" (list (%mk-route "/admin/cluster/ext-check" "GET" "admin-bearer" "cluster-admin-get")))))))
        (check ok? => #t)
        (check (hash-get rep "island_route_count") => 26)
        (check (length (island-effective-routes comp)) => 26)
        (check (.call comp .lookup "GET" "/admin/cluster/ext-check") => 'admin-bearer)
        (check (.call comp .lookup "GET" "/v1/protocols") => 'none)
        (check (.call IslandMeshProfile. .lookup "GET" "/admin/cluster/ext-check") => #f)))

    (test-case "REQ-JPROTO-27: REQ-IDWR-100 & ADR-0143 child delta overlays, upstream parity & TCP E2E"
      ;; Flat parent manifests kept untouched; overlays hold only `extra-*` deltas
      (let ((r-base (%read-json-file "runtime/residency/manifests/cluster-router-surface.json"))
            (r-ov   (%read-json-file "runtime/residency/manifests/cluster-router-rollout-overlay.json"))
            (b-base (%read-json-file "runtime/residency/manifests/distributed-protocol-bridge.json"))
            (b-ov   (%read-json-file "runtime/residency/manifests/protocol-bridge-quorum-overlay.json")))
        (check (length (hash-get r-base "routes")) => 22)
        (check (hash-key? r-ov "routes") => #f)
        (check (length (hash-get r-ov "extra-routes")) => 5)
        (check (length (hash-get b-base "routes")) => 10)
        (check (hash-key? b-ov "routes") => #f)
        (check (length (hash-get b-ov "extra-routes")) => 5)
        (check (length (hash-get b-ov "extra-order-constraints")) => 5))
      ;; Base (exact) vs composed (monotonic wrt subsequent child overlays) summary counts
      (let ((rb (.call ClusterRouterBaseProfile. .summary))
            (rc (proto-cluster-router-surface-summary))
            (bb (.call DistributedProtocolBridgeBaseProfile. .summary))
            (bc (proto-protocol-bridge-surface-summary)))
        (check (hash-get rb "manifest_entries") => 22)
        (check (hash-get rb "total_live_routes") => 23)
        (check (>= (hash-get rc "manifest_entries") 27) => #t)
        (check (>= (hash-get rc "post_count") 16) => #t)
        (check (>= (hash-get rc "get_count") 11) => #t)
        (check (hash-get rc "delete_count") => 1)
        (check (hash-get rc "total_live_routes")
               => (+ (hash-get rc "post_count") (hash-get rc "get_count") (hash-get rc "delete_count")))
        (check (hash-get rc "order_constraints_ok") => #t)
        (check (hash-get bb "manifest_entries") => 10)
        (check (hash-get bb "primary_count") => 7)
        (check (hash-get bb "quorum_count") => 0)
        (check (hash-get bb "order_constraint_count") => 6)
        (check (>= (hash-get bc "manifest_entries") 15) => #t)
        (check (>= (hash-get bc "primary_count") 12) => #t)
        (check (hash-get bc "handoff_count") => 4)
        (check (hash-get bc "quorum_count") => 5)
        (check (hash-get bc "fallback_count") => 3)
        (check (hash-get bc "total_live_routes")
               => (+ (hash-get bc "post_count") (hash-get bc "get_count")))
        (check (hash-get bc "total_live_routes")
               => (+ (hash-get bc "primary_count") (hash-get bc "fallback_count")))
        (check (>= (hash-get bc "order_constraint_count") 11) => #t)
        (check (hash-get bc "order_constraints_ok") => #t))
      ;; 1:1 cross-parity against read-only upstream `cluster-rollout-orchestrator.json` (REQ-IDWR-100)
      (let ((ro (%read-json-file "server/idwr-mesh/protocols/cluster-rollout-orchestrator.json")))
        (check (proto-cluster-router-route-lookup "GET" (hash-get ro "status-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get ro "status-endpoint")) => #f)
        (for-each
          (lambda (k)
            (let ((ep (hash-get ro k)))
              (check (proto-cluster-router-route-lookup "POST" ep) => 'admin-bearer)
              (check (proto-cluster-router-route-lookup "GET" ep) => #f)))
          '("start-endpoint" "step-endpoint" "abort-endpoint" "load-endpoint")))
      ;; 1:1 cross-parity against read-only upstream `kontinuum-emmu-quorum-failover.json` (ADR-0143)
      (let* ((qf  (%read-json-file "server/idwr-mesh/protocols/kontinuum-emmu-quorum-failover.json"))
             (rts (hash-get qf "routes"))
             (ord (proto-protocol-bridge-routes))
             (pfx-idx (%route-index-of ord "/v1/protocols/"))
             (root-idx (%route-index-of ord "/v1/protocols")))
        (let ((prim-n (hash-get (proto-protocol-bridge-surface-summary) "primary_count")))
          (check (length rts) => 5)
          (check pfx-idx => prim-n)
          (check root-idx => (fx+ prim-n 1)))
        (for-each
          (lambda (spec)
            (let* ((sp   (%find-sub spec " " 0))
                   (meth (substring spec 0 sp))
                   (path (substring spec (fx+ sp 1) (string-length spec)))
                   (want-seal (if (string=? meth "POST") 'required-u32 'none))
                   (ridx (%route-index-of ord path)))
              (check (and ridx (fx< ridx pfx-idx)) => #t)
              (check (proto-protocol-bridge-primary-route? meth path) => #t)
              (check (proto-protocol-bridge-route-lookup meth path #t) => want-seal)
              (check (proto-protocol-bridge-route-lookup meth path #f) => want-seal)
              ;; Pairwise disjoint path classification
              (check (proto-protocol-bridge-quorum-path? path) => #t)
              (check (proto-protocol-bridge-quorum-path? (string-append path "?q=1")) => #t)
              (check (proto-protocol-bridge-handoff-path? path) => #f)
              (check (proto-protocol-bridge-protocol-path? path) => #f)))
          rts))
      ;; Direct Island-2 multi-segment traversal rejection
      (check (proto-protocol-bridge-quorum-path? "/v1/protocols/quorum/a/b") => #f)
      (check (proto-protocol-bridge-protocol-path? "/v1/protocols/quorum/a/b") => #f)
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/quorum/a/b" "") => #f)
      ;; Zero hardcoded quorum/handoff/negotiate/load literals left in all 3 server modules
      (for-each
        (lambda (sf)
          (let ((src (call-with-input-file sf (lambda (p) (read-line p #f)))))
            (check (%find-sub src "\"/v1/protocols/quorum/" 0) => #f)
            (check (%find-sub src "\"/v1/protocols/handoff/" 0) => #f)
            (check (%find-sub src "\"/v1/protocols/negotiate\"" 0) => #f)
            (check (%find-sub src "\"/v1/protocols/load\"" 0) => #f)))
        '("server/delta-strata/microkernel-serving.ss"
          "server/delta-strata/unified-http-listener.ss"
          "server/http-plane/emmu-unified-serving-plane.ss"))
      ;; Live loopback TCP listener check on all 5 ADR-0143 quorum routes + /v1/serving/protos
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock-emmu (lambda (_m p _b)
                          (values 200 "application/json"
                                  (string-append "{\"ok\":true,\"path\":\"" p "\"}"))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/protocols/quorum/telemetry")))
            (check code => 200)
            (check (hash-get (tl-parse-json body) "path") => "/v1/protocols/quorum/telemetry"))
          (for-each
            (lambda (ep)
              (let-values (((c-ok _h1 _b1) (%tcp-roundtrip port "POST" ep "{\"tenant_domain\":19}")))
                (check c-ok => 200))
              (let-values (((c-no _h2 _b2) (%tcp-roundtrip port "POST" ep "{}")))
                (check c-no => 403)))
            '("/v1/protocols/quorum/lease"
              "/v1/protocols/quorum/circuit/step"
              "/v1/protocols/quorum/tx/step"
              "/v1/protocols/quorum/failover-orchestrate"))
          (let-values (((c-bad _h _b) (%tcp-roundtrip port "GET" "/v1/protocols/quorum/a/b")))
            (check c-bad => 404))
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/serving/protos")))
            (check code => 200)
            (let* ((j  (tl-parse-json body))
                   (pb (hash-get (hash-get j "protocol_bridge") "summary"))
                   (cr (hash-get (hash-get j "cluster_router") "summary")))
              (let ((epb (proto-protocol-bridge-surface-summary))
                    (ecr (proto-cluster-router-surface-summary)))
                (check (hash-get j "total_manifest_entries") => 64)
                (check (hash-get cr "manifest_entries") => (hash-get ecr "manifest_entries"))
                (check (hash-get cr "total_live_routes") => (hash-get ecr "total_live_routes"))
                (check (hash-get pb "manifest_entries") => (hash-get epb "manifest_entries"))
                (check (hash-get pb "primary_count") => (hash-get epb "primary_count"))
                (check (hash-get pb "quorum_count") => 5)
                (check (hash-get pb "order_constraint_count") => (hash-get epb "order_constraint_count")))))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-28: Island-2 & Island-3 lazy POO subtype lift & isolated .extend"
      (check (proto-total-manifest-count) => 64)
      (let* ((existing-i2-get (car (proto-island-two-get-routes)))
             (ext-i2 (.call IslandEmmuProfile. .extend
                       (hash ("island-id" "emmu-lazy-child")
                             ("extra-routes" (list (%mk-route "/v1/emmu/custom-lazy-probe" "POST" "required-u32" "tenant-emmu-post"))))))
             (ext-i3 (.call IslandMeshProfile. .extend
                       (hash ("island-id" "idwr-lazy-child")
                             ("extra-routes" (list (%mk-route "/admin/custom-lazy-i3" "POST" "admin-bearer" "custom-admin-post")))))))
        (check (.call ext-i2 .lookup "POST" "/v1/emmu/custom-lazy-probe") => 'tenant-post)
        (check (and (.call ext-i2 .lookup "GET" existing-i2-get) #t) => #t)
        (check (proto-island-two-route-lookup "POST" "/v1/emmu/custom-lazy-probe") => #f)
        (check (.call ext-i3 .lookup "POST" "/admin/custom-lazy-i3") => 'admin-bearer)
        (check (.call ext-i3 .role "POST" "/admin/custom-lazy-i3") => 'custom-admin-post)
        (check (.call ext-i3 .allowed? "POST" "/admin/custom-lazy-i3") => #t)
        (check (.call ext-i3 .allowed? "GET" "/admin/custom-lazy-i3") => #f)
        (check (proto-island-three-route-lookup "POST" "/admin/custom-lazy-i3") => #f)
        (check (proto-island-three-route-role "POST" "/admin/custom-lazy-i3") => 'rejected)
        (check (proto-island-three-route-deprecated? "/v1/8d/legacy") => #t)
        (check (proto-island-three-route-successor "/v1/8d/legacy") => "/v1/responses")))

    (test-case "REQ-JPROTO-29: Plane-1 spec-profile 3-level delta inheritance & concurrency schema ranges"
      ;; Raw JSON key counts confirm genuine 3-level delta inheritance (25 + 9 + 5 + 5 = 44 vs 100 flat)
      (let ((j0 (%read-json-file "profiles/inference/specs/spec-policy-gqa-code-edit.json"))
            (j1 (%read-json-file "profiles/inference/specs/spec-policy-hybrid-ssm.json"))
            (j2 (%read-json-file "profiles/inference/specs/spec-policy-hybrid-ssm-moe.json"))
            (j3 (%read-json-file "profiles/inference/specs/spec-policy-tight-mem.json")))
        (check (hash-length j0) => 25)
        (check (hash-length j1) => 9)
        (check (hash-length j2) => 5)
        (check (hash-length j3) => 5)
        (for-each
          (lambda (jh)
            (check (hash-key? jh "conf-caps") => #f)
            (check (hash-key? jh "self-priors") => #f)
            (check (hash-key? jh "pool-priors") => #f))
          (list j1 j2 j3)))
      ;; Bit-exact descriptor, FNV-64 digest & u32vector parity against reference constructors
      (let* ((ref-cc '#(0 0 4 8 16 24 32 32 63))
             (ref-sp (f64vector 0.0 0.0 0.26 0.45 0.72 0.86 0.92 0.92 0.965 0.965 0.965 0.965 0.985))
             (ref-pp (f64vector 0.0 0.0 0.55 0.74 0.85 0.92 0.94 0.94 0.965 0.965 0.965 0.965 0.985))
             (ref-wc '(2 4 6 10 15 24 32 48 63))
             (ref-gqa (make-spec-policy-desc
                        'spec-gqa-code-edit
                        +spec-alloc-max-w+ +spec-alloc-max-ngram+ 2
                        +spec-alloc-hash-probes+ +spec-alloc-own-scans+
                        1 1 32 512 0.0 0.0 0.0 0 0.70 #t
                        ref-cc ref-sp ref-pp ref-wc 8 0.85 0.60 +spec-verify-rows-gqa+ #t))
             (ref-ssm (overlay-spec-policy ref-gqa 'spec-hybrid-ssm-27b
                        ssm-stride-low: 4 ssm-stride-high: 8
                        ssm-ring-write-ms-per-mb: 0.024 ssm-rollback-ms-per-mb: 0.080
                        ssm-sync-ms: 10.0 cohort-gate-pct: 50
                        allow-hetero-hijack?: 'false max-verify-rows: +spec-verify-rows-ssm+))
             (ref-moe (overlay-spec-policy ref-ssm 'spec-hybrid-ssm-moe
                        max-w: 6 ssm-ring-max-mib: 256 w-candidates: '(2 4 6) max-verify-rows: 64))
             (ref-t4g (overlay-spec-policy ref-ssm 'spec-tight-4gb
                        max-w: 15 ssm-ring-max-mib: 256 w-candidates: '(2 4 6 10 15) max-verify-rows: 64)))
        (for-each
          (lambda (pair)
            (let ((got (car pair)) (exp (cdr pair)))
              (check (equal? got exp) => #t)
              (check (spec-policy-digest-fnv64 got 16 3) => (spec-policy-digest-fnv64 exp 16 3))
              (check (equal? (spec-policy->u32vector got 16 3) (spec-policy->u32vector exp 16 3)) => #t)
              (check (validate-spec-policy! got) => #t)))
          (list (cons +spec-policy-gqa-code-edit+ ref-gqa)
                (cons +spec-policy-hybrid-ssm-27b+ ref-ssm)
                (cons +spec-policy-hybrid-ssm-moe+ ref-moe)
                (cons +spec-policy-tight-4gb+ ref-t4g)))
        ;; Lean Thm 9 sparse SSM ring capacity admission for real 42.75 MiB Q8_0 slab
        (check (validate-spec-policy! +spec-policy-hybrid-ssm-27b+ 44826624) => #t)
        (check (validate-spec-policy! +spec-policy-hybrid-ssm-moe+ 44826624) => #t)
        (check (validate-spec-policy! +spec-policy-tight-4gb+ 44826624) => #t)
        (check (%raises? (lambda () (validate-spec-policy! +spec-policy-gqa-code-edit+ 44826624))) => #t)
        ;; `.to-json` & `.extend` dynamic delta overlay without mutating parent
        (let* ((dj (.call SpecPolicyHybridSsmMoeProfile. .to-json))
               (ov (json-proto-datum SpecPolicyPresetContract
                     (hash ("id" "spec-custom-child") ("max-w" 12))))
               (ch (.call SpecPolicyHybridSsmProfile. .extend ov))
               (cd (.call ch .to-desc)))
          (check (hash-get dj "id") => "spec-hybrid-ssm-moe")
          (check (hash-get dj "max-w") => 6)
          (check (spec-policy-desc-id cd) => 'spec-custom-child)
          (check (spec-policy-desc-max-w cd) => 12)
          (check (spec-policy-desc-ssm-stride-high cd) => 8)
          (check (spec-policy-desc-max-w +spec-policy-hybrid-ssm-27b+) => 63))
        ;; Fail-closed invalid JSON overlays (ABI max-w, bad conf-caps length, unknown key)
        (check (%raises?
                 (lambda ()
                   (.call (.call SpecPolicyGqaCodeEditProfile. .extend
                            (json-proto-datum SpecPolicyPresetContract (hash ("max-w" 64))))
                          .to-desc)))
               => #t)
        (check (%raises?
                 (lambda ()
                   (.call (.call SpecPolicyGqaCodeEditProfile. .extend
                            (json-proto-datum SpecPolicyPresetContract (hash ("conf-caps" '(0 0 4 8 16 24 32 32)))))
                          .to-desc)))
               => #t)
        (check (%raises?
                 (lambda ()
                   (json-proto-datum SpecPolicyPresetContract (hash ("unknown-key" 1)))))
               => #t)
        ;; `derive-spec-policy-from-geometry` selects all 4 profiles cleanly
        (check (spec-policy-desc-id (derive-spec-policy-from-geometry #f 0 512)) => 'spec-gqa-code-edit)
        (check (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 512 32768 0)) => 'spec-hybrid-ssm-27b)
        (check (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 256 4096 0)) => 'spec-tight-4gb)
        (check (spec-policy-desc-id (derive-spec-policy-from-geometry #t 44826624 256 32768 256)) => 'spec-hybrid-ssm-moe))
      ;; Single-source schema-derived range validation in `concurrency-core.ss`
      (check (validate-concurrency-profile-desc +ref-concurrency-default+) => 'ok)
      (check (cadr (validate-concurrency-profile-desc
                     (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 0)))))
             => 'invalid-pool-workers)
      (check (cadr (validate-concurrency-profile-desc
                     (apply-concurrency-patch-alist +ref-concurrency-default+ '((pool-workers . 33)))))
             => 'invalid-pool-workers)
      (check (cadr (validate-concurrency-profile-desc
                     (apply-concurrency-patch-alist +ref-concurrency-default+ '((min-batch-warm-dfa . 513)))))
             => 'invalid-batch-cutoff)
      (check (validate-memory-envelope-desc +ref-mem-envelope-unbounded+) => 'ok)
      (check (cadr (validate-memory-envelope-desc
                     (make-memory-envelope-desc 'bad 0 49 92 98 250 #t 0)))
             => 'invalid-watermark-range)
      (check (cadr (validate-memory-envelope-desc
                     (make-memory-envelope-desc 'bad 0 85 85 98 250 #t 0)))
             => 'non-monotonic-watermarks)
      (check (cadr (validate-memory-envelope-desc
                     (make-memory-envelope-desc 'bad 0 80 92 98 250 #t 129)))
             => 'invalid-rolling-cold-layers))

    (test-case "REQ-JPROTO-30: Zero :clan/poo/mop, 56 canonical zero-digit JSON protos & modularity gates"
      (for-each
        (lambda (f) (check (%imports-mop? f) => #f))
        '("profiles/inference/json-proto-codec.ss"
          "profiles/inference/spec-profile.ss"
          "profiles/inference/headroom-overclock.ss"
          "profiles/inference/concurrency-core.ss"
          "runtime/residency/serving-manifest-proto.ss"
          "models/mtl-graph/json-proto.ss"
          "server/idwr-mesh/protocol-json-proto.ss"))
      (let* ((m-js  (%scan-file-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (c-js  (%scan-file-json-protos "profiles/platforms/cuda-nvidia.ss"))
             (a-js  (%scan-file-json-protos "profiles/platforms/macos-apple-silicon.ss"))
             (o-js  (%scan-file-json-protos "profiles/inference/openjev-compact.ss"))
             (d-js  (%scan-file-json-protos "profiles/inference/deepseek-mla.ss"))
             (l-js  (%scan-file-json-protos "profiles/inference/llama-moe.ss"))
             (q-js  (%scan-file-json-protos "profiles/inference/qwen-moe.ss"))
             (g-js  (%scan-file-json-protos "profiles/inference/gemma-family.ss"))
             (h-js  (%scan-file-json-protos "profiles/inference/headroom-overclock.ss"))
             (cc-js (%scan-file-json-protos "profiles/inference/concurrency-core.ss"))
             (sp-js (%scan-file-json-protos "profiles/inference/spec-profile.ss"))
             (all   (append m-js c-js a-js o-js d-js l-js q-js g-js h-js cc-js sp-js))
             (on-disk (string->number
                        (%run-shell-trimmed "fd -e json . runtime/residency/manifests profiles | wc -l")))
             (prof-rt (string->number
                        (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/(runtime|server)' profiles/ || true; } | wc -l")))
             (rt-srv  (string->number
                        (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/server' runtime/ || true; } | wc -l")))
             (exec-digits (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss . compiler kernel models profiles reasoning runtime scenarios server; fd -e ss -d 1 . csrc; } | { grep -E '[0-9]' || true; } | wc -l")))
             (json-digits (string->number
                            (%run-shell-trimmed
                              "fd -e json . runtime/residency/manifests profiles | { grep -E '[0-9]' || true; } | wc -l")))
             (top-srv-ss (string->number (%run-shell-trimmed "fd -d 1 -e ss . server | wc -l")))
             (top-bin    (if (file-exists? "bin") 1 0))
             (exe-slots  (string->number (%run-shell-trimmed "{ rg -n '\\(exe:' server/*/build.ss || true; } | wc -l")))
             (max-loc    (string->number
                           (%run-shell-trimmed
                             "fd -e ss . server -X wc -l | awk '$2 != \"total\" {print $1}' | sort -rn | head -n 1"))))
        (check (>= (length m-js) 14) => #t)
        (check (length m-js) => (string->number (%run-shell-trimmed "fd -e json . runtime/residency/manifests | wc -l")))
        (check (+ (length c-js) (length a-js)) => 6)
        (check (length sp-js) => 4)
        (check (<= (length all) on-disk) => #t)
        (for-each (lambda (f) (check (file-exists? f) => #t)) all)
        (displayln "ADR-0146-MODULARITY-GATE | canonical_jsons=" (length all) " | prof_imp_rt=" prof-rt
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
        (check (fx< max-loc 800) => #t)))))
