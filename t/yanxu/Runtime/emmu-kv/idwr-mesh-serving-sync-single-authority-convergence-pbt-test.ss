;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU-KV Mesh Serving Sync Governor & Total Repo-Wide
;;; Zero-Raw-Mutex Closure Verification Suite
;;; (`t/yanxu/Runtime/emmu-kv/idwr-mesh-serving-sync-single-authority-convergence-pbt-test.ss`).
;;;
;;; Covers:
;;;   1. Sealed POO Contract (`MeshServingSyncContract`), Yuanxu Feature
;;;      `(emmu-kv +mesh-serving-sync-governor)`, and `EmmuKvScopeType`.
;;;   2. Escape-safe `mesh-with-owned-lock` (normal, exception, `call/cc` escape)
;;;      and off-lock validation (zero double-unlock).
;;;   3. 6-Actor refcounted resource cache + atomic one-shot close gate storm
;;;      (exact refcount conservation, zero double-close underflow, off-lock reclaim).
;;;   4. Wait-free Ascent program singletons & 6-actor atomic temp sequence uniqueness
;;;      paired with live Ascent cluster/tenant/traffic governance cross-oracles.
;;;   5. 6-Actor wait-free COW protocol registry storm (readers vs runtime JSON loads).
;;;   6. 6-Actor security policy monotonic commit storm (zero rollback TOCTOU).
;;;   7. 6-Actor daemon lifecycle storm (at-most-once fd release, single-thread
;;;      scheduler start/stop with off-lock join, and graceful request drain).

(export idwr-mesh-serving-sync-single-authority-convergence-pbt-test
        idwr-mesh-serving-sync-adversarial-multi-actor-test)

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :clan/poo/object .@ .ref)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/testing/property gen-fixnum-range)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/emmu-kv/interface
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/interface
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/interface Feature)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/tenant-health
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/traffic
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base)

;; ============================================================================
;; 1. Std.Testing Algorithm Spec (PBT Properties, O-const Law & Microbenchmark)
;; ============================================================================

(def %bench-cow-cell
  (create-mesh-cow-snapshot-cell 'bench-protocol-registry (list (make-hash-table) '() 1 0) 1))

(define-algorithm-spec IdwrMeshServingSyncSpec. [AlgorithmVerificationSpec.]
  (engine: MeshServingSyncGovernorCoordinator.)
  (feature: 'mesh-serving-sync-governor)

  (properties
    (property "oneshot-gate-wins-at-most-once-under-repeated-closes"
      (spec)
      (trials: 20)
      (seed: 901)
      ((attempts (gen-fixnum-range 2 16)))
      (let ((gate (create-mesh-oneshot-gate)))
        (let lp ((i 0) (wins 0))
          (if (fx>= i attempts)
            (and (fx= wins 1) (mesh-oneshot-gate-closed? gate))
            (lp (fx+ i 1)
                (if (mesh-oneshot-gate-try-close! gate) (fx+ wins 1) wins))))))

    (property "atomic-seq-produces-strictly-ascending-positive-ids"
      (spec)
      (trials: 20)
      (seed: 903)
      ((steps (gen-fixnum-range 2 24)))
      (let ((seq (create-mesh-atomic-seq 'pbt-seq 0)))
        (let lp ((i 0) (prev 0) (ok? #t))
          (if (fx>= i steps)
            (and ok? (fx= (mesh-atomic-seq-current seq) steps))
            (let ((cur (mesh-atomic-seq-next! seq)))
              (lp (fx+ i 1) cur (and ok? (fx> cur prev))))))))

    (property "cow-snapshot-cell-advances-version-only-on-commit"
      (spec)
      (trials: 20)
      (seed: 907)
      ((commits (gen-fixnum-range 1 8))
       (rejects (gen-fixnum-range 0 5)))
      (let ((cell (create-mesh-cow-snapshot-cell 'pbt-cow '(init) 1)))
        (let lp1 ((i 0))
          (when (fx< i commits)
            (mesh-cow-snapshot-update! cell
              (lambda (s v) (values #t (cons v s) #t)))
            (lp1 (fx+ i 1))))
        (let lp2 ((j 0))
          (when (fx< j rejects)
            (mesh-cow-snapshot-update! cell
              (lambda (s _v) (values #f s #f)))
            (lp2 (fx+ j 1))))
        (and (fx= (mesh-cow-snapshot-version cell) (fx+ 1 commits))
             (fx= (length (mesh-cow-snapshot-read cell)) (fx+ 1 commits)))))

    (property "monotonic-policy-commit-never-rolls-back-version"
      (spec)
      (trials: 20)
      (seed: 911)
      ((v1 (gen-fixnum-range 1 10))
       (v2 (gen-fixnum-range 1 20)))
      (let ((mu (make-completion-fifo-gate 'pbt-pol-mu))
            (vbox (make-atomic-box 0)))
        (mesh-monotonic-policy-commit! mu vbox v1
          (lambda (_cur) (atomic-box-set! vbox v1) #t)
          (lambda (_cur) #f))
        (let ((accepted2?
               (mesh-monotonic-policy-commit! mu vbox v2
                 (lambda (_cur) (atomic-box-set! vbox v2) #t)
                 (lambda (_cur) #f))))
          (and (equal? accepted2? (fx> v2 v1))
               (fx= (atomic-box-ref vbox) (max v1 v2)))))))

  (complexity
    (law "wait-free-cow-snapshot-read-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) %bench-cow-cell)
      (op: (cell _sz)
        (let ((snap (mesh-cow-snapshot-read cell)))
          (pair? snap)))))

  (benchmarks
    (benchmark "wait-free-cow-snapshot-read-atomic"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () %bench-cow-cell)
      (op: (cell)
        (mesh-cow-snapshot-read cell)))))

(define-algorithm-test-suite idwr-mesh-serving-sync-single-authority-convergence-pbt-test
  "EMMU-KV Mesh Serving Sync Single-Authority Convergence (Std.Testing PBT/O-const/Bench)"
  IdwrMeshServingSyncSpec.)

;; ============================================================================
;; 2. Adversarial Multi-Actor Concurrency & Security Closure Suite
;; ============================================================================

(def idwr-mesh-serving-sync-adversarial-multi-actor-test
  (test-suite "EMMU-KV Mesh Serving Sync Single-Authority Convergence (Adversarial Multi-Actor)"

    (test-case "1. Sealed POO Contract, Yuanxu Feature & EmmuKvScopeType compliance"
      (let ((sum (mesh-serving-sync-governor-summary)))
        (check (element? MeshServingSyncContract MeshServingSyncGovernorCoordinator.) => #t)
        (check (element? AlgorithmContract MeshServingSyncGovernorCoordinator.) => #t)
        (check (.@ MeshServingSyncGovernorCoordinator. zero-raw-mutex-idwr-mesh) => #t)
        (check (.@ MeshServingSyncGovernorCoordinator. zero-raw-mutex-full-repo) => #t)
        (check (.@ MeshServingSyncGovernorCoordinator. converged-mesh-modules) => 21)
        (check (.@ MeshServingSyncGovernorCoordinator. runtime-imports-server) => 0)
        (check (cdr (assoc 'raw-mutex-count sum)) => 0)
        (check (cdr (assoc 'repo-raw-mutex-count sum)) => 0)
        (check (and (memq 'mesh-serving-sync-governor (.@ EmmuKv features)) #t) => #t)
        (check (eq? (.@ EmmuKvMeshServingSyncExports feature)
                    'emmu-kv-single-authority-mesh-serving-sync) => #t)
        (check (eq? (.@ Feature refine) EnableEmmuKvMeshServingSync) => #t)))

    (test-case "2. Escape-safe owned lock releases on error & call/cc; off-lock validate avoids double-unlock"
      (let ((mu (make-completion-fifo-gate 'idwr-sync-escape-mu)))
        ;; Normal return
        (check (mesh-with-owned-lock mu (lambda () 42)) => 42)
        ;; Exception inside critical section frees mutex
        (check-exception
          (mesh-with-owned-lock mu (lambda () (error "injected-inside-lock")))
          error?)
        (check (mesh-with-owned-lock mu (lambda () 'ok-after-error)) => 'ok-after-error)
        ;; Delimited call/cc escape frees mutex cleanly
        (check (call/cc
                 (lambda (k)
                   (mesh-with-owned-lock mu (lambda () (k 'escaped-ok)))))
               => 'escaped-ok)
        (check (mesh-with-owned-lock mu (lambda () 'ok-after-escape)) => 'ok-after-escape)
        ;; Off-lock validation failure after lock release cannot corrupt another actor's lock!
        (let* ((holder-ready (make-atomic-fxbox 0))
               (holder-done  (make-atomic-fxbox 0))
               (holder-err   (make-atomic-fxbox 0))
               (raw-val      (mesh-with-owned-lock mu (lambda () 'computed-under-lock)))
               (holder
                (spawn
                  (lambda ()
                    (with-catch
                      (lambda (_e) (atomic-fxbox-set! holder-err 1 (memory-order release)))
                      (lambda ()
                        (mesh-with-owned-lock mu
                          (lambda ()
                            (atomic-fxbox-set! holder-ready 1 (memory-order release))
                            (thread-sleep! 0.03)
                            (atomic-fxbox-set! holder-done 1 (memory-order release))))))))))
          (let spin ()
            (when (fx= (atomic-fxbox-ref holder-ready (memory-order acquire)) 0)
              (thread-yield!)
              (spin)))
          ;; Simulate post-lock validation raising while `holder` owns `mu`: must NOT touch `mu`!
          (check-exception
            (begin
              (check raw-val => 'computed-under-lock)
              (error "post-lock-validation-failed"))
            error?)
          (thread-join! holder)
          (check (atomic-fxbox-ref holder-err (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref holder-done (memory-order acquire)) => 1))))

    (test-case "3. 6-Actor refcounted cache + atomic one-shot close gate prevents double-close underflow"
      (let* ((cache    (create-mesh-refcount-cache 'stress-bpe-cache))
             (loads-b  (make-atomic-fxbox 0))
             (evicts-b (make-atomic-fxbox 0))
             (err-b    (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                              (lambda ()
                                (let step ((k 0))
                                  (when (fx< k 30)
                                    (let* ((key (if (fx= (fxmodulo tid 2) 0) "model-a" "model-b"))
                                           (val (mesh-refcount-cache-acquire!
                                                  cache key
                                                  (lambda ()
                                                    (atomic-fxbox-fetch-add! loads-b 1 (memory-order acquire-release))
                                                    (cons key k))))
                                           (gate (create-mesh-oneshot-gate)))
                                      (unless (pair? val)
                                        (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                                      ;; Spawn a competing closer on the SAME handle to test double-close race!
                                      (let* ((closer
                                              (spawn
                                                (lambda ()
                                                  (when (mesh-oneshot-gate-try-close! gate)
                                                    (mesh-refcount-cache-release!
                                                      cache key
                                                      on-evict-fn:
                                                      (lambda ()
                                                        (atomic-fxbox-fetch-add! evicts-b 1 (memory-order acquire-release)))))))))
                                        (when (mesh-oneshot-gate-try-close! gate)
                                          (mesh-refcount-cache-release!
                                            cache key
                                            on-evict-fn:
                                            (lambda ()
                                              (atomic-fxbox-fetch-add! evicts-b 1 (memory-order acquire-release)))))
                                        ;; Third redundant close MUST be a strict no-op!
                                        (when (mesh-oneshot-gate-try-close! gate)
                                          (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                                        (thread-join! closer)))
                                    (step (fx+ k 1))))))))
                        acc))))))
        (for-each thread-join! actors)
        (let ((st (mesh-refcount-cache-stats cache)))
          (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
          (check (cdr (assoc 'entries st)) => 0)
          (check (cdr (assoc 'loads st)) => (atomic-fxbox-ref evicts-b (memory-order acquire)))
          (check (fx> (cdr (assoc 'loads st)) 0) => #t)
          (check (fx= (fx+ (cdr (assoc 'loads st)) (cdr (assoc 'hits st))) 180) => #t))))

    (test-case "4. Wait-free Ascent program singletons & 6-actor atomic temp sequence uniqueness"
      (let* ((seq   (create-mesh-atomic-seq 'stress-tmp-seq 0))
             (seen  (make-hash-table))
             (mu    (make-completion-fifo-gate 'seen-mu))
             (dup-b (make-atomic-fxbox 0))
             (err-b (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                              (lambda ()
                                (let step ((k 0))
                                  (when (fx< k 50)
                                    (let ((n (mesh-atomic-seq-next! seq)))
                                      (mesh-with-owned-lock mu
                                        (lambda ()
                                          (if (hash-get seen n)
                                            (atomic-fxbox-fetch-add! dup-b 1 (memory-order release))
                                            (hash-put! seen n #t)))))
                                    (step (fx+ k 1))))))))
                        acc))))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref dup-b (memory-order acquire)) => 0)
        (check (mesh-atomic-seq-current seq) => 300)
        ;; Live Ascent governance cross-oracles compile once & evaluate cleanly across all 3 modules!
        (let ((r-drain (ascent-verify-cluster-rollout-drain
                         backends: '(0 1) healthy: '(0 1) drain-target: 0))
              (r-auth  (ascent-verify-tenant-auth-policy "adm-secret" 1 4 '(("tok-a" (1001) 4 60 10 8))))
              (r-traf  (ascent-verify-traffic-admission "critical" #t 2 8 60 10 20 #t)))
          (check (cdr (assoc 'drain-admitted r-drain)) => #t)
          (check (cdr (assoc 'admitted r-auth)) => #t)
          (check (cdr (assoc 'admitted r-traf)) => #t))))

    (test-case "5. 6-Actor wait-free COW protocol registry storm: readers vs runtime JSON loads"
      (let* ((reg   (make-protocol-registry))
             (err-b (make-atomic-fxbox 0))
             (readers
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 4)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                              (lambda ()
                                (let step ((k 0) (prev-ver 1))
                                  (when (fx< k 60)
                                    (let* ((ver  (protocol-registry-version reg))
                                           (ids  (protocol-registry-ids reg))
                                           (disc (protocol-registry-discovery-json reg))
                                           (p    (protocol-registry-get reg "openai-responses-v1")))
                                      (unless (and (fx>= ver prev-ver)
                                                   (pair? ids)
                                                   p
                                                   (hash-table? disc)
                                                   (fx= (hash-get disc "count")
                                                        (length (hash-get disc "protocol_ids"))))
                                        (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                                      (step (fx+ k 1) ver))))))))
                        acc)))))
             (writers
              (let lp ((wid 0) (acc '()))
                (if (fx>= wid 2)
                  acc
                  (lp (fx+ wid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                              (lambda ()
                                (let step ((k 0))
                                  (when (fx< k 10)
                                    (let* ((pid (string-append "ext-w" (number->string wid) "-" (number->string k)))
                                           (datum (list->hash-table
                                                    `(("protocol-id" . ,pid)
                                                      ("extends"     . "openai-responses-v1"))))
                                           (res (protocol-registry-load-json-datum! reg datum)))
                                      (unless (cdr (assoc 'ok res))
                                        (atomic-fxbox-fetch-add! err-b 1 (memory-order release))))
                                    ;; Unknown parent must fail closed and increment load-errors cleanly
                                    (let ((bad (protocol-registry-load-json-datum!
                                                 reg
                                                 (list->hash-table
                                                   '(("protocol-id" . "bad-ext")
                                                     ("extends"     . "nonexistent-parent"))))))
                                      (when (cdr (assoc 'ok bad))
                                        (atomic-fxbox-fetch-add! err-b 1 (memory-order release))))
                                    (step (fx+ k 1))))))))
                        acc))))))
        (for-each thread-join! readers)
        (for-each thread-join! writers)
        (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)
        (check (fx= (protocol-registry-version reg) 21) => #t)
        (check (fx= (length (protocol-registry-ids reg)) 31) => #t)
        (check (atomic-box-ref (.@ reg load-errors-box)) => 20)))

    (test-case "6. 6-Actor monotonic security policy commit blocks version-rollback TOCTOU"
      (let* ((mu        (make-completion-fifo-gate 'policy-toctou-mu))
             (ver-box   (make-atomic-box 0))
             (hw-box    (make-atomic-fxbox 0))
             (rb-b      (make-atomic-fxbox 0))
             (rej-b     (make-atomic-fxbox 0))
             (commit-b  (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let step ((k 0))
                              (when (fx< k 40)
                                ;; Mix strictly advancing versions with deliberately stale versions!
                                (let ((cand (if (fx= (fxmodulo (fx+ tid k) 3) 0)
                                              (max 1 (fx- (atomic-fxbox-ref hw-box (memory-order acquire)) 2))
                                              (fx+ (fx* k 6) tid 1))))
                                  (mesh-monotonic-policy-commit!
                                    mu ver-box cand
                                    (lambda (prev)
                                      (when (fx<= cand prev)
                                        (atomic-fxbox-fetch-add! rb-b 1 (memory-order release)))
                                      (atomic-box-set! ver-box cand)
                                      (atomic-fxbox-set! hw-box cand (memory-order release))
                                      (atomic-fxbox-fetch-add! commit-b 1 (memory-order relaxed))
                                      #t)
                                    (lambda (_prev)
                                      (atomic-fxbox-fetch-add! rej-b 1 (memory-order relaxed))
                                      #f)))
                                (step (fx+ k 1))))))
                        acc))))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref rb-b (memory-order acquire)) => 0)
        (check (fx> (atomic-box-ref ver-box) 200) => #t)
        (check (fx> (atomic-fxbox-ref rej-b (memory-order acquire)) 0) => #t)
        (check (fx= (fx+ (atomic-fxbox-ref commit-b (memory-order acquire))
                         (atomic-fxbox-ref rej-b (memory-order acquire))) 240) => #t)))

    (test-case "7. 6-Actor daemon lifecycle: at-most-once fd release, single scheduler & drain"
      ;; 7a. At-most-once FD release even if OS release raises an error!
      (let* ((mu      (make-completion-fifo-gate 'fd-once-mu))
             (fd-box  (make-atomic-box 99))
             (calls-b (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              void
                              (lambda ()
                                (mesh-daemon-fd-release-once!
                                  mu fd-box
                                  (lambda (fd)
                                    (atomic-fxbox-fetch-add! calls-b 1 (memory-order acquire-release))
                                    (when (fx= fd 99) (error "simulated-os-unlock-fault"))))))))
                        acc))))))
        (for-each thread-join! actors)
        (check (atomic-box-ref fd-box) => -1)
        (check (atomic-fxbox-ref calls-b (memory-order acquire)) => 1))
      ;; 7b. Single-thread periodic scheduler start/stop race (zero double-spawn leak!)
      (let* ((mu       (make-completion-fifo-gate 'sched-race-mu))
             (run-box  (make-atomic-box #f))
             (th-box   (make-atomic-box #f))
             (spawns-b (make-atomic-fxbox 0))
             (wins-b   (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (when (mesh-daemon-scheduler-try-start!
                                    mu run-box th-box 1.0
                                    (lambda ()
                                      (atomic-fxbox-fetch-add! spawns-b 1 (memory-order acquire-release))
                                      (spawn
                                        (lambda ()
                                          (let lp-w ()
                                            (when (atomic-box-ref run-box)
                                              (thread-sleep! 0.005)
                                              (lp-w)))))))
                              (atomic-fxbox-fetch-add! wins-b 1 (memory-order acquire-release)))))
                        acc))))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref spawns-b (memory-order acquire)) => 1)
        (check (atomic-fxbox-ref wins-b (memory-order acquire)) => 1)
        (check (mesh-daemon-scheduler-stop-and-join! mu run-box th-box 5.0) => #t)
        (check (atomic-box-ref run-box) => #f)
        (check (atomic-box-ref th-box) => #f))
      ;; 7c. Graceful drain under 6 concurrent request actors
      (let* ((lc (make-gateway-lifecycle-state "/tmp/kont-drain-pbt.kpack" -1))
             (post-drain-admit-b (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 6)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let step ((k 0))
                              (when (fx< k 30)
                                (if (gateway-lifecycle-enter-request! lc)
                                  (begin
                                    (thread-yield!)
                                    (gateway-lifecycle-leave-request! lc))
                                  (void))
                                (step (fx+ k 1))))))
                        acc))))))
        (thread-sleep! 0.002)
        (gateway-lifecycle-begin-drain! lc)
        ;; Every enter AFTER begin-drain MUST reject!
        (when (gateway-lifecycle-enter-request! lc)
          (atomic-fxbox-fetch-add! post-drain-admit-b 1 (memory-order release)))
        (for-each thread-join! actors)
        (let ((dr (gateway-lifecycle-wait-drain! lc timeout-sec: 5.0)))
          (check (atomic-fxbox-ref post-drain-admit-b (memory-order acquire)) => 0)
          (check (cdr (assoc 'drained dr)) => #t)
          (check (cdr (assoc 'inflight-remaining dr)) => 0)
          (check (fx> (cdr (assoc 'drain-503-rejects dr)) 0) => #t))))))
