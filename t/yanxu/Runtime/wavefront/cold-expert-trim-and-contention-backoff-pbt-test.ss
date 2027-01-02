;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Suite: Post-Harvest Cold-Expert `MADV_DONTNEED` Page-Trim (`CHF-1`),
;;; `Bucket-3` Cadence Health (`CHF-3`), and Multi-Attempt Contention Backoff
;;; Cumulative Budget (`CHF-4`).

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.))

(export cold-expert-trim-and-contention-backoff-pbt-test)

(def cold-expert-trim-and-contention-backoff-pbt-test
  (test-suite "CHF-1/3/4 Cold-Expert Trim & Contention Backoff Convergence PBT"
    (test-case "CHF-1 cold-expert-trim-action enforces mid-wave, dense, pressure & cadence invariants"
      ;; Dense (non-MoE) receiver never trims even under pressure
      (check (qsm.cold-expert-trim-action #f #f 8 1 9000 3072 2) => 0)
      ;; Active GPU decode wave NEVER trims mid-wave
      (check (qsm.cold-expert-trim-action #t #t 8 1 9000 3072 2) => 0)
      ;; Invalid zero caps fail safe (no-trim)
      (check (qsm.cold-expert-trim-action #t #f 4 0 5000 3072 2) => 0)
      (check (qsm.cold-expert-trim-action #t #f 4 1 5000 0 2) => 0)
      ;; Below cadence, below soft cap, zero VM pressure -> no trim
      (check (qsm.cold-expert-trim-action #t #f 1 3 2048 3072 0) => 0)
      ;; Cadence reached on idle MoE -> normal trim (1)
      (check (qsm.cold-expert-trim-action #t #f 3 3 2048 3072 0) => 1)
      ;; VM pressure >= 1 overrides cadence -> urgent trim (2)
      (check (qsm.cold-expert-trim-action #t #f 0 4 1800 3072 1) => 2)
      ;; RSS >= soft-cap overrides cadence -> urgent trim (2)
      (check (qsm.cold-expert-trim-action #t #f 0 4 3072 3072 0) => 2))

    (test-case "CHF-1 cold-expert-trim-governor executes wait-free evictions and tracks RSS delta"
      (let* ((rss-cur 4200)
             (vmp-cur 0)
             (ev-calls 0)
             (spans (list (vector "/tmp/fake-moe.gguf" 4096 (* 64 1024 1024))
                          (vector "/tmp/fake-moe.gguf" (* 128 1024 1024) (* 64 1024 1024))))
             (gov (qsm.create-cold-expert-trim-governor
                    #f
                    trim-cadence: 2
                    rss-soft-cap-mib: 4096
                    expert-spans: spans
                    rss-mib-fn: (lambda () rss-cur)
                    vm-pressure-fn: (lambda () vmp-cur)
                    evict-range-fn: (lambda (_p _o _n)
                                      (set! ev-calls (fx+ ev-calls 1))
                                      (set! rss-cur (fxmax 1200 (fx- rss-cur 900)))
                                      0))))
        ;; Mid-wave MUST NOT evict even though rss-cur=4200 >= 4096
        (let ((r0 (qsm.cold-expert-trim-governor-after-harvest!
                    gov verifies-added: 1 active-decode-wave?: #t)))
          (check (qsm.cold-expert-trim-report-action-code r0) => 0)
          (check ev-calls => 0))
        ;; Idle post-harvest with rss=4200 >= 4096 -> urgent trim (2), evicts both spans
        (let ((r1 (qsm.cold-expert-trim-governor-after-harvest!
                    gov verifies-added: 0 active-decode-wave?: #f)))
          (check (qsm.cold-expert-trim-report-action-code r1) => 2)
          (check (qsm.cold-expert-trim-report-spans-evicted r1) => 2)
          (check (qsm.cold-expert-trim-report-rss-before-mib r1) => 4200)
          (check (qsm.cold-expert-trim-report-rss-after-mib r1) => 2400)
          (check ev-calls => 2))
        ;; Below soft cap (2400 < 4096) & verifies=1 < cadence=2 -> no trim
        (let ((r2 (qsm.cold-expert-trim-governor-after-harvest!
                    gov verifies-added: 1 active-decode-wave?: #f)))
          (check (qsm.cold-expert-trim-report-action-code r2) => 0))
        ;; Second verify hits cadence=2 -> normal trim (1)
        (let ((r3 (qsm.cold-expert-trim-governor-after-harvest!
                    gov verifies-added: 1 active-decode-wave?: #f)))
          (check (qsm.cold-expert-trim-report-action-code r3) => 1)
          (check (qsm.cold-expert-trim-report-spans-evicted r3) => 2))
        (let ((st (qsm.cold-expert-trim-governor-stats gov)))
          (check (cdr (assq 'is-moe st)) => #t)
          (check (cdr (assq 'trims-executed st)) => 2)
          (check (cdr (assq 'urgent-trims st)) => 1)
          (check (cdr (assq 'spans-evicted st)) => 4)
          (check (cdr (assq 'bytes-advised-mib st)) => 256))))

    (test-case "CHF-3 bucket3-cadence-telemetry-healthy? catches tail & interval breaches"
      (check (qsm.bucket3-cadence-telemetry-healthy? 8 16 0 0) => #t)
      (check (qsm.bucket3-cadence-telemetry-healthy? 8 16 3 8) => #t)
      (check (qsm.bucket3-cadence-telemetry-healthy? 8 16 9 9) => #f)
      (check (qsm.bucket3-cadence-telemetry-healthy? 8 16 3 10) => #f)
      (check (qsm.bucket3-cadence-telemetry-healthy? 16 16 0 0) => #f)
      (check (qsm.bucket3-cadence-telemetry-healthy? 0 16 0 0) => #f))

    (test-case "CHF-4 cumulative contention backoff budget matches geometric retry execution"
      ;; Exact boundary & canonical default check (8 attempts = 7 waits: 250+500+1000+2000*4 = 9750)
      (check (qsm.contention-backoff-total-budget-ms 8 250 2000) => 9750)
      (check (qsm.contention-backoff-total-budget-ms 4 250 2000) => 1750)
      (check (qsm.contention-backoff-total-budget-ms 1 250 2000) => 0)
      (check (qsm.contention-backoff-total-budget-ms 17 250 2000) => 0)
      (check (qsm.contention-backoff-total-budget-ms 8 0 2000) => 0)
      (check (qsm.contention-backoff-total-budget-ms 8 500 400) => 0)
      ;; Deterministic 200-sample PBT over valid backoff configurations
      (let lp ((s 1337) (i 0))
        (when (fx< i 200)
          (let* ((s1   (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))
                 (ma   (fx+ 2 (fxmodulo s1 15)))
                 (s2   (bitwise-and (+ (* s1 1103515245) 12345) #x3fffffff))
                 (base (fx+ 50 (fxmodulo s2 500)))
                 (s3   (bitwise-and (+ (* s2 1103515245) 12345) #x3fffffff))
                 (cap  (fx+ base (fxmodulo s3 4000)))
                 (bud  (qsm.contention-backoff-total-budget-ms ma base cap)))
            (check (>= bud (* (- ma 1) base)) => #t)
            (check (<= bud (* (- ma 1) cap)) => #t)
            (lp s3 (fx+ i 1)))))
      ;; Multi-attempt backoff loop converges on attempt 4 with exact CHF-4 wait sum 1750 ms
      (let ((tries 0) (waits '()))
        (let-values (((ok? hdl att total-w)
                      (efed.epistemic-bucket3-acquire-lease-with-backoff!
                        "/tmp/nonexistent-gemma4.gguf" 2048
                        max-attempts: 8 base-backoff-ms: 250 cap-backoff-ms: 2000
                        acquire-fn: (lambda ()
                                      (set! tries (fx+ tries 1))
                                      (if (fx< tries 4)
                                        (error "reject-transient-cross-process-uma-busy")
                                        'lease-acquired-after-contention))
                        wait-fn: (lambda (ms) (set! waits (cons ms waits))))))
          (check ok? => #t)
          (check hdl => 'lease-acquired-after-contention)
          (check att => 4)
          (check (reverse waits) => '(250 500 1000))
          (check total-w => (qsm.contention-backoff-total-budget-ms 4 250 2000)))))))
