;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Certified Delimited Continuation Frame Core
;;; (`runtime/concurrency/continuation-core.ss`).
;;;
;;; Zero dependency on `server/` or `csrc/` FFI (Lever E compliant).
;;; Mechanizes runtime invariants proved across:
;;;   - `ContinuationFrameSafety.lean` (C5 Thms 2, 3, 5, 6):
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

(import :tao3k/kontinuum/std/ops/control-ops)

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
        with-demand-read-at
        with-opaque-foreign-effect
        with-frame-watermarks
        with-frame-code-stamp
        with-frame-static-descriptor
        capture-frame-demand-descriptor
        unified-barrier-floor
        rewind-cut-admitted?
        frame-demand-frontier-closed?
        frame-demand-in-cone?
        frame-demand-pmin
        frame-demand->ascent-rows
        frame-migration-admitted?
        ;; C3 x C8 QSA rewind & C9b adaptive crossover helpers
        +qsa-compress-ratio+
        qsa-rewind-complete-blocks
        qsa-rewind-tail-tokens
        qsa-should-use-sparse?
        dred-should-use-incremental?
        calm-quorum-reached?)

(def %resource-mark-key 'kontinuum/continuation/owned-resource)
(def %demand-mark-key   'kontinuum/continuation/frame-demand)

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
   (resource-ids      : :list)
   (dep-positions     : :list))    ;; alist `((key . min-read-pos) ...)` for surgical p_min
  final: #t
  id: tao3k/kontinuum#frame-demand-descriptor)

(def (with-demand-sentinel sentinel (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key sentinel thunk))

;; Annotate the active delimited frame with tracked fact/choice read keys.
;; Plain unpositioned reads conservatively bind position `0` (safe lower bound).
(def (with-demand-reads (keys : :list) (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key (cons 'reads keys) thunk))

;; Annotate the active delimited frame with a positioned fact read `(key @ pos)`
;; so surgical multi-branch invalidation computes exact earliest `p_min` (`C8`).
(def (with-demand-read-at key (pos : :fixnum) (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key (vector 'read-at key (fxmax 0 pos)) thunk))

;; Annotate a precomputed compile-time static descriptor (zero AST walk at runtime!).
(def (with-frame-static-descriptor (desc : frame-demand-descriptor) (thunk : :procedure))
  (with-control-mark-frame %demand-mark-key (cons 'static-desc desc) thunk))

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

(def (%record-dep-pos key (pos : :fixnum) (alist : :list)) => :list
  (let ((p (fxmax 0 pos)))
    (let lp ((xs alist :- :list) (acc '() :- :list) (found? #f :- :boolean))
      => :list
      (cond
       ((null? xs)
        (let ((base (reverse acc)))
          (if found? base (cons (cons key p) base))))
       ((equal? (caar xs) key)
        (lp (cdr xs)
            (cons (cons key (fxmin p (:- (cdar xs) :fixnum))) acc)
            #t))
       (else
        (lp (cdr xs) (cons (car xs) acc) found?))))))

(def (%record-reads-at-zero (keys : :list) (alist : :list)) => :list
  (let lp ((xs keys :- :list) (cur alist :- :list))
    => :list
    (if (null? xs)
      cur
      (lp (cdr xs) (%record-dep-pos (car xs) 0 cur)))))

;; Snapshot all demand marks strictly inside `(sentinel .. now]` into an
;; immutable `frame-demand-descriptor` (callable at suspension with zero resume).
(def (capture-frame-demand-descriptor sentinel (resources : :list := '()))
  => frame-demand-descriptor
  (let ((marks (current-control-marks-until %demand-mark-key sentinel))
        (reads '())
        (dpos  '())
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
          (let ((ks (:- (cdr m) :list)))
            (set! reads (%dedup-append ks reads))
            (set! dpos  (%record-reads-at-zero ks dpos))))
         ((and (vector? m) (fx= (vector-length m) 3) (eq? (vector-ref m 0) 'read-at))
          (let ((k (vector-ref m 1))
                (p (:- (vector-ref m 2) :fixnum)))
            (set! reads (%dedup-append (list k) reads))
            (set! dpos  (%record-dep-pos k p dpos))))
         ((and (pair? m) (eq? (car m) 'static-desc) (frame-demand-descriptor? (cdr m)))
          (using (sd (cdr m) :- frame-demand-descriptor)
            (set! reads (%dedup-append sd.read-set reads))
            (for-each
              (lambda (pr)
                (set! dpos (%record-dep-pos (car pr) (:- (cdr pr) :fixnum) dpos)))
              sd.dep-positions)
            (for-each
              (lambda (k)
                (unless (assoc k sd.dep-positions)
                  (set! dpos (%record-dep-pos k 0 dpos))))
              sd.read-set)
            (when sd.opaque-top? (set! top? #t))
            (set! sse  (fxmax sse  sd.sse-flushed))
            (set! tool (fxmax tool sd.tool-commit-floor))
            (when (and (not got-stamp?) (fx> (string-length sd.code-digest) 0))
              (set! cdig       sd.code-digest)
              (set! epoch      sd.schema-epoch)
              (set! got-stamp? #t))))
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
      (map (lambda (r) (continuation-resource-id (:- r continuation-resource))) resources)
      dpos)))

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

;; Exact per-branch surgical `p_min` (`ContinuationEpochHeaderSafety.lean` Thm 7):
;;   - Returns `#f` if `retracted-facts` is empty OR frame is immune (`!opaque ∧ disjoint`).
;;   - Returns `0` if `opaque-top?` is `#t` and `retracted-facts` is non-empty.
;;   - Otherwise returns minimum recorded read position over all retracted keys
;;     (defaulting unpositioned keys in `read-set` conservatively to `0`).
(def (frame-demand-pmin (desc : frame-demand-descriptor) (retracted-facts : :list))
  (using (d desc :- frame-demand-descriptor)
    (cond
     ((null? retracted-facts) #f)
     (d.opaque-top? 0)
     (else
      (let lp ((rs d.read-set :- :list) (best #f))
        (if (null? rs)
          best
          (let ((k (car rs)))
            (if (%mem-equal? k retracted-facts)
              (let* ((hit (assoc k d.dep-positions))
                     (pos (if hit (:- (cdr hit) :fixnum) 0)))
                (lp (cdr rs) (if best (fxmin (:- best :fixnum) pos) pos)))
              (lp (cdr rs) best)))))))))

;; Project a parked continuation's demand descriptor into pure ASCENT EDB rows
;; without resuming the continuation (`ContinuationFrameSafety.lean` Thm 5).
(def (frame-demand->ascent-rows k-id (desc : frame-demand-descriptor))
  => :list
  (using (d desc :- frame-demand-descriptor)
    (:- `((cont_read     . ,(map (lambda (r) (list k-id r)) d.read-set))
          (cont_read_pos . ,(map (lambda (pr) (list k-id (car pr) (cdr pr))) d.dep-positions))
          (cont_opaque   . ,(if d.opaque-top? (list (list k-id)) '()))
          (cont_barrier  . ,(list (list k-id d.barrier-floor d.sse-flushed d.tool-commit-floor)))
          (cont_resource . ,(map (lambda (rid) (list k-id rid)) d.resource-ids))
          (cont_stamp    . ,(list (list k-id d.code-digest d.schema-epoch))))
        :list)))

;; `ContinuationFrameSafety.lean` Thm 6: fail-closed cross-node migration check.
(def (frame-migration-admitted? (desc : frame-demand-descriptor)
                                (expected-digest : :string)
                                (target-min-epoch : :fixnum))
  => :boolean
  (using (d desc :- frame-demand-descriptor)
    (and (fx> (string-length expected-digest) 0)
         (string=? d.code-digest expected-digest)
         (fx>= d.schema-epoch target-min-epoch))))

;; ============================================================================
;; 3. C3 x C8 QSA Rewind, C9b Adaptive DRed Crossover & C7 CALM Quorum Helpers
;; ============================================================================

(def +qsa-compress-ratio+ 4)

;; Mirrors `kont_qwen4_qsa_rewind_complete_blocks` (`kont_qwen4_moe.h:244`):
;; retains strictly complete 4-token blocks `b < p_min / 4` (`4b + 3 < p_min`).
(def (qsa-rewind-complete-blocks (p-min : :fixnum)) => :fixnum
  (if (fx<= p-min 0) 0 (fxquotient p-min +qsa-compress-ratio+)))

;; Surviving tail tokens `(p_min % 4) in 0..3` demoted back to uncompressed tail.
(def (qsa-rewind-tail-tokens (p-min : :fixnum)) => :fixnum
  (if (fx<= p-min 0) 0 (fxremainder p-min +qsa-compress-ratio+)))

;; Mirrors `kont_qwen4_qsa_should_use_sparse` (`ArchitecturalGainBounds.lean` Thm 3):
;; sparse QSA beats dense scan iff `valid-len > token-budget + indexer-cost-toks`.
(def (qsa-should-use-sparse? (valid-len : :fixnum)
                             (token-budget : :fixnum)
                             (indexer-cost-toks : :fixnum := 0))
  => :boolean
  (and (fx> valid-len token-budget)
       (fx> (fx- valid-len token-budget) (fxmax 0 indexer-cost-toks))))

;; `ArchitecturalGainBounds.lean` Thm 5: DRed beats batch LFP iff `2*|A| + c < |E|`.
(def (dred-should-use-incremental? (affected-edges : :fixnum)
                                   (total-edges : :fixnum)
                                   (track-overhead : :fixnum := 0))
  => :boolean
  (and (fx> total-edges 0)
       (fx< (fx+ (fx* 2 (fxmax 0 affected-edges)) (fxmax 0 track-overhead)) total-edges)))

;; `BiTemporalIncrementalLatticeAscent.lean` Thm 5 (CALM monotone early wake):
;; counts DISTINCT issuers so duplicate replay `[0, 0]` cannot satisfy 2-of-3 quorum!
(def (calm-quorum-reached? (issuers : :list) (required : :fixnum)) => :boolean
  (if (fx<= required 0)
    #t
    (let lp ((xs issuers :- :list) (seen '() :- :list) (cnt 0 :- :fixnum))
      => :boolean
      (cond
       ((fx>= cnt required) #t)
       ((null? xs) #f)
       ((%mem-equal? (car xs) seen) (lp (cdr xs) seen cnt))
       (else (lp (cdr xs) (cons (car xs) seen) (fx+ cnt 1)))))))
