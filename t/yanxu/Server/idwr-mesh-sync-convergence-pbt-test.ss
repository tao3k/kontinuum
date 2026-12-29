;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/http-plane/features/cluster-gateway
;;; Feature:   idwr-mesh-sync-convergence
;;;
;;; Fast zero-GPU `Std.Testing` property, O-const complexity, microbenchmark,
;;; and adversarial unit verification for `Server.idwr-mesh` plane-wide native
;;; `:std/sync/{atomic,mutex-guard}` convergence (`REQ-IMSC-1..6`).

(export IdwrMeshSyncSpec.
        idwr-mesh-sync-convergence-pbt-test
        idwr-mesh-sync-convergence-unit-test)

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/objects formal-requirements)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/traffic
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy)

(def (%make-mock-gw tag)
  (let ((lc (make-gateway-lifecycle-state (string-append "/tmp/kont-imsc-" tag ".pack") -1)))
    (.o lifecycle: lc
        port:      19480)))

(def (%safe-delete! path)
  (with-exception-catcher
    (lambda (_e) #f)
    (lambda ()
      (when (file-exists? path)
        (delete-file path)))))

(def (%read-text path)
  (call-with-input-file path
    (lambda (p) (read-line p #f))))

(def %imsc-bench-gw (%make-mock-gw "bench-hot"))
(def %imsc-bench-reg (gateway-protocol-registry %imsc-bench-gw))
(def %imsc-bench-lc (.@ %imsc-bench-gw lifecycle))

(.def (IdwrMeshSyncEngine. @ [AlgorithmEngineBase.])
  feature-name: 'idwr-mesh-sync-convergence
  execute: (lambda (_input)
             (and (= (protocol-registry-version %imsc-bench-reg) 1)
                  (not (gateway-lifecycle-draining? %imsc-bench-lc)))))

(define-algorithm-spec IdwrMeshSyncSpec. [AlgorithmVerificationSpec.]
  (engine: IdwrMeshSyncEngine.)
  (feature: 'idwr-mesh-sync-convergence)

  (properties
    (property "wait-free-ascent-singletons-deterministic"
      (spec)
      (trials: 16)
      (seed: 711)
      ((n (gen-fixnum-range 1 32)))
      (let* ((has-tok? (even? n))
             (r1 (ascent-verify-traffic-admission "critical" has-tok? 2 16 1000 100 50 #t))
             (r2 (ascent-verify-traffic-admission "critical" has-tok? 2 16 1000 100 50 #t))
             (c1 (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '() 50 #t #f))
             (c2 (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '() 50 #t #f)))
        (and (equal? r1 r2)
             (equal? c1 c2)
             (eq? (cdr (assoc 'admitted r1)) has-tok?))))

    (property "protocol-registry-atomic-version-exact"
      (spec)
      (trials: 12)
      (seed: 713)
      ((k (gen-fixnum-range 1 6)))
      (let ((reg (make-protocol-registry)))
        (let lp ((i 0) (ok? #t))
          (if (or (fx>= i k) (not ok?))
            (and ok?
                 (= (protocol-registry-version reg) (+ 1 k))
                 (= (hash-ref (protocol-registry-discovery-json reg) "registry_version")
                    (+ 1 k)))
            (let* ((pid (string-append "imsc-ext-" (number->string i)))
                   (res (protocol-registry-load-json-datum!
                          reg
                          (list->hash-table
                            `(("protocol-id" . ,pid)
                              ("extends"     . "kontinuum-emmu-responses-v1")
                              ("vendor"      . "kontinuum-test"))))))
              (lp (fx+ i 1)
                  (and (cdr (assoc 'ok res))
                       (= (protocol-registry-version reg) (+ 2 i)))))))))

    (property "atomic-file-writer-wait-free-seq-roundtrip"
      (spec)
      (trials: 12)
      (seed: 719)
      ((n (gen-fixnum-range 1 64)))
      (let* ((path (string-append "/tmp/kont-imsc-pbt-atom-" (number->string n) ".txt"))
             (body (string-append "payload-" (number->string n))))
        (try
          (cluster-write-atomic-file! path body "imsc")
          (string=? (%read-text path) body)
          (finally (%safe-delete! path))))))

  (complexity
    (law "wait-free-idwr-registry-and-drain-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (and (= (protocol-registry-version %imsc-bench-reg) 1)
             (not (gateway-lifecycle-draining? %imsc-bench-lc))
             (eq? (gateway-protocol-registry %imsc-bench-gw) %imsc-bench-reg)))))

  (benchmarks
    (benchmark "wait-free-idwr-sync-acquire-hot-path"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (protocol-registry-version %imsc-bench-reg)
        (gateway-lifecycle-draining? %imsc-bench-lc)
        (gateway-protocol-registry %imsc-bench-gw)))))

(define-algorithm-test-suite idwr-mesh-sync-convergence-pbt-test
  "Server.idwr-mesh plane-wide zero-raw-mutex native-sync convergence"
  IdwrMeshSyncSpec.)

(def idwr-mesh-sync-convergence-unit-test
  (test-suite "Server.idwr-mesh Native Sync Convergence Adversarial Unit Suite"
    (test-case "objects registry declares REQ-IMSC-1..6"
      (check (and (member "REQ-IMSC-1" formal-requirements) #t) => #t)
      (check (and (member "REQ-IMSC-6" formal-requirements) #t) => #t))

    (test-case "ControlPlaneProtocolBase.with-lock unwinds on exception AND SRFI-226 call/cc escape"
      (let ((router (.o mtx: (make-completion-fifo-gate 'imsc-escape-test))))
        (check-exception
          (.call ControlPlaneProtocolBase. with-lock router
            (lambda () (error "deliberate-error")))
          true)
        (check (.call ControlPlaneProtocolBase. with-lock router (lambda () 'after-exc))
               => 'after-exc)
        (let ((escaped
               (call/cc
                 (lambda (k)
                   (.call ControlPlaneProtocolBase. with-lock router
                     (lambda () (k 'escaped-cleanly)))))))
          (check escaped => 'escaped-cleanly))
        (check (.call ControlPlaneProtocolBase. with-lock router (lambda () 'after-escape))
               => 'after-escape)
        (let ((st (gguf-tok-cache-stats)))
          (check (pair? (assoc 'entries st)) => #t)
          (check (pair? (assoc 'loads st)) => #t)
          (check (pair? (assoc 'hits st)) => #t))))

    (test-case "gateway-lifecycle wait-free draining visibility and enter/leave accounting"
      (let* ((gw (%make-mock-gw "drain"))
             (lc (.@ gw lifecycle)))
        (check (gateway-lifecycle-draining? lc) => #f)
        (check (gateway-lifecycle-enter-request! lc) => #t)
        (check (gateway-lifecycle-enter-request! lc) => #t)
        (check (gateway-lifecycle-begin-drain! lc) => 2)
        (check (gateway-lifecycle-draining? lc) => #t)
        (check (gateway-lifecycle-enter-request! lc) => #f)
        (check (atomic-box-ref (.@ lc drain-503-box)) => 1)
        (gateway-lifecycle-leave-request! lc)
        (gateway-lifecycle-leave-request! lc)
        (check (atomic-box-ref (.@ lc inflight-box)) => 0)
        (check (atomic-box-ref (.@ lc drained-total-box)) => 2)))

    (test-case "tenant-auth-policy-load-file! strictly advances omitted auto-versions under lock"
      (let* ((gw    (%make-mock-gw "auth-autover"))
             (ppath "/tmp/kont-imsc-auth-autover.json")
             (pjson "{\"admin_token\":\"adm-secret\",\"default_max_clusters_per_tenant\":4,\"tokens\":{\"tok-alpha\":{\"allowed_domains\":[1001],\"max_clusters_per_tenant\":2,\"max_requests_per_min\":60,\"burst\":10,\"max_inflight\":4}}}"))
        (try
          (cluster-write-atomic-file! ppath pjson "auth")
          (let ((r1 (tenant-auth-policy-load-file! gw ppath source: 'init))
                (r2 (tenant-auth-policy-load-file! gw ppath source: 'http))
                (r3 (tenant-auth-policy-load-file! gw ppath source: 'sighup)))
            (check (cdr (assoc 'ok r1)) => #t)
            (check (cdr (assoc 'ok r2)) => #t)
            (check (cdr (assoc 'ok r3)) => #t)
            (check (cdr (assoc 'policy-version r1)) => 1)
            (check (cdr (assoc 'policy-version r2)) => 2)
            (check (cdr (assoc 'policy-version r3)) => 3))
          (finally (%safe-delete! ppath)))))

    (test-case "packstore rate-limit bucket and hash-chained audit trail under with-owned-mutex-wait"
      (let* ((gw    (%make-mock-gw "audit"))
             (apath "/tmp/kont-imsc-audit.jsonl"))
        (try
          (%safe-delete! apath)
          (%safe-delete! (string-append apath ".1"))
          (check (audit-trail-configure! gw apath max-bytes: 0) => #t)
          (check (audit-trail-record-event! gw "policy_reload_ok" 200 "POST /admin" "tok-123456" 1001 "ok") => #t)
          (check (audit-trail-record-event! gw "request_admitted" 200 "POST /v1/responses" "tok-123456" 1001 "ok") => #t)
          (let* ((tail (audit-trail-read-tail gw 10))
                 (ver  (audit-trail-verify-chain! gw))
                 (rl1  (ratelimit-check-token! gw "tok-123456" 60 2))
                 (rl2  (ratelimit-check-token! gw "tok-123456" 60 2))
                 (rl3  (ratelimit-check-token! gw "tok-123456" 60 2)))
            (check (length tail) => 2)
            (check (cdr (assoc 'verified ver)) => #t)
            (check (cdr (assoc 'total-entries ver)) => 2)
            (check (cdr (assoc 'ok rl1)) => #t)
            (check (cdr (assoc 'ok rl2)) => #t)
            (check (cdr (assoc 'ok rl3)) => #f)
            (check (cdr (assoc 'status rl3)) => 429))
          (finally
            (%safe-delete! apath)
            (%safe-delete! (string-append apath ".1"))))))

    (test-case "gateway-protocol-registry wait-free atomic-box singleton identity"
      (let* ((gw (%make-mock-gw "reg-sing"))
             (r1 (gateway-protocol-registry gw))
             (r2 (gateway-protocol-registry gw))
             (r3 (gateway-protocol-registry gw)))
        (check (eq? r1 r2) => #t)
        (check (eq? r2 r3) => #t)
        (check (protocol-registry-version r1) => 1)))))
