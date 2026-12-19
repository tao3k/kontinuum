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
;;;     X-1's Unified Async IO Lane (Lane B, `actor-exec-io-submit!`).
;;;   - Cooperative GPU yielding, hot-request interleaving, and 92% hard-watermark
;;;     preemption/resume execute exclusively on Stage X-1's SRFI-226 Delimited-
;;;     Continuation Fiber Plane (Lane C, `kont-fiber-scheduler`).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/sync/completion
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/lease/slice-residency-governor
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/emmu-kv/layer-slice-runtime
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/coherency
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/epistemic-bridge/bridge)

(export +KONT-SLICE-ENTRY-EMBED+
        +KONT-SLICE-ENTRY-LOAD-X+
        +KONT-SLICE-EXIT-SAVE-X+
        +KONT-SLICE-EXIT-LOGITS+
        +KONT-SLICE-KEEP-GPU-X+
        (struct-out layer-slice-segment)
        compile-layer-slice-plan
        compile-multi-layer-slice-plan
        compute-rolling-cold-cuts
        compute-adaptive-rolling-cuts
        compute-looped-3stage-cuts
        register-layer-slice-backend!
        engine-supports-layer-slice?
        active-layer-slice-cuts
        submit-cold-layer-prefetch!
        submit-cold-layer-evict!
        with-affine-kv-slab
        make-sliced-step-fiber-thunk
        run-sliced-fiber-step!
        execute-sliced-wave!
        make-wave-exec-handler-table
        perform-wave-exec!
        run-cooperative-hot-cold-wave!
        live-slice-fiber-min-parked-epoch
        layer-slice-certify-early-exit?
        layer-slice-certify-mcde-early-exit!
        reset-layer-slice-continuation-metrics!
        layer-slice-continuation-metrics
        layer-slice-abort-drain-fault-count
        reset-layer-slice-abort-drain-fault-count!
        ;; Coherency coordinator & CLOS-MOP/pipeline re-exports
        layer-spans-disjoint?
        layer-slice-prefetch-disjoint?
        layer-slice-evict-core-safe?
        layer-stream-default-coord
        layer-stream-admit-slice-transition!
        LayerStreamCoherencyEngine.
        LayerStreamCoherencyStage.
        LayerStreamCoherencyPipeline.)

;;; =========================================================================
;;; 1. Declarative C11/Metal Slice Action Flags (1-to-1 with `kont_abi.h`)
;;; =========================================================================

(def +KONT-SLICE-ENTRY-EMBED+  1)
(def +KONT-SLICE-ENTRY-LOAD-X+ 2)
(def +KONT-SLICE-EXIT-SAVE-X+  4)
(def +KONT-SLICE-EXIT-LOGITS+  8)
(def +KONT-SLICE-KEEP-GPU-X+   16)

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
(def %slice-lookahead-overlaps  (make-fx-counter 0))
(def %slice-gpu-resident-skips  (make-fx-counter 0))
(def %slice-aborted-cleanups    (make-fx-counter 0))
(def %slice-abort-drain-faults  (make-atomic-fxbox 0))
(def (layer-slice-abort-drain-fault-count) => :fixnum
  (atomic-fxbox-ref %slice-abort-drain-faults (memory-order acquire)))
(def (reset-layer-slice-abort-drain-fault-count!) => :void
  (atomic-fxbox-set! %slice-abort-drain-faults 0 (memory-order release)) (void))
(def (%slice-abort-drain-step! thunk) => :void
  (with-catch
    (lambda (_e) (atomic-fxbox-fetch-add! %slice-abort-drain-faults 1 (memory-order relaxed)) (void))
    (lambda () (thunk) (void))))
(def %slice-pressure-denials    (make-fx-counter 0))

;; Dedicated Lane C SRFI-226 scheduler managed via atomic handoff with deterministic close.
(def (live-slice-fiber-min-parked-epoch)
  (actor-exec-fiber-min-parked-epoch (layer-stream-active-scheduler)))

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
  (fx-counter-set! %slice-lookahead-overlaps 0)
  (fx-counter-set! %slice-gpu-resident-skips 0)
  (fx-counter-set! %slice-aborted-cleanups 0)
  (reset-layer-slice-abort-drain-fault-count!)
  (fx-counter-set! %slice-pressure-denials 0)
  (layer-stream-swap-scheduler! 'kont-live-layer-slice-prompt)
  (layer-stream-reset-default-coord!)
  (void))

(def (layer-slice-continuation-metrics)
  (let* ((see (stratum-early-exit-telemetry))
         (lsc (layer-stream-coord-telemetry (layer-stream-default-coord))))
    (hash ("slice_segments_executed"        (fx-counter-ref %slice-segments-executed))
          ("slice_yields_total"             (fx-counter-ref %slice-yields-total))
          ("slice_prefetch_submitted"       (fx-counter-ref %slice-prefetch-submitted))
          ("slice_prefetch_bytes"           (fx-counter-ref %slice-prefetch-bytes))
          ("slice_evict_submitted"          (fx-counter-ref %slice-evict-submitted))
          ("slice_evict_bytes"              (fx-counter-ref %slice-evict-bytes))
          ("slice_preempt_resumes"          (fx-counter-ref %slice-preempt-resumes))
          ("slice_lookahead_overlaps"       (fx-counter-ref %slice-lookahead-overlaps))
          ("slice_gpu_resident_skips"       (fx-counter-ref %slice-gpu-resident-skips))
          ("slice_aborted_cleanups"         (fx-counter-ref %slice-aborted-cleanups))
          ("slice_abort_drain_faults"       (layer-slice-abort-drain-fault-count))
          ("slice_pressure_denials"         (fx-counter-ref %slice-pressure-denials))
          ("live_sliced_waves"              (fx-counter-ref %slice-live-waves))
          ("live_sliced_prefill_waves"      (fx-counter-ref %slice-live-prefill-waves))
          ("live_sliced_decode_waves"       (fx-counter-ref %slice-live-decode-waves))
          ("live_sliced_spec_waves"         (fx-counter-ref %slice-live-spec-waves))
          ("live_sliced_spec_rows"          (fx-counter-ref %slice-live-spec-rows))
          ("rolling_cold_layers_live"       (memory-governor-rolling-cold-layers))
          ("stratum_early_exit_probes"      (cdr (assq 'probes see)))
          ("stratum_early_exits"            (cdr (assq 'certified-exits see)))
          ("stratum_recurrent_blocks"       (cdr (assq 'recurrent-barrier-blocks see)))
          ("stratum_saved_layers"           (cdr (assq 'saved-layers see)))
          ("mcde_early_exits"               (cdr (assq 'mcde-early-exits see)))
          ("mcde_saved_layers"              (cdr (assq 'mcde-saved-layers see)))
          ("mcde_saved_bytes"               (cdr (assq 'mcde-saved-bytes see)))
          ("mcde_saved_us"                  (cdr (assq 'mcde-saved-us see)))
          ("mcde_safe"                      (cdr (assq 'mcde-safe? see)))
          ("lsc_slices_admitted"            (cdr (assq 'slices-admitted lsc)))
          ("lsc_prefetch_overlap_blocks"    (cdr (assq 'prefetch-overlap-blocks lsc)))
          ("lsc_core_clobber_blocks"        (cdr (assq 'core-clobber-blocks lsc)))
          ("lsc_pingpong_fence_blocks"      (cdr (assq 'pingpong-fence-blocks lsc)))
          ("lsc_thermal_cap_mw"             (cdr (assq 'thermal-cap-mw lsc)))
          ("lsc_scheduler_swaps"            (layer-stream-scheduler-swaps))
          ("lsc_replaced_schedulers_closed" (layer-stream-replaced-schedulers-closed))
          ("lsc_safe"                       (cdr (assq 'safe? lsc))))))

;; Margin-certified depth-adaptive stratum early-exit gate (`margin > 2 * remBound`,
;; recurrent sync barrier, `0 <= check-overhead-us <= 40`, `0 < slice-us <= 1500`,
;; optional frontier shutdown & motif fencing).
(def (layer-slice-certify-early-exit? (layer : :fixnum)
                                      (total-layers : :fixnum)
                                      (top1-logit : :flonum)
                                      (top2-logit : :flonum)
                                      (rem-lipschitz-bound : :flonum)
                                      (recurrent? : :boolean)
                                      (recurrent-sync-layer : :fixnum)
                                      (check-overhead-us : :fixnum := 15)
                                      (slice-us : :fixnum := 1200)
                                      (frontier #f)
                                      (motif-key : :fixnum := -1)) => :boolean
  (stratum-margin-certified-early-exit?
    layer total-layers top1-logit top2-logit rem-lipschitz-bound
    recurrent? recurrent-sync-layer check-overhead-us slice-us frontier motif-key))

;; Direct Still-Slab `mcde-store` certification for live layer-slice continuations,
;; optionally fenced by `frontier-governance-coord` shutdown & motif refutation.
(def (layer-slice-certify-mcde-early-exit! (layer : :fixnum)
                                           (z-top : :fixnum)
                                           (z-second : :fixnum)
                                           (check-us : :fixnum := 15)
                                           (slice-us : :fixnum := 1200)
                                           (frontier #f)
                                           (motif-key : :fixnum := -1))
  (stratum-certify-depth-exit-slab!
    layer z-top z-second check-us slice-us frontier motif-key))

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
                                     (want-logits : :fixnum := 1)
                                     (keep-gpu-x? : :boolean := #f))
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
        (let* ((bounds (append (cons 0 clean) (list n-layers)))
               (keep-fl (if keep-gpu-x? +KONT-SLICE-KEEP-GPU-X+ 0)))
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
                            (fxior entry-fl exit-fl keep-fl)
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

;;; Stage XV-3 Semantic 3-Stage Slicing for Looped Recurrent-Depth Models (T > 1):
;;;   Locks Prelude + 3x-reused Hot Core `[0 .. core-end)` in segment 0 (NEVER evicted!)
;;;   while rolling Coda `[c1 .. n-layers)` in 1, 2, or 3 cold windows (`c1 >= core-end`),
;;;   halving/thirding peak active cold window RAM (~696--1,044 MiB) for 4.5--5.0 GB serving.
(def (compute-looped-3stage-cuts (n-layers : :fixnum)
                                 (core-end : :fixnum)
                                 (rolling-cold-layers : :fixnum := -1)
                                 (pressure-level : :fixnum := -1))
  => :list
  (let* ((rc (if (fx>= rolling-cold-layers 0)
               rolling-cold-layers
               (memory-governor-rolling-cold-layers)))
         (pl (if (fx>= pressure-level 0)
               pressure-level
               (memory-governor-pressure-code)))
         (c1 (fxmax core-end (fx- n-layers rc)))
         (rem (fx- n-layers c1)))
    (cond
      ((or (fx<= rc 0) (fx<= core-end 0) (fx>= core-end n-layers) (fx<= rem 0)) '())
      ((and (fx>= rem 20) (fx>= pl 1))
       (let* ((step (fxquotient (fx+ rem 2) 3))
              (c2   (fx+ c1 step))
              (c3   (fx+ c1 (fx* step 2))))
         (if (and (fx> c2 c1) (fx> c3 c2) (fx< c3 n-layers))
           (list c1 c2 c3)
           (list c1))))
      ((fx>= rem 12)
       (let ((c2 (fx+ c1 (fxquotient rem 2))))
         (if (and (fx> c2 c1) (fx< c2 n-layers))
           (list c1 c2)
           (list c1))))
      (else
       (list c1)))))

;;; Synchronized declarative Plan-VM slice-capable backend registry.
(def (register-layer-slice-backend! (backend-name : :string)) => :void
  (layer-stream-register-backend! backend-name)
  (void))

;;; Fail-closed hardware/topology eligibility gate for live declarative layer-slice execution.
(def (engine-supports-layer-slice? model eng) => :boolean
  (and (layer-stream-backend-supported? (c-kont-engine-backend-name eng))
       (fx>= (c-kont-model-n-layers model) 2)
       #t))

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
  (let* ((nl   (c-kont-model-n-layers model))
         (lp   (c-kont-model-loop-passes model))
         (ce   (if (fx> lp 1) (c-kont-model-loop-core-end model) 0))
         (cuts (cond
                 ((not (engine-supports-layer-slice? model eng)) '())
                 ((and (fx> lp 1) (fx> ce 0) (fx< ce nl))
                  (compute-looped-3stage-cuts nl ce))
                 (else
                  (compute-adaptive-rolling-cuts nl)))))
    ;; Only clear reclaimable cold bytes when rolling-cold-layers itself is disabled (<= 0).
    (when (and (null? cuts) (fx<= (memory-governor-rolling-cold-layers) 0))
      (memory-governor-record-reclaimable-cold-bytes! 0))
    cuts))

;;; =========================================================================
;;; 3. Lane B Non-Blocking POSIX Prefetch (`F_RDADVISE`) & Evict (`MADV_DONTNEED`)
;;; =========================================================================

(def (submit-cold-layer-prefetch! eng (layer-start : :fixnum) (layer-end : :fixnum))
  (fx-counter-add! %slice-prefetch-submitted 1)
  (actor-exec-io-submit!
    'cold-layer-prefetch
    (lambda ()
      (let ((bytes (engine-prefetch-layer-range eng layer-start layer-end)))
        (when (and (fixnum? bytes) (fx> bytes 0))
          (fx-counter-add! %slice-prefetch-bytes bytes))
        bytes))))

(def (submit-cold-layer-evict! eng (layer-start : :fixnum) (layer-end : :fixnum))
  (fx-counter-add! %slice-evict-submitted 1)
  (actor-exec-io-submit!
    'cold-layer-evict
    (lambda ()
      (let ((bytes (engine-evict-layer-range eng layer-start layer-end)))
        (when (and (fixnum? bytes) (fx> bytes 0))
          (fx-counter-add! %slice-evict-bytes bytes))
        bytes))))

;;; =========================================================================
;;; 4. Lane C SRFI-226 Delimited-Continuation Sliced Fiber Execution
;;; =========================================================================

;;; Build a pure SRFI-226 delimited-continuation fiber thunk that executes a
;;; compiled multi-segment slice plan on `eng` + `bctx` inside `sched`:
;;;   1. Before each segment: checks 92% hard-watermark preemption gate via
;;;      `actor-exec-maybe-preempt-on-pressure!` (suspends low-priority fibers
;;;      cleanly at the exact slice boundary with zero GPU stall).
;;;   2. Executes the declarative `[ls, le)` slice via `c-kont-batch-set-layer-slice-plan`
;;;      + `c-kont-engine-batch-exec`.
;;;   3. Strictly AFTER GPU completion of a cold segment, submits non-blocking
;;;      `MADV_DONTNEED` eviction on Lane B.
;;;   4. When another cold segment follows, concurrently submits `F_RDADVISE`
;;;      prefetch on Lane B and yields via `actor-exec-fiber-yield!` (`'layer-slice`)
;;;      so hot fibers immediately interleave on Metal GPU!
;;; Returns `(list ran-count evict-completions)` when all segments complete.
;;; Suspension-transparent affine/COW KV slab bracket across SRFI-226 slice yields:
;;;   - `clone-fn = #f` (default) enforces strict linear ownership (attempting multi-shot
;;;     clone fails closed with `continuation-clone-error`, refuting C5 Thm 2 double-free).
;;;   - Providing `clone-fn` enables COW refcount conservation across `fork-effect-k!`.
;;;   - On normal return, exception, OR parked abort, `(release-fn slab)` runs EXACTLY ONCE.
(def (with-affine-kv-slab (id : :symbol)
                          slab
                          (release-fn : :procedure)
                          (thunk : :procedure)
                          (clone-fn #f))
  (with-continuation-resource id slab clone-fn release-fn thunk))

(def (make-sliced-step-fiber-thunk (sched : kont-fiber-scheduler)
                                   eng
                                   bctx
                                   (n-layers : :fixnum)
                                   (cuts : :list)
                                   (priority : :fixnum := 0)
                                   (det-gemm : :fixnum := 1)
                                   (want-logits : :fixnum := 1)
                                   (pressure-probe-fn : :procedure := memory-governor-pressure-code)
                                   (keep-gpu-x? : :boolean := #f))
  => :procedure
  (let ((plan (compile-multi-layer-slice-plan n-layers cuts want-logits keep-gpu-x?)))
    (lambda ()
      ;; Strictly affine (`clone-fn = #f`) bracket owning `bctx` slice-plan reset and
      ;; in-flight Lane-B prefetch/evict completions (`#(completed? pf-comp ev-comps)`).
      ;; Guarantees deterministic reset & drain even if the fiber is ABORTED while parked!
      (let ((inflight (vector #f #f '())))
        (with-continuation-resource
          'layer-slice-bctx
          inflight
          #f
          (lambda (st-vec)
            (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
            (unless (vector-ref st-vec 0)
              (fx-counter-add! %slice-aborted-cleanups 1)
              (let ((pf (vector-ref st-vec 1))
                    (evs (:- (vector-ref st-vec 2) :list)))
                (vector-set! st-vec 1 #f)
                (vector-set! st-vec 2 '())
                (when (Completion? pf)
                  (%slice-abort-drain-step! (lambda () (completion-wait! pf))))
                (when (pair? evs)
                  (%slice-abort-drain-step! (lambda () (drain-cold-evict-completions! evs)))))))
          (lambda ()
            (let lp ((segs plan) (last-ran 0) (ev-comps '()))
              (if (null? segs)
                (begin
                  (vector-set! inflight 0 #t)
                  (vector-set! inflight 1 #f)
                  (vector-set! inflight 2 '())
                  (list last-ran (reverse ev-comps)))
                (let ((seg (car segs)))
                  (using (s seg :- layer-slice-segment)
                    ;; Fail closed at every segment boundary if ResidencyWaveGuard
                    ;; breaker tripped OPEN or MemoryGovernor denied GPU admission!
                    (let-values (((srg-adm? srg-lvl srg-madm?) (slice-residency-state)))
                      (unless (slice-residency-segment-admissible? srg-adm? srg-lvl srg-madm?)
                        (fx-counter-add! %slice-pressure-denials 1)
                        (.call (default-slice-residency-governor) record-slice-deny!)
                        (error "Layer-slice segment denied under residency pressure"
                               s.layer-start s.layer-end srg-lvl))
                      ;; 1. 92% hard-watermark cooperative preemption BEFORE touching GPU
                      (let ((gate (actor-exec-maybe-preempt-on-pressure!
                                    sched
                                    (fxmax srg-lvl (:- (pressure-probe-fn) :fixnum))
                                    priority)))
                        (when (eq? gate 'pressure-cleared)
                          (fx-counter-add! %slice-preempt-resumes 1)))
                      ;; 2. Disjoint lookahead prefetch & generation-fenced ping-pong admission:
                      (let* ((has-pf? (pair? s.prefetch-next))
                             (pf-res-ok? (slice-residency-lookahead-prefetch-admissible?
                                           srg-adm? srg-lvl srg-madm?))
                             (_skip-pf (when (and has-pf? (not pf-res-ok?))
                                         (.call (default-slice-residency-governor) record-lookahead-skip!)))
                             (pls     (if has-pf? (:- (car s.prefetch-next) :fixnum) 0))
                             (ple     (if has-pf? (:- (cadr s.prefetch-next) :fixnum) 0))
                             (ev-ls   (if (pair? s.evict-after) (:- (car s.evict-after) :fixnum) 0))
                             (ev-le   (if (pair? s.evict-after) (:- (cadr s.evict-after) :fixnum) 0))
                             (pf-ok?  (and has-pf? pf-res-ok?
                                           (let-values (((adm? _r _c)
                                                         (layer-stream-admit-slice-transition!
                                                           (layer-stream-default-coord)
                                                           s.layer-start s.layer-end
                                                           pls ple ev-ls ev-le 0 0)))
                                             adm?)))
                             (pf-comp (if pf-ok?
                                        (begin
                                          (fx-counter-add! %slice-lookahead-overlaps 1)
                                          (submit-cold-layer-prefetch! eng pls ple))
                                        #f)))
                        (vector-set! inflight 1 pf-comp)
                        ;; 3. Stateless declarative C11/Metal slice execution (overlapped with Lane B IO!)
                        (c-kont-batch-set-layer-slice-plan bctx s.layer-start s.layer-end s.flags)
                        (let ((ran (c-kont-engine-batch-exec eng bctx det-gemm s.compute-logits)))
                          (when (fx< ran 0)
                            (error "Sliced Metal/C11 batch execution failed" s.layer-start s.layer-end ran))
                          (fx-counter-add! %slice-segments-executed 1)
                          (when (and keep-gpu-x? (fx> (fxand s.flags +KONT-SLICE-KEEP-GPU-X+) 0))
                            (fx-counter-add! %slice-gpu-resident-skips 1))
                          ;; 4. Post-retirement cold-layer eviction strictly AFTER GPU ticket finishes
                          (let ((ev-comps2
                                 (if (pair? s.evict-after)
                                   (cons (submit-cold-layer-evict!
                                           eng
                                           (:- (car s.evict-after) :fixnum)
                                           (:- (cadr s.evict-after) :fixnum))
                                         ev-comps)
                                   ev-comps)))
                            (vector-set! inflight 2 ev-comps2)
                            ;; 5. SRFI-226 algebraic effect / cooperative one-shot yield
                            (when has-pf?
                              (let ((pay (vector pf-comp pls ple)))
                                (fx-counter-add! %slice-yields-total 1)
                                (if (effect-handler-installed? 'layer-slice)
                                  (actor-exec-perform-effect! 'layer-slice pay)
                                  (actor-exec-fiber-yield! sched 'layer-slice pay))))
                            (vector-set! inflight 1 #f)
                            (lp (cdr segs) ran ev-comps2)))))))))))))))

;;; Declarative O(1) wave-kind telemetry dispatch table (zero `cond eq? wave-kind`).
(def %wave-kind-counters
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'prefill     %slice-live-prefill-waves)
    (hash-put! ht 'decode      %slice-live-decode-waves)
    (hash-put! ht 'spec-verify %slice-live-spec-waves)
    ht))

;;; Drive a single sliced fiber to completion via composable SRFI-226 Algebraic
;;; Effect Handlers (`with-effect-handlers`, zero `cond eq? reason` trampoline loop).
(def (run-sliced-fiber-step! (sched : kont-fiber-scheduler)
                             eng
                             bctx
                             (n-layers : :fixnum)
                             (cuts : :list)
                             (priority : :fixnum := 0)
                             (det-gemm : :fixnum := 1)
                             (want-logits : :fixnum := 1)
                             (pressure-probe-fn : :procedure := memory-governor-pressure-code)
                             (on-yield-fn : :procedure := void)
                             (keep-gpu-x? : :boolean := #f))
  (let* ((thunk (make-sliced-step-fiber-thunk
                  sched eng bctx n-layers cuts priority det-gemm want-logits pressure-probe-fn keep-gpu-x?))
         (res (with-certified-effects
                ((layer-slice (payload k)
                   (on-yield-fn payload)
                   (let ((comp (vector-ref payload 0)))
                     (when (Completion? comp)
                       (completion-wait! comp)))
                   (actor-exec-record-lane-c-resume!)
                   (k 'cold-ready))
                 (mem-pressure (payload k)
                   (on-yield-fn payload)
                   (actor-exec-record-lane-c-resume!)
                   (k 'pressure-cleared)))
                (thunk))))
    (drain-cold-evict-completions! (cadr res))
    (car res)))

;;; Execute one live server wave via declarative SRFI-226 layer-slice algebraic
;;; effect handlers (`priority = 1`). Always resets `bctx` slice plan on exit.
(def (execute-sliced-wave! eng
                                bctx
                                (n-layers : :fixnum)
                                (cuts : :list)
                                (det-gemm : :fixnum)
                                (want-logits : :fixnum)
                                (wave-kind : :symbol := 'decode))
  => :fixnum
  (:- (let-values (((adm? plvl madm?) (slice-residency-state)))
        (if (not (slice-residency-segment-admissible? adm? plvl madm?))
          (begin
            (fx-counter-add! %slice-pressure-denials 1)
            (.call (default-slice-residency-governor) record-slice-deny!)
            (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
            -1)
          (begin
            (fx-counter-add! %slice-live-waves 1)
            (let ((ctr (or (hash-get %wave-kind-counters wave-kind) %slice-live-decode-waves)))
              (fx-counter-add! ctr 1))
            (let* ((err-tok (make-prompt-token 'kont-live-sliced-wave-err))
                   (live-probe
                    (lambda ()
                      (let-values (((a? l m?) (slice-residency-state)))
                        (if (or (not a?) (not m?))
                          3
                          (fxmax l (memory-governor-pressure-code))))))
                   (ran
                    (:- (call-with-control-prompt
                          err-tok
                          (lambda ()
                            (with-exception-handler
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! %slice-abort-drain-faults 1 (memory-order relaxed))
                                (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
                                (abort-to-control-prompt err-tok -1))
                              (lambda ()
                                (run-sliced-fiber-step!
                                  (layer-stream-active-scheduler) eng bctx n-layers cuts
                                  1 det-gemm want-logits live-probe void #t))))
                          (lambda (v) v))
                        :fixnum)))
              (c-kont-batch-set-layer-slice-plan bctx 0 0 0)
              (when (and (eq? wave-kind 'spec-verify) (fx> ran 0))
                (fx-counter-add! %slice-live-spec-rows ran))
              ran))))
      :fixnum))

;;; Declarative Wave-Execution Algebraic Effect Handler (`'exec-batch`).
;;; Selects the concrete execution handler ONCE at the prompt boundary so inner
;;; server modules (`fanout-spec-verify.ss`, `scheduler-core.ss`) perform `'exec-batch`
;;; uniformly with zero embedded `if sliced else if async else sync` branches.
(def (make-wave-exec-handler-table model eng await-fn)
  (let* ((cuts (active-layer-slice-cuts model eng))
         (exec-fn
          (cond
            ((and (list? cuts) (pair? cuts))
             (let ((nl (c-kont-model-n-layers model)))
               (actor-exec-tail-handler
                 (lambda (payload)
                   (execute-sliced-wave!
                     (vector-ref payload 0)
                     (vector-ref payload 1)
                     nl
                     cuts
                     (:- (vector-ref payload 2) :fixnum)
                     (:- (vector-ref payload 3) :fixnum)
                     (:- (vector-ref payload 4) :symbol))))))
            ((and await-fn (fx> (c-kont-engine-supports-async-pipeline eng) 0))
             (actor-exec-tail-handler
               (lambda (payload)
                 (let* ((e   (vector-ref payload 0))
                        (bc  (vector-ref payload 1))
                        (det (:- (vector-ref payload 2) :fixnum))
                        (lm  (:- (vector-ref payload 3) :fixnum))
                        (tkt (c-kont-engine-batch-submit-async e bc det lm)))
                   (if tkt (await-fn tkt bc) -1)))))
            (else
             (actor-exec-tail-handler
               (lambda (payload)
                 (c-kont-engine-batch-exec
                   (vector-ref payload 0)
                   (vector-ref payload 1)
                   (:- (vector-ref payload 2) :fixnum)
                   (:- (vector-ref payload 3) :fixnum))))))))
    (make-effect-handler-table (cons 'exec-batch exec-fn))))

;;; Perform a batch execution through the active `'exec-batch` algebraic effect
;;; handler (reusing any enclosing wave prompt, or installing the canonical
;;; handler table for `(model, eng, await-fn)`).
(def (perform-wave-exec! model eng bctx
                         (det-gemm : :fixnum)
                         (logits-mode : :fixnum)
                         (wave-kind : :symbol)
                         (await-fn :? :procedure := #f))
  => :fixnum
  (let ((pay (vector eng bctx det-gemm logits-mode wave-kind)))
    (:- (if (effect-handler-installed? 'exec-batch)
          (perform! 'exec-batch pay)
          (actor-exec-with-tail-effect-handlers
            (make-wave-exec-handler-table model eng await-fn)
            (lambda () (perform! 'exec-batch pay))
            'kont-wave-exec-effect))
        :fixnum)))

;;; Cooperative Hot+Cold multi-fiber wave driver powered purely by SRFI-226
;;; Algebraic Effect Handlers (`'layer-slice` interleaves one hot fiber while
;;; Lane B prefetches; `'mem-pressure` drains all hot fibers, clears pressure,
;;; and resumes the one-shot delimited continuation — zero `cond` trampoline!).
(def (run-cooperative-hot-cold-wave! (sched : kont-fiber-scheduler)
                                     eng
                                     cold-bctx
                                     (n-layers : :fixnum)
                                     (cuts : :list)
                                     (hot-thunks : :list)
                                     (pressure-box :~ atomic-box?)
                                     (det-gemm : :fixnum := 1))
  (let* ((cold-thunk (make-sliced-step-fiber-thunk
                       sched eng cold-bctx n-layers cuts 0 det-gemm 1
                       (lambda () (:- (atomic-box-ref pressure-box) :fixnum))))
         (pending-hot hot-thunks)
         (hot-results '())
         (interleaves 0)
         (preempts 0)
         (run-one-hot!
          (lambda ()
            (when (pair? pending-hot)
              (let ((ht (:- (car pending-hot) :procedure)))
                (set! pending-hot (cdr pending-hot))
                (let-values (((hst hval) (actor-exec-run-fiber! sched 1 ht)))
                  (unless (eq? hst 'done)
                    (error "Hot priority=1 fiber unexpectedly suspended" hst))
                  (set! hot-results (cons hval hot-results))
                  (set! interleaves (fx+ interleaves 1)))))))
         (drain-all-hot!
          (lambda ()
            (let hlp ()
              (when (pair? pending-hot)
                (run-one-hot!)
                (hlp)))))
         (res (with-certified-effects
                ((layer-slice (payload k)
                   ;; Interleave hot fiber directly on Metal GPU while Lane B prefetches!
                   (run-one-hot!)
                   (let ((comp (vector-ref payload 0)))
                     (when (Completion? comp)
                       (completion-wait! comp)))
                   (actor-exec-record-lane-c-resume!)
                   (k 'cold-ready))
                 (mem-pressure (_payload k)
                   (set! preempts (fx+ preempts 1))
                   ;; Drain high-priority hot fibers while low-priority cold continuation is parked
                   (drain-all-hot!)
                   ;; Drop pressure below hard 92% watermark and resume immediately
                   (atomic-box-set! pressure-box 0)
                   (actor-exec-record-lane-c-resume!)
                   (k 'pressure-cleared)))
                (cold-thunk))))
    (drain-all-hot!)
    (drain-cold-evict-completions! (cadr res))
    (values (:- (car res) :fixnum) (reverse hot-results) interleaves preempts)))
