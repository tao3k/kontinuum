;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-schedule/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-schedule/objects
        :tao3k/kontinuum/kernel/tile-schedule/types)

(include "conformance-funflow-runner.ss")

(def (%mk-waves wc tc)
  ;; Partition task IDs 1..tc across wc non-empty waves.
  (let ((vec (make-vector wc '())))
    (let lp ((i 1))
      (when (fx<= i tc)
        (let ((wi (fxmodulo (fx- i 1) wc)))
          (vector-set! vec wi (cons i (vector-ref vec wi)))
          (lp (fx+ i 1)))))
    (let lp ((w 0) (acc '()))
      (if (fx>= w wc)
        (reverse acc)
        (lp (fx+ w 1) (cons (reverse (vector-ref vec w)) acc))))))

(.def (KernelTileScheduleTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-schedule-types-safety"
  source-path:          "kernel/tile-schedule/types.ss"
  boundary-probe-id:    "kernel-tile-schedule-types-safety:bounds"
  concurrency-probe-id: "kernel-tile-schedule-types-safety:p8-storm"
  attack-probe-id:      "kernel-tile-schedule-types-safety:attack:cycle-or-bad-legal"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((wc   (cf-jint (cf-jref st "waveCount")))
           (tc   (cf-jint (cf-jref st "taskCount")))
           (sw   (cf-jint (cf-jref st "srcWave")))
           (dw   (cf-jint (cf-jref st "dstWave")))
           (acy  (cf-jbool (cf-jref st "acyclicFlag")))
           (bok  (cf-jbool (cf-jref st "budgetOk")))
           (viol (cf-jint (cf-jref st "violationCount")))
           (leg  (cf-jbool (cf-jref st "legalFlag")))
           (polc (cf-jint (cf-jref st "cutPolicyCode")))
           (pol  (cond ((fx= polc 1) 'keep) ((fx= polc 2) 'replay) (else 'infeasible)))
           (waves (%mk-waves wc tc))
           (src-t (car (list-ref waves sw)))
           (dst-t (car (list-ref waves dw)))
           (edges (list (list src-t dst-t)))
           (haz   (if (fx> viol 0) '((1 2 r0)) '()))
           (rep   (make-legality-report leg acy haz '() '() bok wc 5))
           (plan  (make-metal-exec-plan 'replay-p leg 1 128 2 2 pol 'paired #f 1 0 1)))
      (cf-assert-true! "replay-waves-valid" (element? WaveAssignmentList waves))
      (cf-assert-true! "replay-edges-valid" (element? BarrierEdgeList edges))
      (cf-assert-true! "replay-acyclic" (tile-schedule-barriers-acyclic? waves edges))
      (cf-assert-true! "replay-legality-valid" (element? LegalityReportType rep))
      (cf-assert-true! "replay-plan-valid" (element? MetalExecPlanType plan))))

  boundary-check!:
  (lambda ()
    ;; 1. Barrier edges & wave assignment uniqueness + O(N+E) acyclicity
    (cf-assert-true! "edge-ok" (barrier-edge-valid? '(1 2)))
    (cf-assert-false! "edge-self" (barrier-edge-valid? '(2 2)))
    (cf-assert-false! "edge-zero-src" (barrier-edge-valid? '(0 2)))
    (cf-assert-false! "edge-zero-dst" (barrier-edge-valid? '(1 0)))
    (cf-assert-false! "edge-short" (barrier-edge-valid? '(1)))
    (cf-assert-false! "edge-long" (barrier-edge-valid? '(1 2 3)))
    (cf-assert-true! "edge-list-ok" (element? BarrierEdgeList '((1 2) (2 3))))
    (cf-assert-false! "edge-list-bad" (barrier-edge-list-valid? '((1 2) (3 3))))

    (cf-assert-true! "waves-ok" (element? WaveAssignmentList '((1 2) (3) (4 5))))
    (cf-assert-false! "waves-empty-wave" (wave-assignment-list-valid? '((1) ())))
    (cf-assert-false! "waves-zero-tid" (wave-assignment-list-valid? '((0) (1))))
    (cf-assert-false! "waves-dup-tid" (wave-assignment-list-valid? '((1 2) (2 3))))
    (cf-assert-false! "waves-non-list" (wave-assignment-list-valid? 42))

    (let ((idx (tile-schedule-wave-task-index '((1 2) (3 4)))))
      (cf-assert-eq! "widx-1" (hash-get idx 1) 0)
      (cf-assert-eq! "widx-4" (hash-get idx 4) 1))
    (cf-assert-true! "widx-bad-nonlist" (cf-rejects-error? (lambda () (tile-schedule-wave-task-index 'bad))))
    (cf-assert-true! "widx-bad-empty" (cf-rejects-error? (lambda () (tile-schedule-wave-task-index '(())))))
    (cf-assert-true! "widx-bad-zero" (cf-rejects-error? (lambda () (tile-schedule-wave-task-index '((0))))))
    (cf-assert-true! "widx-bad-dup" (cf-rejects-error? (lambda () (tile-schedule-wave-task-index '((1) (1))))))

    (cf-assert-true! "acyc-ok" (tile-schedule-barriers-acyclic? '((1 2) (3) (4)) '((1 3) (3 4))))
    (cf-assert-false! "acyc-same-wave" (tile-schedule-barriers-acyclic? '((1 2) (3)) '((1 2))))
    (cf-assert-false! "acyc-backward" (tile-schedule-barriers-acyclic? '((1) (2)) '((2 1))))
    (cf-assert-false! "acyc-missing" (tile-schedule-barriers-acyclic? '((1) (2)) '((1 9))))
    (cf-assert-false! "acyc-bad-edge" (tile-schedule-barriers-acyclic? '((1) (2)) '((1 1))))

    ;; 2. Region footprint row & demand window
    (cf-assert-true! "rfr-read" (element? RegionFootprintRowType '(kv0 read 0 1)))
    (cf-assert-true! "rfr-write" (region-footprint-row-valid? '(kv0 write 2 3)))
    (cf-assert-true! "rfr-reduce" (region-footprint-row-valid? '(kv0 reduce 1 2)))
    (cf-assert-false! "rfr-empty-reg" (region-footprint-row-valid? '(|| read 0 1)))
    (cf-assert-false! "rfr-bad-perm" (region-footprint-row-valid? '(kv0 bogus 0 1)))
    (cf-assert-false! "rfr-neg-ver" (region-footprint-row-valid? '(kv0 read -1 1)))
    (cf-assert-false! "rfr-zero-oid" (region-footprint-row-valid? '(kv0 read 0 0)))
    (cf-assert-false! "rfr-bad-len" (region-footprint-row-valid? '(kv0 read 0)))

    (cf-assert-true! "dw-ok" (element? DemandWindowType '#(2 0 10 #t)))
    (cf-assert-false! "dw-bad-len" (demand-window-valid? '#(2 0 10)))
    (cf-assert-false! "dw-neg-ready" (demand-window-valid? '#(-1 0 10 #t)))
    (cf-assert-false! "dw-neg-orph" (demand-window-valid? '#(1 -1 10 #t)))
    (cf-assert-false! "dw-neg-wait" (demand-window-valid? '#(1 0 -1 #t)))
    (cf-assert-false! "dw-nonbool" (demand-window-valid? '#(1 0 0 1)))

    ;; 3. Sched cursor/cut/op/program + live canonical clause program
    (let* ((prog (make-canonical-clause-program 64))
           (cur  (make-sched-cursor 1 'op1 'reg1))
           (cut  (make-sched-cut 'c1 1 'keep '(reg1)))
           (op   (make-sched-op 1 'op1 'rmsnorm 'reg1 16 16 'pure-cow-multishot #t '() '() 5 'none)))
      (cf-assert-true! "prog-ok" (element? SchedProgramType prog))
      (cf-assert-true! "cur-ok" (element? SchedCursorType cur))
      (cf-assert-true! "cur-or-f" (element? SchedCursorOrFalseType #f))
      (cf-assert-true! "cut-ok" (element? SchedCutType cut))
      (cf-assert-true! "op-ok" (element? SchedOpOrFalseType op))
      (cf-assert-true! "op-or-f" (element? SchedOpOrFalseType #f)))

    (cf-assert-false! "cur-zero-id" (sched-cursor-valid? (make-sched-cursor 0 'op1 'r1)))
    (cf-assert-false! "cur-empty-op" (sched-cursor-valid? (make-sched-cursor 1 '|| 'r1)))
    (cf-assert-false! "cur-empty-reg" (sched-cursor-valid? (make-sched-cursor 1 'op1 '||)))
    (cf-assert-false! "cut-bad-pol" (sched-cut-valid? (make-sched-cut 'c1 1 'bogus '())))
    (cf-assert-false! "cut-zero-after" (sched-cut-valid? (make-sched-cut 'c1 0 'keep '())))
    (cf-assert-false! "cut-empty-id" (sched-cut-valid? (make-sched-cut '|| 1 'keep '())))
    (cf-assert-false! "op-bad-eff"
      (sched-op-valid? (make-sched-op 1 'op1 'rmsnorm 'r1 16 16 'bad-eff #t '() '() 0 'none)))
    (cf-assert-false! "op-zero-tilem"
      (sched-op-valid? (make-sched-op 1 'op1 'rmsnorm 'r1 0 16 'pure-cow-multishot #t '() '() 0 'none)))
    (cf-assert-false! "op-zero-tilen"
      (sched-op-valid? (make-sched-op 1 'op1 'rmsnorm 'r1 16 0 'pure-cow-multishot #t '() '() 0 'none)))
    (cf-assert-false! "op-neg-cost"
      (sched-op-valid? (make-sched-op 1 'op1 'rmsnorm 'r1 16 16 'pure-cow-multishot #t '() '() -1 'none)))
    (cf-assert-false! "prog-bad-width"
      (sched-program-valid? (make-sched-program 'p '() '() 1 'bogus #t 64 0 '())))
    (cf-assert-false! "prog-zero-budget"
      (sched-program-valid? (make-sched-program 'p '() '() 1 'serial #t 0 0 '())))
    (cf-assert-false! "prog-zero-pack"
      (sched-program-valid? (make-sched-program 'p '() '() 0 'serial #t 64 0 '())))
    (cf-assert-false! "prog-neg-peak"
      (sched-program-valid? (make-sched-program 'p '() '() 1 'serial #t 64 -1 '())))

    ;; 4. LegalityReportType conservation + JointCostProfile + JointScheduleDecision + MetalExecPlan
    (cf-assert-true! "leg-ok-t" (element? LegalityReportType (make-legality-report #t #t '() '() '() #t 2 10)))
    (cf-assert-true! "leg-ok-f" (element? LegalityReportType (make-legality-report #f #f '() '() '() #t 0 10)))
    (cf-assert-false! "leg-forged-t-haz" (legality-report-valid? (make-legality-report #t #t '((1 2 r)) '() '() #t 2 10)))
    (cf-assert-false! "leg-forged-t-badrep" (legality-report-valid? (make-legality-report #t #t '() '(1) '() #t 2 10)))
    (cf-assert-false! "leg-forged-t-ndet" (legality-report-valid? (make-legality-report #t #t '() '() '(1) #t 2 10)))
    (cf-assert-false! "leg-forged-t-bud" (legality-report-valid? (make-legality-report #t #t '() '() '() #f 2 10)))
    (cf-assert-false! "leg-forged-f-clean" (legality-report-valid? (make-legality-report #f #t '() '() '() #t 2 10)))
    (cf-assert-false! "leg-neg-wc" (legality-report-valid? (make-legality-report #t #t '() '() '() #t -1 10)))

    (cf-assert-true! "jcp-ok"
      (element? JointCostProfileType (make-joint-cost-profile 10 5 4 3 2 1 1 8 4 2 2 12 64)))
    (cf-assert-false! "jcp-zero-bud"
      (joint-cost-profile-valid? (make-joint-cost-profile 10 5 4 3 2 1 1 8 4 2 2 12 0)))
    (cf-assert-false! "jcp-neg-fwd"
      (joint-cost-profile-valid? (make-joint-cost-profile -1 5 4 3 2 1 1 8 4 2 2 12 64)))

    (cf-assert-true! "jsd-keep"
      (element? JointScheduleDecisionType (make-joint-schedule-decision #t 'keep '(serial) 100 32 #f 120 110 105)))
    (cf-assert-true! "jsd-infeas"
      (element? JointScheduleDecisionType (make-joint-schedule-decision #f 'infeasible '() -1 80 #f -1 -1 -1)))
    (cf-assert-false! "jsd-feas-infeas-lay"
      (joint-schedule-decision-valid? (make-joint-schedule-decision #t 'infeasible '() 10 32 #f 10 10 10)))
    (cf-assert-false! "jsd-feas-neg-tot"
      (joint-schedule-decision-valid? (make-joint-schedule-decision #t 'keep '() -1 32 #f 10 10 10)))
    (cf-assert-false! "jsd-infeas-bad-tot"
      (joint-schedule-decision-valid? (make-joint-schedule-decision #f 'infeasible '() 0 32 #f -1 -1 -1)))

    (cf-assert-true! "mep-ok"
      (element? MetalExecPlanType (make-metal-exec-plan 'p #t 1 128 2 2 'keep 'paired #f 2 1 1)))
    (cf-assert-true! "mep-infeas"
      (element? MetalExecPlanType (make-metal-exec-plan 'p #f 0 128 1 1 'infeasible 'serial #f 0 0 0)))
    (cf-assert-false! "mep-ok-infeas"
      (metal-exec-plan-valid? (make-metal-exec-plan 'p #t 1 128 2 2 'infeasible 'paired #f 2 1 1)))
    (cf-assert-false! "mep-bad-det"
      (metal-exec-plan-valid? (make-metal-exec-plan 'p #t 2 128 2 2 'keep 'paired #f 2 1 1)))
    (cf-assert-false! "mep-zero-chunk"
      (metal-exec-plan-valid? (make-metal-exec-plan 'p #t 1 0 2 2 'keep 'paired #f 2 1 1)))
    (cf-assert-false! "mep-bad-width"
      (metal-exec-plan-valid? (make-metal-exec-plan 'p #t 1 128 2 2 'keep 'bad #f 2 1 1))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((wc    (fx+ 2 (fxmodulo (fx+ tid iter) 3)))
           (tc    (fx+ wc 2))
           (waves (%mk-waves wc tc))
           (src-t (car (list-ref waves 0)))
           (dst-t (car (list-ref waves (fx- wc 1))))
           (edges (list (list src-t dst-t))))
      (cf-assert-true! "w-acyc" (tile-schedule-barriers-acyclic? waves edges))
      (cf-assert-true! "w-rfr" (region-footprint-row-valid? '(kv0 read 1 2)))
      (cf-assert-true! "w-dw" (demand-window-valid? '#(2 4 10 #t)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((acy  (cf-jbool (cf-jref final-st "acyclicFlag")))
           (bok  (cf-jbool (cf-jref final-st "budgetOk")))
           (viol (cf-jint (cf-jref final-st "violationCount")))
           (leg  (cf-jbool (cf-jref final-st "legalFlag")))
           (haz  (if (fx> viol 0) '((1 2 r0)) '()))
           (bad-rep  (make-legality-report leg acy haz '() '() bok 2 10))
           (bad-plan (make-metal-exec-plan 'bad-p leg 1 128 2 2 'infeasible 'paired #f 1 0 0)))
      (cf-assert-false! "attack-cyclic-edge"
        (tile-schedule-barriers-acyclic? '((1 2) (3)) '((3 1))))
      (cf-assert-false! "attack-dup-wave-task"
        (wave-assignment-list-valid? '((1 2) (2 3))))
      (cf-assert-false! "attack-forged-legal" (legality-report-valid? bad-rep))
      (cf-assert-false! "attack-forged-plan" (metal-exec-plan-valid? bad-plan)))))

(def (main . args)
  (conformance-funflow-main! KernelTileScheduleTypesSpec. args))
