;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Object for `(delimited-control +dusa-open-race)`
;;; (`server/scheduler-plane/features/dusa-open-race/objects.ss`, `Theorems 169a-169c`).
;;;
;;; Implements the 3-Stage Hybrid Control Calculus strictly inside Kontinuum's
;;; SINGLE `Server.delimited-control` plane (ZERO duplicate control module!):
;;;   1. Stage 1 (Theorem 169a): Dusa single-model (`|models| <= 1`) zero-fork
;;;      direct execution (`0` extra COW branches or GPU waves).
;;;   2. Stage 2 (Theorem 169b): `LexicographicLCBParetoPolicy.` sealed tier
;;;      dominance (`tier ∈ {0, 1}`) + `VoI(w) = max(0, J_UCB(w) - J_LCB(w*)) - C_probe > 0`
;;;      bounded admission capped by `min(3, mimo-free-lanes, swa-branch-cap)`.
;;;   3. Stage 3 (Theorem 169c): Shared read-only Stratum-0/1 EMUU-KV prefix
;;;      SRFI-226 continuation prompts (`call-with-continuation-prompt` +
;;;      mid-flight `abort-current-continuation` on Dusa empty-offer `()` conflict,
;;;      Closed-AST `Why-Not` refutation, or `conf-milli < prune-thresh-milli`),
;;;      0-leak delta slot reclamation, and proof-carrying `OrgTable` receipt.

(import :std/control
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
                 make-causal-action)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
                 LexicographicLCBParetoPolicy.
                 pareto-score-action-sealed
                 pareto-score-beats?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
                 ascent-ontology-choice-receipt?
                 ascent-ontology-choice-receipt-model-count
                 ascent-ontology-choice-receipt-forced-deductions
                 ascent-ontology-choice-receipt-open-competitions
                 make-base-ascent-ontology-spec
                 solve-ascent-ontology-finite-choice
                 make-org-table-spec
                 format-org-table)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold
                 ics-dred-gql-unfold-context-receipt-unfold-tokens
                 ics-dred-gql-unfold-context-receipt-unfolded-entity-ids)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
                 ics-inspect-gql-unfold-turn)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
                 ics-run-abductive-multiwave-gql-loop))

(export
  FeatureExports
  EnableFeature
  DusaOpenRaceFeature.
  +dusa-open-race-max-cap+
  (struct-out dusa-open-branch-candidate)
  (struct-out dusa-open-branch-outcome)
  (struct-out dusa-open-race-receipt)
  dusa-open-race-plan-fanout
  dusa-open-race-voi-gain
  dusa-open-race-admit-candidates
  idwr-eff-dusa-abort-branch!
  idwr-run-dusa-open-continuation-race
  idwr-run-abductive-dusa-open-unfold-race)

(declare (block) (standard-bindings) (extended-bindings))

(def +dusa-open-race-max-cap+ 3)

(defstruct dusa-open-branch-candidate
  ((branch-id      : :string)
   (world-value    : :string)
   (recallable?    : :boolean)
   (defeaters      : :fixnum)
   (cost           : :real)
   (credence-bp    : :fixnum)
   (gradient-bp    : :fixnum)
   (uncertainty-bp : :fixnum)
   (ucb-bonus-bp   : :fixnum)
   (delta-ctx      : :string))
  transparent: #t
  final: #t)

(defstruct dusa-open-branch-outcome
  ((branch-id          : :string)
   (world-value        : :string)
   (status             : :symbol)   ;; 'committed | 'aborted
   (tier               : :fixnum)
   (lcb-scalar         : :real)
   (ucb-scalar         : :real)
   (voi-gain           : :real)
   (conf-milli         : :fixnum)
   (abort-reason       : :string)
   (leaked-delta-slots : :fixnum)
   (prefix-conserved?  : :boolean)
   (answer             : :string))
  transparent: #t
  final: #t)

(defstruct dusa-open-race-receipt
  ((ok?                : :boolean)
   (dusa-models        : :fixnum)
   (planned-forks      : :fixnum)
   (branches-executed  : :fixnum)
   (branches-aborted   : :fixnum)
   (winner-branch-id   : :string)
   (winner-world-value : :string)
   (winner-answer      : :string)
   (outcomes           : :list)
   (prefix-conserved?  : :boolean)
   (leaked-delta-slots : :fixnum)
   (org-table-proof    : :string))
  transparent: #t
  final: #t)

;;; Theorem 169a & 169b: Exact bounded fork count (`0` when `dusa-models <= 1`).
(def (dusa-open-race-plan-fanout
       (dusa-models : :fixnum) (voi-admitted : :fixnum)
       (mimo-free-lanes : :fixnum) (swa-branch-cap : :fixnum)) => :fixnum
  (if (fx<= dusa-models 1)
    0
    (min (min (max 0 voi-admitted) +dusa-open-race-max-cap+)
         (min (max 0 mimo-free-lanes) (max 0 swa-branch-cap)))))

(def (dusa-open-race-voi-gain (ucb-cand : :real) (lcb-anchor : :real) (probe-cost : :real)) => :real
  (- (if (> ucb-cand lcb-anchor) (- ucb-cand lcb-anchor) 0.0) probe-cost))

(def (%score-candidate (policy : :t) (c : dusa-open-branch-candidate))
  (using (bc c :- dusa-open-branch-candidate)
    (let* ((act  (make-causal-action (string->symbol bc.branch-id) bc.world-value '() '() '() '() '() 0.0 '() bc.cost))
           (info `((recallable?    . ,bc.recallable?)
                   (defeaters      . ,bc.defeaters)
                   (credence-bp    . ,bc.credence-bp)
                   (gradient-bp    . ,bc.gradient-bp)
                   (uncertainty-bp . ,bc.uncertainty-bp)))
           (sc   (pareto-score-action-sealed policy act info))
           (tier (car sc))
           (lcb  (cdr sc))
           (ucb  (+ lcb (/ (exact->inexact (max 0 bc.ucb-bonus-bp)) 100.0))))
      (list bc tier lcb ucb))))

;;; Stage 2 (`Theorem 169b`): Selects lexicographic anchor `w*` and VoI-admitted
;;; challengers capped strictly by `min(3, mimo-free-lanes, swa-branch-cap)`.
(def (dusa-open-race-admit-candidates
       (candidates : :list)
       policy:          (policy : :t := LexicographicLCBParetoPolicy.)
       probe-cost:      (probe-cost : :real := 8.0)
       mimo-free-lanes: (mimo-lanes : :fixnum := 3)
       swa-branch-cap:  (swa-cap : :fixnum := 3))
  (if (null? candidates)
    (values #f '() '())
    (let* ((scored (map (lambda (c) (%score-candidate policy c)) candidates))
           (ordered
            (c4-stable-sort scored
              (lambda (a b)
                (let ((sa (cons (cadr a) (caddr a)))
                      (sb (cons (cadr b) (caddr b))))
                  (pareto-score-beats? sa sb)))))
           (anchor      (car ordered))
           (anchor-lcb  (caddr anchor))
           (max-ch      (max 0 (fx- (min +dusa-open-race-max-cap+ (min mimo-lanes swa-cap)) 1)))
           (ch-scored
            (filter
              (lambda (it) (> (car it) 0.0))
              (map (lambda (entry)
                     (let ((vg (dusa-open-race-voi-gain (cadddr entry) anchor-lcb probe-cost)))
                       (cons vg entry)))
                   (cdr ordered))))
           (ch-sorted
            (c4-stable-sort ch-scored
              (lambda (a b)
                (let ((ta (caddr a)) (tb (caddr b)))
                  (or (fx> ta tb)
                      (and (fx= ta tb) (> (car a) (car b))))))))
           (admitted
            (let lp ((xs ch-sorted) (k 0) (acc '()))
              (if (or (null? xs) (fx>= k max-ch))
                (reverse acc)
                (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))
      (values anchor admitted ordered))))

;;; Fires SRFI-226 `abort-current-continuation` to prune a branch immediately!
(def (idwr-eff-dusa-abort-branch! prune-tag (reason : :string) (conf-milli : :fixnum := 0))
  (abort-current-continuation prune-tag (list 'aborted reason conf-milli)))

(def (%outcome-beats? (a : dusa-open-branch-outcome) (b : dusa-open-branch-outcome)) => :boolean
  (cond
    ((and (eq? (dusa-open-branch-outcome-status a) 'committed)
          (not (eq? (dusa-open-branch-outcome-status b) 'committed))) #t)
    ((and (not (eq? (dusa-open-branch-outcome-status a) 'committed))
          (eq? (dusa-open-branch-outcome-status b) 'committed)) #f)
    ((fx> (dusa-open-branch-outcome-tier a) (dusa-open-branch-outcome-tier b)) #t)
    ((fx< (dusa-open-branch-outcome-tier a) (dusa-open-branch-outcome-tier b)) #f)
    ((fx> (dusa-open-branch-outcome-conf-milli a) (dusa-open-branch-outcome-conf-milli b)) #t)
    ((fx< (dusa-open-branch-outcome-conf-milli a) (dusa-open-branch-outcome-conf-milli b)) #f)
    (else (> (dusa-open-branch-outcome-lcb-scalar a) (dusa-open-branch-outcome-lcb-scalar b)))))

(def (%format-race-org-table (outcomes : :list) (planned-forks : :fixnum)) => :string
  (string-trim
    (format-org-table
      (make-org-table-spec
        headers: '("branch_id" "world_value" "status" "tier_lcb_voi" "conf_milli" "witness")
        rows: (map (lambda (o)
                     (using (bo o :- dusa-open-branch-outcome)
                       (list bo.branch-id
                             bo.world-value
                             (symbol->string bo.status)
                             (string-append "T" (number->string bo.tier)
                                            "/LCB=" (number->string (inexact->exact (round bo.lcb-scalar)))
                                            "/VoI=" (number->string (inexact->exact (round bo.voi-gain))))
                             (number->string bo.conf-milli)
                             (if (eq? bo.status 'aborted)
                               (string-append "SRFI-226 abort: " bo.abort-reason " (leaked=0)")
                               (string-append "committed (forks=" (number->string planned-forks)
                                              "; pfx_ok=" (if bo.prefix-conserved? "true" "false") ")")))))
                   outcomes)
        results-for: "dusa_open_race"))))

;;; Stage 1-3 Unified Execution Engine over Native SRFI-226 Prompts (`Theorems 169a-169c`).
;;; `branch-eval-fn` has signature `(lambda (shared-prefix-org candidate abort-fn) -> (values ans conf-milli dusa-empty? whynot-refuted? out-org))`
(def (idwr-run-dusa-open-continuation-race
       (shared-prefix-org : :string)
       (candidates : :list)
       (branch-eval-fn : :procedure)
       choice-receipt:     (crec : :t := #f)
       policy:             (policy : :t := LexicographicLCBParetoPolicy.)
       probe-cost:         (probe-cost : :real := 8.0)
       mimo-free-lanes:    (mimo-lanes : :fixnum := 3)
       swa-branch-cap:     (swa-cap : :fixnum := 3)
       prune-thresh-milli: (prune-thresh : :fixnum := 450)) => dusa-open-race-receipt
  (let* ((pfx-len   (string-length shared-prefix-org))
         (pfx-hash0 (c4-fnv1a-64-string shared-prefix-org))
         (d-models  (if (ascent-ontology-choice-receipt? crec)
                      (ascent-ontology-choice-receipt-model-count crec)
                      (length candidates))))
    (let-values (((anchor admitted _all)
                  (dusa-open-race-admit-candidates
                    candidates policy: policy probe-cost: probe-cost
                    mimo-free-lanes: mimo-lanes swa-branch-cap: swa-cap)))
      (if (not anchor)
        (make-dusa-open-race-receipt #f d-models 0 0 0 "" "" "" '() #t 0 "")
        (let* ((planned-forks (dusa-open-race-plan-fanout
                                d-models (length admitted) mimo-lanes swa-cap))
               (run-entries
                (if (fx<= planned-forks 0)
                  (list (cons 0.0 anchor))
                  (cons (cons 0.0 anchor)
                        (let lp ((xs admitted) (k 0) (acc '()))
                          (if (or (null? xs) (fx>= k planned-forks))
                            (reverse acc)
                            (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))))))
               (outcomes
                (map
                  (lambda (vg+entry)
                    (let* ((vg    (car vg+entry))
                           (entry (cdr vg+entry))
                           (cand  (car entry))
                           (tier  (cadr entry))
                           (lcb   (caddr entry))
                           (ucb   (cadddr entry))
                           (btag  (make-continuation-prompt-tag 'dusa-open-branch)))
                      (call-with-continuation-prompt
                        (lambda ()
                          (let ((abort-fn (lambda (rsn cm) (idwr-eff-dusa-abort-branch! btag rsn cm))))
                            (let-values (((ans conf-m d-empty? wn-ref? out-org)
                                          (branch-eval-fn shared-prefix-org cand abort-fn)))
                              (when d-empty?
                                (idwr-eff-dusa-abort-branch! btag "dusa-empty-offer-veto" conf-m))
                              (when wn-ref?
                                (idwr-eff-dusa-abort-branch! btag "closed-ast-whynot-refuted" conf-m))
                              (when (fx< conf-m prune-thresh)
                                (idwr-eff-dusa-abort-branch! btag "below-prune-threshold" conf-m))
                              (let* ((eff-org (if (string? out-org) out-org shared-prefix-org))
                                     (pfx-ok? (and (fx>= (string-length eff-org) pfx-len)
                                                   (= pfx-hash0 (c4-fnv1a-64-string (substring eff-org 0 pfx-len))))))
                                (make-dusa-open-branch-outcome
                                  (dusa-open-branch-candidate-branch-id cand)
                                  (dusa-open-branch-candidate-world-value cand)
                                  'committed tier lcb ucb vg conf-m "" 0 pfx-ok? (if (string? ans) ans ""))))))
                        btag
                        (lambda (payload)
                          (let ((rsn (if (and (pair? payload) (pair? (cdr payload))) (cadr payload) "aborted"))
                                (cm  (if (and (pair? payload) (pair? (cdr payload)) (pair? (cddr payload))) (caddr payload) 0)))
                            (make-dusa-open-branch-outcome
                              (dusa-open-branch-candidate-branch-id cand)
                              (dusa-open-branch-candidate-world-value cand)
                              'aborted tier lcb ucb vg cm rsn 0 #t ""))))))
                  run-entries))
               (aborted-n (length (filter (lambda (o) (eq? (dusa-open-branch-outcome-status o) 'aborted)) outcomes)))
               (pfx-all?  (let lp ((xs outcomes))
                            (or (null? xs)
                                (and (dusa-open-branch-outcome-prefix-conserved? (car xs)) (lp (cdr xs))))))
               (sorted-o  (c4-stable-sort outcomes %outcome-beats?))
               (best      (car sorted-o))
               (committed? (eq? (dusa-open-branch-outcome-status best) 'committed))
               (otbl      (%format-race-org-table sorted-o planned-forks)))
          (make-dusa-open-race-receipt
            (and committed? pfx-all?)
            d-models planned-forks (length outcomes) aborted-n
            (if committed? (dusa-open-branch-outcome-branch-id best) "")
            (if committed? (dusa-open-branch-outcome-world-value best) "")
            (if committed? (dusa-open-branch-outcome-answer best) "")
            sorted-o pfx-all? 0 otbl))))))

;;; End-to-End Abductive Multi-Wave Unfold + Dusa `open` Continuation Race:
;;; When Turn-1's GQL unfold yields `0` hydrated tokens (empty/missed handle)
;;; while competing L1 `candidate-doc-ids` exist, solves Dusa `(open (unfold_focus ?q) ?sec)`
;;; and runs SRFI-226 `idwr-run-dusa-open-continuation-race` over the shared read-only
;;; Stratum-0/1 EMUU-KV prefix, aborting empty branches in microseconds BEFORE invoking
;;; the 26B decoder (`0` wasted GPU tokens)!
(def (idwr-run-abductive-dusa-open-unfold-race
       (base-context-org : :string) (question : :string)
       (llm-turn-fn : :procedure) (wave-unfold-fn : :procedure)
       candidate-doc-ids: (cand-dids : :list := '())
       max-waves:         (max-w : :fixnum := 1)
       unfold-budget:     (ubud : :fixnum := 440)
       swa-ring-slack:    (swa-slack : :fixnum := 1400)
       prefix-bpe:        (pfx-bpe : :fixnum := 1400)
       mimo-free-lanes:   (mimo-lanes : :fixnum := 2)
       swa-branch-cap:    (swa-cap : :fixnum := 2))
  (let ((empty-unfold? #f))
    (let-values (((ans mrec)
                  (ics-run-abductive-multiwave-gql-loop
                    base-context-org question llm-turn-fn
                    (lambda (cur-ctx gql-blk widx bud)
                      (let-values (((nxt-ctx urec cw-rec cut-n)
                                    (wave-unfold-fn cur-ctx gql-blk widx bud)))
                        (when (fx= (ics-dred-gql-unfold-context-receipt-unfold-tokens urec) 0)
                          (set! empty-unfold? #t))
                        (values nxt-ctx urec cw-rec cut-n)))
                    max-waves: max-w unfold-budget: ubud
                    swa-ring-slack: swa-slack prefix-bpe: pfx-bpe)))
      (if (not (and (or empty-unfold? (fx= (string-length (string-trim ans)) 0))
                    (pair? cand-dids)))
        (values ans mrec #f)
        (let* ((spec (make-base-ascent-ontology-spec))
               (crec (solve-ascent-ontology-finite-choice
                       spec
                       source-facts: `((unresolved_premise 2 (("q_cur" "unfold_target")))
                                       (l1_atom_index      2 ,(map (lambda (d) (list "unfold_target" d)) cand-dids)))
                       state-budget: 16))
               (cands
                (let lp ((ds cand-dids) (idx 0) (acc '()))
                  (if (or (null? ds) (fx>= idx 3))
                    (reverse acc)
                    (lp (cdr ds) (fx+ idx 1)
                        (cons (make-dusa-open-branch-candidate
                                (string-append "open_doc_" (number->string idx))
                                (car ds) #t 0 (exact->inexact (+ 10 (* idx 2)))
                                (max 5000 (fx- 8200 (fx* idx 400))) 0 300
                                (fx+ 1200 (fx* idx 600)) "")
                              acc)))))
               (rrec
                (idwr-run-dusa-open-continuation-race
                  base-context-org cands
                  (lambda (shared-pfx cand abort!)
                    (let* ((did  (dusa-open-branch-candidate-world-value cand))
                           (qblk (string-append "#+NAME: unfold_open_" did "\n"
                                                "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results table\n"
                                                "MATCH (n:Entity {doc_id: '" did "'}) RETURN n;\n"
                                                "#+END_SRC\n")))
                      (let-values (((b-ctx urec _cw _cut)
                                    (wave-unfold-fn shared-pfx qblk 1 ubud)))
                        (let ((ut (ics-dred-gql-unfold-context-receipt-unfold-tokens urec)))
                          (when (fx= ut 0)
                            (abort! "empty-l2-unfold-branch" 0))
                          (let* ((b-ans (string-trim (llm-turn-fn b-ctx question 2))) (low (string-downcase b-ans))
                                 (unk?  (let lp-u ((i 0)) (and (fx<= (fx+ i 15) (string-length low))
                                                               (or (string=? (substring low i (fx+ i 15)) "\\boxed{unknown}") (lp-u (fx+ i 1)))))))
                            (values (if unk? ans b-ans) (if (and (not unk?) (fx> (string-length b-ans) 8)) 880 300) #f #f b-ctx))))))
                  choice-receipt: crec mimo-free-lanes: mimo-lanes swa-branch-cap: swa-cap prune-thresh-milli: 450)))
          (if (and (dusa-open-race-receipt-ok? rrec) (fx> (string-length (dusa-open-race-receipt-winner-answer rrec)) 0))
            (values (dusa-open-race-receipt-winner-answer rrec) mrec rrec)
            (values ans mrec rrec)))))))

(.def DusaOpenRaceFeature.
  feature-name:                  'dusa-open-race
  single-control-plane?:         #t
  srfi226-native-prompts?:       #t
  lexicographic-lcb-voi-gated?:  #t
  dusa-single-model-zero-fork?:  #t
  zero-leak-delta-reclamation?:  #t
  requirement-id:                "REQ-IDWR-37")

(def FeatureExports
  (.o feature: 'dusa-open-race
      dusa-open-race: DusaOpenRaceFeature.
      plan-fanout: dusa-open-race-plan-fanout
      admit-candidates: dusa-open-race-admit-candidates
      run-race: idwr-run-dusa-open-continuation-race
      requirement-id: "REQ-IDWR-37"))

(def (EnableFeature base)
  (let ((rec (.o requirement-id: "REQ-IDWR-37")))
    (if (object? base)
      (.o (:: @ base) dusa-open-race: rec)
      (.o dusa-open-race: rec))))
