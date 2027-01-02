;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/epistemic-memory-evolution.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution)

(include "conformance-funflow-runner.ss")

(def (%make-mem-index)
  (let* ((n-open1 (make-epistemic-org-node
                    "bug-1" #f "sub-1" 1 1 "Open Issue 1" '("bug")
                    '(("ORG_TODO_TYPE" . "todo")) '() '() '() #t
                    +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "t1" 100 50 25 '()))
         (n-open2 (make-epistemic-org-node
                    "bug-2" #f "sub-1" 1 1 "Open Issue 2" '("bug")
                    '(("ORG_TODO_TYPE" . "todo")) '() '() '() #t
                    +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "t1" 100 50 25 '()))
         (n-fix   (make-epistemic-org-node
                    "fix-1" #f "sub-1" 1 1 "Fix 1" '("fix")
                    '(("ORG_TODO_TYPE" . "todo") ("RESOLVES" . "bug-1")) '() '() '() #t
                    +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 2 "t1" 100 50 25 '()))
         (nodes   (list n-open1 n-open2 n-fix))
         (ht      (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes '() ht))))

(def (%make-receipt grounded retired stale preserved low-auth unwit)
  (make-memory-revision-receipt
    10 10 (length grounded) '() stale preserved retired grounded '() '()
    low-auth unwit 1 (make-hash-table)))

(.def (ReasoningEvolutionEpistemicMemoryEvolutionSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-epistemic-memory-evolution-safety"
  source-path:          "reasoning/evolution/epistemic-memory-evolution.ss"
  boundary-probe-id:    "reasoning-evolution-epistemic-memory-evolution-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-epistemic-memory-evolution-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing across all 4 prototypes
    (cf-assert-true! "sealed" (epistemic-memory-evolution-sealed?))
    (cf-assert-true! "facade" (object? EpistemicMemoryEvolutionContract.))
    (cf-assert-true! "zero-e" (.@ EpistemicMemoryEvolutionContract. zero-eval?))

    ;; 2. Theorem ME-4b Purity Guard truth table (0-ULP ^ stale=0 ^ unverified=0)
    (cf-assert-true!  "pg-ok"   (epistemic-memory-purity-guard-allows? #t 0 0))
    (cf-assert-false! "pg-ulp"  (epistemic-memory-purity-guard-allows? #f 0 0))
    (cf-assert-false! "pg-st"   (epistemic-memory-purity-guard-allows? #t 1 0))
    (cf-assert-false! "pg-unv"  (epistemic-memory-purity-guard-allows? #t 0 1))

    ;; 3. Direct POO guard & mutator evaluation via `.allow?` & `.propose`
    (let* ((w-ok  (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 1048576) 0 #t))
           (w-pr  (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 1048576) 1 #t))
           (w-bad (make-overclock-telemetry-window 100 0 0 0 0 0 (* 8 1048576) 0 #f))
           (allow-fn   (.@ EpistemicMemoryPurityGuard. .allow?))
           (propose-fn (.@ EpistemicMemoryRectificationMutator. .propose))
           (em-ok   (hash (stale-leak-in-gpu-kv 0) (unverified-fix-accepted 0) (transitive-stale-healed 2)))
           (em-leak (hash (stale-leak-in-gpu-kv 1) (unverified-fix-accepted 0) (transitive-stale-healed 2)))
           (em-0h   (hash (stale-leak-in-gpu-kv 0) (unverified-fix-accepted 0) (transitive-stale-healed 0)))
           (props   '()))
      (cf-assert-true!  "g-ok"   (allow-fn w-ok 100 em-ok))
      (cf-assert-false! "g-leak" (allow-fn w-ok 100 em-leak))
      (cf-assert-false! "g-badu" (allow-fn w-bad 100 em-ok))
      (cf-assert-true!  "g-nonh" (allow-fn w-ok 100 #f))
      (propose-fn OverclockStrategyCandidate. w-ok 1024 1 em-ok
                  (lambda (nm _lw _cd _res tok _ha) (set! props (cons (cons nm tok) props))))
      (cf-assert-eq! "prop-1" (length props) 1)
      ;; Must NOT propose under host pressure, stale leak, zero healed, or non-0-ULP
      (propose-fn OverclockStrategyCandidate. w-pr 1024 1 em-ok
                  (lambda (nm _lw _cd _res tok _ha) (set! props (cons (cons nm tok) props))))
      (propose-fn OverclockStrategyCandidate. w-ok 1024 1 em-leak
                  (lambda (nm _lw _cd _res tok _ha) (set! props (cons (cons nm tok) props))))
      (propose-fn OverclockStrategyCandidate. w-ok 1024 1 em-0h
                  (lambda (nm _lw _cd _res tok _ha) (set! props (cons (cons nm tok) props))))
      (propose-fn OverclockStrategyCandidate. w-bad 1024 1 em-ok
                  (lambda (nm _lw _cd _res tok _ha) (set! props (cons (cons nm tok) props))))
      (cf-assert-eq! "prop-still-1" (length props) 1))

    ;; 4. Closed-loop controller recording: peak=2 -> healed=1 (monotone reduction=1),
    ;;    single-retired fast-path, multi-retired hash path, and stale-leak detection
    (let* ((idx ( %make-mem-index))
           (st  (make-epistemic-memory-evolution-controller)))
      ;; Gen 1: 2 open bugs grounded, empty retired cut (zero-alloc fast path)
      (let-values (((obs1 snap1)
                    (epistemic-memory-evolution-record-revision!
                      st idx (%make-receipt '("bug-1" "bug-2" "fix-1") '() '() '() 1 2)
                      event-kind: 'user-rectification
                      active-cut-ids: '("bug-1" "bug-2"))))
        (cf-assert-eq!   "g1-gen"  (memory-evolution-observation-generation obs1) 1)
        (cf-assert-eq!   "g1-bur"  (memory-evolution-observation-active-entropy-burden obs1) 2)
        (cf-assert-eq!   "g1-leak" (memory-evolution-observation-stale-leak-in-gpu-kv obs1) 0)
        (cf-assert-eq!   "g1-rect" (memory-evolution-snapshot-total-rectifications snap1) 1)
        (cf-assert-true! "g1-mono" (epistemic-memory-anti-entropy-monotone? snap1)))

      ;; Gen 2: upstream fix heals bug-1 (single-retired fast path, zero leak)
      (let-values (((obs2 snap2)
                    (epistemic-memory-evolution-record-revision!
                      st idx (%make-receipt '("bug-2" "fix-1") '("bug-1") '("bug-1") '("bug-2") 0 0)
                      event-kind: 'upstream-fix-heal
                      active-cut-ids: '("bug-2" "fix-1"))))
        (cf-assert-eq!   "g2-gen"  (memory-evolution-observation-generation obs2) 2)
        (cf-assert-eq!   "g2-bur"  (memory-evolution-observation-active-entropy-burden obs2) 1)
        (cf-assert-eq!   "g2-red"  (memory-evolution-snapshot-anti-entropy-reduction snap2) 1)
        (cf-assert-eq!   "g2-ufix" (memory-evolution-snapshot-total-upstream-fixes snap2) 1)
        (cf-assert-true! "g2-mono" (epistemic-memory-anti-entropy-monotone? snap2)))

      ;; Gen 3: multi-retired hash path WITH simulated leak -> purity guard flips #f!
      (let-values (((obs3 snap3)
                    (epistemic-memory-evolution-record-revision!
                      st idx (%make-receipt '("fix-1") '("bug-1" "bug-2") '("bug-2") '() 0 0)
                      event-kind: 'audit-query
                      active-cut-ids: '("bug-1" "fix-1"))))
        (cf-assert-eq!    "g3-leak" (memory-evolution-observation-stale-leak-in-gpu-kv obs3) 1)
        (cf-assert-false! "g3-pg"   (memory-evolution-observation-purity-guard-passed? obs3))
        (cf-assert-false! "g3-mono" (epistemic-memory-anti-entropy-monotone? snap3)))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-seal" (epistemic-memory-evolution-sealed?))
    (cf-assert-true!  "p8-ok"   (epistemic-memory-purity-guard-allows? #t 0 0))
    (cf-assert-false! "p8-bad"  (epistemic-memory-purity-guard-allows? #t 1 0)))

  check-state!:
  (lambda (st tag)
    (let ((peak   (cf-st-get st "peakEntropy" 6))
          (act    (cf-st-get st "activeEntropy" 6))
          (stale  (cf-st-get st "staleLeakInGpuKv" 1))
          (unv    (cf-st-get st "unverifiedFixAccepted" 1))
          (pg     (cf-st-get st "purityGuardPassed" #f))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-eq!    (string-append tag ":stale")  stale 0)
      (cf-assert-eq!    (string-append tag ":unv")    unv 0)
      (cf-assert-true!  (string-append tag ":act-lo") (and (fixnum? act) (fx>= act 0)))
      (cf-assert-true!  (string-append tag ":act-le") (fx<= act peak))
      (cf-assert-true!  (string-append tag ":pg")     pg)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (cf-assert-true!  (string-append tag ":live-p") (epistemic-memory-purity-guard-allows? #t stale unv))
      (let ((snap (make-memory-evolution-snapshot
                    1 0 0 0 0 0 0 act peak (fx- peak act) stale unv pg #f)))
        (cf-assert-true! (string-append tag ":live-m") (epistemic-memory-anti-entropy-monotone? snap))))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionEpistemicMemoryEvolutionSafetySpec. args))
