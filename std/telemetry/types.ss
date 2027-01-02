;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Telemetry` Domain Interfaces, Sealed `Record`
;;; Algebraic Contracts & Scope Types (`std/telemetry/types.ss`, ZERO `Any`).
;;;
;;; Formal Feature Name:        'unified-still-slab-telemetry-domain
;;; Formal Implementation Name: 'interface-vtable-and-cacheline-isolated-still-metric-slab

(import :std/interface
        (only-in :clan/poo/object .cc .mix force-object)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol String Unit List Pair OrFalse)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types)

(export
  (interface-out TelemetrySinkIface)
  (interface-out MetricCollectorIface)

  (struct-out metric-entry)
  +metric-alist-key-bit-table+
  metric-entry-coherent?
  make-checked-metric-entry
  metric-entry-mean-quotient
  metric-alist-entry-valid?
  MetricEntryType
  TelemetrySinkType
  MetricAlistEntryType
  TelemetryCollectorRecord
  StdTelemetryScopeType)

;; Native Gerbil `:std/interface` zero-overhead vtable for telemetry sinks.
(interface TelemetrySinkIface
  (record-sample! (tag : :symbol) (val : :fixnum)) => :void
  (record-slot! (slot-idx : :fixnum) (val : :fixnum)) => :void
  (slot-count) => :fixnum
  (snapshot) => :list)

;; Native Gerbil `:std/interface` for structured metric collectors & exporters.
(interface MetricCollectorIface
  (collect-entries) => :list
  (prometheus-lines) => :list)

;; Immutable metric snapshot entry for Prometheus / JSON / alist export.
(defstruct metric-entry
  ((name     :- :symbol)
   (count    :- :fixnum)
   (sum-val  :- :fixnum)
   (max-val  :- :fixnum)
   (last-val :- :fixnum))
  final: #t
  transparent: #t)

;; Load-time immutable O(1) eq? bitmask table for required metric alist keys.
;; Bits: 1=count, 2=sum, 4=max, 8=last. Zero runtime mutation.
(def +metric-alist-key-bit-table+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'count 1)
    (hash-put! ht 'sum 2)
    (hash-put! ht 'max 4)
    (hash-put! ht 'last 8)
    ht))

;; Pure-fixnum O(1) algebraic coherence predicate for `metric-entry`.
(def (%metric-values-coherent? c s mx lv) => :boolean
  (and (fixnum? c) (fixnum? s) (fixnum? mx) (fixnum? lv)
       (fx>= c 0)
       (if (fx= c 0)
         (and (fx= s 0) (fx= mx 0) (fx= lv 0))
         (fx>= mx lv))))

(def (metric-entry-coherent? x) => :boolean
  (and (metric-entry? x)
       (let ((nm (metric-entry-name x)))
         (and (symbol? nm) (fx> (string-length (symbol->string nm)) 0)))
       (%metric-values-coherent?
         (metric-entry-count x)
         (metric-entry-sum-val x)
         (metric-entry-max-val x)
         (metric-entry-last-val x))))

;; Fail-closed checked constructor rejecting incoherent or phantom telemetry entries.
(def (make-checked-metric-entry name count sum-val max-val last-val)
  (let ((e (make-metric-entry name count sum-val max-val last-val)))
    (unless (metric-entry-coherent? e)
      (error "make-checked-metric-entry: incoherent metric-entry values"
             name count sum-val max-val last-val))
    e))

;; Pure-fixnum div-by-zero-safe mean quotient (`0` when `count = 0`).
(def (metric-entry-mean-quotient (e : metric-entry)) => :fixnum
  (let ((c (metric-entry-count e)))
    (if (fx<= c 0) 0 (fxquotient (metric-entry-sum-val e) c))))

;; Single-pass zero-alloc O(1)-key-lookup bitmask validator for `MetricAlistEntryType`.
;; Accepts `(cons non-empty-sym ((count . c) (sum . s) (max . mx) (last . lv)))`
;; in any key order, rejecting missing/duplicate/unknown keys or incoherent stats.
(def (metric-alist-entry-valid? x) => :boolean
  (if (not (and (pair? x)
                (let ((nm (car x)))
                  (and (symbol? nm) (fx> (string-length (symbol->string nm)) 0)))))
    #f
    (if (let lp ((xs (cdr x)) (mask 0) (c 0) (s 0) (mx 0) (lv 0))
          (cond
           ((null? xs)
            (and (fx= mask #x0f) (%metric-values-coherent? c s mx lv)))
           ((pair? xs)
            (let ((p (car xs)))
              (if (not (and (pair? p) (symbol? (car p)) (fixnum? (cdr p))))
                #f
                (let ((bit (hash-get +metric-alist-key-bit-table+ (car p))))
                  (if (or (not bit) (not (fx= (fxand mask (:- bit :fixnum)) 0)))
                    #f
                    (let ((b (:- bit :fixnum))
                          (v (:- (cdr p) :fixnum)))
                      (lp (cdr xs)
                          (fxior mask b)
                          (if (fx= b 1) v c)
                          (if (fx= b 2) v s)
                          (if (fx= b 4) v mx)
                          (if (fx= b 8) v lv))))))))
           (else #f)))
      #t #f)))

(define-type (MetricEntryType @ Type.)
  identity: 'std/metric-entry
  .element?: metric-entry-coherent?)

(define-type (TelemetrySinkType @ Type.)
  identity: 'std/telemetry-sink
  .element?: (lambda (x) (or (TelemetrySinkIface? x) (is-TelemetrySinkIface? x))))

(define-type (MetricAlistEntryType @ Type.)
  identity: 'std/metric-alist-entry
  .element?: metric-alist-entry-valid?)

;; Composable `Record` contract satisfied by every POO telemetry collector prototype.
(define-type TelemetryCollectorRecord
  (.cc (.mix (Record telemetry-sink: [(OrFalse TelemetrySinkType)]
                     make-sink: [(.cc Function. inputs: [PositiveInt]
                                      optional: [(List Symbol)]
                                      outputs: [TelemetrySinkType])]
                     collect: [(.cc Function. inputs: [] outputs: [(List MetricEntryType)])]
                     export-prometheus: [(.cc Function. inputs: [] outputs: [(List String)])])
             EngineProtocolContract)
       identity: 'std/telemetry-collector-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Telemetry`.
(define-type StdTelemetryScopeType
  (.cc (Record prototypes:
               [(.cc (Record collector-base: [TelemetryCollectorRecord]
                             counter-mixin: [TelemetryCollectorRecord]
                             latency-mixin: [TelemetryCollectorRecord]
                             serving-plane-mixin: [TelemetryCollectorRecord]
                             metric-slot-schema: [StillSlabSchemaContract])
                     sealed: #t)]
               generics:
               [(.cc (Record telemetry-collect: [(.cc Function. inputs: [Object] outputs: [(List MetricEntryType)])]
                             telemetry-prometheus-lines: [(.cc Function. inputs: [Object] outputs: [(List String)])])
                     sealed: #t)]
               sink:
               [(.cc (Record make: [(.cc Function. inputs: [PositiveInt]
                                         optional: [(List Symbol)]
                                         outputs: [TelemetrySinkType])]
                             register-slot!: [(.cc Function. inputs: [TelemetrySinkType Symbol] outputs: [NonNegativeInt])]
                             slot-index: [(.cc Function. inputs: [TelemetrySinkType Symbol] outputs: [Integer])]
                             record-slot!: [(.cc Function. inputs: [TelemetrySinkType NonNegativeInt Integer] outputs: [Unit])]
                             record-sample!: [(.cc Function. inputs: [TelemetrySinkType Symbol Integer] outputs: [Unit])]
                             read-slot: [(.cc Function. inputs: [TelemetrySinkType NonNegativeInt]
                                               outputs: [Integer Integer Integer Integer])]
                             reset!: [(.cc Function. inputs: [TelemetrySinkType] outputs: [Unit])]
                             snapshot: [(.cc Function. inputs: [TelemetrySinkType] outputs: [(List MetricEntryType)])]
                             snapshot->alist: [(.cc Function. inputs: [TelemetrySinkType] outputs: [(List MetricAlistEntryType)])]
                             prometheus-lines: [(.cc Function. inputs: [TelemetrySinkType] outputs: [(List String)])])
                     sealed: #t)])
       identity: 'std/telemetry-scope
       sealed: #t))

(for-each force-object
  (list MetricEntryType
        TelemetrySinkType
        MetricAlistEntryType
        TelemetryCollectorRecord
        StdTelemetryScopeType))
