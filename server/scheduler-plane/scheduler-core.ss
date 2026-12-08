;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuous-Batching GPU/CPU Wave Scheduler Loop (`server/scheduler-plane/scheduler-core.ss`):
;;;   Admission control, HBM<->DRAM tiering guards, dual-slot coalesced prefill
;;;   + decode overlap, speculative mode-selector dispatch, host deterministic
;;;   sampling, and clause-boundary validation/rollback orchestration.
;;; Extracted from `bin/kontinuum-serve.ss` (ADR-0013 Stage 1C).
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/scheduler-plane/scheduler-credit
        :tao3k/kontinuum/server/speculative-plane/self-spec-core
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/server/kv-tiering-plane/kv-tiering
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/mode-selector
        :tao3k/kontinuum/server/speculative-plane/spec-batch
        :tao3k/kontinuum/server/scheduler-plane/prefill-coalescer
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/server/epistemic-plane/multi-choice
        :tao3k/kontinuum/server/epistemic-plane/dag-compiler
        :tao3k/kontinuum/server/scheduler-plane/pareto-kdt-governor
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/server/continuation-plane/layer-slice-continuation
        :tao3k/kontinuum/server/compute-plane/worker-executor
        :tao3k/kontinuum/server/compute-plane/batch-prep
        :tao3k/kontinuum/server/scheduler-plane/dual-slot-pipeline
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/continuation-plane/rollback-engine
        :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/epistemic-plane/post-bandwidth-decode-bridge
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor)

(export compute-idle-coalesce-target
        compute-idle-coalesce-wait-s
        scheduler-loop!)

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (reclaimed-since-active? #t)
          (coalesced-this-idle? #f)
          (ds-pipe (ensure-default-dual-slot-pipeline!))
          (moe-tbl (ensure-default-moe-strata! s.model (memory-governor-budget-mb)))
          (_attach-reg (moe-strata-attach-continuation-registry! (default-continuation-registry)))
          (_attach-fib (moe-strata-attach-fiber-min-epoch-probe! live-slice-fiber-min-parked-epoch))
          (_init-cred  (server-credit-ensure! s))
          (moe-tick 0)
          (next-sweep-ms 0)
          (prev-regime #f)
          (regime-stable 0)
          (eos (c-kont-tok-eos-id s.tok))
          (ssm-decoupled? (fx= (c-kont-model-ssm-decoupled s.model) 1))
          (n-layers (c-kont-model-n-layers s.model))
          (vocab-size (c-kont-model-vocab-size s.model))
          (has-async-pipe? (fx> (c-kont-engine-supports-async-pipeline s.engine) 0))
          (loop-passes (c-kont-model-loop-passes s.model))
          (pf-chunk-blks (fxquotient s.prefill-chunk (fxmax 1 s.tokens-per-block))))
      (dynamic-wind
        void
        (lambda ()
          (with-continuation-registry
            (default-continuation-registry)
            (lambda ()
          (let loop ()
        (kv-disk-drain-completed-snaps!)
        (if (pair? active)
          (begin
            (set! reclaimed-since-active? #f)
            (set! coalesced-this-idle? #f))
          (when (not reclaimed-since-active?)
            (when ssm-decoupled?
              (c-kont-engine-reclaim-idle-gpu-mem s.engine)
              (when s.bctx    (c-kont-batch-advise-spec-ssm-ring-idle s.bctx    s.model 0))
              (when s.bctx-pf (c-kont-batch-advise-spec-ssm-ring-idle s.bctx-pf s.model 0)))
            (when moe-tbl
              (moe-strata-live-reclaim-idle! (:- moe-tbl moe-strata-table) s.model))
            (set! reclaimed-since-active? #t)))
        (let* ((step-t0-s (now-s))
               (now-step-ms (inexact->exact (floor (* step-t0-s 1000.0))))
               (step-gpu-ms 0.0)
               (step-pf-ms 0.0)
               (pure-dec-wave? #f))
        (set! active (scheduler-governor-and-preemption-tick! s active now-step-ms))
        ;; 1. Admit pending requests: ZERO-MUTEX wait-free steady-state fast path.
        (let* ((sweep-due? (>= now-step-ms next-sweep-ms))
               (skip-q-lock?
                (and (pair? active)
                     (null? s.pending-reqs)
                     (not (server-ingress-pending? s))
                     (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                     (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
                     (not (has-scheduler-exclusive? s))
                     (not (has-scheduler-wave-quantum? s))
                     (not (server-shutting-down?))
                     (not sweep-due?))))
          (if skip-q-lock?
            (begin
              (scheduler-fastpath-record-mutex! #t)
              (scheduler-fastpath-record-sweep! #t))
            (begin
              (scheduler-fastpath-record-mutex! #f)
              (mutex-lock! s.q-mutex)
              (drain-server-ingress! s)
              (when (and (null? active)
                         (null? s.pending-reqs)
                         (not (has-scheduler-exclusive? s))
                         (not (has-scheduler-wave-quantum? s))
                         (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                         (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
                         (or (not (server-shutting-down?))
                             (has-active-vm-programs? s)))
                (set! coalesced-this-idle? #f)
                (server-ingress-set-sleeping! s #t)
                (when (and (not (server-ingress-pending? s))
                           (not (has-scheduler-exclusive? s))
                           (not (has-scheduler-wave-quantum? s)))
                  (if (or (server-shutting-down?) (fx> (online-tuner-preempted-count) 0))
                    (mutex-unlock! s.q-mutex s.q-cv 0.05)
                    (mutex-unlock! s.q-mutex s.q-cv))
                  (mutex-lock! s.q-mutex))
                (server-ingress-set-sleeping! s #f)
                (set! step-t0-s (now-s))
                (set! now-step-ms (inexact->exact (floor (* step-t0-s 1000.0))))
                (drain-server-ingress! s))
              ;; Bounded pure-condvar idle-wakeup micro-coalescing (<= 8 ms, zero `thread-sleep!`)
              (when (and (not coalesced-this-idle?)
                         (null? active)
                         (pair? s.pending-reqs)
                         ssm-decoupled?
                         (not (has-scheduler-exclusive? s))
                         (not (has-scheduler-wave-quantum? s))
                         (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                         (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                (set! coalesced-this-idle? #t)
                (let* ((target (compute-idle-coalesce-target (memory-governor-budget-mb) s.max-batch))
                       (deadline (+ (now-s) 0.008)))
                  (let clp ()
                    (drain-server-ingress! s)
                    (let ((rem (compute-idle-coalesce-wait-s
                                 #t 0 (length s.pending-reqs) target
                                 (server-shutting-down?) (- deadline (now-s)))))
                      (when (and (> rem 0.0)
                                 (not (has-scheduler-exclusive? s))
                                 (not (has-scheduler-wave-quantum? s))
                                 (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                                 (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                        (server-ingress-set-sleeping! s #t)
                        (unless (server-ingress-pending? s)
                          (mutex-unlock! s.q-mutex s.q-cv rem)
                          (mutex-lock! s.q-mutex))
                        (server-ingress-set-sleeping! s #f)
                        (clp))))))
              (let* ((force-clear? (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0))
                     (sweep-req?   (fx> (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                     (pending-rel s.pending-session-releases)
                     (pending-waiters s.pending-release-waiters)
                     (now-sw (now-ms))
                     (run-sweep? (or force-clear? sweep-req? (pair? pending-rel) (>= now-sw next-sweep-ms))))
                (when (pair? pending-rel)
                  (set! s.pending-session-releases '()))
                (when (pair? pending-waiters)
                  (set! s.pending-release-waiters '()))
                (when force-clear?
                  (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release))
                  (when (null? active) (reset-prefill-coalescer-state!)))
                (when sweep-req?
                  (atomic-fxbox-set! s.sweep-needed? 0 (memory-order release)))
                (for-each
                  (lambda (sid)
                    (when (string? sid)
                      (let ((entry (hash-get s.session-seqs sid)))
                        (when entry
                          (using (ps entry :- pinned-session)
                            (set! ps.expire-ms 0))))))
                  pending-rel)
                (if run-sweep?
                  (begin
                    (sweep-expired-sessions! s force-clear?)
                    (set! next-sweep-ms
                          (+ now-sw (if (and (fx= (hash-length s.session-seqs) 0)
                                             (fx= (hash-length s.spine-seqs) 0)) 500 250)))
                    (scheduler-fastpath-record-sweep! #f))
                  (scheduler-fastpath-record-sweep! #t))
                (when (pair? pending-waiters)
                  (atomic-fxbox-fetch-add! s.zero-sleep-reclaims (length pending-waiters) (memory-order relaxed))
                  (for-each (lambda (c) (completion-try-post! c #t)) pending-waiters)))
              (when (and (null? active) (has-scheduler-exclusive? s))
                (mutex-unlock! s.q-mutex)
                (drain-scheduler-exclusive! s)
                (mutex-lock! s.q-mutex))
              ;; Cooperative wave-granular Continuation VM interleaving
              (when (has-scheduler-wave-quantum? s)
                (mutex-unlock! s.q-mutex)
                (let ((qmax (smp-exec-cont-vm-quanta)))
                  (let qlp ((qi 0 :- :fixnum))
                    (when (and (fx< qi qmax) (has-scheduler-wave-quantum? s))
                      (drain-scheduler-wave-quantum-one! s)
                      (qlp (fx+ qi 1)))))
                (mutex-lock! s.q-mutex))
              (if (server-shutting-down?)
                (begin
                  (drain-preempted-reqs-on-shutdown! s finish-req!)
                  (for-each
                    (lambda ((r :- gen-req))
                      (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                      (finish-req! s r 'cancelled))
                    s.pending-reqs)
                  (set! s.pending-reqs '()))
                (when (pair? s.pending-reqs)
                  (let* ((now (now-ms))
                         (pending-ordered (scheduler-order-pending-requests s now))
                         (still-pending '()))
                    (for-each
                      (lambda ((r :- gen-req))
                        (let ((dl r.deadline-ms))
                          (cond
                           ((req-cancelled-now? r)
                            (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                            (finish-req! s r 'cancelled))
                           ((and dl (>= now dl))
                            (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                            (finish-req! s r 'timeout))
                           ((fx>= r.plen s.max-seq-len)
                            (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                            (finish-req! s r 'oom))
                           ((fx< (length active) s.max-batch)
                            (let* ((ssm-ok?
                                    (if (and (pair? active)
                                             ssm-decoupled?)
                                      (let ((hr (memory-governor-hard-headroom-mb)))
                                        (if (not hr)
                                          #t
                                          (let* ((slot-b (c-kont-model-ssm-pool-slot-bytes s.model))
                                                 (slot-mb (fxquotient slot-b 1048576))
                                                 (unmat
                                                  (let ulp ((xs active :- :list) (acc 0 :- :fixnum))
                                                    (if (null? xs)
                                                      acc
                                                      (let ((sq (using (ar (car xs) :- gen-req) ar.seq)))
                                                        (ulp (cdr xs)
                                                             (if (and sq (fx= (emmu-seq-ssm-is-sole-owner sq) 1))
                                                               acc
                                                               (fx+ acc 1))))))))
                                            (decoupled-ssm-admission-fits?
                                              (length active) unmat slot-mb hr #f))))
                                      #t))
                                   (decision (if ssm-ok?
                                               (admit-headroom-check! s r active now
                                                 (current-active-wave-ms (length active))
                                                 (current-itl-budget-ms))
                                               'defer)))
                              (cond
                               ((eq? decision 'admit)
                                (let-values (((cred-ok? _hibs) (server-credit-admit-req! s r)))
                                  (if cred-ok?
                                    (begin
                                      (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                                      (admit-req-single-flight! s r)
                                      (set! active (append active (list r))))
                                    (set! still-pending (append still-pending (list r))))))
                               ((eq? decision 'oom)
                                (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                                (finish-req! s r 'oom))
                               (else
                                (set! still-pending (append still-pending (list r)))))))
                           (else
                            (set! still-pending (append still-pending (list r)))))))
                      pending-ordered)
                    (set! s.pending-reqs still-pending))))
              (mutex-unlock! s.q-mutex))))

        ;; Graceful shutdown exit: wait until active requests AND active cooperative
        ;; VM programs / cleanup quanta have fully drained before tearing down arena.
        (if (and (server-shutting-down?)
                 (null? active)
                 (not (has-scheduler-wave-quantum? s))
                 (not (has-active-vm-programs? s)))
          (begin
            (kv-disk-drain-all-prefetches!)
            (kv-disk-drain-all-persists!)
            (atomic-fxbox-set! s.active-reqs 0 (memory-order release))
            (void))
          (begin
        ;; 2. Single-pass ZERO-ALLOC active sweep: checks cancel/timeout/fact-invalidation
        ;;    and classifies whether the entire wave qualifies for plain-decode fast path.
        (let ((any-dropped? #f)
              (has-fanout? #f)
              (has-need-pf? #f)
              (has-sf-wait? #f)
              (all-plain-dec? (and (pair? active)
                                   (not moe-tbl)
                                   (not (server-shutting-down?))
                                   (not (self-spec-enabled?))
                                   (fx<= loop-passes 1)
                                   (fx<= (memory-governor-rolling-cold-layers) 0)))
              (n-act 0))
          (let chk-lp ((xs active :- :list))
            (when (pair? xs)
              (using (r (car xs) :- gen-req)
                (let ((dl r.deadline-ms))
                  (if (or (req-cancelled-now? r)
                          (and dl (>= now-step-ms dl))
                          (fx> (atomic-fxbox-ref r.fact-inv-flag (memory-order acquire)) 0))
                    (begin (set! any-dropped? #t) (set! all-plain-dec? #f))
                    (begin
                      (set! n-act (fx+ n-act 1))
                      (when r.fanout (set! has-fanout? #t))
                      (when (fx< r.prefill-pos r.plen) (set! has-need-pf? #t))
                      (when (req-single-flight-waiting? r) (set! has-sf-wait? #t))
                      (when (and all-plain-dec?
                                 (not (and r.seq
                                           (fx>= r.prefill-pos r.plen)
                                           (fx< (fx+ r.plen r.decode-step -1) s.max-seq-len)
                                           (not r.contract) (not r.dfa) (not r.bitset)
                                           (null? r.repair-rules) (not r.fanout)
                                           (not r.verify-logits?)
                                           (not (req-needs-host-sampler? r))
                                           (fx= r.speculative-w 0)
                                           (fx<= r.spec-branches 1)
                                           (not (req-single-flight-waiting? r)))))
                        (set! all-plain-dec? #f))))))
              (chk-lp (cdr xs))))
          (when any-dropped?
            (let-values (((surv na hf hnp hsf) (scheduler-sweep-dropped-active! s active now-step-ms)))
              (set! active surv) (set! n-act na)
              (set! has-fanout? hf) (set! has-need-pf? hnp) (set! has-sf-wait? hsf)))
          (when (fx> n-act 0)
            (let ((wave-need (fx+ pf-chunk-blks n-act 4)))
              (when (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) wave-need)
                (offload-cold-kv-for-headroom! s wave-need))))
          (drive-async-prefetches! s active)
          (atomic-fxbox-set! s.active-reqs n-act (memory-order release))

        (if (and all-plain-dec? (fx> n-act 0))
          ;; Ultra-fast zero-alloc plain-decode lane (skips prefill/fanout/mode/dynamic-wind/tuple allocs).
          (begin
            (if (and (eq? prev-regime 'decode) (fx>= regime-stable 3))
              (scheduler-fastpath-record-dag-skip!)
              (begin
                (sync-server-dag-regime! s 'decode)
                (if (eq? prev-regime 'decode)
                  (set! regime-stable (fx+ regime-stable 1))
                  (begin (set! prev-regime 'decode) (set! regime-stable 1)))))
            (let-values (((next-act dc-ms)
                          (scheduler-exec-plain-decode-wave! s ds-pipe active n-act eos)))
              (set! active next-act)
              (set! step-gpu-ms dc-ms)
              (set! pure-dec-wave? #t)))
          ;; General continuous-batching lane (prefill, fanout, DFA/contract, spec, MoE, sliced).
          (let ((just-fanned (if (and has-fanout? (not (server-shutting-down?)))
                               (fanout-check-leaders! s active finish-req!)
                               '())))
            (when has-sf-wait? (resolve-single-flight-waiters! s active))
        (let ((pf-slot-active? #f)
              (dec-slot-active? #f)
              (dec-slot-exec? #f)
              (stage-decode-called? #f)
              (moe-pinned-ev (if (and moe-tbl (pair? active))
                               (begin
                                 (set! moe-tick (fx+ moe-tick 1))
                                 (moe-strata-live-begin-wave! (:- moe-tbl moe-strata-table) moe-tick))
                               #f))
              (moe-completed? #f))
          (dynamic-wind
            void
            (lambda ()
              (with-continuation-epoch
                (if moe-tbl (moe-strata-current-epoch (:- moe-tbl moe-strata-table)) 0)
                (lambda ()
              (let-values (((pf-entries pf-rows pf-fin-logits? pf-ticket act-pf)
                            (if has-need-pf?
                              (stage-coalesced-prefill-wave! s active finish-req!)
                              (values '() 0 #f #f active))))
                (set! active act-pf)
                (when pf-ticket
                  (dual-slot-live-begin! ds-pipe 0)
                  (dual-slot-live-exec! ds-pipe 0 #f)
                  (set! pf-slot-active? #t))
                (when (and pf-ticket
                           (or (fixnum? pf-ticket)
                               (and pf-fin-logits? (not has-async-pipe?))))
                  (let ((t-pf0 (now-s)))
                    (set! active
                          (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                          finish-req! maybe-pin-radix-ttl!))
                    (set! step-pf-ms (+ step-pf-ms (* (- (now-s) t-pf0) 1000.0))))
                  (when pf-slot-active?
                    (dual-slot-live-retire! ds-pipe 0)
                    (set! pf-slot-active? #f))
                  (resolve-single-flight-waiters! s active)
                  (when has-fanout?
                    (let ((nf (fanout-check-leaders! s active finish-req!)))
                      (when (pair? nf) (set! just-fanned (append nf just-fanned)))))
                  (set! pf-entries '())
                  (set! pf-ticket #f))

                (let ((ordered-wave '())
                      (wlen 0)
                      (dec-retire-thunk #f)
                      (dec-async-overlap? #f)
                      (dec-submit-s 0.0))
                  ;; Helper to stage and async-submit a decode wave on `s.bctx` (Slot 1 when overlapped).
                  (let ((stage-decode!
                         (lambda ((cands :- :list))
                           (set! stage-decode-called? #t)
                           (when (pair? cands)
                       (c-kont-batch-reset s.bctx)
                       (let* ((cand-vec (list->vector cands))
                              (n-cands (vector-length cand-vec))
                              (V vocab-size)
                              (use-smp-bs? (fx>= n-cands (smp-exec-cutoff 'cold-dfa)))
                              (smp-bs-vec (and use-smp-bs? (make-vector n-cands #f)))
                              (smp-pop-vec (and use-smp-bs? (make-s32vector n-cands -1)))
                              (smp-eligible (and use-smp-bs? (make-vector n-cands #f))))
                         ;; Pre-stage 152k-vocab DFA + ban-bitset intersections concurrently across
                         ;; Gambit-SMP P-cores. Silicon-calibrated on Apple M2 Pro (Qwen2.5 151,665 vocab):
                         ;; cold Byte-DFA mask compilation (~3.6 ms/req -> 2.58x-3.70x speedup at W=4)
                         ;; parallelizes at R >= 4, whereas warm cached bitsets (~1.39 us/req) stay
                         ;; inline for R < 64 to avoid ~33 us nursery wakeup overhead.
                         (when use-smp-bs?
                           (let ((jobs (make-vector n-cands #f))
                                 (any-constrained? #f)
                                 (any-cold-dfa? #f))
                             (let plp ((i 0))
                               (when (fx< i n-cands)
                                 (using (r (vector-ref cand-vec i) :- gen-req)
                                   (when (and (null? r.repair-rules)
                                              (or (and r.dfa (fx>= r.dfa-state 0)) r.bitset))
                                     (when (and r.dfa (fx>= r.dfa-state 0)
                                                (fx< (byte-dfa-cached-masks r.dfa)
                                                     (byte-dfa-num-states r.dfa)))
                                       (set! any-cold-dfa? #t))
                                     (let ((sbs (if (and r.dfa (fx>= r.dfa-state 0) r.bitset)
                                                  (or r.step-bitset
                                                      (let ((created (emmu-bitset-create V)))
                                                        (set! r.step-bitset created)
                                                        created))
                                                  #f)))
                                       (vector-set! jobs i (vector r.dfa r.dfa-state r.bitset sbs))
                                       (vector-set! smp-eligible i #t)
                                       (set! any-constrained? #t))))
                                 (plp (fx+ i 1))))
                             (when any-constrained?
                               (if any-cold-dfa?
                                 ;; Dynamic Chase-Lev `WSDeque` work-stealing (`chunk=1`) eliminates
                                 ;; straggler tail stalls across skewed cold vs warm 152k Byte-DFA masks!
                                 (begin
                                   (when (smp-exec-parallel-balanced!
                                           'cold-dfa n-cands
                                           (lambda (_tid _sbuf lo hi)
                                             (let lp ((idx lo))
                                               (when (fx< idx hi)
                                                 (let ((job (vector-ref jobs idx)))
                                                   (if (not job)
                                                     (begin (vector-set! smp-bs-vec idx #f)
                                                            (s32vector-set! smp-pop-vec idx -1))
                                                     (let* ((dfa (vector-ref job 0))
                                                            (ds  (:- (vector-ref job 1) :fixnum))
                                                            (bbs (vector-ref job 2))
                                                            (sbs (vector-ref job 3))
                                                            (dbs (if (and dfa (fx>= ds 0))
                                                                   (emmu-dfa-get-state-mask dfa s.tok V ds)
                                                                   #f))
                                                            (ebs (cond ((and dbs bbs sbs) (emmu-bitset-intersect! sbs dbs bbs) sbs)
                                                                       (dbs dbs) (else bbs))))
                                                       (vector-set! smp-bs-vec idx ebs)
                                                       (s32vector-set! smp-pop-vec idx (if ebs (emmu-bitset-popcount ebs) -1)))))
                                                 (lp (fx+ idx 1)))))
                                           1 (smp-exec-cutoff 'cold-dfa) (smp-exec-pool-workers))
                                     (scheduler-fastpath-record-cold-dfa-ws!)))
                                 (smp-parallel-stage-step-bitsets!
                                   jobs smp-bs-vec smp-pop-vec V s.tok
                                   (smp-exec-cutoff 'warm-dfa)
                                   (smp-exec-pool-workers))))))
                         (let ((wave '()))
                           (let slp ((i 0))
                             (when (fx< i n-cands)
                               (using (r (vector-ref cand-vec i) :- gen-req)
                                 (let* ((first-step? (fx< r.prefill-pos r.plen))
                                        (pos (if first-step?
                                               (fx- r.plen 1)
                                               (fx+ r.plen r.decode-step -1)))
                                        (in-tok (if first-step?
                                                  (vector-ref r.pvec (fx- r.plen 1))
                                                  r.last-tok))
                                        (from-smp? (and use-smp-bs? (vector-ref smp-eligible i)))
                                        (bs (if from-smp?
                                              (vector-ref smp-bs-vec i)
                                              (effective-step-bitset! s r)))
                                        (bs-pop (cond
                                                  (from-smp? (s32vector-ref smp-pop-vec i))
                                                  (bs (emmu-bitset-popcount bs))
                                                  (else -1))))
                                   (cond
                                    ((or (fx>= pos s.max-seq-len) (not r.seq))
                                     (set! active (remove-eq r active))
                                     (finish-req! s r 'length))
                                    ((and bs (fx= bs-pop 0))
                                     ;; Unsatisfiable constraint intersection (popcount == 0): fail closed
                                     ;; before dispatching GPU work (identical across Metal/CUDA/Ascend/CPU).
                                     (when r.contract
                                       (discard-sse-buf! s r)
                                       (set! r.accepted? #f))
                                     (set! active (remove-eq r active))
                                     (finish-req! s r 'constraint_unsat))
                                    (else
                                     ;; Capture initial `ckpt-step == 0` checkpoint BEFORE `first-step?` executes
                                     ;; `pos = plen - 1` so `r.ckpt-seq` immutably holds pre-`plen-1` state
                                     ;; (`(conv_{plen-2}, S_{plen-2})` on `KONT_STATE_SSM_SNAPSHOT`), preventing
                                     ;; double-application on Clause-1 rollback (`Kontinuum.HybridSsm.SimdLineageRollback`).
                                     (when (and first-step? r.contract (not r.ckpt-saved?))
                                       (save-clause-checkpoint! s r (fx- r.plen 1) in-tok (length active)))
                                     (if bs
                                       (c-kont-batch-push s.bctx r.seq pos in-tok bs)
                                       (c-kont-batch-push-unmasked s.bctx r.seq pos in-tok))
                                     (set! wave (cons (vector r first-step? bs) wave))))))
                               (slp (fx+ i 1))))
                           (let* ((ow (reverse wave))
                                  (wl (length ow)))
                             (when (fx> wl 0)
                               (vsync-pre-wave-admit! (default-vsync-pre-wave-guard) 1200 0 #t)
                               (set! ordered-wave ow)
                               (set! wlen wl)
                               (set! dec-submit-s (now-s))
                               (unless dec-slot-active?
                                 (dual-slot-live-begin! ds-pipe 1)
                                 (set! dec-slot-active? #t))
                               (dual-slot-live-exec! ds-pipe 1 (and pf-ticket #t))
                               (set! dec-slot-exec? #t)
                               (let* ((need-dense?
                                       (let lp ((ws ow :- :list))
                                         => :boolean
                                         (cond
                                          ((null? ws) #f)
                                          ((using (rr (vector-ref (car ws) 0) :- gen-req)
                                             (or (req-needs-host-sampler? rr) rr.verify-logits?))
                                           #t)
                                          (else (lp (cdr ws))))))
                                      (want-l (if need-dense? 3 1))
                                      (slice-cuts (and (not pf-ticket)
                                                       (or (fx> loop-passes 1)
                                                           (fx> (memory-governor-rolling-cold-layers) 0))
                                                       (active-layer-slice-cuts s.model s.engine))))
                                 (set! dec-retire-thunk
                                       (if (and (list? slice-cuts) (pair? slice-cuts))
                                         (let ((sran (execute-live-sliced-wave!
                                                       s.engine s.bctx n-layers
                                                       slice-cuts s.deterministic-gemm want-l 'decode)))
                                           (lambda () (if (fx>= sran 0) sran 0)))
                                         (let ((ticket (c-kont-engine-batch-submit-async
                                                         s.engine s.bctx s.deterministic-gemm want-l)))
                                           (when ticket (set! dec-async-overlap? #t))
                                           (if ticket
                                             (lambda () (await-engine-ticket-coop! s ticket s.bctx))
                                             (lambda () 0))))))))))))))

              ;; Step 4a: Unified Phase G/I Cost-Driven Execution-Mode Wave Dispatch (M0..M3).
              (let ((in-pf?
                     (lambda (r)
                       (let lp ((es pf-entries :- :list))
                         => :boolean
                         (cond
                          ((null? es) #f)
                          ((eq? (vector-ref (car es) 0) r) #t)
                          (else (lp (cdr es)))))))
                    (ready '()))
                (for-each
                  (lambda ((r :- gen-req))
                    (let ((lim (if (or r.contract r.dfa (req-needs-host-sampler? r) (fanout-req-is-leader? r))
                                 (fx- r.plen 1)
                                 r.plen)))
                      (when (and r.seq
                                 (not (req-single-flight-waiting? r))
                                 (not (in-pf? r))
                                 (not (fanout-req-is-leader? r))
                                 (not (memq r just-fanned))
                                 (fx>= r.prefill-pos lim))
                        (set! ready (cons r ready)))))
                  active)
                ;; Closed-loop Scheme Compute DAG regime control (hysteresis-guarded O(1) repair + atomic hot-swap).
                (let ((wave-regime (cond
                                     ((and pf-ticket (pair? ready)) 'mixed)
                                     (pf-ticket                     'prefill)
                                     ((pair? ready)                 'decode)
                                     (else                          #f))))
                  (when wave-regime
                    (if (and (eq? prev-regime wave-regime) (fx>= regime-stable 3))
                      (scheduler-fastpath-record-dag-skip!)
                      (begin
                        (sync-server-dag-regime! s wave-regime)
                        (if (eq? prev-regime wave-regime)
                          (set! regime-stable (fx+ regime-stable 1))
                          (begin (set! prev-regime wave-regime) (set! regime-stable 1)))))))
                (when (pair? ready)
                  (dual-slot-live-begin! ds-pipe 1)
                  (set! dec-slot-active? #t))
                (set! active (dispatch-decode-wave! s (reverse ready) (and pf-ticket #t) active eos finish-req! stage-decode!))
                (when (and dec-slot-active? (not dec-slot-exec?))
                  (if stage-decode-called?
                    (dual-slot-live-abort! ds-pipe 1)
                    (begin
                      ;; Synchronous speculative / self-spec wave ran inside `dispatch-decode-wave!`.
                      (dual-slot-live-exec! ds-pipe 1 (and pf-ticket #t))
                      (dual-slot-live-retire! ds-pipe 1)))
                  (set! dec-slot-active? #f))
                (when (and pf-ticket pf-fin-logits? dec-async-overlap?)
                  (record-dual-slot-logits-overlap!)))

              ;; Step 3b: Retire Overlapped Prefill Slot 0 FIRST (strict FIFO epoch order)
              (when pf-ticket
                (let ((t-pf0 (now-s)))
                  (set! active
                        (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                        finish-req! maybe-pin-radix-ttl!))
                  (set! step-pf-ms (+ step-pf-ms (* (- (now-s) t-pf0) 1000.0))))
                (when pf-slot-active?
                  (dual-slot-live-retire! ds-pipe 0)
                  (set! pf-slot-active? #f))
                (resolve-single-flight-waiters! s active)
                (when has-fanout?
                  (let ((nf (fanout-check-leaders! s active finish-req!)))
                    (when (pair? nf) (set! just-fanned (append nf just-fanned))))))

              ;; Contract/DFA/Sampler fast-path: if prefill just reached final prompt token with no decode wave.
              (when (and (pair? pf-entries) (not dec-retire-thunk))
                (let ((c-ready '()))
                  (for-each
                    (lambda (e)
                      (let ((r (vector-ref e 0)))
                        (when (and (memq r active)
                                   (not (fanout-req-is-leader? r))
                                   (not (memq r just-fanned))
                                   (using (rr r :- gen-req)
                                     (and (or rr.contract rr.dfa (req-needs-host-sampler? rr))
                                          (fx>= rr.prefill-pos (fx- rr.plen 1)))))
                          (set! c-ready (cons r c-ready)))))
                    pf-entries)
                  (when (pair? c-ready) (stage-decode! (reverse c-ready)))))

              ;; Step 4b: Retire Decode Slot 1 via uniform continuation thunk (zero sentinel flags!)
              ;; Overlap lock-free ingress drain strictly inside the GPU-busy shadow window
              ;; before sleeping on `wake-dev` (`T_sync` hidden behind active GPU command buffer!).
              (when dec-async-overlap?
                (when (server-ingress-pending? s)
                  (scheduler-fastpath-record-shadow-drain! (drain-server-ingress! s)))
                (when (pair? s.pending-reqs)
                  (kv-disk-prefetch-pending-reqs! s kv-scope-composite-scope-key)))
              (when dec-retire-thunk
                (let* ((t-dc0 (if pf-ticket (now-s) dec-submit-s))
                       (ran   (:- (dec-retire-thunk) :fixnum))
                       (dc-ms (* (- (now-s) t-dc0) 1000.0)))
                  (set! step-gpu-ms (+ step-gpu-ms dc-ms))
                  (when dec-slot-active?
                    (dual-slot-live-retire! ds-pipe 1)
                    (set! dec-slot-active? #f)
                    (set! dec-slot-exec? #f))
                  (live-pareto-kdt-observe-wave! wlen (inexact->exact (round (* dc-ms 1000.0))))
                  (if (not (fx= ran wlen))
                    (for-each
                      (lambda (wv)
                        (let ((r (vector-ref wv 0)))
                          (set! active (remove-eq r active))
                          (finish-req! s r 'oom)))
                      ordered-wave)
                    (begin
                      (record-plain-wave-feedback! wlen dc-ms (not pf-ticket))
                      ;; Persistent-pool Gambit-SMP parallel batch sampling for multi-request
                      ;; stochastic / penalty / logprobs decode waves (`n-host >= 2`, 100% bit-exact).
                      (let* ((n-host-smp
                              (let cnt-lp ((ws ordered-wave :- :list) (c 0 :- :fixnum))
                                => :fixnum
                                (if (null? ws)
                                  c
                                  (using (rr (vector-ref (car ws) 0) :- gen-req)
                                    (cnt-lp (cdr ws) (if (req-needs-host-sampler? rr) (fx+ c 1) c))))))
                             (use-smp-sample? (fx>= n-host-smp 2))
                             (smp-row-slot (if use-smp-sample? (make-s32vector wlen -1) '#s32()))
                             (smp-toks     (if use-smp-sample? (make-s32vector n-host-smp -1) '#s32()))
                             (smp-clps     (if use-smp-sample? (make-f64vector n-host-smp 0.0) '#f64()))
                             (smp-tcnts    (if use-smp-sample? (make-s32vector n-host-smp 0) '#s32()))
                             (smp-tids     (if use-smp-sample? (make-s32vector (fx* n-host-smp 20) 0) '#s32()))
                             (smp-tlps     (if use-smp-sample? (make-f64vector (fx* n-host-smp 20) 0.0) '#f64())))
                        (when use-smp-sample?
                          (let ((s-jobs (make-vector n-host-smp #f)))
                            (let fill ((idx 0 :- :fixnum) (slot 0 :- :fixnum) (ws ordered-wave :- :list))
                              (when (pair? ws)
                                (let ((wv (car ws)))
                                  (using (rr (vector-ref wv 0) :- gen-req)
                                    (if (req-needs-host-sampler? rr)
                                      (using (p rr.sampling :- sampling-params)
                                        (s32vector-set! smp-row-slot idx slot)
                                        (vector-set! s-jobs slot
                                          (vector idx (vector-ref wv 2) rr.gen-ids
                                                  (sampling-params-needs-history? p)
                                                  p.temperature p.top-p p.min-p p.top-k
                                                  p.repetition-penalty p.presence-penalty p.frequency-penalty
                                                  p.seed rr.decode-step
                                                  (if p.logprobs? p.top-logprobs -1)
                                                  p.bias-ids p.bias-vals p.bias-len))
                                        (fill (fx+ idx 1) (fx+ slot 1) (cdr ws)))
                                      (fill (fx+ idx 1) slot (cdr ws)))))))
                            (smp-parallel-sample-batch!
                              s.engine s-jobs smp-toks smp-clps smp-tcnts smp-tids smp-tlps
                              (smp-exec-cutoff 'sample) (smp-exec-pool-workers))))
                      (let ((streamed? #f))
                        (dynamic-wind void
                          (lambda ()
                            (let res-loop ((idx 0 :- :fixnum) (ws ordered-wave :- :list))
                              (when (pair? ws)
                                (let ((wv (car ws)))
                                  (using (r (vector-ref wv 0) :- gen-req)
                                    (let* ((first-step? (vector-ref wv 1))
                                           (step-bs (vector-ref wv 2))
                                           (pslot (if use-smp-sample? (s32vector-ref smp-row-slot idx) -1)))
                                      (let-values (((nt lp-entry)
                                                    (cond
                                                      ((fx>= pslot 0)
                                                       (let ((ptok (s32vector-ref smp-toks pslot)))
                                                         (using (p r.sampling :- sampling-params)
                                                           (if (or (fx< ptok 0) (not p.logprobs?))
                                                             (values ptok #f)
                                                             (values ptok
                                                                     (build-logprob-entry-from-arrays
                                                                       s.tok ptok
                                                                       (f64vector-ref smp-clps pslot)
                                                                       (s32vector-ref smp-tcnts pslot)
                                                                       smp-tids smp-tlps (fx* pslot 20)))))))
                                                      ((req-needs-host-sampler? r)
                                                       (sample-engine-batch-row!
                                                         s.engine s.tok idx step-bs r.gen-ids r.sampling r.decode-step))
                                                      (else
                                                       (values (c-kont-batch-result-token s.bctx idx) #f)))))
                                        (when (and r.stream? (not r.contract)) (set! streamed? #t))
                                        (set! active
                                              (scheduler-apply-decode-result!
                                                s r idx nt lp-entry dc-ms first-step? eos active batch-emit?: #t))))))
                                (res-loop (fx+ idx 1) (cdr ws)))))
                          (lambda () (when streamed? (smp-post-egress-flush-signal! s)))))))))))))
              (set! moe-completed? #t))))
            (lambda ()
              (when (and moe-tbl moe-pinned-ev)
                (moe-strata-live-end-wave! (:- moe-tbl moe-strata-table) (:- moe-pinned-ev :vector) (not moe-completed?))
                (set! moe-pinned-ev #f))
              (when pf-slot-active?
                (dual-slot-live-abort! ds-pipe 0)
                (set! pf-slot-active? #f))
              (when dec-slot-active?
                (dual-slot-live-abort! ds-pipe 1)
                (set! dec-slot-active? #f)
                (set! dec-slot-exec? #f)))))))

        (when (and (or (pair? active) pure-dec-wave?) (> step-gpu-ms 0.0))
          (let* ((tot-ms (* (- (now-s) step-t0-s) 1000.0))
                 (host-us (inexact->exact (round (* (max 0.0 (- tot-ms step-gpu-ms step-pf-ms)) 1000.0)))))
            (scheduler-fastpath-record-host-us! host-us)
            (when pure-dec-wave?
              (scheduler-fastpath-record-decode-host-us! host-us))))
        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))
        (post-bandwidth-scheduler-tick!
          (default-post-bandwidth-live-bridge) step-gpu-ms (length active) (length s.pending-reqs))
        (vsync-pre-wave-begin-frame!
          (default-vsync-pre-wave-guard)
          (if (or (pair? active) (pair? s.pending-reqs)) 1 0)
          (if (> step-gpu-ms 3.0) 1 0))
        (loop)))))))))
        (lambda ()
          (moe-strata-attach-fiber-min-epoch-probe! #f)
          (shutdown-default-moe-strata! s.model)
          (shutdown-default-dual-slot-pipeline!))))))
