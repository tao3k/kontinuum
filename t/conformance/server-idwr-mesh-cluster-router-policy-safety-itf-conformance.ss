;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/cluster-router-policy.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router http-str-find-sub)
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .+)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy)

(include "conformance-funflow-runner.ss")

(.def (ServerIdwrMeshClusterRouterPolicySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-cluster-router-policy-safety"
  source-path:          "server/http-plane/features/cluster-gateway/cluster-router-policy.ss"
  boundary-probe-id:    "server-idwr-mesh-cluster-router-policy-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-cluster-router-policy-safety:p8-storm"
  attack-probe-id:      "server-idwr-mesh-cluster-router-policy-safety:attack:bad-port-or-status-oob"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((pn  (cf-jint (cf-jref st "portNum")))
           (hs  (cf-jint (cf-jref st "httpStatus")))
           (mf  (cf-jint (cf-jref st "maxFailover")))
           (be  (router-parse-backend-spec (string-append "http://127.0.0.1:" (number->string pn)) 0))
           (pr  (router-parse-http-status (string-append "HTTP/1.1 " (number->string hs) " OK\r")))
           (pol (.+ (cluster-router-policy-default) (.o max-failover-attempts: mf)))
           (flt (router-filter-proxy-headers '(("Connection" . "close") ("X-Node" . "n1")))))
      (cf-assert-eq! "replay-port" (router-aref be 'port 0) pn)
      (cf-assert-eq! "replay-status" (car pr) hs)
      (cf-assert-true! "replay-pol-coh" (cluster-router-policy-coherent? pol))
      (cf-assert-eq! "replay-flt-len" (length flt) 1)))

  boundary-check!:
  (lambda ()
    (let ((def-pol (cluster-router-policy-default)))
      ;; 1. Default policy & base coherence
      (cf-assert-true! "def-pol-coh" (cluster-router-policy-coherent? def-pol))
      (cf-assert-true! "base-pol-coh" (cluster-router-policy-coherent? ClusterRouterPolicyBase.))
      (cf-assert-false! "pol-nonobj" (cluster-router-policy-coherent? 'not-obj))
      (cf-assert-false! "pol-empty-pid"
        (cluster-router-policy-coherent? (.+ def-pol (.o policy-id: ""))))
      (cf-assert-false! "pol-crlf-pid"
        (cluster-router-policy-coherent? (.+ def-pol (.o policy-id: "bad\r\nid"))))
      (cf-assert-false! "pol-bad-strat"
        (cluster-router-policy-coherent? (.+ def-pol (.o routing-strategy: "random"))))
      (cf-assert-false! "pol-bad-path"
        (cluster-router-policy-coherent? (.+ def-pol (.o probe-endpoint: "no-slash"))))
      (cf-assert-false! "pol-bad-health"
        (cluster-router-policy-coherent? (.+ def-pol (.o health-endpoint: ""))))
      (cf-assert-false! "pol-bad-disc"
        (cluster-router-policy-coherent? (.+ def-pol (.o protocol-discovery-endpoint: "bad"))))
      (cf-assert-false! "pol-neg-smw"
        (cluster-router-policy-coherent? (.+ def-pol (.o same-model-weight: -0.1))))
      (cf-assert-false! "pol-inf-sbw"
        (cluster-router-policy-coherent? (.+ def-pol (.o spectral-bridge-weight: +inf.0))))
      (cf-assert-false! "pol-neg-infp"
        (cluster-router-policy-coherent? (.+ def-pol (.o inflight-penalty: -1.0))))
      (cf-assert-false! "pol-bad-fst-lo"
        (cluster-router-policy-coherent? (.+ def-pol (.o failover-on-status: '(99)))))
      (cf-assert-false! "pol-bad-fst-hi"
        (cluster-router-policy-coherent? (.+ def-pol (.o failover-on-status: '(600)))))
      (cf-assert-false! "pol-bad-fst-improper"
        (cluster-router-policy-coherent? (.+ def-pol (.o failover-on-status: 503))))
      (cf-assert-false! "pol-neg-mfa"
        (cluster-router-policy-coherent? (.+ def-pol (.o max-failover-attempts: -1))))
      (cf-assert-false! "pol-hi-mfa"
        (cluster-router-policy-coherent? (.+ def-pol (.o max-failover-attempts: 17))))
      (cf-assert-false! "pol-bad-hdr"
        (cluster-router-policy-coherent? (.+ def-pol (.o sticky-header: "Bad Header"))))
      (cf-assert-false! "pol-emmu-false"
        (cluster-router-policy-coherent? (.+ def-pol (.o emmu-native-only: #f))))

      ;; 2. Backend spec parser (string, https, default port 80, pair, fail-closed rejections)
      (let ((b1 (router-parse-backend-spec "http://127.0.0.1:8080/v1" 0))
            (b2 (router-parse-backend-spec "https://node-2.local/readyz" 1))
            (b3 (router-parse-backend-spec (cons "10.0.0.1" 65535) 2)))
        (cf-assert-eq! "b1-port" (router-aref b1 'port 0) 8080)
        (cf-assert-true! "b1-host" (string=? (router-aref b1 'host "") "127.0.0.1"))
        (cf-assert-eq! "b2-default-port" (router-aref b2 'port 0) 80)
        (cf-assert-eq! "b3-max-port" (router-aref b3 'port 0) 65535))
      (cf-assert-true! "be-rej-neg-idx" (cf-rejects-error? (lambda () (router-parse-backend-spec "127.0.0.1:80" -1))))
      (cf-assert-true! "be-rej-port-0" (cf-rejects-error? (lambda () (router-parse-backend-spec "127.0.0.1:0" 0))))
      (cf-assert-true! "be-rej-port-hi" (cf-rejects-error? (lambda () (router-parse-backend-spec "127.0.0.1:65536" 0))))
      (cf-assert-true! "be-rej-port-alpha" (cf-rejects-error? (lambda () (router-parse-backend-spec "127.0.0.1:abc" 0))))
      (cf-assert-true! "be-rej-empty-host" (cf-rejects-error? (lambda () (router-parse-backend-spec ":8080" 0))))
      (cf-assert-true! "be-rej-crlf-host" (cf-rejects-error? (lambda () (router-parse-backend-spec (cons "a\r\nb" 80) 0))))
      (cf-assert-true! "be-rej-bad-pair-port" (cf-rejects-error? (lambda () (router-parse-backend-spec (cons "127.0.0.1" 0) 0))))
      (cf-assert-true! "be-rej-type" (cf-rejects-error? (lambda () (router-parse-backend-spec 42 0))))

      ;; 3. Zero-alloc HTTP status parser
      (cf-assert-eq! "st-100" (car (router-parse-http-status "HTTP/1.1 100 Continue")) 100)
      (cf-assert-eq! "st-200" (car (router-parse-http-status "HTTP/1.1 200 OK\r")) 200)
      (cf-assert-eq! "st-599" (car (router-parse-http-status "HTTP/1.1 599")) 599)
      (cf-assert-eq! "st-non-str" (car (router-parse-http-status 123)) 502)
      (cf-assert-eq! "st-no-sp" (car (router-parse-http-status "MALFORMED")) 502)
      (cf-assert-eq! "st-lo-99" (car (router-parse-http-status "HTTP/1.1 099 Low")) 502)
      (cf-assert-eq! "st-hi-600" (car (router-parse-http-status "HTTP/1.1 600 High")) 502)
      (cf-assert-eq! "st-2digit" (car (router-parse-http-status "HTTP/1.1 20 Short")) 502)
      (cf-assert-eq! "st-complex" (car (router-parse-http-status "HTTP/1.1 1+2i Complex")) 502)

      ;; 4. Zero-alloc ASCII CI header lookup, hop-by-hop filter, req parser, member-int?
      (let ((hdrs '(("Content-Length" . "12")
                    ("CONNECTION" . "keep-alive")
                    ("Transfer-Encoding" . "chunked")
                    ("Content-Type" . "application/json")
                    ("X-Cache-Affinity-Key" . "k-42")
                    ("X-Custom" . "ok"))))
        (cf-assert-true! "href-ci-hit" (string=? (router-header-ref hdrs "x-cache-affinity-key" "") "k-42"))
        (cf-assert-true! "href-miss" (string=? (router-header-ref hdrs "x-missing" "dflt") "dflt"))
        (let ((kept (router-filter-proxy-headers hdrs)))
          (cf-assert-eq! "flt-count" (length kept) 2)
          (cf-assert-true! "flt-first" (string=? (caar kept) "X-Cache-Affinity-Key"))))
      (cf-assert-true! "req-normal"
        (equal? (router-parse-req-method-path "POST /v1/chat?stream=1 HTTP/1.1\r")
                (cons "POST" "/v1/chat")))
      (cf-assert-true! "req-bad-path-norm"
        (equal? (router-parse-req-method-path "GET bad-path HTTP/1.1")
                (cons "GET" "/")))
      (cf-assert-true! "req-non-str"
        (equal? (router-parse-req-method-path #f) (cons "GET" "/")))
      (cf-assert-true! "mem-hit" (router-member-int? 503 '(502 503 504)))
      (cf-assert-false! "mem-miss" (router-member-int? 200 '(502 503 504)))
      (cf-assert-true! "mem-nonfx" (router-member-int? 503.0 '(502 503 504)))
      (cf-assert-false! "mem-nonfx-miss" (router-member-int? 200.0 '(502 503 504)))
      ;; 5. Pure HTTP/1.1 wire request formatter (empty vs non-empty body & bearer token)
      (let ((req-body (router-format-http-request "POST" "/v1/chat" "127.0.0.1" 8080 "{\"a\":1}" "tok-1"))
            (req-get  (router-format-http-request "GET" "/readyz" "127.0.0.1" 8080 "" "")))
        (cf-assert-true! "fmt-has-clen" (if (http-str-find-sub req-body "Content-Length: 7\r\n" 0) #t #f))
        (cf-assert-true! "fmt-has-auth" (if (http-str-find-sub req-body "Authorization: Bearer tok-1\r\n" 0) #t #f))
        (cf-assert-false! "fmt-get-no-clen" (if (http-str-find-sub req-get "Content-Length:" 0) #t #f))
        (cf-assert-false! "fmt-get-no-auth" (if (http-str-find-sub req-get "Authorization:" 0) #t #f)))
      (cf-assert-true! "fault-counter-int" (fixnum? (cluster-router-policy-fault-count)))
      (reset-cluster-router-policy-fault-count!)
      (cf-assert-eq! "fault-counter-reset" (cluster-router-policy-fault-count) 0)))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((port (fx+ 8000 (fxmodulo (fx+ tid iter) 500)))
           (be   (router-parse-backend-spec (string-append "http://127.0.0.1:" (number->string port)) tid))
           (st   (router-parse-http-status "HTTP/1.1 503 Service Unavailable\r"))
           (flt  (router-filter-proxy-headers '(("Connection" . "close") ("X-Routed" . "n1")))))
      (cf-assert-eq! "w-port" (router-aref be 'port 0) port)
      (cf-assert-eq! "w-st" (car st) 503)
      (cf-assert-true! "w-mem" (router-member-int? (car st) '(502 503 504)))
      (cf-assert-eq! "w-flt" (length flt) 1)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((pn  (cf-jint (cf-jref final-st "portNum")))
           (hs  (cf-jint (cf-jref final-st "httpStatus")))
           (mf  (cf-jint (cf-jref final-st "maxFailover")))
           (st  (router-parse-http-status (string-append "HTTP/1.1 " (number->string hs) " Bad")))
           (bad (.+ (cluster-router-policy-default) (.o max-failover-attempts: mf emmu-native-only: #f))))
      (cf-assert-true! "attack-bad-port-rej"
        (cf-rejects-error? (lambda () (router-parse-backend-spec (string-append "http://127.0.0.1:" (number->string pn)) 0))))
      (cf-assert-eq! "attack-status-clamped-502" (car st) 502)
      (cf-assert-false! "attack-bad-policy-rej" (cluster-router-policy-coherent? bad)))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshClusterRouterPolicySpec. args))
