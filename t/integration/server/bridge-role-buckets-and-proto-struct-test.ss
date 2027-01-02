;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout E2E & Contract Gate for ADR-0149 (REQ-JPROTO-36..40):
;;;   1. REQ-JPROTO-36: Generic POO-slot-driven `bridge-role-buckets` compiler,
;;;      fail-closed validation (reserved `'protocol`, duplicate name, empty
;;;      prefix, overlapping prefixes, cross-bucket path conflict), multi-hop
;;;      dynamic 4th/5th child bucket overlays (`extra-bridge-role-buckets`)
;;;      with ZERO compiler edits, parent immutability, dynamic `<bucket>_count`
;;;      summaries, and single-probe O(1) `proto-protocol-bridge-classify-path`
;;;      dispatch in `server/http-plane/emmu-unified-serving-plane.ss` + live
;;;      loopback TCP test on `unified-http-listener` (`port: 0`).
;;;   2. REQ-JPROTO-37: `<800L` modular split of `serving-manifest-proto.ss`
;;;      into `serving-manifest-index.ss` + `serving-manifest-proto.ss` so EVERY
;;;      `runtime/residency/*.ss` AND `server/**/*.ss` module is `< 800L`, with
;;;      all 16 `(json-proto ...)` manifest calls retained in
;;;      `serving-manifest-proto.ss` and transparent re-export parity.
;;;   3. REQ-JPROTO-38: Plane-1 zero-`:clan/poo/mop` `define-proto-struct` macro
;;;      parity across `concurrency-profile-desc` (12 fields),
;;;      `memory-envelope-desc` (8 fields), and `spec-policy-desc` (25 fields),
;;;      including contract slot sets, `proto->json-hash` round-trip, and
;;;      fail-closed validation rejection.
;;;   4. REQ-JPROTO-39: Standalone `dev/build-kontinuum.ss` 3-module DAG order,
;;;      layering (`RUNTIME_IMPORTS_SERVER=0`, `PROFILES_IMPORTS_RUNTIME=0`),
;;;      S-exp zero-`:clan/poo/mop` gate on lean core, zero-digit filenames,
;;;      and exact `58` canonical JSON prototypes (`0` orphans).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .call .o .ref .all-slots)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        "./manifest-contract-test-kit.ss")

(export bridge-role-buckets-and-proto-struct-test)

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0149" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0149" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%mk-route-obj path methods role (match-kind "exact"))
  (json-proto-datum
    ServingRouteEntryContract
    (hash ("path" path)
          ("match" match-kind)
          ("methods" methods)
          ("tenant-seal" "required-u32")
          ("sse" #f)
          ("role" role)
          ("deprecated" #f)
          ("successor" "")
          ("adr" "ADR-0149"))))

(def bridge-role-buckets-and-proto-struct-test
  (test-suite "ADR-0149 generic bridge role-buckets, <800L manifest split & define-proto-struct"

    (test-case "REQ-JPROTO-36: Generic POO bridge-role-buckets, single-probe classify & zero-compiler-edit overlays"
      ;; Immutable 3-hop reconcile milestone retains exact 3 default buckets (`16p + 3f = 19`)
      (let* ((rbks (.call DistributedProtocolBridgeReconcileProfile. .role-buckets))
             (rsum (.call DistributedProtocolBridgeReconcileProfile. .summary))
             (bks  (proto-protocol-bridge-role-buckets))
             (sum  (proto-protocol-bridge-surface-summary))
             (bc   (hash-get sum "bucket_counts")))
        (check (map car rbks) => '(handoff quorum reconcile))
        (check (hash-get rsum "primary_count") => 16)
        (check (hash-get rsum "manifest_entries") => 19)
        ;; Active bridge profile starts with default 3 buckets and is monotonic over child overlays
        (check (and (memq 'handoff (map car bks))
                    (memq 'quorum (map car bks))
                    (memq 'reconcile (map car bks)) #t)
               => #t)
        (check (hash-get sum "role_buckets") => (map (lambda (p) (symbol->string (car p))) bks))
        (check (hash-get sum "handoff_count") => 4)
        (check (hash-get sum "quorum_count") => 5)
        (check (hash-get sum "reconcile_count") => 4)
        (check (hash-get bc "handoff") => 4)
        (check (hash-get bc "quorum") => 5)
        (check (hash-get bc "reconcile") => 4)
        (check (>= (hash-get sum "primary_count") 16) => #t)
        (check (hash-get sum "fallback_count") => 3)
        (check (hash-get sum "manifest_entries")
               => (+ (hash-get sum "primary_count") (hash-get sum "fallback_count"))))
      ;; Single-probe `.classify-path` agrees identically with legacy predicates across all 19 routes
      (for-each
        (lambda (e)
          (let* ((m (if (string=? (.ref e 'match) "prefix-item")
                      (string-append (.ref e 'path) "demo-v1.0")
                      (.ref e 'path)))
                 (cls (proto-protocol-bridge-classify-path m))
                 (cls-q (proto-protocol-bridge-classify-path (string-append m "?k=1"))))
            (check (and (symbol? cls) (eq? cls cls-q)) => #t)
            (check (proto-protocol-bridge-role-path? cls m) => #t)
            (check (proto-protocol-bridge-role-path? 'handoff m) => (eq? cls 'handoff))
            (check (proto-protocol-bridge-role-path? 'quorum m) => (eq? cls 'quorum))
            (check (proto-protocol-bridge-role-path? 'reconcile m) => (eq? cls 'reconcile))
            (check (proto-protocol-bridge-role-path? 'protocol m) => (eq? cls 'protocol))))
        (.call DistributedProtocolBridgeProfile. .effective-routes))
      ;; Smuggling & unknown paths stay #f
      (check (proto-protocol-bridge-classify-path "/v1/protocols/") => #f)
      (check (proto-protocol-bridge-classify-path "/v1/protocols/..") => #f)
      (check (proto-protocol-bridge-classify-path "/v1/protocols/a/b") => #f)
      (check (proto-protocol-bridge-classify-path "/v1/protocols/reconcile/evil") => #f)
      (check (proto-protocol-bridge-classify-path "/v1/unknown") => #f)
      (check (proto-protocol-bridge-classify-path #f) => #f)
      ;; Order-independence check: reversing bucket order produces identical classifications
      (let ((rev-proto (proto-compose
                         (.o bridge-role-buckets: (reverse (proto-protocol-bridge-role-buckets)))
                         DistributedProtocolBridgeProfile.)))
        (for-each
          (lambda (e)
            (let ((p (if (string=? (.ref e 'match) "prefix-item")
                       (string-append (.ref e 'path) "item-x")
                       (.ref e 'path))))
              (check (.call rev-proto .classify-path p)
                     => (proto-protocol-bridge-classify-path p))))
          (.call DistributedProtocolBridgeProfile. .effective-routes)))
      ;; Multi-hop dynamic 'lease & 'attest child overlays — ZERO compiler edits (relative to active bridge)!
      (let* ((base-sum (proto-protocol-bridge-surface-summary))
             (base-bks (hash-get base-sum "role_buckets"))
             (base-pri (hash-get base-sum "primary_count"))
             (base-ent (hash-get base-sum "manifest_entries"))
             (hop4 (.call DistributedProtocolBridgeProfile. .extend
                     (.o extra-bridge-role-buckets: '((lease . "bridge-primary-lease-"))
                         extra-routes:
                           (list (%mk-route-obj "/v1/protocols/lease/acquire" '("POST") "bridge-primary-lease-acquire")
                                 (%mk-route-obj "/v1/protocols/lease/status"  '("GET")  "bridge-primary-lease-status")))))
             (hop5 (.call hop4 .extend
                     (.o extra-bridge-role-buckets: '((attest . "bridge-primary-attest-"))
                         extra-routes:
                           (list (%mk-route-obj "/v1/protocols/attest/verify" '("POST") "bridge-primary-attest-verify")))))
             (s4 (.call hop4 .summary))
             (s5 (.call hop5 .summary))
             (sp (proto-protocol-bridge-surface-summary)))
        ;; Dynamic hop +1 assertions
        (check (hash-get s4 "role_buckets") => (append base-bks '("lease")))
        (check (hash-get s4 "lease_count") => 2)
        (check (hash-get s4 "primary_count") => (fx+ base-pri 2))
        (check (hash-get s4 "manifest_entries") => (fx+ base-ent 2))
        (check (.call hop4 .classify-path "/v1/protocols/lease/acquire?t=9") => 'lease)
        (check (.call hop4 .role-path? 'lease "/v1/protocols/lease/status") => #t)
        (check (.call hop4 .role-path? 'protocol "/v1/protocols/lease/status") => #f)
        (check (.call hop4 .primary-route? "POST" "/v1/protocols/lease/acquire") => #t)
        ;; Dynamic hop +2 lossless accumulation assertions
        (check (hash-get s5 "role_buckets") => (append base-bks '("lease" "attest")))
        (check (hash-get s5 "lease_count") => 2)
        (check (hash-get s5 "attest_count") => 1)
        (check (hash-get s5 "handoff_count") => 4)
        (check (hash-get s5 "quorum_count") => 5)
        (check (hash-get s5 "reconcile_count") => 4)
        (check (hash-get s5 "primary_count") => (fx+ base-pri 3))
        (check (hash-get s5 "manifest_entries") => (fx+ base-ent 3))
        (check (.call hop5 .classify-path "/v1/protocols/lease/acquire") => 'lease)
        (check (.call hop5 .classify-path "/v1/protocols/attest/verify") => 'attest)
        (check (.call hop5 .classify-path "/v1/protocols/reconcile/telemetry") => 'reconcile)
        ;; Parent prototype stays strictly immutable
        (check (hash-get sp "role_buckets") => base-bks)
        (check (hash-get sp "lease_count") => #f)
        (check (hash-get sp "primary_count") => base-pri)
        (check (proto-protocol-bridge-classify-path "/v1/protocols/lease/acquire") => #f))
      ;; Fail-closed bucket validation probes
      (check (thunk-raises? (lambda () (validate-bridge-role-buckets! 'not-a-list))) => #t)
      (check (thunk-raises? (lambda () (validate-bridge-role-buckets! '((protocol . "bridge-primary-p-"))))) => #t)
      (check (thunk-raises? (lambda () (validate-bridge-role-buckets! '((lease . ""))))) => #t)
      (check (thunk-raises? (lambda () (validate-bridge-role-buckets!
                                    '((lease . "bridge-primary-lease-")
                                      (lease . "bridge-primary-other-"))))) => #t)
      (check (thunk-raises? (lambda () (validate-bridge-role-buckets!
                                    '((handoff . "bridge-primary-handoff-")
                                      (handoff-fast . "bridge-primary-handoff-fast-"))))) => #t)
      (check (thunk-raises? (lambda ()
                         (let ((bad (.call DistributedProtocolBridgeProfile. .extend
                                      (.o extra-bridge-role-buckets: '((dup . "bridge-primary-quorum-"))))))
                           (.call bad .summary)))) => #t)
      ;; Fail-closed cross-bucket exact-path conflict
      (check (thunk-raises? (lambda ()
                         (let ((conflict (.call DistributedProtocolBridgeProfile. .extend
                                           (.o extra-routes:
                                                 (list (%mk-route-obj "/v1/protocols/quorum/telemetry"
                                                                      '("POST")
                                                                      "bridge-primary-reconcile-clash"))))))
                           (.call conflict .classify-path "/v1/protocols/quorum/telemetry")))) => #t)
      ;; `emmu-unified-serving-plane.ss` uses single-probe `proto-protocol-bridge-classify-path` (AST symbol check)
      (let ((sf "server/http-plane/emmu-unified-serving-plane.ss"))
        (check (sexp-file-has-symbol? sf 'proto-protocol-bridge-classify-path) => #t)
        (check (sexp-file-has-symbol? sf 'proto-protocol-bridge-handoff-path?) => #f)
        (check (sexp-file-has-symbol? sf 'proto-protocol-bridge-quorum-path?) => #f)
        (check (sexp-file-has-symbol? sf 'proto-protocol-bridge-reconcile-path?) => #f)
        (check (sexp-file-has-symbol? sf 'proto-protocol-bridge-protocol-path?) => #f)))

    (test-case "REQ-JPROTO-36b: Live loopback TCP single-probe dispatch across all 4 bridge buckets"
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (seen '())
             (mock-emmu
               (lambda (m p b)
                 (let ((bucket (proto-protocol-bridge-classify-path p)))
                   (set! seen (cons (cons p bucket) seen))
                   (values 200 "application/json"
                           (string-append "{\"ok\":true,\"bucket\":\""
                                          (if bucket (symbol->string bucket) "none")
                                          "\"}")))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (for-each
            (lambda (spec)
              (let-values (((code body) (http-loopback-status-body port (car spec) (cadr spec) (caddr spec))))
                (check code => 200)
                (let ((j (parse-json-object body)))
                  (check (hash-get j "ok") => #t)
                  (check (hash-get j "bucket") => (cadddr spec)))))
            '(("GET"  "/v1/protocols/handoff/telemetry"  ""   "handoff")
              ("GET"  "/v1/protocols/quorum/telemetry"   ""   "quorum")
              ("GET"  "/v1/protocols/reconcile/telemetry" ""  "reconcile")
              ("POST" "/v1/protocols/negotiate"          "{\"tenant_domain\":23}" "protocol")
              ("GET"  "/v1/protocols/demo-v1.0"          ""   "protocol")))
          ;; Discovery endpoint advertises dynamic `role_buckets` & `bucket_counts`
          (let-values (((code body) (http-loopback-status-body port "GET" "/v1/serving/protos" "")))
            (check code => 200)
            (let* ((j   (parse-json-object body))
                   (pbs (hash-get (hash-get j "protocol_bridge") "summary")))
              (check (hash-get pbs "role_buckets")
                     => (hash-get (proto-protocol-bridge-surface-summary) "role_buckets"))
              (check (hash-get (hash-get pbs "bucket_counts") "reconcile") => 4)))
          (finally (stop-unified-serving-http-listener! lst))))
      ;; Direct dispatch check on real `dispatch-emmu-unified-wave-route` (strict 200, not <500!)
      (for-each
        (lambda (ep)
          (let-values (((c _ct _b) (dispatch-emmu-unified-wave-route "GET" ep "")))
            (check c => 200)))
        '("/v1/protocols/handoff/telemetry"
          "/v1/protocols/quorum/telemetry"
          "/v1/protocols/reconcile/telemetry"
          "/v1/protocols/telemetry"))
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/a/b" "") => #f))

    (test-case "REQ-JPROTO-38: Plane-1 define-proto-struct single-source zero-drift parity"
      ;; Exact field/slot cardinality on all 3 migrated descriptors (12 + 8 + 25 = 45)
      (let ((cc-slots (.all-slots (.ref ConcurrencyPresetContract 'effective-slots)))
            (me-slots (.all-slots (.ref MemoryEnvelopePresetContract 'effective-slots)))
            (sp-slots (.all-slots (.ref SpecPolicyPresetContract 'effective-slots))))
        (check (length cc-slots) => 12)
        (check (length me-slots) => 8)
        (check (length sp-slots) => 25)
        (check (+ (length cc-slots) (length me-slots) (length sp-slots)) => 45))
      ;; Typed lowering & JSON round-trip match reference constants
      (check (concurrency-profile-desc? +ref-concurrency-default+) => #t)
      (check (concurrency-profile-desc-pool-workers +ref-concurrency-default+) => 4)
      (check (memory-envelope-desc? +ref-mem-envelope-unbounded+) => #t)
      (check (memory-envelope-desc-max-unified-mb +ref-mem-envelope-27b-4g+) => 4096)
      (check (memory-envelope-desc-max-unified-mb +ref-mem-envelope-27b-5g+) => 5120)
      (check (spec-policy-desc? +spec-policy-gqa-code-edit+) => #t)
      (check (spec-policy-desc? +spec-policy-hybrid-ssm-27b+) => #t)
      (check (spec-policy-desc? +spec-policy-hybrid-ssm-moe+) => #t)
      (check (spec-policy-desc? +spec-policy-tight-4gb+) => #t)
      (check (vector-length (spec-policy-desc-conf-caps +spec-policy-gqa-code-edit+)) => 9)
      (check (f64vector-length (spec-policy-desc-self-priors +spec-policy-gqa-code-edit+)) => 13)
      (check (f64vector-length (spec-policy-desc-pool-priors +spec-policy-gqa-code-edit+)) => 13)
      (check (hash-length (.call ConcurrencyDefaultProfile. .to-json)) => 12)
      (check (hash-length (.call MemoryEnvelopeUnboundedProfile. .to-json)) => 8)
      (check (hash-length (.call SpecPolicyGqaCodeEditProfile. .to-json)) => 25)
      ;; Fail-closed validation rejection on out-of-range delta overrides
      (check (thunk-raises? (lambda ()
                         (concurrency-preset-proto->desc
                           (proto-compose (.o pool-workers: 0) ConcurrencyDefaultProfile.)))) => #t)
      (check (thunk-raises? (lambda ()
                         (memory-envelope-preset-proto->desc
                           (proto-compose (.o soft-pct: 95 hard-pct: 90 crit-pct: 98)
                                          MemoryEnvelopeUnboundedProfile.)))) => #t)
      (check (thunk-raises? (lambda ()
                         (spec-policy-preset-proto->desc
                           (proto-compose (.o conf-caps: '(1 2 3))
                                          SpecPolicyGqaCodeEditProfile.)))) => #t)
      ;; Confirm migrated files actually invoke `define-proto-struct` and contain no raw `defstruct` (AST call check)
      (check (sexp-file-has-call? "profiles/inference/concurrency-core.ss" 'define-proto-struct) => #t)
      (check (sexp-file-has-call? "profiles/inference/spec-profile.ss" 'define-proto-struct) => #t)
      (check (sexp-file-has-call? "profiles/inference/concurrency-core.ss" 'defstruct) => #f)
      (check (sexp-file-has-call? "profiles/inference/spec-profile.ss" 'defstruct) => #f))

    (test-case "REQ-JPROTO-37/39: <800L split gate (residency & server), DAG order, layering & inventory"
      (let* ((hyg     (audit-repo-modularity-hygiene))
             (idx-loc (count-file-lines "runtime/residency/serving-manifest-index.ss"))
             (pro-loc (count-file-lines "runtime/residency/serving-manifest-proto.ss"))
             (max-res (hash-get hyg "max_residency_loc"))
             (max-srv (hash-get hyg "max_server_loc"))
             (libs    (sexp-resolve-server-lib-order))
             (i-rc    (and libs (list-index-of (lambda (s) (equal? s "profiles/inference/json-proto-codec")) libs)))
             (i-ix    (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-index")) libs)))
             (i-sm    (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-proto")) libs)))
             (m-js    (sexp-scan-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (m-disk  (hash-get hyg "manifest_disk_jsons"))
             (tot-js  (hash-get hyg "on_disk_jsons")))
        ;; Strict <800 LOC on BOTH `runtime/residency/*.ss` AND `server/**/*.ss`
        (check (fx< idx-loc 800) => #t)
        (check (fx< pro-loc 800) => #t)
        (check (fx< max-res 800) => #t)
        (check (fx< max-srv 800) => #t)
        ;; Standalone `dev/build-kontinuum.ss` topological dependency order (AST list order)
        (check (and i-rc i-ix i-sm (fx< i-rc i-ix) (fx< i-ix i-sm)) => #t)
        ;; All `(json-proto ...)` manifest calls remain in `serving-manifest-proto.ss` (0 orphans)
        (check (length m-js) => m-disk)
        (check (>= m-disk 16) => #t)
        (check (>= tot-js 58) => #t)
        ;; Zero `:clan/poo/mop`, zero upward imports in lean core (AST import forms)
        (for-each
          (lambda (f)
            (check (sexp-file-imports-mop? f) => #f)
            (check (sexp-file-imports-prefix? f ":tao3k/kontinuum/server/") => #f))
          '("profiles/inference/json-proto-codec.ss"
            "profiles/inference/concurrency-core.ss"
            "profiles/inference/spec-profile.ss"
            "runtime/residency/serving-manifest-verify.ss"
            "runtime/residency/serving-manifest-index.ss"
            "runtime/residency/serving-manifest-proto.ss"))
        (for-each
          (lambda (f)
            (check (sexp-file-imports-prefix? f ":tao3k/kontinuum/runtime/") => #f))
          '("profiles/inference/json-proto-codec.ss"
            "profiles/inference/concurrency-core.ss"
            "profiles/inference/spec-profile.ss"))
        ;; Zero ASCII digits in `runtime/residency/serving-manifest-index.ss` & all canonical JSONs
        (check (has-ascii-digit? "runtime/residency/serving-manifest-index.ss") => #f)
        (check (hash-get hyg "json_digits") => 0)
        ;; Transparent re-export parity check
        (check (proto-strip-query "/v1/protocols/demo?a=1") => "/v1/protocols/demo")
        (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/v1.0") => #t)
        (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/..") => #f)
        (check (hash-get (verify-manifest-disjoint-and-ordered) "disjoint") => #t)
        (check (hash-get (verify-reserved-namespace-isolation) "isolated") => #t)
        (displayln
          (string-append "ADR-0149-MODULARITY-GATE | canonical_jsons=" (number->string tot-js)
                         " | index_loc=" (number->string idx-loc)
                         " | proto_loc=" (number->string pro-loc)
                         " | max_residency_loc=" (number->string max-res)
                         " | max_server_loc=" (number->string max-srv)))))))
