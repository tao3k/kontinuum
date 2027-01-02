;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.ClusterRouterEppSyncLifecyclePbt
;;; Feature:   Declarative `Std.Testing` verification spec (PBT + O(1)
;;;            complexity + hot-path benchmark + tracked CLOS-MOP & pipeline
;;;            audit) for the modular Multi-Node EMMU Cluster Router EPP
;;;            (`cluster-router-epp-scoring.ss`, `cluster-router-epp-state.ss`,
;;;            `cluster-router-epp-http.ss`, `cluster-router-epp.ss`).

(export cluster-router-epp-sync-lifecycle-spec-test
        cluster-router-epp-sync-lifecycle-pbt-test)

(import :std/test
        (only-in :clan/poo/object .call .@ .ref)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp)

(def (%mk-probe idx loc inflight healthy? sleeping?)
  `((idx . ,idx)
    (node-id . ,(string-append "node-" (number->string idx)))
    (locality . ,loc)
    (inflight . ,inflight)
    (healthy . ,healthy?)
    (sleeping . ,sleeping?)))

(def (%mk-policy-datum pid)
  (list->hash-table `(("policy-id" . ,pid))))

(define-algorithm-spec ClusterRouterEppSyncLifecycleSpec.
  [AlgorithmVerificationSpec.]
  (engine: ClusterRouterEppEngine.)
  (feature: 'cluster-router-epp-sync-lifecycle)

  (properties
    (property "bounded-owner-map-never-exceeds-capacity" (spec)
      (trials: 40)
      (seed: 901)
      ((cap       (gen-fixnum-range 2 24))
       (n-inserts (gen-fixnum-range 1 80)))
      (let ((r (make-cluster-router-epp
                 backends: '("http://127.0.0.1:19901" "http://127.0.0.1:19902")
                 owner-capacity: cap)))
        (let lp ((i 0))
          (when (< i n-inserts)
            (cluster-router-record-owner! r "tok-a" (string-append "resp-" (number->string i)) (modulo i 2))
            (lp (+ i 1))))
        (let* ((cnt     (cluster-router-owner-count r))
               (st      (cluster-router-stats-alist r))
               (ev      (router-aref st 'owner-evictions 0))
               (exp-cnt (min cap n-inserts))
               (exp-ev  (max 0 (- n-inserts cap))))
          (and (= cnt exp-cnt)
               (= ev exp-ev)))))

    (property "wait-free-rr-cursor-always-in-bounds" (spec)
      (trials: 40)
      (seed: 902)
      ((n-steps (gen-fixnum-range 1 40)))
      (let ((r (make-cluster-router-epp
                 backends: '("http://127.0.0.1:19901"
                             "http://127.0.0.1:19902"
                             "http://127.0.0.1:19903"))))
        (let lp ((i 0) (ok? #t))
          (if (or (not ok?) (>= i n-steps))
            (and ok?
                 (= (cluster-router-peek-rr-cursor r) (modulo n-steps 3)))
            (let ((cur (cluster-router-next-rr-cursor! r)))
              (lp (+ i 1) (and (>= cur 0) (< cur 3) (= cur (modulo i 3)))))))))

    (property "constant-time-eq-matches-exact-string-equality" (spec)
      (trials: 50)
      (seed: 903)
      ((a (gen-fixnum-range 0 99999))
       (b (gen-fixnum-range 0 99999)))
      (let ((sa (string-append "secret-" (number->string a)))
            (sb (string-append "secret-" (number->string b))))
        (eq? (cluster-router-constant-time-eq? sa sb)
             (string=? sa sb))))

    (property "deterministic-candidate-ranking-prefers-hot-affinity" (spec)
      (trials: 30)
      (seed: 904)
      ((rr  (gen-fixnum-range 0 2))
       (inf (gen-fixnum-range 0 6)))
      (let* ((pol    (cluster-router-policy-default))
             (p0     (%mk-probe 0 "cold_miss" inf #t #f))
             (p1     (%mk-probe 1 "hot_emmu_resident" inf #t #f))
             (p2     (%mk-probe 2 "cross_model_spectral_bridge" inf #t #f))
             (ranked (cluster-router-sort-candidates (list p0 p1 p2) pol rr 3)))
        (and (= (length ranked) 3)
             (= (router-aref (car ranked) 'idx -1) 1)
             (= (router-aref (cadr ranked) 'idx -1) 2)))))

  (complexity
    (law "wait-free-counter-and-rr-advance-is-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (make-cluster-router-epp
          backends: '("http://127.0.0.1:19901" "http://127.0.0.1:19902")
          owner-capacity: (+ 8 n)))
      (op: (r _sz)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 256)
            acc
            (begin
              (cluster-router-bump-counter! r 'requests-atomic 1)
              (lp (fx+ i 1) (fx+ acc (cluster-router-next-rr-cursor! r)))))))))

  (benchmarks
    (benchmark "hot-path-atomic-counter-and-rr-step" (spec)
      (iters: 4000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (make-cluster-router-epp
          backends: '("http://127.0.0.1:19901" "http://127.0.0.1:19902")))
      (op: (r)
        (cluster-router-bump-counter! r 'requests-atomic 1)
        (cluster-router-next-rr-cursor! r)))))

(define-algorithm-test-suite cluster-router-epp-sync-lifecycle-spec-test
  "ClusterRouterEppSyncLifecycleSpec"
  ClusterRouterEppSyncLifecycleSpec.)

(def cluster-router-epp-sync-lifecycle-pbt-test
  (test-suite "ClusterRouterEppSyncLifecycle"
    (test-case "Exact-once four-state CAS lifecycle transitions and rollback"
      (let ((r (make-cluster-router-epp
                 backends: '("http://127.0.0.1:19901"))))
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-stopped+)
        (check (cluster-router-try-begin-stop! r) => #f)
        (check (cluster-router-try-begin-start! r) => #t)
        (check (cluster-router-try-begin-start! r) => #f)
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-starting+)
        (check (cluster-router-abort-start! r) => #t)
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-stopped+)
        (check (cluster-router-try-begin-start! r) => #t)
        (check (cluster-router-finish-start! r) => #t)
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-running+)
        (check (cluster-router-try-begin-start! r) => #f)
        (check (cluster-router-try-begin-stop! r) => #t)
        (check (cluster-router-try-begin-stop! r) => #f)
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-stopping+)
        (check (cluster-router-finish-stop! r) => #t)
        (check (cluster-router-lifecycle-state r) => +router-lifecycle-stopped+)
        (let ((st (cluster-router-stats-alist r)))
          (check (router-aref st 'start-epochs 0) => 1)
          (check (router-aref st 'stop-hooks 0) => 1))))

    (test-case "Torn-free immutable policy snapshot reload & fail-closed admin auth"
      (let ((r (make-cluster-router-epp
                 backends: '("http://127.0.0.1:19901")
                 admin-token: "router-top-secret"))
            (r-open (make-cluster-router-epp
                      backends: '("http://127.0.0.1:19901")
                      admin-token: #f)))
        (check (cluster-router-admin-authorized? r "router-top-secret") => #t)
        (check (cluster-router-admin-authorized? r "router-top-secreX") => #f)
        (check (cluster-router-admin-authorized? r "") => #f)
        (check (cluster-router-admin-authorized? r #f) => #f)
        (check (cluster-router-admin-authorized? r-open "anything") => #f)
        (let-values (((p0 v0) (cluster-router-policy-snapshot r)))
          (check v0 => 1)
          (check (string? (.ref p0 'policy-id)) => #t))
        (let ((res (cluster-router-reload-policy! r datum: (%mk-policy-datum "epp-reloaded-alpha"))))
          (check (router-aref res 'ok #f) => #t)
          (check (router-aref res 'policy-version 0) => 2)
          (let-values (((p1 v1) (cluster-router-policy-snapshot r)))
            (check v1 => 2)
            (check (.ref p1 'policy-id) => "epp-reloaded-alpha")))))

    (test-case "Tracked ClusterRouterEppEngine, TelemetryCollector & ClusterRouterEppPipeline"
      (let* ((pol (cluster-router-policy-default))
             (r   (make-cluster-router-epp
                    backends: '("http://127.0.0.1:19901" "http://127.0.0.1:19902")))
             (ctx `((policy . ,pol)
                    (n-backends . 2)
                    (rr-cursor . 0)
                    (probes . ,(list (%mk-probe 0 "cold_miss" 1 #t #f)
                                     (%mk-probe 1 "hot_emmu_resident" 0 #t #f))))))
        (check (engine-contract-admissible? ClusterRouterEppEngine. ctx) => #t)
        (check (engine-contract-admissible? ClusterRouterEppEngine. '((n-backends . 0))) => #f)
        (let ((caps (engine-capabilities ClusterRouterEppEngine.)))
          (check (pair? (memq 'wait-free-atomic-telemetry-and-rr-cursor caps)) => #t)
          (check (pair? (memq 'exact-once-cas-four-state-lifecycle caps)) => #t)
          (check (pair? (memq 'torn-free-immutable-policy-snapshot caps)) => #t))
        (let ((spec (engine-specialize ClusterRouterEppEngine. EpistemicServingRegime.)))
          (check (router-aref spec 'raw-mutex-sites -1) => 0)
          (check (router-aref spec 'native-sync-convergence? #f) => #t))
        (let ((tel (.call ClusterRouterEppTelemetryCollector. collect r)))
          (check (router-aref tel 'policy-version 0) => 1))
        (let ((out (.call ClusterRouterEppPipeline. run ctx)))
          (check (pipeline-outcome-status out) => 'completed)
          (let ((val (pipeline-outcome-value out)))
            (check (router-aref val 'decision "") => "hot_emmu_resident")
            (check (router-aref (router-aref val 'selected-backend '()) 'idx -1) => 1)))
        (let ((rej (.call ClusterRouterEppPipeline. run
                     `((policy . ,pol) (n-backends . 1) (rr-cursor . 0)
                       (probes . ,(list (%mk-probe 0 "cold_miss" 0 #f #t)))))))
          (check (pipeline-outcome-status rej) => 'rejected))))))
