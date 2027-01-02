;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for `reasoning/temporal-causality/causal-abduction-loop.ss`:
;;;   1. `causal-world-clone` isolation & field preservation.
;;;   2. `causal-extract-minimal-unsat-core` deduplication & ordering.
;;;   3. `causal-solve-belief-worlds` empty-branch & multi-world Minimax Safe
;;;      Intersection Wave + Active Disambiguation Probes + rank-3 authority fence.
;;;   4. `causal-verify-abduced-action` UNSAT lattice, rpo-zero, audit-freeze,
;;;      egress-cap boundary, and hard-sat gating.
;;;   5. `causal-run-abduction-ping-pong` not-needed, oracle error / non-proposal /
;;;      unsafe exhaustion with round clamping, and round-2 certified breakthrough.
;;;   6. `causal-plan-render-cnl` all 4 branches + `derive-causal-abduction-loop` contract.

(import :std/test
        (only-in :clan/poo/object .@ .o)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop)

(export causal-abduction-loop-pure-pbt-test)

(def (%mk-base-world)
  (let ((w (create-causal-world '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze))))
    (causal-world-assert-fact! w 'db 'status 'healthy 0 100 'system-telemetry 'sensor)
    (causal-world-set-resource! w 'hsm-quorum 2 'system-telemetry)
    (causal-world-set-resource! w 'spare-nodes 1 'signed-policy)
    w))

(def (%mk-act id label preconds deltas min-post egress)
  (make-causal-action id label '() '() preconds deltas min-post egress '() 1.0))

(def causal-abduction-loop-pure-pbt-test
  (test-suite "causal-abduction-loop-pure-pbt-test"
    (test-case "causal-world-clone isolates cloned state from subsequent mutations"
      (let* ((w  (%mk-base-world))
             (c  (causal-world-clone w)))
        (causal-world-set-resource! c 'spare-nodes 9 'signed-policy)
        (causal-world-assert-fact! c 'cache 'state 'warm 0 50 'signed-policy 'clone-only)
        (check (causal-world-get-resource w 'spare-nodes 0) => 1)
        (check (causal-world-get-resource c 'spare-nodes 0) => 9)
        (check (causal-world-get-resource c 'hsm-quorum 0) => 2)
        (check (causal-world-lattice-status c) => (causal-world-lattice-status w))))

    (test-case "causal-extract-minimal-unsat-core deduplicates conflict reasons in order"
      (let* ((p-empty (make-causal-dag-plan 'certified-dag 1 10 '((a1)) '() '() '()))
             (p-dups  (make-causal-dag-plan
                        'unsat-conflict 1 10 '() '() '()
                        '((a1 "missing:wal-clean" "egress>cap")
                          (a2 "missing:wal-clean" "low:hsm-quorum"))))
             (c-empty (causal-extract-minimal-unsat-core p-empty))
             (c-dups  (causal-extract-minimal-unsat-core p-dups)))
        (check c-empty => '())
        (check c-dups => '("missing:wal-clean" "egress>cap" "low:hsm-quorum"))))

    (test-case "causal-solve-belief-worlds handles empty branches, minimax intersection, probes, and rank-3 fence"
      (let* ((w (%mk-base-world))
             (act-safe (%mk-act 'safe-check "Safe check"
                                '((fact= db status healthy)) '() '((hsm-quorum . 2)) 1.0))
             (act-div  (%mk-act 'failover "Failover"
                                '((fact= replica mode ready)) '((spare-nodes . -1)) '((spare-nodes . 0)) 2.0))
             (acts     (list act-safe act-div))
             ;; Empty branches -> base plan
             (rep-empty (causal-solve-belief-worlds w '() acts 10 10.0))
             ;; Two plausible worlds: b1 has replica ready, b2 has replica lagging;
             ;; b2 also attempts a rank-0 override of rank-3 `hsm-quorum` (must be ignored!)
             (b1 (make-belief-branch 'world-ready 0.7
                                     '((replica mode ready 0 100))
                                     '((spare-nodes . 2))))
             (b2 (make-belief-branch 'world-lag 0.3
                                     '((replica mode lagging 0 100))
                                     '((hsm-quorum . 0))))
             (rep (causal-solve-belief-worlds w (list b1 b2) acts 10 10.0))
             ;; Convergent worlds where all branches agree -> zero divergent, zero probes
             (rep-conv (causal-solve-belief-worlds w (list b1) (list act-safe) 10 10.0)))
        (check (belief-world-report-world-count rep-empty) => 1)
        (check (belief-world-report-divergent-actions rep-empty) => '())
        (check (belief-world-report-disambiguation-probes rep-empty) => '())
        (check (belief-world-report-world-count rep) => 2)
        (check (belief-world-report-minimax-safe-wave rep) => '(safe-check))
        (check (belief-world-report-divergent-actions rep) => '(failover))
        (check (fx>= (length (belief-world-report-disambiguation-probes rep)) 2) => #t)
        (check (belief-world-report-divergent-actions rep-conv) => '())
        (check (belief-world-report-disambiguation-probes rep-conv) => '())
        ;; Base world unchanged
        (check (causal-world-get-resource w 'hsm-quorum 0) => 2)))

    (test-case "causal-verify-abduced-action enforces lattice, rpo, audit, egress boundary, and hard-sat"
      (let* ((w (%mk-base-world))
             (w-unsat (causal-world-clone w))
             (_ (set! (causal-world-lattice-status w-unsat) 'unsat))
             (p-ok (make-abduced-proposal 'repair-ok "Safe repair" #t #t
                                          '((fact= db status healthy)) '((spare-nodes . 1))
                                          '((hsm-quorum . 2)) 10.0
                                          '(replica mode ready 0 100)))
             (p-rpo (make-abduced-proposal 'bad-rpo "Breaks RPO" #f #t
                                           '() '() '() 1.0 #f))
             (p-aud (make-abduced-proposal 'bad-aud "Breaks Audit" #t #f
                                           '() '() '() 1.0 #f))
             (p-egr (make-abduced-proposal 'bad-egr "Egress over cap" #t #t
                                           '() '() '() 10.5 #f))
             (p-pre (make-abduced-proposal 'bad-pre "Unsat precond" #t #t
                                           '((fact= missing-subj flag on)) '() '() 1.0 #f)))
        (let-values (((ok? act rs) (causal-verify-abduced-action w p-ok 10 10.0)))
          (check ok? => #t)
          (check (causal-action? act) => #t)
          (check rs => '()))
        (let-values (((ok? _a rs) (causal-verify-abduced-action w-unsat p-ok 10 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        (let-values (((ok? _a rs) (causal-verify-abduced-action w p-rpo 10 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        (let-values (((ok? _a rs) (causal-verify-abduced-action w p-aud 10 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        (let-values (((ok? _a rs) (causal-verify-abduced-action w p-egr 10 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        (let-values (((ok? _a rs) (causal-verify-abduced-action w p-pre 10 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))))

    (test-case "causal-run-abduction-ping-pong covers not-needed, exhaustion with clamping, and breakthrough"
      (let* ((w (%mk-base-world))
             (act-safe (%mk-act 'safe-check "Safe check"
                                '((fact= db status healthy)) '() '((hsm-quorum . 2)) 1.0))
             (act-blocked (%mk-act 'promote "Promote replica"
                                   '((fact= replica mode ready)) '((spare-nodes . -1)) '((spare-nodes . 1)) 2.0))
             (acts (list act-safe act-blocked))
             (plan-ok (causal-plan-action-dag w (list act-safe) 10 10.0))
             (plan-blocked (causal-plan-action-dag w acts 10 10.0))
             ;; 1. Not-needed
             (r-none (causal-run-abduction-ping-pong w plan-ok (list act-safe) 10
                                                     (lambda (_c _r) #f) 2 10.0))
             ;; 2. Exhausted: round 1 throws error, round 2 returns #f, round 3 unsafe, round 4 #f (max-rounds=9 clamped to 4)
             (r-exh (causal-run-abduction-ping-pong
                      w plan-blocked acts 10
                      (lambda (_core round)
                        (cond
                          ((fx= round 1) (error "oracle-boom"))
                          ((fx= round 2) #f)
                          ((fx= round 3)
                           (make-abduced-proposal 'unsafe-3 "Unsafe" #f #t '() '() '() 1.0 #f))
                          (else #f)))
                      9 10.0)))
        (check (abduction-report-status r-none) => 'not-needed)
        (check (abduction-report-rounds-used r-none) => 0)
        ;; Check multi-round exhaustion BEFORE max-rounds=0 so fx> -> fx< mutation fails fast instead of looping
        (check (abduction-report-status r-exh) => 'rounds-exhausted)
        (check (abduction-report-rounds-used r-exh) => 4)
        (check (fx>= (length (abduction-report-rejection-reasons r-exh)) 4) => #t)
        (let* (;; 3. max-rounds=0 clamped to 1
               (r-min (causal-run-abduction-ping-pong w plan-blocked acts 10
                                                      (lambda (_c _r) #f) 0 10.0))
               ;; 4. Breakthrough on round 2: round 1 unsafe -> rejected; round 2 restores replica ready + spare-nodes +1
               (r-bt (causal-run-abduction-ping-pong
                       w plan-blocked acts 10
                       (lambda (_core round)
                         (if (fx= round 1)
                           (make-abduced-proposal 'bad-r1 "Bad R1" #t #f '() '() '() 1.0 #f)
                           (make-abduced-proposal 'sync-replica "Sync replica" #t #t
                                                  '((fact= db status healthy))
                                                  '((spare-nodes . 1))
                                                  '((hsm-quorum . 2))
                                                  2.0
                                                  '(replica mode ready 0 100))))
                       3 10.0)))
          (check (abduction-report-status r-min) => 'rounds-exhausted)
          (check (abduction-report-rounds-used r-min) => 1)
          (check (abduction-report-status r-bt) => 'breakthrough-certified)
          (check (abduction-report-rounds-used r-bt) => 2)
          (check (fx= (length (abduction-report-breakthrough-waves r-bt)) 2) => #t)
          ;; Restored fact `(replica mode ready 0 100)` MUST unlock `'promote` in Wave 2!
          (check (and (memq 'promote (cadr (abduction-report-breakthrough-waves r-bt))) #t) => #t)
          (check (pair? (abduction-report-rejection-reasons r-bt)) => #t)
          ;; CNL realizer covers all 4 branches + multi-wave separator
          (let* ((cnl-bt (causal-plan-render-cnl plan-blocked #f r-bt))
                 (b1 (make-belief-branch 'w1 0.6 '((replica mode ready 0 100)) '()))
                 (b2 (make-belief-branch 'w2 0.4 '((replica mode lag 0 100)) '()))
                 (brep (causal-solve-belief-worlds w (list b1 b2) acts 10 10.0))
                 (cnl-bel (causal-plan-render-cnl plan-blocked brep #f))
                 (p-multi (make-causal-dag-plan 'certified-dag 1 10 '((a1) (a2)) '() '((safety-floor . (rpo-zero))) '()))
                 (cnl-multi (causal-plan-render-cnl p-multi))
                 (p-halt (make-causal-dag-plan 'unsat-conflict 1 10 '() '() '() '((a1 "blocked"))))
                 (cnl-halt (causal-plan-render-cnl p-halt)))
            (check (and (string? cnl-bt) (fx> (string-length cnl-bt) 40)) => #t)
            (check (and (string? cnl-bel) (fx> (string-length cnl-bel) 40)) => #t)
            (check (and (string? cnl-multi) (fx> (string-length cnl-multi) 40)) => #t)
            (check (and (string? cnl-halt) (fx> (string-length cnl-halt) 40)) => #t)))))

    (test-case "derive-causal-abduction-loop validates sealed contract"
      (let ((ok-loop (derive-causal-abduction-loop (.o (loop-id := 'custom-loop)))))
        (check (.@ ok-loop loop-id) => 'custom-loop)
        (check (.@ ok-loop zero-ffi?) => #t)
        (check (.@ ok-loop zero-gpu-cnl?) => #t))
      (check-exception
        (derive-causal-abduction-loop (.o (zero-ffi? := #f)))
        true))))
