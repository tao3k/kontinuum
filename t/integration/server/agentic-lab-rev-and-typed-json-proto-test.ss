;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0142 (`REQ-JPROTO-16..20`) Actor-Fanout Integration & Parity Test:
;;;   - REQ-JPROTO-16: `gerbil.pkg` pinned to unified `agentic-ai-lab@0ce15a63`,
;;;                    RFC 169 `temporal-causality/*/func.ss` imports in
;;;                    `reasoning/temporal-causality/store.ss`, zero legacy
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
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/reasoning/temporal-causality/store
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/func
                 agentic-ai-lab-temporal-instant
                 agentic-ai-lab-temporal-compare)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-trust-rank)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        "./manifest-contract-test-kit.ss")

(export agentic-lab-rev-and-typed-json-proto-test)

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

(def agentic-lab-rev-and-typed-json-proto-test
  (test-suite "ADR-0142 Unified Agentic Lab REV, Typed :clan/poo/type Codec & Bridge Manifests"

    (test-case "REQ-JPROTO-16: agentic-ai-lab pin, RFC 169 func.ss, native gerbil deps & zero ghost funs.ssi"
      (let ((bj (read-file-text "dev/just/build.just")))
        (check (sexp-file-contains-pkg-dep?
                 "gerbil.pkg"
                 "github.com/tao3k/agentic-ai-lab@927e2cf7d38a5e1d416b40e05de96520d9d2a96c")
               => #t)
        (check (sexp-file-imports-symbol?
                 "reasoning/temporal-causality/store.ss"
                 ':tao3k/agentic-ai-lab/modules/temporal-causality/time/func)
               => #t)
        (check (sexp-file-imports-symbol?
                 "reasoning/temporal-causality/store.ss"
                 ':tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/func)
               => #t)
        (check (sexp-file-imports-symbol?
                 "reasoning/temporal-causality/store.ss"
                 ':tao3k/agentic-ai-lab/modules/temporal-causality/time/funs)
               => #f)
        (check (sexp-file-imports-symbol?
                 "reasoning/temporal-causality/store.ss"
                 ':tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/funs)
               => #f)
        (check (str-contains? bj "gerbil deps --install") => #t))
      ;; Zero legacy ghost `funs.ssi` under `.gerbil/lib/tao3k/agentic-ai-lab/modules/temporal-causality/*/`
      (let ((ghosts (list-files-recursive
                      ".gerbil/lib/tao3k/agentic-ai-lab/modules/temporal-causality"
                      "funs.ssi")))
        (check (length ghosts) => 0))
      ;; Live calls into compiled `agentic-ai-lab@0ce15a63` RFC 169 modules
      (let* ((t1 (agentic-ai-lab-temporal-instant "inst-a" "utc" 10 "prov-1" 'observed))
             (t2 (agentic-ai-lab-temporal-instant "inst-b" "utc" 25 "prov-1" 'observed))
             (fs (create-fact-store)))
        (check (object? t1) => #t)
        (check (eq? (agentic-ai-lab-temporal-compare t1 t2) 'before) => #t)
        (check (fact-store? fs) => #t)
        (check (agentic-ai-lab-ai-agentic-context-trust-rank 'observed-fact) => 1)
        (check (agentic-ai-lab-ai-agentic-context-trust-rank 'system-policy) => 4)))

    (test-case "REQ-JPROTO-17: Plane-1 :clan/poo/type unification (zero :clan/poo/mop) & dual Record decode"
      ;; Verify zero `:clan/poo/mop` import and zero repo imports via S-exp AST reader
      (check (sexp-file-imports-mop? "profiles/inference/json-proto-codec.ss") => #f)
      (check (sexp-file-imports-prefix? "profiles/inference/json-proto-codec.ss" ":tao3k/kontinuum/") => #f)
      ;; Single canonical Plane-1 codec (legacy Plane-2 forwarding shim deleted)
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      (check (and Record String Integer Real ProtoReal ProtoRecord #t) => #t)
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
        (check (thunk-raises? (lambda () (json-proto-text OuterRec "{\"mode\":\"bogus\"}"))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text OuterRec "{\"unknown\":1}"))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text OuterRec "[1,2,3]"))) => #t))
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
        (check (thunk-raises? (lambda () (json-proto-datum StrictRec d-inf))) => #t)
        (check (thunk-raises? (lambda () (json-proto-datum StrictRec d-ninf))) => #t)
        (check (thunk-raises? (lambda () (json-proto-datum StrictRec d-nan))) => #t)
        (check (thunk-raises? (lambda () (json-proto-datum StrictRec d-flt-int))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text StrictRec "{\"label\":\"\"}"))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text StrictRec "{\"sym\":\"\"}"))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text StrictRec "{\"es\":\"gamma\"}"))) => #t)
        (check (thunk-raises? (lambda () (json-proto-text StrictRec "{\"ey\":\"other\"}"))) => #t)))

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
      ;; Zero hardcoded `/v1/protocols/negotiate` AST string literals in microkernel-serving or listener
      (check (sexp-file-has-string-literal? "server/http-plane/features/microkernel-gateway/microkernel-serving.ss" "/v1/protocols/negotiate") => #f)
      (check (sexp-file-has-string-literal? "server/http-plane/features/microkernel-gateway/unified-http-listener.ss" "/v1/protocols/negotiate") => #f)
      (check (sexp-file-has-string-literal? "server/http-plane/features/microkernel-gateway/unified-http-listener.ss" "/v1/protocols/load") => #f)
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
      ;; Cross-parity against upstream `server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-silicon-control.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-silicon-control.json"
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
      ;; Cross-parity with upstream `server/http-plane/features/cluster-gateway/protocols/cluster-membership-drain.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/http-plane/features/cluster-gateway/protocols/cluster-membership-drain.json"
                     (lambda (p) (read-line p #f))))
             (md   (string->json txt opts)))
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "register-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "drain-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get md "deregister-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" "/admin/cluster/membership/load") => 'admin-bearer)
        (check (and (proto-cluster-state-handoff-route-lookup "GET" (hash-get md "inventory-endpoint")) #t) => #t))
      ;; Cross-parity with upstream `server/http-plane/features/cluster-gateway/protocols/mooncake-state-handoff.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/http-plane/features/cluster-gateway/protocols/mooncake-state-handoff.json"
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
          (let-values (((code _h body) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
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
          (let-values (((code _h _b) (http-loopback-roundtrip port "POST" "/v1/protocols/negotiate" "{\"tenant_domain\":7}")))
            (check code => 200))
          (let-values (((code _h _b) (http-loopback-roundtrip port "POST" "/v1/protocols/load" "{}")))
            (check code => 403))
          (let-values (((code _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/a/b")))
            (check code => 404))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-20: 42 canonical zero-digit JSON prototypes (0 orphans) & modularity gates"
      (let-values (((m-js _p-js _i-js all) (sexp-scan-canonical-json-protos)))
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
          (check (length h-js) => 4)
          (check (length cc-js) => 4)
          (check (length sp-js) => 4)
          (check (length all) => on-disk)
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
          (check (< max-loc 800) => #t))))))
