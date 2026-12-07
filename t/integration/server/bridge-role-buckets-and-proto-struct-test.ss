;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP E2E & Contract Gate for ADR-0149 (REQ-JPROTO-36..40):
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
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export bridge-role-buckets-and-proto-struct-test)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json s)
  (string->json s %json-opts))

(def (%read-all path)
  (call-with-input-file path (lambda (p) (read-line p #f))))

(def (%count-lines path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (if (eof-object? (read-line p)) n (lp (fx+ n 1)))))))

(def (%find-sub (hay : :string) (needle : :string) (start : :fixnum))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i start))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring hay i (fx+ i nn)) needle) i)
       (else (lp (fx+ i 1)))))))

(def (%has-digit? (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let ((ci (char->integer (string-ref s i))))
          (if (and (fx>= ci 48) (fx<= ci 57)) #t (lp (fx+ i 1))))))))

(def (%ends-with? (s : :string) (sfx : :string))
  (let ((sn (string-length s))
        (xn (string-length sfx)))
    (and (fx>= sn xn) (string=? (substring s (fx- sn xn) sn) sfx))))

(def (%list-files-rec dir suffix)
  (if (not (file-exists? dir))
    '()
    (let lp ((ents (directory-files dir)) (acc '()))
      (if (null? ents)
        acc
        (let* ((nm (car ents))
               (p  (string-append dir "/" nm)))
          (cond
           ((eq? (file-type p) 'directory)
            (lp (cdr ents) (append (%list-files-rec p suffix) acc)))
           ((%ends-with? nm suffix)
            (lp (cdr ents) (cons p acc)))
           (else (lp (cdr ents) acc))))))))

(def (%sexp-has-symbol-prefix? form pfx)
  (cond
   ((symbol? form)
    (let* ((s (symbol->string form))
           (n (string-length pfx)))
      (and (fx>= (string-length s) n)
           (string=? (substring s 0 n) pfx))))
   ((pair? form)
    (or (%sexp-has-symbol-prefix? (car form) pfx)
        (%sexp-has-symbol-prefix? (cdr form) pfx)))
   (else #f)))

(def (%file-import-has-prefix? path pfx)
  (call-with-input-file path
    (lambda (p)
      (let lp ()
        (let ((form (read p)))
          (cond
           ((eof-object? form) #f)
           ((and (pair? form) (eq? (car form) 'import)
                 (%sexp-has-symbol-prefix? (cdr form) pfx))
            #t)
           (else (lp))))))))

(def (%scan-file-json-protos path)
  (let ((dir (path-directory path))
        (out '()))
    (def (walk x)
      (when (pair? x)
        (if (and (eq? (car x) 'json-proto)
                 (pair? (cdr x))
                 (pair? (cddr x))
                 (string? (caddr x)))
          (set! out (cons (path-normalize (path-expand (caddr x) dir)) out))
          (begin (walk (car x)) (walk (cdr x))))))
    (call-with-input-file path
      (lambda (p)
        (let lp ()
          (let ((f (read p)))
            (unless (eof-object? f) (walk f) (lp))))))
    out))

(def (%raises? thunk)
  (with-catch (lambda (_) #t) (lambda () (thunk) #f)))

(def (%http-request port method path body)
  (let* ((p   (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
         (bb  (string->bytes body))
         (req (string-append
                method " " path " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Connection: close\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length bb)) "\r\n\r\n"
                body))
         (rb  (string->bytes req)))
    (try
      (write-subu8vector rb 0 (u8vector-length rb) p)
      (force-output p)
      (let ((buf (make-u8vector 4096))
            (chunks '()))
        (let lp ()
          (let ((n (read-subu8vector buf 0 4096 p)))
            (if (fx> n 0)
              (let ((cp (make-u8vector n)))
                (subu8vector-move! buf 0 n cp 0)
                (set! chunks (cons cp chunks))
                (lp))
              (let* ((rev (reverse chunks))
                     (tot (let sum ((xs rev) (a 0))
                            (if (null? xs) a (sum (cdr xs) (fx+ a (u8vector-length (car xs)))))))
                     (all (make-u8vector tot)))
                (let cp-lp ((xs rev) (off 0))
                  (when (pair? xs)
                    (let ((k (u8vector-length (car xs))))
                      (subu8vector-move! (car xs) 0 k all off)
                      (cp-lp (cdr xs) (fx+ off k)))))
                (let* ((raw (bytes->string all))
                       (sep (or (%find-sub raw "\r\n\r\n" 0) (string-length raw)))
                       (hdr (substring raw 0 sep))
                       (bdy (if (fx< (fx+ sep 4) (string-length raw))
                              (substring raw (fx+ sep 4) (string-length raw))
                              ""))
                       (sp1 (or (%find-sub hdr " " 0) 0))
                       (code (string->number (substring hdr (fx+ sp1 1) (fx+ sp1 4)))))
                  (values (or code 0) bdy)))))))
      (finally (close-port p)))))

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
      ;; Default 3 role buckets + summary metadata parity
      (let* ((bks (proto-protocol-bridge-role-buckets))
             (sum (proto-protocol-bridge-surface-summary))
             (bc  (hash-get sum "bucket_counts")))
        (check (map car bks) => '(handoff quorum reconcile))
        (check (hash-get sum "role_buckets") => '("handoff" "quorum" "reconcile"))
        (check (hash-get sum "handoff_count") => 4)
        (check (hash-get sum "quorum_count") => 5)
        (check (hash-get sum "reconcile_count") => 4)
        (check (hash-get bc "handoff") => 4)
        (check (hash-get bc "quorum") => 5)
        (check (hash-get bc "reconcile") => 4)
        (check (hash-get sum "primary_count") => 16)
        (check (hash-get sum "fallback_count") => 3)
        (check (hash-get sum "manifest_entries") => 19))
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
            (check (proto-protocol-bridge-handoff-path? m) => (eq? cls 'handoff))
            (check (proto-protocol-bridge-quorum-path? m) => (eq? cls 'quorum))
            (check (proto-protocol-bridge-reconcile-path? m) => (eq? cls 'reconcile))
            (check (proto-protocol-bridge-protocol-path? m) => (eq? cls 'protocol))))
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
      ;; Multi-hop dynamic 4th ('lease) & 5th ('attest) child overlays — ZERO compiler edits!
      (let* ((hop4 (.call DistributedProtocolBridgeProfile. .extend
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
        ;; Hop 4 assertions
        (check (hash-get s4 "role_buckets") => '("handoff" "quorum" "reconcile" "lease"))
        (check (hash-get s4 "lease_count") => 2)
        (check (hash-get s4 "primary_count") => 18)
        (check (hash-get s4 "manifest_entries") => 21)
        (check (.call hop4 .classify-path "/v1/protocols/lease/acquire?t=9") => 'lease)
        (check (.call hop4 .role-path? 'lease "/v1/protocols/lease/status") => #t)
        (check (.call hop4 .role-path? 'protocol "/v1/protocols/lease/status") => #f)
        (check (.call hop4 .primary-route? "POST" "/v1/protocols/lease/acquire") => #t)
        ;; Hop 5 lossless accumulation assertions
        (check (hash-get s5 "role_buckets") => '("handoff" "quorum" "reconcile" "lease" "attest"))
        (check (hash-get s5 "lease_count") => 2)
        (check (hash-get s5 "attest_count") => 1)
        (check (hash-get s5 "handoff_count") => 4)
        (check (hash-get s5 "quorum_count") => 5)
        (check (hash-get s5 "reconcile_count") => 4)
        (check (hash-get s5 "primary_count") => 19)
        (check (hash-get s5 "manifest_entries") => 22)
        (check (.call hop5 .classify-path "/v1/protocols/lease/acquire") => 'lease)
        (check (.call hop5 .classify-path "/v1/protocols/attest/verify") => 'attest)
        (check (.call hop5 .classify-path "/v1/protocols/reconcile/telemetry") => 'reconcile)
        ;; Parent prototype stays strictly immutable
        (check (hash-get sp "role_buckets") => '("handoff" "quorum" "reconcile"))
        (check (hash-get sp "lease_count") => #f)
        (check (hash-get sp "primary_count") => 16)
        (check (proto-protocol-bridge-classify-path "/v1/protocols/lease/acquire") => #f))
      ;; Fail-closed bucket validation probes
      (check (%raises? (lambda () (validate-bridge-role-buckets! 'not-a-list))) => #t)
      (check (%raises? (lambda () (validate-bridge-role-buckets! '((protocol . "bridge-primary-p-"))))) => #t)
      (check (%raises? (lambda () (validate-bridge-role-buckets! '((lease . ""))))) => #t)
      (check (%raises? (lambda () (validate-bridge-role-buckets!
                                    '((lease . "bridge-primary-lease-")
                                      (lease . "bridge-primary-other-"))))) => #t)
      (check (%raises? (lambda () (validate-bridge-role-buckets!
                                    '((handoff . "bridge-primary-handoff-")
                                      (handoff-fast . "bridge-primary-handoff-fast-"))))) => #t)
      (check (%raises? (lambda ()
                         (let ((bad (.call DistributedProtocolBridgeProfile. .extend
                                      (.o extra-bridge-role-buckets: '((dup . "bridge-primary-quorum-"))))))
                           (.call bad .summary)))) => #t)
      ;; Fail-closed cross-bucket exact-path conflict
      (check (%raises? (lambda ()
                         (let ((conflict (.call DistributedProtocolBridgeProfile. .extend
                                           (.o extra-routes:
                                                 (list (%mk-route-obj "/v1/protocols/quorum/telemetry"
                                                                      '("POST")
                                                                      "bridge-primary-reconcile-clash"))))))
                           (.call conflict .classify-path "/v1/protocols/quorum/telemetry")))) => #t)
      ;; `emmu-unified-serving-plane.ss` uses single-probe `proto-protocol-bridge-classify-path`
      (let ((src (%read-all "server/http-plane/emmu-unified-serving-plane.ss")))
        (check (and (%find-sub src "proto-protocol-bridge-classify-path" 0) #t) => #t)
        (check (%find-sub src "proto-protocol-bridge-handoff-path?" 0) => #f)
        (check (%find-sub src "proto-protocol-bridge-quorum-path?" 0) => #f)
        (check (%find-sub src "proto-protocol-bridge-reconcile-path?" 0) => #f)
        (check (%find-sub src "proto-protocol-bridge-protocol-path?" 0) => #f)))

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
              (let-values (((code body) (%http-request port (car spec) (cadr spec) (caddr spec))))
                (check code => 200)
                (let ((j (%parse-json body)))
                  (check (hash-get j "ok") => #t)
                  (check (hash-get j "bucket") => (cadddr spec)))))
            '(("GET"  "/v1/protocols/handoff/telemetry"  ""   "handoff")
              ("GET"  "/v1/protocols/quorum/telemetry"   ""   "quorum")
              ("GET"  "/v1/protocols/reconcile/telemetry" ""  "reconcile")
              ("POST" "/v1/protocols/negotiate"          "{\"tenant_domain\":23}" "protocol")
              ("GET"  "/v1/protocols/demo-v1.0"          ""   "protocol")))
          ;; Discovery endpoint advertises dynamic `role_buckets` & `bucket_counts`
          (let-values (((code body) (%http-request port "GET" "/v1/serving/protos" "")))
            (check code => 200)
            (let* ((j   (%parse-json body))
                   (pbs (hash-get (hash-get j "protocol_bridge") "summary")))
              (check (hash-get pbs "role_buckets") => '("handoff" "quorum" "reconcile"))
              (check (hash-get (hash-get pbs "bucket_counts") "reconcile") => 4)))
          (finally (stop-unified-serving-http-listener! lst))))
      ;; Direct dispatch check on real `dispatch-emmu-unified-wave-route`
      (let-values (((c _ct _b) (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/quorum/telemetry" "")))
        (check (and (fixnum? c) (fx>= c 200) (fx< c 500)) => #t))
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
      (check (%raises? (lambda ()
                         (concurrency-preset-proto->desc
                           (proto-compose (.o pool-workers: 0) ConcurrencyDefaultProfile.)))) => #t)
      (check (%raises? (lambda ()
                         (memory-envelope-preset-proto->desc
                           (proto-compose (.o soft-pct: 95 hard-pct: 90 crit-pct: 98)
                                          MemoryEnvelopeUnboundedProfile.)))) => #t)
      (check (%raises? (lambda ()
                         (spec-policy-preset-proto->desc
                           (proto-compose (.o conf-caps: '(1 2 3))
                                          SpecPolicyGqaCodeEditProfile.)))) => #t)
      ;; Confirm migrated files actually invoke `define-proto-struct` and contain no raw `defstruct`
      (let ((cc-src (%read-all "profiles/inference/concurrency-core.ss"))
            (sp-src (%read-all "profiles/inference/spec-profile.ss")))
        (check (and (%find-sub cc-src "(define-proto-struct" 0) #t) => #t)
        (check (and (%find-sub sp-src "(define-proto-struct" 0) #t) => #t)
        (check (%find-sub cc-src "(defstruct " 0) => #f)
        (check (%find-sub sp-src "(defstruct " 0) => #f)))

    (test-case "REQ-JPROTO-37/39: <800L split gate (residency & server), DAG order, layering & inventory"
      (let* ((idx-loc (%count-lines "runtime/residency/serving-manifest-index.ss"))
             (pro-loc (%count-lines "runtime/residency/serving-manifest-proto.ss"))
             (res-ss  (%list-files-rec "runtime/residency" ".ss"))
             (srv-ss  (%list-files-rec "server" ".ss"))
             (max-res (apply max (map %count-lines res-ss)))
             (max-srv (apply max (map %count-lines srv-ss)))
             (bk      (%read-all "dev/build-kontinuum.ss"))
             (i-rc    (%find-sub bk "\"runtime/residency/json-proto-codec\"" 0))
             (i-ix    (%find-sub bk "\"runtime/residency/serving-manifest-index\"" 0))
             (i-sm    (%find-sub bk "\"runtime/residency/serving-manifest-proto\"" 0))
             (m-js    (%scan-file-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (m-disk  (%list-files-rec "runtime/residency/manifests" ".json"))
             (p-disk  (%list-files-rec "profiles/platforms" ".json"))
             (i-disk  (%list-files-rec "profiles/inference" ".json"))
             (tot-js  (+ (length m-disk) (length p-disk) (length i-disk))))
        ;; Strict <800 LOC on BOTH `runtime/residency/*.ss` AND `server/**/*.ss`
        (check (fx< idx-loc 800) => #t)
        (check (fx< pro-loc 800) => #t)
        (check (fx< max-res 800) => #t)
        (check (fx< max-srv 800) => #t)
        ;; Standalone `dev/build-kontinuum.ss` 3-module dependency order
        (check (and i-rc i-ix i-sm (fx< i-rc i-ix) (fx< i-ix i-sm)) => #t)
        ;; All 16 `(json-proto ...)` manifest calls remain in `serving-manifest-proto.ss`
        (check (length m-js) => (length m-disk))
        (check (length m-disk) => 16)
        (check tot-js => 58)
        ;; Zero `:clan/poo/mop`, zero upward imports in lean core
        (for-each
          (lambda (f)
            (check (%file-import-has-prefix? f ":clan/poo/mop") => #f)
            (check (%file-import-has-prefix? f ":tao3k/kontinuum/server/") => #f))
          '("profiles/inference/json-proto-codec.ss"
            "profiles/inference/concurrency-core.ss"
            "profiles/inference/spec-profile.ss"
            "runtime/residency/json-proto-codec.ss"
            "runtime/residency/serving-manifest-index.ss"
            "runtime/residency/serving-manifest-proto.ss"))
        (for-each
          (lambda (f)
            (check (%file-import-has-prefix? f ":tao3k/kontinuum/runtime/") => #f))
          '("profiles/inference/json-proto-codec.ss"
            "profiles/inference/concurrency-core.ss"
            "profiles/inference/spec-profile.ss"))
        ;; Zero ASCII digits in `runtime/residency/serving-manifest-index.ss` & all canonical JSONs
        (check (%has-digit? "runtime/residency/serving-manifest-index.ss") => #f)
        (for-each (lambda (jf) (check (%has-digit? jf) => #f))
                  (append m-disk p-disk i-disk))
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
