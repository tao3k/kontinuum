;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop POO Online Self-Tuning Controller & Live SRFI-226 Hard-Watermark
;;; Preemption Coordinator (`server/scheduler-plane/online-profile-tuner.ss`, ADR-0059 Stage XI-A):
;;;
;;;   1. Online POO Self-Tuning (`online-profile-tuner-tick!`):
;;;        Observes live unified RAM pressure (`MemoryGovernor`), active/queued
;;;        concurrency, EWMA speculative acceptance rate `tau`, streaming SLA
;;;        victims, and Continuation VM activity; classifies the operating
;;;        regime with hysteresis + cooldown (immediate 0 ms escalation on
;;;        `hard >= 92%` / `critical >= 98%`) and dynamically derives + applies
;;;        minimal POO patches via `hotswap-server-runtime-profile!` under the
;;;        Band-5 monotonic governance floor.
;;;   2. Live SRFI-226 Delimited-Continuation Hard-Watermark Preemption:
;;;        When unified memory reaches `hard (92%)` with > 1 active request and
;;;        `MemoryEnvelope.preempt-on-hard? = #t`, captures low-priority
;;;        requests cleanly into Lane C SRFI-226 delimited continuations
;;;        (`smp-exec-run-fiber!` + `smp-exec-maybe-preempt-on-pressure!`) while
;;;        guaranteeing forward progress for >= 1 highest-priority request, and
;;;        atomically resumes suspended continuations via 3-state one-shot guard
;;;        (`smp-exec-drain-mem-preempted!`) once pressure drops below `hard`
;;;        (or drains cleanly on shutdown with `live_cow_slabs == 0`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/compute-plane/worker-executor
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/scheduler-plane/runtime-profile
        :tao3k/kontinuum/server/kv-tiering-plane/kv-slice-worker)

(export reset-online-profile-tuner!
        configure-online-profile-tuner!
        online-profile-tuner-enabled?
        online-profile-tuner-derive-patch
        online-profile-tuner-tick!
        online-profile-tuner-rollback-if-regressed!
        preempt-low-priority-reqs-on-pressure!
        resume-preempted-reqs-if-headroom!
        drain-preempted-reqs-on-shutdown!
        online-tuner-preempted-count
        online-profile-tuner-metrics)

;;; =========================================================================
;;; 1. Tuner State, Hysteresis & Lock-Free Telemetry
;;; =========================================================================

(def %tuner-enabled?       (make-fx-counter 1))
(def %tuner-cooldown-ms    (make-fx-counter 500))
(def %tuner-hyst-ticks     (make-fx-counter 2))
(def %tuner-last-swap-ms   (box 0))
(def %tuner-cur-regime     (box 'balanced-normal))
(def %tuner-cand-regime    (box 'balanced-normal))
(def %tuner-cand-streak    (make-fx-counter 0))
(def %tuner-last-patch     (box '()))

;; Baseline snapshot captured on first tick so normal regime restores cleanly.
(def %tuner-base-spec-w    (make-fx-counter 4))
(def %tuner-base-ring-mib  (make-fx-counter 512))
(def %tuner-base-chunk     (make-fx-counter 512))
(def %tuner-base-kv-slice  (make-fx-counter 192))
(def %tuner-base-cold-l    (make-fx-counter 0))
(def %tuner-base-captured? (box #f))

;; Speculative acceptance EWMA (in milli-units 0..1000)
(def %tuner-prev-drafted   (make-fx-counter 0))
(def %tuner-prev-accepted  (make-fx-counter 0))
(def %tuner-accept-milli   (make-fx-counter 500))

;; Metrics counters
(def %tuner-ticks          (make-fx-counter 0))
(def %tuner-hotswaps       (make-fx-counter 0))
(def %tuner-hotswap-fails  (make-fx-counter 0))
(def %tuner-rollbacks      (make-fx-counter 0))
(def %tuner-preemptions    (make-fx-counter 0))
(def %tuner-resumes        (make-fx-counter 0))
(def %tuner-shutdown-drops (make-fx-counter 0))

;; Lane C SRFI-226 Delimited-Continuation scheduler for live hard-pressure preemption.
(def %tuner-fiber-sched    (create-kont-fiber-scheduler 'kont-mem-preempt-prompt))

(def (reset-online-profile-tuner!) => :void
  (fx-counter-set! %tuner-enabled? 1)
  (fx-counter-set! %tuner-cooldown-ms 500)
  (fx-counter-set! %tuner-hyst-ticks 2)
  (set-box! %tuner-last-swap-ms 0)
  (set-box! %tuner-cur-regime 'balanced-normal)
  (set-box! %tuner-cand-regime 'balanced-normal)
  (fx-counter-set! %tuner-cand-streak 0)
  (set-box! %tuner-last-patch '())
  (fx-counter-set! %tuner-base-spec-w 4)
  (fx-counter-set! %tuner-base-ring-mib 512)
  (fx-counter-set! %tuner-base-chunk 512)
  (fx-counter-set! %tuner-base-kv-slice 192)
  (fx-counter-set! %tuner-base-cold-l 0)
  (set-box! %tuner-base-captured? #f)
  (fx-counter-set! %tuner-prev-drafted 0)
  (fx-counter-set! %tuner-prev-accepted 0)
  (fx-counter-set! %tuner-accept-milli 500)
  (fx-counter-set! %tuner-ticks 0)
  (fx-counter-set! %tuner-hotswaps 0)
  (fx-counter-set! %tuner-hotswap-fails 0)
  (fx-counter-set! %tuner-rollbacks 0)
  (fx-counter-set! %tuner-preemptions 0)
  (fx-counter-set! %tuner-resumes 0)
  (fx-counter-set! %tuner-shutdown-drops 0)
  (set! %tuner-fiber-sched (create-kont-fiber-scheduler 'kont-mem-preempt-prompt))
  (void))

(def (configure-online-profile-tuner! (enabled? : :boolean := #t)
                                      (cooldown-ms : :fixnum := 500)
                                      (hyst-ticks : :fixnum := 2))
  => :void
  (fx-counter-set! %tuner-enabled? (if enabled? 1 0))
  (fx-counter-set! %tuner-cooldown-ms (fxmax 0 (fxmin 60000 cooldown-ms)))
  (fx-counter-set! %tuner-hyst-ticks (fxmax 1 (fxmin 16 hyst-ticks)))
  (void))

(def (online-profile-tuner-enabled?) => :boolean
  (fx> (fx-counter-ref %tuner-enabled?) 0))

(def (online-tuner-preempted-count) => :fixnum
  (smp-exec-fiber-scheduler-suspended-count %tuner-fiber-sched))

;;; =========================================================================
;;; 2. Pure Policy Derivation (Telemetry Tuple -> Target Regime & POO Patch)
;;; =========================================================================

(def (%capture-baseline-if-needed! (cp : compiled-runtime-profile)) => :void
  (unless (unbox %tuner-base-captured?)
    (using (c cp :- compiled-runtime-profile)
      (using ((cc c.concurrency-policy :- concurrency-profile-desc)
              (me c.memory-envelope :- memory-envelope-desc))
        (fx-counter-set! %tuner-base-spec-w c.spec-window)
        (fx-counter-set! %tuner-base-ring-mib c.ssm-ring-max-mib)
        (fx-counter-set! %tuner-base-chunk c.prefill-chunk-tokens)
        (fx-counter-set! %tuner-base-kv-slice cc.kv-slice-slabs)
        (fx-counter-set! %tuner-base-cold-l me.rolling-cold-layers)
        (set-box! %tuner-base-captured? #t))))
  (void))

;;; Declarative O(1) Regime -> Policy-Transform Table (ADR-0066).
;;; Replaces six duplicated `(case regime ...)` / `(cond ((eq? regime ...) ...))`
;;; branches with one pure, extensible dispatch table returning
;;; `#(want-spec-w want-ring-mib want-chunk want-slice want-quanta want-cold-l)`.
(def (%clamp-slice (base-slice : :fixnum) (cap : :fixnum)) => :fixnum
  (if (fx= base-slice 0) 0 (fxmin base-slice cap)))

(def %regime-policy-table
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'pressure-hard
      (lambda (bw br bc bs bcl nl acc-m vic? vm? b5g? t4g?)
        (let ((cold (if (and b5g? (fx>= nl 8))
                      (if t4g?
                        (fxmax bcl (fxmax 2 (fxmin 16 (fxquotient nl 4))))
                        (fxmax bcl (fxmax 2 (fxmin 12 (fxquotient nl 5)))))
                      bcl)))
          (vector 0 64 256 (%clamp-slice bs 64) 1 cold))))
    (hash-put! ht 'pressure-soft
      (lambda (bw br bc bs bcl nl acc-m vic? vm? b5g? t4g?)
        (let ((cold (if (and b5g? (fx>= nl 8))
                      (fxmax bcl (fxmax 1 (fxmin 8 (fxquotient nl 6))))
                      bcl)))
          (vector (fxmin bw 4) (fxmin br 256) (fxmin bc 384) (%clamp-slice bs 96) 1 cold))))
    (hash-put! ht 'high-spec-throughput
      (lambda (bw br bc bs bcl nl acc-m vic? vm? b5g? t4g?)
        (vector (if (fx>= acc-m 800) 8 6) br bc
                (if vic? (%clamp-slice bs 128) bs)
                (if vm? 2 1) bcl)))
    (hash-put! ht 'burst-concurrency
      (lambda (bw br bc bs bcl nl acc-m vic? vm? b5g? t4g?)
        (vector (fxmin 4 (fxmax 2 bw)) br bc
                (if vic? (%clamp-slice bs 96) bs)
                (if vm? 2 1) bcl)))
    (hash-put! ht 'balanced-normal
      (lambda (bw br bc bs bcl nl acc-m vic? vm? b5g? t4g?)
        (vector bw br bc bs (if vm? 2 1) bcl)))
    ht))

;;; Pure regime classifier + minimal POO hot-swap patch synthesizer.
;;; Returns `(values target-regime patch-alist)`.
(def (online-profile-tuner-derive-patch (cp : compiled-runtime-profile)
                                        (pressure-level : :fixnum)
                                        (active-count : :fixnum)
                                        (queued-count : :fixnum)
                                        (accept-milli : :fixnum)
                                        (has-victim? : :boolean)
                                        (has-vm-programs? : :boolean))
  (using (c cp :- compiled-runtime-profile)
    (using ((cc c.concurrency-policy :- concurrency-profile-desc)
            (me c.memory-envelope :- memory-envelope-desc))
      (let* ((base-w     (fx-counter-ref %tuner-base-spec-w))
             (base-ring  (fx-counter-ref %tuner-base-ring-mib))
             (base-chunk (fx-counter-ref %tuner-base-chunk))
             (base-slice (fx-counter-ref %tuner-base-kv-slice))
             (base-cold  (fx-counter-ref %tuner-base-cold-l))
             (bounded-5g? (and (fx> me.max-unified-mb 0) (fx<= me.max-unified-mb 5632)))
             (tight-4g?   (and (fx> me.max-unified-mb 0) (fx<= me.max-unified-mb 4608)))
             (regime
              (cond
               ((fx>= pressure-level 2) 'pressure-hard)
               ((fx= pressure-level 1)  'pressure-soft)
               ((and (fx>= active-count 1) (fx<= active-count 4) (fx>= accept-milli 650))
                'high-spec-throughput)
               ((or (fx>= active-count 8) (fx>= queued-count 4))
                'burst-concurrency)
               (else 'balanced-normal)))
             (policy-fn (or (hash-get %regime-policy-table regime)
                            (hash-get %regime-policy-table 'balanced-normal)))
             (targets   (policy-fn base-w base-ring base-chunk base-slice base-cold
                                   c.n-layers accept-milli has-victim? has-vm-programs?
                                   bounded-5g? tight-4g?))
             (want-spec-w   (:- (vector-ref targets 0) :fixnum))
             (want-ring-mib (:- (vector-ref targets 1) :fixnum))
             (want-chunk    (:- (vector-ref targets 2) :fixnum))
             (want-slice    (:- (vector-ref targets 3) :fixnum))
             (want-quanta   (:- (vector-ref targets 4) :fixnum))
             (want-cold-l   (:- (vector-ref targets 5) :fixnum))
             ;; Emit ONLY slots whose desired value actually differs from live `cp`!
             (patch '()))
        (unless (fx= want-spec-w c.spec-window)
          (set! patch (cons (cons 'spec-window want-spec-w) patch)))
        (unless (fx= want-ring-mib c.ssm-ring-max-mib)
          (set! patch (cons (cons 'ssm-ring-max-mib want-ring-mib) patch)))
        (unless (fx= want-chunk c.prefill-chunk-tokens)
          (set! patch (cons (cons 'prefill-chunk-tokens want-chunk) patch)))
        (unless (fx= want-slice cc.kv-slice-slabs)
          (set! patch (cons (cons 'kv-slice-slabs want-slice) patch)))
        (unless (fx= want-quanta cc.cont-vm-quanta-per-tick)
          (set! patch (cons (cons 'cont-vm-quanta-per-tick want-quanta) patch)))
        (unless (fx= want-cold-l me.rolling-cold-layers)
          (set! patch (cons (cons 'rolling-cold-layers want-cold-l) patch)))
        (values regime (reverse patch))))))

(def (%update-spec-accept-ewma! (st : server-state)) => :fixnum
  (using (s st :- server-state)
    (let* ((d-now  (atomic-fxbox-ref s.spec-drafted-t (memory-order acquire)))
           (a-now  (atomic-fxbox-ref s.spec-accepted-t (memory-order acquire)))
           (d-prev (fx-counter-ref %tuner-prev-drafted))
           (a-prev (fx-counter-ref %tuner-prev-accepted))
           (dd     (fxmax 0 (fx- d-now d-prev)))
           (da     (fxmax 0 (fx- a-now a-prev)))
           (cur    (fx-counter-ref %tuner-accept-milli)))
      (if (fx< dd 4)
        cur
        (let* ((obs  (fxmin 1000 (fxquotient (fx* da 1000) dd)))
               (next (fxquotient (fx+ (fx* cur 7) (fx* obs 3)) 10)))
          (fx-counter-set! %tuner-prev-drafted d-now)
          (fx-counter-set! %tuner-prev-accepted a-now)
          (fx-counter-set! %tuner-accept-milli next)
          next)))))

;;; Closed-loop scheduler tick: evaluates live telemetry, enforces hysteresis &
;;; cooldown (bypassed immediately on `hard >= 92%`), and atomically invokes
;;; `hotswap-server-runtime-profile!` when a regime transition changes >= 1 slot.
;;; Returns `#t` iff a live POO hot-swap occurred on this tick.
(def (online-profile-tuner-tick! (st : server-state)
                                 (active : :list)
                                 (now : :integer)
                                 (has-vm-programs? : :boolean := #f)
                                 (force-immediate? : :boolean := #f))
  => :boolean
  (if (not (online-profile-tuner-enabled?))
    #f
    (let ((cp (active-runtime-profile)))
      (if (not (compiled-runtime-profile? cp))
        #f
        (using (s st :- server-state)
          (fx-counter-add! %tuner-ticks 1)
          (%capture-baseline-if-needed! cp)
          (let* ((pressure (memory-governor-pressure-code))
                 (n-act    (length active))
                 (n-q      (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
                 (acc-m    (%update-spec-accept-ewma! s))
                 (victim?  (active-has-victim? active now))
                 (urgent?  (or force-immediate? (fx>= pressure 2))))
            (let-values (((target patch)
                          (online-profile-tuner-derive-patch
                            cp pressure n-act n-q acc-m victim? has-vm-programs?)))
              (if (null? patch)
                (begin
                  (set-box! %tuner-cur-regime target)
                  (set-box! %tuner-cand-regime target)
                  (fx-counter-set! %tuner-cand-streak 0)
                  #f)
                (let* ((prev-cand (unbox %tuner-cand-regime))
                       (streak    (if (eq? target prev-cand)
                                    (fx+ (fx-counter-ref %tuner-cand-streak) 1)
                                    1))
                       (_         (begin
                                    (set-box! %tuner-cand-regime target)
                                    (fx-counter-set! %tuner-cand-streak streak)))
                       (last-ms   (unbox %tuner-last-swap-ms))
                       (cool-ms   (fx-counter-ref %tuner-cooldown-ms))
                       (hyst-req  (fx-counter-ref %tuner-hyst-ticks))
                       (cool-ok?  (or urgent? (<= last-ms 0) (>= (- now last-ms) cool-ms)))
                       (hyst-ok?  (or urgent? (fx>= streak hyst-req))))
                  (if (not (and cool-ok? hyst-ok?))
                    #f
                    (let-values (((ok? _res) (hotswap-server-runtime-profile! patch)))
                      (if ok?
                        (begin
                          (set-box! %tuner-cur-regime target)
                          (set-box! %tuner-last-swap-ms now)
                          (set-box! %tuner-last-patch patch)
                          (fx-counter-set! %tuner-cand-streak 0)
                          (fx-counter-add! %tuner-hotswaps 1)
                          #t)
                        (begin
                          (fx-counter-add! %tuner-hotswap-fails 1)
                          #f)))))))))))))

;;; =========================================================================
;;; 3. Live SRFI-226 Hard-Watermark (92%) Delimited-Continuation Preemption
;;; =========================================================================

;;; Under `hard >= 92%` pressure with `> 1` active requests, cleanly suspend
;;; low-priority requests (`r.priority-boost <= 0`) via Lane C SRFI-226
;;; delimited continuations while preserving >= 1 active request for progress.
;;; Returns the filtered `remaining-active` list.
(def (preempt-low-priority-reqs-on-pressure! (active : :list) (pressure-level : :fixnum))
  => :list
  (if (or (not (memory-governor-preempt-on-hard?))
          (fx< pressure-level 2)
          (null? active)
          (null? (cdr active)))
    active
    ;; Pick the single highest-priority anchor request to guarantee forward progress!
    (let* ((anchor
            (let lp ((xs (cdr active)) (best (car active)))
              (if (null? xs)
                best
                (let ((cur (car xs)))
                  (using ((b best :- gen-req)
                          (c cur  :- gen-req))
                    (lp (cdr xs)
                        (cond
                         ;; Never strand a zero-slab single-flight waiter (`seq == #f`)
                         ;; as sole anchor while suspending its admitted leader (`seq != #f`).
                         ((and (not b.seq) c.seq) cur)
                         ((and b.seq (not c.seq)) best)
                         ((fx> c.priority-boost b.priority-boost) cur)
                         (else best))))))))
           (kept '()))
      (for-each
        (lambda ((r :- gen-req))
          (if (or (eq? r anchor) (fx> r.priority-boost 0))
            (set! kept (cons r kept))
            ;; Suspend `r` inside a genuine SRFI-226 delimited continuation fiber!
            (let-values (((st _fb)
                          (smp-exec-run-fiber!
                            %tuner-fiber-sched
                            r.priority-boost
                            (lambda ()
                              (let ((ev (smp-exec-maybe-preempt-on-pressure!
                                          %tuner-fiber-sched pressure-level r.priority-boost)))
                                (cons ev r))))))
              (if (eq? st 'suspended)
                (fx-counter-add! %tuner-preemptions 1)
                (set! kept (cons r kept))))))
        active)
      (reverse kept))))

;;; When `pressure-level < 2` (below hard 92%), resume suspended SRFI-226
;;; continuations in highest-priority-first order and restore their exact
;;; `gen-req` back onto `active` with 0-ULP state continuity!
(def (resume-preempted-reqs-if-headroom! (active : :list)
                                         (pressure-level : :fixnum)
                                         (max-resume : :fixnum := 16))
  => :list
  (if (or (fx>= pressure-level 2)
          (fx= (online-tuner-preempted-count) 0))
    active
    (let-values (((rc outs)
                  (smp-exec-drain-mem-preempted! %tuner-fiber-sched pressure-level max-resume)))
      (if (fx<= rc 0)
        active
        (let ((restored '()))
          (for-each
            (lambda (entry)
              (let ((st  (cadr entry))
                    (res (caddr entry)))
                (when (and (eq? st 'done) (pair? res) (gen-req? (cdr res)))
                  (fx-counter-add! %tuner-resumes 1)
                  (set! restored (cons (cdr res) restored)))))
            outs)
          (append active (reverse restored)))))))

;;; During graceful shutdown, force-drain every suspended SRFI-226 request and
;;; finalize it via `finish-req!` so `live_cow_slabs == 0 ssm_live_slots == 0`.
(def (drain-preempted-reqs-on-shutdown! (st : server-state) (finish-req! : :procedure))
  => :fixnum
  (let ((n (online-tuner-preempted-count)))
    (if (fx<= n 0)
      0
      (let-values (((_rc outs)
                    (smp-exec-drain-mem-preempted! %tuner-fiber-sched 0 (fxmax 64 n))))
        (let ((dropped 0))
          (for-each
            (lambda (entry)
              (let ((s-tag (cadr entry))
                    (res   (caddr entry)))
                (when (and (eq? s-tag 'done) (pair? res) (gen-req? (cdr res)))
                  (finish-req! st (cdr res) 'cancelled)
                  (set! dropped (fx+ dropped 1))
                  (fx-counter-add! %tuner-shutdown-drops 1))))
            outs)
          dropped)))))

;;; Instant O(1) rollback guard: if post-hotswap telemetry regresses materially
;;; (>20% latency increase or >250 milli-unit acceptance drop), atomically rolls
;;; back the unified C11 Profile Bundle & Scheme policy to the prior generation.
(def (online-profile-tuner-rollback-if-regressed! (observed-lat-ms : :fixnum)
                                                  (baseline-lat-ms : :fixnum)
                                                  (observed-acc-milli : :fixnum)
                                                  (baseline-acc-milli : :fixnum))
  => :boolean
  (let ((lat-reg? (and (fx> baseline-lat-ms 0)
                       (fx> (fx* observed-lat-ms 100) (fx* baseline-lat-ms 120))))
        (acc-reg? (and (fx> baseline-acc-milli 250)
                       (fx< (fx+ observed-acc-milli 250) baseline-acc-milli))))
    (if (not (or lat-reg? acc-reg?))
      #f
      (let-values (((ok? _res) (rollback-server-runtime-profile!)))
        (when ok?
          (fx-counter-add! %tuner-rollbacks 1))
        (if ok? #t #f)))))

;;; =========================================================================
;;; 4. Observability Payload (`/health` & `/metrics`)
;;; =========================================================================

(def (online-profile-tuner-metrics)
  (let ((lp (unbox %tuner-last-patch)))
    (hash ("enabled" (online-profile-tuner-enabled?))
          ("regime" (symbol->string (unbox %tuner-cur-regime)))
          ("ticks" (fx-counter-ref %tuner-ticks))
          ("tuning_hotswaps" (fx-counter-ref %tuner-hotswaps))
          ("tuning_hotswap_failures" (fx-counter-ref %tuner-hotswap-fails))
          ("tuning_rollbacks" (fx-counter-ref %tuner-rollbacks))
          ("spec_accept_milli" (fx-counter-ref %tuner-accept-milli))
          ("cooldown_ms" (fx-counter-ref %tuner-cooldown-ms))
          ("hysteresis_ticks" (fx-counter-ref %tuner-hyst-ticks))
          ("preempted_requests_active" (online-tuner-preempted-count))
          ("preemptions_total" (fx-counter-ref %tuner-preemptions))
          ("resumes_total" (fx-counter-ref %tuner-resumes))
          ("shutdown_drains" (fx-counter-ref %tuner-shutdown-drops))
          ("last_patch_slots" (map (lambda (kv) (symbol->string (car kv))) lp)))))
