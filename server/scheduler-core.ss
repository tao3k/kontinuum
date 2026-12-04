;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuous-Batching GPU/CPU Wave Scheduler Loop (`server/scheduler-core.ss`):
;;;   Admission control, HBM<->DRAM tiering guards, dual-slot coalesced prefill
;;;   + decode overlap, speculative mode-selector dispatch, host deterministic
;;;   sampling, and clause-boundary validation/rollback orchestration.
;;; Extracted from `bin/kontinuum-serve.ss` (ADR-0013 Stage 1C).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/kv-tiering
        :tao3k/kontinuum/server/memory-governor
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/mode-selector
        :tao3k/kontinuum/server/spec-batch
        :tao3k/kontinuum/server/prefill-coalescer
        :tao3k/kontinuum/server/dfa-tools
        :tao3k/kontinuum/server/multi-choice
        :tao3k/kontinuum/server/dag-compiler
        :tao3k/kontinuum/server/pareto-kdt-governor
        :tao3k/kontinuum/server/moe-strata-cache
        :tao3k/kontinuum/server/online-profile-tuner
        :tao3k/kontinuum/server/layer-slice-continuation
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/smp-prep
        :tao3k/kontinuum/server/dual-slot-pipeline
        :tao3k/kontinuum/server/metrics-routes
        :tao3k/kontinuum/server/rollback-engine
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor
        :tao3k/kontinuum/compiler/ascent-scheduler/admission)

(export compute-idle-coalesce-target
        compute-idle-coalesce-wait-s
        scheduler-loop!)

;;; Stage XX: Target burst size for bounded idle-wakeup micro-coalescing.
;;; Tight decoupled-SSM envelopes (`<= 4700 MiB`, e.g. 4.5 GB) match the `R=2`
;;; admission gate so `R=2` bursts exit the instant request #2 arrives; wider
;;; envelopes wait for up to `4` concurrent requests (`16x32` CLUT AMX).
(def (compute-idle-coalesce-target (budget-mb : :fixnum) (max-batch : :fixnum))
  => :fixnum
  (let ((cap (if (and (fx> budget-mb 0) (fx<= budget-mb 4700)) 2 4)))
    (fxmax 1 (fxmin max-batch cap))))

;;; Stage XX: Bounded pure-condvar idle-wakeup micro-coalesce wait (seconds).
;;; Returns `0.0` unless a decoupled-SSM scheduler is idle (`n-active == 0`) with
;;; `1 <= n-pending < target-batch`, not shutting down, and `remaining-s > 0.0`.
;;; Strictly clamped to `[0.0, 0.008]` (8 ms max, zero `thread-sleep!`, deadlock-free).
(def (compute-idle-coalesce-wait-s (ssm-decoupled? : :boolean)
                                   (n-active : :fixnum)
                                   (n-pending : :fixnum)
                                   (target-batch : :fixnum)
                                   (shutting-down? : :boolean)
                                   (remaining-s : :flonum))
  => :flonum
  (if (and ssm-decoupled?
           (fx= n-active 0)
           (fx>= n-pending 1)
           (fx< n-pending target-batch)
           (not shutting-down?)
           (> remaining-s 0.0))
    (if (> remaining-s 0.008) 0.008 remaining-s)
    0.0))

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (reclaimed-since-active? #t)
          (coalesced-this-idle? #f)
          (ds-pipe (ensure-default-dual-slot-pipeline!))
          (moe-tbl (ensure-default-moe-strata! s.model (memory-governor-budget-mb)))
          (moe-tick 0)
          (eos (c-kont-tok-eos-id s.tok)))
      (dynamic-wind
        void
        (lambda ()
          (let loop ()
        ;; 0. Reclaim idle decoupled-SSM GPU tail slots `[high..bound)`, `spec_ssm_ring`,
        ;;    and zero-retention `looped_coda_ssm_buf` once each burst drains to idle —
        ;;    EVEN when `%sb-cache` keeps slot 0 warm (`ssm_live_slots >= 1`).
        (if (pair? active)
          (begin
            (set! reclaimed-since-active? #f)
            (set! coalesced-this-idle? #f))
          (when (not reclaimed-since-active?)
            (when (fx= (c-kont-model-ssm-decoupled s.model) 1)
              (c-kont-engine-reclaim-idle-gpu-mem s.engine)
              (when s.bctx    (c-kont-batch-advise-spec-ssm-ring-idle s.bctx    s.model 0))
              (when s.bctx-pf (c-kont-batch-advise-spec-ssm-ring-idle s.bctx-pf s.model 0)))
            (when moe-tbl
              (moe-strata-live-reclaim-idle! (:- moe-tbl moe-strata-table) s.model))
            (set! reclaimed-since-active? #t)))
        (when (fx> (memory-governor-budget-mb) 0)
          ;; Stage XVII-3: Preserve the tiny (~512 KiB) CPU Lineage bigram pool across
          ;; Tier-2 hard memory reclaims so warm requests retain 0-ms Lineage drafting
          ;; under tight 4.5 GB caps (explicit /v1/sessions/clear & shutdown still clear it).
          (memory-governor-tick! s active (now-ms)
            (lambda (st force?) (sweep-expired-sessions! st force? #f))))
        ;; Stage XI-A: Closed-loop POO Online Self-Tuning + Live SRFI-226 Hard-Watermark Preemption.
        (let ((plvl (memory-governor-pressure-code)))
          (online-profile-tuner-tick! s active (now-ms) (has-active-vm-programs? s))
          (cond
           ((and (fx>= plvl 2) (pair? active) (not (server-shutting-down?)))
            (set! active (preempt-low-priority-reqs-on-pressure! active plvl)))
           ((and (fx< plvl 2) (fx> (online-tuner-preempted-count) 0))
            (set! active (resume-preempted-reqs-if-headroom! active plvl)))
           ((and (null? active) (fx< plvl 3) (fx> (online-tuner-preempted-count) 0)
                 (not (server-shutting-down?)))
            ;; Forward-progress anchor guarantee: once the active anchor finishes under
            ;; sustained non-critical `hard` pressure (plvl=2), resume 1 suspended request
            ;; so it completes and releases its pinned KV/SSM slabs (no |active|=0 deadlock).
            (set! active (resume-preempted-reqs-if-headroom! active 1 1)))))
        ;; 1. Admit pending requests (wait on condvar if completely idle)
        (mutex-lock! s.q-mutex)
        (when (and (null? active)
                   (null? s.pending-reqs)
                   (not (has-scheduler-exclusive? s))
                   (not (has-scheduler-wave-quantum? s))
                   (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                   (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
                   (or (not (server-shutting-down?))
                       (has-active-vm-programs? s)))
          (set! coalesced-this-idle? #f)
          (if (or (server-shutting-down?) (fx> (online-tuner-preempted-count) 0))
            (mutex-unlock! s.q-mutex s.q-cv 0.05)
            (mutex-unlock! s.q-mutex s.q-cv))
          (mutex-lock! s.q-mutex))
        ;; Stage XX: Bounded pure-condvar idle-wakeup micro-coalescing (<= 8 ms, zero
        ;; `thread-sleep!`) so R=2..4 concurrent HTTP requests arriving ~0.5-4 ms apart
        ;; enter tick-0 coalesced prefill / AMX verify in lockstep (eliminating 700-1090 ms
        ;; `queue_wait_ms` serialization).
        (when (and (not coalesced-this-idle?)
                   (null? active)
                   (pair? s.pending-reqs)
                   (fx= (c-kont-model-ssm-decoupled s.model) 1)
                   (not (has-scheduler-exclusive? s))
                   (not (has-scheduler-wave-quantum? s))
                   (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                   (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
          (set! coalesced-this-idle? #t)
          (let* ((target (compute-idle-coalesce-target (memory-governor-budget-mb) s.max-batch))
                 (deadline (+ (now-s) 0.008)))
            (let clp ()
              (let ((rem (compute-idle-coalesce-wait-s
                           #t 0 (length s.pending-reqs) target
                           (server-shutting-down?) (- deadline (now-s)))))
                (when (and (> rem 0.0)
                           (not (has-scheduler-exclusive? s))
                           (not (has-scheduler-wave-quantum? s))
                           (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                           (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                  (mutex-unlock! s.q-mutex s.q-cv rem)
                  (mutex-lock! s.q-mutex)
                  (clp))))))
        (let ((force-clear? (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0))
              (pending-rel s.pending-session-releases)
              (pending-waiters s.pending-release-waiters))
          (when (pair? pending-rel)
            (set! s.pending-session-releases '()))
          (when (pair? pending-waiters)
            (set! s.pending-release-waiters '()))
          (when force-clear?
            (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release))
            (when (null? active) (reset-prefill-coalescer-state!)))
          (atomic-fxbox-set! s.sweep-needed? 0 (memory-order release))
          (for-each
            (lambda (sid)
              (when (string? sid)
                (let ((entry (hash-get s.session-seqs sid)))
                  (when entry
                    (using (ps entry :- pinned-session)
                      (set! ps.expire-ms 0))))))
            pending-rel)
          (sweep-expired-sessions! s force-clear?)
          (when (pair? pending-waiters)
            (atomic-fxbox-fetch-add! s.zero-sleep-reclaims (length pending-waiters) (memory-order relaxed))
            (for-each (lambda (c) (completion-try-post! c #t)) pending-waiters)))
        (when (and (null? active) (has-scheduler-exclusive? s))
          (mutex-unlock! s.q-mutex)
          (drain-scheduler-exclusive! s)
          (mutex-lock! s.q-mutex))
        ;; Cooperative wave-granular Continuation VM interleaving governed by POO
        ;; `ConcurrencyProfile.cont-vm-quanta-per-tick` (default 1, hot-swappable 1..16).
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
          (let* ((now (now-ms))
                 (pending-ordered
                  (if (and (pair? s.pending-reqs) (pair? (cdr s.pending-reqs)))
                    (let* ((pvec-reqs (list->vector s.pending-reqs))
                           (n-p (vector-length pvec-reqs))
                           (cands
                            (let lp ((i 0 :- :fixnum) (acc '() :- :list))
                              (if (fx>= i n-p)
                                (reverse acc)
                                (using (rr (vector-ref pvec-reqs i) :- gen-req)
                                  (let* ((warm-p
                                          (cond
                                           ((fx> rr.spine-tok-len 0) rr.spine-tok-len)
                                           ((and rr.session-id (hash-get s.session-seqs rr.session-id))
                                            (fxquotient rr.plen 2))
                                           (else 0)))
                                         (enq-ms (inexact->exact (floor (* rr.t-enqueue-s 1000.0)))))
                                    (lp (fx+ i 1)
                                        (cons (make-admission-candidate
                                                i rr.enqueue-seq enq-ms rr.deadline-ms
                                                (fx+ rr.plen rr.max-tokens) warm-p rr.priority-boost)
                                              acc))))))))
                      (let-values (((ord reord urg) (ascent-order-pending-candidates cands now)))
                        (record-ascent-admission-stats! reord urg)
                        (map (lambda ((c :- admission-candidate))
                               (vector-ref pvec-reqs (admission-candidate-req-idx c)))
                             ord)))
                    s.pending-reqs))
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
                                     (fx= (c-kont-model-ssm-decoupled s.model) 1))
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
                                                     (if (and sq (fx= (c-kont-seq-ssm-is-sole-owner sq) 1))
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
                        (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                        (admit-req-single-flight! s r)
                        (set! active (append active (list r))))
                       ((eq? decision 'oom)
                        (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                        (finish-req! s r 'oom))
                       (else
                        (set! still-pending (append still-pending (list r)))))))
                   (else
                    (set! still-pending (append still-pending (list r)))))))
              pending-ordered)
            (set! s.pending-reqs still-pending)))
        (mutex-unlock! s.q-mutex)

        ;; Graceful shutdown exit: wait until active requests AND active cooperative
        ;; VM programs / cleanup quanta have fully drained before tearing down arena.
        (if (and (server-shutting-down?)
                 (null? active)
                 (not (has-scheduler-wave-quantum? s))
                 (not (has-active-vm-programs? s)))
          (begin
            (atomic-fxbox-set! s.active-reqs 0 (memory-order release))
            (void))
          (begin

        ;; Step 1b (ADR-0018): Fan out any newly admitted multi-choice leader that already
        ;; hit a warm prefix covering `plen - 1`, holding it for 1 tick so siblings lockstep.
        (let ((just-fanned (if (and (pair? active) (not (server-shutting-down?)))
                             (fanout-check-leaders! s active finish-req!)
                             '())))

        ;; 2. Sweep active requests for cancellation, timeout, or mid-flight fact invalidation BEFORE GPU dispatch
        (let ((now (now-ms))
              (survivors '()))
          (for-each
            (lambda ((r :- gen-req))
              (let ((dl r.deadline-ms))
                (cond
                 ((req-cancelled-now? r) (finish-req! s r 'cancelled))
                 ((and dl (>= now dl)) (finish-req! s r 'timeout))
                 (else
                  (let ((inv (req-consume-fact-invalidation! r))
                        (oom? #f))
                    (when (and inv r.contract)
                      (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
                      (if (and r.ckpt-saved?
                               (fx< r.repairs-used (plan-contract-max-repairs r.contract)))
                        (unless (trigger-plan-rollback! s r inv)
                          (set! oom? #t))
                        (begin
                          (fact-store-unbind-req! s.facts r.id)
                          (apply-repair-constraints! s r inv))))
                    (if oom?
                      (finish-req! s r 'oom)
                      (set! survivors (cons r survivors))))))))
            active)
          (set! active (reverse survivors)))
        ;; Promote waiting followers immediately if a leader was cancelled/timed-out above!
        (resolve-single-flight-waiters! s active)
        ;; Phase M1 GPU-quiescent pre-wave offload guard: spill cold cached KV to DRAM if
        ;; active requests need HBM headroom for the upcoming prefill/decode wave.
        (when (pair? active)
          (let ((wave-need (fx+ (fxquotient s.prefill-chunk (fxmax 1 s.tokens-per-block))
                                (length active) 4)))
            (when (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) wave-need)
              (offload-cold-kv-for-headroom! s wave-need))))
        ;; Phase N2: drive disjoint-slab async DRAM->HBM prefetches so SMP copies overlap active GPU waves!
        (drive-async-prefetches! s active)
        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))

        ;; 3 & 4. Phase J/K Coalesced Multi-Request Prefill + Per-Slot Dual `buf_logits[2]` Overlap:
        ;; On dual-slot async backends (Metal/CUDA), Slot 0 (`compute_logits=2`) overlaps
        ;; directly with Decode Slot 1 (`compute_logits=1`) with zero `buf_logits` race
        ;; (Quint Spec #15 & Lean Thm 51). Tracked live via zero-hop SRFI-230 atomic CAS
        ;; (`server/dual-slot-pipeline.ss`, ADR-0071 Step 1) with `dynamic-wind` unwind.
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
              (let-values (((pf-entries pf-rows pf-fin-logits? pf-ticket act-pf)
                            (stage-coalesced-prefill-wave! s active finish-req!)))
                (set! active act-pf)
                (when pf-ticket
                  (dual-slot-live-begin! ds-pipe 0)
                  (dual-slot-live-exec! ds-pipe 0 #f)
                  (set! pf-slot-active? #t))
                (when (and pf-ticket
                           (or (fixnum? pf-ticket)
                               (and pf-fin-logits?
                                    (fx= (c-kont-engine-supports-async-pipeline s.engine) 0))))
                  (set! active
                        (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                        finish-req! maybe-pin-radix-ttl!))
                  (when pf-slot-active?
                    (dual-slot-live-retire! ds-pipe 0)
                    (set! pf-slot-active? #f))
                  (resolve-single-flight-waiters! s active)
                  (let ((nf (fanout-check-leaders! s active finish-req!)))
                    (when (pair? nf) (set! just-fanned (append nf just-fanned))))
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
                              (V (c-kont-model-vocab-size s.model))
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
                                                (fx< (c-kont-dfa-cached-masks r.dfa)
                                                     (c-kont-dfa-num-states r.dfa)))
                                       (set! any-cold-dfa? #t))
                                     (let ((sbs (if (and r.dfa (fx>= r.dfa-state 0) r.bitset)
                                                  (or r.step-bitset
                                                      (let ((created (c-kont-bitset-create V)))
                                                        (set! r.step-bitset created)
                                                        created))
                                                  #f)))
                                       (vector-set! jobs i (vector r.dfa r.dfa-state r.bitset sbs))
                                       (vector-set! smp-eligible i #t)
                                       (set! any-constrained? #t))))
                                 (plp (fx+ i 1))))
                             (when any-constrained?
                               (smp-parallel-stage-step-bitsets!
                                 jobs smp-bs-vec smp-pop-vec V s.tok
                                 (smp-exec-cutoff (if any-cold-dfa? 'cold-dfa 'warm-dfa))
                                 (smp-exec-pool-workers)))))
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
                                                  (bs (c-kont-bitset-popcount bs))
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
                                                       (active-layer-slice-cuts s.model s.engine))))
                                 (set! dec-retire-thunk
                                       (if (and (list? slice-cuts) (pair? slice-cuts))
                                         (let ((sran (execute-live-sliced-wave!
                                                       s.engine s.bctx (c-kont-model-n-layers s.model)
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
                    (sync-server-dag-regime! s wave-regime)))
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
                (set! active
                      (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                      finish-req! maybe-pin-radix-ttl!))
                (when pf-slot-active?
                  (dual-slot-live-retire! ds-pipe 0)
                  (set! pf-slot-active? #f))
                (resolve-single-flight-waiters! s active)
                (let ((nf (fanout-check-leaders! s active finish-req!)))
                  (when (pair? nf) (set! just-fanned (append nf just-fanned)))))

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
              (when dec-retire-thunk
                (let* ((t-dc0 (if pf-ticket (now-s) dec-submit-s))
                       (ran   (:- (dec-retire-thunk) :fixnum))
                       (dc-ms (* (- (now-s) t-dc0) 1000.0)))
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
                                                  (if p.logprobs? p.top-logprobs 0)
                                                  p.bias-ids p.bias-vals p.bias-len))
                                        (fill (fx+ idx 1) (fx+ slot 1) (cdr ws)))
                                      (fill (fx+ idx 1) slot (cdr ws)))))))
                            (smp-parallel-sample-batch!
                              s.engine s-jobs smp-toks smp-clps smp-tcnts smp-tids smp-tlps
                              (smp-exec-cutoff 'sample) (smp-exec-pool-workers))))
                      (let res-loop ((idx 0 :- :fixnum) (ws ordered-wave :- :list))
                        (when (pair? ws)
                          (let ((wv (car ws)))
                            (using (r (vector-ref wv 0) :- gen-req)
                              (let* ((first-step? (vector-ref wv 1))
                                     (step-bs (vector-ref wv 2))
                                     (contract r.contract)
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
                                  (set! r.decode-ms (+ r.decode-ms dc-ms))
                                  (set! r.spec-passes (fx+ r.spec-passes 1))
                                  (when first-step?
                                    (set! r.prefill-pos r.plen)
                                    (maybe-pin-radix-ttl! s r))
                                  (when r.in-repair?
                                    (set! r.recompute-toks (fx+ r.recompute-toks 1)))
                                  (cond
                                   ((req-cancelled-now? r)
                                    (set! active (remove-eq r active))
                                    (finish-req! s r 'cancelled))
                                   ((fx< nt 0)
                                    ;; Unsatisfiable constraint intersection (empty bitset -> argmax -1):
                                    ;; fail closed immediately without pushing -1 or feeding OOB token to GPU.
                                    (when contract
                                      (discard-sse-buf! s r)
                                      (set! r.accepted? #f))
                                    (set! active (remove-eq r active))
                                    (finish-req! s r 'constraint_unsat))
                                   ((fx= nt eos)
                                    (if contract
                                      (let* ((t-c0 (now-s))
                                             (txt (decode-token-list s.tok (reverse r.gen-ids)))
                                             (vres (validate-clause-full! s r txt)))
                                        (set! r.check-ms (+ r.check-ms (* (- (now-s) t-c0) 1000.0)))
                                        (if (car vres)
                                          (begin
                                            (flush-sse-buf! r)
                                            (set! r.accepted? #t)
                                            (set! active (remove-eq r active))
                                            (finish-req! s r 'stop))
                                          (if (fx< r.repairs-used (plan-contract-max-repairs contract))
                                            (unless (trigger-plan-rollback! s r (cdr vres))
                                              (set! active (remove-eq r active))
                                              (finish-req! s r 'oom))
                                            (begin
                                              (discard-sse-buf! s r)
                                              (set! r.accepted? #f)
                                              (set! active (remove-eq r active))
                                              (finish-req! s r 'stop)))))
                                      (begin
                                        (set! active (remove-eq r active))
                                        (finish-req! s r 'stop))))
                                   (else
                                    (when r.verify-logits?
                                      (set! r.logits-chain
                                            (fnv64-chain r.logits-chain
                                                         (c-kont-engine-batch-logits-fnv64 s.engine idx))))
                                    (set! r.gen-ids (cons nt r.gen-ids))
                                    (when lp-entry
                                      (set! r.logprob-entries (cons lp-entry r.logprob-entries)))
                                    (set! r.last-tok nt)
                                    (set! r.decode-step (fx+ r.decode-step 1))
                                    (advance-req-dfa! s r nt)
                                    (let* ((hit-len? (fx>= r.decode-step r.max-tokens))
                                           (hit-stop? (and (pair? r.stop-seqs)
                                                           (find-earliest-stop-index
                                                             (decode-token-list s.tok (reverse r.gen-ids))
                                                             r.stop-seqs)
                                                           #t))
                                           (piece (and contract
                                                       (c-kont-tok-decode-piece s.tok nt))))
                                      (unless (or contract hit-len? hit-stop?)
                                        (maybe-publish-stream-chunk! r))
                                      (when r.stream?
                                        (if contract
                                          ;; Transactional SSE: buffer tentative piece until commit boundary!
                                          (when piece (set! r.sse-buf (cons piece r.sse-buf)))
                                          ;; P4 True-SMP Zero-Bubble offload: decode & dispatch on worker core!
                                          (smp-post-emit-token! s r nt)))
                                      ;; Dynamic live fact dependency binding as quote IDs emerge mid-clause
                                      (when (and contract piece (plan-contract-use-live-facts? contract)
                                                 (or (string-contains? piece "\"")
                                                     (string-contains? piece ",")
                                                     (string-contains? piece "}")
                                                     (string-contains? piece "\n")))
                                        (let ((recent-txt (decode-token-list s.tok (take-recent-ids r.gen-ids 12))))
                                          (for-each
                                            (lambda ((qid :- :string))
                                              (when (fact-store-get s.facts qid)
                                                (bind-req-fact-dep! s r qid)))
                                            (extract-quote-ids recent-txt))))
                                      (cond
                                       ((and contract (or hit-len? hit-stop?
                                                          (and (fx>= r.decode-step 4)
                                                               piece
                                                               (clause-boundary-piece? piece))))
                                        (let* ((t-c0 (now-s))
                                               (txt (decode-token-list s.tok (reverse r.gen-ids)))
                                               (vres (validate-clause-full! s r txt)))
                                          (set! r.check-ms (+ r.check-ms (* (- (now-s) t-c0) 1000.0)))
                                          (cond
                                           ((not (car vres))
                                            (if (fx< r.repairs-used (plan-contract-max-repairs contract))
                                              (unless (trigger-plan-rollback! s r (cdr vres))
                                                (set! active (remove-eq r active))
                                                (finish-req! s r 'oom))
                                              (when (or hit-len? hit-stop?)
                                                (discard-sse-buf! s r)
                                                (set! r.accepted? #f)
                                                (set! active (remove-eq r active))
                                                (finish-req! s r (if hit-stop? 'stop 'length)))))
                                           (else
                                            (flush-sse-buf! r)
                                            (fact-store-unbind-req! s.facts r.id)
                                            (bind-contract-watch-facts! s r)
                                            (save-clause-checkpoint!
                                              s r (fx+ r.plen r.decode-step -1) nt (length active))
                                            (when (or hit-len? hit-stop?)
                                              (set! r.accepted? #t)
                                              (set! active (remove-eq r active))
                                              (finish-req! s r (if hit-stop? 'stop 'length)))))))
                                       (hit-stop?
                                        (set! active (remove-eq r active))
                                        (finish-req! s r 'stop))
                                       (hit-len?
                                        (set! active (remove-eq r active))
                                        (finish-req! s r 'length))))))))))
                          (res-loop (fx+ idx 1) (cdr ws))))))))))))
              (set! moe-completed? #t))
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
                (set! dec-slot-exec? #f)))))

        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))
        (loop))))))
        (lambda ()
          (shutdown-default-moe-strata! s.model)
          (shutdown-default-dual-slot-pipeline!))))))
