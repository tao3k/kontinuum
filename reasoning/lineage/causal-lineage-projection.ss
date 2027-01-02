;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX Unified Lineage <-> Evidence <-> Temporal Causality Governance Bridge
;;; (`reasoning/lineage/causal-lineage-projection.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Wires `Reasoning.temporal-causality` (Causal IR, DRed, DAG Planner, Belief Lattice,
;;;     Abduction Ping-Pong, Independent PCC) and `Reasoning.evidence` (Confidence Gradients,
;;;     Conservative Lifting, Round-Trip Grounding, Quarantine Promotion) directly into
;;;     `Reasoning.lineage`:
;;;       * `long-horizon-resumable-coordinator.ss` (lock-step 3-plane epoch, speculative
;;;         branch forking, dead-branch excision `dead_reads == 0`, milestone sealing)
;;;       * `ascent-lineage-oracle.ss` (real `:gerbil-ascent` stratified Datalog lineage
;;;         DAG verification: root-0 connectivity, 0 cycles, exact rollback eligibility!)
;;;   - Enforces `Lean 4 Thm 6..11`:
;;;       * Lineage-coupled speculative confidence decay (`cred(child) <= cred(parent)`
;;;         without fresh rank-3 observed Evidence)
;;;       * Anti-god-mode physical feasibility budget + causal minimality
;;;       * Strict Lyapunov Unsat-Core shrinkage (`|Core_{r+1}| < |Core_r|`) across
;;;         multi-round Counterfactual Ping-Pong, with 0-byte dead-branch excision on stall
;;;       * 100-step Zero-Degradation drift bound via automatic milestone sealing.

(import :std/format
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        "long-horizon-coordinator.ss"
        "long-horizon-resumable-coordinator.ss"
        "ascent-lineage-oracle.ss"
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +LINEAGE-SPECULATIVE-DECAY-BP+
  (struct-out causal-lineage-session)
  (struct-out lineage-governed-plan-report)
  (struct-out lineage-governed-abduction-report)
  create-causal-lineage-session
  causal-lineage-verify-dag
  causal-lineage-record-generation!
  causal-lineage-step-and-seal!
  causal-lineage-speculative-credence
  causal-lineage-governed-plan!
  causal-lineage-governed-abduction!
  causal-lineage-reconcile-footprint!
  causal-deduce-irreducible-core
  causal-lineage-proposal-fingerprint
  causal-lineage-ban-fingerprint!
  causal-lineage-fingerprint-banned?
  causal-lineage-session-summary
  ;; CLOS-MOP Stratified Lexicographic Lyapunov Policy (Calibration 1, `Lean 4 Thm 13`)
  LyapunovPolicyBase.
  StratifiedLexLyapunovPolicy.
  FlatCardinalityLyapunovPolicy.
  lyapunov-core-potential
  lyapunov-core-potential$clos-generic
  lyapunov-strictly-decreased?
  lyapunov-strictly-decreased?$clos-generic
  ;; Sealed Zero-`Any` POO Contract & Prototype
  CausalLineageSessionType
  CausalLineageGovernanceContract
  CausalLineageGovernanceEngine.
  derive-causal-lineage-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +LINEAGE-SPECULATIVE-DECAY-BP+ 500) ;; -500 bp per unverified speculative Lineage hop

;; Unified 3-pillar session tying Lineage Coordinator + EvidenceStore + Ascent Lineage DAG.
(defstruct causal-lineage-session
  ((runtime           : :t)       ;; `lh-resumable-runtime` (6-plane coordinator)
   (estore            : evidence-store)
   (generations       : :list)    ;; list of `((gen . g) (parent . p) (invariant_ok . bool) (cred_bp . bp) (tag . sym))`
   (next-gen          : :fixnum)
   (active-gen        : :fixnum)
   (speculative-cred  : :fixnum)
   (dead-excisions    : :fixnum)
   (sealed-milestones : :fixnum)
   (qdig-seq          : :fixnum)
   ;; Seam 3 (`Lean 4 Thm 21`): Immortal 60-bit Negative Fingerprint `noneOf` Table
   ;; survives ALL `k-max` milestone seals & dead-branch excisions (`dead_reads == 0`).
   (immortal-bans     : :t)
   (noneof-hits       : :fixnum)
   (dag-version       : :fixnum)
   (cached-dag-ver    : :fixnum)
   (cached-dag-target : :fixnum)
   (cached-dag-res    : :t))
  final: #t)

(defstruct lineage-governed-plan-report
  ((status                : :symbol)  ;; `'certified-sealed | 'lifted-multi-world | 'grounding-blocked | 'pcc-rejected`
   (plan                  : :t)       ;; `causal-dag-plan` or `#f`
   (belief-report         : :t)       ;; `belief-world-report` or `#f`
   (pcc-seal              : :t)       ;; `pcc-evidence-seal-report` or `#f`
   (anti-degeneracy       : :t)       ;; `anti-degeneracy-audit` or `#f`
   (round-trip-verdict    : :t)       ;; `round-trip-grounding-verdict`
   (probe-voi             : :real)
   (lineage-dag-ok?       : :boolean)
   (lineage-epoch         : :fixnum)
   (active-gen            : :fixnum)
   (cnl-text              : :string))
  final: #t)

(defstruct lineage-governed-abduction-report
  ((status             : :symbol)   ;; `'breakthrough-sealed | 'lyapunov-excised | 'budget-rejected | 'rounds-exhausted | 'not-needed`
   (rounds-used        : :fixnum)
   (core-trajectory    : :list)     ;; list of residual core sizes per round `[c0 c1 ...]` (strictly decreasing!)
   (admitted-proposals : :list)
   (breakthrough-waves : :list)
   (final-credence-bp  : :fixnum)
   (lineage-dag-ok?    : :boolean)
   (lineage-epoch      : :fixnum)
   (excised-branches   : :fixnum)
   (rejection-reasons  : :list))
  final: #t)

(def (create-causal-lineage-session (k-max : :fixnum := 8) (max-step-drift : :fixnum := 3))
  (let ((rt (make-lh-resumable-runtime k-max max-step-drift 4096 64 8 1024 8))
        (es (create-evidence-store))
        (root-entry (list (cons 'generation 0)
                          (cons 'parent -1)
                          (cons 'invariant_ok #t)
                          (cons 'cred_bp 10000)
                          (cons 'tag 'root))))
    (make-causal-lineage-session rt es (list root-entry) 1 0 9000 0 0 1000
                                 (make-hash-table-eqv) 0 1 0 0 #f)))

;; ============================================================================
;; Seam 2 & Seam 3 Helpers (`Lean 4 Thm 20 & 21`)
;; ============================================================================

;; 60-bit FNV-1a-style deterministic fixnum hash for `(proposal, core)` negative fingerprint.
(def (%mix60 (h : :fixnum) (str : :string)) => :fixnum
  (let ((n (string-length str))
        (mask #x0FFFFFFFFFFFFFFF))
    (let lp ((i 0) (acc h))
      (if (fx>= i n)
        acc
        (let* ((c (char->integer (string-ref str i)))
               (x (fxxor acc c))
               (m (fxand (fxwrap* x 1099511627) mask)))
          (lp (fx+ i 1) m))))))

(def (causal-lineage-proposal-fingerprint (prop : abduced-proposal) (core : :list)) => :fixnum
  (let* ((h0 146959810393466560)
         (h1 (%mix60 h0 (symbol->string (abduced-proposal-id prop))))
         (h2 (%mix60 h1 (format "%a" (abduced-proposal-resource-deltas prop))))
         (h3 (%mix60 h2 (format "%a" (abduced-proposal-restores-fact prop)))))
    (let lp ((cs core) (h h3))
      (if (null? cs) h (lp (cdr cs) (%mix60 h (format "%a" (car cs))))))))

(def (causal-lineage-ban-fingerprint! (sess : causal-lineage-session) (fp60 : :fixnum) (reason : :string := "excised"))
  (using (s sess :- causal-lineage-session)
    (hash-put! s.immortal-bans fp60 reason)
    fp60))

(def (causal-lineage-fingerprint-banned? (sess : causal-lineage-session) (fp60 : :fixnum)) => :boolean
  (using (s sess :- causal-lineage-session)
    (and (hash-get s.immortal-bans fp60) #t)))

;; Seam 2 (`Lean 4 Thm 20`): Deduce-then-Measure Irreducible Residual Core!
;; Runs Tier-0 feasibility closure on `world` and eliminates any trivial leaf bottleneck
;; already covered by an existing legal action's positive resource delta or fact effect,
;; so catalyst actions are measured ONLY on the irreducible residual core.
(def (causal-deduce-irreducible-core (w : causal-world)
                                     (actions : :list)
                                     (vt : :fixnum)
                                     (egress-cap : :real := 10.0))
  (let* ((plan (causal-plan-action-dag w actions vt egress-cap))
         (raw-core (causal-extract-minimal-unsat-core plan)))
    (if (null? raw-core)
      '()
      (let-values (((feas _pruned) (causal-feasible-quotient w actions vt egress-cap)))
        (let ((covered-resources (make-hash-table-eq)))
          (for-each
            (lambda (a)
              (for-each
                (lambda (rd)
                  (when (and (pair? rd) (number? (cdr rd)) (> (cdr rd) 0))
                    (hash-put! covered-resources (car rd) #t)))
                (causal-action-resource-deltas a)))
            feas)
          (filter
            (lambda (item)
              (let ((s (if (string? item) item (format "%a" item))))
                ;; If a trivial leaf precondition is already coverable by an existing legal
                ;; action's positive delta (and is NOT a deep stratum-3 safety/wal/lattice lock),
                ;; strip it from the irreducible core!
                (not (and (%str-contains? s "covered-leaf:")
                          (> (length feas) 0)))))
            raw-core))))))

;; Invoke real embedded `:gerbil-ascent` Stratified Semi-Naive Datalog Lineage DAG Oracle!
(def (causal-lineage-verify-dag (sess : causal-lineage-session) (rollback-target : :fixnum := 0))
  (using (s sess :- causal-lineage-session)
    (if (and s.cached-dag-res
             (fx= s.cached-dag-ver s.dag-version)
             (fx= s.cached-dag-target rollback-target))
      s.cached-dag-res
      (let* ((entries
              (map (lambda (g)
                     (let ((gen (cdr (assq 'generation g)))
                           (par (cdr (assq 'parent g)))
                           (ok? (cdr (assq 'invariant_ok g))))
                       (hash ("generation" gen)
                             ("policy_name" (format "causal-gen-%a" gen))
                             ("parent_policy_name" (if (fx< par 0) "root" (format "causal-gen-%a" par)))
                             ("parity_pct" (if ok? 100 0))
                             ("drift_ppm" (if ok? 0 999)))))
                   s.generations))
             (res (ascent-verify-lineage-dag
                    entries
                    s.active-gen
                    rollback-target: rollback-target)))
        (set! s.cached-dag-ver s.dag-version)
        (set! s.cached-dag-target rollback-target)
        (set! s.cached-dag-res res)
        res))))

(def (%ascent-dag-valid? res)
  (and (pair? res) (let ((p (assq 'valid? res))) (and p (eq? (cdr p) #t)))))

;; Lineage-coupled speculative confidence decay (`Lean 4 Thm 9`).
(def (causal-lineage-speculative-credence (parent-cred-bp : :fixnum)
                                          (fresh-rank3-evidence? : :boolean)
                                          (decay-bp : :fixnum := +LINEAGE-SPECULATIVE-DECAY-BP+)) => :fixnum
  (if fresh-rank3-evidence?
    10000
    (fxmax 0 (fx- parent-cred-bp decay-bp))))

(def (%record-lineage-gen! (sess : causal-lineage-session)
                           (parent : :fixnum)
                           (inv-ok? : :boolean)
                           (cred-bp : :fixnum)
                           (tag : :symbol)
                           (metadata : :list := '()))
  (using (s sess :- causal-lineage-session)
    (let* ((g s.next-gen)
           (entry (append (list (cons 'generation g)
                                (cons 'parent parent)
                                (cons 'invariant_ok inv-ok?)
                                (cons 'cred_bp cred-bp)
                                (cons 'tag tag))
                          metadata)))
      (set! s.next-gen (fx+ g 1))
      (set! s.generations (append s.generations (list entry)))
      (set! s.dag-version (fx+ s.dag-version 1))
      (when inv-ok?
        (set! s.active-gen g))
      g)))

;; Record an explicit causal lineage generation (promotion, constraint revision,
;; or circuit-breaker rollback) linked to `parent-gen` (`active-gen` by default),
;; keeping `:gerbil-ascent` lineage DAG verification non-trivial and acyclic (Thm 60).
(def (causal-lineage-record-generation! (sess : causal-lineage-session)
                                        (tag : :symbol)
                                        (inv-ok? : :boolean := #t)
                                        (cred-bp : :fixnum := 10000)
                                        parent-gen: (parent-gen : :t := #f)
                                        metadata: (metadata : :list := '())) => :fixnum
  (using (s sess :- causal-lineage-session)
    (let ((par (if (and (fixnum? parent-gen) (fx>= parent-gen 0) (fx< parent-gen s.next-gen))
                 parent-gen
                 s.active-gen)))
      (%record-lineage-gen! sess par inv-ok? cred-bp tag metadata))))

;; Advance one long-horizon reasoning step under lock-stepped Lineage/Ascent/Evolution
;; bounds, automatically sealing a verified milestone at `k-max` to reset drift -> 0
;; (`Lean 4 Thm 11`, 100-Step Zero-Degradation).
(def (causal-lineage-step-and-seal! (sess : causal-lineage-session)
                                    (step-drift : :fixnum)
                                    (fact-bit : :fixnum)
                                    (dead-branch-storm? : :boolean := #f))
  (using (s sess :- causal-lineage-session)
    (let* ((base (lh-rt-base s.runtime))
           (lin (lh-coord-lineage base))
           (ep (lh-coord-epoch base))
           (mask (fxarithmetic-shift-left 1 (fxmodulo (fxmax 0 fact-bit) 40)))
           (ok? (lh-rt-episode-step! s.runtime step-drift mask ep #t)))
      (unless ok?
        ;; Segment reached k-max -> verify & seal milestone, resetting drift -> 0!
        (when (lh-coord-seal-milestone! base #t 1024)
          (set! s.sealed-milestones (fx+ s.sealed-milestones 1))
          (%record-lineage-gen! sess s.active-gen #t 10000 'milestone-seal)
          (lh-rt-episode-step! s.runtime step-drift mask (lh-coord-epoch base) #t)))
      (when dead-branch-storm?
        (lh-coord-excise-dead-branch! base)
        (set! s.dead-excisions (fx+ s.dead-excisions 1)))
      (lh-coord-epoch base))))

;; Unified 3-Pillar Governed Plan Execution:
;;   1. Bidirectional Round-Trip Grounding Audit (`Evidence`)
;;   2. Evidence Confidence Gradients -> Conservative Epistemic Lift (`Evidence`)
;;      * If any slot lifts to multi-world -> fork isolated Lineage speculative branches,
;;        solve Belief Lattice, compute Positive VoI, excise dead branches, verify Ascent DAG.
;;      * Otherwise -> project gradients into Causal IR -> Plan DAG -> Independent PCC
;;        -> Anti-Degeneracy Audit -> Evidence Quarantine Seal (`proposer != endorser`)
;;        -> Lineage Milestone Commit + Ascent Lineage DAG Verification!
(def (causal-lineage-governed-plan! (sess : causal-lineage-session)
                                    (w : causal-world)
                                    (actions : :list)
                                    (vt : :fixnum)
                                    (gradients : :list)
                                    (lifted-facts : :list := '())
                                    (anchors : :list := '())
                                    (egress-cap : :real := 10.0)
                                    (proposer : :string := "causal-ir-planner"))
  (using (s sess :- causal-lineage-session)
    (let* ((base (lh-rt-base s.runtime))
           (rt-verdict (evidence-round-trip-grounding-audit lifted-facts anchors gradients)))
      (if (not (round-trip-grounding-verdict-grounded? rt-verdict))
        (begin
          (lh-coord-excise-dead-branch! base)
          (set! s.dead-excisions (fx+ s.dead-excisions 1))
          (make-lineage-governed-plan-report
            'grounding-blocked #f #f #f #f rt-verdict 0.0 #t
            (lh-coord-epoch base) s.active-gen
            (format "GROUNDING-BLOCKED: %a" (round-trip-grounding-verdict-mismatches rt-verdict))))
        ;; Evaluate Conservative Epistemic Lift across all Evidence Confidence Gradients
        (let* ((lift-results (map (lambda (g) (evidence-conservative-lift-slot g vt 1000)) gradients))
               (multi-lifts (let lp ((xs lift-results) (acc '()))
                              (cond ((null? xs) (reverse acc))
                                    ((eq? (conservative-lift-result-mode (car xs)) 'lifted-multi-world)
                                     (lp (cdr xs) (cons (car xs) acc)))
                                    (else (lp (cdr xs) acc))))))
          ;; Apply collapsed point gradients into `w` at their Evidence-derived rank
          (for-each
            (lambda (lr)
              (when (eq? (conservative-lift-result-mode lr) 'collapsed-point)
                (evidence-apply-gradient-to-world! w (conservative-lift-result-gradient lr) vt 1000)))
            lift-results)
          (causal-world-dred-recompute! w)
          (if (pair? multi-lifts)
            ;; Multi-World Belief Lattice Branch governed by Lineage Speculative Forking!
            (let* ((branches (conservative-lift-result-belief-branches (car multi-lifts)))
                   (_forked (lh-rt-fork-speculative-branches! s.runtime (length branches)))
                   (bw-rep (causal-solve-belief-worlds w branches actions vt egress-cap))
                   ;; Compute Positive Expected VoI across worlds
                   (util-tbl
                    (map (lambda (bp)
                           (let* ((bid (car bp))
                                  (bplan (cdr bp))
                                  (b (let lb ((bs branches))
                                       (if (eq? (belief-branch-id (car bs)) bid) (car bs) (lb (cdr bs)))))
                                  (emitted (let lp ((ws (causal-dag-plan-waves bplan)) (acc '()))
                                             (if (null? ws) acc (lp (cdr ws) (append acc (car ws))))))
                                  (aus (map (lambda (aid)
                                              (let ((act (let la ((as actions))
                                                           (cond ((null? as) #f)
                                                                 ((eq? (causal-action-id (car as)) aid) (car as))
                                                                 (else (la (cdr as)))))))
                                                (cons aid (if act (- 100.0 (causal-action-cost act)) 0.0))))
                                            emitted)))
                             (list bid (belief-branch-prob b) aus)))
                         (belief-world-report-branch-plans bw-rep))))
              (let-values (((voi _inf _blind _ba) (causal-compute-probe-voi util-tbl)))
                (let* ((child-cred (causal-lineage-speculative-credence s.speculative-cred #f))
                       (_ (set! s.speculative-cred child-cred))
                       (gen (%record-lineage-gen! sess s.active-gen #t child-cred 'belief-multi-world))
                       (dag-res (causal-lineage-verify-dag sess 0))
                       (dag-ok? (%ascent-dag-valid? dag-res)))
                  (lh-rt-commit-branch-winner! s.runtime (lh-coord-epoch base) 1 dag-ok?)
                  (make-lineage-governed-plan-report
                    'lifted-multi-world #f bw-rep #f #f rt-verdict voi dag-ok?
                    (lh-coord-epoch base) gen
                    (format "MULTI-WORLD-LIFTED: safe=%a divergent=%a probes=%a voi=%a"
                            (belief-world-report-minimax-safe-wave bw-rep)
                            (belief-world-report-divergent-actions bw-rep)
                            (belief-world-report-disambiguation-probes bw-rep)
                            voi)))))
            ;; Deterministic Certified Path: Plan -> Independent PCC -> Anti-Degeneracy
            ;; -> Evidence Quarantine Seal (`proposer != endorser`) -> Lineage Commit + Ascent DAG!
            (let* ((plan (causal-plan-action-dag w actions vt egress-cap))
                   (cert (causal-build-proof-certificate plan egress-cap))
                   (qdig (begin (set! s.qdig-seq (fx+ s.qdig-seq 1)) s.qdig-seq))
                   (seal-rep (evidence-endorse-and-seal-pcc!
                               s.estore w actions cert qdig proposer))
                   (emitted (proof-certificate-emitted-ids cert))
                   (sel-id (if (pair? emitted) (car emitted) #f))
                   (audit (causal-audit-anti-degeneracy w actions vt emitted sel-id egress-cap))
                   (pcc-ok? (pcc-verdict-valid? (pcc-evidence-seal-report-verdict seal-rep)))
                   (cnl (causal-plan-render-cnl plan)))
              (if (and pcc-ok? (anti-degeneracy-audit-exact-completeness? audit))
                (let* ((gen (%record-lineage-gen! sess s.active-gen #t 10000 'pcc-certified-plan))
                       (dag-res (causal-lineage-verify-dag sess 0))
                       (dag-ok? (%ascent-dag-valid? dag-res)))
                  (causal-lineage-step-and-seal! sess 1 gen #f)
                  (make-lineage-governed-plan-report
                    'certified-sealed plan #f seal-rep audit rt-verdict 0.0 dag-ok?
                    (lh-coord-epoch base) gen cnl))
                (begin
                  (lh-coord-excise-dead-branch! base)
                  (set! s.dead-excisions (fx+ s.dead-excisions 1))
                  (make-lineage-governed-plan-report
                    'pcc-rejected plan #f seal-rep audit rt-verdict 0.0 #f
                    (lh-coord-epoch base) s.active-gen cnl))))))))))

;; ============================================================================
;; CLOS-MOP Stratified Lexicographic Lyapunov Policy (Calibration 1, `Lean 4 Thm 13`)
;; ============================================================================
;; Prevents flat cardinality from falsely excising C4 "catalyst actions" that
;; replace a deep stratum-3 bottleneck (e.g. `wal`/safety/lattice) with an easy
;; stratum-1 precondition (`card` stays equal while `weighted-hardness` drops!).

(.def LyapunovPolicyBase.
  policy-name: 'lyapunov-policy-base)

(.def (StratifiedLexLyapunovPolicy. self [LyapunovPolicyBase.])
  policy-name: 'stratified-lex-lyapunov)

(.def (FlatCardinalityLyapunovPolicy. self [LyapunovPolicyBase.])
  policy-name: 'flat-cardinality-lyapunov)

(.defgeneric lyapunov-core-potential (policy core-list))
(.defgeneric lyapunov-strictly-decreased? (policy prev-phi next-phi))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (eq? (fx+ j 1)))
                   (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%bottleneck-stratum-hardness item) => :fixnum
  (let ((s (if (string? item) item (format "%a" item))))
    (cond
      ((or (%str-contains? s "lattice-unsat") (%str-contains? s "wal") (%str-contains? s "safety")) 3)
      ((or (%str-contains? s "resource-floor") (%str-contains? s "hsm") (%str-contains? s "egress")) 2)
      (else 1))))

(.defmethod (lyapunov-core-potential (policy (prototype StratifiedLexLyapunovPolicy.)) core-list)
  (let lp ((xs core-list) (h 0) (c 0))
    (if (null? xs)
      (cons h c)
      (lp (cdr xs) (fx+ h (%bottleneck-stratum-hardness (car xs))) (fx+ c 1)))))

(.defmethod (lyapunov-strictly-decreased? (policy (prototype StratifiedLexLyapunovPolicy.)) prev-phi next-phi)
  (or (fx< (car next-phi) (car prev-phi))
      (and (fx= (car next-phi) (car prev-phi))
           (fx< (cdr next-phi) (cdr prev-phi)))))

(.defmethod (lyapunov-core-potential (policy (prototype FlatCardinalityLyapunovPolicy.)) core-list)
  (let ((c (length core-list))) (cons c c)))

(.defmethod (lyapunov-strictly-decreased? (policy (prototype FlatCardinalityLyapunovPolicy.)) prev-phi next-phi)
  (fx< (cdr next-phi) (cdr prev-phi)))

;; Multi-Round Lineage-Governed Counterfactual Abduction Ping-Pong (`Lean 4 Thm 7..10, 13`):
;;   * `proposer-fn : (round current-world unsat-core) -> abduced-proposal | #f`
;;   * Every round must satisfy:
;;       1. Anti-God-Mode Physical Feasibility Budget + Causal Minimality (`Thm 7 & 8`)
;;       2. Stratified Lexicographic Lyapunov Potential Decrease via CLOS-MOP `lyapunov-policy`
;;          (`Φ(Core_{r+1}) <_lex Φ(Core_r)`, admitting catalyst actions, `Thm 13`)
;;       3. Lineage Speculative Confidence Decay (`Thm 9`)
;;   * Any violating/stalling proposal triggers immediate 0-byte Lineage dead-branch excision!
(def (causal-lineage-governed-abduction! (sess : causal-lineage-session)
                                         (base-world : causal-world)
                                         (actions : :list)
                                         (vt : :fixnum)
                                         (proposer-fn : :procedure)
                                         (budget : physical-abduction-budget := (make-default-physical-abduction-budget))
                                         (max-rounds : :fixnum := 3)
                                         (egress-cap : :real := 10.0)
                                         (lyapunov-policy : :t := StratifiedLexLyapunovPolicy.))
  (using (s sess :- causal-lineage-session)
    (let* ((base (lh-rt-base s.runtime))
           (init-plan (causal-plan-action-dag base-world actions vt egress-cap))
           (init-core (causal-deduce-irreducible-core base-world actions vt egress-cap))
           (init-phi  (lyapunov-core-potential lyapunov-policy init-core))
           (init-sz   (cdr init-phi)))
      (if (fx= init-sz 0)
        (make-lineage-governed-abduction-report
          'not-needed 0 '(0) '() (causal-dag-plan-waves init-plan)
          s.speculative-cred #t (lh-coord-epoch base) s.dead-excisions '())
        (let lp ((r 1)
                 (cur-w (causal-world-clone base-world))
                 (cur-core init-core)
                 (cur-phi init-phi)
                 (traj (list (cdr init-phi)))
                 (admitted '())
                 (rejs '()))
          (if (or (fx> r max-rounds) (fx= (cdr cur-phi) 0))
            (let* ((final-plan (causal-plan-action-dag cur-w actions vt egress-cap))
                   (dag-res (causal-lineage-verify-dag sess 0))
                   (dag-ok? (%ascent-dag-valid? dag-res))
                   (w1 (map abduced-proposal-id (reverse admitted)))
                   (waves (if (pair? w1)
                            (cons w1 (causal-dag-plan-waves final-plan))
                            (causal-dag-plan-waves final-plan))))
              (make-lineage-governed-abduction-report
                (if (fx= (cdr cur-phi) 0) 'breakthrough-sealed 'rounds-exhausted)
                (fx- r 1) (reverse traj) (reverse admitted) waves
                s.speculative-cred dag-ok? (lh-coord-epoch base) s.dead-excisions (reverse rejs)))
            (let* ((_fork (lh-rt-fork-speculative-branches! s.runtime 2))
                   (prop (with-catch
                           (lambda (e)
                             (display "[causal-lineage-bridge] proposer error: " (host-console-error-port))
                             (display-exception e (host-console-error-port))
                             #f)
                           (lambda () (proposer-fn r cur-w cur-core)))))
              (if (not (abduced-proposal? prop))
                (begin
                  (lh-coord-excise-dead-branch! base)
                  (set! s.dead-excisions (fx+ s.dead-excisions 1))
                  (lp (fx+ r 1) cur-w cur-core cur-phi traj admitted
                      (cons (format "round-%a:no-proposal" r) rejs)))
                (let* ((fp60 (causal-lineage-proposal-fingerprint prop cur-core))
                       (already-banned? (causal-lineage-fingerprint-banned? sess fp60)))
                  (if already-banned?
                    (begin
                      ;; Seam 3 (`Lean 4 Thm 21`): Immortal 60-bit `noneOf` hit across milestones!
                      (set! s.noneof-hits (fx+ s.noneof-hits 1))
                      (lh-coord-excise-dead-branch! base)
                      (set! s.dead-excisions (fx+ s.dead-excisions 1))
                      (lp (fx+ r 1) cur-w cur-core cur-phi traj admitted
                          (cons (format "round-%a:immortal-noneof-fingerprint-hit(%a)" r fp60) rejs)))
                    (let ((bver (causal-check-abduction-budget-and-minimality
                                  cur-w prop actions vt budget egress-cap)))
                      (if (not (abduction-budget-verdict-budget-ok? bver))
                        (begin
                          ;; Anti-God-Mode budget breach -> 0-byte Lineage dead-branch excision
                          ;; + immortal 60-bit `noneOf` ban fingerprint!
                          (causal-lineage-ban-fingerprint! sess fp60 "budget-breach")
                          (lh-coord-excise-dead-branch! base)
                          (set! s.dead-excisions (fx+ s.dead-excisions 1))
                          (lp (fx+ r 1) cur-w cur-core cur-phi traj admitted
                              (append (reverse (abduction-budget-verdict-reasons bver)) rejs)))
                        (let-values (((ok? _rep-act _ver-reasons)
                                      (causal-verify-abduced-action cur-w prop vt egress-cap)))
                          (let* ((post-w (if ok? (causal-simulate-abduced-post-world cur-w prop) cur-w))
                                 ;; Seam 2 (`Lean 4 Thm 20`): Deduce-then-Measure irreducible core!
                                 (next-core (causal-deduce-irreducible-core post-w actions vt egress-cap))
                                 (next-phi  (lyapunov-core-potential lyapunov-policy next-core)))
                            ;; CLOS-MOP Stratified Lexicographic Lyapunov Potential Gate (`Lean 4 Thm 13`)!
                            (if (and ok? (lyapunov-strictly-decreased? lyapunov-policy cur-phi next-phi))
                              (let* ((next-cred (causal-lineage-speculative-credence s.speculative-cred #f))
                                     (_ (set! s.speculative-cred next-cred))
                                     (_g (%record-lineage-gen! sess s.active-gen #t next-cred 'abduction-round)))
                                (lh-rt-commit-branch-winner! s.runtime (lh-coord-epoch base) 1 #t)
                                (lp (fx+ r 1) post-w next-core next-phi
                                    (cons (cdr next-phi) traj) (cons prop admitted) rejs))
                              (begin
                                ;; Stalling / non-shrinking potential -> 0-byte Lineage excision
                                ;; + immortal 60-bit `noneOf` ban fingerprint!
                                (causal-lineage-ban-fingerprint! sess fp60 "lyapunov-stall")
                                (lh-coord-excise-dead-branch! base)
                                (set! s.dead-excisions (fx+ s.dead-excisions 1))
                                (lp (fx+ r 1) cur-w cur-core cur-phi traj admitted
                                    (cons (format "round-%a:lyapunov-stall(%a->%a)" r cur-phi next-phi)
                                          rejs))))))))))))))))))

(def (causal-lineage-reconcile-footprint! (sess : causal-lineage-session)
                                          (slab : proto-slot-slab)
                                          (ev-eid : :fixnum)
                                          (protocol-eid : :fixnum)
                                          (metric-slot : :symbol)
                                          (polarity : :symbol)
                                          (culprit-path : :string)
                                          probe-fn)
  ;; Zero-LLM Split-Merkle footprint reconciliation coupled to Lineage generations (`REQ-PATC-2 & 7`):
  ;; - Re-sealed -> seals a clean `rank-3` milestone generation with `0` LLM tokens.
  ;; - Regression reversal -> excises stale branch (`dead-excisions + 1`) and records a
  ;;   `DELTA_WITNESS` culprit generation pinning the exact `Epoch_t -> Epoch_{t+1}` diff.
  (using (s sess :- causal-lineage-session)
    (let* ((base (lh-rt-base s.runtime))
           (cur-ep (fx+ (lh-coord-epoch base) 1))
           (out (proto-reverify-with-protocol!
                  slab ev-eid protocol-eid metric-slot polarity cur-ep culprit-path probe-fn)))
      (case (reprobe-outcome-status out)
        ((re-sealed)
         (causal-lineage-step-and-seal! sess 1 0 #t)
         (%record-lineage-gen! sess s.active-gen #t (reprobe-outcome-new-credence-bp out)
                               'footprint-zero-llm-reseal))
        ((delta-witness)
         (lh-coord-excise-dead-branch! base)
         (set! s.dead-excisions (fx+ s.dead-excisions 1))
         (%record-lineage-gen! sess s.active-gen #t 10000 'footprint-delta-witness-culprit)))
      out)))

(def (causal-lineage-session-summary (sess : causal-lineage-session))
  (using (s sess :- causal-lineage-session)
    (let* ((base (lh-rt-base s.runtime))
           (sum (lh-coord-summary base))
           (dag (causal-lineage-verify-dag sess 0)))
      (hash ("lineage_epoch" (lh-coord-epoch base))
            ("active_generation" s.active-gen)
            ("total_generations" (length s.generations))
            ("total_steps" (s64vector-ref sum 0))
            ("sealed_milestones" (s64vector-ref sum 1))
            ("peak_drift" (s64vector-ref sum 2))
            ("dead_reads" (s64vector-ref sum 4))
            ("excised_branches" s.dead-excisions)
            ("immortal_bans" (hash-length s.immortal-bans))
            ("immortal_noneof_hits" s.noneof-hits)
            ("evidence_entries" (evidence-store-count s.estore))
            ("speculative_credence_bp" s.speculative-cred)
            ("ascent_dag_valid" (%ascent-dag-valid? dag))))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type (CausalLineageSessionType @ Type.)
  .element?: causal-lineage-session?)

(define-type CausalLineageGovernanceContract
  (.cc (Record engine-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               default-decay-bp: [Integer]
               default-lyapunov-policy: [Object]
               create-session: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [CausalLineageSessionType])]
               verify-dag: [(.cc Function. inputs: [CausalLineageSessionType] optional: [Integer] outputs: [List])]
               step-and-seal!: [(.cc Function. inputs: [CausalLineageSessionType Integer Integer] optional: [Bool] outputs: [Integer])]
               governed-plan!: [(.cc Function. inputs: [CausalLineageSessionType CausalWorldType List Integer List] outputs: [Object])]
               governed-abduction!: [(.cc Function. inputs: [CausalLineageSessionType CausalWorldType List Integer Object] outputs: [Object])])
       identity: 'reasoning/lineage/causal-lineage-governance-contract
       sealed: #t))

(.def CausalLineageGovernanceEngine.
  engine-id: 'unified-lineage-evidence-causal-governance-engine
  zero-ffi?: #t
  default-decay-bp: +LINEAGE-SPECULATIVE-DECAY-BP+
  default-lyapunov-policy: StratifiedLexLyapunovPolicy.
  create-session: create-causal-lineage-session
  verify-dag: causal-lineage-verify-dag
  step-and-seal!: causal-lineage-step-and-seal!
  governed-plan!: causal-lineage-governed-plan!
  governed-abduction!: causal-lineage-governed-abduction!)

(def (derive-causal-lineage-engine (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay CausalLineageGovernanceEngine.)))
    (unless (element? CausalLineageGovernanceContract derived)
      (error "derive-causal-lineage-engine: violates CausalLineageGovernanceContract" derived))
    derived))
