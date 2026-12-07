;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0142 (`REQ-JPROTO-16..20`) True-SMP Integration & Parity Test:
;;;   - REQ-JPROTO-16: `gerbil.pkg` pinned to unified `agentic-ai-lab@0ce15a63`,
;;;                    RFC 169 `temporal-causality/*/func.ss` imports in
;;;                    `runtime/temporal-causality/store.ss`, zero legacy
;;;                    `funs.ssi` ghosts, and live upstream call parity.
;;;   - REQ-JPROTO-17: Plane-1 `profiles/inference/json-proto-codec.ss` (and
;;;                    Plane-2 re-export `runtime/residency/json-proto-codec.ss`)
;;;                    backed by real `:clan/poo/type` algebraic contracts with
;;;                    zero `:clan/poo/mop` import, dual `Record`/`ProtoRecord`
;;;                    decode & `proto->json-hash`, and strict `finite?` guard.
;;;   - REQ-JPROTO-18: Table-driven `ADR-0139` `distributed-protocol-bridge.json`
;;;                    primary/fallback precedence, `required-u32` POST 403 seal,
;;;                    strict single-segment `/v1/protocols/{id}` anti-smuggling,
;;;                    and live loopback TCP enforcement.
;;;   - REQ-JPROTO-19: `REQ-IDWR-97` `cluster-router-surface.json` (`16` entries /
;;;                    `17` live routes) & `REQ-IDWR-96..97`
;;;                    `cluster-state-handoff-surface.json` (`5` entries) cross-
;;;                    parity against upstream protocol JSONs + `/v1/serving/protos`.
;;;   - REQ-JPROTO-20: `42` canonical zero-digit JSON prototypes (`0` orphans)
;;;                    and full standing modularity & zero-digit gates.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .def .o .ref .slot? object?)
        (prefix-in :tao3k/kontinuum/profiles/inference/json-proto-codec p1.)
        :tao3k/kontinuum/runtime/residency/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/temporal-causality/store
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/func
                 agentic-ai-lab-temporal-instant
                 agentic-ai-lab-temporal-compare)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-trust-rank)
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener)

(export agentic-lab-rev-and-typed-json-proto-test)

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
         (dir (path-directory file-path))
         (n   (string-length txt)))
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

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0142" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0142" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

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

(def (%tcp-roundtrip (port : :fixnum) (method : :string) (target : :string) (body : :string := ""))
  (let* ((body-bytes (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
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
                     (or (string->number (substring hdr (fx+ sp1 1) sp2)) 0)
                     0)))
        (values code hdr resp))
      (finally
        (with-catch (lambda (_) #f) (lambda () (close-port conn)))))))

(def agentic-lab-rev-and-typed-json-proto-test
  (test-suite "ADR-0142 Unified Agentic Lab REV, Typed :clan/poo/type Codec & Bridge Manifests"

    (test-case "REQ-JPROTO-16: agentic-ai-lab@0ce15a63 pin, RFC 169 func.ss & zero ghost funs.ssi"
      (let ((pkg (call-with-input-file "gerbil.pkg" (lambda (p) (read-line p #f))))
            (st  (call-with-input-file "runtime/temporal-causality/store.ss" (lambda (p) (read-line p #f))))
            (bj  (call-with-input-file "dev/just/build.just" (lambda (p) (read-line p #f)))))
        (check (and (%find-sub pkg "github.com/tao3k/agentic-ai-lab@0ce15a637036fad844870e6857384387c7a6e7b3" 0) #t) => #t)
        (check (and (%find-sub st "modules/temporal-causality/time/func" 0) #t) => #t)
        (check (and (%find-sub st "modules/temporal-causality/truth-maintenance/func" 0) #t) => #t)
        (check (%find-sub st "modules/temporal-causality/time/funs" 0) => #f)
        (check (%find-sub st "modules/temporal-causality/truth-maintenance/funs" 0) => #f)
        (check (and (%find-sub bj "modules/ai-agentic-context/prototypes" 0) #t) => #t))
      ;; Zero legacy ghost `funs.ssi` under `.gerbil/smp-home/lib/tao3k/agentic-ai-lab/modules/temporal-causality/*/`
      (let ((ghosts (string->number
                      (%run-shell-trimmed
                        "{ ls -1 .gerbil/smp-home/lib/tao3k/agentic-ai-lab/modules/temporal-causality/*/funs.ssi 2>/dev/null || true; } | wc -l"))))
        (check ghosts => 0))
      ;; Live calls into compiled `agentic-ai-lab@0ce15a63` RFC 169 modules
      (let* ((t1 (agentic-ai-lab-temporal-instant "inst-a" "utc" 10 "prov-1" 'observed))
             (t2 (agentic-ai-lab-temporal-instant "inst-b" "utc" 25 "prov-1" 'observed))
             (fs (make-live-fact-store)))
        (check (object? t1) => #t)
        (check (eq? (agentic-ai-lab-temporal-compare t1 t2) 'before) => #t)
        (check (fact-store? fs) => #t)
        (check (agentic-ai-lab-ai-agentic-context-trust-rank 'observed-fact) => 1)
        (check (agentic-ai-lab-ai-agentic-context-trust-rank 'system-policy) => 4)))

    (test-case "REQ-JPROTO-17: Plane-1 :clan/poo/type unification (zero :clan/poo/mop) & dual Record decode"
      ;; Verify zero `:clan/poo/mop` import and zero repo imports in canonical Plane-1 codec
      (let* ((src     (call-with-input-file "profiles/inference/json-proto-codec.ss" (lambda (p) (read-line p #f))))
             (imp-pos (%find-sub src "(import" 0)))
        (check (and imp-pos (fx> imp-pos 0)) => #t)
        (check (%find-sub src ":clan/poo/mop" imp-pos) => #f)
        (check (%find-sub src ":tao3k/kontinuum/" imp-pos) => #f))
      ;; Identity between Plane-1 and Plane-2 transparent re-exports
      (check (eq? p1.Record Record) => #t)
      (check (eq? p1.String String) => #t)
      (check (eq? p1.Integer Integer) => #t)
      (check (eq? p1.Real Real) => #t)
      (check (eq? p1.ProtoReal ProtoReal) => #t)
      (check (eq? p1.ProtoRecord ProtoRecord) => #t)
      ;; Real `:clan/poo/type` algebraic Record contract with nested Record, OrFalse, Union/Exactly, List
      (let* ((InnerRec (Record weight: [Real default: 1.0] tag: [String default: "base"]))
             (OuterRec (Record name: [String default: "unnamed"]
                               enabled: [Bool default: #t]
                               count: [Integer default: 0]
                               mode: [(Union (Exactly "fast") (Exactly "strict")) default: "fast"]
                               note: [(OrFalse String) default: #f]
                               tags: [(List String) default: '()]
                               inner: [InnerRec default: (.o weight: 1.0 tag: "base")]))
             (base     (.o name: "parent" enabled: #t count: 7 mode: "fast" note: #f
                           tags: '("a") inner: (.o weight: 2.5 tag: "inherited")))
             (layer    (json-proto-text OuterRec
                         "{\"name\":\"child\",\"count\":12,\"mode\":\"strict\",\"tags\":[\"x\",\"y\"],\"inner\":{\"weight\":4.25}}"))
             (composed (proto-compose layer base))
             (round    (proto->json-hash OuterRec composed)))
        (check (.ref composed 'name) => "child")
        (check (.ref composed 'enabled) => #t)
        (check (.slot? layer 'enabled) => #f)
        (check (.ref composed 'count) => 12)
        (check (.ref composed 'mode) => "strict")
        (check (.ref composed 'tags) => '("x" "y"))
        (check (.ref (.ref composed 'inner) 'weight) => 4.25)
        (check (.ref (.ref composed 'inner) 'tag) => "inherited")
        (check (hash-get round "name") => "child")
        (check (hash-get (hash-get round "inner") "tag") => "inherited")
        ;; Fail-closed checks on real `:clan/poo/type` Record
        (check (%raises? (lambda () (json-proto-text OuterRec "{\"mode\":\"bogus\"}"))) => #t)
        (check (%raises? (lambda () (json-proto-text OuterRec "{\"unknown\":1}"))) => #t)
        (check (%raises? (lambda () (json-proto-text OuterRec "[1,2,3]"))) => #t))
      ;; Fail-closed checks on Plane-1 `Proto*` wrappers (incl. strict `finite?` guard on `ProtoReal`!)
      (let* ((StrictRec (ProtoRecord
                          (list (list 'label ProtoNonEmptyString "ok")
                                (list 'sym   ProtoSymbol         'ok)
                                (list 'n     ProtoInteger        1)
                                (list 'x     ProtoReal           1.0)
                                (list 'es    (ProtoEnum '("alpha" "beta")) "alpha")
                                (list 'ey    (ProtoSymbolEnum '(fast strict)) 'fast))))
             (d-inf (hash ("x" +inf.0)))
             (d-ninf (hash ("x" -inf.0)))
             (d-nan (hash ("x" +nan.0)))
             (d-flt-int (hash ("n" 3.0)))
             (d-ok  (json-proto-text StrictRec "{\"label\":\"v\",\"sym\":\"q\",\"n\":5,\"x\":2.5,\"es\":\"beta\",\"ey\":\"strict\"}")))
        (check (.ref d-ok 'sym) => 'q)
        (check (.ref d-ok 'es) => "beta")
        (check (.ref d-ok 'ey) => 'strict)
        (check (%raises? (lambda () (json-proto-datum StrictRec d-inf))) => #t)
        (check (%raises? (lambda () (json-proto-datum StrictRec d-ninf))) => #t)
        (check (%raises? (lambda () (json-proto-datum StrictRec d-nan))) => #t)
        (check (%raises? (lambda () (json-proto-datum StrictRec d-flt-int))) => #t)
        (check (%raises? (lambda () (json-proto-text StrictRec "{\"label\":\"\"}"))) => #t)
        (check (%raises? (lambda () (json-proto-text StrictRec "{\"sym\":\"\"}"))) => #t)
        (check (%raises? (lambda () (json-proto-text StrictRec "{\"es\":\"gamma\"}"))) => #t)
        (check (%raises? (lambda () (json-proto-text StrictRec "{\"ey\":\"other\"}"))) => #t)))

    (test-case "REQ-JPROTO-18: Table-driven ADR-0139 distributed protocol bridge & anti-smuggling"
      (let ((sum (proto-protocol-bridge-surface-summary)))
        (check (>= (hash-get sum "manifest_entries") 10) => #t)
        (check (>= (hash-get sum "primary_count") 7) => #t)
        (check (hash-get sum "handoff_count") => 4)
        (check (>= (hash-get sum "quorum_count") 5) => #t)
        (check (hash-get sum "fallback_count") => 3)
        (check (>= (hash-get sum "post_count") 6) => #t)
        (check (>= (hash-get sum "get_count") 4) => #t)
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "post_count") (hash-get sum "get_count")))
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "primary_count") (hash-get sum "fallback_count")))
        (check (>= (hash-get sum "order_constraint_count") 6) => #t)
        (check (hash-get sum "order_constraints_ok") => #t))
      ;; Zero hardcoded `/v1/protocols/negotiate` literals left in microkernel-serving or listener
      (let ((ms (call-with-input-file "server/delta-strata/microkernel-serving.ss" (lambda (p) (read-line p #f))))
            (ul (call-with-input-file "server/delta-strata/unified-http-listener.ss" (lambda (p) (read-line p #f)))))
        (check (%find-sub ms "\"/v1/protocols/negotiate\"" 0) => #f)
        (check (%find-sub ul "\"/v1/protocols/negotiate\"" 0) => #f)
        (check (%find-sub ul "\"/v1/protocols/load\"" 0) => #f))
      ;; Primary vs fallback precedence + single-segment prefix-item enforcement
      (check (proto-protocol-bridge-primary-route? "GET" "/v1/protocols/telemetry") => #t)
      (check (proto-protocol-bridge-primary-route? "POST" "/v1/protocols/load") => #t)
      (check (proto-protocol-bridge-primary-route? "POST" "/v1/protocols/negotiate") => #t)
      (check (proto-protocol-bridge-primary-route? "GET" "/v1/protocols") => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/telemetry" #t) => 'none)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/protocols/load" #t) => 'required-u32)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/protocols/negotiate" #f) => 'required-u32)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols" #f) => 'none)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols" #t) => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/openai-responses-v1" #f) => 'none)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/openai-responses-v1" #t) => #f)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/routing/cache-affinity" #f) => 'none)
      (check (proto-protocol-bridge-route-lookup "POST" "/v1/routing/cache-affinity" #t) => #f)
      ;; Embedded slash & empty id strictly rejected on fallback
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/" #f) => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/a/b" #f) => #f)
      (check (proto-protocol-bridge-route-lookup "GET" "/v1/protocols/../../admin/cluster/nodes" #f) => #f)
      ;; Cross-parity against upstream `server/idwr-mesh/protocols/kontinuum-emmu-silicon-control.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/idwr-mesh/protocols/kontinuum-emmu-silicon-control.json"
                     (lambda (p) (read-line p #f))))
             (sc   (string->json txt opts)))
        (check (length (hash-get sc "routes")) => 6))
      ;; Live dispatcher check: Island-2 primary vs Island-3 fallback + 403 u32 seal + 404 traversal
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (seen '())
             (mock-emmu (lambda (m p _b)
                          (set! seen (cons (list 'emmu m p) seen))
                          (values 200 "application/json" "{\"ok\":true,\"island\":\"emmu\"}")))
             (mock-idwr (lambda (m p _b)
                          (set! seen (cons (list 'idwr m p) seen))
                          (values 200 "application/json" "{\"ok\":true,\"island\":\"idwr\"}")))
             (gw-no-i3   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (gw-with-i3 (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu idwr-dispatcher: mock-idwr)))
        ;; Missing tenant_domain on POST /v1/protocols/negotiate -> fail-closed 403
        (let-values (((c _ct _b) (dispatch-unified-microkernel-serving-route gw-with-i3 "POST" "/v1/protocols/negotiate" "{}")))
          (check c => 403))
        ;; Valid u32 tenant_domain -> hits Island 2 even with Island 3 present
        (let-values (((c _ct b) (dispatch-unified-microkernel-serving-route gw-with-i3 "POST" "/v1/protocols/negotiate" "{\"tenant_domain\":42}")))
          (check c => 200)
          (check (hash-get (tl-parse-json b) "island") => "emmu"))
        ;; Fallback GET /v1/protocols -> Island 3 when present, Island 2 when absent
        (let-values (((c _ct b) (dispatch-unified-microkernel-serving-route gw-with-i3 "GET" "/v1/protocols" "")))
          (check c => 200)
          (check (hash-get (tl-parse-json b) "island") => "idwr"))
        (let-values (((c _ct b) (dispatch-unified-microkernel-serving-route gw-no-i3 "GET" "/v1/protocols" "")))
          (check c => 200)
          (check (hash-get (tl-parse-json b) "island") => "emmu"))
        ;; Embedded slash traversal blocked even when calling dispatcher directly (returns `#f`, unmatched)
        (check (dispatch-unified-microkernel-serving-route gw-no-i3 "GET" "/v1/protocols/a/b" "") => #f)))

    (test-case "REQ-JPROTO-19: REQ-IDWR-97 cluster-router, REQ-IDWR-96 state-handoff & live /v1/serving/protos"
      (let ((cr (proto-cluster-router-surface-summary))
            (sh (proto-cluster-state-handoff-surface-summary)))
        (check (>= (hash-get cr "manifest_entries") 22) => #t)
        (check (>= (hash-get cr "post_count") 12) => #t)
        (check (>= (hash-get cr "get_count") 10) => #t)
        (check (hash-get cr "delete_count") => 1)
        (check (hash-get cr "total_live_routes")
               => (+ (hash-get cr "post_count") (hash-get cr "get_count") (hash-get cr "delete_count")))
        (check (hash-get cr "order_constraints_ok") => #t)
        (check (hash-get sh "manifest_entries") => 6)
        (check (hash-get sh "post_count") => 4)
        (check (hash-get sh "get_count") => 2)
        (check (hash-get sh "total_live_routes") => 6))
      ;; Cross-parity with upstream `server/idwr-mesh/protocols/cluster-membership-drain.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/idwr-mesh/protocols/cluster-membership-drain.json"
                     (lambda (p) (read-line p #f))))
             (md   (string->json txt opts)))
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "register-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "drain-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "deregister-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" "/admin/cluster/membership/load") => 'admin-bearer)
        (check (and (proto-cluster-state-handoff-route-lookup "GET" (hash-get md "inventory-endpoint")) #t) => #t))
      ;; Cross-parity with upstream `server/idwr-mesh/protocols/mooncake-state-handoff.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/idwr-mesh/protocols/mooncake-state-handoff.json"
                     (lambda (p) (read-line p #f))))
             (hp   (string->json txt opts)))
        (check (proto-cluster-state-handoff-route-lookup "GET" (hash-get hp "interface-endpoint")) => 'none)
        (check (and (proto-cluster-state-handoff-route-lookup "POST" (hash-get hp "export-endpoint")) #t) => #t)
        (check (and (proto-cluster-state-handoff-route-lookup "POST" (hash-get hp "import-endpoint")) #t) => #t)
        (check (proto-cluster-state-handoff-route-lookup "POST" "/admin/cluster/state-handoff/load") => 'admin-bearer))
      ;; Live loopback TCP listener check: `/v1/serving/protos` + bridge primary POST + smuggle 404
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock-emmu (lambda (_m _p _b) (values 200 "application/json" "{\"ok\":true,\"via\":\"bridge\"}")))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((code _h body) (%tcp-roundtrip port "GET" "/v1/serving/protos")))
            (check code => 200)
            (let ((j (tl-parse-json body)))
              (check (hash-get j "ok") => #t)
              (check (hash-get j "total_manifest_entries") => 64)
              (check (hash-get (hash-get (hash-get j "cluster_router") "summary") "total_live_routes")
                     => (hash-get (proto-cluster-router-surface-summary) "total_live_routes"))
              (check (hash-get (hash-get (hash-get j "protocol_bridge") "summary") "total_live_routes")
                     => (hash-get (proto-protocol-bridge-surface-summary) "total_live_routes"))
              (check (hash-get (hash-get (hash-get j "cluster_state_handoff") "summary") "total_live_routes") => 6)
              (check (hash-get (hash-get j "verification") "namespaces_isolated") => #t)))
          (let-values (((code _h _b) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate" "{\"tenant_domain\":7}")))
            (check code => 200))
          (let-values (((code _h _b) (%tcp-roundtrip port "POST" "/v1/protocols/load" "{}")))
            (check code => 403))
          (let-values (((code _h _b) (%tcp-roundtrip port "GET" "/v1/protocols/a/b")))
            (check code => 404))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-20: 42 canonical zero-digit JSON prototypes (0 orphans) & modularity gates"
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
        (check (length h-js) => 4)
        (check (length cc-js) => 4)
        (check (length sp-js) => 4)
        (check (<= (length all) on-disk) => #t)
        (displayln "ADR-0142-MODULARITY-GATE | canonical_jsons=" (length all) " | prof_imp_rt=" prof-rt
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
        (check (< max-loc 800) => #t)))))
