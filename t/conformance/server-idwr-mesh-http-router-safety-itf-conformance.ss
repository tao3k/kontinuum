;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/mesh-http-router.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ServerIdwrMeshHttpRouterSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-http-router-safety"
  source-path:          "server/http-plane/features/cluster-gateway/mesh-http-router.ss"
  boundary-probe-id:    "server-idwr-mesh-http-router-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-http-router-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. String & request-line security bounds
    (cf-assert-true!  "pfx-ok"      (http-str-prefix? "GET " "GET /v1"))
    (cf-assert-true!  "sfx-ok"      (http-str-suffix? "/v1" "GET /v1"))
    (cf-assert-eq! "find-sub-ok" (http-str-find-sub "abc/def" "/" 0) 3)
    (cf-assert-true!  "rl-ok"       (http-rl-valid-target? "GET /v1/models?limit=10 HTTP/1.1"))
    (cf-assert-false! "rl-trav"     (http-rl-valid-target? "GET /v1/../etc HTTP/1.1"))
    (cf-assert-false! "rl-pct-2e"   (http-rl-valid-target? "GET /v1/%2e%2e/etc HTTP/1.1"))
    (cf-assert-false! "rl-pct-00"   (http-rl-valid-target? "GET /v1/%00 HTTP/1.1"))
    (cf-assert-false! "rl-bad-meth" (http-rl-valid-target? "get /v1 HTTP/1.1"))
    (cf-assert-true!  "rl-match"    (http-rl-match? "POST /v1/chat HTTP/1.1" "POST" "/v1/chat"))
    (cf-assert-false! "rl-match-nt" (http-rl-match? "POST /v1/chat HTTP/1.1" 123 "/v1/chat"))
    (cf-assert-true!  "rl-prefix"   (http-rl-prefix? "GET /v1/models/qwen HTTP/1.1" "GET" "/v1/models"))
    (cf-assert-eq! "qparam-ok"   (http-rl-query-param-int "GET /v1?limit=25 HTTP/1.1" "limit" 10 1 100) 25)
    (cf-assert-eq! "qparam-clmp" (http-rl-query-param-int "GET /v1?limit=500 HTTP/1.1" "limit" 10 1 100) 100)
    (cf-assert-eq! "qparam-inv"  (http-rl-query-param-int "GET /v1?limit=25 HTTP/1.1" "limit" 10 100 1) 10)

    ;; 2. Strict fail-closed Content-Length parser (blocks CL smuggling)
    (cf-assert-eq! "cl-zero"     (http-parse-content-length "0") 0)
    (cf-assert-eq! "cl-trim"     (http-parse-content-length "  128 \r") 128)
    (cf-assert-eq! "cl-cap"      (http-parse-content-length (number->string +http-max-content-length+)) +http-max-content-length+)
    (cf-assert-false! "cl-over"     (http-parse-content-length (number->string (+ +http-max-content-length+ 1))))
    (cf-assert-false! "cl-comma"    (http-parse-content-length "10, 20"))
    (cf-assert-false! "cl-neg"      (http-parse-content-length "-5"))
    (cf-assert-false! "cl-alpha"    (http-parse-content-length "1abc2"))
    (cf-assert-false! "cl-empty"    (http-parse-content-length "   "))
    (cf-assert-false! "cl-nonstr"   (http-parse-content-length 42))

    ;; 3. Bearer auth & CRLF response-splitting guards
    (cf-assert-eq! "bearer-ok"   (http-parse-bearer-auth "  BeArEr   tok_123  ") "tok_123")
    (cf-assert-false! "bearer-sp"   (http-parse-bearer-auth "Bearer tok bad"))
    (cf-assert-false! "bearer-crlf" (http-parse-bearer-auth "Bearer tok\r\nX: 1"))
    (cf-assert-false! "bearer-bad"  (http-parse-bearer-auth "Basic abc"))
    (cf-assert-true!  "hdr-safe"    (http-header-value-safe? "application/json; charset=utf-8"))
    (cf-assert-false! "hdr-cr"      (http-header-value-safe? "ok\r\nEvil: 1"))
    (cf-assert-false! "hdr-nul"     (http-header-value-safe? (string #\a (integer->char 0))))
    (cf-assert-false! "hdr-del"     (http-header-value-safe? (string #\a (integer->char 127))))

    ;; 4. Zero-alloc UTF-8 byte length across 1/2/3/4-byte codepoints
    (cf-assert-eq! "utf8-ascii"  (http-utf8-byte-length "hello") 5)
    (cf-assert-eq! "utf8-2b"     (http-utf8-byte-length (string (integer->char #x00e9))) 2)
    (cf-assert-eq! "utf8-3b"     (http-utf8-byte-length (string (integer->char #x4e2d))) 3)
    (cf-assert-eq! "utf8-4b"     (http-utf8-byte-length (string (integer->char #x1f600))) 4)

    ;; 5. Pure response head builder + JSON/text writer + request reader over string ports
    (let ((head (http-format-response-head "200 OK" "application/json" 2 '(("X-Trace" . "t1")))))
      (cf-assert-true! "head-status" (http-str-prefix? "HTTP/1.1 200 OK\r\n" head))
      (cf-assert-true! "head-extra"  (and (http-str-find-sub head "X-Trace: t1\r\n" 0) #t))
      (cf-assert-true! "head-cl"     (and (http-str-find-sub head "Content-Length: 2\r\n" 0) #t)))
    (cf-assert-rejects! "head-bad-st"   (lambda () (http-format-response-head "200 OK\r\nEvil: 1" "text/plain" 0)))
    (cf-assert-rejects! "head-bad-ct"   (lambda () (http-format-response-head "200 OK" "text/plain\nX: 1" 0)))
    (cf-assert-rejects! "head-neg-len"  (lambda () (http-format-response-head "200 OK" "text/plain" -1)))
    (cf-assert-rejects! "head-bad-xhdr" (lambda () (http-format-response-head "200 OK" "text/plain" 0 '(("X-Bad" . "v\r\nE: 1")))))

    ;; 6. http-read-request + zero-alloc http-req-header + CL smuggling rejection
    (let* ((raw-ok "POST /v1/chat HTTP/1.1\r\nHost: mesh\r\nAuthorization: Bearer sec99\r\nContent-Length: 11\r\n\r\n{\"a\":\"hi!\"}")
           (req (http-read-request (open-input-string raw-ok))))
      (cf-assert-true!  "req-parsed"   (pair? req))
      (cf-assert-eq! "req-line"     (car req) "POST /v1/chat HTTP/1.1")
      (cf-assert-eq! "req-body"     (cadr req) "{\"a\":\"hi!\"}")
      (cf-assert-eq! "req-bearer"   (http-req-bearer-token req) "sec99")
      (cf-assert-eq! "req-hdr-ci"   (http-req-header req "HOST" "") "mesh")
      (cf-assert-eq! "req-hdr-miss" (http-req-header req "X-None" "d") "d"))
    (cf-assert-false! "req-smuggle-comma"
      (http-read-request (open-input-string "POST /v1 HTTP/1.1\r\nContent-Length: 5, 10\r\n\r\nhello")))
    (cf-assert-false! "req-smuggle-dup"
      (http-read-request (open-input-string "POST /v1 HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 8\r\n\r\nhello")))

    ;; 7. JSON extractors & tenant resolution
    (let ((j "{\"tenant_domain\":4096,\"n\":7,\"flag\":true,\"messages\":[{\"content\":\"hello\"}]}"))
      (cf-assert-eq! "j-tenant" (http-json-extract-valid-tenant j) 4096)
      (cf-assert-eq! "j-res-ex" (http-resolve-tenant-domain j '((tenant-domain . 99))) 4096)
      (cf-assert-eq! "j-res-au" (http-resolve-tenant-domain "{}" '((tenant-domain . 99))) 99)
      (cf-assert-eq! "j-res-df" (http-resolve-tenant-domain "{}" #f) 1001)
      (cf-assert-eq! "j-int"    (http-json-extract-int j "n" 0) 7)
      (cf-assert-true!  "j-bool"   (http-json-extract-bool j "flag" #f))
      (cf-assert-eq! "j-last"   (http-json-extract-last-content j "") "hello")
      (cf-assert-false! "j-bad-tn" (http-json-extract-valid-tenant "{\"tenant_domain\":0}")))

    ;; 8. Response writers on string ports
    (let ((p1 (open-output-string))
          (p2 (open-output-string)))
      (http-write-json-response p1 "200 OK" (hash ("ok" #t)))
      (http-write-text-response p2 "200 OK" "text/plain" "pong")
      (cf-assert-true! "w-json" (and (http-str-find-sub (get-output-string p1) "\"ok\":true" 0) #t))
      (cf-assert-true! "w-text" (and (http-str-find-sub (get-output-string p2) "Content-Length: 4\r\n" 0) #t))))

  state-check!:
  (lambda (st _idx)
    (let ((cl   (cf-jint  (cf-jref st "contentLen")))
          (ub   (cf-jint  (cf-jref st "utf8Bytes")))
          (tid  (cf-jint  (cf-jref st "tenantId")))
          (safe (cf-jbool (cf-jref st "crlfSafe")))
          (uo   (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-safe"      safe)
      (cf-assert-eq! "st-cl-parse"  (http-parse-content-length (number->string cl)) cl)
      (cf-assert-true!  "st-ub-nonneg" (fx>= ub 0))
      (cf-assert-eq! "st-tenant"
        (http-json-extract-valid-tenant (string-append "{\"tenant_domain\":" (number->string tid) "}"))
        tid)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((cl (fx+ 16 (fxmodulo (fx+ (fx* wid 31) it) 4096)))
           (head (http-format-response-head "200 OK" "application/json" cl '(("X-Mesh" . "ok")))))
      (cf-assert-eq! "w-cl" (http-parse-content-length (number->string cl)) cl)
      (cf-assert-eq! "w-utf8" (http-utf8-byte-length head) (string-length head))
      (cf-assert-true!  "w-rl" (http-rl-match? "POST /v1/chat HTTP/1.1" "POST" "/v1/chat"))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((cl  (cf-jint (cf-jref final-st "contentLen")))
          (tid (cf-jint (cf-jref final-st "tenantId"))))
      (cf-assert-false! "attack-cl-overflow-rejected"
        (http-parse-content-length (number->string cl)))
      (cf-assert-false! "attack-tenant-zero-rejected"
        (http-json-extract-valid-tenant (string-append "{\"tenant_domain\":" (number->string tid) "}")))
      (cf-assert-false! "attack-crlf-rejected"
        (http-header-value-safe? "200 OK\r\nX-Injected: 1")))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshHttpRouterSafetySpec. args))
