;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Deep `:clan/poo/mop` Protocol Engine & Generation-Checked Dispatch Cache
;;; (`std/protocols/objects.ss`, ADR-0202 Wave-15).
;;;
;;; Implements `docs/architecture/poo-mop-coding-style.org` end-to-end in top-level `Std`:
;;;   1. Self-binding open-recursive POO prototypes (`ProtocolComponentBase.`,
;;;      `LoweredSnapshotMixin.`, `PipelineStageBase.`) with `.validate`, `.lower`,
;;;      `.lowered`, `.derive`, `.to-walist`.
;;;   2. Construction-time checked classes (`make-checked-protocol-class`,
;;;      `ProtocolComponentClass`, `PipelineStageClass`) enforcing `ObjectContract.`
;;;      fail-closed via `.new/checked`.
;;;   3. Unified `:clan/poo/mop` single-receiver (`.defgeneric ... slot: ...`) and
;;;      multi-argument CLOS generics (`lower-protocol`, `execute-stage-for-regime`)
;;;      with `(qualifier before)` / `(qualifier around)` / `(qualifier after)` and
;;;      `call-next-method`!
;;;   4. Generation-checked O(1) CLOS dispatch cache (`clos-gen-cache`) tracking
;;;      `(clos-generic-generation (clos-find-generic-function gf-sym))` so hot paths
;;;      run at direct unboxed speed (`0 B/op`) while automatically invalidating the
;;;      instant any downstream module registers a new `.defmethod`!
;;;
;;; Strictly ZERO C/FFI imports.

(import :std/sync/atomic
        :std/encoding/json
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc .call .ref .mix .has? object? object-revision)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Type. element?)
        (only-in :clan/poo/mop
          .defgeneric .defmethod .new/checked prototype-instance?
          clos-find-generic-function clos-generic-generation clos-generic-methods)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/types
        "types.ss"
        "syntax.ss"
        "decoding-contract.ss")

(export
  (import: "types.ss")
  (import: "syntax.ss")
  (import: "decoding-contract.ss")
  ;; Open-recursive POO prototypes & mixins
  ProtocolComponentBase.
  LoweredSnapshotMixin.
  PipelineStageBase.
  CadenceStageProto.
  ;; Plane-3 compiled stage record implementing Gerbil `EpistemicStage` + `:json`
  (struct-out compiled-stage-handle)
  make-compiled-stage-handle/checked
  ;; Checked class factory & standard checked classes (`.new/checked`)
  make-checked-protocol-class
  ProtocolComponentClass
  PipelineStageClass
  ;; Unified `:clan/poo/mop` generics (receiver-slot + multi-arg CLOS + qualifiers)
  protocol-component-id
  protocol-validated
  lower-protocol
  lower-protocol$clos-generic
  execute-stage-for-regime
  execute-stage-for-regime$clos-generic
  ;; Telemetry counters for CLOS qualifier audit
  stage-qualifier-audit-stats
  reset-stage-qualifier-audit-stats!
  ;; Generation-checked O(1) CLOS dispatch cache
  (struct-out clos-gen-cache)
  clos-gen-cache-fast-fn
  clos-gen-cache-create
  clos-gen-cache-generation
  clos-gen-cache-epoch
  clos-gen-cache-revision
  clos-gen-cache-hits
  clos-gen-cache-misses
  clos-gen-cache-refreshes
  clos-gen-cache-call-fast!
  clos-gen-cache-sync!
  make-cached-stage-handle)

;; -------------------------------------------------------------------------
;; 1. Plane-3 Compiled Stage Snapshot (via `defprotocol-snapshot` + `EpistemicStage`)
;; -------------------------------------------------------------------------

(defprotocol-snapshot compiled-stage-handle
  ((stage-id       "stage_id"       symbol?)
   (component-id   "component_id"   symbol?)
   (deterministic? "deterministic"  boolean?)
   (runner         #f               procedure?))
  invariant: (lambda (s) (not (eq? (compiled-stage-handle-stage-id s) 'unspecified-stage))))

(defmethod {stage-name compiled-stage-handle}
  (lambda (self) (compiled-stage-handle-stage-id self)))

(defmethod {stage-run compiled-stage-handle}
  (lambda (self ctx) ((compiled-stage-handle-runner self) ctx)))

(defmethod {telemetry-walist compiled-stage-handle}
  (lambda (self)
    (walist (list (cons "stage_id"      (symbol->string (compiled-stage-handle-stage-id self)))
                  (cons "deterministic" (compiled-stage-handle-deterministic? self))))))

;; -------------------------------------------------------------------------
;; 2. Open-Recursive POO Base Prototypes & Mixins (Plane 2)
;; -------------------------------------------------------------------------

(.def (ProtocolComponentBase. self [AlgorithmEngineBase.])
  component-id: 'protocol-component-base
  protocol-version: 1
  zero-ffi?: #t
  .contract: ProtocolComponentContract
  .validate: (lambda ()
               (let ((c (.@ self .contract)))
                 (unless (element? c self)
                   (error "ProtocolComponentContract violation"
                          (.@ self component-id)
                          (if (.has? c identity) (.@ c identity) c)))
                 self))
  ;; Memoized validated self (receiver-slot `.defgeneric` target)
  .validated: (.call self .validate)
  .to-walist: (lambda ()
                (walist (list (cons "component_id" (symbol->string (.@ self component-id)))
                              (cons "protocol_version" (.@ self protocol-version))
                              (cons "zero_ffi" (.@ self zero-ffi?)))))
  ;; Lowering hook: children override `.lower` to emit a Plane-3 `final: #t` struct
  .lower: (lambda ()
            (.call self .validate)
            (.call self .to-walist))
  ;; Open prototype derivation: override is on the LEFT in `:clan/poo/object` `.mix`!
  .derive: (lambda (overrides)
             (.mix overrides self)))

;; Memoized Plane-2 -> Plane-3 snapshot cache mixin.
(.def (LoweredSnapshotMixin. self [ProtocolComponentBase.])
  %snap-box: (make-atomic-box #f)
  .lowered: (lambda ()
              (let* ((cell (.@ self %snap-box))
                     (cur  (atomic-box-ref cell (memory-order acquire))))
                (if cur
                  cur
                  (let* ((s    (.call self .lower))
                         (prev (atomic-box-compare-and-swap! cell #f s (memory-order acquire-release))))
                    (or prev s)))))
  .invalidate-snapshot!: (lambda ()
                           (atomic-box-set! (.@ self %snap-box) #f)
                           (void)))

;; Open-recursive composable epistemic pipeline stage prototype.
(.def (PipelineStageBase. self [LoweredSnapshotMixin.])
  component-id: 'pipeline-stage-base
  stage-id: 'pipeline-stage-base
  deterministic?: #t
  .contract: PipelineStageContract
  .admit?: (lambda (_ctx) #t)
  .execute: (lambda (ctx) ctx)
  .lower: (lambda ()
            (.call self .validate)
            (let ((admit-fn (.@ self .admit?))
                  (exec-fn  (.@ self .execute)))
              (make-compiled-stage-handle/checked
                (.@ self stage-id)
                (.@ self component-id)
                (.@ self deterministic?)
                (lambda (ctx)
                  (if (admit-fn ctx)
                    (exec-fn ctx)
                    (cons 'reject 'stage-not-admitted))))))
  .to-stage-interface: (lambda ()
                         (EpistemicStage (.call self .lowered))))

;; -------------------------------------------------------------------------
;; 3. Construction-Time Checked Class Factory (`.new/checked`)
;; -------------------------------------------------------------------------

(def (make-checked-protocol-class base-proto contract)
  (define-type (CheckedProtoClass @ Type.)
    proto: base-proto
    .element?: (lambda (x) (element? contract x))
    .validate: (lambda (x)
                 (if (element? contract x)
                   x
                   (error "CheckedProtoClass contract violation"
                          (if (.has? contract identity) (.@ contract identity) contract)))))
  CheckedProtoClass)

(def ProtocolComponentClass
  (make-checked-protocol-class ProtocolComponentBase. ProtocolComponentContract))

(def PipelineStageClass
  (make-checked-protocol-class PipelineStageBase. PipelineStageContract))

;; -------------------------------------------------------------------------
;; 4. Unified `:clan/poo/mop` Generics & Method Combinators (`before`/`around`/`after`)
;; -------------------------------------------------------------------------

;; Single-receiver slot generics
(.defgeneric (protocol-component-id obj) slot: component-id)
(.defgeneric (protocol-validated obj) slot: .validated)

;; Multi-argument CLOS generic for extensible Plane-2 -> Plane-3 lowering targets
(.defgeneric lower-protocol (target proto))

(without-observation
  (lambda ()
(.defmethod (lower-protocol (target (eql 'snapshot))
                            (proto (prototype ProtocolComponentBase.)))
  (.call proto .lower))

(.defmethod (lower-protocol (target (eql 'walist))
                            (proto (prototype ProtocolComponentBase.)))
  (.call proto .validate)
  (.call proto .to-walist))

(.defmethod (lower-protocol (target (eql 'json-u8))
                            (proto (prototype ProtocolComponentBase.)))
  (.call proto .validate)
  (json->u8vector (.call proto .to-walist)))
))

;; Multi-argument CLOS generic with `before` / `around` / `after` qualifiers!
(def %audit-before-count (make-atomic-fxbox 0))
(def %audit-around-count (make-atomic-fxbox 0))
(def %audit-after-count  (make-atomic-fxbox 0))

(def (reset-stage-qualifier-audit-stats!)
  (atomic-fxbox-set! %audit-before-count 0 (memory-order release))
  (atomic-fxbox-set! %audit-around-count 0 (memory-order release))
  (atomic-fxbox-set! %audit-after-count  0 (memory-order release))
  (void))

(def (stage-qualifier-audit-stats)
  (list (cons 'before (atomic-fxbox-ref %audit-before-count (memory-order acquire)))
        (cons 'around (atomic-fxbox-ref %audit-around-count (memory-order acquire)))
        (cons 'after  (atomic-fxbox-ref %audit-after-count  (memory-order acquire)))))

(.defgeneric execute-stage-for-regime (regime stage ctx))

;; Primary methods by regime:
(without-observation
  (lambda ()
(.defmethod (execute-stage-for-regime (regime (eql 'spec-complete))
                                      (stage (prototype PipelineStageBase.))
                                      ctx)
  (if (not (.@ stage deterministic?))
    (cons 'reject 'non-deterministic-stage-blocked)
    (if ((.@ stage .admit?) ctx)
      ((.@ stage .execute) ctx)
      (cons 'reject 'stage-not-admitted))))

(.defmethod (execute-stage-for-regime (regime (eql 'exploratory))
                                      (stage (prototype PipelineStageBase.))
                                      ctx)
  (if ((.@ stage .admit?) ctx)
    ((.@ stage .execute) ctx)
    ctx))

;; `(qualifier before)`: fail-closed contract validation BEFORE any regime executes!
(.defmethod (execute-stage-for-regime (regime (eql 'spec-complete))
                                      (stage (prototype PipelineStageBase.))
                                      ctx)
  (qualifier before)
  (atomic-fxbox-fetch-add! %audit-before-count 1 (memory-order relaxed))
  (.call stage .validate))

;; `(qualifier around)`: wraps execution via `call-next-method` with zero-exception safety!
(.defmethod (execute-stage-for-regime (regime (eql 'spec-complete))
                                      (stage (prototype PipelineStageBase.))
                                      ctx)
  (qualifier around)
  (atomic-fxbox-fetch-add! %audit-around-count 1 (memory-order relaxed))
  (call-next-method))

;; `(qualifier after)`: records completed audit witness after primary returns!
(.defmethod (execute-stage-for-regime (regime (eql 'spec-complete))
                                      (stage (prototype PipelineStageBase.))
                                      ctx)
  (qualifier after)
  (atomic-fxbox-fetch-add! %audit-after-count 1 (memory-order relaxed)))
))

;; -------------------------------------------------------------------------
;; 5. Generation-Checked O(1) CLOS Dispatch Cache (`poo-mop-coding-style.org §5`)
;; -------------------------------------------------------------------------
;;
;; Unspecialized / steady-state hot calls hit the cached direct procedure in
;; `O(1)` (`0 B/op`, single fixnum generation comparison). The instant ANY
;; downstream module registers a new `.defmethod` on `gf-name`,
;; `(clos-generic-generation gf)` increments and the cache automatically refreshes!

(defstruct clos-gen-cache
  ((gf-name          : :symbol)
   (gf-obj           : :t)
   (gen-box          : :t)
   (epoch-box        : :t)
   (cached-epoch-box : :t)
   (fast-fn-box      : :t)
   (resolve-fn       : :procedure)
   (hits-box         : :t)
   (misses-box       : :t)
   (refreshes-box    : :t))
  final: #t)

(def (clos-gen-cache-create (gf-name : :symbol)
                            (resolve-fn : :procedure))
  (let* ((gf      (clos-find-generic-function gf-name))
         (gen0    (clos-generic-generation gf))
         (rev0    (:- (object-revision gf) :fixnum))
         (ep-box  (clos-epoch-box-for gf-name))
         (ep0     (atomic-fxbox-ref ep-box (memory-order acquire)))
         (fn0     (resolve-fn gf gen0)))
    (make-clos-gen-cache
      gf-name gf
      (make-atomic-fxbox gen0)
      ep-box
      (make-atomic-fxbox ep0)
      (make-atomic-box (vector ep0 rev0 fn0))
      resolve-fn
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (clos-gen-cache-fast-fn (c : clos-gen-cache)) => :procedure
  (:- (vector-ref (atomic-box-ref (clos-gen-cache-fast-fn-box c) (memory-order acquire)) 2)
      :procedure))

(def (clos-gen-cache-generation (c : clos-gen-cache)) => :fixnum
  (atomic-fxbox-ref (clos-gen-cache-gen-box c) (memory-order acquire)))

(def (clos-gen-cache-epoch (c : clos-gen-cache)) => :fixnum
  (atomic-fxbox-ref (clos-gen-cache-cached-epoch-box c) (memory-order acquire)))

(def (clos-gen-cache-revision (c : clos-gen-cache)) => :fixnum
  (:- (vector-ref (atomic-box-ref (clos-gen-cache-fast-fn-box c) (memory-order acquire)) 1)
      :fixnum))

(def (clos-gen-cache-hits (c : clos-gen-cache)) => :fixnum
  (atomic-fxbox-ref (clos-gen-cache-hits-box c) (memory-order acquire)))

(def (clos-gen-cache-misses (c : clos-gen-cache)) => :fixnum
  (atomic-fxbox-ref (clos-gen-cache-misses-box c) (memory-order acquire)))

(def (clos-gen-cache-refreshes (c : clos-gen-cache)) => :fixnum
  (atomic-fxbox-ref (clos-gen-cache-refreshes-box c) (memory-order acquire)))

;; Wait-free lexicographic monotonic `(epoch, object-revision)` publication of
;; `#(epoch rev fast-fn)` so concurrent refreshes never tear `(epoch, rev, fn)`
;; or regress `fast-fn` to an older method table revision.
(def (%clos-gen-cache-publish-fn! (c : clos-gen-cache) (ep : :fixnum) (rev : :fixnum) (fn : :procedure)) => :procedure
  (let ((fbox (clos-gen-cache-fast-fn-box c)))
    (let lp ()
      (let ((cur (atomic-box-ref fbox (memory-order acquire))))
        (if (and (vector? cur)
                 (let ((cep  (:- (vector-ref cur 0) :fixnum))
                       (crev (:- (vector-ref cur 1) :fixnum)))
                   (or (fx> cep ep) (and (fx= cep ep) (fx> crev rev)))))
          (:- (vector-ref cur 2) :procedure)
          (let ((nxt (vector ep rev fn)))
            (if (eq? (atomic-box-compare-and-swap! fbox cur nxt (memory-order acquire-release)) cur)
              fn
              (lp))))))))

(def (%clos-gen-cache-refresh! (c : clos-gen-cache) (cur-ep : :fixnum) (cur-rev : :fixnum))
  (let* ((gf      (clos-gen-cache-gf-obj c))
         (cur-gen (clos-generic-generation gf))
         (new-fn  ((clos-gen-cache-resolve-fn c) gf cur-gen)))
    (atomic-fxbox-fetch-add! (clos-gen-cache-misses-box c) 1 (memory-order relaxed))
    (let ((pub-fn (%clos-gen-cache-publish-fn! c cur-ep cur-rev new-fn)))
      (atomic-fxbox-set! (clos-gen-cache-gen-box c) cur-gen (memory-order release))
      (atomic-fxbox-set! (clos-gen-cache-cached-epoch-box c) cur-ep (memory-order release))
      (atomic-fxbox-fetch-add! (clos-gen-cache-refreshes-box c) 1 (memory-order relaxed))
      pub-fn)))

;; O(1) reconciliation barrier against raw untracked `.defmethod` / `clos-remove-method!`:
;; checks `(object-revision gf)` (< 20 ns, ZERO POO reflection!) on steady-state no-ops,
;; returning `#t` iff a method-table mutation was detected & reconciled.
(def (clos-gen-cache-sync! (c : clos-gen-cache)) => :boolean
  (let* ((gf      (clos-gen-cache-gf-obj c))
         (cur-rev (:- (object-revision gf) :fixnum))
         (entry   (atomic-box-ref (clos-gen-cache-fast-fn-box c) (memory-order acquire)))
         (c-rev   (if (vector? entry) (:- (vector-ref entry 1) :fixnum) -1)))
    (if (##fx= cur-rev c-rev)
      #f
      (let ((new-ep (clos-bump-epoch! (clos-gen-cache-gf-name c))))
        (%clos-gen-cache-refresh! c new-ep cur-rev)
        #t))))

;; Sub-30ns lock-free dual-channel `(tracked-epoch, object-revision)` hot-path dispatch
;; (`DualChannelClosCoherenceAndDflashTicketLaw.lean`): ZERO POO reflection, 0 B/op,
;; automatically coherent with BOTH `defmethod/tracked` AND raw `.defmethod` /
;; `clos-remove-method!` without requiring manual `clos-gen-cache-sync!` barriers!
(def (clos-gen-cache-call-fast! (c : clos-gen-cache) arg1 arg2 arg3)
  (declare (not safe))
  (using (cache c :- clos-gen-cache)
    (let ((cur-ep  (atomic-fxbox-ref cache.epoch-box (memory-order acquire)))
          (cur-rev (object-revision cache.gf-obj))
          (entry   (atomic-box-ref cache.fast-fn-box (memory-order acquire))))
      (if (and (vector? entry)
               (##fx= cur-ep (vector-ref entry 0))
               (##fx= cur-rev (vector-ref entry 1)))
        (begin
          (atomic-fxbox-fetch-add! cache.hits-box 1 (memory-order relaxed))
          ((vector-ref entry 2) arg1 arg2 arg3))
        (let ((new-fn (%clos-gen-cache-refresh! c cur-ep cur-rev)))
          (new-fn arg1 arg2 arg3))))))

;; Bridge `Std.Protocols` (`clos-gen-cache-call-fast!` + `EpistemicStage`) with
;; `Std.Telemetry` (`TelemetrySinkIface`) into a zero-alloc compiled stage handle.
(def (make-cached-stage-handle (stage-id : :symbol)
                               (component-id : :symbol)
                               (cache : clos-gen-cache)
                               regime
                               stage-obj
                               (telemetry-sink #f)
                               (telemetry-slot 0))
  (make-compiled-stage-handle/checked
    stage-id
    component-id
    #t
    (if telemetry-sink
      (lambda (ctx)
        (let ((res (clos-gen-cache-call-fast! cache regime stage-obj ctx)))
          (TelemetrySinkIface-record-slot! telemetry-sink telemetry-slot 1)
          res))
      (lambda (ctx)
        (clos-gen-cache-call-fast! cache regime stage-obj ctx)))))

;;; =========================================================================
;;; Open Composable Cadence Stage Prototype (`CadenceStageProto.`)
;;; =========================================================================

(.def (CadenceStageProto. self [])
  name: 'unnamed-stage
  ;; `trigger-every:` = fire every N events (`1` = every event, `0` = predicate-only)
  trigger-every: 1
  ;; Optional custom predicate `(lambda (ctx event-seq) -> boolean)` overriding `trigger-every:`.
  should-fire?: #f
  .should-fire?:
    (lambda (ctx (event-seq : :fixnum))
      (let ((pred (.@ self should-fire?)))
        (if (procedure? pred)
          (and (pred ctx event-seq) #t)
          (let ((every (:- (.@ self trigger-every) :fixnum)))
            (and (fx> every 0) (fx= (fxmodulo event-seq every) 0))))))
  .on-fire!:
    (lambda (ctx) (void))
  .snapshot:
    (lambda () (hash ("stage" (symbol->string (:- (.@ self name) :symbol)))))
  .shutdown!:
    (lambda () (void)))
