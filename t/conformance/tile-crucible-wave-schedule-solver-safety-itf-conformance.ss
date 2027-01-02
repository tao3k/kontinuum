;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/wave-schedule-solver.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/wave-schedule-solver)

(include "conformance-funflow-runner.ss")

(def (mk-op dt sw short?)
  (.o dtype-sym: dt staged-weights: sw shortlist?: short?))

(def (mk-wave wid b k dm do-dim sram ic slc pcow ccow fus-op)
  (.o wave-id: wid
      batch-m: b dim-in: k dim-mid: dm dim-out: do-dim
      aux-dim-out: 64 shortlist-k: 64 slc-bytes: slc
      prod-tier: 'hot-gpu cons-tier: 'hot-gpu
      prod-cow?: pcow cons-cow?: ccow
      combined-sram-bytes: sram combined-icache-ops: ic
      concurrent-sm-thrash-us: 6.5
      producer-op: (mk-op 'q4_0 1 #f)
      consumer-op: (mk-op 'q6_k 1 #t)
      fused-op: fus-op
      aux-op: (mk-op 'q8_0 1 #f)))

(.def (WaveSolverConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-wave-schedule-solver-safety"
  source-path:          "kernel/tile-crucible/wave-schedule-solver.ss"
  boundary-probe-id:    "tile-crucible-wave-schedule-solver-safety:dps-ranges-slc-relay-codebook-failover-and-dvfs-bounds"
  concurrency-probe-id: "tile-crucible-wave-schedule-solver-safety:concurrent-8thread-wave-solver-and-failover-storm"
  attack-probe-id:      "tile-crucible-wave-schedule-solver-safety:attack:negative-sram-nan-dimension-or-spoofed-failover-bypass"
  worker-threads:       8
  worker-iters:         10

  replay-state!:
  (lambda (st)
    (let* ((sram (cf-jint (cf-jref st "sramBytes")))
           (ic   (cf-jint (cf-jref st "icacheOps")))
           (tail (cf-jint (cf-jref st "failoverTail")))
           (disj (cf-jbool (cf-jref st "dpsDisjoint")))
           (w    (mk-wave 'tr-w 4 512 512 4096 sram ic 4194304 #f #f (mk-op 'q4_0 1 #t)))
           (p    (solve-wave-schedule-plan w dps-disjoint?: disj))
           (fo   (validate-cross-node-failover-witness
                   (hash ("same_silicon_backend" #t) ("replayed_tail_tokens" tail) ("memcmp_diff_bytes" 0)))))
      (cf-assert-true! "trace-plan-adm" (.@ p admitted?))
      (cf-assert-true! "trace-fo-adm" (.@ fo admitted?))))

  boundary-check!:
  (lambda ()
    ;; 1. Linear DPS range disjointness & malformed range rejection
    (cf-assert-true! "dps-disjoint-ok"
      (wave-dps-ranges-hazard-free? '((0 . 4096)) '((8192 . 2048)) '((0 . 4096)) '((16384 . 1024))))
    (cf-assert-false! "dps-overlap-ww"
      (wave-dps-ranges-hazard-free? '((0 . 4096)) '((8192 . 2048)) '((0 . 4096)) '((9000 . 1024))))
    (cf-assert-false! "dps-overlap-wr"
      (wave-dps-ranges-hazard-free? '((8192 . 1024)) '((16384 . 2048)) '() '((8500 . 512))))
    (cf-assert-false! "dps-empty-writes"
      (wave-dps-ranges-hazard-free? '((0 . 64)) '() '((0 . 64)) '((128 . 64))))
    (cf-assert-false! "dps-neg-read-empty-aux"
      (wave-dps-ranges-hazard-free? '((-4 . 64)) '((100 . 32)) '() '((200 . 32))))
    (cf-assert-false! "dps-neg-len"
      (wave-dps-ranges-hazard-free? '() '((100 . -1)) '() '((200 . 32))))
    ;; 2. 4 MiB SLC relay latency & spill phase transition + negative/NaN guards
    (let-values (((u0 sp0) (compute-wave-relay-latency-us 0 4194304 800.0 200.0))
                 ((u1 sp1) (compute-wave-relay-latency-us 1048576 4194304 800.0 200.0))
                 ((u2 sp2) (compute-wave-relay-latency-us 4194305 4194304 800.0 200.0)))
      (cf-assert-eq! "relay-0" u0 0.0)
      (cf-assert-false! "relay-0-nospill" sp0)
      (cf-assert-false! "relay-hit" sp1)
      (cf-assert-true! "relay-hit-pos" (> u1 0.0))
      (cf-assert-true! "relay-spill" sp2)
      (cf-assert-true! "relay-spill-slower" (> u2 40.0)))
    (cf-assert-true! "relay-neg-mid" (cf-rejects-error? (lambda () (compute-wave-relay-latency-us -1 4194304 800.0 200.0))))
    (cf-assert-true! "relay-0-slc" (cf-rejects-error? (lambda () (compute-wave-relay-latency-us 1024 0 800.0 200.0))))
    (cf-assert-true! "relay-nan-bw" (cf-rejects-error? (lambda () (compute-wave-relay-latency-us 1024 4194304 +nan.0 200.0))))
    ;; 3. WaveScheduleSolver. admission, CoW/codebook rejection, negative SRAM & NaN fail-closed
    (let* ((w-ok (mk-wave 'w-ok 4 512 512 4096 24576 36 4194304 #f #f (mk-op 'q4_0 1 #t)))
           (p-ok (.call WaveScheduleSolver. .solve-wave-plan w-ok))
           (w-cow (mk-wave 'w-cow 4 512 512 4096 24576 36 4194304 #t #t (mk-op 'q4_0 1 #t)))
           (p-cow (solve-wave-schedule-plan w-cow))
           (w-neg (mk-wave 'w-neg 4 512 512 4096 -1024 36 4194304 #f #f (mk-op 'q4_0 1 #t)))
           (p-neg (solve-wave-schedule-plan w-neg))
           (p-0b  (solve-wave-schedule-plan (mk-wave 'w-0b 0 512 512 4096 16384 24 4194304 #f #f #f)))
           (p-no  (solve-wave-schedule-plan 'not-an-obj))
           (p-nan (solve-wave-schedule-plan w-ok launch-overhead-us: +nan.0)))
      (cf-assert-true! "plan-contract" (element? WaveSchedulePlanContract p-ok))
      (cf-assert-true! "plan-ok" (.@ p-ok admitted?))
      (cf-assert-eq! "plan-fused" (.@ p-ok winner-main-topology) 'fused-direct)
      (cf-assert-true! "co-adm-ok" (.call WaveScheduleSolver. .co-schedule-admissible? w-ok #t))
      (cf-assert-false! "co-adm-dps-f" (.call WaveScheduleSolver. .co-schedule-admissible? w-ok #f))
      (cf-assert-eq! "cow-split" (.@ p-cow winner-main-topology) 'split-2stage)
      (cf-assert-false! "co-adm-cow" (.call WaveScheduleSolver. .co-schedule-admissible? w-cow #t))
      (cf-assert-false! "neg-sram-rej" (.@ p-neg admitted?))
      (cf-assert-false! "co-adm-neg" (.call WaveScheduleSolver. .co-schedule-admissible? w-neg #t))
      (cf-assert-false! "0b-rej" (.@ p-0b admitted?))
      (cf-assert-false! "non-obj-rej" (.@ p-no admitted?))
      (cf-assert-false! "nan-rej" (.@ p-nan admitted?)))
    ;; 4. Cross-node failover witness & DVFS Pareto drift
    (let ((r-ok   (validate-cross-node-failover-witness
                    (hash ("same_silicon_backend" #t) ("replayed_tail_tokens" 4) ("memcmp_diff_bytes" 0))))
          (r-het  (validate-cross-node-failover-witness
                    (hash ("same_silicon_backend" #f) ("replayed_tail_tokens" 6) ("memcmp_diff_bytes" 8)
                          ("logit_margin_milli" 40) ("hw_eps_milli" 8) ("ln_z_drift_milli" 10) ("risk_milli_nats" 50))))
          (r-tail (validate-cross-node-failover-witness
                    (hash ("same_silicon_backend" #t) ("replayed_tail_tokens" 16) ("memcmp_diff_bytes" 0))))
          (r-nil  (validate-cross-node-failover-witness '()))
          (r-spf  (validate-cross-node-failover-witness
                    (hash ("same_silicon_backend" "false") ("replayed_tail_tokens" 1) ("memcmp_diff_bytes" 0)))))
      (cf-assert-true! "fo-contract" (element? CrossNodeFailoverReceiptContract r-ok))
      (cf-assert-true! "fo-ok" (.@ r-ok admitted?))
      (cf-assert-true! "fo-het" (.@ r-het admitted?))
      (cf-assert-false! "fo-tail-16" (.@ r-tail admitted?))
      (cf-assert-false! "fo-nil" (.@ r-nil admitted?))
      (cf-assert-false! "fo-spoof" (.@ r-spf admitted?)))
    (cf-assert-eq! "dvfs-10k" (compute-normalized-pareto-drift-bps 400 300 clock-ratio-bps: 7500) 10000)
    (cf-assert-eq! "dvfs-12k5" (compute-normalized-pareto-drift-bps 500 300 clock-ratio-bps: 7500) 12500)
    (cf-assert-true! "dvfs-0-ewma" (cf-rejects-error? (lambda () (compute-normalized-pareto-drift-bps 0 300))))
    (cf-assert-true! "dvfs-neg-exp" (cf-rejects-error? (lambda () (compute-normalized-pareto-drift-bps 400 -10))))
    ;; 5. Shortlist consumer shrinks eff-n-cons via fxmin(D-out, short-k) and multi-slice
    ;;    serial waves transition from completion-drain (slices == 1) to tile-lamport-overlap (slices > 1)
    (let* ((w-short (.o wave-id: 'w-short batch-m: 2 dim-in: 512 dim-mid: 512 dim-out: 4096
                        aux-dim-out: 64 shortlist-k: 64 slc-bytes: 4194304
                        prod-tier: 'hot-gpu cons-tier: 'hot-gpu prod-cow?: #f cons-cow?: #f
                        combined-sram-bytes: 24576 combined-icache-ops: 32 concurrent-sm-thrash-us: 0.0
                        producer-op: (mk-op 'q4_0 1 #f) consumer-op: (mk-op 'q6_k 1 #t)
                        fused-op: #f aux-op: (mk-op 'q8_0 1 #f)))
           (p-short (solve-wave-schedule-plan w-short dps-disjoint?: #f))
           (c-short (car (.@ p-short candidates)))
           (w-big   (.o wave-id: 'w-big batch-m: 64 dim-in: 16384 dim-mid: 16384 dim-out: 65536
                        aux-dim-out: 256 shortlist-k: 64 slc-bytes: 4194304
                        prod-tier: 'hot-gpu cons-tier: 'hot-gpu prod-cow?: #f cons-cow?: #f
                        combined-sram-bytes: 24576 combined-icache-ops: 32 concurrent-sm-thrash-us: 0.0
                        producer-op: (mk-op 'q4_0 1 #f) consumer-op: (mk-op 'q6_k 1 #f)
                        fused-op: #f aux-op: (mk-op 'q8_0 1 #f)))
           (p-big   (solve-wave-schedule-plan w-big dps-disjoint?: #f)))
      (cf-assert-true! "shortlist-adm" (.@ p-short admitted?))
      (cf-assert-true! "shortlist-shrinks-weights"
        (< (.@ c-short effective-weight-bytes) 350000))
      (cf-assert-eq! "short-single-slice" (.@ p-short chunked-m-slices) 1)
      (cf-assert-eq! "short-single-slice-drain" (.@ p-short winner-sync-mode) 'completion-drain)
      (cf-assert-true! "big-multi-slice-adm" (.@ p-big admitted?))
      (cf-assert-true! "big-multi-slice-gt1" (fx> (.@ p-big chunked-m-slices) 1))
      (cf-assert-eq! "big-multi-slice-lamport" (.@ p-big winner-sync-mode) 'tile-lamport-overlap)))

  properties:
  (list
    (cf-property 'wave-solver-pbt-winner-never-slower-than-baseline
      (gen-fixnum-range 1 32)
      (lambda (_spec batch-m)
        (let* ((w (mk-wave 'pbt-w batch-m 512 512 4096 24576 32 4194304 #f #f (mk-op 'q4_0 1 #t)))
               (p (.call WaveScheduleSolver. .solve-wave-plan w)))
          (and (.@ p admitted?)
               (<= (.@ p winner-wave-us) (.@ p split-serial-baseline-us))
               (>= (.@ p saved-vs-split-serial-us) 0.0))))
      trials: 30 seed: 29002)
    (cf-property 'wave-solver-pbt-negative-sram-always-rejected
      (gen-fixnum-range -8192 -1)
      (lambda (_spec neg-sram)
        (let* ((w (mk-wave 'pbt-neg 4 512 512 4096 neg-sram 32 4194304 #f #f (mk-op 'q4_0 1 #t)))
               (p (solve-wave-schedule-plan w)))
          (and (not (.@ p admitted?))
               (not (.call WaveScheduleSolver. .co-schedule-admissible? w #t)))))
      trials: 25 seed: 29003))

  worker-step!:
  (lambda (_ctx tid k)
    (let* ((b (fx+ 1 (fxmodulo (fx+ tid k) 4)))
           (w (mk-wave 'mt-w b 512 512 4096 24576 32 4194304 #f #f (mk-op 'q4_0 1 #t)))
           (p (.call WaveScheduleSolver. .solve-wave-plan w))
           (fo (validate-cross-node-failover-witness
                 (hash ("same_silicon_backend" #t) ("replayed_tail_tokens" (fxmodulo k 15)) ("memcmp_diff_bytes" 0))))
           (dr (compute-normalized-pareto-drift-bps 400 300 clock-ratio-bps: 7500)))
      (unless (and (.@ p admitted?) (eq? (.@ p winner-main-topology) 'fused-direct) (.@ fo admitted?) (fx= dr 10000))
        (error "concurrent wave-schedule-solver invariant failed" tid k))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((bad-w (mk-wave 'atk-w 4 512 512 4096
                           (cf-jint (cf-jref final-st "sramBytes"))
                           (cf-jint (cf-jref final-st "icacheOps"))
                           4194304 #f #f (mk-op 'q4_0 1 #t)))
           (bad-p (solve-wave-schedule-plan bad-w))
           (bad-f (validate-cross-node-failover-witness
                    (hash ("same_silicon_backend" "false")
                          ("replayed_tail_tokens" (cf-jint (cf-jref final-st "failoverTail")))
                          ("memcmp_diff_bytes" 0)))))
      (cf-assert-false! "attack-neg-sram-blocked" (.@ bad-p admitted?))
      (cf-assert-false! "attack-spoofed-fo-blocked" (.@ bad-f admitted?))
      (cf-assert-true! "attack-neg-drift-blocked"
        (cf-rejects-error? (lambda () (compute-normalized-pareto-drift-bps (cf-jint (cf-jref final-st "driftBps")) 300)))))))

(def (main . args)
  (conformance-funflow-main! WaveSolverConformanceSpec. args))
