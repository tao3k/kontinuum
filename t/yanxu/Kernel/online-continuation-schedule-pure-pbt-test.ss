;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for `kernel/tile-schedule/funcs.ss` and
;;; `kernel/tile-schedule/online-solver.ss`
;;; (bound to `dev/proofs/lean/ContinuationSchedule.lean`).

(import :std/test
        :tao3k/kontinuum/kernel/tile-schedule/funcs
        :tao3k/kontinuum/kernel/tile-schedule/online-solver)

(export online-continuation-schedule-pure-pbt-test)

(def online-continuation-schedule-pure-pbt-test
  (test-suite "online-continuation-schedule pure PBT"
    (test-case "permission/effect/policy encoders and deterministic symbol table"
      (check (perm->code 'read) => 0)
      (check (perm->code 'write) => 1)
      (check (perm->code 'reduce) => 2)
      (check (perm->code 'unknown) => 1)
      (check (effect-class->code 'pure-cow-multishot) => 0)
      (check (effect-class->code 'linear-one-shot) => 1)
      (check (effect-class->code 'committed-external) => 2)
      (check (effect-class->code 'other) => 1)
      (check (cut-policy->code 'keep) => 0)
      (check (cut-policy->code 'replay) => 1)
      (check (cut-policy->code 'other) => 0)
      (let ((tbl (join-symbol-table '(alpha beta alpha gamma))))
        (check (symbol->stable-id tbl 'alpha) => 1)
        (check (symbol->stable-id tbl 'beta) => 2)
        (check (symbol->stable-id tbl 'gamma) => 3)
        (check (symbol->stable-id tbl 'delta) => 4)))

    (test-case "ContinuationSchedule cost/peak/feasibility equations and trace evaluation"
      ;; Mirror Lean exampleProfile(6): forward=10 setup=9 restore=2 extra=4 suffix=4 pairTax=1
      ;; basePages=1 savedPages=2 laneKeep=1 laneReplay=4 coldPeak=5 budget=6
      (check (profile-entry-us 10 9 'keep) => 19)
      (check (profile-entry-us 10 9 'replay) => 10)
      (check (profile-service-us 2 4 4 'keep) => 6)
      (check (profile-service-us 2 4 4 'replay) => 10)
      (check (profile-peak-pages 1 2 1 4 0 'keep 'paired) => 5)
      (check (profile-peak-pages 1 2 1 4 0 'replay 'paired) => 9)
      (check (profile-peak-pages 1 2 1 4 2 'keep 'serial) => 6)
      ;; Feasibility checks: budget, width, ready-count >= 2, disjointness
      (check (profile-window-feasible? 6 1 2 1 4 0 2 #t 'keep 'paired) => #t)
      (check (profile-window-feasible? 6 1 2 1 4 0 2 #f 'keep 'paired) => #f)
      (check (profile-window-feasible? 6 1 2 1 4 0 1 #t 'keep 'paired) => #f)
      (check (profile-window-feasible? 6 1 2 1 4 0 2 #t 'replay 'paired) => #f)
      (check (profile-window-feasible? 6 1 2 1 4 0 2 #t 'keep 'bad-width) => #f)
      ;; Window ticks: ready=0, 1, 2 paired, 2 serial
      (check (profile-window-ticks 2 4 4 1 1 0 'keep 'paired) => 0)
      (check (profile-window-ticks 2 4 4 1 1 1 'keep 'paired) => 6)
      (check (profile-window-ticks 2 4 4 1 1 2 'keep 'paired) => 7)
      (check (profile-window-ticks 2 4 4 1 1 2 'keep 'serial) => 12)
      (check (profile-window-ticks 2 4 4 1 1 2 'replay 'serial) => 20)
      ;; Exact match with Lean coupled_example:
      ;; keep-paired = 19 + 7 = 26; replay-serial = 10 + 20 = 30; keep-serial = 19 + 12 = 31
      (let-values (((ok1 us1 pk1 w1 ws1)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'keep 'adaptive-best
                                           (list (vector 2 0 3 #t)))))
        (check ok1 => #t)
        (check us1 => 26)
        (check pk1 => 5)
        (check w1 => #f)
        (check ws1 => '(paired)))
      ;; Wait-then-paired path: orphan=2 blocks paired now, waiting 3us gives 19+3+7=29 < serial 31!
      (let-values (((ok2 us2 pk2 w2 ws2)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'keep 'adaptive-best
                                           (list (vector 2 2 3 #t)))))
        (check ok2 => #t)
        (check us2 => 29)
        (check pk2 => 5)
        (check w2 => #t)
        (check ws2 => '(wait-paired)))
      ;; Explicit 'serial and 'paired modes + infeasible cold/window paths
      (let-values (((oks uss pks _ws wss)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'replay 'serial
                                           (list (vector 2 0 0 #t)))))
        (check oks => #t)
        (check uss => 30)
        (check pks => 5)
        (check wss => '(serial)))
      (let-values (((okp _usp _pkp _wp _wsp)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'replay 'paired
                                           (list (vector 2 0 0 #t)))))
        (check okp => #f))
      (let-values (((okc usc _pkc _wc _wsc)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 4 'keep 'adaptive-best
                                           (list (vector 2 0 0 #t)))))
        (check okc => #f)
        (check usc => -1))
      ;; Infeasible serial and adaptive-best window under tight orphan pressure
      (let-values (((ok-ser-f _u1 _p1 _w1 _ws1)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'keep 'serial
                                           (list (vector 2 10 3 #t)))))
        (check ok-ser-f => #f))
      (let-values (((ok-ad-f _u2 _p2 _w2 _ws2)
                    (evaluate-layout-trace 10 9 2 4 4 1 1 1 2 1 4 5 6 'keep 'adaptive-best
                                           (list (vector 2 10 3 #f)))))
        (check ok-ad-f => #f))
      ;; Online orphan decision boundary
      (check (evaluate-online-orphan-decision 26 31 4) => 'wait-then-paired)
      (check (evaluate-online-orphan-decision 26 31 5) => 'dispatch-serial-now))

    (test-case "backend profiles, startup synthesis, and online cut solver regimes"
      (check (hw-tile-profile-pack-group-width (backend-tile-profile "metal")) => 8)
      (check (hw-tile-profile-pack-group-width (backend-tile-profile "cuda")) => 8)
      (check (hw-tile-profile-pack-group-width (backend-tile-profile "ascend")) => 8)
      (check (hw-tile-profile-pack-group-width (backend-tile-profile "cpu")) => 4)
      (let ((init-plan (synthesize-device-exec-plan "metal" 64 4 1024 16)))
        (check (online-exec-plan-feasible? init-plan) => #t)
        (check (online-exec-plan-pack-group-width init-plan) => 4)
        ;; max-pf-by-arena = (64/2)*16 = 512 strictly clamps prefill-chunk=1024
        (check (online-exec-plan-prefill-chunk init-plan) => 512))
      ;; Ample arena: auto selects 'keep and strictly saves latency vs always-replay
      (let ((p-auto   (solve-online-cut-plan "auto" #t "metal" 64 4 256 16 2 0 0 0 256))
            (p-replay (solve-online-cut-plan "always-replay" #t "metal" 64 4 256 16 2 0 0 0 256))
            (p-keep   (solve-online-cut-plan "always-keep" #t "metal" 64 4 256 16 2 0 0 0 256))
            (p-nocont (solve-online-cut-plan "auto" #f "metal" 64 4 256 16 2 0 0 0 256)))
        (check (online-exec-plan-feasible? p-auto) => #t)
        (check (online-exec-plan-cut-policy p-auto) => 'keep)
        (check (online-exec-plan-dispatch-width p-auto) => 'paired)
        (check (< (online-exec-plan-solved-cost-us p-auto)
                  (online-exec-plan-solved-cost-us p-replay))
               => #t)
        (check (> (online-exec-plan-estimated-saved-us p-auto) 0) => #t)
        (check (online-exec-plan-cut-policy p-keep) => 'keep)
        (check (online-exec-plan-cut-policy p-nocont) => 'replay))
      ;; Tight arena: saved-pages=16 overflows budget=10 -> always-keep fails, auto degrades to replay!
      (let ((p-tight-auto (solve-online-cut-plan "auto" #t "metal" 10 4 256 16 2 2 50 10000 128 2))
            (p-tight-keep (solve-online-cut-plan "always-keep" #t "metal" 10 4 256 16 2 2 50 10000 128 2)))
        (check (online-exec-plan-feasible? p-tight-keep) => #f)
        (check (online-exec-plan-feasible? p-tight-auto) => #t)
        (check (online-exec-plan-cut-policy p-tight-auto) => 'replay)
        (check (online-exec-plan-pack-group-width p-tight-auto) => 2))
      ;; Extreme OOM pressure: arena too small even for replay -> graceful infeasible degradation
      (let ((p-oom (solve-online-cut-plan "auto" #t "cpu" 2 4 256 16 2 2 0 0 64)))
        (check (online-exec-plan-feasible? p-oom) => #f)
        (check (online-exec-plan-cut-policy p-oom) => 'replay)
        (check (online-exec-plan-dispatch-width p-oom) => 'serial)
        (check (online-exec-plan-estimated-saved-us p-oom) => 0)))))
