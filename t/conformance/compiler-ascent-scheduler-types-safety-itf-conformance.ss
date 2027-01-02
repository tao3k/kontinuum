;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/ascent-scheduler/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/ascent-scheduler/objects
        :tao3k/kontinuum/compiler/ascent-scheduler/types)

(include "conformance-funflow-runner.ss")

(def (%valid-plan)
  '((runnable (1))
    (offload (2 10))
    (prefetch (3 11))
    (reclaim (4 12))
    (route-affine (1 100))
    (route-spillover (1 100 200))
    (invalidate-branch (1 50))))

(def (%valid-wave)
  '((admissible (1))
    (dep-blocked (2))
    (sla-urgent (3))
    (lineage-members (1 99))
    (spec-eligible (1))))

(.def (CompilerAscentSchedulerTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-ascent-scheduler-types-safety"
  source-path:          "compiler/ascent-scheduler/types.ss"
  boundary-probe-id:    "compiler-ascent-scheduler-types-safety:bounds"
  concurrency-probe-id: "compiler-ascent-scheduler-types-safety:p8-storm"
  attack-probe-id:      "compiler-ascent-scheduler-types-safety:attack:arity-or-tick-drift"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((ar  (cf-jint (cf-jref st "relArity")))
           (sc  (cf-jint (cf-jref st "statusCode")))
           (tk  (cf-jint (cf-jref st "benchTicks")))
           (rel (if (fx= ar 1) 'hbm_pressure 'cont_status))
           (row (if (fx= ar 1) '(1) (list 1 sc)))
           (dl  (list (cons rel (list row))))
           (bm  `((ticks . ,tk) (us-per-tick . 12.5) (affine-routes . 4) (spillover-migrations . 1))))
      (cf-assert-eq! "replay-arity" (ascent-edb-relation-arity rel) ar)
      (cf-assert-true! "replay-delta" (element? SchedulerDeltaAlist dl))
      (cf-assert-true! "replay-plan" (element? SchedulerPlanAlist (%valid-plan)))
      (cf-assert-true! "replay-wave" (element? WaveFormationAlist (%valid-wave)))
      (cf-assert-true! "replay-bench" (element? AscentBenchmarkAlist bm))))

  boundary-check!:
  (lambda ()
    (let ((sched (create-ascent-scheduler)))
      ;; 1. O(1) EDB arity LUT & AscentSchedulerType
      (cf-assert-true! "sched-type" (element? AscentSchedulerType sched))
      (cf-assert-false! "sched-type-bad" (element? AscentSchedulerType 'not-sched))
      (cf-assert-eq! "arity-hbm" (ascent-edb-relation-arity 'hbm_pressure) 1)
      (cf-assert-eq! "arity-inv" (ascent-edb-relation-arity 'fact_invalidated) 1)
      (cf-assert-eq! "arity-st" (ascent-edb-relation-arity 'cont_status) 2)
      (cf-assert-eq! "arity-cap" (ascent-edb-relation-arity 'node_cap) 2)
      (cf-assert-eq! "arity-lin" (ascent-edb-relation-arity 'cont_lineage) 2)
      (cf-assert-eq! "arity-unk" (ascent-edb-relation-arity 'unknown_rel) 0)
      (cf-assert-eq! "arity-nonsym" (ascent-edb-relation-arity "cont_status") 0)

      ;; 2. SchedulerDeltaAlist: valid rows across all constrained EDB relations
      (cf-assert-true! "delta-empty" (scheduler-delta-alist-valid? '()))
      (cf-assert-true! "delta-full-valid"
        (element? SchedulerDeltaAlist
          `((hbm_pressure (0) (1))
            (fact_invalidated (7))
            (cont_status (1 ,+status-ready+) (2 ,+status-suspended+) (3 ,+status-pruned+))
            (block_tier (10 ,+tier-hbm+) (11 ,+tier-dram+) (12 ,+tier-rdma+))
            (cont_overlap (1 0) (2 1))
            (cont_eta (1 0) (2 500))
            (node_load (1 0) (2 4))
            (cont_sla_slack (1 0) (2 120))
            (node_cap (1 1) (2 8))
            (cont_kv (1 10))
            (cont_prefix (1 100))
            (node_prefix (1 100))
            (branch_fact_dep (1 7))
            (cont_waits_on (2 1))
            (cont_lineage (1 99)))))
      ;; Reject malformed deltas
      (cf-assert-false! "delta-nonlist" (scheduler-delta-alist-valid? 42))
      (cf-assert-false! "delta-improper" (scheduler-delta-alist-valid? '((hbm_pressure (1)) . 1)))
      (cf-assert-false! "delta-nonpair" (scheduler-delta-alist-valid? '(42)))
      (cf-assert-false! "delta-unk-rel" (scheduler-delta-alist-valid? '((bogus (1 2)))))
      (cf-assert-false! "delta-improper-rows" (scheduler-delta-alist-valid? '((hbm_pressure . 1))))
      (cf-assert-false! "delta-arity-short" (scheduler-delta-alist-valid? '((cont_status (1)))))
      (cf-assert-false! "delta-arity-long" (scheduler-delta-alist-valid? '((hbm_pressure (1 2)))))
      (cf-assert-false! "delta-improper-row" (scheduler-delta-alist-valid? '((cont_status (1 . 0)))))
      (cf-assert-false! "delta-nonfx-row" (scheduler-delta-alist-valid? '((cont_status ("1" 0)))))
      (cf-assert-false! "delta-bad-status-neg" (scheduler-delta-alist-valid? '((cont_status (1 -1)))))
      (cf-assert-false! "delta-bad-status-hi" (scheduler-delta-alist-valid? '((cont_status (1 3)))))
      (cf-assert-false! "delta-bad-tier-neg" (scheduler-delta-alist-valid? '((block_tier (1 -1)))))
      (cf-assert-false! "delta-bad-tier-hi" (scheduler-delta-alist-valid? '((block_tier (1 3)))))
      (cf-assert-false! "delta-bad-hbm" (scheduler-delta-alist-valid? '((hbm_pressure (2)))))
      (cf-assert-false! "delta-bad-overlap" (scheduler-delta-alist-valid? '((cont_overlap (1 2)))))
      (cf-assert-false! "delta-neg-eta" (scheduler-delta-alist-valid? '((cont_eta (1 -1)))))
      (cf-assert-false! "delta-neg-load" (scheduler-delta-alist-valid? '((node_load (1 -1)))))
      (cf-assert-false! "delta-neg-slack" (scheduler-delta-alist-valid? '((cont_sla_slack (1 -1)))))
      (cf-assert-false! "delta-zero-cap" (scheduler-delta-alist-valid? '((node_cap (1 0)))))
      (cf-assert-false! "delta-neg-cap" (scheduler-delta-alist-valid? '((node_cap (1 -2)))))

      ;; 3. SchedulerPlanAlist single-pass bitmask validator
      (cf-assert-true! "plan-valid" (element? SchedulerPlanAlist (cons '(extra . 1) (%valid-plan))))
      (cf-assert-true! "plan-live-query" (element? SchedulerPlanAlist (scheduler-query-plan sched)))
      (cf-assert-false! "plan-nonlist" (scheduler-plan-alist-valid? 99))
      (cf-assert-false! "plan-nonpair" (scheduler-plan-alist-valid? (cons 7 (%valid-plan))))
      (cf-assert-false! "plan-non-sym-extra" (scheduler-plan-alist-valid? (cons '(99 . 1) (%valid-plan))))
      (cf-assert-false! "plan-missing-key" (scheduler-plan-alist-valid? (cdr (%valid-plan))))
      (cf-assert-false! "plan-bad-runnable"
        (scheduler-plan-alist-valid? '((runnable (1 2)) (offload) (prefetch) (reclaim) (route-affine) (route-spillover))))
      (cf-assert-false! "plan-bad-offload"
        (scheduler-plan-alist-valid? '((runnable) (offload (1)) (prefetch) (reclaim) (route-affine) (route-spillover))))
      (cf-assert-false! "plan-bad-prefetch"
        (scheduler-plan-alist-valid? '((runnable) (offload) (prefetch (1)) (reclaim) (route-affine) (route-spillover))))
      (cf-assert-false! "plan-bad-reclaim"
        (scheduler-plan-alist-valid? '((runnable) (offload) (prefetch) (reclaim (1)) (route-affine) (route-spillover))))
      (cf-assert-false! "plan-bad-affine"
        (scheduler-plan-alist-valid? '((runnable) (offload) (prefetch) (reclaim) (route-affine (1)) (route-spillover))))
      (cf-assert-false! "plan-bad-spill"
        (scheduler-plan-alist-valid? '((runnable) (offload) (prefetch) (reclaim) (route-affine) (route-spillover (1 2)))))
      (cf-assert-false! "plan-bad-inv"
        (scheduler-plan-alist-valid? '((runnable) (offload) (prefetch) (reclaim) (route-affine) (route-spillover) (invalidate-branch (1)))))
      (cf-assert-false! "plan-improper-rows"
        (scheduler-plan-alist-valid? '((runnable . 1) (offload) (prefetch) (reclaim) (route-affine) (route-spillover))))

      ;; 4. WaveFormationAlist single-pass bitmask validator
      (cf-assert-true! "wave-valid" (element? WaveFormationAlist (cons '(extra . 1) (%valid-wave))))
      (cf-assert-true! "wave-live-query" (element? WaveFormationAlist (scheduler-query-wave-formation sched)))
      (cf-assert-false! "wave-nonlist" (wave-formation-alist-valid? 99))
      (cf-assert-false! "wave-nonpair" (wave-formation-alist-valid? (cons 7 (%valid-wave))))
      (cf-assert-false! "wave-non-sym-extra" (wave-formation-alist-valid? (cons '(99 . 1) (%valid-wave))))
      (cf-assert-false! "wave-missing-key" (wave-formation-alist-valid? (cdr (%valid-wave))))
      (cf-assert-false! "wave-bad-adm"
        (wave-formation-alist-valid? '((admissible (1 2)) (dep-blocked) (sla-urgent) (lineage-members) (spec-eligible))))
      (cf-assert-false! "wave-bad-dep"
        (wave-formation-alist-valid? '((admissible) (dep-blocked (1 2)) (sla-urgent) (lineage-members) (spec-eligible))))
      (cf-assert-false! "wave-bad-sla"
        (wave-formation-alist-valid? '((admissible) (dep-blocked) (sla-urgent (1 2)) (lineage-members) (spec-eligible))))
      (cf-assert-false! "wave-bad-lin"
        (wave-formation-alist-valid? '((admissible) (dep-blocked) (sla-urgent) (lineage-members (1)) (spec-eligible))))
      (cf-assert-false! "wave-bad-spec"
        (wave-formation-alist-valid? '((admissible) (dep-blocked) (sla-urgent) (lineage-members) (spec-eligible (1 2)))))

      ;; 5. AscentBenchmarkAlist & AscentResultValue
      (cf-assert-true! "bench-valid"
        (element? AscentBenchmarkAlist
          '((ticks . 1) (us-per-tick . 0.0) (affine-routes . 0) (spillover-migrations . 0) (extra . 1))))
      (cf-assert-false! "bench-nonlist" (ascent-benchmark-alist-valid? 7))
      (cf-assert-false! "bench-nonpair" (ascent-benchmark-alist-valid? '(7)))
      (cf-assert-false! "bench-non-sym-extra"
        (ascent-benchmark-alist-valid? '((99 . 1) (ticks . 1) (us-per-tick . 1.0) (affine-routes . 0) (spillover-migrations . 0))))
      (cf-assert-false! "bench-zero-ticks"
        (ascent-benchmark-alist-valid? '((ticks . 0) (us-per-tick . 1.0) (affine-routes . 0) (spillover-migrations . 0))))
      (cf-assert-false! "bench-neg-us"
        (ascent-benchmark-alist-valid? '((ticks . 1) (us-per-tick . -0.1) (affine-routes . 0) (spillover-migrations . 0))))
      (cf-assert-false! "bench-inf-us"
        (ascent-benchmark-alist-valid? '((ticks . 1) (us-per-tick . +inf.0) (affine-routes . 0) (spillover-migrations . 0))))
      (cf-assert-false! "bench-neg-aff"
        (ascent-benchmark-alist-valid? '((ticks . 1) (us-per-tick . 1.0) (affine-routes . -1) (spillover-migrations . 0))))
      (cf-assert-false! "bench-neg-spill"
        (ascent-benchmark-alist-valid? '((ticks . 1) (us-per-tick . 1.0) (affine-routes . 0) (spillover-migrations . -1))))
      (cf-assert-false! "bench-missing"
        (ascent-benchmark-alist-valid? '((ticks . 1) (us-per-tick . 1.0) (affine-routes . 0))))
      (cf-assert-true! "res-truthy" (element? AscentResultValue 'ok))
      (cf-assert-false! "res-false" (element? AscentResultValue #f))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((st (fxmodulo (fx+ tid iter) 3))
           (dl `((cont_status (,(fx+ 1 tid) ,st)) (hbm_pressure (,(fxmodulo iter 2))) (node_cap (1 8))))
           (bm `((ticks . ,(fx+ 1 iter)) (us-per-tick . 2.5) (affine-routes . ,tid) (spillover-migrations . 0))))
      (cf-assert-eq! "w-arity" (ascent-edb-relation-arity 'cont_status) 2)
      (cf-assert-true! "w-delta" (scheduler-delta-alist-valid? dl))
      (cf-assert-true! "w-plan" (scheduler-plan-alist-valid? (%valid-plan)))
      (cf-assert-true! "w-wave" (wave-formation-alist-valid? (%valid-wave)))
      (cf-assert-true! "w-bench" (ascent-benchmark-alist-valid? bm))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sc (cf-jint (cf-jref final-st "statusCode")))
           (tk (cf-jint (cf-jref final-st "benchTicks"))))
      (cf-assert-eq! "attack-unk-arity" (ascent-edb-relation-arity 'forged_rel) 0)
      (cf-assert-false! "attack-bad-status" (scheduler-delta-alist-valid? `((cont_status (1 ,sc)))))
      (cf-assert-false! "attack-zero-ticks"
        (ascent-benchmark-alist-valid?
          `((ticks . ,tk) (us-per-tick . 1.0) (affine-routes . 0) (spillover-migrations . 0)))))))

(def (main . args)
  (conformance-funflow-main! CompilerAscentSchedulerTypesSpec. args))
