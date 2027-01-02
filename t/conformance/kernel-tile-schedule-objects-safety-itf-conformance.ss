;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-schedule/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-schedule/objects)

(include "conformance-funflow-runner.ss")

(.def (KernelTileScheduleObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-schedule-objects-safety"
  source-path:          "kernel/tile-schedule/objects.ss"
  boundary-probe-id:    "kernel-tile-schedule-objects-safety:bounds"
  concurrency-probe-id: "kernel-tile-schedule-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, tile prototypes & megakernel synthesis
    (cf-assert-true!  "sealed"  (tile-schedule-objects-sealed?))
    (cf-assert-true!  "pol-k"   (tile-schedule-cut-policy-valid? 'keep))
    (cf-assert-true!  "pol-r"   (tile-schedule-cut-policy-valid? 'replay))
    (cf-assert-false! "pol-bad" (tile-schedule-cut-policy-valid? 'bogus))
    (cf-assert-true!  "w-ser"   (tile-schedule-dispatch-width-valid? 'serial))
    (cf-assert-true!  "w-pair"  (tile-schedule-dispatch-width-valid? 'paired))
    (cf-assert-false! "w-bad"   (tile-schedule-dispatch-width-valid? 'wide))
    (cf-assert-true!  "td-ok"   (tile-schedule-tile-dims-valid? 32 64))
    (cf-assert-false! "td-0"    (tile-schedule-tile-dims-valid? 0 64))
    (cf-assert-false! "td-neg"  (tile-schedule-tile-dims-valid? 32 -8))
    (let ((mk (synthesize-megakernel-schedule
                (list RMSNormTile. QKVProjectionTile. TreeAttentionTile. SSMStepTile.))))
      (cf-assert-eq!   "mk-tier" (.@ mk backend-tier) 'persistent-megakernel)
      (cf-assert-true! "mk-det"  (.@ mk deterministic-reduction?))
      (cf-assert-true! "mk-acy"  (.@ mk acyclic?))
      (cf-assert-eq!   "mk-cnt"  (.@ mk task-count) 4)
      (cf-assert-eq!   "mk-bar"  (length (.@ mk barrier-edges)) 4))

    ;; 2. Canonical W1/W2/W3 programs, cursors, footprint & Exo 2 composable rewrites
    (let* ((w1     (make-canonical-clause-program 8))
           (c-pref (find-cursor w1 'prefix-prefill))
           (c-cl1  (find-cursor w1 'clause1-decode))
           (c-ver  (find-cursor w1 'clause1-verify))
           (w1-rw  ((compose-schedules
                      (lambda (p) (sched-fuse-region p c-pref c-cl1 'r-fused))
                      (lambda (p) (sched-place-cut p c-ver 'cut1 'keep))
                      (lambda (p) (sched-set-cut-policy p 'cut1 'keep))
                      (lambda (p) (sched-pack-shared-prefix p 8))
                      (lambda (p) (sched-select-tile p c-cl1 32 64))
                      (lambda (p) (sched-set-dispatch-width p 'paired)))
                    w1))
           (rep1   (verify-schedule-legality w1-rw))
           (w2     (make-mixed-family-decode-program 16))
           (rep2   (verify-schedule-legality w2)))
      (cf-assert-false! "cur-miss" (find-cursor w1 'no-such-op))
      (cf-assert-true!  "fp-pair"  (pair? (inspect-region-footprint w1)))
      (cf-assert-eq!    "cuts-1"   (length (inspect-cuts w1-rw)) 1)
      (cf-assert-eq!    "ic-reg"   (sched-op-region-id (inspect-cursor w1-rw c-cl1)) 'r-fused)
      (cf-assert-eq!    "ic-tm"    (sched-op-tile-m (inspect-cursor w1-rw c-cl1)) 32)
      (cf-assert-true!  "rep1-ok"  (legality-report-legal? rep1))
      (cf-assert-true!  "rep1-ac"  (legality-report-acyclic? rep1))
      (cf-assert-true!  "rep2-ok"  (legality-report-legal? rep2))
      ;; Fail-closed rewrite bounds rejections
      (cf-assert-true! "bad-cut"  (cf-rejects-error? (lambda () (sched-place-cut w1 c-ver 'c 'bogus))))
      (cf-assert-true! "bad-scp"  (cf-rejects-error? (lambda () (sched-set-cut-policy w1-rw 'cut1 'bogus))))
      (cf-assert-true! "bad-pack" (cf-rejects-error? (lambda () (sched-pack-shared-prefix w1 0))))
      (cf-assert-true! "bad-tile" (cf-rejects-error? (lambda () (sched-select-tile w1 c-cl1 0 64))))
      (cf-assert-true! "bad-wid"  (cf-rejects-error? (lambda () (sched-set-dispatch-width w1 'wide))))

      ;; 3. Ascent negative controls: linear-effect replay, WAW hazard, non-det & negative budget
      (let* ((w3     (make-speculative-tree-program 12))
             (c-tool (find-cursor w3 'tool-quote-rpc))
             (rep-lr (verify-schedule-legality (sched-place-cut w3 c-tool 'bad-rep 'replay)))
             (rep-kp (verify-schedule-legality (sched-place-cut w3 c-tool 'ok-kp 'keep)))
             (waw    (make-sched-program
                       'neg-waw
                       (list (make-sched-op 1 'wa 'tree-attention 'r1 16 64 'pure-cow-multishot #t
                                            (list (make-region-access 'kv-s 'write 0)) '() 100 'none)
                             (make-sched-op 2 'wb 'tree-attention 'r2 16 64 'pure-cow-multishot #t
                                            (list (make-region-access 'kv-s 'write 0)) '() 100 'none))
                       '() 8 'paired #t 16 4 '()))
             (rep-ww (verify-schedule-legality waw))
             (neg-b  (make-sched-program 'neg-b (sched-program-ops w2) '() 1 'serial #t -5 -10 '()))
             (rep-nb (verify-schedule-legality neg-b)))
        (cf-assert-false! "lr-bad"   (legality-report-legal? rep-lr))
        (cf-assert-eq!    "lr-ops"   (legality-report-illegal-replay-ops rep-lr) '(2))
        (cf-assert-true!  "kp-ok"    (legality-report-legal? rep-kp))
        (cf-assert-false! "waw-bad"  (legality-report-legal? rep-ww))
        (cf-assert-true!  "waw-hz"   (pair? (legality-report-hazard-pairs rep-ww)))
        (cf-assert-false! "nb-bad"   (legality-report-legal? rep-nb))
        (cf-assert-false! "nb-bok"   (legality-report-budget-ok? rep-nb)))

      ;; 4. Joint continuation-aware solver & portable Metal plan lowering
      (let* ((prof6 (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 6))
             (prof9 (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 9))
             (prof1 (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 1))
             (dec6  (solve-joint-schedule prof6 (list (vector 2 0 0 #t))))
             (dec9  (solve-joint-schedule prof9 (list (vector 2 0 0 #t))))
             (dec0  (solve-joint-schedule prof6 '()))
             (dec1  (solve-joint-schedule prof1 (list (vector 2 0 0 #t))))
             (plan  (lower-schedule-to-device-plan w1-rw dec6)))
        (cf-assert-eq!    "d6-lay"   (joint-schedule-decision-layout dec6) 'keep)
        (cf-assert-eq!    "d6-us"    (joint-schedule-decision-total-us dec6) 26)
        (cf-assert-eq!    "d9-lay"   (joint-schedule-decision-layout dec9) 'replay)
        (cf-assert-eq!    "d9-us"    (joint-schedule-decision-total-us dec9) 21)
        (cf-assert-eq!    "d0-us"    (joint-schedule-decision-total-us dec0) 10)
        (cf-assert-false! "d1-feas"  (joint-schedule-decision-feasible? dec1))
        (cf-assert-true!  "pl-is"    (device-exec-plan? plan))
        (cf-assert-true!  "pl-ok"    (metal-exec-plan-legality-ok? plan))
        (cf-assert-eq!    "pl-det"   (metal-exec-plan-det-gemm plan) 1)
        (cf-assert-eq!    "pl-pol"   (metal-exec-plan-cut-policy plan) 'keep)
        (cf-assert-eq!    "pl-wid"   (metal-exec-plan-dispatch-width plan) 'paired)
        (cf-assert-eq!    "pl-elim"  (metal-exec-plan-static-eliminated-ops plan) 1))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((w1   (make-canonical-clause-program (fx+ 8 (fxmodulo wid 4))))
           (c    (find-cursor w1 'clause1-decode))
           (w1b  (sched-select-tile w1 c 32 64))
           (prof (make-joint-cost-profile 10 9 2 4 4 1 1 1 2 1 4 5 (if (fx= (fxmodulo iter 2) 0) 6 9)))
           (dec  (solve-joint-schedule prof (list (vector 2 0 0 #t)))))
      (cf-assert-true! "p8-sealed" (tile-schedule-objects-sealed?))
      (cf-assert-true! "p8-feas"   (joint-schedule-decision-feasible? dec))
      (cf-assert-eq!   "p8-tm"     (sched-op-tile-m (inspect-cursor w1b c)) 32)))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "tilePrototypeCount"))
          (bad?  (cf-state-bool st "invalidRewriteOrHazardAdmitted"))
          (seal? (cf-state-bool st "tileScheduleSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":tiles") cnt 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (tile-schedule-objects-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! KernelTileScheduleObjectsSafetySpec. args))
