;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage X-2 (ADR-0059 §6 / ADR-0062): Pure SRFI-226 Delimited-Continuation
;;; Layer-Slice Yield, Overlapped Cold-Weight `F_RDADVISE` Prefetch, 92%
;;; Hard-Watermark Fiber Preemption & Post-Retirement `MADV_DONTNEED` Eviction.
;;;
;;; Zero C business control-flow state machines:
;;;   - Declarative slice segments compile in Scheme into explicit
;;;     `KONT_SLICE_ENTRY_*` / `KONT_SLICE_EXIT_*` action masks passed straight
;;;     to the stateless C11/Metal actuator (`c-kont-batch-set-layer-slice-plan`).
;;;   - Async POSIX cold-layer prefetch (`F_RDADVISE` / `MADV_WILLNEED`) and
;;;     post-retirement eviction (`MADV_DONTNEED`) execute exclusively on Stage
;;;     X-1's Unified Async IO Lane (Lane B, `smp-exec-io-submit!`).
;;;   - Cooperative GPU yielding, hot-request interleaving, and 92% hard-watermark
;;;     preemption/resume execute exclusively on Stage X-1's SRFI-226 Delimited-
;;;     Continuation Fiber Plane (Lane C, `kont-fiber-scheduler`).
;;;
;;; Strictly ZERO `:clan/poo/*`, ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/completion
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/memory-governor)

(export +KONT-SLICE-ENTRY-EMBED+
        +KONT-SLICE-ENTRY-LOAD-X+
        +KONT-SLICE-EXIT-SAVE-X+
        +KONT-SLICE-EXIT-LOGITS+
        (struct-out layer-slice-segment)
        compile-layer-slice-plan
        compile-multi-layer-slice-plan
        compute-rolling-cold-cuts
        compute-adaptive-rolling-cuts
        engine-supports-layer-slice?
        active-layer-slice-cuts
        submit-cold-layer-prefetch!
        submit-cold-layer-evict!
        make-sliced-step-fiber-thunk
        run-sliced-fiber-step!
        execute-live-sliced-wave!
        run-cooperative-hot-cold-wave!
        reset-layer-slice-continuation-metrics!
        layer-slice-continuation-metrics)

;;; =========================================================================
;;; 1. Declarative C11/Metal Slice Action Flags (1-to-1 with `kont_abi.h`)
;;; =========================================================================

(def +KONT-SLICE-ENTRY-EMBED+  1)
(def +KONT-SLICE-ENTRY-LOAD-X+ 2)
(def +KONT-SLICE-EXIT-SAVE-X+  4)
(def +KONT-SLICE-EXIT-LOGITS+  8)

;;; Lock-free telemetry counters for Stage X-2 slice continuation lifecycle.
(def %slice-segments-executed   (make-fx-counter 0))
(def %slice-yields-total        (make-fx-counter 0))
(def %slice-prefetch-submitted  (make-fx-counter 0))
(def %slice-prefetch-bytes      (make-fx-counter 0))
(def %slice-evict-submitted     (make-fx-counter 0))
(def %slice-evict-bytes         (make-fx-counter 0))
(def %slice-preempt-resumes     (make-fx-counter 0))
(def %slice-live-waves          (make-fx-counter 0))
(def %slice-live-prefill-waves  (make-fx-counter 0))
(def %slice-live-decode-waves   (make-fx-counter 0))
(def %slice-live-spec-waves     (make-fx-counter 0))
(def %slice-live-spec-rows      (make-fx-counter 0))

;; Dedicated Lane C SRFI-226 scheduler for live server wave slicing (isolated from
;; request-level hard-pressure preemption in `online-profile-tuner.ss`).
(def %live-slice-fiber-sched    (create-kont-fiber-scheduler 'kont-live-layer-slice-prompt))

(def (reset-layer-slice-continuation-metrics!) => :void
  (fx-counter-set! %slice-segments-executed 0)
  (fx-counter-set! %slice-yields-total 0)
  (fx-counter-set! %slice-prefetch-submitted 0)
  (fx-counter-set! %slice-prefetch-bytes 0)
  (fx-counter-set! %slice-evict-submitted 0)
  (fx-counter-set! %slice-evict-bytes 0)
  (fx-counter-set! %slice-preempt-resumes 0)
  (fx-counter-set! %slice-live-waves 0)
  (fx-counter-set! %slice-live-prefill-waves 0)
  (fx-counter-set! %slice-live-decode-waves 0)
  (fx-counter-set! %slice-live-spec-waves 0)
  (fx-counter-set! %slice-live-spec-rows 0)
  (set! %live-slice-fiber-sched (create-kont-fiber-scheduler 'kont-live-layer-slice-prompt))
  (void))

(def (layer-slice-continuation-metrics)
  (hash ("slice_segments_executed"   (fx-counter-ref %slice-segments-executed))
        ("slice_yields_total"        (fx-counter-ref %slice-yields-total))
        ("slice_prefetch_submitted"  (fx-counter-ref %slice-prefetch-submitted))
        ("slice_prefetch_bytes"      (fx-counter-ref %slice-prefetch-bytes))
        ("slice_evict_submitted"     (fx-counter-ref %slice-evict-submitted))
        ("slice_evict_bytes"         (fx-counter-ref %slice-evict-bytes))
        ("slice_preempt_resumes"     (fx-counter-ref %slice-preempt-resumes))
        ("live_sliced_waves"         (fx-counter-ref %slice-live-waves))
        ("live_sliced_prefill_waves" (fx-counter-ref %slice-live-prefill-waves))
        ("live_sliced_decode_waves"  (fx-counter-ref %slice-live-decode-waves))
        ("live_sliced_spec_waves"    (fx-counter-ref %slice-live-spec-waves))
        ("live_sliced_spec_rows"     (fx-counter-ref %slice-live-spec-rows))
        ("rolling_cold_layers_live"  (memory-governor-rolling-cold-layers))))

;;; =========================================================================
;;; 2. Pure Declarative Multi-Segment Slice Plan Compiler
;;; =========================================================================

(defstruct layer-slice-segment
  ((layer-start    : :fixnum)
   (layer-end      : :fixnum)
   (flags          : :fixnum)
   (compute-logits : :fixnum)
   (prefetch-next  : :list)   ;; '() or (next-ls next-le)
   (evict-after    : :list))  ;; '() or (evict-ls evict-le)
  final: #t
  id: tao3k/kontinuum#layer-slice-segment)

(def (%insert-sorted-unique-cut (c : :fixnum) (xs : :list)) => :list
  (cond
    ((null? xs) (list c))
    ((fx= c (:- (car xs) :fixnum)) xs)
    ((fx< c (:- (car xs) :fixnum)) (cons c xs))
    (else (cons (car xs) (%insert-sorted-unique-cut c (cdr xs))))))

(def (%sanitize-cuts (n-layers : :fixnum) (cuts : :list)) => :list
  (let lp ((xs cuts) (acc '()))
    (if (null? xs)
      acc
      (let ((c (:- (car xs) :fixnum)))
        (lp (cdr xs)
            (if (and (fx> c 0) (fx< c n-layers))
              (%insert-sorted-unique-cut c acc)
              acc))))))

;;; Compile an arbitrary sorted list of layer boundaries `cuts` (e.g. `(52)` or
;;; `(52 58)` for 27B 64-layer rolling cold windows, or `(core-start core-end)`
;;; for Looped T=3) into explicit declarative `layer-slice-segment` records.
;;; Every segment after the first cut is tagged for overlapped prefetch before
;;; execution and post-retirement `MADV_DONTNEED` eviction after GPU completion.
(def (compile-multi-layer-slice-plan (n-layers : :fixnum)
                                     (cuts : :list)
                                     (want-logits : :fixnum := 1))
  => :list
  (if (fx<= n-layers 0)
    '()
    (let ((clean (%sanitize-cuts n-layers cuts)))
      (if (null? clean)
        (list (layer-slice-segment
                0 n-layers
                (fxior +KONT-SLICE-ENTRY-EMBED+
                       (if (fx> want-logits 0) +KONT-SLICE-EXIT-LOGITS+ 0))
                want-logits
                '()
                '()))
        (let* ((bounds (append (cons 0 clean) (list n-layers))))
          (let lp ((bs bounds) (idx 0) (acc '()))
            (if (or (null? bs) (null? (cdr bs)))
              (reverse acc)
              (let* ((ls    (:- (car bs) :fixnum))
                     (le    (:- (cadr bs) :fixnum))
                     (rest  (cdr bs))
                     (last? (null? (cdr rest)))
                     (first? (fx= idx 0))
                     (entry-fl (if first? +KONT-SLICE-ENTRY-EMBED+ +KONT-SLICE-ENTRY-LOAD-X+))
                     (exit-fl  (if last?
                                 (if (fx> want-logits 0) +KONT-SLICE-EXIT-LOGITS+ 0)
                                 +KONT-SLICE-EXIT-SAVE-X+))
                     (pf-next  (if last?
                                 '()
                                 (list le (:- (cadr rest) :fixnum))))
                     (ev-after (if first? '() (list ls le))))
                (lp rest
                    (fx+ idx 1)
                    (cons (layer-slice-segment
                            ls le
                            (fxior entry-fl exit-fl)
                            (if last? want-logits 0)
                            pf-next
                            ev-after)
                          acc))))))))))

(def (compile-layer-slice-plan (n-layers : :fixnum)
                               (split-k : :fixnum)
                               (want-logits : :fixnum := 1))
  => :list
  (compile-multi-layer-slice-plan
    n-layers
    (if (and (fx> split-k 0) (fx< split-k n-layers)) (list split-k) '())
    want-logits))

;;; Derive rolling cold-layer cuts directly from Stage X-1's POO MemoryEnvelope
;;; `rolling-cold-layers` slot (e.g. 64L model with rolling=12 -> `(52)`).
(def (compute-rolling-cold-cuts (n-layers : :fixnum)
                                (rolling-cold-layers : :fixnum := -1))
  => :list
  (let ((rc (if (fx>= rolling-cold-layers 0)
              rolling-cold-layers
              (memory-governor-rolling-cold-layers))))
    (if (and (fx> rc 0) (fx< rc n-layers))
      (list (fx- n-layers rc))
      '())))

;;; Stage XII adaptive rolling cold cuts:
;;;   - Under `hard >= 92%` with wide cold tail (`rc >= 12`, `n-layers >= 32`),
;;;     splits the cold tail into 2 rolling sub-windows (e.g. 64L `rc=16` ->
;;;     `'(48 56)`) so `[48..56)` is evicted via `MADV_DONTNEED` immediately
;;;     before `[56..64)` runs, halving peak cold resident RAM (~625 MB vs ~1.25 GB).
;;;   - Otherwise falls back to a single hot/cold boundary `(n-layers - rc)`.
(def (compute-adaptive-rolling-cuts (n-layers : :fixnum)
                                    (rolling-cold-layers : :fixnum := -1)
                                    (pressure-level : :fixnum := -1))
  => :list
  (let* ((rc (if (fx>= rolling-cold-layers 0)
               rolling-cold-layers
               (memory-governor-rolling-cold-layers)))
         (pl (if (fx>= pressure-level 0)
               pressure-level
               (memory-governor-pressure-code))))
    (cond
      ((or (fx<= rc 0) (fx>= rc n-layers)) '())
      ((and (fx>= pl 2) (fx>= rc 12) (fx>= n-layers 32))
       (let* ((c1 (fx- n-layers rc))
              (c2 (fx- n-layers (fxquotient rc 2))))
         (if (and (fx> c1 0) (fx> c2 c1) (fx< c2 n-layers))
           (list c1 c2)
           (list c1))))
      (else
       (list (fx- n-layers rc))))))

;;; Fail-closed hardware/topology eligibility gate for live declarative layer-slice
;;; execution across all Plan-VM unified backends (Metal, CPU, CUDA) and
;;; non-looped architectures (GQA, Hybrid DeltaNet SSM, MLA-MoE).
(def (engine-supports-layer-slice? model eng) => :boolean
  (let ((bn (c-kont-engine-backend-name eng)))
    (and (or (string=? bn "metal")
             (string=? bn "cpu")
             (string=? bn "cuda"))
         (fx<= (c-kont-model-loop-passes model) 1)
         (fx>= (c-kont-model-n-layers model) 2))))

;;; Active live server layer-slice cut list (`'()` => zero-overhead unsliced fast path).
(def (drain-cold-evict-completions! (ev-comps : :list))
  => :fixnum
  (let lp ((cs ev-comps) (tot 0))
    (if (null? cs)
      (begin
        (when (fx> tot 0)
          (memory-governor-record-reclaimable-cold-bytes! tot))
        tot)
      (let* ((raw (completion-wait! (car cs)))
             (b   (if (and (pair? raw) (eq? (car raw) 'ok)) (cdr raw) raw)))
        (lp (cdr cs) (if (and (fixnum? b) (fx> b 0)) (fx+ tot b) tot))))))

(def (active-layer-slice-cuts model eng) => :list
  (let ((cuts (if (not (engine-supports-layer-slice? model eng))
                '()
                (compute-adaptive-rolling-cuts (c-kont-model-n-layers model)))))
    (when (null? cuts)
      (memory-governor-record-reclaimable-cold-bytes! 0))
    cuts))

;;; =========================================================================
;;; 3. Lane B Non-Blocking POSIX Prefetch (`F_RDADVISE`) & Evict (`MADV_DONTNEED`)
;;; =========================================================================

(def (submit-cold-layer-prefetch! eng (layer-start : :fixnum) (layer-end : :fixnum))
  (fx-counter-add! %slice-prefetch-submitted 1)
  (smp-exec-io-submit!
    'cold-layer-prefetch
    (lambda ()
      (let ((bytes (c-kont-engine-prefetch-layer-range eng layer-start layer-end)))
        (when (and (fixnum? bytes) (fx> bytes 0))
          (fx-counter-add! %slice-prefetch-bytes bytes))
        bytes))))

(def (submit-cold-layer-evict! eng (layer-start : :fixnum) (layer-end : :fixnum))
  (fx-counter-add! %slice-evict-submitted 1)
  (smp-exec-io-submit!
    'cold-layer-evict
    (lambda ()
      (let ((bytes (c-kont-engine-evict-layer-range eng layer-start layer-end)))
        (when (and (fixnum? bytes) (fx> bytes 0))
          (fx-counter-add! %slice-evict-bytes bytes))
        bytes))))

;;; =========================================================================
;;; 4. Lane C SRFI-226 Delimited-Continuation Sliced Fiber Execution
;;; =========================================================================

;;; Build a pure SRFI-226 delimited-continuation fiber thunk that executes a
;;; compiled multi-segment slice plan on `eng` + `bctx` inside `sched`:
;;;   1. Before each segment: checks 92% hard-watermark preemption gate via
;;;      `smp-exec-maybe-preempt-on-pressure!` (suspends low-priority fibers
;;;      cleanly at the exact slice boundary with zero GPU stall).
;;;   2. Executes the declarative `[ls, le)` slice via `c-kont-batch-set-layer-slice-plan`
;;;      + `c-kont-engine-batch-exec`.
;;;   3. Strictly AFTER GPU completion of a cold segment, submits non-blocking
;;;      `MADV_DONTNEED` eviction on Lane B.
;;;   4. When another cold segment follows, concurrently submits `F_RDADVISE`
;;;      prefetch on Lane B and yields via `smp-exec-fiber-yield!` (`'layer-slice`)
;;;      so hot fibers immediately interleave on Metal GPU!
;;; Returns `(list ran-count evict-completions)` when all segments complete.
(def (make-sliced-step-fiber-thunk (sched : kont-fiber-scheduler)
                                   eng
                                   bctx
                                   (n-layers : :fixnum)
                                   (cuts : :list)
                                   (priority : :fixnum := 0)
                                   (det-gemm : :fixnum := 1)
                                   (want-logits : :fixnum := 1)
                                   (pressure-probe-fn : :procedure := memory-governor-pressure-code))
  => :procedure
  (let ((plan (compile-multi-layer-slice-plan n-layers cuts want-logits)))
    (lambda ()
      (let lp ((segs plan) (last-ran 0) (ev-comps '()))
        (if (null? segs)
          (begin
            (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
            (list last-ran (reverse ev-comps)))
          (let ((seg (car segs)))
            (using (s seg :- layer-slice-segment)
              ;; 1. 92% hard-watermark cooperative preemption BEFORE touching GPU
              (let ((gate (smp-exec-maybe-preempt-on-pressure!
                            sched
                            (:- (pressure-probe-fn) :fixnum)
                            priority)))
                (when (eq? gate 'pressure-cleared)
                  (fx-counter-add! %slice-preempt-resumes 1)))
              ;; 2. Stateless declarative C11/Metal slice execution
              (c-kont-batch-set-layer-slice-plan bctx s.layer-start s.layer-end s.flags)
              (let ((ran (c-kont-engine-batch-exec eng bctx det-gemm s.compute-logits)))
                (when (fx< ran 0)
                  (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
                  (error "Sliced Metal/C11 batch execution failed" s.layer-start s.layer-end ran))
                (fx-counter-add! %slice-segments-executed 1)
                ;; 3. Post-retirement cold-layer eviction strictly AFTER GPU ticket finishes
                (let ((ev-comps2
                       (if (pair? s.evict-after)
                         (cons (submit-cold-layer-evict!
                                 eng
                                 (:- (car s.evict-after) :fixnum)
                                 (:- (cadr s.evict-after) :fixnum))
                               ev-comps)
                         ev-comps)))
                  ;; 4. Overlapped Lane B F_RDADVISE prefetch + SRFI-226 cooperative yield
                  (when (pair? s.prefetch-next)
                    (let* ((pls  (:- (car s.prefetch-next) :fixnum))
                           (ple  (:- (cadr s.prefetch-next) :fixnum))
                           (comp (submit-cold-layer-prefetch! eng pls ple)))
                      (fx-counter-add! %slice-yields-total 1)
                      (smp-exec-fiber-yield! sched 'layer-slice (vector comp pls ple))))
                  (lp (cdr segs) ran ev-comps2))))))))))

;;; Drive a single sliced fiber to completion inside `sched`, optionally invoking
;;; `on-yield-fn` (e.g. to interleave hot requests on the same Metal GPU while
;;; Lane B prefetches cold layers) and waiting cleanly on Lane B completions
;;; (strictly zero `thread-sleep!`).
(def (run-sliced-fiber-step! (sched : kont-fiber-scheduler)
                             eng
                             bctx
                             (n-layers : :fixnum)
                             (cuts : :list)
                             (priority : :fixnum := 0)
                             (det-gemm : :fixnum := 1)
                             (want-logits : :fixnum := 1)
                             (pressure-probe-fn : :procedure := memory-governor-pressure-code)
                             (on-yield-fn : :procedure := void))
  (let ((thunk (make-sliced-step-fiber-thunk
                 sched eng bctx n-layers cuts priority det-gemm want-logits pressure-probe-fn)))
    (let-values (((st0 val0) (smp-exec-run-fiber! sched priority thunk)))
      (let lp ((st st0) (val val0))
        (cond
          ((eq? st 'done)
           (let ((ev-comps (cadr val)))
             (drain-cold-evict-completions! ev-comps)
             (car val)))
          ((eq? st 'suspended)
           (using (fb val :- suspended-fiber)
             (on-yield-fn fb)
             (cond
               ((eq? fb.reason 'layer-slice)
                (let ((comp (vector-ref fb.payload 0)))
                  (when (Completion? comp)
                    (completion-wait! comp)))
                (let-values (((st2 val2) (smp-exec-resume-fiber! sched fb 'cold-ready)))
                  (lp st2 val2)))
               ((eq? fb.reason 'mem-pressure)
                (let-values (((st2 val2) (smp-exec-resume-fiber! sched fb 'pressure-cleared)))
                  (lp st2 val2)))
               (else
                (let-values (((st2 val2) (smp-exec-resume-fiber! sched fb 'resumed)))
                  (lp st2 val2))))))
          (else
           (error "Unexpected delimited fiber status" st)))))))

;;; Execute one live server prefill or decode wave via declarative SRFI-226
;;; layer-slice continuation (`priority = 1` so the already-admitted wave
;;; completes deterministically without self-preempting; request-level 92%
;;; preemption runs in `scheduler-core.ss` before wave dispatch). Always resets
;;; `bctx` slice plan back to `(0, 0, 0)` on exit.
(def (execute-live-sliced-wave! eng
                                bctx
                                (n-layers : :fixnum)
                                (cuts : :list)
                                (det-gemm : :fixnum)
                                (want-logits : :fixnum)
                                (wave-kind : :symbol := 'decode))
  => :fixnum
  (fx-counter-add! %slice-live-waves 1)
  (cond
    ((eq? wave-kind 'prefill)
     (fx-counter-add! %slice-live-prefill-waves 1))
    ((eq? wave-kind 'spec-verify)
     (fx-counter-add! %slice-live-spec-waves 1))
    (else
     (fx-counter-add! %slice-live-decode-waves 1)))
  (let ((ran
         (with-catch
           (lambda (_e)
             (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
             -1)
           (lambda ()
             (:- (run-sliced-fiber-step!
                   %live-slice-fiber-sched eng bctx n-layers cuts
                   1 det-gemm want-logits (lambda () 0))
                 :fixnum)))))
    (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
    (when (and (eq? wave-kind 'spec-verify) (fx> ran 0))
      (fx-counter-add! %slice-live-spec-rows ran))
    ran))

;;; Cooperative Hot+Cold multi-fiber wave driver:
;;;   1. Starts cold sliced fiber (`priority=0`) on `sched`.
;;;   2. Whenever cold fiber yields (`'layer-slice` for Lane B prefetch OR
;;;      `'mem-pressure` at 92% hard watermark), immediately runs every pending
;;;      hot fiber (`priority=1`) on the SAME GPU with zero stall!
;;;   3. Drains memory-preempted fibers via `smp-exec-drain-mem-preempted!` once
;;;      hot wave clears memory pressure, waits cleanly on Lane B completions,
;;;      and returns `(values cold-ran hot-results interleave-count preempt-count)`.
(def (run-cooperative-hot-cold-wave! (sched : kont-fiber-scheduler)
                                     eng
                                     cold-bctx
                                     (n-layers : :fixnum)
                                     (cuts : :list)
                                     (hot-thunks : :list)
                                     (pressure-box : :box)
                                     (det-gemm : :fixnum := 1))
  (let* ((cold-thunk (make-sliced-step-fiber-thunk
                       sched eng cold-bctx n-layers cuts 0 det-gemm 1
                       (lambda () (:- (unbox pressure-box) :fixnum))))
         (pending-hot hot-thunks)
         (hot-results '())
         (interleaves 0)
         (preempts 0)
         (run-one-hot!
          (lambda ()
            (when (pair? pending-hot)
              (let ((ht (:- (car pending-hot) :procedure)))
                (set! pending-hot (cdr pending-hot))
                (let-values (((hst hval) (smp-exec-run-fiber! sched 1 ht)))
                  (unless (eq? hst 'done)
                    (error "Hot priority=1 fiber unexpectedly suspended" hst))
                  (set! hot-results (cons hval hot-results))
                  (set! interleaves (fx+ interleaves 1))))))))
    (let-values (((st0 val0) (smp-exec-run-fiber! sched 0 cold-thunk)))
      (let lp ((st st0) (val val0))
        (cond
          ((eq? st 'done)
           ;; Finish any remaining hot fibers
           (let hlp ()
             (when (pair? pending-hot)
               (run-one-hot!)
               (hlp)))
           (drain-cold-evict-completions! (cadr val))
           (values (:- (car val) :fixnum) (reverse hot-results) interleaves preempts))
          ((eq? st 'suspended)
           (using (fb val :- suspended-fiber)
             (cond
               ((eq? fb.reason 'layer-slice)
                ;; Interleave hot fiber directly on Metal GPU while Lane B prefetches!
                (run-one-hot!)
                (let ((comp (vector-ref fb.payload 0)))
                  (when (Completion? comp)
                    (completion-wait! comp)))
                (let-values (((st2 val2) (smp-exec-resume-fiber! sched fb 'cold-ready)))
                  (lp st2 val2)))
               ((eq? fb.reason 'mem-pressure)
                (set! preempts (fx+ preempts 1))
                ;; Drain high-priority hot fibers while low-priority cold fiber is parked
                (let hlp ()
                  (when (pair? pending-hot)
                    (run-one-hot!)
                    (hlp)))
                ;; Drop pressure below hard 92% watermark and drain via Lane C
                (set-box! pressure-box 0)
                (let-values (((rc outs) (smp-exec-drain-mem-preempted! sched 0 4)))
                  (if (and (fx> rc 0) (pair? outs))
                    (let ((first-out (car outs)))
                      (lp (cadr first-out) (caddr first-out)))
                    (error "Expected memory-preempted cold fiber to resume" rc))))
               (else
                (let-values (((st2 val2) (smp-exec-resume-fiber! sched fb 'resumed)))
                  (lp st2 val2))))))
          (else
           (error "Unexpected cooperative wave status" st)))))))
