;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Suite: ADR-0059 Stage XI-A Closed-Loop POO Online
;;; Self-Tuning Controller (`server/scheduler-plane/online-profile-tuner.ss`) & Live SRFI-226
;;; Hard-Watermark (92%) Delimited-Continuation Request Preemption & Resume.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner)

(export online-tuner-and-preemption-test)

(def (%mk-tuner-env)
  (let* ((tok-path (string-append "/tmp/kont-tuner-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  (string-append
                    "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                    "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                    "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                    "},\"merges\":[]}}")
                  op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (V (c-kont-tok-vocab-size tok))
         ;; 24-layer Hybrid-SSM so rolling-cold-layers (> 16 layers) triggers under 4G pressure!
         (m (c-kont-model-create-hybrid-ssm 24 32 4 2 1 4 8 8 4 "SSSASSSASSSASSSASSSASSSA" 0 0 0 64 V 4 9061))
         (_ (check (c-kont-model-set-ssm-pool-config m 0 1) => 0))
         (bpb (c-kont-model-kv-block-bytes m))
         (ssb (c-kont-model-ssm-pool-slot-bytes m))
         (a (emmu-arena-create 64 bpb))
         (_ (check (emmu-arena-attach-ssm-pool! a 16 ssb) => 0))
         (eng (c-kont-engine-create "cpu" m a 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (bctx-pf (c-kont-batch-ctx-create m 32 64))
         (radix (radix-create a 128))
         (st (make-server-state
               "synth-tuner-hybrid-ssm" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               16 64 64 bpb 4 32
               (make-hash-table) (make-hash-table)
               (create-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'kont-tuner-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "native_0ulp" #t 1
               '() '() (make-atomic-fxbox 0)
               #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def (%destroy-tuner-env! tok m a eng bctx bctx-pf radix)
  (reset-online-profile-tuner!)
  (reset-server-runtime-profile!)
  (reset-memory-governor!)
  (actor-exec-shutdown!)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! a)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def (%mk-test-req st rid prio)
  (let-values (((req _plen)
                (build-gen-req st rid "abc" 16 #f #f #f #f #f #f #f
                               "1:0:1:16" 4 1 0 #f #t #f #f '() #f prio #f #f)))
    req))

(def online-tuner-and-preemption-test
  (test-suite "ADR-0059 Stage XI-A: Closed-Loop POO Online Self-Tuning & SRFI-226 Preemption"

    (test-case "1. Closed-loop POO tuner adapts across high-spec, 4G hard pressure, and normal recovery"
      (reset-online-profile-tuner!)
      (reset-server-runtime-profile!)
      (reset-memory-governor!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-tuner-env)))
        (dynamic-wind
          void
          (lambda ()
            ;; Configure 4096 MB 27B envelope BEFORE installing runtime profile
            (configure-memory-governor! 4096 80 92 98 10)
            (let ((cp0 (install-server-runtime-profile! st)))
              (configure-online-profile-tuner! #t 200 2)
              (let ((r1 (%mk-test-req st "req-1" 0)))
                ;; (a) Steady-state normal (accept_milli=500) -> 0 redundant hot-swaps!
                (check (online-profile-tuner-tick! st (list r1) 1000 #f) => #f)
                (check (server-runtime-profile-hotswap-count) => 0)
                ;; (b) High speculative acceptance (tau = 90% across 2 EWMA windows -> 500->620->704 >= 650):
                ;;     requires 2 hysteresis ticks in 'high-spec-throughput before atomic POO hot-swap!
                (using (s st :- server-state)
                  (atomic-fxbox-set! s.spec-drafted-t 100 (memory-order release))
                  (atomic-fxbox-set! s.spec-accepted-t 90 (memory-order release)))
                (check (online-profile-tuner-tick! st (list r1) 1020 #f) => #f) ;; EWMA -> 620 (< 650)
                (using (s st :- server-state)
                  (atomic-fxbox-set! s.spec-drafted-t 200 (memory-order release))
                  (atomic-fxbox-set! s.spec-accepted-t 180 (memory-order release)))
                ;; Tick 1 in 'high-spec-throughput (EWMA -> 704, streak 1 < 2) -> does NOT swap yet
                (check (online-profile-tuner-tick! st (list r1) 1050 #f) => #f)
                ;; Tick 2 reaches hysteresis (streak 2 >= 2) -> atomic POO hot-swap fires!
                (check (online-profile-tuner-tick! st (list r1) 1100 #f) => #t)
                (let ((cp-hi (active-runtime-profile)))
                  (check (compiled-runtime-profile-spec-window cp-hi) => 6)
                  (check (compiled-runtime-profile-require-audit-0ulp? cp-hi) => #t))
                ;; (c) Simulated 4G hard memory pressure (3800 MB / 4096 MB = 92.7% >= 92%):
                ;;     MUST escalate IMMEDIATELY (bypassing 200ms cooldown & hysteresis!)
                (memory-governor-set-test-probe! (lambda () (values 1800 2000)))
                (check (memory-governor-tick! st (list r1) 1120 (lambda (_s _f) (void)) #t) => 2)
                (check (online-profile-tuner-tick! st (list r1) 1125 #f) => #t)
                (let ((cp-hard (active-runtime-profile)))
                  (check (compiled-runtime-profile-spec-window cp-hard) => 0)
                  (check (compiled-runtime-profile-ssm-ring-max-mib cp-hard) => 64)
                  (check (compiled-runtime-profile-prefill-chunk-tokens cp-hard) => 256)
                  (check (kv-slice-slabs-config) => 64)
                  ;; Tight 4G + 24L -> automatically enables rolling-cold-layers!
                  (check (> (memory-governor-rolling-cold-layers) 0) => #t)
                  ;; Band-5 Audit0ULP monotonic floor MUST remain intact!
                  (check (compiled-runtime-profile-require-audit-0ulp? cp-hard) => #t)
                  (check (not (= (compiled-runtime-profile-bundle-digest cp0)
                                 (compiled-runtime-profile-bundle-digest cp-hard))) => #t))
                ;; (d) Memory recovers to 2500 MB (61% normal) -> cooldown blocks immediate swap, then restores!
                (memory-governor-set-test-probe! (lambda () (values 1200 1300)))
                (check (memory-governor-tick! st (list r1) 1150 (lambda (_s _f) (void)) #t) => 0)
                ;; Still inside 200ms cooldown (1150 - 1125 = 25ms) -> deferred cleanly
                (check (online-profile-tuner-tick! st (list r1) 1150 #f) => #f)
                (check (online-profile-tuner-tick! st (list r1) 1400 #f) => #t)
                (let ((m (online-profile-tuner-metrics)))
                  (check (>= (hash-get m "tuning_hotswaps") 3) => #t)
                  (check (hash-get m "tuning_hotswap_failures") => 0)
                  (check (pair? (hash-get m "last_patch_slots")) => #t)))))
          (lambda ()
            (%destroy-tuner-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "2. Live SRFI-226 hard(92%) preemption preserves anchor progress, resumes priority-first & drains cleanly"
      (reset-online-profile-tuner!)
      (reset-server-runtime-profile!)
      (reset-memory-governor!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-tuner-env)))
        (dynamic-wind
          void
          (lambda ()
            (configure-memory-governor! 4096 80 92 98 10)
            (install-server-runtime-profile! st)
            (let ((r-hi  (%mk-test-req st "req-hi" 1))
                  (r-mid (%mk-test-req st "req-mid" 0))
                  (r-lo  (%mk-test-req st "req-lo" -1)))
              ;; At pressure=2 (hard 92%): r-hi stays active, r-mid & r-lo suspend via SRFI-226!
              (let ((rem (preempt-low-priority-reqs-on-pressure! (list r-lo r-hi r-mid) 2)))
                (check (length rem) => 1)
                (check (eq? (car rem) r-hi) => #t)
                (check (online-tuner-preempted-count) => 2)
                ;; While pressure stays >= 2, resume restores 0
                (let ((rem2 (resume-preempted-reqs-if-headroom! rem 2)))
                  (check (length rem2) => 1)
                  (check (online-tuner-preempted-count) => 2))
                ;; Once pressure drops to 1, resume restores BOTH highest-priority-first (r-mid before r-lo)!
                (let ((restored (resume-preempted-reqs-if-headroom! rem 1)))
                  (check (length restored) => 3)
                  (check (eq? (car restored) r-hi) => #t)
                  (check (eq? (cadr restored) r-mid) => #t)
                  (check (eq? (caddr restored) r-lo) => #t)
                  (check (online-tuner-preempted-count) => 0))))
            ;; All-low-priority batch: guarantees >= 1 anchor stays active (zero starvation!) + shutdown drain
            (let ((r-a (%mk-test-req st "req-a" 0))
                  (r-b (%mk-test-req st "req-b" -1))
                  (finished '()))
              (let ((rem (preempt-low-priority-reqs-on-pressure! (list r-b r-a) 2)))
                (check (length rem) => 1)
                (check (eq? (car rem) r-a) => #t)
                (check (online-tuner-preempted-count) => 1)
                (let ((dropped (drain-preempted-reqs-on-shutdown!
                                 st (lambda (_s req reason)
                                      (set! finished (cons (cons req reason) finished))))))
                  (check dropped => 1)
                  (check (online-tuner-preempted-count) => 0)
                  (check (length finished) => 1)
                  (check (eq? (caar finished) r-b) => #t)
                  (check (cdar finished) => 'cancelled))))
            (let ((m (online-profile-tuner-metrics)))
              (check (hash-get m "preemptions_total") => 3)
              (check (hash-get m "resumes_total") => 2)
              (check (hash-get m "shutdown_drains") => 1)
              (check (hash-get m "preempted_requests_active") => 0))
            ;; Stage XVII-2: admitted leader (seq != #f) MUST beat zero-slab single-flight waiter (seq = #f)
            ;; even if waiter precedes leader or carries equal/higher priority, and 1-anchor resume drains it.
            (let ((r-waiter (%mk-test-req st "req-sf-waiter" 0))
                  (r-leader (%mk-test-req st "req-sf-leader" 0))
                  (lseq     (emmu-seq-create a 2)))
              (gen-req-seq-set! r-leader lseq)
              (let ((rem (preempt-low-priority-reqs-on-pressure! (list r-waiter r-leader) 2)))
                (check (length rem) => 1)
                (check (eq? (car rem) r-leader) => #t)
                (check (online-tuner-preempted-count) => 1)
                (let ((one (resume-preempted-reqs-if-headroom! '() 1 1)))
                  (check (length one) => 1)
                  (check (eq? (car one) r-waiter) => #t)
                  (check (online-tuner-preempted-count) => 0)))
              (gen-req-seq-set! r-leader #f)
              (emmu-seq-release-all! lseq)))
          (lambda ()
            (%destroy-tuner-env! tok m a eng bctx bctx-pf radix)))))))
