;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server
;;; Feature:   MeshGatewaySyncLifecyclePbtTest
;;;
;;; Zero-GPU sub-second declarative `Std.Testing` verification suite for the
;;; modular Profile-driven mesh serving gateway (`mesh-gateway-{codec,state,exec,routes}.ss`
;;; + facade): randomized PBT properties, O(1) complexity law, microbenchmark,
;;; and deterministic unit tests covering Profile-driven `/v1/models` & `/health`,
;;; exception-safe `:std/sync/mutex-guard` locking, four-state CAS HTTP lifecycle,
;;; bounded connection admission, tear-free telemetry snapshots, reverse-order
;;; partial-init unwind, fail-closed input/verdict firewalls, CLOS-MOP engines,
;;; and `Std.Pipelines` composition.

(import :std/sync/atomic :std/test
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/inference/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway)

(export MeshGatewaySyncLifecycleSpec.
        mesh-gateway-sync-lifecycle-pbt-test
        mesh-gateway-extra-unit-test)

(def (%make-mock-gw (max-conns 8) (models '()))
  (let* ((gw-ctrl (new-mesh-gateway-ctrl
                    max-conns: max-conns
                    active-models: models
                    init-phys-mb: 210
                    init-mtl-mb: 160
                    init-headroom-mb: 8192
                    init-resident-mb: 190))
         (gw      (.o ctrl: gw-ctrl
                      gpu-mutex: (make-completion-fifo-gate 'mock-gateway-gpu)
                      server-box: (make-atomic-box #f)
                      thread-box: (make-atomic-box #f)
                      running-box: (make-atomic-box #f))))
    (for-each (lambda (_v) (void))
      (list (.@ gw ctrl) (.@ gw gpu-mutex) (.@ gw server-box)
            (.@ gw thread-box) (.@ gw running-box)))
    gw))

(def (%sum-alist-counts alist)
  (let lp ((xs alist) (acc 0))
    (if (null? xs) acc (lp (cdr xs) (+ acc (cdar xs))))))

(def +sample-profile-keys+
  '#(qwen4-35b-a3b-moe
     gemma4-26b-a4b-moe
     deepseek-v3-671b-mla-moe
     llama4-scout-17b-16e
     gemma4-31b-dense))

(define-algorithm-spec MeshGatewaySyncLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: MeshGatewayEngine.)
  (feature: 'mesh-gateway-sync-lifecycle-safety)
  (properties
    (property "profile-driven-models-json-and-health-zero-hardcoding" (spec)
      (trials: 24) (seed: 601)
      ((mask     (gen-fixnum-range 1 31))
       (sz-milli (gen-fixnum-range 100 6000)))
      (let* ((specs
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 5)
                   (reverse acc)
                   (if (not (fx= (fxand mask (fxarithmetic-shift 1 i)) 0))
                     (let* ((pk (vector-ref +sample-profile-keys+ i))
                            (sp (mesh-gateway-resolve-model-spec
                                  pk
                                  gguf-path: (string-append "/models/" (symbol->string pk) ".gguf")
                                  kidx-path: (string-append "/models/" (symbol->string pk) ".kidx")
                                  size-gb:   (/ (+ sz-milli (* i 100)) 100.0))))
                       (lp (fx+ i 1) (cons sp acc)))
                     (lp (fx+ i 1) acc)))))
             (ctrl (new-mesh-gateway-ctrl active-models: specs))
             (mj   (mesh-gateway-models-json (mesh-gateway-active-models ctrl)))
             (hj   (mesh-gateway-health-json (mesh-gateway-active-models ctrl)))
             (data (hash-ref mj "data"))
             (first-sp (car specs))
             (found-by-fam (mesh-gateway-find-model-spec ctrl (mesh-gateway-model-spec-family first-sp)))
             (unknown-sp   (mesh-gateway-resolve-model-spec 'nonexistent-profile-key)))
        (and (not unknown-sp)
             (= (length data) (length specs))
             (= (hash-ref hj "co_resident_models") (length specs))
             (= (length (hash-ref hj "models")) (length specs))
             (string=? (hash-ref (car data) "id") (mesh-gateway-model-spec-id first-sp))
             (= (hash-ref (car data) "layers") (mesh-gateway-model-spec-layers first-sp))
             (= (hash-ref (car data) "vocab") (mesh-gateway-model-spec-vocab-size first-sp))
             (mesh-gateway-model-spec? found-by-fam)
             (string=? (mesh-gateway-model-spec-id found-by-fam)
                       (mesh-gateway-model-spec-id first-sp)))))

    (property "four-state-cas-lifecycle-exact-once-close-and-no-resurrection" (spec)
      (trials: 32) (seed: 602)
      ((seed (gen-fixnum-range 1 100000)))
      (let ((ctrl (new-mesh-gateway-ctrl max-conns: 4))
            (ok? #t))
        (let lp ((k 0) (st seed))
          (when (and ok? (fx< k 24))
            (let ((op (modulo st 6)))
              (case op
                ((0) (mesh-gateway-try-begin-start! ctrl))
                ((1) (mesh-gateway-finish-start! ctrl))
                ((2) (mesh-gateway-abort-start! ctrl))
                ((3) (mesh-gateway-try-begin-stop! ctrl))
                ((4) (mesh-gateway-finish-stop! ctrl))
                ((5) (when (fx> k 12) (mesh-gateway-try-begin-close! ctrl))))
              (let ((ph (mesh-gateway-phase ctrl))
                    (cc (mesh-gateway-close-count ctrl)))
                (unless (and (<= cc 1)
                             (eq? (= cc 1) (= ph +mesh-gateway-phase-closed+)))
                  (set! ok? #f))
                (when (= ph +mesh-gateway-phase-closed+)
                  (when (mesh-gateway-try-begin-start! ctrl)
                    (set! ok? #f))))
              (lp (fx+ k 1) (modulo (+ (* st 1103515245) 12345) 2147483647)))))
        ok?))

    (property "bounded-connection-admission-and-saturating-leave" (spec)
      (trials: 32) (seed: 603)
      ((cap  (gen-fixnum-range 1 16))
       (seed (gen-fixnum-range 1 100000)))
      (let ((ctrl (new-mesh-gateway-ctrl max-conns: cap))
            (ok? #t))
        (when (mesh-gateway-try-enter-conn! ctrl) (set! ok? #f))
        (mesh-gateway-try-begin-start! ctrl)
        (mesh-gateway-finish-start! ctrl)
        (let lp ((k 0) (st seed))
          (when (and ok? (fx< k 40))
            (if (= (modulo st 3) 0)
              (mesh-gateway-leave-conn! ctrl)
              (mesh-gateway-try-enter-conn! ctrl))
            (let ((cur (mesh-gateway-active-conns ctrl)))
              (unless (and (>= cur 0) (<= cur cap))
                (set! ok? #f)))
            (lp (fx+ k 1) (modulo (+ (* st 48271) 7) 2147483647))))
        (let dlp ((k 0))
          (when (fx< k (+ cap 4))
            (mesh-gateway-leave-conn! ctrl)
            (dlp (fx+ k 1))))
        (and ok? (= (mesh-gateway-active-conns ctrl) 0))))

    (property "tear-free-telemetry-dynamic-model-sum-and-monotonic-peaks" (spec)
      (trials: 24) (seed: 604)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((models (list (mesh-gateway-resolve-model-spec 'deepseek-v3-671b-mla-moe size-gb: 38.5)
                           (mesh-gateway-resolve-model-spec 'llama4-scout-17b-16e size-gb: 11.2)
                           (mesh-gateway-resolve-model-spec 'gemma4-31b-dense size-gb: 19.4)))
             (ctrl (new-mesh-gateway-ctrl
                     active-models: models
                     init-phys-mb: 200
                     init-mtl-mb: 150
                     init-headroom-mb: 8192))
             (prev-peak 200)
             (prev-hr 8192)
             (ok? #t))
        (let lp ((k 0) (st seed))
          (when (and ok? (fx< k 20))
            (let* ((mid (mesh-gateway-model-spec-id (list-ref models (modulo st 3))))
                   (phys (+ 180 (modulo st 240)))
                   (hr   (+ 4200 (modulo (* st 17) 4000)))
                   (snap (mesh-gateway-record-inference-stats!
                           ctrl mid 4 (= (modulo st 2) 0) (= (modulo st 5) 0)
                           phys 180 hr 210 0 0 #t 420)))
              (unless (and (= (mesh-gateway-stats-snap-total-requests snap)
                              (%sum-alist-counts (mesh-gateway-stats-snap-served-by-model snap)))
                           (= (mesh-gateway-stats-snap-model-reloads snap) 0)
                           (>= (mesh-gateway-stats-snap-peak-phys-mb snap) prev-peak)
                           (<= (mesh-gateway-stats-snap-min-headroom-mb snap) prev-hr))
                (set! ok? #f))
              (set! prev-peak (mesh-gateway-stats-snap-peak-phys-mb snap))
              (set! prev-hr (mesh-gateway-stats-snap-min-headroom-mb snap)))
            (lp (fx+ k 1) (modulo (+ (* st 65539) 13) 2147483647))))
        ok?)))

  (complexity
    (law "mesh-gateway-telemetry-and-validation-const-time" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let* ((sp (mesh-gateway-resolve-model-spec 'gemma4-26b-a4b-moe size-gb: 13.4))
               (ctrl (new-mesh-gateway-ctrl max-conns: 128 active-models: (list sp)))
               (obj (list->hash-table '(("max_tokens" . 6) ("k_max" . 2)))))
          (let lp ((i 0))
            (when (fx< i n)
              (mesh-gateway-record-inference-stats! ctrl (mesh-gateway-model-spec-id sp) 4 #t #f 240 180 7000 220 0 0 #t 300)
              (lp (fx+ i 1))))
          (cons ctrl obj)))
      (op: (ctx _sz)
        (let ((ctrl (car ctx))
              (obj  (cdr ctx)))
          (mesh-gateway-sync-telemetry-alist ctrl)
          (mesh-gateway-validate-chat-request obj default-model: (mesh-gateway-default-model-id ctrl))))))

  (benchmarks
    (benchmark "mesh-gateway-conn-admission-and-telemetry-hotpath" (spec)
      (iters: 600)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (let* ((sp (mesh-gateway-resolve-model-spec 'qwen4-35b-a3b-moe size-gb: 29.23))
               (ctrl (new-mesh-gateway-ctrl max-conns: 64 active-models: (list sp))))
          (mesh-gateway-try-begin-start! ctrl)
          (mesh-gateway-finish-start! ctrl)
          ctrl))
      (op: (ctrl)
        (when (mesh-gateway-try-enter-conn! ctrl)
          (mesh-gateway-leave-conn! ctrl))
        (mesh-gateway-sync-telemetry-alist ctrl)))))

(define-algorithm-test-suite mesh-gateway-sync-lifecycle-pbt-test
  "Modular Profile-Driven Mesh Gateway Native std/sync, Lifecycle & Firewall"
  MeshGatewaySyncLifecycleSpec.)

(def mesh-gateway-extra-unit-test
  (test-suite "mesh-gateway-sync-lifecycle-unit-tests"
    (test-case "Exception-safe mesh-gateway-with-gpu-lock never abandons gpu-mutex on fault"
      (let ((gw (%make-mock-gw 8 '())))
        (check (with-exception-catcher
                 (lambda (e) 'caught)
                 (lambda ()
                   (mesh-gateway-with-gpu-lock gw (lambda () (error "simulated EMMU fault")))))
               => 'caught)
        (check (mesh-gateway-gpu-lock-faults (.@ gw ctrl)) => 1)
        (check (mesh-gateway-gpu-lock-inflight (.@ gw ctrl)) => 0)
        (check (mesh-gateway-with-gpu-lock gw (lambda () 'recovered)) => 'recovered)
        (check (mesh-gateway-gpu-lock-acquires (.@ gw ctrl)) => 2)
        (check (mesh-gateway-gpu-lock-inflight (.@ gw ctrl)) => 0)))

    (test-case "Fail-closed EMMU verdict & session-id firewall rejects typos and CR/LF"
      (let ((gw (%make-mock-gw 8 '())))
        (let ((r-bad-vrd (mesh-gateway-handle-emmu-route!
                           gw "POST /v1/8d/emmu/feedback HTTP/1.1"
                           (list->hash-table '(("session_id" . "sess-ok") ("verdict" . "rejct")))
                           "tenant-a")))
          (check (car r-bad-vrd) => "400 Bad Request")
          (check (hash-ref (cdr r-bad-vrd) "error") => "invalid_feedback_verdict"))
        (let ((r-crlf (mesh-gateway-handle-emmu-route!
                        gw "POST /v1/8d/emmu/park HTTP/1.1"
                        (list->hash-table `(("session_id" . ,(string-append "bad\r\nid"))))
                        "tenant-a")))
          (check (car r-crlf) => "400 Bad Request")
          (check (hash-ref (cdr r-crlf) "error") => "invalid_session_id"))))

    (test-case "Fail-closed chat validation uses Profile default-model and rejects invalid params"
      (let* ((sp (mesh-gateway-resolve-model-spec 'deepseek-v3-671b-mla-moe size-gb: 38.5))
             (r-missing (mesh-gateway-validate-chat-request (make-hash-table)))
             (r-ok      (mesh-gateway-validate-chat-request (make-hash-table)
                          default-model: (mesh-gateway-model-spec-id sp)))
             (r-neg-tok (mesh-gateway-validate-chat-request
                          (list->hash-table '(("max_tokens" . 0)))
                          default-model: (mesh-gateway-model-spec-id sp)))
             (r-big-k   (mesh-gateway-validate-chat-request
                          (list->hash-table '(("k_max" . 99)))
                          default-model: (mesh-gateway-model-spec-id sp)))
             (r-crlf-m  (mesh-gateway-validate-chat-request
                          (list->hash-table `(("model" . ,(string-append "m\nb")))))))
        (check (mesh-gateway-alist-ref r-missing 'ok) => #f)
        (check (mesh-gateway-alist-ref r-missing 'error) => "missing_model_name")
        (check (mesh-gateway-alist-ref r-ok 'ok) => #t)
        (check (mesh-gateway-alist-ref r-ok 'model) => "deepseek-v3-671b-mla-moe")
        (check (mesh-gateway-alist-ref r-neg-tok 'ok) => #f)
        (check (mesh-gateway-alist-ref r-big-k 'ok) => #f)
        (check (mesh-gateway-alist-ref r-crlf-m 'ok) => #f)))

    (test-case "Reverse-order partial-init unwind isolates faults and runs all cleanups"
      (let ((log '()))
        (let ((closed
                (mesh-gateway-unwind-resources!
                  (list
                    (lambda () (set! log (cons 'third log)))
                    (lambda () (set! log (cons 'second-throws log)) (error "boom"))
                    (lambda () (set! log (cons 'first log)))))))
          (check closed => 2)
          (check (reverse log) => '(third second-throws first)))))

    (test-case "Supported profiles endpoint exposes profiles/inference catalog dynamically"
      (let ((pj (mesh-gateway-supported-profiles-json)))
        (check (hash-ref pj "object") => "list")
        (check (length (hash-ref pj "profiles")) => (length (list-model-profiles)))
        (check (and (member "deepseek-v3-671b-mla-moe" (hash-ref pj "profiles")) #t) => #t)
        (check (and (member "llama4-scout-17b-16e" (hash-ref pj "profiles")) #t) => #t)))

    (test-case "CLOS-MOP MeshGatewayEngine, TelemetryCollector, and Composed Pipeline"
      (let* ((sp   (mesh-gateway-resolve-model-spec 'llama4-scout-17b-16e size-gb: 11.2))
             (ctrl (new-mesh-gateway-ctrl max-conns: 16 active-models: (list sp)))
             (ok-ctx `((ctrl . ,ctrl) (model . "llama4-scout-17b-16e")
                       (session-id . "sess-a") (prompt . "hi") (verdict . "absorb")))
             (bad-ctx `((ctrl . ,ctrl) (model . "llama4-scout-17b-16e")
                        (session-id . "sess-a") (prompt . "hi") (verdict . "bogus")))
             (res-ok  (.call MeshGatewayPipeline. run ok-ctx))
             (res-bad (.call MeshGatewayPipeline. run bad-ctx))
             (t-snap  ((.@ MeshGatewayTelemetryCollector. collect) `((ctrl . ,ctrl)))))
        (check (pipeline-outcome-status res-ok) => 'completed)
        (check (not (eq? (pipeline-outcome-status res-bad) 'completed)) => #t)
        (check (mesh-gateway-alist-ref t-snap 'co-resident-models) => 1)
        (check (and (member 'profile-driven-dynamic-model-catalog
                            (engine-capabilities MeshGatewayEngine.)) #t) => #t)
        (mesh-gateway-try-begin-close! ctrl)
        (check (not (eq? (pipeline-outcome-status (.call MeshGatewayPipeline. run ok-ctx)) 'completed)) => #t)))))
