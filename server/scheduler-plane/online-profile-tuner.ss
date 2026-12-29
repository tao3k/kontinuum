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
;;;        (`actor-exec-run-actor!` + `actor-exec-maybe-preempt-on-pressure!`) while
;;;        guaranteeing forward progress for >= 1 highest-priority request, and
;;;        atomically resumes suspended continuations via 3-state one-shot guard
;;;        (`actor-exec-drain-mem-preempted!`) once pressure drops below `hard`
;;;        (or drains cleanly on shutdown with `live_cow_slabs == 0`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :std/interface
        :std/iter
        (only-in :clan/poo/object .def force-object)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker)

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
        online-profile-tuner-metrics
        TunerStateSchema.
        OnlineProfileTunerTelemetryCollector.)

;;; =========================================================================
;;; 1. Compiled 128B Still-Slab Tuner State & Isolated Telemetry Sink
;;; =========================================================================

;; All 12 non-negative tuner config/baseline/EWMA scalars live in a single
;; immortal 128B-aligned `still` slab (0 GC pointers, 0 loose heap boxes).
(define-still-slab-schema tuner-state
  (feature: 'online-profile-tuner-state-slab)
  (implementation: 'cacheline-aligned-still-tuner-config-and-ewma-slab)
  (cacheline-bytes: 128)
  (fields:
    (enabled      60)
    (cooldown-ms  60)
    (hyst-ticks   60)
    (cand-streak  60)
    (base-spec-w  60)
    (base-ring    60)
    (base-chunk   60)
    (base-slice   60)
    (base-cold-l  60)
    (prev-drafted 60)
    (prev-accept  60)
    (accept-milli 60)))

(def %tuner-state-slab (make-tuner-state-slab 1))
(def %tuner-svec       (tuner-state-slab-vec %tuner-state-slab))
(def %tuner-sbase      (tuner-state-slot-base (tuner-state-slab-pad %tuner-state-slab) 0))

(def (%init-tuner-state-slab!) => :void
  (tuner-state-enabled-set!      %tuner-svec %tuner-sbase 1)
  (tuner-state-cooldown-ms-set!  %tuner-svec %tuner-sbase 500)
  (tuner-state-hyst-ticks-set!   %tuner-svec %tuner-sbase 2)
  (tuner-state-cand-streak-set!  %tuner-svec %tuner-sbase 0)
  (tuner-state-base-spec-w-set!  %tuner-svec %tuner-sbase 4)
  (tuner-state-base-ring-set!    %tuner-svec %tuner-sbase 512)
  (tuner-state-base-chunk-set!   %tuner-svec %tuner-sbase 512)
  (tuner-state-base-slice-set!   %tuner-svec %tuner-sbase 192)
  (tuner-state-base-cold-l-set!  %tuner-svec %tuner-sbase 0)
  (tuner-state-prev-drafted-set! %tuner-svec %tuner-sbase 0)
  (tuner-state-prev-accept-set!  %tuner-svec %tuner-sbase 0)
  (tuner-state-accept-milli-set! %tuner-svec %tuner-sbase 500)
  (void))

(%init-tuner-state-slab!)

;; Immutable tear-free tuner regime snapshot published via lock-free CAS
;; (`ZeroRawBoxAndAtomicMopSafety.lean` Thm 3): rules out torn
;; `(cur-regime, last-patch)` reads by concurrent `/metrics` and `/health` readers.
(defstruct tuner-regime-snapshot
  (last-swap-ms cur-regime cand-regime last-patch base-captured?)
  final: #t)

(def (%make-initial-tuner-regime-snapshot)
  (make-tuner-regime-snapshot 0 'balanced-normal 'balanced-normal '() #f))

(def %tuner-regime-snap-ab (make-atomic-box (%make-initial-tuner-regime-snapshot)))

(def (%tuner-regime-snap-ref)
  (atomic-box-ref %tuner-regime-snap-ab (memory-order acquire)))

(def (%tuner-update-regime-snap! transform-fn)
  (let lp ()
    (let* ((cur (atomic-box-ref %tuner-regime-snap-ab (memory-order acquire)))
           (nxt (transform-fn cur)))
      (if (eq? (atomic-box-compare-and-swap!
                 %tuner-regime-snap-ab cur nxt (memory-order acquire-release))
               cur)
        nxt
        (lp)))))

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for tuner counters.
(def %tuner-metric-tags
  '(tuner-ticks tuner-hotswaps tuner-hotswap-failures tuner-rollbacks
    tuner-preemptions tuner-resumes tuner-shutdown-drains))
(def (%make-tuner-metrics-sink) (make-still-telemetry-sink 8 %tuner-metric-tags))
(def %tuner-metrics-sink-ab (make-atomic-box (%make-tuner-metrics-sink)))
(def %tuner-slot-ticks       0)
(def %tuner-slot-hotswaps    1)
(def %tuner-slot-hs-fails    2)
(def %tuner-slot-rollbacks   3)
(def %tuner-slot-preemptions 4)
(def %tuner-slot-resumes     5)
(def %tuner-slot-drops       6)

(def (%tuner-metric-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot
                  (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                  slot)))
    (fxmax 0 sum)))

;; Lane C SRFI-226 Delimited-Continuation scheduler for live hard-pressure preemption.
(def %tuner-actor-sched-ab
  (make-atomic-box (create-kont-actor-scheduler 'kont-mem-preempt-prompt)))

(def (%tuner-actor-sched-ref)
  (atomic-box-ref %tuner-actor-sched-ab (memory-order acquire)))

(def (reset-online-profile-tuner!) => :void
  (%init-tuner-state-slab!)
  (atomic-box-set! %tuner-regime-snap-ab (%make-initial-tuner-regime-snapshot) (memory-order release))
  (atomic-box-set! %tuner-metrics-sink-ab (%make-tuner-metrics-sink) (memory-order release))
  (atomic-box-set! %tuner-actor-sched-ab
                   (create-kont-actor-scheduler 'kont-mem-preempt-prompt)
                   (memory-order release))
  (void))

(def (configure-online-profile-tuner! (enabled? : :boolean := #t)
                                      (cooldown-ms : :fixnum := 500)
                                      (hyst-ticks : :fixnum := 2))
  => :void
  (tuner-state-enabled-set!     %tuner-svec %tuner-sbase (if enabled? 1 0))
  (tuner-state-cooldown-ms-set! %tuner-svec %tuner-sbase (fxmax 0 (fxmin 60000 cooldown-ms)))
  (tuner-state-hyst-ticks-set!  %tuner-svec %tuner-sbase (fxmax 1 (fxmin 16 hyst-ticks)))
  (void))

(def (online-profile-tuner-enabled?) => :boolean
  (fx> (:- (tuner-state-enabled-ref %tuner-svec %tuner-sbase) :fixnum) 0))

(def (online-tuner-preempted-count) => :fixnum
  (actor-exec-scheduler-suspended-count (%tuner-actor-sched-ref)))

;;; =========================================================================
;;; 2. Pure Policy Derivation (Telemetry Tuple -> Target Regime & POO Patch)
;;; =========================================================================

(def (%capture-baseline-if-needed! (cp : compiled-runtime-profile)) => :void
  (unless (tuner-regime-snapshot-base-captured? (%tuner-regime-snap-ref))
    (using (c cp :- compiled-runtime-profile)
      (using ((cc c.concurrency-policy :- concurrency-profile-desc)
              (me c.memory-envelope :- memory-envelope-desc))
        (tuner-state-base-spec-w-set! %tuner-svec %tuner-sbase (fxmax 0 c.spec-window))
        (tuner-state-base-ring-set!   %tuner-svec %tuner-sbase (fxmax 0 c.ssm-ring-max-mib))
        (tuner-state-base-chunk-set!  %tuner-svec %tuner-sbase (fxmax 0 c.prefill-chunk-tokens))
        (tuner-state-base-slice-set!  %tuner-svec %tuner-sbase (fxmax 0 cc.kv-slice-slabs))
        (tuner-state-base-cold-l-set! %tuner-svec %tuner-sbase (fxmax 0 me.rolling-cold-layers))
        (%tuner-update-regime-snap!
          (lambda (snap)
            (make-tuner-regime-snapshot
              (tuner-regime-snapshot-last-swap-ms snap)
              (tuner-regime-snapshot-cur-regime snap)
              (tuner-regime-snapshot-cand-regime snap)
              (tuner-regime-snapshot-last-patch snap)
              #t))))))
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
      (let* ((base-w     (:- (tuner-state-base-spec-w-ref %tuner-svec %tuner-sbase) :fixnum))
             (base-ring  (:- (tuner-state-base-ring-ref   %tuner-svec %tuner-sbase) :fixnum))
             (base-chunk (:- (tuner-state-base-chunk-ref  %tuner-svec %tuner-sbase) :fixnum))
             (base-slice (:- (tuner-state-base-slice-ref  %tuner-svec %tuner-sbase) :fixnum))
             (base-cold  (:- (tuner-state-base-cold-l-ref %tuner-svec %tuner-sbase) :fixnum))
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
           (d-prev (:- (tuner-state-prev-drafted-ref %tuner-svec %tuner-sbase) :fixnum))
           (a-prev (:- (tuner-state-prev-accept-ref  %tuner-svec %tuner-sbase) :fixnum))
           (dd     (fxmax 0 (fx- d-now d-prev)))
           (da     (fxmax 0 (fx- a-now a-prev)))
           (cur    (:- (tuner-state-accept-milli-ref %tuner-svec %tuner-sbase) :fixnum)))
      (if (fx< dd 4)
        cur
        (let* ((obs  (fxmin 1000 (fxquotient (fx* da 1000) dd)))
               (next (fxquotient (fx+ (fx* cur 7) (fx* obs 3)) 10)))
          (tuner-state-prev-drafted-set! %tuner-svec %tuner-sbase (fxmax 0 d-now))
          (tuner-state-prev-accept-set!  %tuner-svec %tuner-sbase (fxmax 0 a-now))
          (tuner-state-accept-milli-set! %tuner-svec %tuner-sbase (fxmax 0 next))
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
          (telemetry-sink-record-slot!
            (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
            %tuner-slot-ticks 1)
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
                  (%tuner-update-regime-snap!
                    (lambda (snap)
                      (make-tuner-regime-snapshot
                        (tuner-regime-snapshot-last-swap-ms snap)
                        target
                        target
                        (tuner-regime-snapshot-last-patch snap)
                        (tuner-regime-snapshot-base-captured? snap))))
                  (tuner-state-cand-streak-set! %tuner-svec %tuner-sbase 0)
                  #f)
                (let* ((snap0     (%tuner-regime-snap-ref))
                       (prev-cand (tuner-regime-snapshot-cand-regime snap0))
                       (streak    (if (eq? target prev-cand)
                                    (fx+ (:- (tuner-state-cand-streak-ref %tuner-svec %tuner-sbase) :fixnum) 1)
                                    1))
                       (_         (begin
                                    (%tuner-update-regime-snap!
                                      (lambda (snap)
                                        (make-tuner-regime-snapshot
                                          (tuner-regime-snapshot-last-swap-ms snap)
                                          (tuner-regime-snapshot-cur-regime snap)
                                          target
                                          (tuner-regime-snapshot-last-patch snap)
                                          (tuner-regime-snapshot-base-captured? snap))))
                                    (tuner-state-cand-streak-set! %tuner-svec %tuner-sbase streak)))
                       (last-ms   (tuner-regime-snapshot-last-swap-ms snap0))
                       (cool-ms   (:- (tuner-state-cooldown-ms-ref %tuner-svec %tuner-sbase) :fixnum))
                       (hyst-req  (:- (tuner-state-hyst-ticks-ref  %tuner-svec %tuner-sbase) :fixnum))
                       (cool-ok?  (or urgent? (<= last-ms 0) (>= (- now last-ms) cool-ms)))
                       (hyst-ok?  (or urgent? (fx>= streak hyst-req))))
                  (if (not (and cool-ok? hyst-ok?))
                    #f
                    (let-values (((ok? _res) (hotswap-server-runtime-profile! patch)))
                      (if ok?
                        (begin
                          (%tuner-update-regime-snap!
                            (lambda (snap)
                              (make-tuner-regime-snapshot
                                now
                                target
                                target
                                patch
                                (tuner-regime-snapshot-base-captured? snap))))
                          (tuner-state-cand-streak-set! %tuner-svec %tuner-sbase 0)
                          (telemetry-sink-record-slot!
                            (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                            %tuner-slot-hotswaps 1)
                          #t)
                        (begin
                          (telemetry-sink-record-slot!
                            (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                            %tuner-slot-hs-fails 1)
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
            ;; Suspend `r` inside a genuine SRFI-226 delimited continuation actor!
            (let ((sched (%tuner-actor-sched-ref)))
              (let-values (((st _fb)
                            (actor-exec-run-actor!
                              sched
                              r.priority-boost
                              (lambda ()
                                (let ((ev (actor-exec-maybe-preempt-on-pressure!
                                            sched pressure-level r.priority-boost)))
                                  (cons ev r))))))
                (if (eq? st 'suspended)
                  (telemetry-sink-record-slot!
                    (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                    %tuner-slot-preemptions 1)
                  (set! kept (cons r kept)))))))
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
                  (actor-exec-drain-mem-preempted! (%tuner-actor-sched-ref) pressure-level max-resume)))
      (if (fx<= rc 0)
        active
        (let ((restored '()))
          (for-each
            (lambda (entry)
              (let ((st  (cadr entry))
                    (res (caddr entry)))
                (when (and (eq? st 'done) (pair? res) (gen-req? (cdr res)))
                  (telemetry-sink-record-slot!
                    (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                    %tuner-slot-resumes 1)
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
                    (actor-exec-drain-mem-preempted! (%tuner-actor-sched-ref) 0 (fxmax 64 n))))
        (let ((dropped 0))
          (for-each
            (lambda (entry)
              (let ((s-tag (cadr entry))
                    (res   (caddr entry)))
                (when (and (eq? s-tag 'done) (pair? res) (gen-req? (cdr res)))
                  (finish-req! st (cdr res) 'cancelled)
                  (set! dropped (fx+ dropped 1))
                  (telemetry-sink-record-slot!
                    (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
                    %tuner-slot-drops 1))))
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
          (telemetry-sink-record-slot!
            (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))
            %tuner-slot-rollbacks 1))
        (if ok? #t #f)))))

;;; =========================================================================
;;; 4. Observability Payload (`/health` & `/metrics`) & Std.Telemetry Collector
;;; =========================================================================

(def (online-profile-tuner-metrics)
  (let* ((snap (%tuner-regime-snap-ref))
         (lp   (tuner-regime-snapshot-last-patch snap)))
    (hash ("enabled" (online-profile-tuner-enabled?))
          ("regime" (symbol->string (tuner-regime-snapshot-cur-regime snap)))
          ("ticks" (%tuner-metric-sum %tuner-slot-ticks))
          ("tuning_hotswaps" (%tuner-metric-sum %tuner-slot-hotswaps))
          ("tuning_hotswap_failures" (%tuner-metric-sum %tuner-slot-hs-fails))
          ("tuning_rollbacks" (%tuner-metric-sum %tuner-slot-rollbacks))
          ("spec_accept_milli" (:- (tuner-state-accept-milli-ref %tuner-svec %tuner-sbase) :fixnum))
          ("cooldown_ms" (:- (tuner-state-cooldown-ms-ref %tuner-svec %tuner-sbase) :fixnum))
          ("hysteresis_ticks" (:- (tuner-state-hyst-ticks-ref %tuner-svec %tuner-sbase) :fixnum))
          ("preempted_requests_active" (online-tuner-preempted-count))
          ("preemptions_total" (%tuner-metric-sum %tuner-slot-preemptions))
          ("resumes_total" (%tuner-metric-sum %tuner-slot-resumes))
          ("shutdown_drains" (%tuner-metric-sum %tuner-slot-drops))
          ("last_patch_slots" (map (lambda (kv) (symbol->string (car kv))) lp)))))

(.def (OnlineProfileTunerTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'online-profile-tuner-telemetry-collector
  implementation-name: 'still-slab-online-profile-tuner-collector
  collector-name:      'online-profile-tuner
  metric-prefix:       "kontinuum_online_tuner_")

(.defmethod (telemetry-collect (_c (prototype OnlineProfileTunerTelemetryCollector.)))
  (qualifier policy-append)
  (telemetry-sink-snapshot (atomic-box-ref %tuner-metrics-sink-ab (memory-order acquire))))

(force-object OnlineProfileTunerTelemetryCollector.)
