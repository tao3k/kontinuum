;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/http-plane/features/delimited-gateway
;;; Feature:   delimited-control-dynamic-config-sync
;;;
;;; Fast zero-GPU `Std.Testing` property, O-const complexity, microbenchmark,
;;; and adversarial unit verification for `Server.delimited-control` Dynamic
;;; Configuration & Native-Sync Convergence (`REQ-DCDC-1..6`).

(export DelimitedControlDynamicConfigSpec.
        delimited-control-dynamic-config-sync-pbt-test
        delimited-control-dynamic-config-sync-unit-test)

(import :std/test
        :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/objects
                 capabilities formal-requirements)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-agent-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def (%make-test-gw (port 19680) (admin-tok #f))
  (make-openai-sse-gateway port #f #f #f #f
                           dynamic-config: (make-dynamic-config-runtime DefaultConfigInterface.)
                           admin-token:    admin-tok))

(def (%json-opts)
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%http-exchange port req-str)
  (let ((c (open-tcp-client (list server-address: "127.0.0.1"
                                  port-number: port
                                  coalesce: #f))))
    (try
      (let ((bytes (string->utf8 req-str)))
        (write-subu8vector bytes 0 (u8vector-length bytes) c)
        (force-output c))
      (let ((chunks '())
            (buf (make-u8vector 4096 0)))
        (let lp ()
          (let ((k (read-subu8vector buf 0 4096 c)))
            (if (and (fixnum? k) (fx> k 0))
              (begin
                (set! chunks (cons (subu8vector buf 0 k) chunks))
                (lp))
              (utf8->string
                (apply u8vector-append (reverse chunks)))))))
      (finally (with-catch void (lambda () (close-port c)))))))

(def (%http-split-status-and-json raw)
  (let* ((sep "\r\n\r\n")
         (n   (string-length raw))
         (idx (let lp ((i 0))
                (cond
                 ((fx> (fx+ i 4) n) #f)
                 ((string=? (substring raw i (fx+ i 4)) sep) i)
                 (else (lp (fx+ i 1))))))
         (hdr (if idx (substring raw 0 idx) raw))
         (bdy (if idx (substring raw (fx+ idx 4) n) ""))
         (nl  (let lp ((i 0))
                (cond
                 ((fx>= i (string-length hdr)) (string-length hdr))
                 ((char=? (string-ref hdr i) #\return) i)
                 ((char=? (string-ref hdr i) #\newline) i)
                 (else (lp (fx+ i 1))))))
         (status-line (substring hdr 0 nl))
         (parsed (with-catch (lambda (_e) #f)
                   (lambda () (string->json bdy (%json-opts))))))
    (values status-line parsed)))

(def %dcdc-bench-gw (%make-test-gw 19681))

(.def (DelimitedControlDynamicConfigEngine. @ [AlgorithmEngineBase.])
  feature-name: 'delimited-control-dynamic-config-sync
  execute: (lambda (_input)
             (let ((snap (delimited-gateway-config-snapshot-ref %dcdc-bench-gw)))
               (and (delimited-gateway-config-snapshot? snap)
                    (fx>= (delimited-gateway-config-snapshot-gen snap) 1)
                    (pair? (delimited-gateway-config-snapshot-active-model-ids snap))))))

(define-algorithm-spec DelimitedControlDynamicConfigSpec. [AlgorithmVerificationSpec.]
  (engine: DelimitedControlDynamicConfigEngine.)
  (feature: 'delimited-control-dynamic-config-sync)

  (properties
    (property "resolved-model-always-member-of-active-catalog"
      (spec)
      (trials: 16)
      (seed: 721)
      ((idx (gen-fixnum-range 0 5)))
      (let* ((gw      (%make-test-gw 19682))
             (snap    (delimited-gateway-config-snapshot-ref gw))
             (active  (delimited-gateway-config-snapshot-active-model-ids snap))
             (queries (vector "" "qwen" "gemma" "unknown-orphan-model"
                              (car active) "nonexistent-xyz"))
             (q       (vector-ref queries idx)))
        (let-values (((_compact? slot mid) (delimited-gateway-resolve-model-slot gw q)))
          (and (or (= slot 1) (= slot 2))
               (and (member mid active) #t)))))

    (property "models-payload-deduped-and-default-first"
      (spec)
      (trials: 12)
      (seed: 727)
      ((n (gen-fixnum-range 1 4)))
      (let* ((gw    (%make-test-gw 19683))
             (pay   (delimited-gateway-models-payload gw))
             (data  (hash-ref pay "data"))
             (ids   (map (lambda (h) (hash-ref h "id")) data))
             (defid (hash-ref pay "default_model_id"))
             (seen  (make-hash-table))
             (nodup?
               (let lp ((xs ids))
                 (cond
                  ((null? xs) #t)
                  ((hash-get seen (car xs)) #f)
                  (else (hash-put! seen (car xs) #t) (lp (cdr xs)))))))
        (and (fx>= n 1)
             nodup?
             (pair? ids)
             (string=? (car ids) defid)
             (eq? (hash-ref (car data) "default") #t))))

    (property "atomic-watermark-monotone-and-exact"
      (spec)
      (trials: 16)
      (seed: 733)
      ((a (gen-fixnum-range 1 32))
       (b (gen-fixnum-range 1 32)))
      (let* ((box-m (make-atomic-fxbox 0))
             (r1    (delimited-gateway-record-max-in-flight! box-m a))
             (r2    (delimited-gateway-record-max-in-flight! box-m b))
             (cur   (delimited-gateway-counter-ref box-m)))
        (and (= r1 a)
             (= r2 (max a b))
             (= cur (max a b))))))

  (complexity
    (law "wait-free-delimited-config-snapshot-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (let ((snap (delimited-gateway-config-snapshot-ref %dcdc-bench-gw)))
          (and (delimited-gateway-config-snapshot? snap)
               (fx>= (delimited-gateway-config-snapshot-gen snap) 1))))))

  (benchmarks
    (benchmark "wait-free-delimited-config-snapshot-and-counter-hot-path"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (delimited-gateway-config-snapshot-ref %dcdc-bench-gw)
        (delimited-gateway-counter-ref (.@ %dcdc-bench-gw max-in-flight-atomic))
        (delimited-gateway-flag-ref (.@ %dcdc-bench-gw hibernated-atomic))))))

(define-algorithm-test-suite delimited-control-dynamic-config-sync-pbt-test
  "Server.delimited-control dynamic configuration and native-sync convergence"
  DelimitedControlDynamicConfigSpec.)

(def delimited-control-dynamic-config-sync-unit-test
  (test-suite "Server.delimited-control Dynamic Configuration & Native-Sync Adversarial Unit Suite"
    (test-case "objects registry declares REQ-DCDC-1..6 and gateway-dynamic-config"
      (check (and (member "REQ-DCDC-1" formal-requirements) #t) => #t)
      (check (and (member "REQ-DCDC-6" formal-requirements) #t) => #t)
      (check (and (member 'dynamic-config-catalog-sync capabilities) #t) => #t))

    (test-case "direct admin config dispatch enforces fail-closed 403 and live hot-reload + rollback"
      (let* ((gw    (%make-test-gw 19684 "dcdc-secret-tok"))
             (snap0 (delimited-gateway-config-snapshot-ref gw))
             (gen0  (delimited-gateway-config-snapshot-gen snap0))
             ;; 1. Missing/wrong Bearer token rejected fail-closed with 403
             (r-no  (delimited-gateway-handle-config-route!
                      gw "GET /v1/admin/config/domains HTTP/1.1" "" ""))
             (r-bad (delimited-gateway-handle-config-route!
                      gw "GET /v1/admin/config/domains HTTP/1.1" "" "Bearer wrong"))
             ;; 2. Valid Bearer token reads domains
             (r-ok  (delimited-gateway-handle-config-route!
                      gw "GET /v1/admin/config/domains HTTP/1.1" "" "Bearer dcdc-secret-tok")))
        (check (car r-no)  => "403 Forbidden")
        (check (car r-bad) => "403 Forbidden")
        (check (car r-ok)  => "200 OK")
        (check (delimited-gateway-config-snapshot-gen
                 (delimited-gateway-config-snapshot-ref gw))
               => gen0)
        ;; 3. Live hot-reload of `models` domain switches active profiles & default
        (let* ((patch-body
                 (json->string
                   (hash ("default-model-id" "gemma4-26b-a4b-moe")
                         ("active-profile-ids" (list "gemma4-26b-a4b-moe" "qwen4-35b-a3b-moe")))))
               (r-mut (delimited-gateway-handle-config-route!
                        gw "POST /v1/admin/config/models/json HTTP/1.1"
                        patch-body "Bearer dcdc-secret-tok"))
               (snap1 (delimited-gateway-config-snapshot-ref gw))
               (pay1  (delimited-gateway-models-payload gw))
               (ids1  (map (lambda (h) (hash-ref h "id")) (hash-ref pay1 "data"))))
          (check (car r-mut) => "200 OK")
          (check (fx> (delimited-gateway-config-snapshot-gen snap1) gen0) => #t)
          (check (delimited-gateway-config-snapshot-default-model-id snap1)
                 => "gemma4-26b-a4b-moe")
          (check (car ids1) => "gemma4-26b-a4b-moe")
          (check (and (member "qwen4-35b-a3b-moe" ids1) #t) => #t)
          ;; Default route resolution now yields the newly configured default (slot 1)
          (let-values (((compact? slot mid) (delimited-gateway-resolve-model-slot gw "")))
            (check compact? => #t)
            (check slot => 1)
            (check mid => "gemma4-26b-a4b-moe"))
          ;; Explicit request for qwen resolves to qwen4-35b-a3b-moe (slot 2)
          (let-values (((compact? slot mid)
                        (http-model-slot-from-req (hash ("model" "qwen")) "" "model" gw)))
            (check compact? => #f)
            (check slot => 2)
            (check mid => "qwen4-35b-a3b-moe"))
          ;; 4. Rollback restores previous default atomically
          (let* ((r-rb  (delimited-gateway-handle-config-route!
                          gw "POST /v1/admin/config/models/rollback HTTP/1.1"
                          "{}" "Bearer dcdc-secret-tok"))
                 (snap2 (delimited-gateway-config-snapshot-ref gw)))
            (check (car r-rb) => "200 OK")
            (check (delimited-gateway-config-snapshot-default-model-id snap2)
                   => (delimited-gateway-config-snapshot-default-model-id snap0)))
          ;; 5. Missing gateway strictly fails closed (zero global fallback snapshot box)
          (check-exception (delimited-gateway-config-snapshot-ref #f) true)
          (check-exception (delimited-gateway-default-model-id #f) true))))

    (test-case "serialized admission unwinds cleanly on exception AND SRFI-226 call/cc escape"
      (let ((gw (%make-test-gw 19685)))
        (check-exception
          (delimited-gateway-with-serialized-admission! gw
            (lambda () (error "deliberate-admission-error")))
          true)
        (check (delimited-gateway-counter-ref (.@ gw in-flight-atomic)) => 0)
        (check (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)) => 1)
        (check (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)) => 1)
        (let ((escaped
               (call/cc
                 (lambda (k)
                   (delimited-gateway-with-serialized-admission! gw
                     (lambda () (k 'escaped-cleanly)))))))
          (check escaped => 'escaped-cleanly))
        (check (delimited-gateway-counter-ref (.@ gw in-flight-atomic)) => 0)
        (check (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)) => 1)
        (check (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)) => 2)
        ;; Re-entry after both exception and call/cc escape succeeds with zero deadlock
        (check (delimited-gateway-with-serialized-admission! gw (lambda () 'reentered-ok))
               => 'reentered-ok)
        (check (delimited-gateway-counter-ref (.@ gw in-flight-atomic)) => 0)
        (check (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)) => 1)
        (check (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)) => 3)))

    (test-case "live loopback HTTP gateway serves dynamic /v1/models, /health, and /v1/admin/config/*"
      (let* ((port 19691)
             (gw   (%make-test-gw port "loop-admin-secret")))
        (start-openai-sse-gateway! gw)
        (try
          ;; 1. GET /health includes wait-free dynamic_config summary
          (let-values (((st-h h-obj)
                        (%http-split-status-and-json
                          (%http-exchange port "GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))))
            (check (string=? st-h "HTTP/1.1 200 OK") => #t)
            (let ((dc (hash-ref h-obj "dynamic_config")))
              (check (hash-ref dc "mounted") => #t)
              (check (hash-ref dc "doctor_ok") => #t)
              (check (fx>= (hash-ref dc "active_model_count") 1) => #t)))
          ;; 2. Unauthorized GET /v1/admin/config/domains fails closed (403)
          (let-values (((st-403 _obj)
                        (%http-split-status-and-json
                          (%http-exchange port "GET /v1/admin/config/domains HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))))
            (check (string=? st-403 "HTTP/1.1 403 Forbidden") => #t))
          ;; 3. Authorized POST /v1/admin/config/models/json updates GET /v1/models live
          (let* ((body (json->string
                         (hash ("default-model-id" "gemma4-26b-a4b-moe")
                               ("active-profile-ids" (list "gemma4-26b-a4b-moe" "qwen4-35b-a3b-moe")))))
                 (req  (string-append
                         "POST /v1/admin/config/models/json HTTP/1.1\r\n"
                         "Host: 127.0.0.1\r\n"
                         "Authorization: Bearer loop-admin-secret\r\n"
                         "Connection: close\r\n"
                         "Content-Length: " (number->string (u8vector-length (string->utf8 body))) "\r\n\r\n"
                         body)))
            (let-values (((st-m _obj)
                          (%http-split-status-and-json (%http-exchange port req))))
              (check (string=? st-m "HTTP/1.1 200 OK") => #t)))
          (let-values (((st-l l-obj)
                        (%http-split-status-and-json
                          (%http-exchange port "GET /v1/models HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))))
            (check (string=? st-l "HTTP/1.1 200 OK") => #t)
            (check (hash-ref l-obj "default_model_id") => "gemma4-26b-a4b-moe")
            (let ((ids (map (lambda (h) (hash-ref h "id")) (hash-ref l-obj "data"))))
              (check (car ids) => "gemma4-26b-a4b-moe")
              (check (and (member "qwen4-35b-a3b-moe" ids) #t) => #t)))
          ;; 4. Native HTTP/1.1 Keep-Alive: two sequential requests on ONE TCP connection!
          (let ((raw-ka (%http-exchange
                          port
                          (string-append
                            "GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
                            "GET /v1/models HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))))
            (check (http-str-contains? raw-ka "HTTP/1.1 200 OK") => #t)
            (check (http-str-contains? raw-ka "\"coord_gpu_mb\":0") => #t)
            (check (http-str-contains? raw-ka "\"default_model_id\":\"gemma4-26b-a4b-moe\"") => #t))
          (finally
            (stop-openai-sse-gateway! gw))))

    (test-case "supervised :std/actor protocol actor owns admin mutations and serves typed RPCs"
      (let* ((gw (%make-test-gw 19692 "actor-admin-secret"))
             (peer (start-delimited-gateway-config-actor! gw)))
        (try
          (check (delimited-gateway-config-actor-running? gw) => #t)
          (let* ((m0  (delimited-gateway-config-actor-call gw ['models]))
                 (h0  (delimited-gateway-config-actor-call gw ['health]))
                 (r0  (delimited-gateway-config-actor-call gw ['resolve "" ""]))
                 (no  (delimited-gateway-config-actor-call
                        gw ['admin-route "GET /v1/admin/config/domains HTTP/1.1" "" "Bearer bad"]))
                 (patch (json->string
                          (hash ("default-model-id" "gemma4-26b-a4b-moe")
                                ("active-profile-ids" (list "gemma4-26b-a4b-moe" "qwen4-35b-a3b-moe")))))
                 (ok  (delimited-gateway-config-actor-call
                        gw ['admin-route "POST /v1/admin/config/models/json HTTP/1.1"
                                         patch "Bearer actor-admin-secret"]))
                 (m1  (delimited-gateway-config-actor-call gw ['models]))
                 (r1  (delimited-gateway-config-actor-call gw ['resolve "" ""])))
            (check (pair? (hash-ref m0 "data")) => #t)
            (check (hash-ref h0 "mounted") => #t)
            (check (pair? r0) => #t)
            (check (car no) => "403 Forbidden")
            (check (car ok) => "200 OK")
            (check (hash-ref m1 "default_model_id") => "gemma4-26b-a4b-moe")
            (check (list-ref r1 1) => 1)
            (check (list-ref r1 2) => "gemma4-26b-a4b-moe"))
          (finally
            (stop-delimited-gateway-config-actor! gw)
            (check (delimited-gateway-config-actor-running? gw) => #f))))

    (test-case "hermetic HostHttpServerCap gateway dispatch & zero-alloc StillWireRing SSE protocol"
      (let ((hcap (make-hermetic-host-http-server-capability)))
        (with-host-http-server-capability hcap
          (lambda ()
            (let ((gw (%make-test-gw 0 "herm-secret")))
              (start-openai-sse-gateway! gw)
              (try
                (let* ((srv (delimited-gateway-flag-ref (.@ gw srv-atomic)))
                       (r-h (hermetic-http-server-dispatch! srv "GET" "/health"))
                       (r-m (hermetic-http-server-dispatch! srv "GET" "/v1/models"))
                       (r-4 (hermetic-http-server-dispatch! srv "GET" "/v1/nope"))
                       (r-s (make-hermetic-http-response))
                       (snk (open-http-response-sink r-s)))
                  (check (host-http-status-code (hermetic-http-response-status r-h)) => 200)
                  (check (http-str-contains? (hermetic-http-response-body-string r-h) "\"coord_gpu_mb\":0") => #t)
                  (check (host-http-status-code (hermetic-http-response-status r-m)) => 200)
                  (check (host-http-status-code (hermetic-http-response-status r-4)) => 404)
                  ;; Verify native SSE response headers + zero-alloc StillWireRing OpenAI delta + [DONE]
                  (http-send-sse-delta! snk "chatcmpl-herm" "Hello!" "gemma-4-26b-a4b")
                  (http-send-sse-done! snk)
                  (let ((hdrs (hermetic-http-response-headers r-s))
                        (body (hermetic-http-response-body-string r-s)))
                    (check (host-http-status-code (hermetic-http-response-status r-s)) => 200)
                    (check (cdr (assoc "Content-Type" hdrs)) => "text/event-stream; charset=utf-8")
                    (check (cdr (assoc "Cache-Control" hdrs)) => "no-cache")
                    (check (cdr (assoc "X-Accel-Buffering" hdrs)) => "no")
                    (check (http-str-contains? body "\"chat.completion.chunk\"") => #t)
                    (check (http-str-contains? body "\"created\":") => #t)
                    (check (http-str-contains? body "\"content\":\"Hello!\"") => #t)
                    (check (http-str-contains? body "data: [DONE]\n\n") => #t)))
                (finally
                  (stop-openai-sse-gateway! gw))))))))))))
