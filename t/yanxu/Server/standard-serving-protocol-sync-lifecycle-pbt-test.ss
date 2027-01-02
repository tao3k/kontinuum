;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Server.IdwrMesh
;;; Feature:   StandardServingProtocolSyncLifecyclePbt
;;;
;;; Declarative `Std.Testing` PBT, complexity, microbenchmark, and zero-GPU unit
;;; verification suite for the modular Standard Serving Protocol
;;; (`standard-serving-{codec,state,routes,protocol}.ss`).

(export standard-serving-protocol-spec-test
        standard-serving-protocol-sync-lifecycle-pbt-test)

(import :std/sync/atomic :std/test
        (only-in :clan/poo/object .o .@ .call .ref)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-protocol)

(def (%make-test-gw (policy-active? #f))
  (let* ((lc (make-gateway-lifecycle-state #f #f))
         (ec (.o pack-box: (make-atomic-box #f)))
         (pb (.o sessions: (make-table))))
    (atomic-box-set! (.@ lc node-id-box) "test-node")
    (when policy-active?
      (atomic-box-set! (.@ lc auth-policy-box)
                `((tokens . ,(list->hash-table
                               `(("tok-alpha-secret"
                                  . ((allowed-domains . (1001))
                                     (max-clusters-per-tenant . 8)
                                     (max-requests-per-min . 600)
                                     (burst . 40)
                                     (max-inflight . 2)))))))))
    (.o lifecycle:  lc
        gpu-mutex:  (make-completion-fifo-gate 'test-gpu)
        port:       19599
        emmu-cache: ec
        paged-bank: pb)))

(def (%valid-req-obj max-tok)
  (list->hash-table
    `(("model" . "qwen4-35b-a3b")
      ("input" . "Verify native std/sync convergence.")
      ("max_output_tokens" . ,max-tok))))

(def (%mock-infer _model _prompt _max-tok _sid _dom _quota _cb)
  '((ok . #t) (text . "verified-response") (n-tokens . 4) (paged-recall . 0)))

(def (%mock-telemetry gw)
  (let ((snap (standard-protocol-telemetry-snapshot gw)))
    `((server-sleeping       . ,(if (standard-alist-ref snap 'sleeping #f) 1 0))
      (sleep-level           . ,(standard-alist-ref snap 'sleep-level 0))
      (inflight-requests     . 0)
      (responses-stored      . ,(standard-alist-ref snap 'responses-stored 0))
      (responses-cache-hits  . ,(standard-alist-ref snap 'responses-hits 0))
      (responses-cache-misses . ,(standard-alist-ref snap 'responses-misses 0))
      (responses-cross-model . ,(standard-alist-ref snap 'responses-cross-model 0))
      (auth-policy-version   . 1)
      (pack-restore-syscalls . 0)
      (peak-phys-mb          . 0)
      (last-resident-mb      . 0)
      (peak-mtl-mb           . 0)
      (darwin-headroom-mb    . 0))))

(define-algorithm-spec StandardServingProtocolSyncLifecycleSpec.
  [AlgorithmVerificationSpec.]
  (engine: StandardServingProtocolEngine.)
  (feature: 'standard-serving-protocol-sync-lifecycle)
  (properties
    (property "packed sleep state snapshot is always tear-free across levels"
      (spec)
      (trials: 60)
      (seed: 5601)
      ((lvl (gen-fixnum-range 1 2))
       (do-wake (gen-fixnum-range 0 1)))
      (let ((gw (%make-test-gw #f)))
        (standard-sleep-enter! gw lvl (lambda () '((pack-generation . 1))))
        (let* ((s1 (standard-sleep-state-snapshot gw))
               (ok1 (and (standard-alist-ref s1 'sleeping #f)
                         (= (standard-alist-ref s1 'level 0) lvl)
                         (= (standard-alist-ref s1 'epoch 0) 1))))
          (if (= do-wake 1)
            (begin
              (standard-sleep-wake! gw (lambda () '((ok . #t) (rehydrated-sessions . 0))))
              (let ((s2 (standard-sleep-state-snapshot gw)))
                (and ok1
                     (not (standard-alist-ref s2 'sleeping #t))
                     (= (standard-alist-ref s2 'level -1) 0)
                     (= (standard-alist-ref s2 'epoch 0) 2))))
            ok1))))

    (property "exact-once permit CAS prevents double-release underflow"
      (spec)
      (trials: 60)
      (seed: 5602)
      ((cap (gen-fixnum-range 1 6))
       (extra-leaves (gen-fixnum-range 1 5)))
      (let* ((gw   (%make-test-gw #f))
             (auth `((bearer-token . "tok-pbt") (max-inflight . ,cap) (tenant-domain . 1001)))
             (p1   (standard-concurrency-try-enter! gw "POST /v1/responses HTTP/1.1" auth)))
        (let lp ((i 1) (held (list p1)))
          (if (< i cap)
            (lp (+ i 1) (cons (standard-concurrency-try-enter! gw "POST /v1/responses HTTP/1.1" auth) held))
            (let* ((over (standard-concurrency-try-enter! gw "POST /v1/responses HTTP/1.1" auth))
                   (r1   (standard-concurrency-leave! gw p1)))
              ;; Repeated duplicate leaves on p1 must all be no-ops.
              (let dup ((k 0) (dups-ok #t))
                (if (< k extra-leaves)
                  (dup (+ k 1) (and dups-ok (not (standard-concurrency-leave! gw p1))))
                  (let* ((cur (or (hash-get (atomic-box-ref (.@ (.@ gw lifecycle) tenant-inflight-box)) "tok-pbt") 0))
                         (ok? (and (not (standard-alist-ref over 'ok #t))
                                   r1 dups-ok
                                   (= cur (- cap 1)))))
                    (for-each (lambda (p) (standard-concurrency-leave! gw p)) held)
                    (and ok?
                         (= (or (hash-get (atomic-box-ref (.@ (.@ gw lifecycle) tenant-inflight-box)) "tok-pbt") 0) 0))))))))))

    (property "bounded FIFO response store never exceeds configured capacity"
      (spec)
      (trials: 40)
      (seed: 5603)
      ((cap (gen-fixnum-range 2 12))
       (inserts (gen-fixnum-range 1 30)))
      (let ((gw (%make-test-gw #f)))
        (standard-protocol-configure-max-responses! gw cap)
        (let lp ((i 0) (ok #t))
          (if (< i inserts)
            (let ((rid (string-append "resp_pbt_" (number->string i))))
              (standard-responses-store-put! gw rid `((id . ,rid) (tenant-domain . 1001)) #t "MISS" #f)
              (let ((sz (hash-length (atomic-box-ref (.@ (.@ gw lifecycle) responses-store-box)))))
                (lp (+ i 1) (and ok (<= sz cap)))))
            (let* ((snap (standard-protocol-telemetry-snapshot gw))
                   (expected-ev (max 0 (- inserts cap))))
              (and ok
                   (= (standard-alist-ref snap 'responses-stored -1) (min inserts cap))
                   (= (standard-alist-ref snap 'responses-evicted -1) expected-ev)))))))

    (property "fail-closed request firewall admits valid tokens and rejects out-of-range tokens"
      (spec)
      (trials: 80)
      (seed: 5604)
      ((tok (gen-fixnum-range -50 40000)))
      (let ((obj (%valid-req-obj tok)))
        (let-values (((ok? _reason) (standard-protocol-validate-response-request obj "hello" "" "")))
          (eq? ok? (and (>= tok 1) (<= tok +standard-max-output-tokens+)))))))

  (complexity
    (law "wait-free telemetry snapshot and request validation is O(1)"
      (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let ((gw (%make-test-gw #f))
              (obj (%valid-req-obj 64)))
          (standard-protocol-configure-max-responses! gw 1024)
          (let lp ((i 0))
            (when (< i n)
              (let ((rid (string-append "resp_c_" (number->string i))))
                (standard-responses-store-put! gw rid `((id . ,rid) (tenant-domain . 1001)) #t "MISS" #f))
              (lp (+ i 1))))
          (cons gw obj)))
      (op: (pair _sz)
        (let ((gw  (car pair))
              (obj (cdr pair)))
          (let-values (((ok? _r) (standard-protocol-validate-response-request obj "prompt" "resp_c_0" "ck-1")))
            (and ok? (standard-protocol-telemetry-snapshot gw)))))))

  (benchmarks
    (benchmark "hot-path validation and wait-free telemetry step"
      (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (cons (%make-test-gw #f) (%valid-req-obj 64)))
      (op: (pair)
        (let ((gw  (car pair))
              (obj (cdr pair)))
          (let-values (((ok? _r) (standard-protocol-validate-response-request obj "prompt" "" "")))
            (and ok? (standard-sleep-check-503! gw) (standard-protocol-telemetry-snapshot gw))))))))

(define-algorithm-test-suite standard-serving-protocol-spec-test
  "StandardServingProtocolSyncLifecycleSpec"
  StandardServingProtocolSyncLifecycleSpec.)

(def standard-serving-protocol-sync-lifecycle-pbt-test
  (test-suite "StandardServingProtocol native sync, tear-free sleep, exact-once permits, bounded store & firewall"
    (test-case "defense-in-depth admin 403 guard when policy active"
      (let* ((gw       (%make-test-gw #t))
             (non-adm  '((bearer-token . "tok-alpha-secret") (tenant-domain . 1001) (is-admin . #f)))
             (adm      '((bearer-token . "tok-admin") (tenant-domain . 1001) (is-admin . #t)))
             (r-slp    (standard-protocol-try-http-route! gw "POST /sleep HTTP/1.1" "{\"level\":2}" non-adm %mock-infer (lambda () (%mock-telemetry gw))))
             (r-wak    (standard-protocol-try-http-route! gw "POST /wake_up HTTP/1.1" "{}" non-adm %mock-infer (lambda () (%mock-telemetry gw))))
             (r-fls    (standard-protocol-try-http-route! gw "POST /flush_cache HTTP/1.1" "{}" non-adm %mock-infer (lambda () (%mock-telemetry gw))))
             (r-ten    (standard-protocol-try-http-route! gw "GET /admin/tenants HTTP/1.1" "" non-adm %mock-infer (lambda () (%mock-telemetry gw))))
             (r-adm-tn (standard-protocol-try-http-route! gw "GET /admin/tenants HTTP/1.1" "" adm %mock-infer (lambda () (%mock-telemetry gw))))
             (snap     (standard-protocol-telemetry-snapshot gw)))
        (check (car r-slp) => "403 Forbidden")
        (check (car r-wak) => "403 Forbidden")
        (check (car r-fls) => "403 Forbidden")
        (check (car r-ten) => "403 Forbidden")
        (check (car r-adm-tn) => "200 OK")
        (check (standard-alist-ref snap 'admin-rejects 0) => 4)))

    (test-case "fail-closed response-ID & payload firewall blocks CR/LF injection and invalid bounds"
      (let* ((gw   (%make-test-gw #f))
             (auth '((bearer-token . "tok-a") (tenant-domain . 1001) (is-admin . #f)))
             (bad-id-get (standard-protocol-try-http-route!
                           gw "GET /v1/responses/bad\r\nX-Evil:1 HTTP/1.1" "" auth
                           %mock-infer (lambda () (%mock-telemetry gw))))
             (bad-tok-post (standard-protocol-try-http-route!
                             gw "POST /v1/responses HTTP/1.1"
                             "{\"model\":\"qwen4-35b-a3b\",\"input\":\"hi\",\"max_output_tokens\":0}"
                             auth %mock-infer (lambda () (%mock-telemetry gw))))
             (bad-prev-post (standard-protocol-try-http-route!
                              gw "POST /v1/responses HTTP/1.1"
                              "{\"model\":\"qwen4-35b-a3b\",\"input\":\"hi\",\"previous_response_id\":\"../etc/passwd\"}"
                              auth %mock-infer (lambda () (%mock-telemetry gw))))
             (snap (standard-protocol-telemetry-snapshot gw)))
        (check (car bad-id-get) => "400 Bad Request")
        (check (car bad-tok-post) => "400 Bad Request")
        (check (car bad-prev-post) => "400 Bad Request")
        (check (standard-alist-ref snap 'firewall-rejects 0) => 3)
        (check (standard-protocol-valid-response-id? "resp_node_1") => #t)
        (check (standard-protocol-valid-response-id? "resp/slash") => #f)
        (check (standard-protocol-valid-response-id? "resp\r\nInject") => #f)
        (check (standard-protocol-valid-cache-key? "safe-key-1") => #t)
        (check (standard-protocol-valid-cache-key? "bad\nkey") => #f)))

    (test-case "OpenAI /v1/responses CRUD, cross-tenant 404, unwind-safe permit & RFC 8594 headers"
      (let* ((gw    (%make-test-gw #f))
             (authA '((bearer-token . "tok-a") (tenant-domain . 1001) (max-inflight . 1) (is-admin . #f)))
             (authB '((bearer-token . "tok-b") (tenant-domain . 2002) (max-inflight . 1) (is-admin . #f)))
             (r1    (standard-protocol-try-http-route!
                      gw "POST /v1/responses HTTP/1.1"
                      "{\"model\":\"qwen4-35b-a3b\",\"input\":\"hello world\",\"max_output_tokens\":8}"
                      authA %mock-infer (lambda () (%mock-telemetry gw))))
             (id1   (hash-get (cadr r1) "id"))
             (gA    (standard-protocol-try-http-route!
                      gw (string-append "GET /v1/responses/" id1 " HTTP/1.1") "" authA
                      %mock-infer (lambda () (%mock-telemetry gw))))
             (gB    (standard-protocol-try-http-route!
                      gw (string-append "GET /v1/responses/" id1 " HTTP/1.1") "" authB
                      %mock-infer (lambda () (%mock-telemetry gw))))
             (dA    (standard-protocol-try-http-route!
                      gw (string-append "DELETE /v1/responses/" id1 " HTTP/1.1") "" authA
                      %mock-infer (lambda () (%mock-telemetry gw))))
             (gA2   (standard-protocol-try-http-route!
                      gw (string-append "GET /v1/responses/" id1 " HTTP/1.1") "" authA
                      %mock-infer (lambda () (%mock-telemetry gw))))
             (depr  (standard-deprecation-headers "GET /v1/8d/telemetry HTTP/1.1")))
        (check (car r1) => "200 OK")
        (check (car gA) => "200 OK")
        (check (car gB) => "404 Not Found")
        (check (car dA) => "200 OK")
        (check (car gA2) => "404 Not Found")
        (check (standard-alist-ref depr "Deprecation" "") => "true")
        (check (with-exception-catcher
                 (lambda (_e) 'caught)
                 (lambda ()
                   (with-standard-concurrency-permit gw "POST /v1/responses HTTP/1.1" authA
                     (lambda (_res) (error "boom")))))
               => 'caught)
        ;; Permit must be cleanly released after exception unwind.
        (check (or (hash-get (atomic-box-ref (.@ (.@ gw lifecycle) tenant-inflight-box)) "tok-a") 0) => 0)))

    (test-case "tracked CLOS-MOP engine, telemetry collector, eager POO & StandardServingPipeline."
      (let* ((gw    (%make-test-gw #f))
             (ok-ctx `((gw . ,gw) (obj . ,(%valid-req-obj 32)) (prompt . "hi") (prev-id . "") (cache-key . "")))
             (bad-ctx `((gw . ,gw) (obj . ,(%valid-req-obj 0)) (prompt . "hi") (prev-id . "") (cache-key . "")))
             (caps   (engine-capabilities StandardServingProtocolEngine.))
             (spec1  (engine-specialize StandardServingProtocolEngine. EpistemicServingRegime.))
             (out-ok (.call StandardServingPipeline. run ok-ctx))
             (out-ng (.call StandardServingPipeline. run bad-ctx)))
        (check (.ref MeshStandardServingProtocol. 'native-sync-convergence?) => #t)
        (check (engine-contract-admissible? StandardServingProtocolEngine. ok-ctx) => #t)
        (check (engine-contract-admissible? StandardServingProtocolEngine. bad-ctx) => #f)
        (check (and (memq 'tear-free-packed-atomic-sleep-state caps) #t) => #t)
        (check (standard-alist-ref spec1 'raw-mutex-sites -1) => 0)
        (check (pipeline-outcome-status out-ok) => 'completed)
        (check (standard-alist-ref (pipeline-outcome-value out-ok) 'admitted #f) => #t)
        (check (pipeline-outcome-status out-ng) => 'rejected)
        ;; Putting gateway to sleep causes admission stage to reject fail-closed.
        (standard-sleep-enter! gw 1 (lambda () '((pack-generation . 1))))
        (check (pipeline-outcome-status (.call StandardServingPipeline. run ok-ctx)) => 'rejected)
        (check (standard-alist-ref ((.ref StandardServingTelemetryCollector. 'collect) `((gw . ,gw))) 'sleeping #f) => #t)))))
