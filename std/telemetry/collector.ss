;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Telemetry` Zero-Alloc 128B-Aligned `still` Metric
;;; Slab, CLOS-MOP Multi-Mixin Collectors & SRFI-226 Capability-Passing Effects
;;; (`std/telemetry/collector.ss`).
;;;
;;; Formal Feature Names:
;;;   - 'unified-still-slab-telemetry-domain
;;;   - 'capability-passing-telemetry-effect
;;; Formal Implementation Names:
;;;   - 'cacheline-isolated-still-metric-slab-and-clos-policy-append-collector
;;;   - 'srfi226-tail-capability-zero-capture-metric-emitter
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Backing storage compiled via `define-still-slab-schema` (`Std.Types`):
;;;     each metric slot occupies an isolated 128B cache line (`stride = 16`
;;;     words) inside a single immortal `##still-copy` `u64vector` (`0` GC
;;;     pointers, `0` false sharing across Actor-Fanout P-Cores, 60-bit unboxed
;;;     Gambit fixnums).
;;;   - Open CLOS-MOP `policy-append` generic `(telemetry-collect collector)`
;;;     accumulates structured metrics cleanly across arbitrary mixed-in
;;;     prototypes without hand-rolled `append` / `snapshot` glue.
;;;   - SRFI-226 `with-telemetry-sink` / `record-telemetry-metric!` emits
;;;     samples via `:std/control` tail capabilities with zero continuation
;;;     capture and O(1) direct dispatch.

(import :std/interface
        :std/iter
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/ops/fusion-syntax
        "types.ss")

(export
  ;; Compiled 128B-Aligned Immortal `still` Metric Slab
  (struct-out metric-slot-slab)
  make-metric-slot-slab
  metric-slot-slot-base
  metric-slot-count-ref     metric-slot-count-set!
  metric-slot-sum-val-ref   metric-slot-sum-val-set!
  metric-slot-max-val-ref   metric-slot-max-val-set!
  metric-slot-last-val-ref  metric-slot-last-val-set!
  MetricSlotSchema.

  ;; Native `:std/interface`-backed Zero-Alloc Telemetry Sink
  +metric-slot-u60-max+
  telemetry-u60-saturating-add
  telemetry-slot-index-valid?
  telemetry-sink-params-valid?
  (struct-out still-telemetry-sink)
  make-still-telemetry-sink
  telemetry-sink-register-slot!
  telemetry-sink-slot-index
  telemetry-sink-record-slot!
  telemetry-sink-record-sample!
  telemetry-sink-read-slot
  telemetry-sink-reset!
  telemetry-sink-snapshot
  telemetry-sink-snapshot->alist
  metric-entries->prometheus-lines
  telemetry-sink-prometheus-lines

  ;; Open CLOS-MOP Multi-Mixin Telemetry Generics (+ `$clos-generic`)
  telemetry-collect          telemetry-collect$clos-generic
  telemetry-prometheus-lines telemetry-prometheus-lines$clos-generic

  ;; Extensible POO Telemetry Prototype Mixins
  TelemetryCollectorBase.
  CounterTelemetryMixin.
  LatencyTelemetryMixin.
  ServingPlaneTelemetryMixin.

  ;; SRFI-226 Zero-Capture Capability-Passing Telemetry Macros
  with-telemetry-sink
  record-telemetry-metric!
  record-telemetry-slot!)

;; ============================================================================
;; 1. Compile-Time 128B-Isolated Immortal `still` Metric Slab Schema
;; ============================================================================

(define-still-slab-schema metric-slot
  (feature: 'still-metric-slot-slab)
  (implementation: 'cacheline-isolated-four-word-unboxed-metric-slab)
  (cacheline-bytes: 128)
  (fields:
    (count    60)
    (sum-val  60)
    (max-val  60)
    (last-val 60)))

;; ============================================================================
;; 2. Sealed `still-telemetry-sink` Implementing Both Native Vtable Interfaces
;; ============================================================================

(def +metric-slot-u60-max+ (fxior (fx- (fxarithmetic-shift-left 1 59) 1) (fxarithmetic-shift-left 1 59)))

;; Saturating 60-bit non-negative addition preventing fixnum overflow/wraparound.
(def (telemetry-u60-saturating-add (a : :fixnum) (b : :fixnum)) => :fixnum
  (let ((ca (if (fx< a 0) 0 a))
        (cb (if (fx< b 0) 0 b)))
    (if (fx> cb (fx- +metric-slot-u60-max+ ca))
      +metric-slot-u60-max+
      (fx+ ca cb))))

(def (telemetry-slot-index-valid? idx cap) => :boolean
  (and (fixnum? idx) (fixnum? cap) (fx>= idx 0) (fx< idx cap)))

(def (telemetry-sink-params-valid? max-metrics initial-tags) => :boolean
  (and (fixnum? max-metrics)
       (fx> max-metrics 0)
       (list? initial-tags)
       (andmap symbol? initial-tags)))

(defstruct still-telemetry-sink
  ((slab      :- metric-slot-slab)
   (tag->slot :- :t)
   (slot->tag :- :vector)
   (used      :- :fixnum)
   (reg-mu    :- :t))
  final: #t
  constructor: :init!)

(defmethod {:init! still-telemetry-sink}
  (lambda (self (max-metrics : :fixnum) (initial-tags : :list := '()))
    (unless (telemetry-sink-params-valid? max-metrics initial-tags)
      (error "make-still-telemetry-sink: invalid max-metrics or initial-tags"
             max-metrics initial-tags))
    (let* ((cap  (fxmax max-metrics (length initial-tags)))
           (slab (make-metric-slot-slab cap))
           (t2s  (make-hash-table-eq))
           (s2t  (make-vector cap #f)))
      (struct-instance-init! self slab t2s s2t 0 (make-completion-fifo-gate 'still-telemetry-reg))
      (for-each (lambda (tag) (telemetry-sink-register-slot! self tag)) initial-tags))))

(def (telemetry-sink-register-slot! (sink : still-telemetry-sink) (tag : :symbol)) => :fixnum
  (let ((existing (hash-get (still-telemetry-sink-tag->slot sink) tag)))
    (if existing
      existing
      (with-completion-fifo-gate (still-telemetry-sink-reg-mu sink)
        (let ((again (hash-get (still-telemetry-sink-tag->slot sink) tag)))
          (if again
            again
            (let* ((idx (still-telemetry-sink-used sink))
                   (cap (metric-slot-slab-capacity (still-telemetry-sink-slab sink))))
              (when (fx>= idx cap)
                (error "still-telemetry-sink capacity exhausted" tag cap))
              (hash-put! (still-telemetry-sink-tag->slot sink) tag idx)
              (vector-set! (still-telemetry-sink-slot->tag sink) idx tag)
              (set! (still-telemetry-sink-used sink) (fx+ idx 1))
              idx)))))))

(def (telemetry-sink-slot-index (sink : still-telemetry-sink) (tag : :symbol)) => :fixnum
  (or (hash-get (still-telemetry-sink-tag->slot sink) tag) -1))

;; Hot-path O(1) MWMR lock-free CAS zero-GC unboxed slot update (`0.00 B/op`, 60-bit saturating fixnums).
(def (telemetry-sink-record-slot! (sink : still-telemetry-sink)
                                  (slot-idx : :fixnum)
                                  (val : :fixnum)) => :void
  (let* ((slab (still-telemetry-sink-slab sink))
         (cap  (metric-slot-slab-capacity slab)))
    (when (telemetry-slot-index-valid? slot-idx cap)
      (let* ((vec  (metric-slot-slab-vec slab))
             (pad  (metric-slot-slab-pad slab))
             (base (metric-slot-slot-base pad slot-idx))
             (nv   (if (##fx< val 0) 0 val)))
        (with-seqlock-write-nothrow! ((metric-slot-slab-seqlock slab))
          (let ((c  (metric-slot-count-ref vec base))
                (s  (metric-slot-sum-val-ref vec base))
                (mx (metric-slot-max-val-ref vec base)))
            (metric-slot-count-set!    vec base (telemetry-u60-saturating-add c 1))
            (metric-slot-sum-val-set!  vec base (telemetry-u60-saturating-add s nv))
            (metric-slot-max-val-set!  vec base (if (##fx> nv mx) nv mx))
            (metric-slot-last-val-set! vec base nv))))))
  (void))

(def (telemetry-sink-record-sample! (sink : still-telemetry-sink)
                                    (tag : :symbol)
                                    (val : :fixnum)) => :void
  (let ((idx (or (hash-get (still-telemetry-sink-tag->slot sink) tag)
                 (telemetry-sink-register-slot! sink tag))))
    (telemetry-sink-record-slot! sink idx val)))

;; Zero-closure optimistic seqlock read returning `(values count sum max last)`
;; or `(values -1 0 0 0)` on retry exhaustion.
(def (telemetry-sink-read-slot (sink : still-telemetry-sink) (slot-idx : :fixnum))
  (let* ((slab (still-telemetry-sink-slab sink))
         (cap  (metric-slot-slab-capacity slab)))
    (if (or (##fx< slot-idx 0) (##fx>= slot-idx cap))
      (values -1 0 0 0)
      (let* ((vec  (metric-slot-slab-vec slab))
             (pad  (metric-slot-slab-pad slab))
             (base (metric-slot-slot-base pad slot-idx)))
        (with-seqlock-read ((metric-slot-slab-seqlock slab) +still-slab-default-retry-cap+
                            (values -1 0 0 0))
          (values (metric-slot-count-ref vec base)
                  (metric-slot-sum-val-ref vec base)
                  (metric-slot-max-val-ref vec base)
                  (metric-slot-last-val-ref vec base)))))))

;; Lock-free MWMR CAS zero-allocation in-place reset of all metric slots
;; (preserves registered slot tags and avoids allocating a fresh immortal slab).
(def (telemetry-sink-reset! (sink : still-telemetry-sink)) => :void
  (let* ((slab (still-telemetry-sink-slab sink))
         (cap  (metric-slot-slab-capacity slab))
         (vec  (metric-slot-slab-vec slab))
         (pad  (metric-slot-slab-pad slab)))
    (with-seqlock-write-nothrow! ((metric-slot-slab-seqlock slab))
      (let lp ((i 0))
        (when (##fx< i cap)
          (let ((base (metric-slot-slot-base pad i)))
            (metric-slot-count-set!    vec base 0)
            (metric-slot-sum-val-set!  vec base 0)
            (metric-slot-max-val-set!  vec base 0)
            (metric-slot-last-val-set! vec base 0))
          (lp (##fx+ i 1))))))
  (void))

(def (telemetry-sink-snapshot (sink : still-telemetry-sink)) => :list
  (let* ((used (still-telemetry-sink-used sink))
         (s2t  (still-telemetry-sink-slot->tag sink)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i used)
        (reverse acc)
        (let ((tag (vector-ref s2t i)))
          (if (not tag)
            (lp (fx+ i 1) acc)
            (let-values (((c s mx lv) (telemetry-sink-read-slot sink i)))
              (lp (fx+ i 1)
                  (cons (make-metric-entry tag (fxmax 0 c) s mx lv) acc)))))))))

(def (telemetry-sink-snapshot->alist (sink : still-telemetry-sink)) => :list
  (map (lambda (e)
         (using (m e :- metric-entry)
           (list m.name
                 (cons 'count m.count)
                 (cons 'sum m.sum-val)
                 (cons 'max m.max-val)
                 (cons 'last m.last-val))))
       (telemetry-sink-snapshot sink)))

;; Zero-allocation fast path when symbol name contains no `-`, `/`, or `.`.
(def (%sym->prom-name (sym : :symbol)) => :string
  (let* ((s (symbol->string sym))
         (n (string-length s)))
    (:- (let scan ((i 0))
          (if (fx>= i n)
            s
            (let ((ch (string-ref s i)))
              (if (or (char=? ch #\-) (char=? ch #\/) (char=? ch #\.))
                (let ((out (string-copy s)))
                  (string-set! out i #\_)
                  (let lp ((j (fx+ i 1)))
                    (if (fx>= j n)
                      out
                      (let ((c (string-ref out j)))
                        (when (or (char=? c #\-) (char=? c #\/) (char=? c #\.))
                          (string-set! out j #\_))
                        (lp (fx+ j 1))))))
                (scan (fx+ i 1))))))
        :string)))

;; Single-pass tail-recursive Prometheus formatter (eliminates intermediate map+apply append).
(def (metric-entries->prometheus-lines (entries : :list)) => :list
  (:- (let lp ((xs entries) (acc '()))
        (if (null? xs)
          (reverse acc)
          (using (m (car xs) :- metric-entry)
            (let* ((nm (%sym->prom-name m.name))
                   (l1 (string-append "kontinuum_" nm "_count " (number->string m.count)))
                   (l2 (string-append "kontinuum_" nm "_sum "   (number->string m.sum-val)))
                   (l3 (string-append "kontinuum_" nm "_max "   (number->string m.max-val))))
              (lp (cdr xs) (cons l3 (cons l2 (cons l1 acc))))))))
      :list))

(def (telemetry-sink-prometheus-lines (sink : still-telemetry-sink)) => :list
  (metric-entries->prometheus-lines (telemetry-sink-snapshot sink)))

(def (%sink-slot-count (sink : still-telemetry-sink)) => :fixnum
  (metric-slot-slab-capacity (still-telemetry-sink-slab sink)))

(implement TelemetrySinkIface still-telemetry-sink
  (record-sample! telemetry-sink-record-sample!)
  (record-slot!   telemetry-sink-record-slot!)
  (slot-count     %sink-slot-count)
  (snapshot       telemetry-sink-snapshot))

(implement MetricCollectorIface still-telemetry-sink
  (collect-entries  telemetry-sink-snapshot)
  (prometheus-lines telemetry-sink-prometheus-lines))

;; ============================================================================
;; 3. Open CLOS-MOP `policy-append` Multi-Mixin Telemetry Collectors
;; ============================================================================

(.defgeneric telemetry-collect (collector)
  (method-combination policy-append))

(.defgeneric telemetry-prometheus-lines (collector)
  (method-combination policy-append))

(define-poo-engine (TelemetryCollectorBase. self AlgorithmEngineBase.)
  (feature: 'unified-still-slab-telemetry-domain)
  (implementation: 'cacheline-isolated-still-metric-slab-and-clos-policy-append-collector)
  (capabilities: '(still-slab-metrics zero-false-sharing policy-append-aggregation))
  (slots:
    telemetry-sink: #f
    make-sink: (lambda (cap (tags '())) (make-still-telemetry-sink cap tags))
    collect: (lambda () (telemetry-collect self))
    export-prometheus: (lambda () (telemetry-prometheus-lines self))))

(.def (CounterTelemetryMixin. self [TelemetryCollectorBase.])
  counter-prefix: 'counter)

(.def (LatencyTelemetryMixin. self [TelemetryCollectorBase.])
  latency-unit: 'us)

(.def (ServingPlaneTelemetryMixin. self [CounterTelemetryMixin. LatencyTelemetryMixin.])
  plane-name: 'serving)

;; Eagerly materialize telemetry POO schemas & collector mixins for tear-free multicore reads.
(for-each force-object
          (list MetricSlotSchema.
                TelemetryCollectorBase.
                CounterTelemetryMixin.
                LatencyTelemetryMixin.
                ServingPlaneTelemetryMixin.))

(.defmethod (telemetry-collect (c (prototype TelemetryCollectorBase.)))
  (qualifier policy-append)
  (let ((sk (.@ c telemetry-sink)))
    (if (still-telemetry-sink? sk)
      (telemetry-sink-snapshot sk)
      '())))

(.defmethod (telemetry-prometheus-lines (c (prototype TelemetryCollectorBase.)))
  (qualifier policy-append)
  (metric-entries->prometheus-lines (telemetry-collect c)))

;; ============================================================================
;; 4. SRFI-226 Zero-Capture Capability-Passing Telemetry Macros
;; ============================================================================

;; Bind a tail-resumptive telemetry capability `cap-id` targeting `sink-expr`
;; (any `TelemetrySinkIface` implementation) with zero continuation capture.
(defsyntax (with-telemetry-sink stx)
  (syntax-case stx ()
    ((_ (cap-id sink-expr) body ...)
     (identifier? #'cap-id)
     #'(let ((%ts (cast TelemetrySinkIface sink-expr)))
         (with-control-capability
           (cap-id (lambda (tag-or-slot val)
                     (if (fixnum? tag-or-slot)
                       (TelemetrySinkIface-record-slot! %ts tag-or-slot val)
                       (TelemetrySinkIface-record-sample! %ts tag-or-slot val))))
           body ...)))))

(defrules record-telemetry-metric! ()
  ((_ cap tag-sym val)
   (emit-control-capability cap tag-sym val)))

(defrules record-telemetry-slot! ()
  ((_ cap slot-idx val)
   (emit-control-capability cap slot-idx val)))
