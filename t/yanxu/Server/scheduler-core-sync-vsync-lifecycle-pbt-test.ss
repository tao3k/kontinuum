;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.SchedulerCoreSyncVsyncLifecyclePbt
;;; Feature:   Declarative `Std.Testing` verification suite (PBT + O(1)
;;;            complexity + hot-path benchmark + tracked CLOS-MOP & pipeline
;;;            audit) for modular `Server.scheduler-plane` native
;;;            `:std/sync/mutex-guard` queue sync, unwind-guaranteed
;;;            `:std/sync/completion` waiter posting, rollback-safe 4D credit
;;;            admission, decode bounds firewall, and unified 120Hz VSync
;;;            micro-quantum admission across plain and general lanes.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        :std/sync/completion
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core)

(export scheduler-core-sync-vsync-lifecycle-spec-test
        scheduler-core-sync-vsync-lifecycle-pbt-test)

(def (make-pure-scheduler-server-state)
  (make-server-state
    "pure-sched-test" #f #f (vector) #f #f #f #f (radix-create 'pure-sched-arena 8)
    8 4096 32 4096 16 128
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'test-sched-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "pure-scheme" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (make-pure-scheduler-req (rid : :string) (plen : :fixnum := 8))
  (make-gen-req
    rid (make-vector (fxmax 1 plen) 7) plen 98765 "1:0:1:8"
    16 #f '() #f '() #f #f #f 1 0 #f #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 plen '() #f 0 #f #f 0.0 0 0 '() #f
    6 4 1500 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) #f '() 0
    #f #f '() #f
    (default-kv-scope "1:0:1:8") ""
    0 #f #f #f))

(define-algorithm-spec SchedulerCoreSyncVsyncLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: SchedulerCoreEngine.)
  (feature: 'scheduler-core-sync-vsync-lifecycle)

  (properties
    (property "vsync-slice-estimator-always-within-pareto-envelope" (spec)
      (trials: 80)
      (seed: 601)
      ((wlen     (gen-fixnum-range -4 64))
       (dense-n  (gen-fixnum-range 0 1))
       (pf-n     (gen-fixnum-range 0 1)))
      (let* ((dense? (fx= dense-n 1))
             (pf?    (fx= pf-n 1))
             (slice  (scheduler-estimate-wave-slice-us wlen dense? pf?)))
        (and (fx>= slice 800)
             (fx<= slice 1500))))

    (property "decode-step-bounds-firewall-exact-predicate" (spec)
      (trials: 80)
      (seed: 602)
      ((plen      (gen-fixnum-range -2 16))
       (pvec-len  (gen-fixnum-range 0 16))
       (pos       (gen-fixnum-range -2 68))
       (max-seq   (gen-fixnum-range 1 64))
       (in-tok    (gen-fixnum-range -2 132))
       (vocab-sz  (gen-fixnum-range 1 128)))
      (let ((actual (scheduler-decode-step-bounds-valid? plen pvec-len pos max-seq in-tok vocab-sz))
            (expect (and (fx> plen 0)
                         (fx<= plen pvec-len)
                         (fx>= pos 0)
                         (fx< pos max-seq)
                         (fx>= in-tok 0)
                         (fx< in-tok vocab-sz))))
        (eq? actual expect)))

    (property "unified-vsync-gate-respects-frame-budget-on-both-lanes" (spec)
      (trials: 30)
      (seed: 603)
      ((wlen    (gen-fixnum-range 1 32))
       (plain-n (gen-fixnum-range 0 1)))
      (let ((g (vsync-pre-wave-guard-create))
            (plain? (fx= plain-n 1))
            (used 0))
        (vsync-pre-wave-begin-frame! g 1 0)
        (let lp ((k 0) (ok-all? #t))
          (if (fx>= k 6)
            (and ok-all?
                 (fx<= used 4000)
                 (fx>= (vsync-pre-wave-ui-headroom-us g) 4333))
            (let-values (((ok? gr _yld _na)
                          (scheduler-vsync-admit-wave! wlen (not plain?) #f plain? g)))
              (when ok? (set! used (fx+ used gr)))
              (lp (fx+ k 1)
                  (and ok-all?
                       (if ok? (and (fx>= gr 800) (fx<= gr 1500)) (fx= gr 0)))))))))

    (property "release-waiters-always-posted-even-on-sweep-fault" (spec)
      (trials: 20)
      (seed: 604)
      ((n-wait (gen-fixnum-range 1 5)))
      (let* ((st (make-pure-scheduler-server-state))
             (comps (let mk ((i 0) (acc '()))
                      (if (fx>= i n-wait) acc (mk (fx+ i 1) (cons (make-completion 'pbt-wait) acc)))))
             (caught? #f))
        (with-catch
          (lambda (_e) (set! caught? #t))
          (lambda ()
            (scheduler-complete-release-waiters!
              st comps
              (lambda () (error "injected-sweep-fault")))))
        (and caught?
             (andmap (lambda (c) (and (completion-ready? c) (eq? (completion-wait! c) #t)))
                     comps))))

    (property "credit-admission-rolls-back-cleanly-on-single-flight-fault" (spec)
      (trials: 24)
      (seed: 605)
      ((seq-id  (gen-fixnum-range 1 500))
       (fault-n (gen-fixnum-range 0 1)))
      (let* ((st (make-pure-scheduler-server-state))
             (_lg (server-credit-ensure! st))
             (req (make-pure-scheduler-req (string-append "pbt-cred-" (number->string seq-id)) 16))
             (fault? (fx= fault-n 1))
             (fin-reason #f))
        (let-values (((ok? rolled?)
                      (scheduler-admit-single-req-with-credit!
                        st req
                        (lambda (_s _r)
                          (when fault? (error "injected-single-flight-fault")))
                        (lambda (_s _r rsn) (set! fin-reason rsn)))))
          (when ok?
            (server-credit-release-req! st (gen-req-id req)))
          (and (server-credit-conserved? st)
               (if fault?
                 (and (not ok?) rolled? (eq? fin-reason 'oom))
                 (and ok? (not rolled?) (not fin-reason))))))))

  (complexity
    (law "slice-estimator-and-bounds-firewall-are-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n) n)
      (op: (n _sz)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (let ((s (scheduler-estimate-wave-slice-us (fxand n 31) #t #f))
                  (b (scheduler-decode-step-bounds-valid? 16 16 (fxand n 15) 4096 42 32000)))
              (lp (fx+ i 1) (fx+ acc s (if b 1 0)))))))))

  (benchmarks
    (benchmark "scheduler-wave-guards-hot-path" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (setup: () 16)
      (op: (wlen)
        (let ((s (scheduler-estimate-wave-slice-us wlen #t #t))
              (b (scheduler-decode-step-bounds-valid? 16 16 15 4096 1024 32000)))
          (fx+ s (if b 1 0)))))))

(define-algorithm-test-suite scheduler-core-sync-vsync-lifecycle-spec-test
  "Server.scheduler-plane Native Mutex-Guard & VSync Lifecycle Spec"
  SchedulerCoreSyncVsyncLifecycleSpec.)

(def scheduler-core-sync-vsync-lifecycle-pbt-test
  (test-suite "Server.scheduler-plane modular native std/sync & VSync lifecycle suite"
    (test-case "Tracked CLOS-MOP, Std.Telemetry, Std.Pipelines & abnormal teardown drain"
      (check (engine-contract-admissible?
               SchedulerCoreEngine.
               '((wlen . 16) (need-dense . #t) (overlapped-pf . #f)
                 (decode-bounds . (16 16 15 4096 42 32000))))
             => #t)
      (check (engine-contract-admissible?
               SchedulerCoreEngine.
               '((wlen . 16) (decode-bounds . (0 16 0 4096 42 32000))))
             => #f)
      (let ((caps (engine-capabilities SchedulerCoreEngine.)))
        (check (and (memq 'native-mutex-guard-queue-sync caps) #t) => #t)
        (check (and (memq 'unwind-guaranteed-completion-waiters caps) #t) => #t)
        (check (and (memq 'credit-conserved-admission-rollback caps) #t) => #t)
        (check (and (memq 'unified-plain-and-general-vsync-admission caps) #t) => #t))
      (let ((sp-pb (engine-specialize SchedulerCoreEngine. EpistemicServingRegime.))
            (sp-cn (engine-specialize SchedulerCoreEngine. ColdNoveltyServingRegime.)))
        (check (cdr (assq 'vsync-max-slice-us sp-pb)) => 1500)
        (check (cdr (assq 'plain-lane-vsync-gated? sp-pb)) => #t)
        (check (cdr (assq 'native-sync-convergence? sp-cn)) => #t))
      ;; Pipeline composition checks
      (let ((out-ok (.call SchedulerDispatchPipeline. run
                      '((wlen . 8) (need-dense . #t) (overlapped-pf . #f)
                        (decode-bounds . (8 8 7 4096 10 32000))))))
        (check (pipeline-outcome-status out-ok) => 'completed)
        (let ((val (pipeline-outcome-value out-ok)))
          (check (cdr (assq 'bounds-checked val)) => #t)
          (check (and (fx>= (cdr (assq 'vsync-slice-us val)) 800)
                      (fx<= (cdr (assq 'vsync-slice-us val)) 1500))
                 => #t)))
      (let ((out-bad (.call SchedulerDispatchPipeline. run
                       '((wlen . 8) (decode-bounds . (0 8 0 4096 10 32000))))))
        (check (pipeline-outcome-status out-bad) => 'rejected))
      ;; Abnormal teardown drain posts remaining release-waiter completions
      (let* ((st (make-pure-scheduler-server-state))
             (c1 (make-completion 'teardown-c1))
             (c2 (make-completion 'teardown-c2)))
        (using (s st :- server-state)
          (set! s.pending-release-waiters (list c1 c2)))
        (scheduler-drain-pending-on-teardown! st '())
        (check (completion-ready? c1) => #t)
        (check (completion-ready? c2) => #t)
        (check (eq? (completion-wait! c1) #t) => #t)
        (check (eq? (completion-wait! c2) #t) => #t))
      ;; Telemetry collector returns wait-free metrics hash
      (let ((snap ((.@ SchedulerCoreTelemetryCollector. collect))))
        (check (hash-table? snap) => #t)
        (check (list? (hash-get snap "ingress_guards")) => #t)
        (check (list? (hash-get snap "wave_vsync")) => #t)))))
