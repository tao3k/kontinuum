;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVII First-Class Bi-Temporal Causal IR Kernel
;;; (`reasoning/temporal-causality/causal-ir-kernel.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO external SMT/Z3, ZERO `Any`.
;;;   - Unified Single Source of Truth replacing fragmented string-hash caches
;;;     and prose sniffers:
;;;       1. Kleene 3-Valued Bi-Temporal Facts `(subject pred val [vt0, vt1] kt authority)`
;;;       2. Authority Dominance Law (`system-telemetry(3) > signed-policy(2)
;;;          > distilled-rule(1) > nl-lifter-hypothesis(0)`)
;;;       3. Interval-Split Retroactive Retraction + Well-Founded DRed Least Fixed
;;;          Point (immune to cyclic `A <-> B` phantom zombies; preserves disjoint
;;;          valid-time slices and disjoint causal cones)
;;;       4. Immutable Safety Floor + Open-World Fail-Closed Semantic Lifter Merge
;;;       5. Bounded Finite-Height Interval Lattice Constraint Propagator
;;;          (guaranteed termination + negative numeric cycle UNSAT detection)
;;;       6. Proof-Carrying Rule Distillation Gate with live premise deactivation.
;;;
;;; Formally verified by:
;;;   - SysML v2: `dev/sysml/compiler/structural-context/bitemporal-causal-ir-and-residual-neuro-engine.sysml`
;;;   - Lean 4:   `dev/proofs/lean/BiTemporalCausalIRAdversarialSafety.lean` (12/12 theorems)
;;;   - Quint:    `dev/proofs/quint/bitemporal_causal_ir_adversarial_spec.qnt` (9 attack classes)

(import :std/format
        :tao3k/kontinuum/std/ops/completion-gate)

(export
  +AUTHORITY-NL-LIFTER+
  +AUTHORITY-DISTILLED-RULE+
  +AUTHORITY-SIGNED-POLICY+
  +AUTHORITY-SYSTEM-TELEMETRY+
  (struct-out causal-fact)
  (struct-out derivation-rule)
  (struct-out numeric-bound)
  (struct-out diff-constraint)
  (struct-out distilled-rule)
  (struct-out causal-world)
  authority-symbol->rank
  create-causal-world
  causal-world-open-assumptions-list
  causal-world-add-safety-floor!
  causal-world-assert-fact!
  causal-world-retract-interval!
  causal-world-query-fact
  causal-world-query-fact-with-authority
  causal-world-query-kleene
  causal-world-set-resource!
  causal-world-get-resource
  causal-world-resource-authority
  causal-world-add-derivation-rule!
  causal-world-dred-recompute!
  causal-world-derived-at?
  causal-world-apply-lifter-patch!
  causal-world-resolve-assumption!
  causal-world-set-lattice-var!
  causal-world-add-diff-constraint!
  causal-world-clear-diff-constraints!
  causal-world-propagate-lattice!
  causal-world-distill-rule!
  causal-world-retract-distilled-rule!
  causal-world-active-distilled-rules
  causal-world-telemetry)

(declare (block) (standard-bindings) (extended-bindings))

(def +AUTHORITY-NL-LIFTER+        0)
(def +AUTHORITY-DISTILLED-RULE+   1)
(def +AUTHORITY-SIGNED-POLICY+    2)
(def +AUTHORITY-SYSTEM-TELEMETRY+ 3)

(def (authority-symbol->rank (auth : :symbol)) => :fixnum
  (case auth
    ((system-telemetry)     +AUTHORITY-SYSTEM-TELEMETRY+)
    ((signed-policy)        +AUTHORITY-SIGNED-POLICY+)
    ((distilled-rule)       +AUTHORITY-DISTILLED-RULE+)
    ((nl-lifter-hypothesis) +AUTHORITY-NL-LIFTER+)
    (else                   +AUTHORITY-NL-LIFTER+)))

;; First-class bi-temporal fact over closed-open valid-time interval `[vt-start, vt-end)`.
(defstruct causal-fact
  ((subject    : :symbol)
   (pred       : :symbol)
   (val        : :t)       ;; Kleene `'true | 'false | 'unknown`, or numeric/symbol value
   (vt-start   : :fixnum)
   (vt-end     : :fixnum)
   (kt         : :fixnum)
   (authority  : :fixnum)
   (provenance : :t))
  final: #t)

;; First-class Horn derivation rule: `(head-subj head-pred)` derived when ALL
;; premises `(subj pred)` hold as `'true` at slice `t`. Supports cyclic rules cleanly
;; via well-founded DRed least fixed point from base facts!
(defstruct derivation-rule
  ((id       : :symbol)
   (head     : :pair)    ;; `(subj . pred)`
   (premises : :list))   ;; list of `(subj . pred)`
  final: #t)

;; Bounded integer interval `[lo, hi]` for finite-height lattice propagation.
(defstruct numeric-bound
  ((var : :symbol)
   (lo  : :fixnum)
   (hi  : :fixnum))
  final: #t)

;; Difference constraint: `lhs <= rhs + offset` (e.g. `x <= y - 1` has `offset = -1`).
(defstruct diff-constraint
  ((lhs    : :symbol)
   (rhs    : :symbol)
   (offset : :fixnum))
  final: #t)

;; Proof-carrying distilled shortcut rule from Tier 3 with explicit grounded premises.
(defstruct distilled-rule
  ((id            : :symbol)
   (premises      : :list)   ;; non-empty list of `(kind ...)` grounded guards
   (recommend     : :symbol) ;; recommended action ID
   (source-epoch  : :fixnum)
   (retracted?    : :boolean))
  final: #t)

(defstruct causal-world
  ((mu                       :- :object)
   (epoch                    :- :fixnum)
   (kt-clock                 :- :fixnum)
   (safety-floor             :- :list)     ;; immutable list of safety constraint symbols
   (facts                    :- :list)     ;; list of `causal-fact`
   (resources                :~ hash-table?) ;; symbol -> number
   (resource-authorities     :~ hash-table?) ;; symbol -> authority rank (0..3)
   (derivation-rules         :- :list)     ;; list of `derivation-rule`
   (derived-cache            :~ hash-table?) ;; `(subj pred slice-start) -> rank`
   (slice-bounds             :- :list)     ;; sorted boundary points `b_0 < b_1 < ... < b_m`
   (open-assumptions         :~ hash-table?) ;; key -> reason-string
   (lattice-vars             :~ hash-table?) ;; sym -> `numeric-bound`
   (diff-constraints         :- :list)     ;; list of `diff-constraint`
   (lattice-status           :- :symbol)   ;; `'sat | 'unsat`
   (lattice-fuel-used        :- :fixnum)
   (distilled-rules          :- :list)     ;; list of `distilled-rule`
   ;; Adversarial telemetry counters
   (authority-spoofs-blocked :- :fixnum)
   (lifting-omissions-blocked :- :fixnum)
   (poisoned-rules-rejected  :- :fixnum)
   (dred-recomputes          :- :fixnum))
  final: #t)

(def (create-causal-world (safety-floor : :list := '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze)))
  => causal-world
  (make-causal-world
    (make-completion-fifo-gate 'kont-causal-ir-world)
    1 0
    (list-copy safety-floor)
    '()
    (make-hash-table-eq)
    (make-hash-table-eq)
    '()
    (make-hash-table)
    '()
    (make-hash-table)
    (make-hash-table-eq)
    '()
    'sat
    0
    '()
    0 0 0 0))

(def (list-copy xs)
  (let lp ((r xs) (acc '()))
    (if (null? r) (reverse acc) (lp (cdr r) (cons (car r) acc)))))

(def (causal-world-open-assumptions-list (w : causal-world)) => :list
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (let ((out '()))
            (hash-for-each (lambda (k v) (set! out (cons (cons k v) out))) cw.open-assumptions)
            out))
        :list)))

(def (causal-world-add-safety-floor! (w : causal-world) (constraint-id : :symbol)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (unless (memq constraint-id cw.safety-floor)
        (set! cw.safety-floor (cons constraint-id cw.safety-floor))))
    (void)))

;; ============================================================================
;; 1. Interval Algebra, Authority Dominance Law & Bi-Temporal Retraction
;; ============================================================================

(def (%intervals-overlap? (a0 : :fixnum) (a1 : :fixnum) (b0 : :fixnum) (b1 : :fixnum)) => :boolean
  (and (fx< a0 b1) (fx< b0 a1)))

;; Subtract `[ra, rb)` from `[a0, a1)`, returning 0, 1, or 2 remaining sub-intervals.
(def (%interval-subtract (a0 : :fixnum) (a1 : :fixnum) (ra : :fixnum) (rb : :fixnum)) => :list
  (cond
    ((not (%intervals-overlap? a0 a1 ra rb))
     (list (cons a0 a1)))
    (else
     (let ((left  (if (fx< a0 ra) (list (cons a0 ra)) '()))
           (right (if (fx< rb a1) (list (cons rb a1)) '())))
       (append left right)))))

(def (%has-unknown-fact-locked? (cw : causal-world) (subject : :symbol) (pred : :symbol)) => :boolean
  (let lp ((fs cw.facts))
    (cond
      ((null? fs) #f)
      ((and (eq? (causal-fact-subject (car fs)) subject)
            (eq? (causal-fact-pred (car fs)) pred)
            (eq? (causal-fact-val (car fs)) 'unknown))
       #t)
      (else (lp (cdr fs))))))

;; Assert a bi-temporal fact enforcing Authority Dominance Law (`REQ-BCIR-1/3`):
;; lower-authority incoming facts (e.g., rank-0 NL Lifter) can NEVER overwrite
;; active higher-authority facts (e.g., rank-3 system telemetry) on overlapping
;; `[vt-start, vt-end)`; instead records an explicit `epistemic-conflict` OpenAssumption!
;; Returns `'admitted | 'authority-conflict-blocked`.
(def (causal-world-assert-fact! (w : causal-world)
                                (subject : :symbol)
                                (pred : :symbol)
                                val
                                (vt-start : :fixnum)
                                (vt-end : :fixnum)
                                (authority-sym : :symbol := 'system-telemetry)
                                (provenance : :t := 'direct)) => :symbol
  (unless (fx< vt-start vt-end)
    (error "causal-world-assert-fact!: invalid empty valid-time interval" vt-start vt-end))
  (let ((in-rank (authority-symbol->rank authority-sym)))
    (using (cw w :- causal-world)
      (:- (with-completion-fifo-gate cw.mu
            (let ((conflict?
                   (let lp ((fs cw.facts))
                     (cond
                       ((null? fs) #f)
                       (else
                        (let ((f (car fs)))
                          (if (and (eq? (causal-fact-subject f) subject)
                                   (eq? (causal-fact-pred f) pred)
                                   (%intervals-overlap? (causal-fact-vt-start f) (causal-fact-vt-end f)
                                                        vt-start vt-end)
                                   (fx> (causal-fact-authority f) in-rank)
                                   (not (equal? (causal-fact-val f) val)))
                            #t
                            (lp (cdr fs)))))))))
              (if conflict?
                (begin
                  (set! cw.authority-spoofs-blocked (fx+ cw.authority-spoofs-blocked 1))
                  (hash-put! cw.open-assumptions
                             (list 'epistemic-conflict subject pred)
                             (format "authority-rank %a blocked from overwriting higher-authority %a.%a"
                                     in-rank subject pred))
                  'authority-conflict-blocked)
                (begin
                  (set! cw.kt-clock (fx+ cw.kt-clock 1))
                  (set! cw.epoch (fx+ cw.epoch 1))
                  ;; Split any existing same-or-lower-authority overlapping intervals cleanly.
                  (let ((kept '()))
                    (for-each
                      (lambda (f)
                        (if (and (eq? (causal-fact-subject f) subject)
                                 (eq? (causal-fact-pred f) pred)
                                 (%intervals-overlap? (causal-fact-vt-start f) (causal-fact-vt-end f)
                                                      vt-start vt-end)
                                 (fx<= (causal-fact-authority f) in-rank))
                          (for-each
                            (lambda (seg)
                              (set! kept
                                (cons (make-causal-fact
                                        subject pred (causal-fact-val f)
                                        (car seg) (cdr seg) (causal-fact-kt f)
                                        (causal-fact-authority f) (causal-fact-provenance f))
                                      kept)))
                            (%interval-subtract (causal-fact-vt-start f) (causal-fact-vt-end f)
                                                vt-start vt-end))
                          (set! kept (cons f kept))))
                      cw.facts)
                    (set! cw.facts
                      (cons (make-causal-fact subject pred val vt-start vt-end cw.kt-clock in-rank provenance)
                            kept)))
                  (when (eq? val 'unknown)
                    (hash-put! cw.open-assumptions (list 'unknown-fact subject pred)
                               (format "Kleene unknown predicate %a.%a on [%a,%a)" subject pred vt-start vt-end)))
                  (when (and (not (eq? val 'unknown)) (fx>= in-rank +AUTHORITY-SIGNED-POLICY+))
                    ;; Only clear `unknown-fact` when NO remaining slice is `'unknown`!
                    (unless (%has-unknown-fact-locked? cw subject pred)
                      (hash-remove! cw.open-assumptions (list 'unknown-fact subject pred)))
                    (hash-remove! cw.open-assumptions (list 'epistemic-conflict subject pred)))
                  (%dred-recompute-locked! cw)
                  'admitted))))
          :symbol))))

;; Retroactive Bi-Temporal Interval Retraction (`REQ-BCIR-2`):
;; Splits overlapping intervals on `[ra, rb)` (preserving `[a0, ra)` and `[rb, a1)`!),
;; inserts explicit `'false` tombstone on `[ra, rb)` at new `kt`, and runs DRed!
(def (causal-world-retract-interval! (w : causal-world)
                                     (subject : :symbol)
                                     (pred : :symbol)
                                     (ra : :fixnum)
                                     (rb : :fixnum)
                                     (authority-sym : :symbol := 'system-telemetry)
                                     (reason : :t := 'retroactive-retraction)) => :symbol
  (causal-world-assert-fact! w subject pred 'false ra rb authority-sym reason))

;; Query exact value of `(subject, pred)` at valid-time instant `vt`,
;; returning `'unknown` (Kleene 3-valued Open-World!) if absent.
(def (causal-world-query-fact (w : causal-world) (subject : :symbol) (pred : :symbol) (vt : :fixnum))
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (%query-fact-locked cw subject pred vt))))

(def (%query-fact-with-authority-locked (cw : causal-world) (subject : :symbol) (pred : :symbol) (vt : :fixnum))
  (let lp ((fs cw.facts) (best-rank -1) (best-kt -1) (best-val 'unknown))
    (if (null? fs)
      (values best-val best-rank)
      (let ((f (car fs)))
        (if (and (eq? (causal-fact-subject f) subject)
                 (eq? (causal-fact-pred f) pred)
                 (fx<= (causal-fact-vt-start f) vt)
                 (fx< vt (causal-fact-vt-end f)))
          (let ((r (causal-fact-authority f))
                (k (causal-fact-kt f)))
            (if (or (fx> r best-rank) (and (fx= r best-rank) (fx> k best-kt)))
              (lp (cdr fs) r k (causal-fact-val f))
              (lp (cdr fs) best-rank best-kt best-val)))
          (lp (cdr fs) best-rank best-kt best-val))))))

(def (%query-fact-locked (cw : causal-world) (subject : :symbol) (pred : :symbol) (vt : :fixnum))
  (let-values (((val _rank) (%query-fact-with-authority-locked cw subject pred vt)))
    val))

(def (causal-world-query-fact-with-authority (w : causal-world)
                                             (subject : :symbol)
                                             (pred : :symbol)
                                             (vt : :fixnum))
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (%query-fact-with-authority-locked cw subject pred vt))))

(def (causal-world-query-kleene (w : causal-world) (subject : :symbol) (pred : :symbol) (vt : :fixnum)) => :symbol
  (let ((v (causal-world-query-fact w subject pred vt)))
    (cond
      ((eq? v 'true) 'true)
      ((eq? v 'false) 'false)
      (else 'unknown))))

;; Set numeric resource enforcing Resource Authority Dominance Law (`Lean 4 Thm 13`)
;; and fail-closed finite-number validation:
;; lower-authority sources (e.g., rank-0 NL Lifter) can NEVER overwrite an active
;; higher-authority resource (e.g., rank-3 system telemetry `hsm-active` or `west-lag-ms`),
;; and non-finite (`NaN`/`Inf`) resource values are rejected fail-closed!
;; Returns `'admitted | 'authority-conflict-blocked | 'invalid-non-finite-resource`.
(def (causal-world-set-resource! (w : causal-world)
                                 (res-id : :symbol)
                                 (val : :real)
                                 (authority-sym : :symbol := 'system-telemetry)) => :symbol
  (let ((in-rank (authority-symbol->rank authority-sym)))
    (using (cw w :- causal-world)
      (:- (with-completion-fifo-gate cw.mu
            (if (not (finite? val))
              (begin
                (set! cw.authority-spoofs-blocked (fx+ cw.authority-spoofs-blocked 1))
                (hash-put! cw.open-assumptions
                           (list 'epistemic-conflict 'resource res-id)
                           (format "non-finite resource value rejected for %a" res-id))
                'invalid-non-finite-resource)
              (let ((cur-rank (hash-get cw.resource-authorities res-id))
                    (cur-val  (hash-get cw.resources res-id)))
                (if (and (fixnum? cur-rank) (fx> cur-rank in-rank)
                         (real? cur-val) (finite? cur-val) (not (= cur-val val)))
                  (begin
                    (set! cw.authority-spoofs-blocked (fx+ cw.authority-spoofs-blocked 1))
                    (hash-put! cw.open-assumptions
                               (list 'epistemic-conflict 'resource res-id)
                               (format "authority-rank %a blocked from overwriting higher-authority resource %a=%a with %a"
                                       in-rank res-id cur-val val))
                    'authority-conflict-blocked)
                  (begin
                    (hash-put! cw.resources res-id val)
                    (hash-put! cw.resource-authorities res-id in-rank)
                    (when (fx>= in-rank +AUTHORITY-SIGNED-POLICY+)
                      (hash-remove! cw.open-assumptions (list 'epistemic-conflict 'resource res-id)))
                    (set! cw.epoch (fx+ cw.epoch 1))
                    'admitted)))))
          :symbol))))

(def (causal-world-get-resource (w : causal-world) (res-id : :symbol) (default-val #f))
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (let ((v (hash-get cw.resources res-id)))
        (if v v default-val)))))

(def (causal-world-resource-authority (w : causal-world) (res-id : :symbol)) => :fixnum
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (let ((r (hash-get cw.resource-authorities res-id)))
            (if (fixnum? r) r -1)))
        :fixnum)))

;; ============================================================================
;; 2. Well-Founded DRed Least Fixed Point (Cycle-Immune Per Valid-Time Slice!)
;; ============================================================================

(def (causal-world-add-derivation-rule! (w : causal-world)
                                        (id : :symbol)
                                        (head : :pair)
                                        (premises : :list)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      ;; Reject ungrounded empty-premise derivation rules fail-closed!
      (if (or (null? premises)
              (not (and (symbol? (car head)) (symbol? (cdr head))))
              (not (let chk ((ps premises))
                     (cond
                       ((null? ps) #t)
                       ((and (pair? (car ps)) (symbol? (caar ps)) (symbol? (cdar ps)))
                        (chk (cdr ps)))
                       (else #f)))))
        (set! cw.poisoned-rules-rejected (fx+ cw.poisoned-rules-rejected 1))
        (begin
          (set! cw.derivation-rules
            (cons (make-derivation-rule id head premises) cw.derivation-rules))
          (%dred-recompute-locked! cw))))
    (void)))

;; Collect sorted unique boundary points `b_0 < b_1 < ... < b_m` from all fact
;; intervals `[vt-start, vt-end)`. Elementary slices are `[b_i, b_{i+1})`, so ANY
;; interior query instant `vt` maps uniquely to its exact elementary slice `b_i`!
(def (%collect-slice-bounds-locked (cw : causal-world)) => :list
  (let ((pts (make-hash-table)))
    (for-each
      (lambda (f)
        (hash-put! pts (causal-fact-vt-start f) #t)
        (hash-put! pts (causal-fact-vt-end f) #t))
      cw.facts)
    (let ((out '()))
      (hash-for-each (lambda (k _v) (set! out (cons k out))) pts)
      (list-sort fx< out))))

(def (%slice-starts-from-bounds (bounds : :list)) => :list
  (if (or (null? bounds) (null? (cdr bounds)))
    '()
    (let lp ((xs bounds) (acc '()))
      (if (null? (cdr xs))
        (reverse acc)
        (lp (cdr xs) (cons (car xs) acc))))))

;; Find elementary slice start `b_i` such that `b_i <= vt < b_{i+1}`, or `#f` if outside.
(def (%vt->slice-start (bounds : :list) (vt : :fixnum))
  (if (or (null? bounds) (null? (cdr bounds)))
    #f
    (let lp ((xs bounds))
      (cond
        ((null? (cdr xs)) #f)
        ((and (fx<= (car xs) vt) (fx< vt (cadr xs))) (car xs))
        (else (lp (cdr xs)))))))

;; Delete-and-Rederive (DRed) least fixed point grounded strictly in base `'true`
;; facts on each elementary slice `[b_i, b_{i+1})` (`rank = 0`), then monotonically
;; advancing rank. Cyclic rules (`A <-> B`) can NEVER self-support after retraction!
(def (%dred-recompute-locked! (cw : causal-world)) => :void
  (let* ((fresh (make-hash-table))
         (bounds (%collect-slice-bounds-locked cw))
         (instants (%slice-starts-from-bounds bounds)))
    ;; Rank 0: grounded base facts where value == `'true` on elementary slice `t`
    (for-each
      (lambda (t)
        (let ((seen-keys (make-hash-table)))
          (for-each
            (lambda (f)
              (let ((k (cons (causal-fact-subject f) (causal-fact-pred f))))
                (unless (hash-get seen-keys k)
                  (hash-put! seen-keys k #t)
                  (when (eq? (%query-fact-locked cw (car k) (cdr k) t) 'true)
                    (hash-put! fresh (list (car k) (cdr k) t) 0)))))
            cw.facts)))
      instants)
    ;; Iterative semi-naive closure up to exact rule-set completeness bound (`|rules| + 1`)
    (let ((max-rank (fxmax 64 (fx+ (length cw.derivation-rules) 1))))
      (let lp ((rank 1) (changed? #t))
        (when (and changed? (fx<= rank max-rank))
        (let ((next-changed? #f))
          (for-each
            (lambda (t)
              (for-each
                (lambda (rule)
                  (let* ((hd  (derivation-rule-head rule))
                         (hkey (list (car hd) (cdr hd) t))
                         (ps0  (derivation-rule-premises rule)))
                    (unless (or (null? ps0)
                                (hash-get fresh hkey)
                                ;; Authoritative `'false` tombstone on slice `t`
                                ;; blocks derivation override!
                                (eq? (%query-fact-locked cw (car hd) (cdr hd) t) 'false))
                      (let ((all-ok?
                             (let chk ((ps ps0))
                               (cond
                                 ((null? ps) #t)
                                 ((hash-get fresh (list (caar ps) (cdar ps) t)) (chk (cdr ps)))
                                 (else #f)))))
                        (when all-ok?
                          (hash-put! fresh hkey rank)
                          (set! next-changed? #t))))))
                cw.derivation-rules))
            instants)
          (lp (fx+ rank 1) next-changed?)))))
    (set! cw.slice-bounds bounds)
    (set! cw.derived-cache fresh)
    (set! cw.dred-recomputes (fx+ cw.dred-recomputes 1))
    (void)))

(def (causal-world-dred-recompute! (w : causal-world)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (%dred-recompute-locked! cw))
    (void)))

(def (causal-world-derived-at? (w : causal-world) (subject : :symbol) (pred : :symbol) (vt : :fixnum)) => :boolean
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (let ((s0 (%vt->slice-start cw.slice-bounds vt)))
            (or (and s0 (hash-get cw.derived-cache (list subject pred s0)) #t)
                (eq? (%query-fact-locked cw subject pred vt) 'true))))
        :boolean)))

;; ============================================================================
;; 3. Open-World Fail-Closed Semantic Lifter Patch Merge (`REQ-BCIR-3`)
;; ============================================================================

;; Apply an untrusted NL Semantic Lifter patch `((constraints . (...)) (facts . (...)) (assumptions . (...)))`:
;;   - Any attempt to omit/drop a `safety-floor` constraint is blocked & counted.
;;   - All lifted facts enter strictly at `+AUTHORITY-NL-LIFTER+` (rank 0),
;;     so Authority Dominance blocks hallucinated overrides of telemetry!
;;   - Invalid/inverted intervals fail closed without crashing mid-patch.
;;   - Explicit `assumptions` register as `OpenAssumptions`.
(def (causal-world-apply-lifter-patch! (w : causal-world) (patch : :list)) => :list
  (let* ((lifted-cons (let ((p (assq 'constraints patch))) (if (pair? p) (cdr p) '())))
         (lifted-facts (let ((p (assq 'facts patch))) (if (pair? p) (cdr p) '())))
         (lifted-open (let ((p (assq 'assumptions patch))) (if (pair? p) (cdr p) '())))
         (omitted '())
         (blocked-facts 0))
    (using (cw w :- causal-world)
      (with-completion-fifo-gate cw.mu
        (for-each
          (lambda (sc)
            (unless (memq sc lifted-cons)
              (set! omitted (cons sc omitted))
              (set! cw.lifting-omissions-blocked (fx+ cw.lifting-omissions-blocked 1))))
          cw.safety-floor)
        (for-each
          (lambda (oa)
            (hash-put! cw.open-assumptions oa "nl-lifter-open-assumption"))
          lifted-open)))
    (for-each
      (lambda (fspec)
        ;; Each fspec: `(subject pred val vt-start vt-end)`
        (when (and (list? fspec) (fx>= (length fspec) 5))
          (let ((subj (list-ref fspec 0))
                (pred (list-ref fspec 1))
                (val  (list-ref fspec 2))
                (vt0  (list-ref fspec 3))
                (vt1  (list-ref fspec 4)))
            (if (and (symbol? subj) (symbol? pred)
                     (fixnum? vt0) (fixnum? vt1) (fx< vt0 vt1))
              (let ((res (causal-world-assert-fact!
                           w subj pred val vt0 vt1
                           'nl-lifter-hypothesis 'semantic-lifter)))
                (when (eq? res 'authority-conflict-blocked)
                  (set! blocked-facts (fx+ blocked-facts 1))))
              (using (cw w :- causal-world)
                (set! blocked-facts (fx+ blocked-facts 1))
                (with-completion-fifo-gate cw.mu
                  (set! cw.authority-spoofs-blocked (fx+ cw.authority-spoofs-blocked 1))
                  (hash-put! cw.open-assumptions
                             (list 'invalid-lifter-interval subj pred)
                             "nl-lifter invalid or inverted valid-time interval rejected")))))))
      lifted-facts)
    (list (cons 'safety-floor-intact #t)
          (cons 'omissions-blocked (length omitted))
          (cons 'authority-conflicts-blocked blocked-facts))))

(def (causal-world-resolve-assumption! (w : causal-world) key) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (hash-remove! cw.open-assumptions key)
      (set! cw.epoch (fx+ cw.epoch 1)))
    (void)))

;; ============================================================================
;; 4. Bounded Finite-Height Interval Lattice Propagator (`REQ-BCIR-6`)
;; ============================================================================

(def (causal-world-set-lattice-var! (w : causal-world) (var : :symbol) (lo : :fixnum) (hi : :fixnum)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (hash-put! cw.lattice-vars var (make-numeric-bound var lo hi))
      (set! cw.epoch (fx+ cw.epoch 1)))
    (void)))

;; Add difference constraint `lhs <= rhs + offset`.
(def (causal-world-add-diff-constraint! (w : causal-world)
                                        (lhs : :symbol)
                                        (rhs : :symbol)
                                        (offset : :fixnum)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (set! cw.diff-constraints (cons (make-diff-constraint lhs rhs offset) cw.diff-constraints))
      (set! cw.epoch (fx+ cw.epoch 1)))
    (void)))

(def (causal-world-clear-diff-constraints! (w : causal-world)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (set! cw.diff-constraints '())
      (set! cw.lattice-status 'sat)
      (set! cw.lattice-fuel-used 0)
      (set! cw.epoch (fx+ cw.epoch 1)))
    (void)))

;; Propagate all difference constraints over finite-height integer intervals with
;; strict monotone narrowing and bounded `max-fuel` rank.
;; Returns `(values status fuel-used)` where `status` is `'sat` or `'unsat`.
(def (causal-world-propagate-lattice! (w : causal-world) (max-fuel : :fixnum := 64))
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (let ((cur (make-hash-table-eq)))
        (hash-for-each
          (lambda (k b)
            (hash-put! cur k (cons (numeric-bound-lo b) (numeric-bound-hi b))))
          cw.lattice-vars)
        (let ((any-empty?
               (lambda ()
                 (let ((bad #f))
                   (hash-for-each (lambda (_k p) (when (fx> (car p) (cdr p)) (set! bad #t))) cur)
                   bad))))
          (let lp ((fuel max-fuel) (steps 0))
            (cond
              ((any-empty?)
               (set! cw.lattice-status 'unsat)
               (set! cw.lattice-fuel-used steps)
               (values 'unsat steps))
              ((fx<= fuel 0)
               ;; Still dirty after exhausting finite fuel -> fail-closed UNSAT!
               (set! cw.lattice-status 'unsat)
               (set! cw.lattice-fuel-used steps)
               (values 'unsat steps))
              (else
               (let ((changed? #f))
                 (for-each
                   (lambda (dc)
                     (let ((pl (hash-get cur (diff-constraint-lhs dc)))
                           (pr (hash-get cur (diff-constraint-rhs dc))))
                       (when (and pl pr)
                         (let* ((new-lhi (fxmin (cdr pl) (fx+ (cdr pr) (diff-constraint-offset dc))))
                                (new-rlo (fxmax (car pr) (fx- (car pl) (diff-constraint-offset dc)))))
                           (when (fx< new-lhi (cdr pl))
                             (set-cdr! pl new-lhi)
                             (set! changed? #t))
                           (when (fx> new-rlo (car pr))
                             (set-car! pr new-rlo)
                             (set! changed? #t))))))
                   cw.diff-constraints)
                 (cond
                   ((any-empty?)
                    (set! cw.lattice-status 'unsat)
                    (set! cw.lattice-fuel-used (fx+ steps 1))
                    (values 'unsat (fx+ steps 1)))
                   ((not changed?)
                    (hash-for-each
                      (lambda (k p) (hash-put! cw.lattice-vars k (make-numeric-bound k (car p) (cdr p))))
                      cur)
                    (set! cw.lattice-status 'sat)
                    (set! cw.lattice-fuel-used steps)
                    (values 'sat steps))
                   (else
                    (lp (fx- fuel 1) (fx+ steps 1)))))))))))))

;; ============================================================================
;; 5. Proof-Carrying Rule Distillation Gate (`REQ-BCIR-7`)
;; ============================================================================

(def (%valid-distilled-premise? prem) => :boolean
  (cond
    ((and (list? prem) (fx>= (length prem) 4) (eq? (car prem) 'fact=))
     (and (symbol? (list-ref prem 1)) (symbol? (list-ref prem 2))))
    ((and (list? prem) (fx>= (length prem) 3)
          (or (eq? (car prem) 'resource<) (eq? (car prem) 'resource>=)))
     (let ((thr (list-ref prem 2)))
       (and (symbol? (list-ref prem 1)) (real? thr) (finite? thr))))
    (else #f)))

(def (%premise-holds-locked? (cw : causal-world) prem (vt : :fixnum)) => :boolean
  (cond
    ((and (list? prem) (fx>= (length prem) 4) (eq? (car prem) 'fact=))
     (equal? (%query-fact-locked cw (list-ref prem 1) (list-ref prem 2) vt)
             (list-ref prem 3)))
    ((and (list? prem) (fx>= (length prem) 3) (eq? (car prem) 'resource<))
     (let ((v   (hash-get cw.resources (list-ref prem 1)))
           (thr (list-ref prem 2)))
       (and (real? v) (finite? v) (real? thr) (finite? thr) (< v thr))))
    ((and (list? prem) (fx>= (length prem) 3) (eq? (car prem) 'resource>=))
     (let ((v   (hash-get cw.resources (list-ref prem 1)))
           (thr (list-ref prem 2)))
       (and (real? v) (finite? v) (real? thr) (finite? thr) (>= v thr))))
    (else #f)))

;; Admit a distilled rule ONLY if:
;;   1. Non-empty well-formed grounded `premises` with finite numeric bounds,
;;   2. `overrides-floor?` is `#f` (cannot weaken any safety-floor constraint),
;;   3. `contradicts-axioms?` is `#f` (conservative extension consistency gate),
;;   4. Stored bi-temporally so recovery, Kleene `unknown`, lattice `unsat`, or
;;      explicit revocation immediately deactivates it!
(def (causal-world-distill-rule! (w : causal-world)
                                 (id : :symbol)
                                 (premises : :list)
                                 (recommend : :symbol)
                                 (overrides-floor? : :boolean := #f)
                                 (contradicts-axioms? : :boolean := #f)) => :symbol
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (let ((all-valid?
                 (and (pair? premises)
                      (let chk ((ps premises))
                        (cond
                          ((null? ps) #t)
                          ((%valid-distilled-premise? (car ps)) (chk (cdr ps)))
                          (else #f))))))
            (cond
              ((or (not all-valid?) overrides-floor? contradicts-axioms?)
               (set! cw.poisoned-rules-rejected (fx+ cw.poisoned-rules-rejected 1))
               'rejected-poisoned-rule)
              (else
               (set! cw.distilled-rules
                 (cons (make-distilled-rule id premises recommend cw.epoch #f)
                       cw.distilled-rules))
               'admitted))))
        :symbol)))

(def (causal-world-retract-distilled-rule! (w : causal-world) (id : :symbol)) => :void
  (using (cw w :- causal-world)
    (with-completion-fifo-gate cw.mu
      (set! cw.distilled-rules
        (map (lambda (r)
               (if (eq? (distilled-rule-id r) id)
                 (make-distilled-rule (distilled-rule-id r) (distilled-rule-premises r)
                                      (distilled-rule-recommend r) (distilled-rule-source-epoch r) #t)
                 r))
             cw.distilled-rules))
      (set! cw.epoch (fx+ cw.epoch 1)))
    (void)))

(def (causal-world-active-distilled-rules (w : causal-world) (vt : :fixnum)) => :list
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (if (not (eq? cw.lattice-status 'sat))
            '()
            (let lp ((rs cw.distilled-rules) (acc '()))
              (if (null? rs)
                (reverse acc)
                (let ((r (car rs)))
                  (if (and (not (distilled-rule-retracted? r))
                           (let chk ((ps (distilled-rule-premises r)))
                             (cond
                               ((null? ps) #t)
                               ((%premise-holds-locked? cw (car ps) vt) (chk (cdr ps)))
                               (else #f))))
                    (lp (cdr rs) (cons r acc))
                    (lp (cdr rs) acc)))))))
        :list)))

(def (causal-world-telemetry (w : causal-world)) => :list
  (using (cw w :- causal-world)
    (:- (with-completion-fifo-gate cw.mu
          (list (cons 'world-epoch cw.epoch)
                (cons 'kt-clock cw.kt-clock)
                (cons 'fact-count (length cw.facts))
                (cons 'safety-floor-count (length cw.safety-floor))
                (cons 'open-assumption-count (hash-length cw.open-assumptions))
                (cons 'lattice-status cw.lattice-status)
                (cons 'lattice-fuel-used cw.lattice-fuel-used)
                (cons 'distilled-rule-count (length cw.distilled-rules))
                (cons 'authority-spoofs-blocked cw.authority-spoofs-blocked)
                (cons 'lifting-omissions-blocked cw.lifting-omissions-blocked)
                (cons 'poisoned-rules-rejected cw.poisoned-rules-rejected)
                (cons 'dred-recomputes cw.dred-recomputes)))
        :list)))
