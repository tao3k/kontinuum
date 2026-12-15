;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Compiler Epistemic Sync Governor & Total Zero-Raw-Mutex
;;; Non-Server Stack Closure Verification Suite
;;; (`t/yanxu/Compiler/stratum-graph-kv/compiler-sync-single-authority-convergence-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. Declarative `Std.Testing` Property-Based Tests, O-const complexity law,
;;;      and hotpath microbenchmark via `define-algorithm-spec`.
;;;   2. Yuanxu Feature `(stratum-graph-kv +compiler-sync-governor)` contract &
;;;      tracked CLOS-MOP specialization across serving regimes.
;;;   3. All compiler concurrency, memory-ordering, cache-coherency, key-injectivity,
;;;      graph-bounds, and native resource-cleanup closures:
;;;      - Release-before-advance `EpochStore` handle publication & fault latch
;;;      - Wait-free immutable snapshot memo hits, monotonic reset-epoch fencing,
;;;        single-entry FIFO eviction, and injective length-prefixed EDB keys
;;;      - Cached Ascent relational analysis with transitive cycles & dead overrides
;;;      - Fail-closed C4 graph bounds and finite optimal rebase threshold
;;;      - Owned-mutex serialized incremental scheduler with wait-free query snapshots
;;;      - Cached Ascent extension admissibility and unwind-safe C11/EMMU cleanup
;;;   4. Multi-actor concurrent contention stress tests on native `:std/sync`.

(export CompilerEpistemicSyncConvergenceSpec.
        compiler-sync-single-authority-pbt-test
        compiler-sync-single-authority-redteam-and-stress-test)

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/continuation/objects
        :tao3k/kontinuum/runtime/recurrent-state/objects
        :tao3k/kontinuum/compiler/stratum-graph-kv/compiler-sync-governor
        :tao3k/kontinuum/compiler/stratum-graph-kv/features/compiler-sync-governor/types
        :tao3k/kontinuum/compiler/stratum-graph-kv/features/compiler-sync-governor/objects
        :tao3k/kontinuum/compiler/stratum-graph-kv/features/compiler-sync-governor/interface
        :tao3k/kontinuum/compiler/stratum-graph-kv/interface
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-live
        :tao3k/kontinuum/compiler/stratum-graph-kv/types
        :tao3k/kontinuum/compiler/stratum-graph-kv/objects
        :tao3k/kontinuum/compiler/live-evolution/types
        :tao3k/kontinuum/compiler/live-evolution/objects
        :tao3k/kontinuum/compiler/ascent-scheduler/objects
        :tao3k/kontinuum/compiler/extension-registry/types
        :tao3k/kontinuum/compiler/extension-registry/objects)

;; Lightweight node helper for `c4-ascent-analyze-table`:
;; #(stratum suffix? parents deps supersedes)
(def (%mk-live-nd st suf ps ds sup) (vector st suf ps ds sup))

(def (%analyze-live tbl emit mut sh peers)
  (c4-ascent-analyze-table tbl emit mut sh peers
    (lambda (v) (vector-ref v 0))
    (lambda (v) (vector-ref v 1))
    (lambda (v) (vector-ref v 2))
    (lambda (v) (vector-ref v 3))
    (lambda (v) (vector-ref v 4))))

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

;; ============================================================================
;; 1. Declarative Std.Testing Algorithm Verification Specification
;; ============================================================================

(define-algorithm-spec CompilerEpistemicSyncConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: CompilerSyncGovernorCoordinator.)
  (feature: 'compiler-sync-governor)

  (properties
    (property "epoch-publish-admission-conserves-peer-reserve-and-epoch"
      (spec)
      (trials: 64)
      (seed: 901)
      ((healthy? (gen-bool))
       (exp-ep   (gen-fixnum-range 1 8))
       (cur-ep   (gen-fixnum-range 1 8))
       (free     (gen-fixnum-range 0 64))
       (extra    (gen-fixnum-range -8 32))
       (res      (gen-fixnum-range 0 16)))
      (let ((ok (compiler-sync-epoch-publish-admitted? healthy? exp-ep cur-ep free extra res #t)))
        (eq? ok (and healthy?
                     (fx= exp-ep cur-ep)
                     (fx>= extra 0)
                     (fx>= (fx- free extra) res)))))

    (property "memo-insert-reset-epoch-fence-rejects-stale-epoch"
      (spec)
      (trials: 64)
      (seed: 902)
      ((obs (gen-fixnum-range 0 12))
       (cur (gen-fixnum-range 0 12)))
      (eq? (compiler-sync-memo-insert-admitted? obs cur)
           (fx= obs cur)))

    (property "fifo-eviction-preserves-cap-without-full-wipe"
      (spec)
      (trials: 64)
      (seed: 903)
      ((sz    (gen-fixnum-range 0 80))
       (cap   (gen-fixnum-range 1 64))
       (pres? (gen-bool)))
      (let ((next (compiler-sync-fifo-size-after-insert sz cap pres?)))
        (and (fx<= next cap)
             (if (and (not pres?) (fx>= sz cap))
               (fx= next cap)
               #t))))

    (property "oracle-graph-node-and-native-plan-gates-fail-closed"
      (spec)
      (trials: 48)
      (seed: 904)
      ((built? (gen-bool))
       (pub?   (gen-bool))
       (ver    (gen-fixnum-range -4 8))
       (st     (gen-fixnum-range -4 8))
       (self?  (gen-bool))
       (bs     (gen-fixnum-range -2 16))
       (qok?   (gen-bool)))
      (and (eq? (compiler-sync-oracle-read-tear-free? built? pub?) (or (not pub?) built?))
           (eq? (compiler-sync-graph-node-admitted? ver st self?)
                (and (fx>= ver 0) (fx>= st 0) (not self?)))
           (eq? (compiler-sync-native-plan-admitted? bs qok?)
                (and (fx> bs 0) qok?)))))

  (complexity
    (law "wait-free-epoch-store-current-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_sz)
        (make-epoch-store (make-producer-digest 1 1 1 1) 64 8))
      (op: (store _sz)
        (epoch-handle-epoch-id (epoch-store-current store)))))

  (benchmarks
    (benchmark "wait-free-epoch-store-current-atomic-read"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: ()
        (make-epoch-store (make-producer-digest 1 1 1 1) 64 8))
      (op: (store)
        (epoch-handle-epoch-id (epoch-store-current store))))))

(define-algorithm-test-suite compiler-sync-single-authority-pbt-test
  "Compiler.StratumGraphKv Single-Authority Epistemic Sync Governor PBT, O-const & Benchmark"
  CompilerEpistemicSyncConvergenceSpec.)

;; ============================================================================
;; 2. Feature Contract, CLOS-MOP, Red-Team Closures & Multi-Actor Stress Tests
;; ============================================================================

(def compiler-sync-single-authority-redteam-and-stress-test
  (test-suite "CompilerEpistemicSync: Feature Contract, Red-Team Closures & Multi-Actor Stress"

    (test-case "Yuanxu Feature (+compiler-sync-governor) mounted on StratumGraphKv & CLOS-MOP dispatch"
      (check (element? CompilerEpistemicSyncContract CompilerSyncGovernorCoordinator.) => #t)
      (check (.@ StratumGraphKv identity) => 'stratum-graph-kv)
      (check (and (memq 'compiler-sync-governor (.@ StratumGraphKv features)) #t) => #t)
      (check (eq? (.@ Feature refine) EnableCompilerSyncGovernor) => #t)
      (check (eq? (.@ Feature contract) CompilerSyncGovernorFeatureScopeType) => #t)
      (let* ((refined (EnableCompilerSyncGovernor (.o)))
             (feat (.@ refined compiler-sync-governor)))
        (check (element? CompilerSyncGovernorFeatureScopeType refined) => #t)
        (check (element? CompilerSyncGovernorFeatureRecord feat) => #t)
        (check (.@ feat feature) => +compiler-sync-governor-feature-id+)
        (check (eq? (.@ feat engine) CompilerSyncGovernorCoordinator.) => #t))
      (check (engine-contract-admissible? CompilerSyncGovernorCoordinator.
                                          '((raw-compiler-mutexes . 0) (max-lock-depth . 1)
                                            (wait-free-memo-hits? . #t) (oracle-acquire-release? . #t)))
             => #t)
      (check (engine-contract-admissible? CompilerSyncGovernorCoordinator.
                                          '((raw-compiler-mutexes . 1) (max-lock-depth . 1)
                                            (wait-free-memo-hits? . #t) (oracle-acquire-release? . #t)))
             => #f)
      (let ((cold-spec (engine-specialize CompilerSyncGovernorCoordinator. ColdNoveltyServingRegime.))
            (bar-spec  (engine-specialize CompilerSyncGovernorCoordinator. RecurrentBarrierServingRegime.))
            (derived   (derive-compiler-sync-governor (.o))))
        (check (cdr (assq 'wait-free-memo-hits? cold-spec)) => #t)
        (check (cdr (assq 'unwind-safe-native-cleanup? bar-spec)) => #t)
        (check (element? CompilerEpistemicSyncContract derived) => #t)
        (check (cdr (assq 'raw-non-server-mutexes (compiler-sync-policy-snapshot))) => 0)))

    (test-case "Live-Evolution EpochStore: 6-actor release-before-advance storm, fault latch & exact-once adopt"
      (let* ((prod (make-producer-digest 7 2 1 3))
             (store (make-epoch-store prod 128 8))
             (root (make-kv-root-descriptor 1 prod 64 #t))
             (neg-store (make-epoch-store prod -10 -5))
             (done (make-atomic-fxbox 0))
             (errors (make-atomic-fxbox 0))
             (reads (make-atomic-fxbox 0)))
        ;; Negative total-cells / reserve clamped cleanly to non-negative floor
        (check (epoch-handle-workspace-cells (epoch-store-current neg-store)) => 0)
        ;; 4 concurrent wait-free reader actors + 2 concurrent mutator actors
        (let* ((readers
                (map (lambda (_r)
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                             (lambda ()
                               (let lp ((prev-ep 1) (iter 0))
                                 (when (and (fx= (atomic-fxbox-ref done (memory-order acquire)) 0)
                                            (fx< iter 4000))
                                   (let* ((h (epoch-store-current store))
                                          (ep (epoch-handle-epoch-id h)))
                                     (when (or (not (epoch-handle? h)) (fx< ep prev-ep))
                                       (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                                     (atomic-fxbox-fetch-add! reads 1 (memory-order relaxed))
                                     (when (fx= (fxand iter 15) 0) (thread-yield!))
                                     (lp ep (fx+ iter 1))))))))))
                     '(1 2 3 4)))
               (writer-rollout
                (spawn
                  (lambda ()
                    (with-catch
                      (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                      (lambda ()
                        (let lp ((i 0))
                          (when (fx< i 8)
                            (let* ((cur-ep (epoch-handle-epoch-id (epoch-store-current store)))
                                   (sha (string-append "sha-roll-" (number->string i)))
                                   (env (make-candidate-envelope sha 'policy 'managed-logic #t 1 1 prod '(1))))
                              (admit-candidate-envelope! store env root cur-ep #t #f))
                            (lp (fx+ i 1)))))))))
               (writer-fault
                (spawn
                  (lambda ()
                    (with-catch
                      (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                      (lambda ()
                        (let lp ((i 0))
                          (when (fx< i 8)
                            (epoch-store-trip-fault! store)
                            (epoch-store-recreate-worker! store)
                            (lp (fx+ i 1))))))))))
          (thread-join! writer-rollout)
          (thread-join! writer-fault)
          (atomic-fxbox-set! done 1 (memory-order release))
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref errors (memory-order acquire)) => 0)
          (check (fx> (atomic-fxbox-ref reads (memory-order acquire)) 0) => #t)
          (check (epoch-store-healthy? store) => #t)
          ;; Exact-once actor adoption under matching epoch, rejecting replay and broken latch
          (let* ((cur (epoch-store-current store))
                 (cell (make-oneshot-cell))
                 (rep (make-epoch-reply 11 22 (epoch-handle-epoch-id cur) (epoch-handle-parser-rev cur) 'ok-payload)))
            (check (actor-epoch-adopt! store 11 22 cell rep #f) => '(adopted . ok-payload))
            (check (actor-epoch-adopt! store 11 22 cell rep #f) => '(rejected . oneshot-unavailable))))))

    (test-case "Ascent-Live: injective length-prefixed EDB keys block delimiter collisions"
      (c4-ascent-memo-reset!)
      ;; Two distinct graphs that would collide under unprefixed comma/colon delimiters:
      ;; Graph A: node "x" has ONE parent "b,c" (no cycle)
      ;; Graph B: node "x" has TWO parents "b" and "c" where "c" has parent "x" (cycle!)
      (let ((tbl-a (make-hash-table))
            (tbl-b (make-hash-table)))
        (hash-put! tbl-a "x" (%mk-live-nd 3 #f '("b,c") '() #f))
        (hash-put! tbl-a "b,c" (%mk-live-nd 0 #t '() '() #f))
        (hash-put! tbl-b "x" (%mk-live-nd 3 #f '("b" "c") '() #f))
        (hash-put! tbl-b "b" (%mk-live-nd 0 #t '() '() #f))
        (hash-put! tbl-b "c" (%mk-live-nd 3 #f '("x") '() #f))
        (let ((res-a (%analyze-live tbl-a '("x" "b,c") '() 0 '()))
              (res-b (%analyze-live tbl-b '("x" "b" "c") '() 0 '())))
          (check (c4-ascent-analysis-cycle-nodes res-a) => '())
          (check (equal? (c4-ascent-analysis-cycle-nodes res-b) '("c" "x")) => #t))))

    (test-case "Ascent-Live: bounded single-entry FIFO eviction (no 64-entry wipe cliff) & 6-actor reset storm"
      (c4-ascent-memo-reset!)
      (def (make-indexed-graph idx)
        (let ((tbl (make-hash-table))
              (nid (string-append "k-" (number->string idx))))
          (hash-put! tbl "s0" (%mk-live-nd 0 #t '() '() #f))
          (hash-put! tbl nid (%mk-live-nd 3 #f '("s0") '() #f))
          (values tbl (list "s0" nid))))
      ;; Populate exactly 64 entries [0..63], then insert entry #64 (evicts ONLY #0!)
      (let lp ((i 0))
        (when (fx< i 65)
          (let-values (((tbl emit) (make-indexed-graph i)))
            (%analyze-live tbl emit '() 0 '()))
          (lp (fx+ i 1))))
      ;; Entry #63 MUST still be a warm wait-free memo hit (proves no 64-entry full wipe!)
      (let* ((before-hits (hash-ref (c4-ascent-memo-stats) "memo_hits")))
        (let-values (((tbl63 emit63) (make-indexed-graph 63)))
          (%analyze-live tbl63 emit63 '() 0 '()))
        (let ((after-hits (hash-ref (c4-ascent-memo-stats) "memo_hits")))
          (check (fx= (fx- after-hits before-hits) 1) => #t)))
      ;; 6-actor concurrent analysis + reset storm
      (let* ((errors (make-atomic-fxbox 0))
             (actors
              (map (lambda (aid)
                     (spawn
                       (lambda ()
                         (with-catch
                           (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                           (lambda ()
                             (let lp ((k 0))
                               (when (fx< k 6)
                                 (when (and (fx= aid 0) (fx= (fxmodulo k 3) 0))
                                   (c4-ascent-memo-reset!))
                                 (let-values (((tbl emit) (make-indexed-graph (fx+ (fx* aid 20) k))))
                                   (let ((ans (%analyze-live tbl emit '() 0 '())))
                                     (unless (and (c4-ascent-analysis? ans)
                                                  (null? (c4-ascent-analysis-cycle-nodes ans)))
                                       (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))))
                                 (lp (fx+ k 1)))))))))
                   '(0 1 2 3 4 5))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref errors (memory-order acquire)) => 0)))

    (test-case "Stratum-Graph-KV: transitive dead-override, dep-cycle detection & fail-closed graph bounds"
      ;; Fail-closed bounds
      (check (%raises? (lambda () (create-c4-ctx-graph '((max-dead-ratio . 0.0))))) => #t)
      (check (%raises? (lambda () (create-c4-ctx-graph '((max-dead-ratio . 1.5))))) => #t)
      (check (%raises? (lambda () (create-c4-ctx-graph '((max-dead-ratio . +nan.0))))) => #t)
      (let ((g (create-c4-ctx-graph '((wire-format . compact-canonical)))))
        (check (%raises? (lambda () (c4-graph-add-node! g 'bad -1 0 #t '() '() '() #f))) => #t)
        (check (%raises? (lambda () (c4-graph-add-node! g 'bad 1 -1 #t '() '() '() #f))) => #t)
        (check (%raises? (lambda () (c4-graph-add-node! g 'self 1 3 #f '() '() '() 'self))) => #t)
        (c4-graph-add-node! g 'sink 1 0 #t '() '() '(kv (role . sys)) #f)
        (c4-graph-add-node! g 'v1 1 3 #f '(sink) '() '(kv (v . 1)) #f)
        (check (%raises? (lambda () (c4-graph-override-node! g 'v1 'v1 2 '(sink) '(kv (v . 2))))) => #t)
        ;; 3-hop transitive supersedes v3 -> v2 -> v1 with v2 absent from active view!
        (c4-graph-override-node! g 'v2 'v1 2 '(v1) '(kv (v . 2)))
        (c4-graph-override-node! g 'v3 'v2 3 '(v2) '(kv (v . 3)))
        (let ((rep (c4-graph-analyze-relations g '() '((view-main sink v1 v3)) '())))
          (check (and (member 'v1 (c4-relational-report-dead-overrides rep)) #t) => #t))
        ;; Dep-edge cycle detection in `relations.ss`
        (c4-graph-add-node! g 'da 1 3 #f '(sink) '(db) '(kv (d . a)) #f)
        (c4-graph-add-node! g 'db 1 3 #f '(sink) '(da) '(kv (d . b)) #f)
        (let ((rep2 (c4-graph-analyze-relations g '() '((view-cyc sink da db)) '())))
          (check (and (member 'da (c4-relational-report-cycle-nodes rep2))
                      (member 'db (c4-relational-report-cycle-nodes rep2)) #t) => #t))
        ;; Non-finite costs fail closed to 0.20 in `c4-optimal-rebase-threshold`
        (check (c4-optimal-rebase-threshold +nan.0 1.0 100 10) => 0.20)
        (check (c4-optimal-rebase-threshold +inf.0 1.0 100 10) => 0.20)))

    (test-case "Ascent-Scheduler: 6-actor concurrent owned-mutex update + wait-free snapshot query storm"
      (let* ((sched (create-ascent-scheduler))
             (done (make-atomic-fxbox 0))
             (errors (make-atomic-fxbox 0))
             (queries (make-atomic-fxbox 0)))
        (scheduler-update!
          sched
          '((cont_status . ((1 0) (2 0)))
            (branch_fact_dep . ((1 500) (2 600)))
            (fact_invalidated . ((500)))))
        (let* ((readers
                (map (lambda (_r)
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                             (lambda ()
                               (let lp ((iter 0))
                                 (when (and (fx= (atomic-fxbox-ref done (memory-order acquire)) 0)
                                            (fx< iter 400))
                                   (let ((plan (scheduler-query-plan sched))
                                         (wf   (scheduler-query-wave-formation sched))
                                         (inv  (scheduler-query-invalidated sched 500)))
                                     (unless (and (assq 'runnable plan)
                                                  (assq 'admissible wf)
                                                  (list? inv))
                                       (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release))))
                                   (atomic-fxbox-fetch-add! queries 1 (memory-order relaxed))
                                   (thread-yield!)
                                   (lp (fx+ iter 1)))))))))
                     '(1 2 3 4)))
               (writers
                (map (lambda (wid)
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                             (lambda ()
                               (let lp ((t 0))
                                 (when (fx< t 8)
                                   (scheduler-update!
                                     sched
                                     `((cont_status . ((1 0) (2 ,(fxmodulo (fx+ t wid) 2))))
                                       (cont_sla_slack . ((1 500) (2 80)))
                                       (cont_overlap . ((1 1) (2 1)))
                                       (branch_fact_dep . ((1 500) (2 600)))
                                       (fact_invalidated . ((500)))))
                                   (lp (fx+ t 1)))))))))
                     '(0 1))))
          (for-each thread-join! writers)
          (atomic-fxbox-set! done 1 (memory-order release))
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref errors (memory-order acquire)) => 0)
          (check (fx> (atomic-fxbox-ref queries (memory-order acquire)) 0) => #t))))

    (test-case "Extension-Registry: 6-actor cached Ascent admissibility storm & zero-leak closed-loop plan"
      (let* ((errors (make-atomic-fxbox 0))
             (r-single (make-regime-context 'single 1 1 #f 0 4096))
             (r-batch  (make-regime-context 'batch  16 1 #f 0 4096))
             (r-det    (make-regime-context 'det    16 1 #t 0 4096))
             (actors
              (map (lambda (aid)
                     (spawn
                       (lambda ()
                         (with-catch
                           (lambda (_e) (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release)))
                           (lambda ()
                             (let lp ((k 0))
                               (when (fx< k 6)
                                 (let* ((reg (case (fxmodulo (fx+ aid k) 3)
                                               ((0) r-single)
                                               ((1) r-batch)
                                               (else r-det)))
                                        (sel (car (select-admissible-kernel reg)))
                                        (exp (case (fxmodulo (fx+ aid k) 3)
                                               ((0) 'ext.gemv.low-latency-single)
                                               ((1) 'ext.gemm.amx-coalesced)
                                               (else 'ext.gemm.deterministic-fixed-tile))))
                                   (unless (eq? sel exp)
                                     (atomic-fxbox-fetch-add! errors 1 (memory-order acquire-release))))
                                 (lp (fx+ k 1)))))))))
                   '(0 1 2 3 4 5))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref errors (memory-order acquire)) => 0)
        ;; Closed-loop C11 execution still yields 0 leaked EMMU blocks across all 3 regimes
        (let ((rep (run-compiler-to-c11-closed-loop)))
          (check (closed-loop-report-zero-leak? rep) => #t))))))
