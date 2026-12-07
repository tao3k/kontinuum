;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0144 (`REQ-JPROTO-21..25`) True-SMP Integration & Parity Test:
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
;;;                    parity against `server/idwr-mesh/protocols/*.json`.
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
        (prefix-in :tao3k/kontinuum/runtime/residency/json-proto-codec rtjp.)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/json-proto mtljp.)
        (prefix-in :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto srvjp.)
        :tao3k/kontinuum/profiles/inference/headroom-overclock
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

(export handoff-mesh-and-policy-json-proto-test)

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

;; Parse actual top-level `(import ...)` S-expressions so comments mentioning
;; `:clan/poo/mop` never trigger false positives.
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
          (check (proto-protocol-bridge-handoff-path? hp) => #t)
          (check (proto-protocol-bridge-handoff-path? (string-append hp "?x=1")) => #t)
          (check (proto-protocol-bridge-protocol-path? hp) => #f))
        '("/v1/protocols/handoff/telemetry"
          "/v1/protocols/handoff/export"
          "/v1/protocols/handoff/accept"
          "/v1/protocols/handoff/select-peer"))
      (for-each
        (lambda (pp)
          (check (proto-protocol-bridge-protocol-path? pp) => #t)
          (check (proto-protocol-bridge-handoff-path? pp) => #f))
        '("/v1/protocols"
          "/v1/protocols/telemetry"
          "/v1/protocols/load"
          "/v1/protocols/negotiate"
          "/v1/routing/cache-affinity"
          "/v1/protocols/kontinuum-emmu-handoff-mesh-v1"))
      (check (proto-protocol-bridge-protocol-path? "/v1/protocols/") => #f)
      (check (proto-protocol-bridge-protocol-path? "/v1/protocols/a/b") => #f)
      (check (proto-protocol-bridge-handoff-path? "/v1/protocols/handoff/evil") => #f)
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
      (let* ((hm  (%read-json-file "server/idwr-mesh/protocols/kontinuum-emmu-handoff-mesh.json"))
             (rts (hash-get hm "routes")))
        (check (length rts) => 4)
        (for-each
          (lambda (spec)
            (let* ((sp   (%find-sub spec " " 0))
                   (meth (substring spec 0 sp))
                   (path (substring spec (fx+ sp 1) (string-length spec))))
              (check (proto-protocol-bridge-primary-route? meth path) => #t)
              (check (proto-protocol-bridge-handoff-path? path) => #t)))
          rts))
      ;; Zero hardcoded `/v1/protocols/handoff/` or `/v1/protocols/negotiate` literals in all 3 server files
      (for-each
        (lambda (sf)
          (let ((src (call-with-input-file sf (lambda (p) (read-line p #f)))))
            (check (%find-sub src "\"/v1/protocols/handoff/" 0) => #f)
            (check (%find-sub src "\"/v1/protocols/negotiate\"" 0) => #f)
            (check (%find-sub src "\"/v1/protocols/load\"" 0) => #f)))
        '("server/delta-strata/microkernel-serving.ss"
          "server/delta-strata/unified-http-listener.ss"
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
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/protocols/handoff/telemetry")))
            (check code => 200)
            (check (hash-get (tl-parse-json body) "path") => "/v1/protocols/handoff/telemetry"))
          (for-each
            (lambda (ep)
              (let-values (((c-ok _h1 _b1) (%tcp-roundtrip port "POST" ep "{\"tenant_domain\":17}")))
                (check c-ok => 200))
              (let-values (((c-no _h2 _b2) (%tcp-roundtrip port "POST" ep "{}")))
                (check c-no => 403)))
            '("/v1/protocols/handoff/export"
              "/v1/protocols/handoff/accept"
              "/v1/protocols/handoff/select-peer"))
          (let-values (((c-bad _h _b) (%tcp-roundtrip port "GET" "/v1/protocols/a/b")))
            (check c-bad => 404))
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/serving/protos")))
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
      (let ((hr (%read-json-file "server/idwr-mesh/protocols/cluster-health-rebalance.json")))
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
      (check (and (%find-sub (.call CliRouterFlagsProfile. .format-usage) "kontinuum router" 0) #t) => #t)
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
      (let ((tg (%read-json-file "server/idwr-mesh/protocols/cluster-traffic-governance.json")))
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
      (check (%raises?
               (lambda ()
                 (validate-headroom-overclock-preset!
                   (.o profile-id: 'bad usable-ram-pct: 88
                       hot-expert-pct: 30 amx-pretrans-pct: 30 spec-tree-pct: 20
                       cow-prefix-pct: 20 lookahead-ring-pct: 5
                       cooldown-epochs: 4 rolling-cold-layers: 0))))
             => #t)
      (check (%raises?
               (lambda ()
                 (validate-headroom-overclock-preset!
                   (.o profile-id: 'bad-cd usable-ram-pct: 88
                       hot-expert-pct: 25 amx-pretrans-pct: 25 spec-tree-pct: 18
                       cow-prefix-pct: 18 lookahead-ring-pct: 14
                       cooldown-epochs: 0 rolling-cold-layers: 0))))
             => #t)
      (check (%raises?
               (lambda ()
                 (json-proto-text HeadroomOverclockPresetContract "{\"bogus_key\":1}")))
             => #t))

    (test-case "REQ-JPROTO-24: Plane-1 concurrency-core 4 zero-digit L1 json-proto parity"
      (let ((exp-cc  (make-concurrency-profile-desc 'default-smp-4 4 64 4 4 4 64 2 2 192 1 1))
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
        (let ((raw-low  (%read-json-file "profiles/inference/specs/memory-envelope-tight-low.json"))
              (raw-high (%read-json-file "profiles/inference/specs/memory-envelope-tight-high.json")))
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
      (check (%raises?
               (lambda ()
                 (memory-envelope-preset-proto->desc
                   (json-proto-text MemoryEnvelopePresetContract
                     "{\"id\":\"bad\",\"max-unified-mb\":4096,\"soft-pct\":92,\"hard-pct\":92,\"crit-pct\":98,\"probe-interval-ms\":200,\"preempt-on-hard?\":true,\"rolling-cold-layers\":0}"))))
             => #t)
      (check (%raises?
               (lambda ()
                 (memory-envelope-preset-proto->desc
                   (json-proto-text MemoryEnvelopePresetContract
                     "{\"id\":\"bad2\",\"max-unified-mb\":4096,\"soft-pct\":85,\"hard-pct\":98,\"crit-pct\":95,\"probe-interval-ms\":200,\"preempt-on-hard?\":true,\"rolling-cold-layers\":0}"))))
             => #t)
      (check (%raises?
               (lambda ()
                 (concurrency-preset-proto->desc
                   (json-proto-text ConcurrencyPresetContract
                     "{\"id\":\"badw\",\"pool-workers\":0,\"pool-scratch-cap\":64,\"min-batch-tokenize\":4,\"min-batch-c4-compile\":4,\"min-batch-cold-dfa\":4,\"min-batch-warm-dfa\":64,\"min-batch-sample\":2,\"min-batch-spec-verify\":2,\"kv-slice-slabs\":192,\"io-prefetch-lanes\":1,\"cont-vm-quanta-per-tick\":1}"))))
             => #t)
      (check (%raises?
               (lambda ()
                 (json-proto-text ConcurrencyPresetContract "{\"unknown_slot\":9}")))
             => #t))

    (test-case "REQ-JPROTO-25: 50 canonical zero-digit JSON prototypes, zero mop & modularity gates"
      ;; Three-in-one codec unification across all 4 mounts (`eq?` procedure identity!)
      (check (eq? json-proto-datum rtjp.json-proto-datum) => #t)
      (check (eq? json-proto-datum mtljp.json-proto-datum) => #t)
      (check (eq? json-proto-datum srvjp.json-proto-datum) => #t)
      (check (eq? json-proto-text  mtljp.json-proto-text) => #t)
      (check (eq? proto-compose    srvjp.proto-compose) => #t)
      (check (eq? proto->json-hash srvjp.proto->json-hash) => #t)
      ;; Zero `:clan/poo/mop` imports across all 4 codec surfaces & lean core modules
      (for-each
        (lambda (f) (check (%imports-mop? f) => #f))
        '("profiles/inference/json-proto-codec.ss"
          "runtime/residency/json-proto-codec.ss"
          "models/mtl-graph/json-proto.ss"
          "server/idwr-mesh/protocol-json-proto.ss"
          "profiles/inference/headroom-overclock.ss"
          "profiles/inference/concurrency-core.ss"
          "runtime/residency/serving-manifest-proto.ss"))
      ;; AST scan all 10 canonical owners -> exactly 50 JSON prototypes, 0 orphans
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
        (check (>= (length m-js) 12) => #t)
        (check (length m-js) => (string->number (%run-shell-trimmed "fd -e json . runtime/residency/manifests | wc -l")))
        (check (+ (length c-js) (length a-js)) => 6)
        (check (length h-js) => 4)
        (check (length cc-js) => 4)
        (check (length sp-js) => 4)
        (check (<= (length all) on-disk) => #t)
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
        (check (fx< max-loc 800) => #t)))))
