;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Red-Team Verification Suite for ADR-0169 (REQ-JPROTO-66..70):
;;;   1. Fail-closed warm WorkspaceDaemon fast-attach in root `build.ss` (<= 60 LOC),
;;;      per-profile isolated daemon dirs, manifest freshness guard (`--no-daemon`),
;;;      `daemon start`/`watch` json-proto extra-inputs, and `dev/just/serve.just` recipes.
;;;   2. Canonical `rc-query-exact-int` & `rc-single-segment-tail` in `route-contract.ss`.
;;;   3. Zero remaining silent `%json-int` / `%fbi-int` helpers across all 13
;;;      `server/http-plane/emmu-*.ss` routers; live fail-closed 400/403 red-team tests
;;;      across all 7 newly hardened routers + `http-agent-routes.ss`.

(import :std/test
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-bloom-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/server/delimited-control/http-agent-routes
        :tao3k/kontinuum/t/integration/server/manifest-contract-test-kit)

(export warm-workspace-daemon-fast-attach-and-complete-http-query-segment-hardening-test)

(def (%read-text path)
  (call-with-input-file path (lambda (p) (read-line p #f))))

(def (%file-loc path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (let ((ln (read-line p)))
          (if (eof-object? ln) n (lp (fx+ n 1))))))))

(def (%str-has? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx= nn 0) #t)
     ((fx> nn hn) #f)
     (else
      (let ((lim (fx- hn nn)))
        (let lp ((i 0))
          (cond
           ((fx> i lim) #f)
           ((let ck ((k 0))
              (cond
               ((fx>= k nn) #t)
               ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
               (else #f))) #t)
           (else (lp (fx+ i 1))))))))))

(def (%count-silent-int-defs dir)
  (let ((files (directory-files dir)))
    (let lp ((fs files) (cnt 0))
      (if (null? fs)
        cnt
        (let ((f (car fs)))
          (if (and (fx> (string-length f) 3)
                   (string=? (substring f (fx- (string-length f) 3) (string-length f)) ".ss"))
            (let* ((forms (read-file-sexps (string-append dir "/" f)))
                   (hits (let lp2 ((xs forms) (c 0))
                           (if (null? xs)
                             c
                             (let ((form (car xs)))
                               (lp2 (cdr xs)
                                    (if (and (pair? form)
                                             (eq? (car form) 'def)
                                             (pair? (cdr form))
                                             (pair? (cadr form))
                                             (memq (caadr form) '(%json-int %fbi-int)))
                                      (fx+ c 1)
                                      c)))))))
              (lp (cdr fs) (fx+ cnt hits)))
            (lp (cdr fs) cnt)))))))

(def (%dispatch-status fn method path body)
  (let ((res (call-with-values (lambda () (fn method path body)) list)))
    (if (and (pair? res) (integer? (car res))) (car res) #f)))

(def warm-workspace-daemon-fast-attach-and-complete-http-query-segment-hardening-test
  (test-suite "ADR-0169 warm WorkspaceDaemon fast-attach & complete HTTP query/segment/int hardening"

    (test-case "REQ-JPROTO-66/67: Root build.ss <= 60 LOC warm daemon fast-attach & serve.just recipes"
      (let ((bs  (%read-text "build.ss"))
            (sj  (%read-text "dev/just/serve.just"))
            (loc (%file-loc "build.ss")))
        (check (fx<= loc 60) => #t)
        (check (%str-has? bs "daemon-manifest-fresh?") => #t)
        (check (%str-has? bs "workspace-daemon-try-port") => #t)
        (check (%str-has? bs "daemon-dir:") => #t)
        (check (%str-has? bs "max-heap-mb: 4096") => #t)
        (check (%str-has? bs "\"--no-daemon\"") => #t)
        (check (%str-has? bs "attach-json-proto-extra-inputs") => #t)
        (check (%str-has? bs "assert-pure-scheme-control-plane-boundary!") => #t)
        (check (%str-has? bs "(.get Server __std-make-spec)") => #t)
        (check (%str-has? bs ".gerbil/daemon") => #f)
        (check (%str-has? bs ".gerbil/runtime") => #f)
        (check (%str-has? sj "serve-libs-daemon-start:") => #t)
        (check (%str-has? sj "serve-libs-daemon-status:") => #t)
        (check (%str-has? sj "serve-libs-daemon-stop:") => #t)
        (check (%str-has? sj "serve-daemon-start:") => #t)
        (check (%str-has? sj "serve-daemon-status:") => #t)
        (check (%str-has? sj "serve-daemon-stop:") => #t)
        (check (%str-has? sj "serve-cas-stats:") => #t)))

    (test-case "REQ-JPROTO-68: Canonical rc-query-exact-int & rc-single-segment-tail fail-closed"
      ;; Anchored query extraction
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?tenant_domain=42" "tenant_domain" #f 0 +rc-max-u32+) => 42)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?foo=1&tenant_domain=77&bar=2" "tenant_domain" #f 0 +rc-max-u32+) => 77)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry" "tenant_domain" #f 0 +rc-max-u32+) => #f)
      ;; Never matches unanchored path fragment or suffix-matching key name
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry/tenant_domain=42" "tenant_domain" #f 0 +rc-max-u32+) => #f)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?xtenant_domain=42" "tenant_domain" #f 0 +rc-max-u32+) => #f)
      ;; Malformed / negative / float / empty query values return 'invalid
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?tenant_domain=abc" "tenant_domain" #f 0 +rc-max-u32+) => 'invalid)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?tenant_domain=1.5" "tenant_domain" #f 0 +rc-max-u32+) => 'invalid)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?tenant_domain=-5" "tenant_domain" #f 0 +rc-max-u32+) => 'invalid)
      (check (rc-query-exact-int "/v1/emmu/sessions/telemetry?tenant_domain=" "tenant_domain" #f 0 +rc-max-u32+) => 'invalid)
      ;; Single-segment REST tail extraction
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/kontinuum-emmu-silicon-control-v1")
             => "kontinuum-emmu-silicon-control-v1")
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/a/b") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/..") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/a..b") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/id?x=1") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/protocols/id#frag") => #f)
      (check (rc-single-segment-tail "/v1/protocols/" "/v1/other/id") => #f))

    (test-case "REQ-JPROTO-69/70: Live fail-closed red-team checks on all 7 newly hardened EMMU routers & agent routes"
      ;; 1. Observability / quota serving
      (check (%dispatch-status dispatch-emmu-observability-quota-route
                               "POST" "/v1/emmu/sessions/quota/admit"
                               "{\"tenant_domain\":\"bad\"}") => 403)
      (check (%dispatch-status dispatch-emmu-observability-quota-route
                               "POST" "/v1/emmu/sessions/quota/admit"
                               "{\"tenant_domain\":101,\"action\":\"configure\",\"max_sessions\":false}") => 400)
      (check (%dispatch-status dispatch-emmu-observability-quota-route
                               "POST" "/v1/emmu/sessions/quota/admit"
                               "{\"tenant_domain\":101,\"action\":\"release\",\"rel_bytes\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-observability-quota-route
                               "POST" "/v1/emmu/sessions/quota/admit"
                               "{\"tenant_domain\":101,\"req_tokens\":1.5}") => 400)
      (check (%dispatch-status dispatch-emmu-observability-quota-route
                               "POST" "/v1/emmu/sessions/signal/trigger"
                               "{\"tenant_domain\":false}") => 403)

      ;; 2. Graceful drain serving
      (check (%dispatch-status dispatch-emmu-graceful-drain-route
                               "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                               "{\"max_slots\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-graceful-drain-route
                               "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                               "{\"req_fence_epoch\":-3}") => 400)

      ;; 3. Audit chain & policy reload serving
      (check (%dispatch-status dispatch-emmu-audit-policy-route
                               "POST" "/v1/emmu/audit/append"
                               "{\"tenant_domain\":1.5}") => 403)
      (check (%dispatch-status dispatch-emmu-audit-policy-route
                               "POST" "/v1/emmu/audit/append"
                               "{\"tenant_domain\":101,\"http_status\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-audit-policy-route
                               "POST" "/v1/emmu/policy/reload"
                               "{\"tenant_domain\":101,\"max_sessions\":false}") => 400)

      ;; 4. Durable checkpoint serving
      (check (%dispatch-status dispatch-emmu-durable-checkpoint-route
                               "POST" "/v1/emmu/sessions/durable-stream/start"
                               "{\"tenant_domain\":\"bad\"}") => 403)
      (check (%dispatch-status dispatch-emmu-durable-checkpoint-route
                               "POST" "/v1/emmu/sessions/durable-stream/start"
                               "{\"tenant_domain\":101,\"n_layers\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-durable-checkpoint-route
                               "POST" "/v1/emmu/sessions/durable-stream/resume"
                               "{\"tenant_domain\":101,\"session_id\":\"s1\",\"now_ms\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-durable-checkpoint-route
                               "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                               "{\"tenant_domain\":0}") => 403)
      (check (%dispatch-status dispatch-emmu-durable-checkpoint-route
                               "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                               "{\"tenant_domain\":101,\"n_layers\":false}") => 400)

      ;; 5. Distributed protocol serving (single-segment tail + exact int)
      (check (%dispatch-status dispatch-emmu-distributed-protocol-route
                               "GET" "/v1/protocols/a/b" "") => #f)
      (check (%dispatch-status dispatch-emmu-distributed-protocol-route
                               "GET" "/v1/protocols/.." "") => #f)
      (check (%dispatch-status dispatch-emmu-distributed-protocol-route
                               "POST" "/v1/protocols/negotiate"
                               "{\"tenant_domain\":101,\"required_caps\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-distributed-protocol-route
                               "POST" "/v1/routing/cache-affinity"
                               "{\"tenant_domain\":\"bad\"}") => 403)

      ;; 6. Federated Bloom serving (exact int rejects inexact flonum 1.0 & strings)
      (check (%dispatch-status dispatch-emmu-federated-bloom-route
                               "POST" "/v1/protocols/inventory/gossip"
                               "{\"tenant_domain\":1.5}") => 403)
      (check (%dispatch-status dispatch-emmu-federated-bloom-route
                               "POST" "/v1/protocols/inventory/gossip"
                               "{\"tenant_domain\":101,\"source_port\":\"bad\"}") => 400)
      (check (%dispatch-status dispatch-emmu-federated-bloom-route
                               "POST" "/v1/protocols/inventory/discover-peers"
                               "{\"tenant_domain\":101,\"hash_hi\":1.5}") => 400)
      (check (%dispatch-status dispatch-emmu-federated-bloom-route
                               "POST" "/v1/protocols/inventory/prewarm"
                               "{\"tenant_domain\":101,\"requested_blocks\":false}") => 400)

      ;; 7. Unified serving plane (anchored telemetry + JSON false rejection)
      (check (%dispatch-status dispatch-emmu-unified-wave-route
                               "GET" "/v1/emmu/sessions/telemetry-evil?tenant_domain=42" "") => #f)
      (check (%dispatch-status dispatch-emmu-unified-wave-route
                               "GET" "/v1/emmu/sessions/telemetry?tenant_domain=abc" "") => 403)
      (check (%dispatch-status dispatch-emmu-unified-wave-route
                               "GET" "/v1/emmu/sessions/telemetry?xtenant_domain=42" "") => 403)
      (check (%dispatch-status dispatch-emmu-unified-wave-route
                               "GET" "/v1/emmu/sessions/telemetry?tenant_domain=42" "") => 200)
      (check (%dispatch-status dispatch-emmu-unified-wave-route
                               "POST" "/v1/emmu/unified-wave"
                               "{\"tenant_domain\":42,\"n_reqs\":false,\"req_cand_lists\":[[1]]}") => 400)

      ;; 8. Delimited-control http-agent-routes exact-int & zero-alloc contains
      (check (http-json-int (hash ("k" 1.0)) "k" 99) => 99)
      (check (http-json-int (hash ("k" 42)) "k" 99) => 42)
      (check (http-str-contains? "qwen4-35b-a3b" "qwen") => #t)
      (check (http-str-contains? "qwen4-35b-a3b" "gemma") => #f))

    (test-case "ADR-0169 Repo-Wide Structural & Hygiene Gate"
      (let* ((silent-cnt (%count-silent-int-defs "server/http-plane"))
             (agent-txt  (%read-text "server/delimited-control/http-agent-routes.ss"))
             (build-loc  (%file-loc "build.ss"))
             (res-files  (list-files-recursive "runtime/residency" ".ss"))
             (srv-files  (list-files-recursive "server" ".ss"))
             (max-res    (foldl max 0 (map %file-loc res-files)))
             (max-srv    (foldl max 0 (map %file-loc srv-files))))
        (check silent-cnt => 0)
        (check (%str-has? agent-txt "(string-contains ") => #f)
        (check (fx<= build-loc 60) => #t)
        (check (fx< max-res 800) => #t)
        (check (fx< max-srv 800) => #t)
        (displayln "ADR-0169-GATE | build_ss_loc=" build-loc
                   " | silent_json_int_defs=" silent-cnt
                   " | max_res=" max-res
                   " | max_srv=" max-srv)))))
