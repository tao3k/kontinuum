;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Evidence-Backed Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer
;;; (`reasoning/evolution/features/optimizer/silicon-law-transfer.ss`).
;;;
;;; Eliminates cross-operator cold-start amnesia on shared silicon backends
;;; (e.g. Apple Silicon Metal 3, Ascend 910C) WITHOUT admitting unsafe memory
;;; recall or blind promotion bypasses (`EfficiencyCeilingHaltingSafety.lean`
;;; Attacks 9a/9b/9c & Theorem 18):
;;;   - Harvests ONLY Rank-3 machine-verified, `evidence-store` SHA-256 sealed
;;;     factor laws `(backend, axis-name, axis-value, gain-ratio, min-err, jitter)`.
;;;   - Enforces 5 fail-closed admission gates before projecting a candidate prior:
;;;       1. `evidence-rank >= 3` and non-empty SHA-256 `evidence-seal-digest`,
;;;       2. Exact silicon backend identity (`law.backend == target.backend`),
;;;       3. Rate-Distortion envelope compatibility (`law.observed-max-abs-err <= target.max-abs-err-budget`),
;;;       4. Tail-jitter envelope compatibility (`law.observed-tail-jitter-ratio <= target.max-tail-jitter-ratio`),
;;;       5. Target axis domain membership, non-triviality (`val != cur`), and non-taboo.
;;;   - NEVER mutates `opt-session-incumbent-config` directly: projects ONLY
;;;     `'silicon-law-transfer` `causal-frontier-move` candidates that MUST pass
;;;     live empirical evaluation (`opt-step!`) + Feasibility-First N-Bound Pareto!
;;;
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` or `kernel/*`
;;; imports, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .ref object?)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        "types.ss"
        "causal-context.ss")

(export
  (struct-out silicon-law-record)
  (struct-out silicon-law-registry)
  create-silicon-law-registry
  silicon-law-registry-add!
  silicon-law-registry-revoke-source-config!
  silicon-law-registry-source-revoked?
  silicon-law-registry-laws
  silicon-law-registry-harvest-session!
  silicon-law-admissible-for-target?
  silicon-law-project-transfer-moves
  silicon-law-augment-frontier
  silicon-law-registry-telemetry
  silicon-law-transfer-sealed?)

(defstruct silicon-law-record
  ((law-id                     : :string)
   (source-operator            : :symbol)
   (backend                    : :symbol)
   (axis-name                  : :symbol)
   (axis-kind                  : :symbol)
   (axis-value                 : :t)
   (gain-ratio                 : :flonum)
   (observed-max-abs-err       : :flonum)
   (observed-tail-jitter-ratio : :flonum)
   (evidence-rank              : :fixnum)
   (evidence-seal-digest       : :string)
   (source-config-digest       : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#silicon-law-record)

(defstruct silicon-law-registry
  ((laws-ht             :~ hash-table?) ;; "backend|axis|val" -> silicon-law-record
   (revoked-sources-ht  :~ hash-table?) ;; "backend|source-cfg-digest" -> #t
   (mx                  :- :object)
   (harvested-count     : :fixnum)
   (admitted-count      : :fixnum)
   (revoked-count       : :fixnum)
   (vetoed-rank-count   : :fixnum)
   (vetoed-backend-count : :fixnum)
   (vetoed-rd-count     : :fixnum)
   (vetoed-jitter-count : :fixnum)
   (vetoed-domain-count : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#silicon-law-registry)

(def (%sl-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%sl-law-key (backend : :symbol) (axis-name : :symbol) axis-val) => :string
  (string-append (symbol->string backend) "|"
                 (symbol->string axis-name) "|"
                 (%sl-sexpr->str axis-val)))

(def (%sl-source-rev-key (backend : :symbol) (cdig : :string)) => :string
  (string-append (symbol->string backend) "|" cdig))

(def (%sl-find-axis (axes : :list) (nm : :symbol))
  (let lp ((xs axes))
    (cond ((null? xs) #f)
          ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
          (else (lp (cdr xs))))))

(def (%sl-find-attr (attrs : :list) (nm : :symbol))
  (let lp ((xs attrs))
    (cond ((null? xs) #f)
          ((eq? (OperatorFactorAttribution-factor-name (car xs)) nm) (car xs))
          (else (lp (cdr xs))))))

(def (%sl-report-passing? (rep : OperatorEvalReport)) => :boolean
  (let ((lat (OperatorEvalReport-latency-us rep)))
    (if (and (OperatorEvalReport-compile-ok? rep)
             (OperatorEvalReport-audit-ok? rep)
             (OperatorEvalReport-parity-ok? rep)
             (fx= (OperatorEvalReport-nan-inf-count rep) 0)
             (real? lat) (finite? lat)
             (fl> (exact->inexact lat) 0.0))
      #t #f)))

(def (%sl-report-jitter (rep : OperatorEvalReport)) => :flonum
  (let* ((p50  (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us rep))))
         (tail (exact->inexact (OperatorEvalReport-tail-latency-us rep)))
         (p99  (if (fl> tail 0.0) (flmax p50 tail) p50)))
    (fl/ p99 p50)))

;; Joint Source-Spec RD + Tail-Jitter Envelope Gate (Theorem 54):
;; Rejects harvesting trials that breach the active source spec's RD or tail-jitter budget.
(def (%sl-report-spec-admissible? (rep : OperatorEvalReport) spec) => :boolean
  (let* ((rd-bud (exact->inexact (.@ spec max-abs-err-budget)))
         (max-jr (exact->inexact (.@ spec max-tail-jitter-ratio)))
         (obs-err (exact->inexact (OperatorEvalReport-max-abs-err rep)))
         (obs-jr  (%sl-report-jitter rep)))
    (if (and (%sl-report-passing? rep)
             (fl<= obs-err rd-bud)
             (or (fl<= max-jr 1.0) (fl<= obs-jr max-jr)))
      #t #f)))

;; Strict Pareto-Priority Comparator for Single-Axis Transfer Fallbacks (Theorem 54):
;; `(gain-ratio DESC, tail-jitter-ratio ASC, max-abs-err ASC)`.
(def (%sl-law-beats? (a : silicon-law-record) (b : silicon-law-record)) => :boolean
  (let ((ga (silicon-law-record-gain-ratio a))
        (gb (silicon-law-record-gain-ratio b))
        (ja (silicon-law-record-observed-tail-jitter-ratio a))
        (jb (silicon-law-record-observed-tail-jitter-ratio b))
        (ea (silicon-law-record-observed-max-abs-err a))
        (eb (silicon-law-record-observed-max-abs-err b)))
    (if (or (fl> ga gb)
            (and (fl= ga gb) (fl< ja jb))
            (and (fl= ga gb) (fl= ja jb) (fl< ea eb)))
      #t #f)))

(def (%sl-sort-laws (laws : :list)) => :list
  (let lp ((xs laws) (sorted '()))
    (if (null? xs)
      sorted
      (let ((cur (car xs)))
        (lp (cdr xs)
            (let ins ((ys sorted) (acc '()))
              (cond
                ((null? ys) (reverse (cons cur acc)))
                ((%sl-law-beats? cur (car ys))
                 (append (reverse acc) (cons cur ys)))
                (else (ins (cdr ys) (cons (car ys) acc))))))))))

;; Extract verified Rank-3 SHA-256 evidence seal digest for an exact trial config
;; from `causal-lineage-session-estore` (fail-closed: returns `#f` unless taint-clean,
;; 0-ULP/parity clean, and backed by a non-empty SHA-256 digest).
(def (%sl-extract-seal-digest es (cfg : :list))
  (let* ((qdig  (causal-opt-cfg-fp60 cfg))
         (cdig  (causal-opt-cfg-digest cfg))
         (entry (evidence-store-get es qdig cdig)))
    (and (evidence-entry? entry)
         (evidence-entry-taint-clean? entry)
         (evidence-entry-from-0ulp? entry)
         (let ((cd (evidence-entry-calibration-digest entry))
               (mc (evidence-entry-memory-candidate entry)))
           (cond
             ((and (string? cd) (fx> (string-length cd) 0)) cd)
             ((object? mc)
              (let ((pd (.ref mc 'payload-digest)))
                (and (string? pd) (fx> (string-length pd) 0) pd)))
             (else #f))))))

(def (create-silicon-law-registry) => silicon-law-registry
  (make-silicon-law-registry
    (make-hash-table)
    (make-hash-table)
    (make-completion-fifo-gate 'kont-silicon-law-registry)
    0 0 0 0 0 0 0 0))

;; Evidence-Rank Monotone 4D Pareto Dominance for Multi-Witness Silicon Law Buckets
;; (`EfficiencyCeilingHaltingSafety.lean` Thm 25 & `MultiEpochAndQuarantineSafety.lean` Thm 47):
;; `a` dominates `b` iff `a` is AT LEAST as trustworthy (`sealed(b) -> sealed(a)` and
;; `rank(a) >= rank(b)`) AND no worse on RD error, tail jitter, and speedup — so an
;; unsealed / low-rank poison law with fake high gain can NEVER erase a Rank-3 SHA-256 law!
(def (%sl-law-sealed? (w : silicon-law-record)) => :boolean
  (let ((dig (silicon-law-record-evidence-seal-digest w)))
    (if (and (fx>= (silicon-law-record-evidence-rank w) 3)
             (string? dig)
             (fx> (string-length dig) 0))
      #t #f)))

(def (%sl-law-pareto-dominates? (a : silicon-law-record) (b : silicon-law-record)) => :boolean
  (if (and (or (not (%sl-law-sealed? b)) (%sl-law-sealed? a))
           (fx>= (silicon-law-record-evidence-rank a)
                 (silicon-law-record-evidence-rank b))
           (fl<= (silicon-law-record-observed-max-abs-err a)
                 (silicon-law-record-observed-max-abs-err b))
           (fl<= (silicon-law-record-observed-tail-jitter-ratio a)
                 (silicon-law-record-observed-tail-jitter-ratio b))
           (fl>= (silicon-law-record-gain-ratio a)
                 (silicon-law-record-gain-ratio b)))
    #t #f))

;; Insert a `silicon-law-record` into its 3D Pareto-undominated bucket:
;; rejects `law` ONLY if already 3D-Pareto-dominated by an existing witness;
;; otherwise prunes witnesses strictly dominated by `law` and retains all
;; mutually non-dominated witnesses across `(min err, min jitter, max gain)`.
(def (silicon-law-registry-add! (reg : silicon-law-registry) (law : silicon-law-record)) => :boolean
  (using (r reg :- silicon-law-registry)
    (with-completion-fifo-gate r.mx
      (let ((rk (%sl-source-rev-key (silicon-law-record-backend law)
                                    (silicon-law-record-source-config-digest law))))
        (if (hash-key? r.revoked-sources-ht rk)
          #f
          (let* ((k      (%sl-law-key (silicon-law-record-backend law)
                                      (silicon-law-record-axis-name law)
                                      (silicon-law-record-axis-value law)))
                 (bucket (or (hash-get r.laws-ht k) '()))
                 (dom?   (let lp ((xs bucket))
                           (and (pair? xs)
                                (or (%sl-law-pareto-dominates? (car xs) law)
                                    (lp (cdr xs)))))))
            (if dom?
              #f
              (let ((kept (let lp ((xs bucket) (acc '()))
                            (if (null? xs)
                              (reverse acc)
                              (lp (cdr xs)
                                  (if (%sl-law-pareto-dominates? law (car xs))
                                    acc
                                    (cons (car xs) acc)))))))
                (hash-put! r.laws-ht k (cons law kept))
                (set! r.harvested-count (fx+ r.harvested-count 1))
                #t))))))))

;; Provenance-Isolated Monotonic Quarantine Law Revocation
;; (`MultiEpochAndQuarantineSafety.lean` Theorem 48):
;; Permanently revokes `(backend, source-config-digest)` and prunes ONLY
;; matching witnesses while preserving independent clean-config / foreign-backend laws.
(def (silicon-law-registry-revoke-source-config!
       (reg : silicon-law-registry)
       (backend : :symbol)
       (cfg : :list)) => :fixnum
  (let* ((cdig (causal-opt-cfg-digest cfg))
         (rk   (%sl-source-rev-key backend cdig)))
    (using (r reg :- silicon-law-registry)
      (with-completion-fifo-gate r.mx
        (hash-put! r.revoked-sources-ht rk #t)
        (let ((pruned 0)
              (keys   (hash-keys r.laws-ht)))
          (for-each
            (lambda (k)
              (let* ((bucket (or (hash-get r.laws-ht k) '()))
                     (kept   (let lp ((xs bucket) (acc '()))
                               (if (null? xs)
                                 (reverse acc)
                                 (let ((w (car xs)))
                                   (if (and (eq? (silicon-law-record-backend w) backend)
                                            (string=? (silicon-law-record-source-config-digest w) cdig))
                                     (begin
                                       (set! pruned (fx+ pruned 1))
                                       (lp (cdr xs) acc))
                                     (lp (cdr xs) (cons w acc))))))))
                (if (null? kept)
                  (hash-remove! r.laws-ht k)
                  (hash-put! r.laws-ht k kept))))
            keys)
          (set! r.revoked-count (fx+ r.revoked-count pruned))
          pruned)))))

(def (silicon-law-registry-source-revoked?
       (reg : silicon-law-registry)
       (backend : :symbol)
       (cfg : :list)) => :boolean
  (let ((rk (%sl-source-rev-key backend (causal-opt-cfg-digest cfg))))
    (using (r reg :- silicon-law-registry)
      (with-completion-fifo-gate r.mx
        (if (hash-key? r.revoked-sources-ht rk) #t #f)))))

(def (silicon-law-registry-laws (reg : silicon-law-registry)) => :list
  (using (r reg :- silicon-law-registry)
    (with-completion-fifo-gate r.mx
      (let lp ((bs (hash-values r.laws-ht)) (acc '()))
        (if (null? bs)
          (reverse acc)
          (let lp2 ((xs (car bs)) (a acc))
            (if (null? xs)
              (lp (cdr bs) a)
              (lp2 (cdr xs) (cons (car xs) a)))))))))

;; Harvest Rank-3 evidence-sealed hardware laws across ALL passing, improving
;; trials in an `opt-session` (Pareto-Stratified All-Sealed-Trial Harvesting,
;; `EfficiencyCeilingHaltingSafety.lean` Theorem 20):
;;   1. Every harvested law is backed by an individual passing trial `r` (`lat < base / 1.01`)
;;      with its OWN verified Rank-3 SHA-256 `evidence-entry` in `causal-lineage-session-estore`,
;;   2. Stamped with THAT exact trial's measured `max-abs-err` and `tail-jitter-ratio`
;;      (ZERO error stripping/fabrication — while preserving earlier lossless FP32
;;      structural witnesses even if a later incumbent ascends to lossy coding!),
;;   3. Only non-default axes whose factor attribution verdict is NOT `'taboo-regression`.
;; Returns number of laws harvested/upgraded.
(def (silicon-law-registry-harvest-session!
       (reg : silicon-law-registry)
       (sess : opt-session)) => :fixnum
  (let* ((spec     (opt-session-spec sess))
         (op-sym   (.@ spec operator-name))
         (bk-sym   (.@ spec backend))
         (axes     (.@ spec factor-axes))
         (base-rep (opt-session-baseline-report sess))
         (inc-rep  (opt-session-incumbent-report sess))
         (lsess    (opt-session-lineage-session sess))
         (base-us  (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us base-rep)))))
    (if (not (causal-lineage-session? lsess))
      0
      (let* ((es      (causal-lineage-session-estore lsess))
             (reports (opt-session-eval-reports-rev sess))
             (attrs   (diagnose-operator-factors spec inc-rep reports))
             (added   0))
        (for-each
          (lambda (r)
            (when (and (OperatorEvalReport? r) (%sl-report-spec-admissible? r spec))
              (let* ((r-us (flmax 1e-6 (exact->inexact (OperatorEvalReport-latency-us r))))
                     (gain (fl/ base-us r-us)))
                (when (fl> gain 1.01)
                  (let* ((rcfg     (operator-config-merge axes (OperatorEvalReport-config-alist r) '()))
                         (seal-dig (and (not (causal-opt-hw-quarantined? sess rcfg))
                                        (%sl-extract-seal-digest es rcfg))))
                    (when (and (string? seal-dig) (fx> (string-length seal-dig) 0))
                      (let ((cdig    (causal-opt-cfg-digest rcfg))
                            (obs-err (exact->inexact (OperatorEvalReport-max-abs-err r)))
                            (obs-jr  (%sl-report-jitter r)))
                        (for-each
                          (lambda (ax)
                            (let* ((nm   (OperatorFactorAxis-name ax))
                                   (kind (OperatorFactorAxis-kind ax))
                                   (defv (OperatorFactorAxis-default-value ax))
                                   (val  (operator-config-ref rcfg nm defv))
                                   (attr (%sl-find-attr attrs nm))
                                   (verd (and attr (OperatorFactorAttribution-verdict attr))))
                              (when (and (not (equal? val defv))
                                         (not (eq? verd 'taboo-regression)))
                                (let* ((lid (string-append "LAW:" (symbol->string bk-sym) ":"
                                                           (symbol->string nm) "=" (%sl-sexpr->str val)))
                                       (law (make-silicon-law-record
                                              lid op-sym bk-sym nm kind val
                                              gain obs-err obs-jr 3 seal-dig cdig)))
                                  (when (silicon-law-registry-add! reg law)
                                    (set! added (fx+ added 1)))))))
                          axes))))))))
          reports)
        added))))

;; 5-Gate Fail-Closed Transfer Admission Predicate (Lean Theorem 18):
;; Returns `(values admissible? reason-sym)`.
(def (silicon-law-admissible-for-target?
       (law : silicon-law-record)
       target-spec
       (target-sess : opt-session))
  (let* ((t-bk     (.@ target-spec backend))
         (t-axes   (.@ target-spec factor-axes))
         (t-rd     (exact->inexact (.@ target-spec max-abs-err-budget)))
         (t-jr     (exact->inexact (.@ target-spec max-tail-jitter-ratio)))
         (t-inc    (opt-session-incumbent-config target-sess))
         (ax-nm    (silicon-law-record-axis-name law))
         (ax-val   (silicon-law-record-axis-value law))
         (seal-dig (silicon-law-record-evidence-seal-digest law))
         (ax       (%sl-find-axis t-axes ax-nm)))
    (cond
      ;; Gate 1: Machine-verified Rank-3 SHA-256 Evidence Seal required!
      ((or (fx< (silicon-law-record-evidence-rank law) 3)
           (not (string? seal-dig))
           (fx= (string-length seal-dig) 0))
       (values #f 'veto-unsealed-low-rank))
      ;; Gate 2: Exact silicon backend match (blocks Ascend <-> Metal contamination!)
      ((not (eq? (silicon-law-record-backend law) t-bk))
       (values #f 'veto-backend-mismatch))
      ;; Gate 3: Rate-Distortion envelope compatibility (blocks q4 -> StrictRd!)
      ((fl> (silicon-law-record-observed-max-abs-err law) t-rd)
       (values #f 'veto-rd-budget-exceeded))
      ;; Gate 4: Tail-jitter envelope compatibility
      ((and (fl> t-jr 1.0)
            (fl> (silicon-law-record-observed-tail-jitter-ratio law) t-jr))
       (values #f 'veto-tail-jitter-exceeded))
      ;; Gate 5: Target axis domain membership, non-triviality & non-taboo
      ((or (not ax)
           (not (member ax-val (OperatorFactorAxis-domain ax)))
           (equal? ax-val (operator-config-ref t-inc ax-nm (OperatorFactorAxis-default-value ax)))
           (causal-opt-axis-taboo? target-sess ax-nm ax-val))
       (values #f 'veto-domain-or-taboo))
      (else
       (values #t 'admitted-candidate-prior)))))

(def (%sl-record-veto! (reg : silicon-law-registry) (rsn : :symbol)) => :void
  (using (r reg :- silicon-law-registry)
    (with-completion-fifo-gate r.mx
      (case rsn
        ((veto-unsealed-low-rank)   (set! r.vetoed-rank-count (fx+ r.vetoed-rank-count 1)))
        ((veto-backend-mismatch)    (set! r.vetoed-backend-count (fx+ r.vetoed-backend-count 1)))
        ((veto-rd-budget-exceeded)  (set! r.vetoed-rd-count (fx+ r.vetoed-rd-count 1)))
        ((veto-tail-jitter-exceeded) (set! r.vetoed-jitter-count (fx+ r.vetoed-jitter-count 1)))
        (else                       (set! r.vetoed-domain-count (fx+ r.vetoed-domain-count 1))))))
  (void))

;; Project admissible Rank-3 Silicon Laws as `'silicon-law-transfer` candidate moves
;; (composite prior first, then single-axis fallbacks). NEVER bypasses `opt-step!`!
(def (silicon-law-project-transfer-moves
       (reg : silicon-law-registry)
       (sess : opt-session)
       (max-transfer-moves : :fixnum := 3)) => :list
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (opt-session-incumbent-config sess))
         (laws    (silicon-law-registry-laws reg))
         (best-by-axis (make-hash-table-eq)))
    (for-each
      (lambda (law)
        (let-values (((ok? rsn) (silicon-law-admissible-for-target? law spec sess)))
          (if (not ok?)
            (%sl-record-veto! reg rsn)
            (let* ((nm   (silicon-law-record-axis-name law))
                   (prev (hash-get best-by-axis nm)))
              (when (or (not prev)
                        (fl> (silicon-law-record-gain-ratio law)
                             (silicon-law-record-gain-ratio prev))
                        (and (fl= (silicon-law-record-gain-ratio law)
                                  (silicon-law-record-gain-ratio prev))
                             (fl< (silicon-law-record-observed-tail-jitter-ratio law)
                                  (silicon-law-record-observed-tail-jitter-ratio prev))))
                (hash-put! best-by-axis nm law))))))
      laws)
    (let* ((raw-laws    (let lp ((xs axes) (acc '()))
                          (if (null? xs)
                            (reverse acc)
                            (let ((l (hash-get best-by-axis (OperatorFactorAxis-name (car xs)))))
                              (lp (cdr xs) (if l (cons l acc) acc))))))
           ;; Rank single-axis fallbacks by `(gain DESC, jitter ASC, err ASC)` (Theorem 54)
           ;; so top-leverage axes are NEVER starved by `max-transfer-moves` declaration order!
           (chosen-laws (%sl-sort-laws raw-laws))
           (seen-cfg    (make-hash-table))
           (out-rev     '())
           (cnt         0)
           (emit!       (lambda (ovs score)
                          (when (and (fx< cnt max-transfer-moves) (pair? ovs))
                            (let* ((cand-cfg (operator-config-merge axes inc-cfg ovs))
                                   (ckey     (%sl-sexpr->str cand-cfg)))
                              (unless (or (hash-key? seen-cfg ckey)
                                          (causal-opt-config-tried? sess cand-cfg))
                                (hash-put! seen-cfg ckey #t)
                                (set! cnt (fx+ cnt 1))
                                (using (r reg :- silicon-law-registry)
                                  (with-completion-fifo-gate r.mx
                                    (set! r.admitted-count (fx+ r.admitted-count 1))))
                                (set! out-rev
                                      (cons (make-causal-frontier-move
                                              (string-append "T" (number->string cnt))
                                              ovs cand-cfg score 'silicon-law-transfer)
                                            out-rev))))))))
      ;; 1. Composite transfer prior combining all admissible non-conflicting axes
      (when (pair? chosen-laws)
        (emit! (map (lambda (l) (cons (silicon-law-record-axis-name l)
                                      (silicon-law-record-axis-value l)))
                    chosen-laws)
               1.50))
      ;; 2. Individual single-axis fallbacks (in case composite over-constrains a coupled axis)
      (when (and (pair? chosen-laws) (pair? (cdr chosen-laws)))
        (for-each
          (lambda (l)
            (emit! (list (cons (silicon-law-record-axis-name l)
                               (silicon-law-record-axis-value l)))
                   1.42))
          chosen-laws))
      (reverse out-rev))))

;; Augment a Causal Action Frontier with fail-closed `'silicon-law-transfer` moves,
;; deduplicating target configs and re-indexing canonical move IDs (`"M1"`, `"M2"`, ...).
;; Feasibility-First Transfer Gate (`FrontierAndConfirmation.lean` Theorem 40):
;; When the active incumbent is INADMISSIBLE (e.g., RD violation after contract tightening),
;; suppress non-repairing sibling transfer moves so Shannon feasibility recovery retains `M1`!
(def (silicon-law-augment-frontier
       law-reg
       (sess : opt-session)
       (base-frontier : :list)
       (max-moves : :fixnum := +causal-frontier-default-max-moves+)) => :list
  (let* ((spec      (opt-session-spec sess))
         (inc-rep   (opt-session-incumbent-report sess))
         (rd-budget (exact->inexact (.@ spec max-abs-err-budget)))
         (max-jr    (exact->inexact (.@ spec max-tail-jitter-ratio)))
         (inc-adm?  (and (OperatorEvalReport-compile-ok? inc-rep)
                         (OperatorEvalReport-audit-ok? inc-rep)
                         (OperatorEvalReport-parity-ok? inc-rep)
                         (fx= (OperatorEvalReport-nan-inf-count inc-rep) 0)
                         (fl<= (exact->inexact (OperatorEvalReport-max-abs-err inc-rep)) rd-budget)
                         (or (fl<= max-jr 1.0)
                             (fl<= (%sl-report-jitter inc-rep) max-jr)))))
    (if (or (not (silicon-law-registry? law-reg)) (not inc-adm?))
      base-frontier
      (let ((tmoves (silicon-law-project-transfer-moves law-reg sess 3)))
        (if (null? tmoves)
          base-frontier
          (let ((seen (make-hash-table))
                (out  '())
                (cnt  0))
            (let ((push! (lambda (m)
                           (when (fx< cnt max-moves)
                             (let ((ck (%sl-sexpr->str (causal-frontier-move-target-config m))))
                               (unless (hash-key? seen ck)
                                 (hash-put! seen ck #t)
                                 (set! cnt (fx+ cnt 1))
                                 (set! out
                                       (cons (make-causal-frontier-move
                                               (string-append "M" (number->string cnt))
                                               (causal-frontier-move-overrides m)
                                               (causal-frontier-move-target-config m)
                                               (causal-frontier-move-headroom-score m)
                                               (causal-frontier-move-move-kind m))
                                             out))))))))
            (let ((esc-base (let lp ((ms base-frontier) (a '()))
                              (cond ((null? ms) (reverse a))
                                    ((eq? (causal-frontier-move-move-kind (car ms)) 'quarantine-saddle-escape)
                                     (lp (cdr ms) (cons (car ms) a)))
                                    (else (lp (cdr ms) a)))))
                  (rem-base (let lp ((ms base-frontier) (a '()))
                              (cond ((null? ms) (reverse a))
                                    ((eq? (causal-frontier-move-move-kind (car ms)) 'quarantine-saddle-escape)
                                     (lp (cdr ms) a))
                                    (else (lp (cdr ms) (cons (car ms) a)))))))
              ;; Escape-Preserving Ordering (Theorem 42): same-session quarantine /
              ;; constraint-backoff escapes ALWAYS precede cross-operator transfers!
              (for-each push! esc-base)
              (for-each push! tmoves)
              (for-each push! rem-base)
              (reverse out)))))))))

(def (silicon-law-registry-telemetry (reg : silicon-law-registry)) => :list
  (using (r reg :- silicon-law-registry)
    (with-completion-fifo-gate r.mx
      (let ((wcnt (let lp ((bs (hash-values r.laws-ht)) (n 0))
                    (if (null? bs) n (lp (cdr bs) (fx+ n (length (car bs))))))))
        (list (cons 'law-count wcnt)
              (cons 'harvested-count r.harvested-count)
              (cons 'admitted-count r.admitted-count)
              (cons 'revoked-count r.revoked-count)
              (cons 'vetoed-rank-count r.vetoed-rank-count)
              (cons 'vetoed-backend-count r.vetoed-backend-count)
              (cons 'vetoed-rd-count r.vetoed-rd-count)
              (cons 'vetoed-jitter-count r.vetoed-jitter-count)
              (cons 'vetoed-domain-count r.vetoed-domain-count))))))

(def (silicon-law-transfer-sealed?) => :boolean #t)
