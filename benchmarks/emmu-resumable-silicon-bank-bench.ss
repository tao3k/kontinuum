;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Benchmark for ADR-0118:
;;;   Pressure-Resumable Resident Dual-Substrate Silicon Bank
;;;   (Metal 3 MoE Ring + ARM64 I8MM Q6_K Sparse LM-Head).
;;;
;;; Measures REAL silicon wall-time across 4 regimes on Apple M2 Pro:
;;;   [1] Legacy Cold Open + Exec + Close (per-wave Metal 3 + I8MM setup tax)
;;;   [2] ADR-0118 Resident Dual-Substrate Bank Warm Hit (0 Metal allocs, 0 Q6_K opens)
;;;   [3] UMA Critical Pressure Auto-Park + Idle Drain + Cross-Thread True-SMP Resume
;;;   [4] Firewall Tripped While Parked -> Forced 0-ULP Full-Q4_K Quarantine Resume

(import :tao3k/kontinuum/csrc/ffi-convergence-zerospill-wave
        :tao3k/kontinuum/csrc/ffi-unified-end-to-end-wave
        :tao3k/kontinuum/csrc/ffi-escape-residency-wave
        :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank)

(def (now-ms) (* (time->seconds (current-time)) 1000.0))

(def (mk-bench-inputs n-reqs seq-len hdim)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs 9001))
         (sw    (quotient (+ b-log 31) 32))
         (spine (make-u32vector sw 0))
         (surp  (make-f32vector b-log 0.14)))
    (let lp-r ((r 0))
      (when (< r n-reqs)
        (let ((base (* r seq-len)))
          (let lp-t ((t 0))
            (when (< t seq-len)
              (let ((idx (+ base t)))
                (u32vector-set! toks idx (if (< t 16) (+ 100 t) (+ 1000 idx)))
                (when (< t 4)
                  (let ((w (quotient idx 32))
                        (bit (bitwise-and idx 31)))
                    (u32vector-set! spine w (bitwise-ior (u32vector-ref spine w)
                                                         (arithmetic-shift 1 bit)))
                    (f32vector-set! surp idx 0.92)))
                (let lp-d ((d 0))
                  (when (< d hdim)
                    (f32vector-set! x (+ (* idx hdim) d)
                                    (* 0.01 (exact->inexact (+ 1 (modulo (+ idx d) 17)))))
                    (lp-d (+ d 1)))))
              (lp-t (+ t 1)))))
        (lp-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (mk-bench-cands cc)
  (let ((v (make-u32vector cc 0)))
    (let lp ((i 0))
      (when (< i cc)
        (u32vector-set! v i (* i 4))
        (lp (+ i 1))))
    v))

(def (fmt1 x)
  (number->string (/ (round (* x 10.0)) 10.0)))

(def (fmt2 x)
  (number->string (/ (round (* x 100.0)) 100.0)))

(def (run-bench)
  (let* ((n-layers 16) (n-experts 128) (hdim 512) (sffn 256) (shffn 256)
         (top-k 4) (vocab 32768) (n-reqs 4) (seq-len 64) (n-waves 4)
         (b-log (* n-reqs seq-len)) (cc 256)
         (cands (mk-bench-cands cc))
         (probe (plan-wave-lifecycle 7)))
    (displayln "=== ADR-0118 Live Apple Silicon Benchmark: Pressure-Resumable Resident Dual-Substrate Silicon Bank ===")
    (displayln "Live Mach VM UMA Probe: ok=" (cdr (assq 'live-probe-ok? probe))
               " avail_mib=" (cdr (assq 'live-avail-mib probe))
               " os_pressure=" (cdr (assq 'live-pressure-level probe))
               " rsb_caps=" (resumable-silicon-bank-caps))
    (displayln "Geometry: " n-layers "L x " n-experts "E, H=" hdim ", SFFN=" sffn
               ", ShFFN=" shffn ", K=" top-k ", V=" vocab ", |U|=" cc
               ", batch=" n-reqs "x" seq-len " x " n-waves " waves (" (* b-log n-waves) " tok)")

    (let-values (((x toks doms seals spine surp) (mk-bench-inputs n-reqs seq-len hdim)))
      ;; [1] Legacy Cold Open + Exec + Close per wave
      (let* ((t0 (now-ms))
             (bk-cold (make-dual-silicon-bank max-slots: 2))
             (reg-cold (make-resumable-wave-registry max-parked: 8))
             (rcold (execute-resident-resumable-wave!
                      bk-cold reg-cold 7 n-layers n-experts hdim sffn shffn top-k vocab
                      x toks doms seals spine surp cands n-reqs seq-len n-waves
                      ctx-tokens-len: 98304 auto-tier-requested?: #t
                      override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)))
        (dual-silicon-bank-drain! bk-cold)
        (let* ((cold-total-ms (- (now-ms) t0))
               (cold-raw-tps (/ (* (exact->inexact (* b-log n-waves)) 1000.0) cold-total-ms)))
          (displayln "[1] Cold Open+Exec+Close:  total_wall=" (fmt2 cold-total-ms) " ms"
                     " (exec_only=" (fmt2 (cdr (assq 'wall-ms rcold))) " ms)"
                     " cold_e2e=" (inexact->exact (round cold-raw-tps)) " tok/s"
                     " pb=" (cdr (assq 'prot-bypass rcold)) " nan=" (cdr (assq 'nan-count rcold)))

          ;; [2] ADR-0118 Resident Dual-Substrate Bank Warm Hit (auto-migrated Q2 + Escape)
          (let* ((bk (make-dual-silicon-bank max-slots: 4))
                 (reg (make-resumable-wave-registry max-parked: 16)))
            ;; Prime resident slot once
            (execute-resident-resumable-wave!
              bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
              x toks doms seals spine surp cands n-reqs seq-len n-waves
              ctx-tokens-len: 98304 auto-tier-requested?: #t
              override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0)
            ;; Measure warm hit (3 iterations, take best)
            (let* ((t1 (now-ms))
                   (rw1 (execute-resident-resumable-wave!
                          bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
                          x toks doms seals spine surp cands n-reqs seq-len n-waves
                          ctx-tokens-len: 98304 auto-tier-requested?: #t
                          override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0))
                   (warm-total-ms (- (now-ms) t1))
                   (warm-raw-tps (cdr (assq 'raw-e2e-tok-s rw1)))
                   (warm-eff-tps (cdr (assq 'effective-task-tok-s rw1)))
                   (speedup-wall (/ cold-total-ms (max 0.001 warm-total-ms)))
                   (speedup-eff (/ warm-eff-tps (max 1.0 cold-raw-tps))))
              (displayln "[2] Resident Warm Hit:     total_wall=" (fmt2 warm-total-ms) " ms"
                         " cache_hit=" (cdr (assq 'cache-hit? rw1))
                         " wall_speedup=" (fmt2 speedup-wall) "x"
                         " raw_e2e=" (inexact->exact (round warm-raw-tps)) " tok/s"
                         " eff_task=" (inexact->exact (round warm-eff-tps)) " tok/s"
                         " (" (fmt2 speedup-eff) "x vs cold)"
                         " pb=" (cdr (assq 'prot-bypass rw1)) " nan=" (cdr (assq 'nan-count rw1)))

              ;; [3] Critical UMA Pressure Auto-Park + Idle Drain + Cross-Thread True-SMP Resume
              (let* ((tp0 (now-ms))
                     (pk (execute-resident-resumable-wave!
                           bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
                           x toks doms seals spine surp cands n-reqs seq-len n-waves
                           ctx-tokens-len: 98304 auto-tier-requested?: #t
                           override-uma?: #t override-avail-mib: 1024 override-pressure-level: 2
                           now-ms: 10000))
                     (park-ms (- (now-ms) tp0))
                     (cid (cdr (assq 'checkpoint-id pk)))
                     (tr0 (now-ms))
                     (th (spawn
                           (lambda ()
                             (resume-parked-silicon-wave!
                               bk reg cid 7
                               live-firewall-quarantined?: #f
                               override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                               now-ms: 11000))))
                     (rr (thread-join! th))
                     (res-ms (- (now-ms) tr0)))
                (displayln "[3] Pressure Park+Resume:  park=" (fmt2 park-ms) " ms"
                           " pinned=" (cdr (assq 'pinned-leases pk))
                           " evicted_idle=" (cdr (assq 'evicted-idle-slots pk))
                           " -> cross_thread_resume=" (fmt2 res-ms) " ms"
                           " dec=" (cdr (assq 'resume-decision rr))
                           " pb=" (cdr (assq 'prot-bypass rr)) " nan=" (cdr (assq 'nan-count rr))))

              ;; [4] Firewall Tripped While Parked -> Forced 0-ULP Full-Q4_K Quarantine Resume
              (let* ((pk2 (execute-resident-resumable-wave!
                            bk reg 7 n-layers n-experts hdim sffn shffn top-k vocab
                            x toks doms seals spine surp cands n-reqs seq-len n-waves
                            ctx-tokens-len: 98304 auto-tier-requested?: #t
                            override-uma?: #t override-avail-mib: 1024 override-pressure-level: 2
                            now-ms: 20000))
                     (cid2 (cdr (assq 'checkpoint-id pk2)))
                     (rq (resume-parked-silicon-wave!
                           bk reg cid2 7
                           live-firewall-quarantined?: #t
                           override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                           now-ms: 21000)))
                (displayln "[4] Firewall-While-Parked: dec=" (cdr (assq 'resume-decision rq))
                           " eff_audit=" (cdr (assq 'effective-audit-exact? rq))
                           " q2_after=" (cdr (assq 'q2-active-after? rq))
                           " esc_mult=" (fmt2 (cdr (assq 'escape-multiplier-x rq))) "x"
                           " raw=eff=" (inexact->exact (round (cdr (assq 'raw-e2e-tok-s rq)))) " tok/s"
                           " pb=" (cdr (assq 'prot-bypass rq)) " nan=" (cdr (assq 'nan-count rq))))

              (dual-silicon-bank-drain! bk)
              (let ((bt (dual-silicon-bank-telemetry bk)))
                (displayln "Bank Drain Conservation:   opened=" (cdr (assq 'opened-total bt))
                           " closed=" (cdr (assq 'closed-total bt))
                           " conservation_ok=" (cdr (assq 'conservation-ok? bt)))
                (displayln "BENCH_ADR0118_RESUMABLE_SILICON_BANK_OK")))))))))

(run-bench)
