;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Certified SRFI-226 Delimited Continuation Frame Core
;;; (`runtime/concurrency/continuation-core.ss`).
;;;
;;; Zero dependency on `server/` or `csrc/` FFI (Lever E compliant).
;;; Mechanizes runtime invariants proved across:
;;;   - `Srfi226CompilerFrameSafety.lean` (C5 Thms 2, 3, 5, 6):
;;;       * Per-handle affine/COW resource ownership (`clone/drop` refcount
;;;         conservation: `forall h, refcnt(h) == liveOwners(h)`).
;;;       * Fail-closed rejection when cloning an uncloneable linear handle.
;;;       * Sound `frame-demand-descriptor` (static read-set + conservative
;;;         widening to `opaque-top? = #t` on opaque indirect/foreign calls).
;;;       * Relocatable cross-node migration `code-digest` + monotonic `epoch`.
;;;   - `EscapeVelocityComposition.lean` (C5 x C8 Thm 4, C7 x C5 Thm 5):
;;;       * Unified immutable rewind floor `max(sse-flushed, tool-commit-floor)`.
;;;       * `frame-demand-frontier-closed?` requires `(not opaque-top?)`.
;;;       * `frame-demand-in-cone?` conservatively includes `opaque-top?` frames.
;;;       * Zero-resume ASCENT EDB row projection (`frame-demand->ascent-rows`).

(import "./control.ss")

(export (struct-out continuation-resource)
        (struct-out continuation-clone-error)
        (struct-out frame-demand-descriptor)
        with-resource-sentinel
        with-continuation-resource
        capture-continuation-resources
        resources-cloneable?
        clone-continuation-resources!
        drop-continuation-resources!
        with-demand-sentinel
        with-demand-reads
        with-opaque-foreign-effect
        with-frame-watermarks
        with-frame-code-stamp
        capture-frame-demand-descriptor
        unified-barrier-floor
        rewind-cut-admitted?
        frame-demand-frontier-closed?
        frame-demand-in-cone?
        frame-demand->ascent-rows
        frame-migration-admitted?)

(def %resource-mark-key 'kontinuum/srfi226/owned-resource)
(def %demand-mark-key   'kontinuum/srfi226/frame-demand)

;; ============================================================================
;; 1. Affine / COW Owned Continuation Resources (`C5` Thms 2-3)
;; ============================================================================

;; An owned handle attached to a delimited stack frame.
;; `clone-fn` is either `#f` (strictly linear / uncloneable -> multi-shot fork
;; fails closed, refuting C5 Thm 2 double-free) or `(lambda (handle) ...)`
;; incrementing the underlying COW refcount by 1.
;; `drop-fn` is `(lambda (handle) ...)` decrementing refcount by 1.
(defstruct continuation-resource
  ((id      : :symbol)
   handle
   clone-fn
   (drop-fn : :procedure))
  final: #t
  id: tao3k/kontinuum#continuation-resource)

(defstruct continuation-clone-error
  ((reason      : :symbol)
   (resource-id : :symbol))
  final: #t
  id: tao3k/kontinuum#continuation-clone-error)

(def (with-resource-sentinel sentinel (thunk : :procedure))
  (with-control-mark-frame %resource-mark-key sentinel thunk))

;; Suspension-transparent affine resource bracket:
;;   - Normal return or exception/abort unwind -> calls `(drop-fn handle)` ONCE.
;;   - Delimited `shift` suspension -> transfers ownership to the captured
;;     `effect-continuation` WITHOUT firing `drop-fn`.
;;   - Caller retains 1 live reference upon entering `thunk`.
(def (with-continuation-resource (id : :symbol)
                                 handle
                                 clone-fn
                                 (drop-fn : :procedure)
                                 (thunk : :procedure))
  (when (and clone-fn (not (procedure? clone-fn)))
    (error "continuation-resource clone-fn must be #f or procedure" id clone-fn))
  (let ((rec (make-continuation-resource id handle clone-fn drop-fn)))
    (with-cleanup
      (lambda () (drop-fn handle))
      (lambda ()
        (with-control-mark-frame %resource-mark-key rec thunk)))))

;; Extract exact LIFO (innermost-first) list of owned `continuation-resource`
;; entries belonging strictly to the delimited stack segment `(sentinel .. now]`.
(def (capture-continuation-resources sentinel)
  => :list
  (let lp ((xs (current-control-marks-until %resource-mark-key sentinel) :- :list)
           (acc '() :- :list))
    => :list
    (cond
     ((null? xs) (reverse acc))
     ((continuation-resource? (car xs))
      (lp (cdr xs) (cons (car xs) acc)))
     (else (lp (cdr xs) acc)))))

;; Returns `#t` iff EVERY resource in `resources` carries a `clone-fn` procedure.
;; Otherwise returns `#f` (or first uncloneable id via helper).
(def (%first-uncloneable-id (resources : :list))
  (let lp ((xs resources))
    (if (null? xs)
      #f
      (let ((r (:- (car xs) continuation-resource)))
        (if (procedure? (continuation-resource-clone-fn r))
          (lp (cdr xs))
          (continuation-resource-id r))))))

(def (resources-cloneable? (resources : :list))
  => :boolean
  (not (%first-uncloneable-id resources)))

;; Drop every resource in `resources` in LIFO order. Guarantees all remaining
;; drops execute even if one `drop-fn` raises; re-raises the first error if any.
(def (drop-continuation-resources! (resources : :list))
  => :fixnum
  (let ((first-err #f)
        (dropped   0))
    (for-each
      (lambda (item)
        (let ((r (:- item continuation-resource)))
          (with-catch
            (lambda (e) (unless first-err (set! first-err e)))
            (lambda ()
              ((continuation-resource-drop-fn r) (continuation-resource-handle r))
              (set! dropped (fx+ dropped 1))))))
      resources)
    (when first-err (raise first-err))
    (:- dropped :fixnum)))

;; Atomically clone every resource for a `multi-shot` COW fork (`+1` refcnt each).
;; Fail-closed BEFORE calling any `clone-fn` if any handle lacks `clone-fn`.
;; If a `clone-fn` raises mid-way, drops all already-cloned handles in LIFO order
;; so `refcnt(h) == liveOwners(h)` holds even under partial failure!
(def (clone-continuation-resources! (resources : :list))
  => :fixnum
  (let ((bad (%first-uncloneable-id resources)))
    (when bad
      (raise (make-continuation-clone-error 'uncloneable-linear-resource bad))))
  (let lp ((xs resources :- :list) (cloned '() :- :list) (cnt 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      cnt
      (let* ((r   (:- (car xs) continuation-resource))
             (cfn (:- (continuation-resource-clone-fn r) :procedure)))
        (with-catch
          (lambda (e)
            (drop-continuation-resources! cloned)
            (raise e))
          (lambda ()
            (cfn (continuation-resource-handle r))))
        (lp (cdr xs) (cons r cloned) (fx+ cnt 1))))))

;; ============================================================================
;; 2. First-Class `Frame Demand Descriptor` (`C5` Thms 5-6, `C7 x C5` Thm 5)
;; ============================================================================

(defstruct frame-demand-descriptor
  ((read-set          : :list)     ;; deduplicated fact/choice correlation keys
   (opaque-top?       : :boolean)  ;; #t => opaque indirect/foreign effect widened to Top
   (barrier-floor     : :fixnum)   ;; max(sse-flushed, tool-commit-floor)
   (sse-flushed       : :fixnum)
   (tool-commit-floor : :fixnum)
   (code-digest       : :string)
   (schema-epoch      : :fixnum)
   (resource-ids      : :list))
  final: #t
  id: tao3k/kontinuum#frame-demand-descriptor)

(def (with-demand-sentinel sentinel (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key sentinel thunk))

;; Annotate the active delimited frame with tracked fact/choice read keys.
(def (with-demand-reads (keys : :list) (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key (cons 'reads keys) thunk))

;; Annotate an opaque indirect call / foreign effect: widens descriptor to Top
;; (`opaque-top? = #t`), forbidding tracked-only negation closure (`C7 x C5`).
(def (with-opaque-foreign-effect (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key '(opaque-top . #t) thunk))

;; Annotate monotonic SSE flush watermark and buffered external tool commit floor.
(def (with-frame-watermarks (sse-flushed : :fixnum)
                            (tool-commit-floor : :fixnum)
                            (thunk : :procedure))
  (with-control-mark-frame
    %demand-mark-key
    (vector 'watermarks (fxmax 0 sse-flushed) (fxmax 0 tool-commit-floor))
    thunk))

;; Annotate relocatable frame code digest and monotonic schema epoch (`C5` Thm 6).
(def (with-frame-code-stamp (code-digest : :string)
                            (schema-epoch : :fixnum)
                            (thunk : :procedure))
  (with-control-mark-frame
    %demand-mark-key
    (vector 'stamp code-digest (fxmax 0 schema-epoch))
    thunk))

(def (%mem-equal? x (xs : :list)) => :boolean
  (let lp ((l xs :- :list))
    => :boolean
    (cond
     ((null? l) #f)
     ((equal? x (car l)) #t)
     (else (lp (cdr l))))))

(def (%dedup-append (src : :list) (acc : :list)) => :list
  (let lp ((xs src :- :list) (cur acc :- :list))
    => :list
    (if (null? xs)
      cur
      (lp (cdr xs)
          (if (%mem-equal? (car xs) cur) cur (cons (car xs) cur))))))

(def (unified-barrier-floor (sse-flushed : :fixnum) (tool-commit-floor : :fixnum))
  => :fixnum
  (fxmax (fxmax 0 sse-flushed) (fxmax 0 tool-commit-floor)))

(def (rewind-cut-admitted? (cut-pos : :fixnum)
                           (sse-flushed : :fixnum)
                           (tool-commit-floor : :fixnum))
  => :boolean
  (fx>= cut-pos (unified-barrier-floor sse-flushed tool-commit-floor)))

;; Snapshot all demand marks strictly inside `(sentinel .. now]` into an
;; immutable `frame-demand-descriptor` (callable at suspension with zero resume).
(def (capture-frame-demand-descriptor sentinel (resources : :list := '()))
  => frame-demand-descriptor
  (let ((marks (current-control-marks-until %demand-mark-key sentinel))
        (reads '())
        (top?  #f)
        (sse   0)
        (tool  0)
        (cdig  "")
        (epoch 0)
        (got-stamp? #f))
    (for-each
      (lambda (m)
        (cond
         ((and (pair? m) (eq? (car m) 'reads))
          (set! reads (%dedup-append (:- (cdr m) :list) reads)))
         ((and (pair? m) (eq? (car m) 'opaque-top) (cdr m))
          (set! top? #t))
         ((and (vector? m) (fx= (vector-length m) 3) (eq? (vector-ref m 0) 'watermarks))
          (set! sse  (fxmax sse  (:- (vector-ref m 1) :fixnum)))
          (set! tool (fxmax tool (:- (vector-ref m 2) :fixnum))))
         ((and (not got-stamp?)
               (vector? m) (fx= (vector-length m) 3) (eq? (vector-ref m 0) 'stamp))
          (set! cdig       (:- (vector-ref m 1) :string))
          (set! epoch      (:- (vector-ref m 2) :fixnum))
          (set! got-stamp? #t))))
      marks)
    (make-frame-demand-descriptor
      (reverse reads)
      top?
      (unified-barrier-floor sse tool)
      sse
      tool
      cdig
      epoch
      (map (lambda (r) (continuation-resource-id (:- r continuation-resource))) resources))))

;; `EscapeVelocityComposition.lean` Thm 5: `seamFrontierClosed`.
;; Returns `#t` iff the frame is NOT opaque (`isTop = #f`) AND every tracked
;; read key is present in `closed-facts`.
(def (frame-demand-frontier-closed? (desc : frame-demand-descriptor) (closed-facts : :list))
  => :boolean
  (using (d desc :- frame-demand-descriptor)
    (if d.opaque-top?
      #f
      (let lp ((xs d.read-set :- :list))
        => :boolean
        (cond
         ((null? xs) #t)
         ((%mem-equal? (car xs) closed-facts) (lp (cdr xs)))
         (else #f))))))

;; `EscapeVelocityComposition.lean` Thm 5: `inSeamCone`.
;; Opaque `isTop` frames conservatively belong to EVERY retraction `cone(f)`
;; (zero false negatives); concrete frames belong iff `fact-id` is in `read-set`.
(def (frame-demand-in-cone? (desc : frame-demand-descriptor) fact-id)
  => :boolean
  (using (d desc :- frame-demand-descriptor)
    (or d.opaque-top? (%mem-equal? fact-id d.read-set))))

;; Project a parked continuation's demand descriptor into pure ASCENT EDB rows
;; without resuming the continuation (`Srfi226CompilerFrameSafety.lean` Thm 5).
(def (frame-demand->ascent-rows k-id (desc : frame-demand-descriptor))
  => :list
  (using (d desc :- frame-demand-descriptor)
    (:- `((cont_read     . ,(map (lambda (r) (list k-id r)) d.read-set))
          (cont_opaque   . ,(if d.opaque-top? (list (list k-id)) '()))
          (cont_barrier  . ,(list (list k-id d.barrier-floor d.sse-flushed d.tool-commit-floor)))
          (cont_resource . ,(map (lambda (rid) (list k-id rid)) d.resource-ids))
          (cont_stamp    . ,(list (list k-id d.code-digest d.schema-epoch))))
        :list)))

;; `Srfi226CompilerFrameSafety.lean` Thm 6: fail-closed cross-node migration check.
(def (frame-migration-admitted? (desc : frame-demand-descriptor)
                                (expected-digest : :string)
                                (target-min-epoch : :fixnum))
  => :boolean
  (using (d desc :- frame-demand-descriptor)
    (and (fx> (string-length expected-digest) 0)
         (string=? d.code-digest expected-digest)
         (fx>= d.schema-epoch target-min-epoch))))
