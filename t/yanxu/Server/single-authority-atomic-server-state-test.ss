;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-end single-authority atomic server state regression test:
;;;   1. `IdwrOpenAiSseGateway.` exposes ONLY wait-free `*-atomic` slots
;;;      (ZERO duplicated shadow `*-box` slots).
;;;   2. `make-cluster-traffic-governance-state` exposes ONLY `gov-ctrl` +
;;;      `tenant-buckets` (ZERO 12 duplicated shadow boxes, ZERO bidirectional
;;;      shadow-sync hacks); `traffic-governance-canary-acc` tracks exact
;;;      epoch-fenced Bresenham state.
;;;   3. `new-mesh-gateway-ctrl` publishes immutable `mesh-gateway-stats-snap`
;;;      as sole authority (ZERO mutable `legacy-stats-vec`).
;;;   4. `make-cluster-router-epp` exposes `rr-cursor-atomic` with ZERO dead
;;;      `rr-cursor-box`.
;;;   5. `Sub8ZeroSramSchedule.` uses domain-semantic `'sub8-zero-sram` ID.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .slot?)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-state
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/stratum-tile)

(export single-authority-atomic-server-state-test)

(def single-authority-atomic-server-state-test
  (test-suite "Single-Authority Atomic Server State Closure"

    (test-case "IdwrOpenAiSseGateway has zero duplicated shadow *-box slots"
      (let* ((plane (.o max-active-big-box: (make-atomic-box 0)
                        tool-park-reclaim-box: (make-atomic-box 0)
                        total-nan-box: (make-atomic-box 0)))
             (gw    (make-openai-sse-gateway 19791 #f plane #f #f)))
        (for-each
          (lambda (s) (check (.slot? gw s) => #f))
          '(in-flight-box max-in-flight-box serialized-count-box hibernated-box
            srv-box run-box barrier-armed-box disconnect-aborts-box
            tokens-saved-box last-disconn-sent-box))
        (for-each
          (lambda (s) (check (.slot? gw s) => #t))
          '(in-flight-atomic max-in-flight-atomic serialized-count-atomic hibernated-atomic
            srv-atomic run-atomic barrier-armed-atomic disconnect-aborts-atomic
            tokens-saved-atomic last-disconn-sent-atomic))
        (check (delimited-gateway-with-serialized-admission! gw (lambda () 'ok)) => 'ok)
        (check (delimited-gateway-counter-ref (.@ gw in-flight-atomic)) => 0)
        (check (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)) => 1)
        (check (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)) => 1)))

    (test-case "ClusterTrafficGovernance uses sole atomic ctrl with zero shadow boxes"
      (let* ((tg (make-cluster-traffic-governance-state max-buckets: 8))
             (r  (.o traffic-gov-state: tg)))
        (for-each
          (lambda (s) (check (.slot? tg s) => #f))
          '(proto-box canary-target-box canary-weight-box canary-acc-box
            inflight-box canary-routes-box stable-routes-box affinity-pinned-box
            canary-fallbacks-box ratelimit-429-box priority-shed-503-box
            critical-admitted-box))
        (check (.slot? tg 'gov-ctrl) => #t)
        (let* ((snap (traffic-governance-install-canary! r "node-canary" 25))
               (ep   (vector-ref snap 0)))
          (check (vector-ref snap 1) => "node-canary")
          (check (vector-ref snap 2) => 25)
          (check (traffic-governance-canary-acc r) => 0)
          (check (traffic-governance-step-canary-bresenham! r (fx- ep 1)) => 'stale-epoch)
          (check (traffic-governance-canary-acc r) => 0)
          (check (traffic-governance-step-canary-bresenham! r ep) => 'stable)
          (check (traffic-governance-canary-acc r) => 25)
          ;; Empty target enforces zero weight and resets acc
          (let ((snap2 (traffic-governance-install-canary! r "" 80)))
            (check (vector-ref snap2 2) => 0)
            (check (traffic-governance-canary-acc r) => 0)))
        ;; Wait-free saturating inflight
        (check (cluster-traffic-governance-enter-inflight! r) => 0)
        (check (cluster-traffic-governance-leave-inflight! r) => 0)
        (check (cluster-traffic-governance-leave-inflight! r) => 0)))

    (test-case "MeshGateway ctrl publishes sole immutable stats snapshot"
      (let* ((ctrl (new-mesh-gateway-ctrl max-conns: 4 init-phys-mb: 120 init-headroom-mb: 4096))
             (snap (mesh-gateway-record-inference-stats!
                     ctrl "model-a" 16 #t #f 200 150 3800 180 0 0 #t 250)))
        (check (mesh-gateway-stats-snap-total-requests snap) => 1)
        (check (mesh-gateway-stats-snap-total-tokens snap) => 16)
        (check (mesh-gateway-stats-snap-peak-phys-mb snap) => 200)
        (check (eq? (mesh-gateway-stats-snapshot ctrl) snap) => #t)))

    (test-case "ClusterRouterEpp has sole atomic policy/health/cursor slots and zero shadow boxes"
      (let ((r (make-cluster-router-epp port: 19792)))
        (for-each
          (lambda (s) (check (.slot? r s) => #f))
          '(rr-cursor-box last-healthy-box last-sleeping-box
            policy-box policy-version-box policy-snapshot-box
            policy-version-atomic state-migrations-box))
        (for-each
          (lambda (s) (check (.slot? r s) => #t))
          '(rr-cursor-atomic last-healthy-atomic last-sleeping-atomic
            policy-snapshot-atomic state-migrations-atomic))
        (let-values (((_p0 v0) (cluster-router-policy-snapshot r)))
          (check v0 => 1))
        (let ((res (cluster-router-reload-policy!
                     r datum: (list->hash-table '(("policy-id" . "atomic-reloaded-policy"))))))
          (check (cdr (assq 'ok res)) => #t)
          (check (cdr (assq 'policy-version res)) => 2))
        (let-values (((p1 v1) (cluster-router-policy-snapshot r)))
          (check v1 => 2)
          (check (.@ p1 policy-id) => "atomic-reloaded-policy"))))

    (test-case "PackstoreDaemonLifecycle and StandardServingState share sole atomic cells"
      (let* ((lc (make-gateway-lifecycle-state #f -1))
             (gw (.o lifecycle: lc
                     gpu-mutex: (make-completion-fifo-gate 'test-gpu))))
        (for-each
          (lambda (s) (check (.slot? lc s) => #f))
          '(sleeping-box sleep-level-box sleep-503-box tenant-inflight-503-box
            responses-seq-box responses-hits-box responses-misses-box
            responses-cross-model-box state-handoff-proto-box
            state-exports-box state-imports-box state-tamper-409-box))
        (for-each
          (lambda (s) (check (.slot? lc s) => #t))
          '(sleep-word-atomic sleep-503-atomic tenant-inflight-503-atomic
            responses-seq-atomic responses-hits-atomic responses-misses-atomic
            responses-cross-model-atomic state-handoff-proto-atomic
            state-exports-atomic state-imports-atomic state-tamper-409-atomic))
        ;; Awake fast path: zero 503 reject
        (check (standard-sleep-check-503! gw) => #f)
        ;; Sleep L2 -> lifecycle telemetry and standard-serving telemetry agree identically
        (standard-sleep-enter! gw 2 (lambda () '((ok . #t))))
        (check (pair? (standard-sleep-check-503! gw)) => #t)
        (check (standard-responses-next-seq! gw) => 1)
        (standard-responses-store-put! gw "resp-1" '((id . "resp-1")) #t "HIT" #t)
        (standard-responses-store-put! gw "resp-2" '((id . "resp-2")) #t "MISS" #f)
        (let ((st (standard-protocol-telemetry-snapshot gw))
              (lt (gateway-lifecycle-telemetry-alist lc)))
          (check (cdr (assq 'sleeping st)) => #t)
          (check (cdr (assq 'sleep-level st)) => 2)
          (check (cdr (assq 'server-sleeping lt)) => 1)
          (check (cdr (assq 'sleep-level lt)) => 2)
          (check (cdr (assq 'sleep-rejects st)) => 1)
          (check (cdr (assq 'sleep-503-rejects lt)) => 1)
          (check (cdr (assq 'responses-seq st)) => 1)
          (check (cdr (assq 'responses-hits st)) => 1)
          (check (cdr (assq 'responses-cache-hits lt)) => 1)
          (check (cdr (assq 'responses-misses st)) => 1)
          (check (cdr (assq 'responses-cache-misses lt)) => 1)
          (check (cdr (assq 'responses-cross-model st)) => 1)
          (check (cdr (assq 'responses-cross-model lt)) => 1))
        ;; Wake up -> both views immediately observe awake
        (standard-sleep-wake! gw (lambda () '((ok . #t))))
        (let ((st (standard-protocol-telemetry-snapshot gw))
              (lt (gateway-lifecycle-telemetry-alist lc)))
          (check (cdr (assq 'sleeping st)) => #f)
          (check (cdr (assq 'server-sleeping lt)) => 0)
          (check (cdr (assq 'sleep-level lt)) => 0))))

    (test-case "PackstoreDaemonLifecycle and StateHandoffState share sole atomic cells"
      (let* ((lc (make-gateway-lifecycle-state #f -1))
             (gw (.o port: 19793
                     lifecycle: lc
                     emmu-cache: #f)))
        (let ((p0 (gateway-state-handoff-proto gw)))
          (check (eq? (atomic-box-ref (.@ lc state-handoff-proto-atomic) 'acquire) p0) => #t))
        (check (state-handoff-record-export! gw) => 1)
        (check (state-handoff-record-tamper-reject! gw) => 1)
        (check (state-handoff-store-import! gw "resp-h1" 1001 '((tenant-domain . 1001))) => 'imported)
        (let ((ht (state-handoff-telemetry-snapshot gw))
              (lt (gateway-lifecycle-telemetry-alist lc)))
          (check (cdr (assq 'exports ht)) => 1)
          (check (cdr (assq 'state-handoff-exports lt)) => 1)
          (check (cdr (assq 'imports ht)) => 1)
          (check (cdr (assq 'state-handoff-imports lt)) => 1)
          (check (cdr (assq 'tamper-rejects ht)) => 1)
          (check (cdr (assq 'state-tamper-409 lt)) => 1))
        ;; Cross-plane sleep visibility via sole `sleep-word-atomic`
        (atomic-fxbox-set! (.@ lc sleep-word-atomic) 1 'release)
        (let-values (((slp? rec) (state-handoff-store-export-lookup gw "resp-h1")))
          (check slp? => #t)
          (check (pair? rec) => #t))))

    (test-case "StratumTile uses domain-semantic Sub8ZeroSramSchedule"
      (check (.@ Sub8ZeroSramSchedule. schedule-id) => 'sub8-zero-sram)
      (check (.@ FastDecodeSchedule. schedule-id) => 'sub8-zero-sram))))
