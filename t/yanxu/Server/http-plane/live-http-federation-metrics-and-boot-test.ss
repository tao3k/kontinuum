;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Hermetic HTTP/1.1 Wire + SSE + `/metrics` + `Std.Telemetry` +
;;; Declarative `BFL-4` Boot + `DRed` Retraction Test Suite for
;;; `(http-plane +l0-morphism-gateway)` + `(actor-protocol +epistemic-federation)`.

(import :std/test
        :std/encoding/json
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/metrics-routes
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export live-http-federation-metrics-and-boot-test)

(def (%make-b1-cart prompt lemma (ep 1) (pbytes #f))
  (efed.make-epistemic-bucket1-cartridge
    'universal 'canonical-utf8-ast-proof
    #x1122334455667788 #xAABBCCDD 248320 ep 8
    (if (u8vector? pbytes) #t #f) 0 1
    prompt lemma (if (u8vector? pbytes) pbytes (make-u8vector 0 0))))

(def (%has-prefix-line? lines pfx)
  (let ((pl (string-length pfx)))
    (let lp ((xs lines))
      (and (pair? xs)
           (or (and (string? (car xs))
                    (fx>= (string-length (car xs)) pl)
                    (string=? (substring (car xs) 0 pl) pfx))
               (lp (cdr xs)))))))

(def live-http-federation-metrics-and-boot-test
  (test-suite "Live HTTP Federation Boot, /v1/chat/completions JSON+SSE, /metrics, and DRed Retraction"

    (test-case "BFL-4: Declarative boot config admits disabled zero-overhead and rejects unsafe cut_interval"
      (let ((cfg-off (l0gw.resolve-live-federation-boot-config env-lookup: (lambda (_k) #f))))
        (check (l0gw.live-federation-boot-config-admitted? cfg-off) => #t)
        (check (l0gw.live-federation-boot-config-enabled? cfg-off) => #f)
        (check (l0gw.live-federation-boot-config-status-code cfg-off) => 1))
      (let ((cfg-bad (l0gw.resolve-live-federation-boot-config
                       env-lookup: (lambda (k)
                                     (cond ((string=? k "KONTINUUM_FEDERATION_SHM") "/tmp/dummy-fed.shm")
                                           ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "16")
                                           (else #f))))))
        (check (l0gw.live-federation-boot-config-admitted? cfg-bad) => #f)
        (check (l0gw.live-federation-boot-config-status-code cfg-bad) => 0))
      (check-exception
        (l0gw.boot-and-attach-live-federation-peer!
          env-lookup: (lambda (k)
                        (cond ((string=? k "KONTINUUM_FEDERATION_SHM") "/tmp/dummy-fed.shm")
                              ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "16")
                              (else #f))))
        true))

    (test-case "HTTP/1.1 JSON + SSE federated zero-GPU hits, live /metrics & Prometheus, and DRed retraction"
      (let* ((gw     (l0gw.reset-default-l0-morphism-gateway!))
             (peer   (efed.epistemic-federation-peer-create
                       "did:kont:http-gemma4-rx"
                       vocab-digest: 262144
                       eps-hw-milli: 15))
             (prompt "What is 17 * 23? Answer with just the digits.")
             (jopts  (JSONReadOptions key-as-symbol: #f object-as-hash: #t))
             (hcap   (make-hermetic-host-http-server-capability)))
        (unwind-protect
          (begin
            (l0gw.l0-morphism-gateway-attach-federation-peer!
              gw peer
              (lambda (_p l)
                (if (string=? l "391")
                  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(236800 236819 236770)
                    (lambda (_i _t) (values #t 11866 1))
                    eps-hw-milli: 15)
                  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(9999)
                    (lambda (_i _t) (values #t -12000 1))
                    eps-hw-milli: 15))))
            ;; Publish verified lemma + adversarial spoof onto peer ring
            (check (efed.epistemic-federation-send-bucket1-cartridge! peer (%make-b1-cart prompt "391" 1)) => #t)
            (check (efed.epistemic-federation-send-bucket1-cartridge! peer (%make-b1-cart "Spoof prompt?" "999" 1)) => #t)

            (with-host-http-server-capability hcap
              (lambda ()
                (let* ((mux (host-http-server-make-static-mux
                              (list
                                (cons "/metrics"
                                      (lambda (_req resp)
                                        (write-json-response! resp OK
                                          (hash ("l0_morphism_gateway" (l0gw.l0-morphism-gateway-metrics-hash gw))
                                                ("prometheus_lines" (length (build-std-telemetry-prometheus-metrics)))))))
                                (cons "/v1/chat/completions"
                                      (lambda (req resp)
                                        (let* ((obj (read-request-json req))
                                               (fu  (json-get obj "fact_updates"))
                                               (st? (eq? (json-get obj "stream") #t)))
                                          (when (and (list? fu) (pair? fu))
                                            (l0gw.l0-morphism-gateway-retract-dred-epoch! gw))
                                          (unless (l0gw.try-serve-openai-l0-morphism-gateway!
                                                    resp obj #t st? "req-fed-1" "gemma4-26b" gateway: gw)
                                            (write-json-response! resp OK
                                              (hash ("fallback_gpu_required" #t))))))))))
                       (srv (host-http-server-start!
                              mux: mux
                              listen: '("inet4:127.0.0.1:0")
                              log: (make-quiet-http-log-sink)
                              max-connections: 32
                              request-timeout-s: 10
                              response-timeout-s: 30)))
                  (unwind-protect
                    (begin
                      ;; 1. JSON POST /v1/chat/completions auto-harvests ring and resolves at 0 GPU dispatches!
                      (let* ((body (json->string (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                                                       ("temperature" 0.0) ("stream" #f))))
                             (r1   (hermetic-http-server-dispatch! srv "POST" "/v1/chat/completions" body))
                             (j1   (string->json (hermetic-http-response-body-string r1) jopts))
                             (k1   (hash-ref j1 "kontinuum")))
                        (check (host-http-status-code (hermetic-http-response-status r1)) => 200)
                        (check (hash-ref (hash-ref (car (hash-ref j1 "choices")) "message") "content") => "391")
                        (check (hash-ref k1 "gpu_wave_dispatches") => 0)
                        (check (hash-ref k1 "provenance") => "bucket1-federated-tier1"))

                      ;; 2. SSE streaming POST /v1/chat/completions serves same promoted lemma at 0 GPU!
                      (let* ((body (json->string (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                                                       ("temperature" 0.0) ("stream" #t))))
                             (r2   (hermetic-http-server-dispatch! srv "POST" "/v1/chat/completions" body))
                             (s2   (hermetic-http-response-body-string r2)))
                        (check (host-http-status-code (hermetic-http-response-status r2)) => 200)
                        (check (string-contains? s2 "\"content\":\"391\"") => #t)
                        (check (string-contains? s2 "\"provenance\":\"bucket1-federated-tier1\"") => #t)
                        (check (string-contains? s2 "[DONE]") => #t))

                      ;; 3. GET /metrics reports live federated counters + attached peer stats + Prometheus lines!
                      (let* ((r3 (hermetic-http-server-dispatch! srv "GET" "/metrics"))
                             (j3 (string->json (hermetic-http-response-body-string r3) jopts))
                             (m3 (hash-ref j3 "l0_morphism_gateway"))
                             (ps (hash-ref m3 "peer_stats"))
                             (prom (build-std-telemetry-prometheus-metrics)))
                        (check (host-http-status-code (hermetic-http-response-status r3)) => 200)
                        (check (hash-ref m3 "federated_promoted") => 1)
                        (check (hash-ref m3 "federated_rejected") => 1)
                        (check (hash-ref m3 "federated_hits") => 2)
                        (check (hash-ref m3 "gpu_wave_dispatches") => 0)
                        (check (hash-ref m3 "peer_attached") => #t)
                        (check (hash-ref ps "b1-slashed") => 1)
                        (check (pair? (filter (lambda (ln) (string-contains? ln "l0_morphism_gateway_federated_hits")) prom)) => #t))

                      ;; 4. Live HTTP `fact_updates` bumps DRed epoch (1 -> 2), IMMEDIATELY fencing stale lemma!
                      (let* ((body (json->string (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                                                       ("fact_updates" (list (hash ("id" "fact:17x23") ("valid" #f))))
                                                       ("temperature" 0.0) ("stream" #f))))
                             (r4   (hermetic-http-server-dispatch! srv "POST" "/v1/chat/completions" body))
                             (j4   (string->json (hermetic-http-response-body-string r4) jopts)))
                        (check (hash-ref j4 "fallback_gpu_required") => #t)
                        (let ((m4 (l0gw.l0-morphism-gateway-metrics-hash gw)))
                          (check (hash-ref m4 "dred_epoch") => 2)
                          (check (hash-ref m4 "epoch_fenced") => 1))))
                    (host-http-server-stop! srv))))))
          (begin
            (l0gw.l0-morphism-gateway-attach-federation-peer! gw #f #f)
            (efed.epistemic-federation-peer-close! peer)))))))
