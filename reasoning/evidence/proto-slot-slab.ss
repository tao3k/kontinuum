;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XL: 60-bit Interned Slot-Shape Slab, Split-Merkle 4-State Causal Footprint
;;; Engine & Dual-Decay `:clan/poo` + CLOS-MOP Prototype Bridge
;;; (`reasoning/evidence/proto-slot-slab.ss`):
;;;   - Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Formal anchors: `ProtoAscentTCDynamicPrototypeSafety.lean` (16/16 theorems),
;;;     `proto_ascent_tc_dynamic_prototype_spec.qnt` (12 invariants), `REQ-PATC-1..3, 7`.
;;;   - Architectural Two-Layer Bridge:
;;;       1. Surface semantic layer: `:clan/poo` open-row prototypes + CLOS-MOP generics
;;;          (`StateEvidenceProto.` vs `ProtocolPrototype.` vs `SensorWorkspaceFileProto.`).
;;;       2. Relational join layer: flat unboxed `u64vector` Interned Slot-Shape Slab with
;;;          16-bit interned slot-symbol IDs and a 60-bit Slot-Presence Bloom Mask for
;;;          1-cycle `fxand` pre-filtering (`0%` false negatives, row-polymorphic `...` joins).

(import :std/format
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        "confidence-gradient.ss")

(export
  ;; Split-Merkle 4-State Footprint Codes (`REQ-PATC-2`)
  +FP-SEALED-LIVE+
  +FP-SUSPECT-DRIFT+
  +FP-STALE-REPLAYABLE+
  +FP-DELTA-WITNESS+
  +SLAB-BLOOM-BITS+
  +SLAB-HDR-STRIDE+
  ;; Structs
  (struct-out footprint-entry)
  (struct-out workspace-file-sensor)
  (struct-out delta-witness-record)
  (struct-out reprobe-outcome)
  (struct-out proto-slot-slab)
  ;; Interned Slot-Shape Slab API (`REQ-PATC-1`)
  create-proto-slot-slab
  proto-slab-intern-symbol!
  proto-slab-symbol-name
  proto-slot-bloom-bit
  proto-slots->bloom-mask
  proto-bloom-subsumes?
  proto-slab-upsert-entity!
  proto-slab-set-slot!
  proto-slab-get-slot
  proto-slab-entity-bloom-mask
  proto-slab-entity-rank
  proto-slab-entity-credence-bp
  proto-slab-entity-epoch
  proto-slab-entity-footprint-state
  proto-slab-entity-active?
  proto-slab-entity-proto-tag
  proto-slab-entity-ext-id
  proto-slab-retire-entity!
  proto-slab-row-match-entities
  proto-slab-telemetry
  ;; Split-Merkle Footprint & Dual-Decay Operations (`REQ-PATC-2, 3, 7`)
  proto-footprint-state-symbol
  proto-evaluate-workspace-footprints!
  proto-reverify-with-protocol!
  proto-distill-terminal-command!
  ;; CLOS-MOP Dual-Decay Prototype Hierarchy (`REQ-PATC-3`)
  DynamicProtoBase.
  StateEvidenceProto.
  ProtocolPrototype.
  SensorWorkspaceFileProto.
  DeltaWitnessProto.
  proto-decay-on-workspace-diff
  proto-decay-on-workspace-diff$clos-generic
  proto-on-verified-replay
  proto-on-verified-replay$clos-generic
  proto-kind-prototype
  ;; Sealed Zero-`Any` `:clan/poo/type` Contract
  ProtoSlotSlabType
  ProtoSlotSlabContract
  ProtoSlotSlabEngine.
  derive-proto-slot-slab-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +FP-SEALED-LIVE+      0)
(def +FP-SUSPECT-DRIFT+    1)
(def +FP-STALE-REPLAYABLE+ 2)
(def +FP-DELTA-WITNESS+    3)

(def +SLAB-BLOOM-BITS+ 60)
(def +SLAB-HDR-STRIDE+ 8)
;; Header word offsets inside `hdr-slab`:
(def +HDR-OFF-EID+       0)
(def +HDR-OFF-PROTO-TAG+ 1)
(def +HDR-OFF-BLOOM+     2)
(def +HDR-OFF-RANK+      3)
(def +HDR-OFF-EPOCH+     4)
(def +HDR-OFF-CREDENCE+  5)
(def +HDR-OFF-FP-STATE+  6)
(def +HDR-OFF-FLAGS+     7)

;; Header flags:
(def +FLAG-ACTIVE+    1)
(def +FLAG-PROTOCOL+  2)
(def +FLAG-DEFEATED+  4)

(def +SLAB-DEFAULT-CAPACITY+ 512)
(def +SLAB-DRIFT-CLAMP-BP+   7499)

;; ============================================================================
;; Data Structures
;; ============================================================================

;; Lightweight dependency footprint entry attached to a `StateEvidenceProto.` entity.
(defstruct footprint-entry
  ((path        : :string)
   (h-spine     : :fixnum)
   (h-dirty     : :fixnum)
   (index-epoch : :fixnum))
  final: #t)

;; Host-supplied `rank-3` live workspace sensor reading for a path.
(defstruct workspace-file-sensor
  ((path        : :string)
   (h-spine     : :fixnum)
   (h-dirty     : :fixnum)
   (index-epoch : :fixnum)
   (cur-epoch   : :fixnum))
  final: #t)

;; `DELTA_WITNESS` causal diff anchor synthesized when CLI re-probe detects reversal.
(defstruct delta-witness-record
  ((witness-eid  : :fixnum)
   (stale-eid    : :fixnum)
   (culprit-path : :string)
   (from-epoch   : :fixnum)
   (to-epoch     : :fixnum)
   (metric-slot  : :symbol)
   (old-value    : :fixnum)
   (new-value    : :fixnum)
   (gradient-bp  : :fixnum)
   (reason       : :string))
  final: #t)

;; Outcome of zero-LLM CLI re-probe on `SUSPECT_DRIFT` / `STALE_REPLAYABLE`.
(defstruct reprobe-outcome
  ((status            : :symbol)  ;; `'re-sealed | 'delta-witness | 'skipped-ineligible`
   (entity-id         : :fixnum)
   (protocol-eid      : :fixnum)
   (new-fp-state      : :symbol)
   (new-credence-bp   : :fixnum)
   (proto-credence-bp : :fixnum)
   (delta-witness     : :t)       ;; `#f` or `delta-witness-record`
   (llm-tokens-used   : :fixnum)) ;; ALWAYS `0` for zero-LLM CLI re-probe!
  final: #t)

;; Flat 60-bit Interned Slot-Shape Slab (`REQ-PATC-1`).
(defstruct proto-slot-slab
  ((capacity       : :fixnum)
   (next-eid       : :fixnum)
   (hdr-slab       : :t)       ;; `u64vector` (`capacity * 8` unboxed u64 words)
   (sym->id        : :t)       ;; hash table: symbol -> 16-bit fixnum ID
   (id->sym        : :t)       ;; vector: fixnum ID -> symbol
   (next-sym-id    : :fixnum)
   (ext-id->eid    : :t)       ;; hash table: external string/symbol ID -> eid
   (eid->ext-id    : :t)       ;; vector: eid -> external ID
   (eid->slots     : :t)       ;; vector: eid -> hash table (slot-id -> value)
   (eid->footprint : :t)       ;; vector: eid -> list of `footprint-entry`
   (eid->kind      : :t)       ;; vector: eid -> `'state-evidence | 'protocol-prototype | 'sensor | 'delta-witness | 'derived`
   (bloom-scanned  : :fixnum)
   (bloom-rejected : :fixnum)
   (bloom-matched  : :fixnum)
   (delta-witnesses : :list))
  final: #t)

;; ============================================================================
;; CLOS-MOP Dual-Decay Epistemic Prototype Hierarchy (`REQ-PATC-3`)
;; ============================================================================

(.def DynamicProtoBase.
  proto-kind: 'dynamic-proto-base
  decays-on-code-edit?: #t)

(.def (StateEvidenceProto. self [DynamicProtoBase.])
  proto-kind: 'state-evidence
  decays-on-code-edit?: #t)

(.def (ProtocolPrototype. self [DynamicProtoBase.])
  proto-kind: 'protocol-prototype
  decays-on-code-edit?: #f
  replay-bonus-bp: 150)

(.def (SensorWorkspaceFileProto. self [DynamicProtoBase.])
  proto-kind: 'sensor
  decays-on-code-edit?: #f)

(.def (DeltaWitnessProto. self [DynamicProtoBase.])
  proto-kind: 'delta-witness
  decays-on-code-edit?: #f)

(def (proto-kind-prototype (kind : :symbol))
  (case kind
    ((state-evidence)     StateEvidenceProto.)
    ((protocol-prototype) ProtocolPrototype.)
    ((sensor)             SensorWorkspaceFileProto.)
    ((delta-witness)      DeltaWitnessProto.)
    (else                 DynamicProtoBase.)))

;; CLOS-MOP Generic 1: Compute `(values next-fp-state next-rank next-credence-bp culprit-path-or-#f)`
;; upon workspace Split-Merkle diff (`Lean 4 Thm 4, 5, 6, 8`).
(.defgeneric proto-decay-on-workspace-diff (proto ev-epoch cur-rank cur-cred footprints sensor-ht))

;; Default / `StateEvidenceProto.`: Split-Merkle 4-state footprint collision physics.
(.defmethod (proto-decay-on-workspace-diff (proto (prototype StateEvidenceProto.))
                                           ev-epoch cur-rank cur-cred footprints sensor-ht)
  (let lp ((fps footprints)
           (worst-state +FP-SEALED-LIVE+)
           (culprit #f))
    (if (null? fps)
      (cond
        ((fx= worst-state +FP-STALE-REPLAYABLE+)
         (values +FP-STALE-REPLAYABLE+ 0 0 culprit))
        ((fx= worst-state +FP-SUSPECT-DRIFT+)
         (values +FP-SUSPECT-DRIFT+ 0 (fxmin cur-cred +SLAB-DRIFT-CLAMP-BP+) culprit))
        (else
         (values +FP-SEALED-LIVE+ cur-rank cur-cred #f)))
      (let* ((fp (car fps))
             (path (footprint-entry-path fp))
             (sensor (hash-get sensor-ht path)))
        (if (not sensor)
          ;; Orthogonal edit: path untouched -> remains SEALED_LIVE (`Lean 4 Thm 4`)
          (lp (cdr fps) worst-state culprit)
          (let* ((s-spine (workspace-file-sensor-h-spine sensor))
                 (s-dirty (workspace-file-sensor-h-dirty sensor))
                 (s-idx   (workspace-file-sensor-index-epoch sensor))
                 (s-ep    (workspace-file-sensor-cur-epoch sensor))
                 (spine-ok? (fx= s-spine (footprint-entry-h-spine fp)))
                 (idx-ok?   (fx= s-idx   (footprint-entry-index-epoch fp)))
                 (dirty-ok? (fx= s-dirty (footprint-entry-h-dirty fp))))
            (cond
              ((or (not spine-ok?) (not idx-ok?))
               (lp (cdr fps) +FP-STALE-REPLAYABLE+ path))
              ((and (fx> s-ep ev-epoch) (not dirty-ok?))
               (lp (cdr fps)
                   (if (fx> +FP-SUSPECT-DRIFT+ worst-state) +FP-SUSPECT-DRIFT+ worst-state)
                   (or culprit path)))
              (else
               (lp (cdr fps) worst-state culprit)))))))))

;; `ProtocolPrototype.`: Immune to source-code dirty/spine edits (`Lean 4 Thm 8`)!
(.defmethod (proto-decay-on-workspace-diff (proto (prototype ProtocolPrototype.))
                                           ev-epoch cur-rank cur-cred footprints sensor-ht)
  (values +FP-SEALED-LIVE+ cur-rank cur-cred #f))

;; `SensorWorkspaceFileProto.` & `DeltaWitnessProto.`: Durable ground anchors.
(.defmethod (proto-decay-on-workspace-diff (proto (prototype SensorWorkspaceFileProto.))
                                           ev-epoch cur-rank cur-cred footprints sensor-ht)
  (values +FP-SEALED-LIVE+ cur-rank cur-cred #f))

(.defmethod (proto-decay-on-workspace-diff (proto (prototype DeltaWitnessProto.))
                                           ev-epoch cur-rank cur-cred footprints sensor-ht)
  (values +FP-DELTA-WITNESS+ cur-rank cur-cred #f))

;; CLOS-MOP Generic 2: Monotonic credence accrual on verified replay (`Lean 4 Thm 9`).
(.defgeneric proto-on-verified-replay (proto cur-cred bonus-bp))

(.defmethod (proto-on-verified-replay (proto (prototype ProtocolPrototype.)) cur-cred bonus-bp)
  (fxmin 10000 (fx+ cur-cred (fxmax 0 bonus-bp))))

(.defmethod (proto-on-verified-replay (proto (prototype StateEvidenceProto.)) cur-cred bonus-bp)
  (fxmin 10000 (fxmax cur-cred (fx+ 9000 (fxmin 1000 (fxmax 0 bonus-bp))))))

(.defmethod (proto-on-verified-replay (proto (prototype DynamicProtoBase.)) cur-cred bonus-bp)
  (fxmin 10000 (fx+ cur-cred (fxmax 0 bonus-bp))))

;; ============================================================================
;; 60-bit Interned Slot-Shape Slab Core (`REQ-PATC-1`, `Lean 4 Thm 1..3`)
;; ============================================================================

(def (create-proto-slot-slab (capacity : :fixnum := +SLAB-DEFAULT-CAPACITY+))
  (let ((cap (fxmax 16 capacity)))
    (proto-slot-slab
      cap
      0
      (make-u64vector (fx* cap +SLAB-HDR-STRIDE+) 0)
      (make-hash-table-eq)
      (make-vector 256 #f)
      0
      (make-hash-table)
      (make-vector cap #f)
      (make-vector cap #f)
      (make-vector cap '())
      (make-vector cap 'state-evidence)
      0 0 0 '())))

(def (proto-footprint-state-symbol (code : :fixnum))
  (cond
    ((fx= code +FP-SEALED-LIVE+)      'SEALED_LIVE)
    ((fx= code +FP-SUSPECT-DRIFT+)    'SUSPECT_DRIFT)
    ((fx= code +FP-STALE-REPLAYABLE+) 'STALE_REPLAYABLE)
    ((fx= code +FP-DELTA-WITNESS+)    'DELTA_WITNESS)
    (else                             'UNKNOWN)))

(def (proto-slab-intern-symbol! (slab : proto-slot-slab) (sym : :symbol))
  (using (s slab :- proto-slot-slab)
    (let ((existing (hash-get s.sym->id sym)))
      (or existing
          (let ((id s.next-sym-id))
            (when (fx>= id 65535)
              (error "proto-slab-intern-symbol!: 16-bit symbol table exhausted" id))
            (when (fx>= id (vector-length s.id->sym))
              (let* ((old s.id->sym)
                     (new (make-vector (fx* (vector-length old) 2) #f)))
                (let lp ((i 0))
                  (when (fx< i (vector-length old))
                    (vector-set! new i (vector-ref old i))
                    (lp (fx+ i 1))))
                (set! s.id->sym new)))
            (hash-put! s.sym->id sym id)
            (vector-set! s.id->sym id sym)
            (set! s.next-sym-id (fx+ id 1))
            id)))))

(def (proto-slab-symbol-name (slab : proto-slot-slab) (sym-id : :fixnum))
  (using (s slab :- proto-slot-slab)
    (if (and (fx>= sym-id 0) (fx< sym-id s.next-sym-id))
      (vector-ref s.id->sym sym-id)
      #f)))

;; 60-bit unboxed fixnum bit for `slot-id` (`Lean 4` `slotBit`).
(def (proto-slot-bloom-bit (slot-id : :fixnum))
  (fxarithmetic-shift-left 1 (fxmodulo slot-id +SLAB-BLOOM-BITS+)))

(def (proto-slots->bloom-mask (slab : proto-slot-slab) (slot-syms : :list))
  (let lp ((rest slot-syms) (acc 0))
    (if (null? rest)
      acc
      (let ((sid (proto-slab-intern-symbol! slab (car rest))))
        (lp (cdr rest) (fxior acc (proto-slot-bloom-bit sid)))))))

;; 1-cycle `fxand` Bloom pre-filter (`Lean 4 Thm 1 & Thm 3`: 0% false negatives).
(def (proto-bloom-subsumes? (entity-mask : :fixnum) (query-mask : :fixnum))
  (fx= (fxand entity-mask query-mask) query-mask))

(def (%slab-grow-entities! (slab : proto-slot-slab))
  (using (s slab :- proto-slot-slab)
    (let* ((old-cap s.capacity)
           (new-cap (fx* old-cap 2))
           (new-hdr (make-u64vector (fx* new-cap +SLAB-HDR-STRIDE+) 0))
           (old-hdr s.hdr-slab)
           (old-words (fx* old-cap +SLAB-HDR-STRIDE+)))
      (let lp ((i 0))
        (when (fx< i old-words)
          (u64vector-set! new-hdr i (u64vector-ref old-hdr i))
          (lp (fx+ i 1))))
      (def (grow-vec old fill)
        (let ((nv (make-vector new-cap fill)))
          (let lp ((i 0))
            (when (fx< i old-cap)
              (vector-set! nv i (vector-ref old i))
              (lp (fx+ i 1))))
          nv))
      (set! s.hdr-slab new-hdr)
      (set! s.eid->ext-id (grow-vec s.eid->ext-id #f))
      (set! s.eid->slots (grow-vec s.eid->slots #f))
      (set! s.eid->footprint (grow-vec s.eid->footprint '()))
      (set! s.eid->kind (grow-vec s.eid->kind 'state-evidence))
      (set! s.capacity new-cap))))

(def (%hdr-off (eid : :fixnum) (field-off : :fixnum))
  (fx+ (fx* eid +SLAB-HDR-STRIDE+) field-off))

(def (proto-slab-entity-bloom-mask (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-BLOOM+))))

(def (proto-slab-entity-rank (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-RANK+))))

(def (proto-slab-entity-credence-bp (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-CREDENCE+))))

(def (proto-slab-entity-epoch (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-EPOCH+))))

(def (proto-slab-entity-footprint-state (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-FP-STATE+))))

(def (proto-slab-entity-active? (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (not (fx= 0 (fxand (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+)) +FLAG-ACTIVE+)))))

(def (proto-slab-entity-proto-tag (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (proto-slab-symbol-name slab (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-PROTO-TAG+)))))

(def (proto-slab-entity-ext-id (slab : proto-slot-slab) (eid : :fixnum))
  (using (s slab :- proto-slot-slab)
    (vector-ref s.eid->ext-id eid)))

;; Dynamically append/update a single slot on an existing entity (`Lean 4 Thm 2` row polymorphism!).
(def (proto-slab-set-slot! (slab : proto-slot-slab)
                           (eid : :fixnum)
                           (slot-sym : :symbol)
                           val)
  (using (s slab :- proto-slot-slab)
    (let* ((sid (proto-slab-intern-symbol! slab slot-sym))
           (bit (proto-slot-bloom-bit sid))
           (off (%hdr-off eid +HDR-OFF-BLOOM+))
           (cur-mask (u64vector-ref s.hdr-slab off))
           (slot-ht (vector-ref s.eid->slots eid)))
      (u64vector-set! s.hdr-slab off (fxior cur-mask bit))
      (hash-put! slot-ht sid val)
      sid)))

(def (proto-slab-get-slot (slab : proto-slot-slab)
                          (eid : :fixnum)
                          (slot-sym : :symbol)
                          (default #f))
  (using (s slab :- proto-slot-slab)
    (let ((sid (hash-get s.sym->id slot-sym)))
      (if (not sid)
        default
        (let ((slot-ht (vector-ref s.eid->slots eid)))
          (if slot-ht (hash-ref slot-ht sid default) default))))))

;; Materialize a dynamic prototype (JSON/S-expr alist of `(slot-sym . val)`) into the flat slab.
(def (proto-slab-upsert-entity! (slab : proto-slot-slab)
                                ext-id
                                (proto-tag : :symbol)
                                (kind : :symbol)
                                (rank : :fixnum)
                                (epoch : :fixnum)
                                (credence-bp : :fixnum)
                                (slots-alist : :list)
                                (footprints : :list := '()))
  (using (s slab :- proto-slot-slab)
    (let* ((existing (hash-get s.ext-id->eid ext-id))
           (eid (or existing
                    (begin
                      (when (fx>= s.next-eid s.capacity)
                        (%slab-grow-entities! slab))
                      (let ((id s.next-eid))
                        (set! s.next-eid (fx+ id 1))
                        (hash-put! s.ext-id->eid ext-id id)
                        (vector-set! s.eid->ext-id id ext-id)
                        (vector-set! s.eid->slots id (make-hash-table-eq))
                        id))))
           (tag-id (proto-slab-intern-symbol! slab proto-tag))
           (flags (fxior +FLAG-ACTIVE+
                         (if (eq? kind 'protocol-prototype) +FLAG-PROTOCOL+ 0))))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-EID+) eid)
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-PROTO-TAG+) tag-id)
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-RANK+) (fxmax 0 (fxmin 3 rank)))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-EPOCH+) (fxmax 0 epoch))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-CREDENCE+) (fxmax 0 (fxmin 10000 credence-bp)))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FP-STATE+)
                      (if (eq? kind 'delta-witness) +FP-DELTA-WITNESS+ +FP-SEALED-LIVE+))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+) flags)
      (vector-set! s.eid->kind eid kind)
      (vector-set! s.eid->footprint eid footprints)
      (for-each (lambda (kv)
                  (proto-slab-set-slot! slab eid (car kv) (cdr kv)))
                slots-alist)
      eid)))

;; Retire entity (`active=0`, `rank=0`, `credence=0` -> 0-byte active influence).
(def (proto-slab-retire-entity! (slab : proto-slot-slab) (eid : :fixnum) (fp-state : :fixnum := +FP-DELTA-WITNESS+))
  (using (s slab :- proto-slot-slab)
    (let ((fl (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+))))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+) (fxand fl (fxnot +FLAG-ACTIVE+)))
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-RANK+) 0)
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-CREDENCE+) 0)
      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FP-STATE+) fp-state))))

;; Row-polymorphic `proto-match` scan with 1-cycle 60-bit `fxand` Bloom pre-filter (`REQ-PATC-1`).
;; `proto-tag-filter`: `#f` (match any proto) or exact symbol.
(def (proto-slab-row-match-entities (slab : proto-slot-slab)
                                    proto-tag-filter
                                    (required-slots : :list)
                                    (min-rank : :fixnum := 0))
  (using (s slab :- proto-slot-slab)
    (let* ((want-tag-id (and proto-tag-filter (hash-get s.sym->id proto-tag-filter)))
           (q-mask (let lp ((rs required-slots) (acc 0))
                     (if (null? rs)
                       acc
                       (let ((sid (hash-get s.sym->id (car rs))))
                         (if (not sid)
                           -1 ;; requested slot was never interned -> instant empty match!
                           (lp (cdr rs) (fxior acc (proto-slot-bloom-bit sid)))))))))
      (if (or (fx< q-mask 0)
              (and proto-tag-filter (not want-tag-id)))
        '()
        (let ((hdr s.hdr-slab)
              (n s.next-eid))
          (let lp ((eid 0) (acc '()) (scanned 0) (rejected 0) (matched 0))
            (if (fx>= eid n)
              (begin
                (set! s.bloom-scanned (fx+ s.bloom-scanned scanned))
                (set! s.bloom-rejected (fx+ s.bloom-rejected rejected))
                (set! s.bloom-matched (fx+ s.bloom-matched matched))
                (reverse acc))
              (let* ((base (fx* eid +SLAB-HDR-STRIDE+))
                     (flags (u64vector-ref hdr (fx+ base +HDR-OFF-FLAGS+))))
                (if (fx= 0 (fxand flags +FLAG-ACTIVE+))
                  (lp (fx+ eid 1) acc scanned rejected matched)
                  (let ((tag-id (u64vector-ref hdr (fx+ base +HDR-OFF-PROTO-TAG+)))
                        (rank   (u64vector-ref hdr (fx+ base +HDR-OFF-RANK+)))
                        (emask  (u64vector-ref hdr (fx+ base +HDR-OFF-BLOOM+))))
                    (cond
                      ((and want-tag-id (not (fx= tag-id want-tag-id)))
                       (lp (fx+ eid 1) acc (fx+ scanned 1) (fx+ rejected 1) matched))
                      ((fx< rank min-rank)
                       (lp (fx+ eid 1) acc (fx+ scanned 1) (fx+ rejected 1) matched))
                      ;; 1-cycle 60-bit `fxand` Bloom pre-filter (`Lean 4 Thm 1 & Thm 3`)!
                      ((not (proto-bloom-subsumes? emask q-mask))
                       (lp (fx+ eid 1) acc (fx+ scanned 1) (fx+ rejected 1) matched))
                      (else
                       ;; Exact slot verification (eliminates rare Bloom hash collisions)
                       (let* ((slot-ht (vector-ref s.eid->slots eid))
                              (all-present?
                               (let chk ((rs required-slots))
                                 (or (null? rs)
                                     (and (hash-key? slot-ht (hash-get s.sym->id (car rs)))
                                          (chk (cdr rs)))))))
                         (if all-present?
                           (lp (fx+ eid 1) (cons eid acc) (fx+ scanned 1) rejected (fx+ matched 1))
                           (lp (fx+ eid 1) acc (fx+ scanned 1) (fx+ rejected 1) matched)))))))))))))))

;; ============================================================================
;; Split-Merkle 4-State Footprint Evaluator (`REQ-PATC-2 & 3`)
;; ============================================================================

;; Evaluate all active entities against live `rank-3` workspace sensors.
;; Returns summary hash with counts per state and emits `derived/open-defeater` entities.
(def (proto-evaluate-workspace-footprints! (slab : proto-slot-slab)
                                           (sensors : :list))
  (using (s slab :- proto-slot-slab)
    (let ((sensor-ht (make-hash-table))
          (max-ep 0))
      (for-each
        (lambda (ws)
          (let ((p (workspace-file-sensor-path ws))
                (ep (workspace-file-sensor-cur-epoch ws)))
            (hash-put! sensor-ht p ws)
            (when (fx> ep max-ep) (set! max-ep ep))
            ;; Also mirror sensor as a `rank-3` `sensor/workspace-file` entity in the slab!
            (proto-slab-upsert-entity!
              slab (string-append "sensor:" p) 'sensor/workspace-file 'sensor 3 ep 10000
              (list (cons 'path p)
                    (cons 'h_spine (workspace-file-sensor-h-spine ws))
                    (cons 'h_dirty (workspace-file-sensor-h-dirty ws))
                    (cons 'index_epoch (workspace-file-sensor-index-epoch ws))
                    (cons 'epoch ep)))))
        sensors)
      (let ((n s.next-eid)
            (live-c 0) (drift-c 0) (stale-c 0) (delta-c 0) (new-defeaters '()))
        (let lp ((eid 0))
          (when (fx< eid n)
            (when (proto-slab-entity-active? slab eid)
              (let* ((kind (vector-ref s.eid->kind eid))
                     (fps  (vector-ref s.eid->footprint eid)))
                (when (eq? kind 'state-evidence)
                  (let* ((proto (proto-kind-prototype kind))
                         (ev-ep (proto-slab-entity-epoch slab eid))
                         (cur-rank (proto-slab-entity-rank slab eid))
                         (cur-cred (proto-slab-entity-credence-bp slab eid)))
                    (let-values (((next-st next-rank next-cred culprit)
                                  (proto-decay-on-workspace-diff
                                    proto ev-ep cur-rank cur-cred fps sensor-ht)))
                      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FP-STATE+) next-st)
                      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-RANK+) next-rank)
                      (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-CREDENCE+) next-cred)
                      (cond
                        ((fx= next-st +FP-SEALED-LIVE+)
                         (set! live-c (fx+ live-c 1)))
                        ((fx= next-st +FP-SUSPECT-DRIFT+)
                         (set! drift-c (fx+ drift-c 1))
                         (let ((fl (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+))))
                           (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+) (fxior fl +FLAG-DEFEATED+)))
                         (set! new-defeaters
                               (cons (list eid 'soft-body-drift (or culprit "unknown") max-ep)
                                     new-defeaters)))
                        ((fx= next-st +FP-STALE-REPLAYABLE+)
                         (set! stale-c (fx+ stale-c 1))
                         (let ((fl (u64vector-ref s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+))))
                           (u64vector-set! s.hdr-slab (%hdr-off eid +HDR-OFF-FLAGS+) (fxior fl +FLAG-DEFEATED+)))
                         (set! new-defeaters
                               (cons (list eid 'hard-contract-break (or culprit "unknown") max-ep)
                                     new-defeaters)))
                        (else
                         (set! delta-c (fx+ delta-c 1)))))))))
            (lp (fx+ eid 1))))
        ;; Emit `derived/open-defeater` prototypes into the slab for DSL joins
        (for-each
          (lambda (d)
            (let ((target-eid (car d))
                  (sev (cadr d))
                  (cpath (caddr d))
                  (ep (cadddr d)))
              (proto-slab-upsert-entity!
                slab
                (format "defeater:%a:%a" (proto-slab-entity-ext-id slab target-eid) ep)
                'derived/open-defeater 'derived 3 ep 10000
                (list (cons 'target_ev (proto-slab-entity-ext-id slab target-eid))
                      (cons 'target_eid target-eid)
                      (cons 'severity sev)
                      (cons 'culprit_path cpath)
                      (cons 'at_epoch ep)))))
          new-defeaters)
        (hash ("sealed_live" live-c)
              ("suspect_drift" drift-c)
              ("stale_replayable" stale-c)
              ("delta_witness" delta-c)
              ("defeaters_emitted" (length new-defeaters)))))))

;; ============================================================================
;; Zero-LLM CLI Re-Probe & `DELTA_WITNESS` Regression Pinning (`REQ-PATC-2 & 7`)
;; ============================================================================

;; `probe-fn` is a deterministic zero-LLM CLI execution thunk returning
;; `(values exit-code new-metric-val new-footprints)`.
;; `polarity` is `'lower-is-better` (e.g. latency_ns) or `'higher-is-better`.
(def (proto-reverify-with-protocol! (slab : proto-slot-slab)
                                    (ev-eid : :fixnum)
                                    (protocol-eid : :fixnum)
                                    (metric-slot : :symbol)
                                    (polarity : :symbol)
                                    (cur-epoch : :fixnum)
                                    (culprit-path : :string)
                                    probe-fn)
  (using (s slab :- proto-slot-slab)
    (let* ((fp-st (proto-slab-entity-footprint-state slab ev-eid))
           (timeout-ms (or (proto-slab-get-slot slab protocol-eid 'timeout_ms 500) 500))
           (proto-cred (proto-slab-entity-credence-bp slab protocol-eid)))
      (if (not (and (or (fx= fp-st +FP-SUSPECT-DRIFT+) (fx= fp-st +FP-STALE-REPLAYABLE+))
                    (fx<= timeout-ms 1000)
                    (eq? (vector-ref s.eid->kind protocol-eid) 'protocol-prototype)))
        (reprobe-outcome 'skipped-ineligible ev-eid protocol-eid
                         (proto-footprint-state-symbol fp-st)
                         (proto-slab-entity-credence-bp slab ev-eid)
                         proto-cred #f 0)
        (let-values (((exit-code new-val new-fps) (probe-fn)))
          (let* ((old-val (proto-slab-get-slot slab ev-eid metric-slot 0))
                 (old-ep  (proto-slab-entity-epoch slab ev-eid))
                 (regressed?
                  (or (not (fx= exit-code 0))
                      (and (fixnum? old-val) (fixnum? new-val)
                           (if (eq? polarity 'lower-is-better)
                             (fx> new-val old-val)
                             (fx< new-val old-val)))))
                 ;; Protocol Prototype credence rises monotonically on successful probe run (`Lean 4 Thm 9`)!
                 (next-proto-cred
                  (proto-on-verified-replay ProtocolPrototype. proto-cred
                                            (if regressed? 100 150))))
            (u64vector-set! s.hdr-slab (%hdr-off protocol-eid +HDR-OFF-CREDENCE+) next-proto-cred)
            (if (not regressed?)
              ;; Re-Seal in place: ZERO LLM tokens!
              (let ((next-ev-cred (proto-on-verified-replay StateEvidenceProto. 9000 800))
                    (fl (u64vector-ref s.hdr-slab (%hdr-off ev-eid +HDR-OFF-FLAGS+))))
                (u64vector-set! s.hdr-slab (%hdr-off ev-eid +HDR-OFF-FP-STATE+) +FP-SEALED-LIVE+)
                (u64vector-set! s.hdr-slab (%hdr-off ev-eid +HDR-OFF-RANK+) 3)
                (u64vector-set! s.hdr-slab (%hdr-off ev-eid +HDR-OFF-EPOCH+) cur-epoch)
                (u64vector-set! s.hdr-slab (%hdr-off ev-eid +HDR-OFF-CREDENCE+) next-ev-cred)
                (u64vector-set! s.hdr-slab (%hdr-off ev-eid +HDR-OFF-FLAGS+) (fxand fl (fxnot +FLAG-DEFEATED+)))
                (vector-set! s.eid->footprint ev-eid new-fps)
                (proto-slab-set-slot! slab ev-eid metric-slot new-val)
                ;; Retire any active open-defeater targeting `ev-eid`
                (for-each
                  (lambda (deid)
                    (when (eqv? (proto-slab-get-slot slab deid 'target_eid -1) ev-eid)
                      (proto-slab-retire-entity! slab deid +FP-SEALED-LIVE+)))
                  (proto-slab-row-match-entities slab 'derived/open-defeater '(target_eid) 0))
                (reprobe-outcome 're-sealed ev-eid protocol-eid 'SEALED_LIVE
                                 next-ev-cred next-proto-cred #f 0))
              ;; Regression reversal -> synthesize `rank-3` negative-gradient `DELTA_WITNESS` (`Lean 4 Thm 7`)!
              (let* ((denom (if (and (fixnum? old-val) (fx> old-val 0)) old-val 1))
                     (grad-bp
                      (if (not (fx= exit-code 0))
                        -10000
                        (let ((delta (if (eq? polarity 'lower-is-better)
                                       (fx- old-val new-val)
                                       (fx- new-val old-val))))
                          (fxquotient (fx* delta 10000) denom))))
                     (ev-ext (proto-slab-entity-ext-id slab ev-eid))
                     (sym (proto-slab-get-slot slab ev-eid 'target_symbol 'unknown))
                     (w-eid
                      (proto-slab-upsert-entity!
                        slab
                        (format "delta-witness:%a:e%a->e%a" ev-ext old-ep cur-epoch)
                        'evidence/delta-witness-v1 'delta-witness 3 cur-epoch 10000
                        (list (cons 'target_symbol sym)
                              (cons 'stale_ev ev-ext)
                              (cons 'culprit_path culprit-path)
                              (cons 'from_epoch old-ep)
                              (cons 'to_epoch cur-epoch)
                              (cons 'metric_slot metric-slot)
                              (cons 'old_value old-val)
                              (cons 'new_value new-val)
                              (cons 'gradient_bp grad-bp)
                              (cons 'exit_code exit-code))))
                     (rec (delta-witness-record
                            w-eid ev-eid culprit-path old-ep cur-epoch metric-slot
                            (if (fixnum? old-val) old-val 0)
                            (if (fixnum? new-val) new-val 0)
                            grad-bp
                            (format "regression-pinned:%a(%a->%a,grad=%abp)"
                                    culprit-path old-val new-val grad-bp))))
                ;; Retire stale entity to `0-byte` active weight
                (proto-slab-retire-entity! slab ev-eid +FP-DELTA-WITNESS+)
                (set! s.delta-witnesses (cons rec s.delta-witnesses))
                (reprobe-outcome 'delta-witness ev-eid protocol-eid 'DELTA_WITNESS
                                 0 next-proto-cred rec 0)))))))))

;; ============================================================================
;; Implicit User Terminal Command -> `ProtocolPrototype.` Distiller (`REQ-PATC-7`)
;; ============================================================================

(def (proto-distill-terminal-command! (slab : proto-slot-slab)
                                      (proto-ext-id : :string)
                                      (cmd-argv : :list)
                                      (timeout-ms : :fixnum)
                                      (extractors : :list)
                                      (exit-code : :fixnum)
                                      (epoch : :fixnum))
  (using (s slab :- proto-slot-slab)
    (if (not (fx= exit-code 0))
      #f ;; Only verified zero-exit user commands distill into ProtocolPrototypes
      (let* ((existing (hash-get s.ext-id->eid proto-ext-id))
             (next-cred
              (if existing
                (proto-on-verified-replay ProtocolPrototype.
                                          (proto-slab-entity-credence-bp slab existing) 200)
                9000)))
        (proto-slab-upsert-entity!
          slab proto-ext-id 'protocol/cli-probe-v1 'protocol-prototype 3 epoch next-cred
          (list (cons 'cmd_argv cmd-argv)
                (cons 'timeout_ms timeout-ms)
                (cons 'extractors extractors)
                (cons 'distilled_from 'user-terminal)
                (cons 'verified_runs
                      (if existing
                        (fx+ 1 (proto-slab-get-slot slab existing 'verified_runs 1))
                        1))))))))

(def (proto-slab-telemetry (slab : proto-slot-slab))
  (using (s slab :- proto-slot-slab)
    (hash ("entities" s.next-eid)
          ("interned_slots" s.next-sym-id)
          ("bloom_bits" +SLAB-BLOOM-BITS+)
          ("bloom_scanned" s.bloom-scanned)
          ("bloom_rejected" s.bloom-rejected)
          ("bloom_matched" s.bloom-matched)
          ("delta_witnesses" (length s.delta-witnesses)))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type (ProtoSlotSlabType @ Type.)
  .element?: proto-slot-slab?)

(define-type ProtoSlotSlabContract
  (.cc (Record engine-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               bloom-bits: [Integer]
               make-slab: [(.cc Function. inputs: [] optional: [Integer] outputs: [ProtoSlotSlabType])]
               bloom-subsumes?: [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
               evaluate-footprints!: [(.cc Function. inputs: [ProtoSlotSlabType List] outputs: [Object])]
               distill-terminal-command!: [(.cc Function. inputs: [ProtoSlotSlabType String List Integer List Integer Integer] outputs: [Object])]
               telemetry: [(.cc Function. inputs: [ProtoSlotSlabType] outputs: [Object])])
       identity: 'reasoning/evidence/proto-slot-slab-contract
       sealed: #t))

(.def ProtoSlotSlabEngine.
  engine-id: 'interned-60bit-slot-shape-slab-engine
  zero-ffi?: #t
  bloom-bits: +SLAB-BLOOM-BITS+
  make-slab: create-proto-slot-slab
  bloom-subsumes?: proto-bloom-subsumes?
  evaluate-footprints!: proto-evaluate-workspace-footprints!
  distill-terminal-command!: proto-distill-terminal-command!
  telemetry: proto-slab-telemetry)

(def (derive-proto-slot-slab-engine (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay ProtoSlotSlabEngine.)))
    (unless (element? ProtoSlotSlabContract derived)
      (error "derive-proto-slot-slab-engine: violates ProtoSlotSlabContract" derived))
    derived))
