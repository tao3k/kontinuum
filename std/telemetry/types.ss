;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Telemetry` Domain Interfaces, Sealed `Record`
;;; Contracts & Scope Types (`std/telemetry/types.ss`).
;;;
;;; Formal Feature Name:        'unified-still-slab-telemetry-domain
;;; Formal Implementation Name: 'interface-vtable-and-cacheline-isolated-still-metric-slab

(import :std/interface
        (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol String Any List)
        (only-in :clan/poo/number Integer)
        "../contracts/types.ss")

(export
  TelemetrySinkIface
  TelemetrySinkIface?
  is-TelemetrySinkIface?
  TelemetrySinkIface-record-sample!
  TelemetrySinkIface-record-slot!
  TelemetrySinkIface-slot-count
  TelemetrySinkIface-snapshot

  MetricCollectorIface
  MetricCollectorIface?
  is-MetricCollectorIface?
  MetricCollectorIface-collect-entries
  MetricCollectorIface-prometheus-lines

  (struct-out metric-entry)
  MetricEntryType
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

(define-type (MetricEntryType @ Type.)
  identity: 'std/metric-entry
  .element?: metric-entry?)

;; Composable `Record` contract satisfied by every POO telemetry collector prototype.
(define-type TelemetryCollectorRecord
  (.cc (.mix (Record telemetry-sink: [Any]
                     make-sink: [AnyFunctionType]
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
               [(.cc (Record make: [AnyFunctionType]
                             register-slot!: [(.cc Function. inputs: [Any Symbol] outputs: [NonNegativeInt])]
                             slot-index: [(.cc Function. inputs: [Any Symbol] outputs: [Integer])]
                             record-slot!: [(.cc Function. inputs: [Any NonNegativeInt Integer] outputs: [Any])]
                             record-sample!: [(.cc Function. inputs: [Any Symbol Integer] outputs: [Any])]
                             read-slot: [AnyFunctionType]
                             snapshot: [(.cc Function. inputs: [Any] outputs: [(List MetricEntryType)])]
                             snapshot->alist: [(.cc Function. inputs: [Any] outputs: [(List Any)])]
                             prometheus-lines: [(.cc Function. inputs: [Any] outputs: [(List String)])])
                     sealed: #t)])
       identity: 'std/telemetry-scope
       sealed: #t))
