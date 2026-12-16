;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure FunFlow + `Std.Testing` Conformance Specification & DAG Planner
;;; (`std/testing/conformance-funflow.ss`).
;;;
;;; Physical-world decoupled (zero file I/O, zero console I/O, zero process exit,
;;; zero raw thread spawns): composes
;;;   1. `:tao3k/agentic-ai-lab/modules/funflow/durable-dag` (`PureCAS.`,
;;;      `ParallelFrontierStrategy.`, `funflow-dag-node`, `funflow-dag-build`,
;;;      `funflow-resume-plan`, `funflow-canonical-sha256`) for Tarjan-verified
;;;      staged conformance DAG construction and frontier-driven execution.
;;;   2. `:tao3k/kontinuum/std/testing/property-bench` deterministic seeded PBT
;;;      generators (`SeedRng`, `PropertyEntry`, `run-property-entry`).
;;;   3. Injected runner callbacks (`read-doc!`, `emit-probe!`, `emit-line!`,
;;;      `run-parallel!`, `on-attack-rejected!`) wired at the `t/conformance/`
;;;      harness boundary.

(import :std/sync/atomic
        :std/list/walist
        (only-in :std/encoding/json/util json->alist)
        (only-in :clan/poo/object .def .o .@ .ref .slot? object? force-object)
        :tao3k/kontinuum/std/testing/property-bench
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-resume-plan
                 funflow-canonical-sha256))

(export
  ;; Re-exported deterministic PBT primitives from `std/testing/property-bench`
  make-property-entry
  cf-property
  gen-fixnum-range
  gen-flonum-range
  gen-bool
  gen-one-of
  gen-list-of
  gen-u8vector
  gen-s32vector
  ;; ITF JSON & assertion helpers
  cf-jref
  cf-jint
  cf-jlist
  cf-jbool
  cf-assert-true!
  cf-assert-false!
  cf-assert-eq!
  cf-rejects-error?
  conformance-funflow-caught-count
  reset-conformance-funflow-caught-count!
  ;; POO prototype & pure FunFlow conformance drivers
  ConformanceFunflowSpec.
  conformance-funflow-spec-timeouts
  build-conformance-funflow-dag
  run-conformance-funflow-plan!
  run-conformance-attack-funflow-plan!)

(def *conformance-funflow-caught-count* (make-atomic-fxbox 0))

(def (conformance-funflow-caught-count) => :fixnum
  (atomic-fxbox-ref *conformance-funflow-caught-count* (memory-order acquire)))

(def (reset-conformance-funflow-caught-count!) => :void
  (atomic-fxbox-set! *conformance-funflow-caught-count* 0 (memory-order release))
  (void))

(def (%record-caught-rejection! _e) => :boolean
  (atomic-fxbox-fetch-add! *conformance-funflow-caught-count* 1 (memory-order relaxed))
  #t)

;;; ---------------------------------------------------------------------------
;;; 1. ITF JSON Extraction & Fail-Closed Assertion Helpers
;;; ---------------------------------------------------------------------------

(def (cf-jref obj key)
  (cond
    ((hash-table? obj) (hash-get obj key))
    ((WAList? obj)
     (let ((p (assoc key (json->alist obj))))
       (if p (cdr p) #f)))
    ((pair? obj)
     (let ((p (assoc key obj)))
       (if p (cdr p) #f)))
    (else #f)))

(def (cf-jint v)
  (cond
    ((integer? v) (inexact->exact v))
    ((string? v) (or (string->number v) 0))
    ((or (hash-table? v) (WAList? v) (pair? v))
     (let ((bi (cf-jref v "#bigint")))
       (cond
         ((string? bi) (or (string->number bi) 0))
         ((integer? bi) (inexact->exact bi))
         (else 0))))
    (else 0)))

(def (cf-jlist v)
  (cond
    ((vector? v) (vector->list v))
    ((list? v) v)
    (else '())))

(def (cf-jbool v) => :boolean
  (if (eq? v #t) #t #f))

(def (cf-assert-true! (label : :string) v) => :void
  (unless v
    (error (string-append "conformance assertion failed: " label) v))
  (void))

(def (cf-assert-false! (label : :string) v) => :void
  (when v
    (error (string-append "conformance assertion failed (expected #f): " label) v))
  (void))

(def (cf-assert-eq! (label : :string) a b) => :void
  (unless (equal? a b)
    (error (string-append "conformance assertion failed: " label) a b))
  (void))

(def (cf-rejects-error? (thunk : :procedure)) => :boolean
  (if (with-catch %record-caught-rejection! (lambda () (thunk) #f)) #t #f))

(def (cf-property name gen pred trials: (trials 30) seed: (seed 29000))
  (make-property-entry name trials seed '(x) (list gen) pred))

;;; ---------------------------------------------------------------------------
;;; 2. POO-Extensible `ConformanceFunflowSpec.` Prototype
;;; ---------------------------------------------------------------------------

(.def (ConformanceFunflowSpec. self [])
  target-name:          "unspecified-conformance-target"
  source-path:          "unspecified-source.ss"
  boundary-probe-id:    ""
  concurrency-probe-id: ""
  attack-probe-id:      ""
  worker-threads:       8
  worker-iters:         12
  stage-timeout-sec:    30
  plan-timeout-sec:     90
  replay-state!:        (lambda (_st) (void))
  boundary-check!:      (lambda () (void))
  properties:           '()
  worker-setup:         (lambda () #f)
  worker-step!:         (lambda (_ctx _tid _iter) (void))
  worker-teardown!:     (lambda (_ctx) (void))
  attack-check!:        (lambda (_final-st _doc) (void)))

(force-object ConformanceFunflowSpec.)

(def (conformance-funflow-spec-timeouts spec)
  (unless (object? spec)
    (error "conformance-funflow-spec-timeouts: expected POO ConformanceFunflowSpec object" spec))
  (values (.@ spec target-name)
          (fxmax 1 (.@ spec stage-timeout-sec))
          (fxmax 1 (.@ spec plan-timeout-sec))))

;;; ---------------------------------------------------------------------------
;;; 3. Pure FunFlow DAG Construction & Frontier Execution
;;; ---------------------------------------------------------------------------

(def (%make-stage-node (target : :string) (src : :string) (stage : :symbol) (needs : :list) (meta : :list))
  (let ((code-dig (funflow-canonical-sha256 (cons stage (cons target meta))))
        (in-dig   (funflow-canonical-sha256 (list target src stage meta))))
    (funflow-dag-node stage
                      needs: needs
                      source-cut: "kontinuum-conformance-funflow.v1"
                      step-code-digest: code-dig
                      env-digest: "std-testing-conformance.v1"
                      input-digest: in-dig
                      effect-class: PureCAS.)))

(def (build-conformance-funflow-dag spec (trace-paths '()))
  (unless (object? spec)
    (error "build-conformance-funflow-dag: expected POO ConformanceFunflowSpec object" spec))
  (let* ((target (.@ spec target-name))
         (src    (.@ spec source-path))
         (n-thr  (.@ spec worker-threads))
         (n-it   (.@ spec worker-iters))
         (n1 (%make-stage-node target src 'itf-replay '() (list (length trace-paths))))
         (n2 (%make-stage-node target src 'pbt-boundary '(itf-replay)
                               (list (length (.@ spec properties)) (.@ spec boundary-probe-id))))
         (n3 (%make-stage-node target src 'worker-concurrency '(pbt-boundary)
                               (list n-thr n-it (.@ spec concurrency-probe-id))))
         (strategy (.o (:: @ ParallelFrontierStrategy.)
                       name: 'kontinuum-conformance-frontier
                       max-concurrency: (fxmax 1 n-thr))))
    (values (funflow-dag-build (list n1 n2 n3) strategy: strategy) strategy)))

(def (%execute-funflow-dag! dag strategy stage-handlers
                              stage-timeout-sec: (stage-timeout-sec 30)
                              run-with-timeout!: (run-with-timeout! (lambda (_nid _sec thunk) (thunk))))
  (let* ((fp-table  (.ref dag 'fingerprints))
         (completed (make-hash-table-eq))
         (total     (length (.ref dag 'topological-order))))
    (let lp ((steps 0))
      (when (fx< (hash-length completed) total)
        (when (fx> steps (fx+ total 4))
          (error "conformance-funflow: DAG frontier stalled" (hash-length completed) total))
        (let* ((plan  (funflow-resume-plan dag completed-cas-table: completed strategy: strategy))
               (ready (append (.ref plan 'ready-frontier) (.ref plan 'deferred-frontier))))
          (when (null? ready)
            (error "conformance-funflow: empty frontier before DAG completion" (hash-length completed) total))
          (for-each
            (lambda (nid)
              (let ((handler (hash-get stage-handlers nid)))
                (unless (procedure? handler)
                  (error "conformance-funflow: missing handler for DAG stage" nid))
                (run-with-timeout! nid stage-timeout-sec handler)
                (let ((fp (cond
                            ((hash-table? fp-table) (hash-ref fp-table nid ""))
                            ((pair? fp-table)
                             (let ((p (assq nid fp-table))) (if p (cdr p) "")))
                            (else ""))))
                  (hash-put! completed nid fp))))
            ready)
          (lp (fx+ steps 1)))))
    (hash-length completed)))

(def (%run-pbt-properties! spec) => :void
  (let ((props (.@ spec properties)))
    (for-each
      (lambda (entry)
        (let ((rep (run-property-entry spec entry)))
          (unless (PropertyReport-passed? rep)
            (error "conformance-funflow: std/testing property failed"
                   (.@ spec target-name)
                   (PropertyReport-name rep)
                   (PropertyReport-failed-trial rep)
                   (PropertyReport-counterexample rep)))))
      props))
  (void))

(def (run-conformance-attack-funflow-plan! spec doc
                                           emit-probe!: emit-probe!
                                           on-attack-rejected!: on-attack-rejected!
                                           run-with-timeout!: (run-with-timeout! (lambda (_nid _sec thunk) (thunk))))
  (let* ((target   (.@ spec target-name))
         (src      (.@ spec source-path))
         (probe-id (.@ spec attack-probe-id))
         (s-tmo    (fxmax 1 (.@ spec stage-timeout-sec)))
         (steps    (cf-jlist (cf-jref doc "steps")))
         (_nonemp  (cf-assert-true! "attack-steps-nonempty" (pair? steps)))
         (final-st (cf-jref (car (reverse steps)) "state"))
         (node     (%make-stage-node target src 'attack-refute '() (list probe-id (length steps))))
         (strategy (.o (:: @ ParallelFrontierStrategy.)
                       name: 'kontinuum-conformance-attack-frontier
                       max-concurrency: 1))
         (dag      (funflow-dag-build (list node) strategy: strategy))
         (handlers (make-hash-table-eq)))
    (hash-put! handlers 'attack-refute
      (lambda ()
        (cf-assert-true! "attack-final-unsafe" (cf-jbool (cf-jref final-st "unsafeObserved")))
        ((.@ spec attack-check!) final-st doc)
        (when (fx> (string-length probe-id) 0)
          (emit-probe! "backward-refute" probe-id))))
    (%execute-funflow-dag! dag strategy handlers
                           stage-timeout-sec: s-tmo
                           run-with-timeout!: run-with-timeout!)
    (on-attack-rejected! target)))

(def (run-conformance-funflow-plan! spec trace-paths
                                    read-doc!: read-doc!
                                    emit-probe!: emit-probe!
                                    emit-ok!: emit-ok!
                                    run-parallel!: run-parallel!
                                    on-attack-rejected!: on-attack-rejected!
                                    run-with-timeout!: (run-with-timeout! (lambda (_nid _sec thunk) (thunk))))
  (let-values (((dag strategy) (build-conformance-funflow-dag spec trace-paths)))
    (let ((handlers (make-hash-table-eq))
          (target   (.@ spec target-name))
          (b-probe  (.@ spec boundary-probe-id))
          (c-probe  (.@ spec concurrency-probe-id))
          (s-tmo    (fxmax 1 (.@ spec stage-timeout-sec)))
          (replay!  (.@ spec replay-state!)))
      (hash-put! handlers 'itf-replay
        (lambda ()
          (for-each
            (lambda (path)
              (let ((doc (read-doc! path)))
                (if (equal? (cf-jref doc "schema") "leanpoo.attack-trace.v1")
                  (run-conformance-attack-funflow-plan!
                    spec doc
                    emit-probe!: emit-probe!
                    on-attack-rejected!: on-attack-rejected!
                    run-with-timeout!: run-with-timeout!)
                  (let ((states (cf-jlist (cf-jref doc "states"))))
                    (cf-assert-true! "itf-states-nonempty" (pair? states))
                    (for-each
                      (lambda (st)
                        (cf-assert-false! "itf-unsafe-observed" (cf-jbool (cf-jref st "unsafeObserved")))
                        (replay! st))
                      states)))))
            trace-paths)))
      (hash-put! handlers 'pbt-boundary
        (lambda ()
          ((.@ spec boundary-check!))
          (%run-pbt-properties! spec)
          (when (fx> (string-length b-probe) 0)
            (emit-probe! "boundary" b-probe))))
      (hash-put! handlers 'worker-concurrency
        (lambda ()
          (let* ((n-thr (fxmax 1 (.@ spec worker-threads)))
                 (n-it  (fxmax 1 (.@ spec worker-iters)))
                 (ctx   ((.@ spec worker-setup)))
                 (step! (.@ spec worker-step!)))
            (run-parallel! n-thr n-it (lambda (tid k) (step! ctx tid k)))
            ((.@ spec worker-teardown!) ctx))
          (when (fx> (string-length c-probe) 0)
            (emit-probe! "concurrency" c-probe))))
      (%execute-funflow-dag! dag strategy handlers
                             stage-timeout-sec: s-tmo
                             run-with-timeout!: run-with-timeout!)
      (emit-ok! target))))
