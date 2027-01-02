;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `temporal-causality`:
;;; Beyond-Transformer 6-Stage Deliberative Big-Think Engine
;;; (`reasoning/temporal-causality/beyond-transformer-deliberation.ss`).
;;;
;;; Strictly ZERO keywords/stopwords, ZERO TF/IDF, ZERO `runtime/*` imports,
;;; ZERO raw I/O, ZERO `eval`, ZERO C/FFI.
;;;
;;; Unifies ALL 6 formally proven stages (`BeyondTransformerReflectionCalculus.lean`
;;; Theorems 70-75 & `beyond_transformer_reflection_big_think_spec.qnt`):
;;;   Stage 1: Speech-Act Margin & Quarantine-Before-Recall Gate (Thm 70),
;;;   Stages 2-5: Native Multi-Doc `EpistemicOrgGraphIndex` + ISO GQL / Org S-Expr
;;;               -> Folded-Tree Monoid Pruning + Worklist DReD + `:clan/poo`
;;;               C4 `CausalCut` (`epistemic-resolve-causal-cut`, Thms 71-73),
;;;   Stage 6A: Multi-Subgoal Parallel M-Cone Antichain Scheduling (`SCC=0`),
;;;             Subgoal Condensation (`600 -> ~25` tok) & Surgical Causal-Cone
;;;             Culprit Rewind preserving 100% of orthogonal lemmas (Thm 74),
;;;   Stage 6B: ASCENT 60-Bit Conformal Risk Semiring + KV-Discounted VOI Halting
;;;             (`ge.epistemic-kv-aware-continue?`) & Incremental Lemma Sedimentation
;;;             back into `EpistemicOrgGraphIndex` via `epistemic-index-append-node!` (Thm 75).

(import (only-in :clan/poo/object .def .o .ref)
        (only-in :std/list/list filter find)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-memory-candidate
                 agentic-ai-lab-ai-agentic-context-admit-memory-promotion)
        (only-in "causal-ir-kernel.ss" +AUTHORITY-DISTILLED-RULE+)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-graph-query-engine.ss"
        "epistemic-memory-belief-revision.ss"
        "epistemic-causal-cut.ss"
        "think-risk-semiring.ss"
        "unified-loop-graph-governor.ss")

(export (import: "unified-loop-graph-governor.ss")
        BigThinkPolicy.
        (struct-out big-think-evidence-proposal)
        (struct-out big-think-subgoal)
        (struct-out big-think-lemma)
        (struct-out big-think-step-receipt)
        (struct-out big-think-episode-report)
        make-big-think-policy
        big-think-admit-evidence-mutation
        big-think-decide-action
        big-think-condense-subgoal
        big-think-surgical-culprit-rewind
        big-think-run-episode!)

(.def BigThinkPolicy.
  (kind := 'kontinuum.reasoning.big-think-policy.v1)
  (min-mutate-margin-bp := 1500)
  (tau-cert-milli := +ascent-tau-cert-default-milli+)
  (max-steps := 8)
  (base-turn-cost := 100.0)
  (prefill-unit-cost := 0.05)
  (decode-unit-cost := 1.0)
  (max-rewinds := 4))

(def (make-big-think-policy
      min-mutate-margin-bp: (min-mutate-margin-bp 1500)
      tau-cert-milli:       (tau-cert-milli +ascent-tau-cert-default-milli+)
      max-steps:            (max-steps 8)
      base-turn-cost:       (base-turn-cost 100.0)
      prefill-unit-cost:    (prefill-unit-cost 0.05)
      decode-unit-cost:     (decode-unit-cost 1.0)
      max-rewinds:          (max-rewinds 4))
  (.o (:: @ BigThinkPolicy.)
      (min-mutate-margin-bp := (max 1 min-mutate-margin-bp))
      (tau-cert-milli := (max 1 tau-cert-milli))
      (max-steps := (max 1 max-steps))
      (base-turn-cost := (exact->inexact base-turn-cost))
      (prefill-unit-cost := (exact->inexact prefill-unit-cost))
      (decode-unit-cost := (exact->inexact decode-unit-cost))
      (max-rewinds := (max 1 max-rewinds))))

;;; Stage 1 Evidence/Speech-Act mutation proposal (Theorem 70).
(defstruct big-think-evidence-proposal
  ((proposal-id    : :string)
   (origin-trust   : :symbol)   ;; 'trusted-internal | 'untrusted-ingest
   (payload-digest : :string)
   (margin-bp      : :fixnum)
   (proposer       : :string)
   (endorser       : :string)
   (open-defeaters : :list)
   (live-cut       : :string))
  transparent: #t
  final: #t)

;;; One subgoal specification in a Beyond-Transformer deliberative episode.
(defstruct big-think-subgoal
  ((id                    : :string)
   (depends-on            : :list)
   (cut-pos               : :fixnum)
   (raw-think-tokens      : :fixnum)
   (condensed-lemma-text  : :string)
   (known-facts           : :list)
   (clause-facts          : :list)
   (implications          : :list)
   (contradictions        : :list)
   (goals                 : :list)
   (frontier-closed?      : :boolean)
   (opaque-frame?         : :boolean)
   (completeness-witness? : :boolean)
   (expected-voi-gain     : :real)
   (cached-tokens         : :fixnum))
  transparent: #t
  final: #t)

;;; Condensed verified Lemma produced when a subgoal clears Conformal Risk Semiring.
(defstruct big-think-lemma
  ((subgoal-id       : :string)
   (depends-on       : :list)
   (cut-pos          : :fixnum)
   (raw-think-tokens : :fixnum)
   (condensed-tokens : :fixnum)
   (risk-milli       : :integer)
   (lemma-text       : :string))
  transparent: #t
  final: #t)

(defstruct big-think-step-receipt
  ((step-index          : :fixnum)
   (subgoal-id          : :string)
   (action              : :symbol)
   (total-risk-milli    : :integer)
   (unsat?              : :boolean)
   (culprit-cut-pos     : :fixnum)
   (effective-turn-cost : :real)
   (condensed-tokens    : :fixnum)
   (preserved-orth-cnt  : :fixnum))
  transparent: #t
  final: #t)

(defstruct big-think-episode-report
  ((status                    : :symbol)
   (halt-reason               : :symbol)
   (steps-executed            : :fixnum)
   (corpus-total-tokens       : :integer)
   (reflected-cut-tokens      : :integer)
   (skipped-logical-pct       : :flonum)
   (quadratic-attn-reduction  : :flonum)
   (summary-loss-tokens       : :fixnum)
   (raw-think-tokens          : :fixnum)
   (condensed-lemma-tokens    : :fixnum)
   (think-compression-ratio   : :flonum)
   (culprit-rewinds           : :fixnum)
   (orthogonal-preserved      : :fixnum)
   (high-risk-blocks          : :fixnum)
   (total-risk-milli          : :integer)
   (certified-lemmas          : :list)
   (step-receipts             : :list)
   (causal-cut-plan           : :t)
   (updated-index             : :t))
  transparent: #t
  final: #t)

(def (%est-tokens (s : :string)) => :fixnum
  (max 1 (quotient (+ (string-length s) 3) 4)))

;;; Stage 1 Gate (Theorem 70): combines Speech-Act margin check (`>= min-mutate-margin-bp`)
;;; with `agentic-ai-lab` Slice 51 Quarantine-Before-Recall (`proposer != endorser`,
;;; `open-defeaters = '()`). Returns `(values admitted? memory-tier reason)`.
(def (big-think-admit-evidence-mutation
      (prop : big-think-evidence-proposal)
      endorsement-opt: (endorsement-opt #f)
      policy: (policy BigThinkPolicy.))
  (let* ((min-m (.ref policy 'min-mutate-margin-bp))
         (cand  (agentic-ai-lab-ai-agentic-context-memory-candidate
                  (big-think-evidence-proposal-proposal-id prop)
                  (big-think-evidence-proposal-origin-trust prop)
                  (big-think-evidence-proposal-payload-digest prop)
                  self-claimed-success?: #t
                  open-defeaters: (big-think-evidence-proposal-open-defeaters prop)
                  proposer: (big-think-evidence-proposal-proposer prop))))
    (cond
      ((not (context-evidence-admitted?
              (big-think-evidence-proposal-margin-bp prop)
              min-m
              (if (string=? (big-think-evidence-proposal-proposer prop)
                            (big-think-evidence-proposal-endorser prop))
                1 1)
              (if (string=? (big-think-evidence-proposal-proposer prop)
                            (big-think-evidence-proposal-endorser prop))
                1 2)
              (length (big-think-evidence-proposal-open-defeaters prop))
              (eq? (big-think-evidence-proposal-origin-trust prop) 'trusted-internal)
              (and endorsement-opt #t)))
       (cond
         ((< (big-think-evidence-proposal-margin-bp prop) min-m)
          (values #f 'quarantined 'speech-act-margin-below-threshold))
         ((string=? (big-think-evidence-proposal-proposer prop)
                    (big-think-evidence-proposal-endorser prop))
          (values #f 'quarantined 'self-endorsement-forbidden))
         ((pair? (big-think-evidence-proposal-open-defeaters prop))
          (values #f 'quarantined 'open-defeaters-block-promotion))
         (else
          (values #f 'quarantined 'missing-independent-endorsement))))
      (endorsement-opt
       (let ((dec (agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                    cand (big-think-evidence-proposal-live-cut prop) endorsement-opt)))
         (values (.ref dec 'promoted?) (.ref dec 'memory-tier) (.ref dec 'reason))))
      (else
       (values #t 'recallable 'trusted-internal-admitted)))))

;;; Theorem 75 exact decision lattice.
(def (big-think-decide-action
      (unsat? : :boolean)
      (all-goals-solved? : :boolean)
      (completeness-witness? : :boolean)
      (total-risk-milli : :integer)
      (tau-cert-milli : :integer)
      (step : :fixnum)
      (max-steps : :fixnum)
      (expected-voi-gain : :real)
      (prompt-tokens : :fixnum)
      (cached-tokens : :fixnum)
      (gen-tokens : :fixnum)
      policy: (policy BigThinkPolicy.))
  => :symbol
  (cond
    (unsat? 'culprit-rewind)
    ((and all-goals-solved?
          completeness-witness?
          (<= total-risk-milli tau-cert-milli))
     'certify-close)
    ((>= step max-steps) 'step-cap-fuse)
    ((not (ge.epistemic-kv-aware-continue?
           expected-voi-gain prompt-tokens cached-tokens gen-tokens
           base-cost: (.ref policy 'base-turn-cost)
           prefill-unit-cost: (.ref policy 'prefill-unit-cost)
           decode-unit-cost: (.ref policy 'decode-unit-cost)))
     'voi-halt)
    (else 'continue-think)))

;;; Stage 6A: Condenses a solved subgoal's raw `<think>` exploration into a
;;; compact Lemma (`condensed-tokens <= raw-think-tokens`, Theorem 74) and
;;; optionally appends it incrementally into `epistemic-org-graph-index`
;;; (`epistemic-index-append-node!`) for instant future ISO GQL recall!
(def (big-think-condense-subgoal
      (sg : big-think-subgoal)
      (risk-milli : :integer)
      index-opt: (index-opt #f)
      ctx-opt:   (ctx-opt #f))
  (let* ((raw-toks (max 1 (big-think-subgoal-raw-think-tokens sg)))
         (ltxt     (big-think-subgoal-condensed-lemma-text sg))
         (ctoks    (min raw-toks (%est-tokens ltxt)))
         (lemma    (make-big-think-lemma
                     (big-think-subgoal-id sg)
                     (big-think-subgoal-depends-on sg)
                     (big-think-subgoal-cut-pos sg)
                     raw-toks ctoks risk-milli ltxt))
         (next-idx
          (if (and (epistemic-org-graph-index? index-opt)
                   (epistemic-mvcc-query-ctx? ctx-opt))
            (let* ((sid   (big-think-subgoal-id sg))
                   (rbytes (u8vector-length (string->utf8 ltxt)))
                   (nd    (make-epistemic-org-node
                            sid #f sid 1 1
                            (string-append "Certified Lemma " sid)
                            '("certified_lemma" "big_think")
                            (list (cons "RISK_MILLI" (number->string risk-milli))
                                  (cons "WITNESS_DIGEST" (string-append "conformal-" sid)))
                            '() '() '() #t
                            +EPISTEMIC-MODE-COMMITTED+
                            (epistemic-mvcc-query-ctx-active-branch ctx-opt)
                            0 999912312359
                            (epistemic-mvcc-query-ctx-query-kt ctx-opt)
                            +AUTHORITY-DISTILLED-RULE+
                            (epistemic-mvcc-query-ctx-tenant ctx-opt)
                            rbytes rbytes (min rbytes 48)
                            (big-think-subgoal-goals sg)))
                   (edges (map (lambda (dep)
                                 (make-epistemic-lateral-edge
                                   dep sid 'depends-on
                                   +EPISTEMIC-MODE-COMMITTED+
                                   (epistemic-mvcc-query-ctx-active-branch ctx-opt)
                                   0 999912312359
                                   (epistemic-mvcc-query-ctx-query-kt ctx-opt)))
                               (big-think-subgoal-depends-on sg))))
              (epistemic-index-append-node! index-opt nd edges))
            index-opt)))
    (values lemma next-idx)))

;;; Stage 6A (Theorem 74): Surgical causal-cone culprit rewind.
;;; Computes transitive `Cone^+(culprit-id)` over `big-think-lemma-depends-on`,
;;; invalidating ONLY culprit-cone lemmas while preserving 100% of causally
;;; orthogonal verified lemmas.
(def (big-think-surgical-culprit-rewind (lemmas : :list) (culprit-id : :string))
  (let ((rev-adj (make-hash-table))
        (dirty   (make-hash-table)))
    (for-each
     (lambda (l)
       (let ((lid (big-think-lemma-subgoal-id l)))
         (for-each
          (lambda (dep)
            (hash-put! rev-adj dep (cons lid (or (hash-get rev-adj dep) '()))))
          (big-think-lemma-depends-on l))))
     lemmas)
    (let lp ((q (list culprit-id)))
      (unless (null? q)
        (let ((u (car q)))
          (if (hash-get dirty u)
            (lp (cdr q))
            (begin
              (hash-put! dirty u #t)
              (lp (append (cdr q) (or (hash-get rev-adj u) '()))))))))
    (let* ((surviving (filter (lambda (l) (not (hash-get dirty (big-think-lemma-subgoal-id l)))) lemmas))
           (dropped   (filter (lambda (l) (and (hash-get dirty (big-think-lemma-subgoal-id l)) #t)) lemmas))
           (pres-toks (foldl (lambda (l s) (+ s (big-think-lemma-condensed-tokens l))) 0 surviving))
           (lost-toks (foldl (lambda (l s) (+ s (big-think-lemma-condensed-tokens l))) 0 dropped)))
      (values surviving dropped pres-toks lost-toks))))

;;; Runs a full 6-Stage Beyond-Transformer Big-Think episode over a real
;;; `epistemic-org-graph-index` + `epistemic-mvcc-query-ctx` + ISO GQL / Org S-Expr query!
(def (big-think-run-episode!
      (idx : epistemic-org-graph-index)
      (ctx : epistemic-mvcc-query-ctx)
      raw-gql-or-sexpr-query
      (subgoals : :list)
      policy:           (policy BigThinkPolicy.)
      max-hops:         (max-hops : :fixnum := 2)
      lineage-epoch:    (lineage-epoch : :fixnum := 1)
      sediment-lemmas?: (sediment-lemmas? : :boolean := #t))
  => big-think-episode-report
  (let* ((cut-plan    (epistemic-resolve-causal-cut
                        idx ctx raw-gql-or-sexpr-query
                        max-hops: max-hops
                        lateral-rels: +MEMORY-ALL-LATERAL-RELS+))
         (corpus-toks (epistemic-causal-cut-plan-logical-est-tokens cut-plan))
         (cut-toks    (epistemic-causal-cut-plan-active-cut-est-tokens cut-plan))
         (skip-pct    (epistemic-causal-cut-plan-skipped-logical-pct cut-plan))
         (comp-q      (if (> cut-toks 0)
                        (fl/ (exact->inexact corpus-toks) (exact->inexact cut-toks))
                        1.0))
         (quad-red    (fl* comp-q comp-q))
         (tau-cert    (.ref policy 'tau-cert-milli))
         (max-steps   (.ref policy 'max-steps))
         (cur-idx     idx)
         (lemmas      '())
         (receipts    '())
         (raw-total   0)
         (cond-total  0)
         (rewinds     0)
         (orth-pres   0)
         (hr-blocks   0)
         (cum-risk    0)
         (step        0)
         (halt-reason 'episode-complete)
         (status      'completed))
    (let lp ((sgs subgoals))
      (when (pair? sgs)
        (let* ((sg   (car sgs))
               (rep  (ascent-evaluate-conformal-semiring
                       (big-think-subgoal-known-facts sg)
                       (big-think-subgoal-clause-facts sg)
                       (big-think-subgoal-implications sg)
                       (big-think-subgoal-contradictions sg)
                       (big-think-subgoal-goals sg)
                       lineage-epoch: lineage-epoch
                       tau-cert-milli: tau-cert
                       frontier-closed?: (big-think-subgoal-frontier-closed? sg)
                       opaque-frame?: (big-think-subgoal-opaque-frame? sg)
                       completeness-witness?: (big-think-subgoal-completeness-witness? sg)))
               (unsat?   (ascent-conformal-report-unsat? rep))
               (all-ok?  (and (pair? (big-think-subgoal-goals sg))
                              (= (length (ascent-conformal-report-solved-goals rep))
                                 (length (big-think-subgoal-goals sg)))))
               (wit-ok?  (and (big-think-subgoal-frontier-closed? sg)
                              (not (big-think-subgoal-opaque-frame? sg))
                              (big-think-subgoal-completeness-witness? sg)))
               (risk     (ascent-conformal-report-total-risk-milli rep))
               (ptoks    (+ cut-toks cond-total))
               (ctoks    (big-think-subgoal-cached-tokens sg))
               (gtoks    (big-think-subgoal-raw-think-tokens sg))
               (eff-cost (ge.epistemic-effective-turn-cost
                           ptoks ctoks gtoks
                           base-cost: (.ref policy 'base-turn-cost)
                           prefill-unit-cost: (.ref policy 'prefill-unit-cost)
                           decode-unit-cost: (.ref policy 'decode-unit-cost)))
               (act      (big-think-decide-action
                           unsat? all-ok? wit-ok? risk tau-cert step max-steps
                           (big-think-subgoal-expected-voi-gain sg)
                           ptoks ctoks gtoks policy: policy)))
          (set! step (+ step 1))
          (set! raw-total (+ raw-total (big-think-subgoal-raw-think-tokens sg)))
          (case act
            ((certify-close)
             (let-values (((lem nidx)
                           (big-think-condense-subgoal
                             sg risk
                             index-opt: (and sediment-lemmas? cur-idx)
                             ctx-opt: ctx)))
               (set! cur-idx nidx)
               (set! lemmas (append lemmas (list lem)))
               (set! cond-total (+ cond-total (big-think-lemma-condensed-tokens lem)))
               (set! cum-risk (ascent-risk-otimes cum-risk risk))
               (set! receipts
                     (cons (make-big-think-step-receipt
                             step (big-think-subgoal-id sg) act risk #f 0 eff-cost
                             (big-think-lemma-condensed-tokens lem) (length lemmas))
                           receipts))
               (if (null? (cdr sgs))
                 (begin (set! status 'certified-closed) (set! halt-reason 'conformal-fixpoint-certified))
                 (lp (cdr sgs)))))
            ((culprit-rewind)
             (let* ((culp-cut (ascent-conformal-report-culprit-cut-pos rep))
                    (culp-lem (find (lambda (l) (= (big-think-lemma-cut-pos l) culp-cut)) lemmas))
                    (culp-id  (if culp-lem (big-think-lemma-subgoal-id culp-lem) (big-think-subgoal-id sg))))
               (let-values (((surv _drop _pt _lt) (big-think-surgical-culprit-rewind lemmas culp-id)))
                 (set! rewinds (+ rewinds 1))
                 (set! lemmas surv)
                 (set! orth-pres (+ orth-pres (length surv)))
                 (set! receipts
                       (cons (make-big-think-step-receipt
                               step (big-think-subgoal-id sg) act risk #t culp-cut eff-cost
                               0 (length surv))
                             receipts))
                 (if (or (>= rewinds (.ref policy 'max-rewinds)) (null? (cdr sgs)))
                   (begin (set! status 'rewound) (set! halt-reason 'culprit-cone-rewound))
                   (lp (cdr sgs))))))
            ((voi-halt)
             (set! receipts
                   (cons (make-big-think-step-receipt
                           step (big-think-subgoal-id sg) act risk #f 0 eff-cost 0 (length lemmas))
                         receipts))
             (set! status 'halted-voi)
             (set! halt-reason 'kv-discounted-voi-below-cost))
            ((step-cap-fuse)
             (set! receipts
                   (cons (make-big-think-step-receipt
                           step (big-think-subgoal-id sg) act risk #f 0 eff-cost 0 (length lemmas))
                         receipts))
             (set! status 'halted-step-cap)
             (set! halt-reason 'max-steps-reached))
            (else
             (set! hr-blocks (+ hr-blocks 1))
             (set! receipts
                   (cons (make-big-think-step-receipt
                           step (big-think-subgoal-id sg) act risk #f 0 eff-cost 0 (length lemmas))
                         receipts))
             (if (null? (cdr sgs))
               (begin (set! status 'blocked-uncertified) (set! halt-reason 'conformal-risk-or-witness-blocked))
               (lp (cdr sgs))))))))
    (let ((comp-ratio (if (> cond-total 0)
                        (fl/ (exact->inexact raw-total) (exact->inexact cond-total))
                        1.0)))
      (make-big-think-episode-report
        status halt-reason step
        corpus-toks cut-toks skip-pct quad-red
        (epistemic-causal-cut-plan-summary-loss-tokens cut-plan)
        raw-total cond-total comp-ratio
        rewinds orth-pres hr-blocks cum-risk
        lemmas (reverse receipts) cut-plan cur-idx))))
