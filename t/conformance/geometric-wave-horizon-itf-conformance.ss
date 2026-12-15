;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/geometric_wave_horizon_spec.qnt` directly to the REAL
;;; production Gerbil modules:
;;;   - `runtime/decode/geometric-wave-horizon.ss`
;;;   - `runtime/decode/epistemic-wave-governor.ss`
;;;
;;; Replays every Quint-generated ITF trace against live `dyadic-prewarm-coordinator`,
;;; geometric survival & optimal-stopping selectors, cost-optimal prefill DP, and
;;; `epistemic-wave-governor` + `shape-plan-memo`; plus executes live red-team
;;; boundary and concurrency probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/decode/geometric-wave-horizon
        :tao3k/kontinuum/runtime/decode/epistemic-wave-governor)

(def (jref obj key)
  (cond
   ((hash-table? obj) (hash-get obj key))
   ((pair? obj)
    (let ((p (assoc key obj)))
      (if p (cdr p) #f)))
   ((object? obj)
    (let ((p (assoc key (json->alist obj))))
      (if p (cdr p) #f)))
   (else #f)))

(def (jint v)
  (cond
   ((integer? v) (inexact->exact v))
   ((string? v) (string->number v))
   ((or (hash-table? v) (pair? v) (object? v))
    (let ((bi (jref v "#bigint")))
      (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
   (else 0)))

(def (jlist v)
  (cond
   ((vector? v) (vector->list v))
   ((list? v) v)
   (else '())))

(def (fail! msg . args)
  (display "CONFORMANCE-FAIL: ")
  (display msg)
  (for-each (lambda (a) (display " ") (write a)) args)
  (newline)
  (exit 1))

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (fail! label 'actual actual 'expected expected)))

(def (alist-ref xs key)
  (let ((p (assq key xs)))
    (if p (cdr p) #f)))

(def (list->s32v xs)
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((i 0) (r xs))
      (unless (null? r)
        (s32vector-set! v i (car r))
        (lp (fx+ i 1) (cdr r))))
    v))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (jlist (jref doc "states"))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let ((coord   (create-dyadic-prewarm-coordinator 'itf-dyadic-prewarm))
          (gov     (create-epistemic-wave-governor 'itf-wave-gov 7500))
          (prev-closed #f)
          (prev-pol    1)
          (prev-prew   0)
          (prev-pcr    0)
          (prev-ep     1)
          (prev-waves  0)
          (prev-tot    0))
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st       (car xs))
                 (q-closed (and (jref st "closed") #t))
                 (q-cevs   (jint (jref st "closeEvents")))
                 (q-ep     (jint (jref st "epoch")))
                 (q-pol    (jint (jref st "policyRev")))
                 (q-prev   (jint (jref st "prewarmRev")))
                 (q-pcnt   (jint (jref st "prewarmCount")))
                 (q-pgpu   (jint (jref st "prewarmGpuWaves")))
                 (q-surv   (jint (jref st "survivalBp")))
                 (q-lats   (map jint (jlist (jref st "latsUs"))))
                 (q-waves  (jint (jref st "wavesSelected")))
                 (q-pcr    (jint (jref st "postCloseRejected")))
                 (q-lastb  (jint (jref st "lastSelectedB")))
                 (q-cap    (jint (jref st "lastSelectedCap")))
                 (q-effp   (jint (jref st "lastEffP")))
                 (q-ptot   (jint (jref st "lastPrefillTotal")))
                 (q-pdp    (jint (jref st "lastPrefillDpCost")))
                 (q-pgrd   (jint (jref st "lastPrefillGreedyCost")))
                 (q-psum   (jint (jref st "lastPrefillSum")))
                 (lat-v    (list->vector q-lats))
                 (lat-s32  (list->s32v q-lats)))
            (assert-eq! 'quint-prewarm-gpu-zero q-pgpu 0)
            (assert-eq! 'quint-lats-len (length q-lats) 6)
            (assert-eq! 'quint-canonical-lastb (gwh-canonical-batch? q-lastb) #t)
            (assert-eq! 'quint-canonical-gov-lastb (canonical-batch? q-lastb) #t)
            ;; Verify exact prefill DP parity with Quint on every step
            (let* ((chunks (plan-optimal-prefill-chunks q-ptot))
                   (csum   (apply + chunks))
                   (ccost  (prefill-partition-cost-us chunks)))
              (assert-eq! 'prefill-sum-parity csum q-psum)
              (assert-eq! 'prefill-sum-total csum q-ptot)
              (assert-eq! 'prefill-dp-cost-parity ccost q-pdp)
              (assert-eq! 'prefill-dp-le-greedy (fx<= ccost q-pgrd) #t))
            ;; Verify exact geometric survival & batch selector parity on live vector & governor
            (let ((sel-gwh (if q-closed 1 (select-geometric-optimal-batch lat-v q-effp q-cap)))
                  (sel-gov (if q-closed 1 (select-optimal-canonical-batch lat-s32 q-effp q-cap))))
              (assert-eq! 'selector-gwh-gov-parity sel-gwh sel-gov)
              (when (fx> q-waves prev-waves)
                (assert-eq! 'selector-quint-parity sel-gwh q-lastb)))
            ;; Replay stateful transitions onto live `dyadic-prewarm-coordinator` & `epistemic-wave-governor`
            (when (fx> idx 0)
              (when (fx> q-pol prev-pol)
                (assert-eq! 'bump-pol-step (fx- q-pol prev-pol) 1)
                (let ((nr (dyadic-prewarm-bump-policy-rev! coord)))
                  (assert-eq! 'bump-pol-rev nr q-pol)))
              (when (and q-closed (not prev-closed))
                (assert-eq! 'coord-close-first (dyadic-prewarm-close! coord) #t)
                (assert-eq! 'gov-close-first (epistemic-wave-governor-close! gov) #t))
              (when (fx> q-pcnt prev-prew)
                (assert-eq! 'prewarm-step-one (fx- q-pcnt prev-prew) 1)
                (let ((rc0 (alist-ref (dyadic-prewarm-stats coord) 'compiled-replay-psos)))
                  (assert-eq! 'prewarm-run-ok (dyadic-prewarm-run! coord (lambda () '(8 . 2))) 'prewarmed)
                  (assert-eq! 'prewarm-replay-psos-inc
                    (alist-ref (dyadic-prewarm-stats coord) 'compiled-replay-psos) (fx+ rc0 2)))
                ;; Idempotent repeat at same policy-rev must be `'already-warm`
                (assert-eq! 'prewarm-idempotent (dyadic-prewarm-run! coord (lambda () (fail! "should-not-rerun"))) 'already-warm))
              (when (fx> q-pcr prev-pcr)
                (assert-eq! 'post-close-reject-step (fx- q-pcr prev-pcr) 1)
                (assert-eq! 'prewarm-post-close (dyadic-prewarm-run! coord (lambda () (fail! "post-close-invoked"))) 'closed))
              (when (fx> q-ep prev-ep)
                (assert-eq! 'gov-reset-ep (epistemic-wave-governor-reset! gov) q-ep)))
            ;; Assert exact live coordinator stats match Quint state
            (let ((st-c (dyadic-prewarm-stats coord)))
              (assert-eq! 'coord-closed (alist-ref st-c 'closed) q-closed)
              (assert-eq! 'coord-close-count (alist-ref st-c 'close-count) q-cevs)
              (assert-eq! 'coord-policy-rev (alist-ref st-c 'policy-rev) q-pol)
              (assert-eq! 'coord-prewarm-rev (alist-ref st-c 'prewarm-rev) q-prev)
              (assert-eq! 'coord-prewarm-count (alist-ref st-c 'prewarm-count) q-pcnt)
              (assert-eq! 'coord-prewarm-gpu (alist-ref st-c 'prewarm-gpu-waves) 0)
              (assert-eq! 'coord-post-close (alist-ref st-c 'post-close-rejected) q-pcr)
              (assert-eq! 'coord-rev-fn (dyadic-prewarm-policy-rev coord) q-pol))
            (set! prev-closed q-closed)
            (set! prev-pol q-pol)
            (set! prev-prew q-prev)
            (set! prev-pcr q-pcr)
            (set! prev-ep q-ep)
            (set! prev-waves q-waves)
            (set! prev-tot q-ptot)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Red-team Probe 1: Exact boundary math, dual-weight SRAM occupancy, governor
;; lifecycle (`begin-turn!`, `observe-wave!`, `reset!`, `close!`), and `shape-plan-memo`.
(def (probe-boundary-and-governor-math!)
  ;; 1. Geometric survival & censoring-aware estimator boundaries
  (assert-eq! 'geom-b1 (expected-geometric-tokens-bp 1 8000) +gwh-bp-scale+)
  (assert-eq! 'geom-p0 (expected-geometric-tokens-bp 16 0) +gwh-bp-scale+)
  (assert-eq! 'geom-pneg (expected-geometric-tokens-bp 8 -500) +gwh-bp-scale+)
  (assert-eq! 'geom-pover (expected-geometric-tokens-bp 4 20000) 40000)
  (assert-eq! 'geom-p5000 (expected-geometric-tokens-bp 4 5000) 18750)
  (assert-eq! 'obs-miss-tail-inv
              (observe-geometric-survival-bp 2 7)
              (observe-geometric-survival-bp 2 31))
  (assert-eq! 'obs-miss-exact (observe-geometric-survival-bp 2 7) 6666)
  (assert-eq! 'obs-full-censor (observe-geometric-survival-bp 7 7) +gwh-bp-scale+)
  (assert-eq! 'obs-neg-draft (observe-geometric-survival-bp 0 0) 0)
  (assert-eq! 'ewma-blend-clamp (gwh-ewma-blend 5000 999999 0 10000) 6250)
  (assert-eq! 'ewma-blend-lo (gwh-ewma-blend 5000 -100 1000 10000) 4000)
  ;; 2. Match depth confidence & conservative fusion
  (assert-eq! 'depth-tree-0 (match-depth->confidence-bp 0 #t) 5500)
  (assert-eq! 'depth-tree-4 (match-depth->confidence-bp 4 #t) 8900)
  (assert-eq! 'depth-lin-0 (match-depth->confidence-bp 0 #f) 0)
  (assert-eq! 'depth-lin-1 (match-depth->confidence-bp 1 #f) 4500)
  (assert-eq! 'depth-lin-2 (match-depth->confidence-bp 2 #f) 6800)
  (assert-eq! 'depth-lin-6 (match-depth->confidence-bp 6 #f) 9700)
  (assert-eq! 'fuse-cap-by-conf (fuse-survival-confidence-bp 9000 4000) 4000)
  (assert-eq! 'fuse-blend-below-conf (fuse-survival-confidence-bp 2000 8000) 5000)
  ;; 3. Floor canonical, slot mapping, inverted-latency zero guard, prefill DP caps
  (for-each
    (lambda (pr)
      (assert-eq! 'gwh-floor (gwh-floor-canonical-batch (car pr)) (cdr pr))
      (assert-eq! 'gov-floor (floor-canonical-batch (car pr)) (cdr pr)))
    '((0 . 1) (1 . 1) (2 . 2) (3 . 2) (4 . 4) (7 . 4) (8 . 8) (15 . 8) (16 . 16) (31 . 16) (32 . 32) (40 . 32)))
  (assert-eq! 'slot-1 (gwh-batch->slot 1) 0)
  (assert-eq! 'slot-32 (gwh-batch->slot 32) 5)
  (assert-eq! 'inv-lat-zero-guard (select-geometric-optimal-batch '#(30000 10000 10000 10000 10000 10000) 0 32) 1)
  (assert-eq! 'sub-min-lat-clamped (select-geometric-optimal-batch '#(100 100 100 100 100 100) 8000 8) 8)
  (assert-eq! 'prefill-cliff-44 (plan-optimal-prefill-chunks 44) '(32 12))
  (assert-eq! 'prefill-cliff-56 (plan-optimal-prefill-chunks 56) '(56))
  (assert-eq! 'prefill-small-cap (plan-optimal-prefill-chunks 50 16) '(16 16 16 2))
  (assert-eq! 'prefill-large-cap (plan-optimal-prefill-chunks 140 128) '(128 12))
  ;; 4. Dual-weight SRAM occupancy
  (assert-eq! 'tgs-zero-tile (tgs-per-core-estimate 32768 0) 4)
  (assert-eq! 'tgs-compact (tgs-per-core-estimate 32768 5760) 5)
  (assert-eq! 'tgs-oversize (tgs-per-core-estimate 32768 65536) 1)
  (assert-eq! 'penalty-single (dual-weight-occupancy-penalty-bp 1 16384 32768) 10000)
  (assert-eq! 'penalty-dual-ok (dual-weight-occupancy-penalty-bp 2 8192 32768) 10000)
  (assert-eq! 'penalty-dual-over (dual-weight-occupancy-penalty-bp 2 8193 32768) 12500)
  ;; 5. Live `epistemic-wave-governor` warm-mask, winsorized EWMA, begin-turn, reset, close
  (let* ((init-l (s32vector 17500 22000 31500 43000 63000 115000))
         (gov    (create-epistemic-wave-governor 'probe-gov 9000 init-l)))
    (assert-eq! 'gov-cap-clamp (effective-wave-batch-cap -3 5 10 32) 1)
    (assert-eq! 'gov-cap-min (effective-wave-batch-cap 11 7 6 32) 6)
    (assert-eq! 'gov-clamp-lo (clamp-bounded-fixnum 5 10 100) 10)
    (assert-eq! 'gov-clamp-mid (clamp-bounded-fixnum 50 10 100) 50)
    (assert-eq! 'gov-clamp-hi (clamp-bounded-fixnum 200 10 100) 100)
    (let-values (((b1 ep1) (epistemic-wave-governor-select-batch! gov 11 31 64 32)))
      (assert-eq! 'gov-sel-b1-canon (canonical-batch? b1) #t)
      (assert-eq! 'gov-sel-ep1 ep1 1)
      ;; First observe warms bucket without mutating latency, updates alpha
      (let ((l-before (epistemic-wave-governor-bucket-lat-us gov b1)))
        (assert-eq! 'gov-obs-warm (epistemic-wave-governor-observe-wave! gov ep1 b1 1 500000) #t)
        (assert-eq! 'gov-obs-cold-skip (epistemic-wave-governor-bucket-lat-us gov b1) l-before)
        ;; Second observe applies winsorized EWMA (clamped to 2 * old)
        (assert-eq! 'gov-obs-ewma (epistemic-wave-governor-observe-wave! gov ep1 b1 1 500000) #t)
        (assert-eq! 'gov-obs-ewma-val
                    (epistemic-wave-governor-bucket-lat-us gov b1)
                    (ewma-blend-fixnum l-before (fxmin +wave-max-lat-us+ (fx* l-before 2))
                                       +wave-min-lat-us+ +wave-max-lat-us+)))
      ;; Reset bumps epoch, sets alpha=5000; stale epoch rejected
      (assert-eq! 'gov-reset (epistemic-wave-governor-reset! gov) 2)
      (assert-eq! 'gov-reset-alpha (epistemic-wave-governor-alpha-bp gov) 5000)
      (assert-eq! 'gov-stale-rej (epistemic-wave-governor-observe-wave! gov ep1 b1 1 30000) #f)
      ;; begin-turn! rearms alpha < 6500 back to 6500
      (assert-eq! 'gov-rearm (epistemic-wave-governor-begin-turn! gov) 6500)
      ;; close! exact-once; post-close reset/select/observe fail closed
      (assert-eq! 'gov-close-1 (epistemic-wave-governor-close! gov) #t)
      (assert-eq! 'gov-close-2 (epistemic-wave-governor-close! gov) #f)
      (assert-eq! 'gov-closed? (epistemic-wave-governor-closed? gov) #t)
      (assert-eq! 'gov-reset-closed (epistemic-wave-governor-reset! gov) 2)
      (let-values (((bc _epc) (epistemic-wave-governor-select-batch! gov 31 31 64 32)))
        (assert-eq! 'gov-closed-b1 bc 1))
      (let ((tel (epistemic-wave-governor-telemetry gov)))
        (assert-eq! 'gov-tel-conserve
                    (alist-ref tel 'waves-governed)
                    (fx+ (alist-ref tel 'b1-waves) (alist-ref tel 'batched-waves)))
        (assert-eq! 'gov-tel-snaps (fx>= (alist-ref tel 'canonical-snaps) 1) #t))))
  (displayln "[REFUTE-PROBE] kind=boundary id=geometric-wave-horizon:boundary-occupancy-and-governor-math"))

;; Red-team Probe 2: Deterministic stale-revision `shape-plan-memo` poisoning defense
;; + multi-thread concurrent stress over `dyadic-prewarm-coordinator` & `epistemic-wave-governor`.
(def (probe-concurrent-prewarm-and-shape-memo!)
  ;; 1. Deterministic concurrent stale-revision cache-poisoning trap:
  ;; Thread 1 enters `solve-fn` at rev=1, signals `entered`, waits on `bumped`,
  ;; returns stale `'plan-rev-1`; Thread 2 bumps rev to 2 before releasing Thread 1.
  ;; The fixed `%shape-memo-slow-solve!` must discard `'plan-rev-1` and re-solve `'plan-rev-2`!
  (let* ((memo    (create-shape-plan-memo 'stale-poison-memo))
         (entered (make-completion 'memo-entered))
         (bumped  (make-completion 'memo-bumped))
         (calls   (make-atomic-fxbox 0))
         (t1      (spawn
                    (lambda ()
                      (shape-plan-memo-get-or-solve!
                        memo '(linear q4 8 2560 2560)
                        (lambda ()
                          (let ((c (fx+ (atomic-fxbox-fetch-add! calls 1 (memory-order acquire-release)) 1)))
                            (if (fx= c 1)
                              (begin
                                (completion-try-post! entered #t)
                                (completion-wait! bumped)
                                'plan-rev-1-stale)
                              'plan-rev-2-fresh)))))))
         (t2      (spawn
                    (lambda ()
                      (completion-wait! entered)
                      (let ((r (shape-plan-memo-bump-rev! memo)))
                        (completion-try-post! bumped #t)
                        r)))))
    (let ((v1 (thread-join! t1))
          (r2 (thread-join! t2)))
      (assert-eq! 'memo-bumped-to-2 r2 2)
      (assert-eq! 'memo-live-rev-2 (shape-plan-memo-current-rev memo) 2)
      (assert-eq! 'memo-no-stale-return v1 'plan-rev-2-fresh)
      (assert-eq! 'memo-subsequent-hit-fresh
                  (shape-plan-memo-get-or-solve!
                    memo '(linear q4 8 2560 2560)
                    (lambda () (fail! "should-have-cached-fresh-rev-2")))
                  'plan-rev-2-fresh)
      (let ((st (shape-plan-memo-stats memo)))
        (assert-eq! 'memo-stats-rev (alist-ref st 'seen-rev) 2)
        (assert-eq! 'memo-stats-entries (alist-ref st 'entries) 1)
        (assert-eq! 'memo-stats-hits (alist-ref st 'hits) 1))))
  ;; 2. Concurrent 5-thread stress on `dyadic-prewarm-coordinator` + `epistemic-wave-governor`
  ;; asserting atomic linearizable snapshots (zero torn stats / zero conservation drift).
  (let* ((coord (create-dyadic-prewarm-coordinator 'stress-coord))
         (gov   (create-epistemic-wave-governor 'stress-gov 7000))
         (viol  (make-atomic-fxbox 0))
         (ts    (list
                  (spawn (lambda ()
                           (do ((i 0 (fx+ i 1))) ((fx= i 120))
                             (dyadic-prewarm-run! coord (lambda () '(4 . 1)))
                             (let-values (((b ep) (epistemic-wave-governor-select-batch! gov 15 31 64 32)))
                               (epistemic-wave-governor-observe-wave! gov ep b 3 35000)))))
                  (spawn (lambda ()
                           (do ((i 0 (fx+ i 1))) ((fx= i 120))
                             (dyadic-prewarm-run! coord (lambda () '(4 . 1)))
                             (let-values (((b ep) (epistemic-wave-governor-select-batch! gov 7 31 64 32 7600)))
                               (epistemic-wave-governor-observe-wave! gov ep b 2 28000)))))
                  (spawn (lambda ()
                           (do ((i 0 (fx+ i 1))) ((fx= i 20))
                             (dyadic-prewarm-bump-policy-rev! coord)
                             (epistemic-wave-governor-reset! gov))))
                  (spawn (lambda ()
                           (do ((i 0 (fx+ i 1))) ((fx= i 200))
                             (let* ((cs (dyadic-prewarm-stats coord))
                                    (cl (alist-ref cs 'closed))
                                    (cc (alist-ref cs 'close-count))
                                    (pr (alist-ref cs 'policy-rev))
                                    (wr (alist-ref cs 'prewarm-rev))
                                    (wc (alist-ref cs 'prewarm-count))
                                    (gw (alist-ref cs 'prewarm-gpu-waves))
                                    (gt (epistemic-wave-governor-telemetry gov))
                                    (wg (alist-ref gt 'waves-governed))
                                    (b1 (alist-ref gt 'b1-waves))
                                    (bt (alist-ref gt 'batched-waves)))
                               (unless (and (fx= gw 0)
                                            (fx<= wr pr)
                                            (fx<= wc wr)
                                            (if cl (fx= cc 1) (fx= cc 0))
                                            (fx= wg (fx+ b1 bt)))
                                 (atomic-fxbox-fetch-add! viol 1 (memory-order relaxed))))))))))
    (for-each thread-join! ts)
    (assert-eq! 'stress-close-coord (dyadic-prewarm-close! coord) #t)
    (assert-eq! 'stress-close-gov (epistemic-wave-governor-close! gov) #t)
    (assert-eq! 'stress-zero-torn-violations (atomic-fxbox-ref viol (memory-order acquire)) 0))
  (displayln "[REFUTE-PROBE] kind=concurrency id=geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"))

(def (main . args)
  (when (null? args)
    (fail! "usage: gxi t/conformance/geometric-wave-horizon-itf-conformance.ss <trace.itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-and-governor-math!)
  (probe-concurrent-prewarm-and-shape-memo!)
  (display "CONFORMANCE-OK geometric-wave-horizon\n"))
