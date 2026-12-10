;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Dual-Layer Gerbil v0.19 Typed MOP + Sealed Gerbil-POO Contracts
;;; (ADR-0005 & ADR-0007) for Kontinuum's Agent-Core C4-Linearized Graph-Native
;;; KV Compiler. Strictly ZERO `Any` types — every slot, option, AST payload,
;;; and exported function signature carries an explicit verifiable contract.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol String List Object)
        (only-in :clan/poo/number Integer Real))
(export (struct-out c4-ctx-node)
        (struct-out c4-ctx-graph)
        (struct-out c4-rendered-segment)
        (struct-out c4-stratum-prefix)
        (struct-out c4-compiled-view)
        (struct-out c4-kv-diff-plan)
        (struct-out c4-relational-report)
        c4-node-id?
        c4-sexpr-value?
        c4-session-spine-entry?
        C4NodeIdType
        C4OptionalNodeIdType
        C4WireFormatSymbol
        C4TransitionActionSymbol
        C4SexprPayloadType
        C4GraphOptsAlist
        C4ViewStatsAlist
        C4ViewBindingPairType
        C4SessionSpinePairType
        C4CtxNodeType
        C4CtxGraphType
        C4RenderedSegmentType
        C4StratumPrefixType
        C4CompiledViewType
        C4OptionalCompiledViewType
        C4KvDiffPlanType
        C4RelationalReportType
        StratumGraphKvScopeType)

(def (c4-node-id? v)
  => :boolean
  (if (or (symbol? v) (string? v)) #t #f))

(def (c4-session-spine-entry? v)
  => :boolean
  (if (and (pair? v) (c4-node-id? (car v)) (integer? (cdr v))) #t #f))

(def (c4-view-binding-entry? v)
  => :boolean
  (if (and (pair? v) (c4-node-id? (car v)) (list? (cdr v))) #t #f))

(def (c4-sexpr-value? v)
  => :boolean
  (cond
   ((or (null? v) (boolean? v) (number? v) (symbol? v) (string? v)) #t)
   ((hash-table? v) #t)
   ((pair? v) (and (c4-sexpr-value? (car v)) (c4-sexpr-value? (cdr v))))
   (else #f)))

;; Single versioned node in an Agent-Core Property/Visual-Graph DAG.
;; `suffix? = #t` marks nodes on the single-inheritance C4 base spine
;; (Stratum 0 Sink Anchor -> Stratum 1 Policy Spine -> Stratum 2 Session Root),
;; mathematically guaranteed by `c4-linearize*` reversal to form an exact KV prefix.
(defstruct c4-ctx-node
  ((id           :~ c4-node-id?)
   (version      :  :fixnum)
   (stratum      :  :fixnum)
   (birth-epoch  :  :fixnum)
   (suffix?      :  :boolean)
   (parents      :~ (list-of? c4-node-id?) :- :list)
   (deps         :~ (list-of? c4-node-id?) :- :list)
   (sexpr-ast    :~ c4-sexpr-value?)
   (content-hash :  :integer)
   (supersedes   :~ (lambda (x) (or (not x) (c4-node-id? x)))))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-ctx-node)

;; Mutable versioned DAG registry with deterministic admission epoch counter.
(defstruct c4-ctx-graph
  ((nodes          :~ hash-table?)
   (next-epoch     :- :fixnum)
   (wire-format    :  :symbol)
   (max-dead-ratio :  :flonum)
   (rebase-count   :- :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-ctx-graph)

;; One deterministically rendered node segment in emission order (zero mid-sequence <pad>).
(defstruct c4-rendered-segment
  ((node-id      :~ c4-node-id?)
   (version      :  :fixnum)
   (stratum      :  :fixnum)
   (suffix?      :  :boolean)
   (content-hash :  :integer)
   (text         :  :string)
   (char-offset  :  :fixnum)
   (char-len     :  :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-rendered-segment)

;; Cumulative content-addressed prefix boundary at a monotone C4 stratum (ADR-0008 Model 1).
(defstruct c4-stratum-prefix
  ((stratum     : :fixnum)
   (node-count  : :fixnum)
   (char-len    : :fixnum)
   (prefix-hash : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-stratum-prefix)

;; Compiled C4 Graph Context View ready for physical COW KV cache memoization.
(defstruct c4-compiled-view
  ((root-id             :~ c4-node-id?)
   (wire-format         :  :symbol)
   (emission-order      :~ (list-of? c4-ctx-node?) :- :list)
   (spine-len           :  :fixnum)
   (segments            :~ (list-of? c4-rendered-segment?) :- :list)
   (full-text           :  :string)
   (dead-override-count :  :fixnum)
   (live-node-count     :  :fixnum)
   (needs-epoch-rebase? :  :boolean)
   (pic-eligible-ids    :~ (list-of? c4-node-id?) :- :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-compiled-view)

;; Physical KV transition plan computed between prior cached view and next compiled view.
(defstruct c4-kv-diff-plan
  ((action              :  :symbol)
   (reused-node-count   :  :fixnum)
   (reused-prefix-chars :  :fixnum)
   (dropped-node-ids    :~ (list-of? c4-node-id?) :- :list)
   (new-segments        :~ (list-of? c4-rendered-segment?) :- :list)
   (rollback-node-id    :~ (lambda (x) (or (not x) (c4-node-id? x))))
   (stale-poison-free?  :  :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-kv-diff-plan)

;; Declarative Gerbil-Ascent relational graph analysis report (ADR-0007 2.0).
(defstruct c4-relational-report
  ((cycle-nodes        :~ (list-of? c4-node-id?) :- :list)
   (invalidated-nodes  :~ (list-of? c4-node-id?) :- :list)
   (pic-eligible-nodes :~ (list-of? c4-node-id?) :- :list)
   (dead-overrides     :~ (list-of? c4-node-id?) :- :list)
   (affected-views     :~ (list-of? c4-node-id?) :- :list)
   (unaffected-views   :~ (list-of? c4-node-id?) :- :list)
   (shared-spine-pairs :~ (list-of? pair?)       :- :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c4-relational-report)

(define-type C4NodeIdType
  (Or Symbol String))

(define-type C4OptionalNodeIdType
  (Or (Exactly #f) Symbol String))

(define-type C4WireFormatSymbol
  (Or (Exactly 'compact-canonical)
      (Exactly 'sorted-json)
      (Exactly 'canonical-sexpr)))

(define-type C4TransitionActionSymbol
  (Or (Exactly 'prefix-append)
      (Exactly 'selective-rollback)
      (Exactly 'epoch-rebase)
      (Exactly 'cold-prefill)))

(define-type (C4SexprPayloadType @ Type.)
  .element?: c4-sexpr-value?)

(define-type (C4GraphOptsAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (andmap (lambda (kv)
                              (and (pair? kv)
                                   (symbol? (car kv))
                                   (cond
                                    ((eq? (car kv) 'wire-format)
                                     (and (memq (cdr kv) '(compact-canonical sorted-json canonical-sexpr)) #t))
                                    ((eq? (car kv) 'max-dead-ratio)
                                     (and (real? (cdr kv)) (> (cdr kv) 0.0) (<= (cdr kv) 1.0)))
                                    (else #f))))
                            v))))

(define-type (C4ViewStatsAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'root-id v)
                    (assq 'wire-format v)
                    (assq 'live-nodes v)
                    (assq 'spine-len v)
                    (assq 'dead-overrides v)
                    (assq 'needs-epoch-rebase v)
                    (assq 'pic-eligible-count v)
                    (assq 'total-chars v)
                    #t)))

(define-type (C4CtxNodeType @ Type.)
  .element?: c4-ctx-node?)

(define-type (C4CtxGraphType @ Type.)
  .element?: c4-ctx-graph?)

(define-type (C4RenderedSegmentType @ Type.)
  .element?: c4-rendered-segment?)

(define-type (C4StratumPrefixType @ Type.)
  .element?: c4-stratum-prefix?)

(define-type (C4CompiledViewType @ Type.)
  .element?: c4-compiled-view?)

(define-type C4OptionalCompiledViewType
  (Or (Exactly #f) C4CompiledViewType))

(define-type (C4KvDiffPlanType @ Type.)
  .element?: c4-kv-diff-plan?)

(define-type (C4RelationalReportType @ Type.)
  .element?: c4-relational-report?)

(define-type (C4ViewBindingPairType @ Type.)
  .element?: c4-view-binding-entry?)

(define-type (C4SessionSpinePairType @ Type.)
  .element?: c4-session-spine-entry?)

(define-type StratumGraphKvScopeType
  (.cc (Record create-c4-ctx-graph:
                 [(.cc Function. inputs: [C4GraphOptsAlist] outputs: [C4CtxGraphType])]
               c4-graph-add-node!:
                 [(.cc Function.
                       inputs: [C4CtxGraphType C4NodeIdType Integer Integer Bool
                                (List C4NodeIdType) (List C4NodeIdType)
                                C4SexprPayloadType C4OptionalNodeIdType]
                       outputs: [C4CtxNodeType])]
               c4-graph-override-node!:
                 [(.cc Function.
                       inputs: [C4CtxGraphType C4NodeIdType C4NodeIdType Integer
                                (List C4NodeIdType) C4SexprPayloadType]
                       outputs: [C4CtxNodeType])]
               c4-graph-compile-view:
                 [(.cc Function. inputs: [C4CtxGraphType C4NodeIdType] outputs: [C4CompiledViewType])]
               c4-graph-invalidated-nodes:
                 [(.cc Function. inputs: [C4CtxGraphType (List C4NodeIdType)] outputs: [(List C4NodeIdType)])]
               c4-graph-pic-eligible-nodes:
                 [(.cc Function. inputs: [C4CtxGraphType] outputs: [(List C4NodeIdType)])]
               c4-graph-analyze-relations:
                 [(.cc Function.
                       inputs: [C4CtxGraphType (List C4NodeIdType)
                                (List C4ViewBindingPairType) (List C4SessionSpinePairType)]
                       outputs: [C4RelationalReportType])]
               c4-graph-plan-transition:
                 [(.cc Function.
                       inputs: [C4CtxGraphType C4OptionalCompiledViewType C4CompiledViewType (List C4NodeIdType)]
                       outputs: [C4KvDiffPlanType])]
               c4-graph-epoch-rebase!:
                 [(.cc Function. inputs: [C4CtxGraphType C4NodeIdType] outputs: [C4CompiledViewType])]
               c4-sexpr->canonical-string:
                 [(.cc Function. inputs: [C4SexprPayloadType] outputs: [String])]
               c4-render-node-wire:
                 [(.cc Function. inputs: [C4CtxNodeType C4WireFormatSymbol] outputs: [String])]
               c4-view-stratum-prefixes:
                 [(.cc Function. inputs: [C4CompiledViewType] outputs: [(List C4StratumPrefixType)])]
               c4-optimal-rebase-threshold:
                 [(.cc Function. inputs: [Real Real Integer Integer] outputs: [Real])]
               c4-graph-view-stats:
                 [(.cc Function. inputs: [C4CompiledViewType] outputs: [C4ViewStatsAlist])]
               compiler-sync-governor: [Object optional: #t])
       identity: 'stratum-graph-kv/scope
       sealed: #t))
