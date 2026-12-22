;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Three-Pillar Pure Reasoning Causality Core (`TemporalCausality` + `Evidence` +
;;; `Lineage`) & Dynamic Causal-Frontier Byte-DFA Projection for `Evolution.Optimizing`
;;; (`reasoning/evolution/features/optimizer/causal-context.ss`).
;;;
;;; Clean Responsibility Boundary (Rule 7 & Rule 8, `REASONING_IMPORTS_RUNTIME = 0`):
;;;   - Strictly Layer 6 (`Reasoning.{temporal-causality, evidence, lineage} ->
;;;     Reasoning.evolution`): ZERO `runtime/*` imports, ZERO Org-mode string syntax,
;;;     ZERO `display` context concatenation!
;;;   - Unifies all 3 pure `Reasoning` causality pillars:
;;;       1. `Reasoning.temporal-causality`: `epistemic-org-graph-index`,
;;;          `EpistemicMemoryBeliefReviser.` (Well-Founded Kleene LFP DReD),
;;;          `OrgGraphSearchIndex.` S-Expr queries, `IsoGqlOrgTranslator.` (`sexpr->gql-source`).
;;;       2. `Reasoning.evidence`: `evidence-store-seal!` Rank-3 SHA-256 sealing
;;;          of every evaluated hardware measurement report.
;;;       3. `Reasoning.lineage`: `causal-lineage-session` (`:gerbil-ascent`
;;;          Datalog DAG oracle `causal-lineage-verify-dag` + Seam 3 Immortal 60-bit
;;;          `noneOf` negative fingerprint ban table surviving milestone seals & excisions).
;;;   - `Runtime.InferenceContext` (`features/reasoning-causality/` +
;;;     `features/structural-context-feed/`) implements the narrow-waist CLOS-MOP
;;;     `StructuralContextFeedPort.` downward to deliver multi-mode Org+C4+GQL Feeds.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        "types.ss"
        "pareto-frontier.ss")

(export
  +causal-frontier-default-max-moves+
  +causal-hypothesis-ascii-pattern+
  +causal-opt-grounded-cone-sexpr+
  causal-opt-cfg-digest
  causal-opt-cfg-fp60
  causal-opt-last-constraint-rev-iter
  causal-opt-taboo-key
  causal-opt-taboo-fp60
  causal-opt-spec-node-id
  causal-opt-trial-node-id
  causal-opt-incumbent-node-id
  causal-opt-taboo-node-id
  causal-opt-mvcc-ctx
  causal-opt-init!
  causal-opt-record-step!
  causal-opt-config-tried?
  causal-opt-axis-taboo?
  causal-opt-retracted-incumbents
  causal-opt-retracted-taboos
  causal-opt-grounded-visible-ids
  causal-opt-grounded-cone-gql
  causal-opt-verify-lineage-dag
  causal-opt-lineage-telemetry
  causal-optimizer-action-frontier
  extract-canonical-assistant-turn
  causal-opt-stratum0-json-payload
  causal-opt-stratum1-delta-json-payload
  causal-frontier-lookup-move
  build-causal-frontier-json-schema
  build-optimizer-json-schema
  build-optimizer-llm-prompt
  causal-context-sealed?)

(def +causal-frontier-default-max-moves+ 12)
(def +causal-hypothesis-ascii-pattern+   "[A-Za-z0-9 ,._:=+()/-]{4,48}")
(def +causal-opt-vt-open-end+            999999999)
(def +causal-opt-fp60-mask+              #x0FFFFFFFFFFFFFFF)
(def +causal-opt-grounded-cone-sexpr+
  '(or (tag "opt_spec") (tag "opt_incumbent") (tag "opt_taboo")))

;; -------------------------------------------------------------------------
;; 1. Canonical 60-Bit Fingerprints, Node IDs & Pure Value Helpers
;; -------------------------------------------------------------------------

(def (%cc-sexpr->str x) => :string (call-with-output-string (lambda (p) (write x p))))
(def (%cc-fmt-dec x) => :string
  (if (not (and (real? x) (finite? x))) "NaN"
    (let* ((s (inexact->exact (round (fl* (exact->inexact x) 100.0))))
           (a (abs s)) (w (quotient a 100)) (f (remainder a 100)))
      (string-append (if (< s 0) "-" "") (number->string w) "." (if (< f 10) "0" "") (number->string f)))))
(def (%cc-fnv1a-u64 (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h 14695981039346656037 :- :integer))
      (if (fx>= i n) h
        (lp (fx+ i 1) (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211) #xFFFFFFFFFFFFFFFF))))))
(def (%cc-fnv1a-hex (s : :string)) => :string (number->string (%cc-fnv1a-u64 s) 16))
(def (%cc-fp60 (tag : :string) (payload : :string)) => :fixnum
  (:- (bitwise-and (%cc-fnv1a-u64 (string-append tag ":" payload)) +causal-opt-fp60-mask+) :fixnum))
(def (causal-opt-cfg-digest (cfg : :list)) => :string (%cc-fnv1a-hex (%cc-sexpr->str cfg)))
(def (causal-opt-cfg-fp60 (cfg : :list) (rev : :fixnum := 0)) => :fixnum
  (%cc-fp60 (if (fx> rev 0) (string-append "opt-cfg-r" (number->string rev)) "opt-cfg") (%cc-sexpr->str cfg)))
(def (%cc-idx-constraint-rev idx (iter : :fixnum)) => :fixnum
  (if (epistemic-org-graph-index? idx)
    (length (epistemic-index-sexpr-select-node-ids idx '(tag "opt_constraint") (causal-opt-mvcc-ctx iter)))
    0))
(def (causal-opt-last-constraint-rev-iter (sess : opt-session)) => :fixnum
  (let ((idx (opt-session-causal-index sess)))
    (if (not (epistemic-org-graph-index? idx)) 0
      (let ((cids (epistemic-index-sexpr-select-node-ids idx '(tag "opt_constraint") (causal-opt-mvcc-ctx (opt-session-iteration sess))))
            (id2r (epistemic-org-graph-index-id->rank idx))
            (nvec (epistemic-org-graph-index-nodes-vec idx)))
        (let lp ((xs cids) (mx 0))
          (if (null? xs) mx
            (let* ((rk (hash-get id2r (car xs)))
                   (vt (if (fixnum? rk) (epistemic-org-node-valid-start (vector-ref nvec rk)) 0)))
              (lp (cdr xs) (fxmax mx vt)))))))))
(def (causal-opt-taboo-key axis-sym val) => :string (string-append (symbol->string axis-sym) "=" (%cc-sexpr->str val)))
(def (causal-opt-taboo-fp60 axis-sym val) => :fixnum (%cc-fp60 "opt-taboo" (causal-opt-taboo-key axis-sym val)))
(def (causal-opt-spec-node-id spec) => :string (string-append "OPT:SPEC:" (symbol->string (.@ spec operator-name))))
(def (causal-opt-trial-node-id (iter : :fixnum)) => :string (string-append "OPT:TRIAL:" (number->string iter)))
(def (causal-opt-incumbent-node-id (iter : :fixnum)) => :string (string-append "OPT:INCUMBENT:" (number->string iter)))
(def (causal-opt-taboo-node-id axis-sym val (inc-id : :string := "")) => :string
  (if (fx> (string-length inc-id) 0)
    (string-append "OPT:TABOO:" inc-id ":" (causal-opt-taboo-key axis-sym val))
    (string-append "OPT:TABOO:" (causal-opt-taboo-key axis-sym val))))
(def (causal-opt-mvcc-ctx (iter : :fixnum)) => epistemic-mvcc-query-ctx
  (make-epistemic-mvcc-query-ctx (fx+ iter 1) (fx+ iter 1) 0 "opt-evolution" 4))

(def (%cc-axis-val->json v)
  (cond ((symbol? v) (symbol->string v))
        ((boolean? v) v)
        ((integer? v) v)
        (else (%cc-sexpr->str v))))

(def (%cc-trim (s : :string)) => :string
  (let* ((n (string-length s))
         (i (let lp ((k 0))
              (if (and (fx< k n) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx+ k 1)) k)))
         (j (let lp ((k (fx- n 1)))
              (if (and (fx>= k i) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx- k 1)) k))))
    (if (fx< j i) "" (substring s i (fx+ j 1)))))

(def (%cc-str-find-sub (hay : :string) (needle : :string))
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (eq? (fx+ j 1)))
                   (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (extract-canonical-assistant-turn (raw-text : :string) (prop : opt-proposal)) => :string
  (let* ((txt (if (string? raw-text) raw-text ""))
         (p1  (%cc-str-find-sub txt "<channel|>"))
         (p2  (%cc-str-find-sub txt "</think>"))
         (clean (cond
                  ((and (fixnum? p1) (fx>= p1 0))
                   (%cc-trim (substring txt (fx+ p1 10) (string-length txt))))
                  ((and (fixnum? p2) (fx>= p2 0))
                   (%cc-trim (substring txt (fx+ p2 8) (string-length txt))))
                  (else (%cc-trim txt)))))
    (if (fx> (string-length clean) 0)
      clean
      (let ((ov-h (make-hash-table)))
        (for-each
          (lambda (kv)
            (hash-put! ov-h (symbol->string (car kv)) (%cc-axis-val->json (cdr kv))))
          (opt-proposal-factor-overrides prop))
        (json->string
          (hash ("factor_overrides" ov-h)
                ("hypothesis" (opt-proposal-hypothesis prop))))))))

;; -------------------------------------------------------------------------
;; 2. Three-Pillar Causality Init & Commit
;;    (`TemporalCausality` + `Evidence` + `Lineage` with Immortal `noneOf`)
;; -------------------------------------------------------------------------

(def (%make-opt-org-node
       (id : :string) (parent-id : :t) (subtree-id : :string)
       (level : :fixnum) (stratum : :fixnum) (title : :string)
       (tags : :list) (props : :list) (vt : :fixnum) (tx : :fixnum)
       (facts : :list)) => epistemic-org-node
  (make-epistemic-org-node
    id parent-id subtree-id level stratum title
    tags props '() '() '() #t
    +EPISTEMIC-MODE-COMMITTED+ 0
    vt +causal-opt-vt-open-end+ tx
    3 ;; Authority 3 (`[#A]`): machine-verified Rank-3 silicon / gate telemetry
    "opt-evolution"
    (fxmax 64 (string-length title)) 32 16
    facts))

(def (%make-opt-edge (src : :string) (dst : :string) (rel : :symbol) (vt : :fixnum))
  => epistemic-lateral-edge
  (make-epistemic-lateral-edge
    src dst rel +EPISTEMIC-MODE-COMMITTED+ 0 vt +causal-opt-vt-open-end+ vt))

(def (%seal-trial-evidence! (lsess : causal-lineage-session)
                            (iter : :fixnum)
                            (spec-id : :string)
                            (cand-cfg : :list)
                            (cand-rep : OperatorEvalReport)) => :void
  (let* ((es      (causal-lineage-session-estore lsess))
         (qdig    (causal-opt-cfg-fp60 cand-cfg))
         (prod    (make-producer-digest 1 0 1 1))
         (ok?     (and (OperatorEvalReport-compile-ok? cand-rep)
                       (OperatorEvalReport-audit-ok? cand-rep)
                       (OperatorEvalReport-parity-ok? cand-rep)))
         (payload (list (cons 'iteration iter)
                        (cons 'cfg cand-cfg)
                        (cons 'lat-us (OperatorEvalReport-latency-us cand-rep))
                        (cons 'bw-gb-s (OperatorEvalReport-achieved-gb-s cand-rep))
                        (cons 'passed ok?))))
    (evidence-store-seal!
      es qdig prod iter iter (list spec-id) ok? ok? #t 1 payload
      (causal-opt-cfg-digest cand-cfg))
    (void)))

;; Initialize all 3 pure `Reasoning` causality pillars:
;;   - Pillar 1 (`TemporalCausality`): `epistemic-org-graph-index` + DReD receipt
;;   - Pillar 2 (`Evidence`): Rank-3 SHA-256 `evidence-store` seal of baseline trial 0
;;   - Pillar 3 (`Lineage`): `causal-lineage-session` + baseline `noneOf` fingerprint ban
;; Returns `(values idx dred inc0-id lineage-sess)`.
(def (causal-opt-init! spec (base-cfg : :list) (base-rep : OperatorEvalReport))
  (let* ((spec-id  (causal-opt-spec-node-id spec))
         (tr0-id   (causal-opt-trial-node-id 0))
         (inc0-id  (causal-opt-incumbent-node-id 0))
         (cfg0-dig (causal-opt-cfg-digest base-cfg))
         (cfg0-str (%cc-sexpr->str base-cfg))
         (lat0-str (%cc-fmt-dec (OperatorEvalReport-latency-us base-rep)))
         (bw0-str  (%cc-fmt-dec (OperatorEvalReport-achieved-gb-s base-rep)))
         (lsess    (create-causal-lineage-session 8 3))
         (n-spec   (%make-opt-org-node
                     spec-id #f spec-id 1 0
                     (string-append "Operator Spec " (symbol->string (.@ spec operator-name)))
                     '("opt_spec" "stratum0")
                     (list (cons "ID" spec-id)
                           (cons "EMUU_STRATUM" "0")
                           (cons "OPERATOR" (symbol->string (.@ spec operator-name)))
                           (cons "BACKEND" (symbol->string (.@ spec backend)))
                           (cons "ROOFLINE_GB_S" (%cc-fmt-dec (.@ spec peak-bandwidth-gb-s)))
                           (cons "WITNESS_DIGEST" (%cc-fnv1a-hex spec-id)))
                     0 0
                     (list (list 'spec 'operator (.@ spec operator-name))
                           (list 'spec 'backend (.@ spec backend)))))
         (n-tr0    (%make-opt-org-node
                     tr0-id spec-id spec-id 2 1
                     (string-append "Trial 0 Baseline lat=" lat0-str "us")
                     '("opt_trial" "opt_baseline")
                     (list (cons "ID" tr0-id)
                           (cons "EMUU_STRATUM" "1")
                           (cons "CFG_DIGEST" cfg0-dig)
                           (cons "CFG_SEXPR" cfg0-str)
                           (cons "LAT_US" lat0-str)
                           (cons "BW_GB_S" bw0-str)
                           (cons "PASSED" "true")
                           (cons "LINEAGE_GEN" "0")
                           (cons "WITNESS_DIGEST" cfg0-dig))
                     0 0
                     (list (list 'trial 'cfg base-cfg)
                           (list 'trial 'lat-us (OperatorEvalReport-latency-us base-rep)))))
         (n-inc0   (%make-opt-org-node
                     inc0-id spec-id spec-id 2 1
                     (string-append "Incumbent 0 lat=" lat0-str "us")
                     '("opt_incumbent")
                     (list (cons "ID" inc0-id)
                           (cons "EMUU_STRATUM" "1")
                           (cons "CFG_DIGEST" cfg0-dig)
                           (cons "CFG_SEXPR" cfg0-str)
                           (cons "LAT_US" lat0-str)
                           (cons "LINEAGE_GEN" "0")
                           (cons "WITNESS_DIGEST" cfg0-dig))
                     0 0
                     (list (list 'incumbent 'cfg base-cfg)
                           (list 'incumbent 'lat-us (OperatorEvalReport-latency-us base-rep)))))
         (e-tr0    (%make-opt-edge spec-id tr0-id 'depends-on 0))
         (e-dep    (%make-opt-edge tr0-id inc0-id 'depends-on 0))
         (n-con0   (%make-opt-org-node
                     "OPT:CONSTRAINT:0" spec-id spec-id 2 1 "Constraint Epoch 0"
                     '("opt_constraint_base")
                     (list (cons "ID" "OPT:CONSTRAINT:0") (cons "EMUU_STRATUM" "1") (cons "CONSTRAINT_REV" "0"))
                     0 0 '((constraint-rev 0))))
         (e-con0   (%make-opt-edge spec-id "OPT:CONSTRAINT:0" 'depends-on 0))
         (nht      (make-hash-table)))
    (hash-put! nht spec-id n-spec)
    (hash-put! nht tr0-id n-tr0)
    (hash-put! nht inc0-id n-inc0)
    (hash-put! nht "OPT:CONSTRAINT:0" n-con0)
    ;; Pillar 2: Seal baseline measurement in `Reasoning.evidence`
    (%seal-trial-evidence! lsess 0 spec-id base-cfg base-rep)
    ;; Pillar 3: Ban baseline config in Lineage's Seam-3 Immortal 60-bit `noneOf` table
    (causal-lineage-ban-fingerprint! lsess (causal-opt-cfg-fp60 base-cfg) "observed-baseline")
    (let* ((graph (make-epistemic-org-graph (list n-spec n-tr0 n-inc0 n-con0) (list e-tr0 e-dep e-con0) nht))
           (idx   (epistemic-build-org-graph-index graph))
           (dred  (epistemic-memory-compute-dred-revision idx (causal-opt-mvcc-ctx 0))))
      (values idx dred inc0-id lsess))))

;; Commit evaluated step across ALL THREE `Reasoning` causality pillars:
;;   1. `Evidence`: seal Rank-3 measurement in `evidence-store`;
;;   2. `Lineage`: step lineage coordinator (excising dead branch on rejection),
;;      ban `cand-cfg` AND every ceteris-paribus taboo `(axis, val)` in the
;;      Immortal 60-bit `noneOf` ban table;
;;   3. `TemporalCausality`: append trial / `'invalidates` taboo / `'supersedes`
;;      incumbent to `epistemic-org-graph-index` & recompute Kleene LFP DReD.
(def (causal-opt-record-step!
       (idx : epistemic-org-graph-index)
       (lsess : causal-lineage-session)
       spec
       (iter : :fixnum)
       (prev-inc-id : :string)
       (cand-cfg : :list)
       (cand-rep : OperatorEvalReport)
       (promoted? : :boolean)
       (new-taboos : :list)
       (taboo-reason : :symbol))
  (let* ((spec-id  (causal-opt-spec-node-id spec))
         (tr-id    (causal-opt-trial-node-id iter))
         (cfg-dig  (causal-opt-cfg-digest cand-cfg))
         (cfg-str  (%cc-sexpr->str cand-cfg))
         (lat-str  (%cc-fmt-dec (OperatorEvalReport-latency-us cand-rep)))
         (bw-str   (%cc-fmt-dec (OperatorEvalReport-achieved-gb-s cand-rep)))
         (passed?  (and (OperatorEvalReport-compile-ok? cand-rep)
                        (OperatorEvalReport-audit-ok? cand-rep)
                        (OperatorEvalReport-parity-ok? cand-rep))))
    ;; Pillar 2 (`Reasoning.evidence`): Seal Rank-3 measurement report
    (%seal-trial-evidence! lsess iter spec-id cand-cfg cand-rep)
    ;; Pillar 3 (`Reasoning.lineage`): Step lineage DAG + immortal `noneOf` ban on EXACT full config ONLY
    ;; (Context-conditioned single-factor taboos live in Pillar 1 TemporalCausality DReD so enabling
    ;; promotions automatically retract stale taboos while keeping exact failing configs immortally banned!)
    (let ((crev (%cc-idx-constraint-rev idx iter)))
      (causal-lineage-step-and-seal! lsess (if promoted? 0 1) iter (not promoted?))
      (causal-lineage-ban-fingerprint!
        lsess (causal-opt-cfg-fp60 cand-cfg crev)
        (if promoted? "observed-promoted" "observed-rejected"))
      ;; Pillar 1 (`Reasoning.temporal-causality`): Append graph nodes/edges & run DReD
      (let* ((gen-str (number->string (causal-lineage-session-active-gen lsess)))
             (n-tr    (%make-opt-org-node
                        tr-id spec-id spec-id 2 1
                        (string-append "Trial " (number->string iter)
                                       (if promoted? " PROMOTED" " REJECTED")
                                       " lat=" lat-str "us")
                        (if promoted? '("opt_trial" "opt_promoted") '("opt_trial" "opt_rejected"))
                        (list (cons "ID" tr-id)
                              (cons "EMUU_STRATUM" "1")
                              (cons "CONSTRAINT_REV" (number->string crev))
                              (cons "CFG_DIGEST" cfg-dig)
                              (cons "CFG_SEXPR" cfg-str)
                              (cons "LAT_US" lat-str)
                              (cons "BW_GB_S" bw-str)
                              (cons "PASSED" (if passed? "true" "false"))
                              (cons "LINEAGE_GEN" gen-str)
                              (cons "WITNESS_DIGEST" cfg-dig))
                        iter iter
                        (list (list 'trial 'cfg cand-cfg)
                              (list 'trial 'lat-us (OperatorEvalReport-latency-us cand-rep)))))
           ;; Empirical trial depends on immutable Stratum-0 `spec-id` (NOT `prev-inc-id`!),
           ;; preventing incumbent supersession from collapsing winning trial observations.
           (cur-idx (epistemic-index-append-node!
                      idx n-tr (list (%make-opt-edge spec-id tr-id 'depends-on iter))))
           (cur-inc prev-inc-id))
      (let ((active-cid (string-append "OPT:CONSTRAINT:" (number->string crev))))
        (for-each
          (lambda (kv)
            ;; Bitemporal Taboo Stratification (Lean Thm 31): intrinsic Rate-Distortion
            ;; violations depend on `OPT:CONSTRAINT:<rev>` (immune to incumbent promotion,
            ;; retracted only on constraint revision); performance regressions depend on
            ;; `prev-inc-id` (retracted on enabling incumbent promotion).
            (let* ((anchor-id (if (and (eq? taboo-reason 'rate-distortion-violation)
                                       (hash-key? (epistemic-org-graph-index-id->rank cur-idx) active-cid))
                                active-cid prev-inc-id))
                   (tkey (causal-opt-taboo-key (car kv) (cdr kv)))
                   (tid  (causal-opt-taboo-node-id (car kv) (cdr kv) anchor-id)))
              (unless (hash-key? (epistemic-org-graph-index-id->rank cur-idx) tid)
                (let ((n-tab (%make-opt-org-node
                               tid spec-id spec-id 2 1
                               (string-append "Taboo " tkey " |" anchor-id " (" (symbol->string taboo-reason) ")")
                               '("opt_taboo")
                               (list (cons "ID" tid)
                                     (cons "EMUU_STRATUM" "1")
                                     (cons "CONDITION_INCUMBENT" anchor-id)
                                     (cons "TABOO_KEY" tkey)
                                     (cons "TABOO_AXIS" (symbol->string (car kv)))
                                     (cons "TABOO_VAL" (%cc-sexpr->str (cdr kv)))
                                     (cons "REASON" (symbol->string taboo-reason))
                                     (cons "LINEAGE_GEN" gen-str)
                                     (cons "WITNESS_DIGEST" cfg-dig))
                               iter iter
                               (list (list 'taboo (car kv) (cdr kv) anchor-id)))))
                  (set! cur-idx
                        (epistemic-index-append-node!
                          cur-idx n-tab
                          (list (%make-opt-edge anchor-id tid 'depends-on iter)
                                (%make-opt-edge tid tr-id 'invalidates iter))))))))
          new-taboos))
      (when promoted?
        (let* ((new-inc-id (causal-opt-incumbent-node-id iter))
               (n-inc      (%make-opt-org-node
                             new-inc-id spec-id spec-id 2 1
                             (string-append "Incumbent " (number->string iter) " lat=" lat-str "us")
                             '("opt_incumbent")
                             (list (cons "ID" new-inc-id)
                                   (cons "EMUU_STRATUM" "1")
                                   (cons "CFG_DIGEST" cfg-dig)
                                   (cons "CFG_SEXPR" cfg-str)
                                   (cons "LAT_US" lat-str)
                                   (cons "SUPERSEDES" prev-inc-id)
                                   (cons "LINEAGE_GEN" gen-str)
                                   (cons "WITNESS_DIGEST" cfg-dig))
                             iter iter
                             (list (list 'incumbent 'cfg cand-cfg)
                                   (list 'incumbent 'lat-us (OperatorEvalReport-latency-us cand-rep))))))
          (set! cur-idx
                (epistemic-index-append-node!
                  cur-idx n-inc
                  (list (%make-opt-edge new-inc-id prev-inc-id 'supersedes iter)
                        (%make-opt-edge tr-id new-inc-id 'depends-on iter))))
          (set! cur-inc new-inc-id)))
      (let ((dred (epistemic-memory-compute-dred-revision cur-idx (causal-opt-mvcc-ctx iter))))
        (values cur-idx dred cur-inc))))))

;; -------------------------------------------------------------------------
;; 3. Three-Pillar Queries (Lineage `noneOf` + Temporal S-Expr/GQL + Ascent DAG)
;; -------------------------------------------------------------------------

(def (causal-opt-config-tried? (sess : opt-session) (cfg : :list)) => :boolean
  (let* ((lsess (opt-session-lineage-session sess))
         (idx   (opt-session-causal-index sess))
         (iter  (opt-session-iteration sess))
         (crev  (%cc-idx-constraint-rev idx iter)))
    (or (and (causal-lineage-session? lsess)
             (causal-lineage-fingerprint-banned? lsess (causal-opt-cfg-fp60 cfg crev)))
        (and (epistemic-org-graph-index? idx)
             (pair? (epistemic-index-sexpr-select-node-ids
                      idx
                      (if (fx= crev 0)
                        `(and (tag "opt_trial") (prop "CFG_DIGEST" ,(causal-opt-cfg-digest cfg)))
                        `(and (tag "opt_trial")
                              (prop "CONSTRAINT_REV" ,(number->string crev))
                              (prop "CFG_DIGEST" ,(causal-opt-cfg-digest cfg))))
                      (causal-opt-mvcc-ctx iter))))
        (if (hash-key? (opt-session-tried-configs-ht sess) (%cc-sexpr->str cfg)) #t #f))))

;; Context-conditioned DReD taboo check (Lean `ConditionedDredTabooEvolutionSafety`):
;; `(axis, val)` is actively taboo iff an `opt_taboo` node with `TABOO_KEY` is in the
;; current Kleene LFP DReD `grounded-visible-ids` (i.e. its supporting incumbent has NOT
;; been superseded by an enabling promotion!).
(def (causal-opt-axis-taboo? (sess : opt-session) axis-sym val) => :boolean
  (let ((dred (opt-session-dred-receipt sess))
        (idx  (opt-session-causal-index sess))
        (tkey (causal-opt-taboo-key axis-sym val)))
    (if (and (memory-revision-receipt? dred) (epistemic-org-graph-index? idx))
      (let ((cands (epistemic-index-sexpr-select-node-ids
                     idx
                     `(and (tag "opt_taboo") (prop "TABOO_KEY" ,tkey))
                     (causal-opt-mvcc-ctx (opt-session-iteration sess))))
            (gvis  (memory-revision-receipt-grounded-visible-ids dred)))
        (let lp ((xs cands))
          (cond ((null? xs) #f)
                ((member (car xs) gvis) #t)
                (else (lp (cdr xs))))))
      (if (hash-key? (opt-session-taboo-ht sess) tkey) #t #f))))

(def (%extract-taboo-key-from-id (id : :string)) => :string
  (let lp ((i (fx- (string-length id) 1)))
    (cond ((fx< i 0) id)
          ((char=? (string-ref id i) #\:) (substring id (fx+ i 1) (string-length id)))
          (else (lp (fx- i 1))))))

;; Returns deduplicated list of `TABOO_KEY` strings (e.g. `("n-tile=128")`) whose
;; conditioned taboo nodes were transitively retracted by Kleene LFP DReD upon
;; incumbent supersession!
(def (causal-opt-retracted-taboos (sess : opt-session)) => :list
  (let ((dred (opt-session-dred-receipt sess)))
    (if (not (memory-revision-receipt? dred))
      '()
      (let ((seen (make-hash-table)) (out '()))
        (for-each
          (lambda (id)
            (when (and (string? id) (string-prefix? "OPT:TABOO:" id))
              (let ((tk (%extract-taboo-key-from-id id)))
                (unless (hash-key? seen tk)
                  (hash-put! seen tk #t)
                  (set! out (cons tk out))))))
          (memory-revision-receipt-all-retired-ids dred))
        (reverse out)))))

(def (causal-opt-retracted-incumbents (sess : opt-session)) => :list
  (let ((dred (opt-session-dred-receipt sess)))
    (if (memory-revision-receipt? dred)
      (let lp ((xs (memory-revision-receipt-all-retired-ids dred)) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let ((id (car xs)))
            (lp (cdr xs)
                (if (and (string? id) (string-prefix? "OPT:INCUMBENT:" id))
                  (cons id acc)
                  acc)))))
      '())))

(def (causal-opt-grounded-visible-ids (sess : opt-session)) => :list
  (let ((dred (opt-session-dred-receipt sess)))
    (if (memory-revision-receipt? dred)
      (memory-revision-receipt-grounded-visible-ids dred)
      '())))

(def (causal-opt-grounded-cone-gql) => :string
  (sexpr->gql-source +causal-opt-grounded-cone-sexpr+))

;; Invoke real embedded `:gerbil-ascent` Stratified Datalog Lineage DAG Oracle.
(def (causal-opt-verify-lineage-dag (sess : opt-session))
  (let ((lsess (opt-session-lineage-session sess)))
    (if (causal-lineage-session? lsess)
      (causal-lineage-verify-dag lsess 0)
      '((valid? . #f)))))

;; -------------------------------------------------------------------------
;; 4. Causal Action Frontier Query (Temporal + Evidence + Lineage -> Moves)
;; -------------------------------------------------------------------------

(def (%find-axis axes nm)
  (let lp ((xs axes))
    (cond ((null? xs) #f)
          ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
          (else (lp (cdr xs))))))

(def (%axis-headroom-score attrs nm)
  (let lp ((as attrs))
    (cond ((null? as) 0.0)
          ((eq? (OperatorFactorAttribution-factor-name (car as)) nm)
           (let ((v (OperatorFactorAttribution-headroom-score (car as))))
             (if (real? v) (exact->inexact v) 0.0)))
          (else (lp (cdr as))))))

(def (causal-optimizer-action-frontier
       (sess : opt-session)
       max-moves: (max-moves : :fixnum := +causal-frontier-default-max-moves+)
       include-two-factor?: (include-two-factor? : :boolean := #t)) => :list
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (opt-session-incumbent-config sess))
         (attrs   (diagnose-operator-factors spec (opt-session-incumbent-report sess) (opt-session-eval-reports-rev sess)))
         (ordered-axes
           (let ((seen (make-hash-table-eq)) (out '()))
             (for-each (lambda (ax)
                         (let ((nm (OperatorFactorAxis-name ax)))
                           (unless (hash-key? seen nm) (hash-put! seen nm #t) (set! out (cons ax out)))))
                       (append (let lp ((as attrs) (acc '()))
                                 (if (null? as) (reverse acc)
                                   (let ((ax (%find-axis axes (OperatorFactorAttribution-factor-name (car as)))))
                                     (lp (cdr as) (if ax (cons ax acc) acc)))))
                               axes))
             (reverse out)))
         (seen-cfg (make-hash-table))
         (unlocked-ht (let ((h (make-hash-table)))
                        (for-each (lambda (tk) (hash-put! h tk #t)) (causal-opt-retracted-taboos sess))
                        h))
         (blocked-1f '())
         (per-axis-queues
           (map (lambda (ax)
                  (let* ((nm (OperatorFactorAxis-name ax)) (kind (OperatorFactorAxis-kind ax))
                         (defv (OperatorFactorAxis-default-value ax)) (dom (OperatorFactorAxis-domain ax))
                         (cur (operator-config-ref inc-cfg nm defv))
                         (cidx (let lp ((xs dom) (i 0)) (cond ((null? xs) 0) ((equal? (car xs) cur) i) (else (lp (cdr xs) (fx+ i 1))))))
                         (sc (%axis-headroom-score attrs nm)) (pri '()) (qs '()))
                    (let lp-v ((vs dom) (vi 0))
                      (when (pair? vs)
                        (let ((v (car vs)))
                          (unless (or (equal? v cur) (causal-opt-axis-taboo? sess nm v))
                            (let* ((ovs (list (cons nm v))) (cand-cfg (operator-config-merge axes inc-cfg ovs)) (ckey (%cc-sexpr->str cand-cfg)))
                              (cond
                                ((causal-opt-config-tried? sess cand-cfg)
                                 ;; Non-downgrading quarantine seed admission (Lean Thm 33)
                                 (when (and (not (equal? v defv)) (or (not (eq? kind 'shannon-coding)) (fx> vi cidx)))
                                   (set! blocked-1f (cons (cons nm v) blocked-1f))))
                                ((not (hash-key? seen-cfg ckey))
                                 (hash-put! seen-cfg ckey #t)
                                 (if (hash-key? unlocked-ht (causal-opt-taboo-key nm v))
                                   (set! pri (cons (vector ovs cand-cfg (+ sc 0.5) nm) pri))
                                   (set! qs  (cons (vector ovs cand-cfg sc nm) qs))))))))
                        (lp-v (cdr vs) (fx+ vi 1))))
                    (append (reverse pri) (reverse qs))))
                ordered-axes))
         (two-resv (if (and include-two-factor? (fx>= max-moves 8)) 4 0))
         (s-cap    (fxmax 1 (fx- max-moves two-resv)))
         (singles  '())
         (cnt      0))
    ;; Quarantine-Aware 2-Factor Saddle-Escape Synthesis (Lean Theorem 10)
    (when (and include-two-factor? (pair? blocked-1f))
      (let-values (((esc-rev next-cnt)
                    (pareto-generate-quarantine-escape-moves
                      axes ordered-axes inc-cfg (reverse blocked-1f)
                      (lambda (c) (causal-opt-config-tried? sess c))
                      (lambda (nm v) (causal-opt-axis-taboo? sess nm v))
                      seen-cfg cnt max-moves)))
        (set! singles (append esc-rev singles))
        (set! cnt next-cnt)))
    (let rr ((queues per-axis-queues) (rem-cap (fxmax 0 (fx- s-cap cnt))))
      (when (and (fx> rem-cap 0) (pair? queues))
        (let ((next-qs '()) (progressed? #f))
          (for-each
            (lambda (q)
              (when (pair? q)
                (if (fx> rem-cap 0)
                  (let ((e (car q)))
                    (set! cnt (fx+ cnt 1)) (set! rem-cap (fx- rem-cap 1)) (set! progressed? #t)
                    (set! singles (cons (make-causal-frontier-move (string-append "M" (number->string cnt))
                                                                   (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) 'single-factor)
                                        singles))
                    (when (pair? (cdr q)) (set! next-qs (cons (cdr q) next-qs))))
                  (set! next-qs (cons q next-qs)))))
            queues)
          (when (and progressed? (fx> rem-cap 0) (pair? next-qs)) (rr (reverse next-qs) rem-cap)))))
    (let ((res-rev singles))
      (when (and include-two-factor? (fx< cnt max-moves))
        ;; Unified attribution-guided & bottleneck-conditioned multi-factor synthesis
        ;; (composite + coupled 3-factor + coupled 2-factor; zero legacy blind loops!)
        (let-values (((mf-rev next-cnt)
                      (pareto-generate-attribution-frontier-moves
                        axes inc-cfg attrs
                        (opt-session-incumbent-report sess)
                        (.@ spec peak-bandwidth-gb-s)
                        (opt-session-eval-reports-rev sess)
                        (lambda (c) (causal-opt-config-tried? sess c))
                        (lambda (nm v) (causal-opt-axis-taboo? sess nm v))
                        seen-cfg cnt max-moves)))
          (set! res-rev (append mf-rev res-rev))
          (set! cnt next-cnt)))
      (when (fx< cnt max-moves)
        (for-each
          (lambda (q)
            (for-each
              (lambda (e)
                (when (fx< cnt max-moves)
                  (let* ((cand-cfg (vector-ref e 1))
                         (already? (let lp ((ms res-rev))
                                     (cond ((null? ms) #f)
                                           ((equal? (causal-frontier-move-target-config (car ms)) cand-cfg) #t)
                                           (else (lp (cdr ms)))))))
                    (unless already?
                      (set! cnt (fx+ cnt 1))
                      (set! res-rev (cons (make-causal-frontier-move (string-append "M" (number->string cnt))
                                                                     (vector-ref e 0) cand-cfg (vector-ref e 2) 'single-factor)
                                          res-rev))))))
              q))
          per-axis-queues))
      (reverse res-rev))))

(def (causal-opt-lineage-telemetry (sess : opt-session)) => :list
  (let* ((idx   (opt-session-causal-index sess)) (dred (opt-session-dred-receipt sess))
         (lsess (opt-session-lineage-session sess)) (rets (causal-opt-retracted-incumbents sess))
         (gvis  (causal-opt-grounded-visible-ids sess)) (front (causal-optimizer-action-frontier sess))
         (s0    (opt-session-stratum0-anchor-text sess)) (dag (causal-opt-verify-lineage-dag sess))
         (dag-v (let ((p (and (pair? dag) (assq 'valid? dag)))) (and p (eq? (cdr p) #t)))))
    (list (cons 'graph-nodes (if (epistemic-org-graph-index? idx) (epistemic-org-graph-index-node-count idx) 0))
          (cons 'graph-edges (if (epistemic-org-graph-index? idx) (epistemic-org-graph-index-edge-count idx) 0))
          (cons 'dred-iterations (if (memory-revision-receipt? dred) (memory-revision-receipt-dred-iterations dred) 0))
          (cons 'grounded-visible-count (length gvis))
          (cons 'retracted-incumbent-count (length rets))
          (cons 'retracted-incumbent-ids rets)
          (cons 'dred-retracted-taboos (causal-opt-retracted-taboos sess))
          (cons 'active-incumbent-node (opt-session-incumbent-node-id sess))
          (cons 'evidence-sealed-count (if (causal-lineage-session? lsess) (evidence-store-count (causal-lineage-session-estore lsess)) 0))
          (cons 'lineage-active-gen (if (causal-lineage-session? lsess) (causal-lineage-session-active-gen lsess) 0))
          (cons 'lineage-immortal-bans (if (causal-lineage-session? lsess) (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
          (cons 'lineage-dead-excisions (if (causal-lineage-session? lsess) (causal-lineage-session-dead-excisions lsess) 0))
          (cons 'lineage-ascent-dag-valid? dag-v)
          (cons 'frontier-remaining (length front))
          (cons 'pareto-frontier-size (cdr (assq 'frontier-size (pareto-session-frontier-summary sess))))
          (cons 'append-only-turns (length (opt-session-turn-transcript-rev sess)))
          (cons 'stratum0-bytes (if (string? s0) (string-length s0) 0))
          (cons 'grounded-cone-gql (causal-opt-grounded-cone-gql)))))

;; 5. Pure Structured JSON Payloads (Zero `display` Org Concatenation!)
(def (%move->json-obj (m : causal-frontier-move))
  (let ((ov-h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! ov-h (symbol->string (car kv)) (%cc-axis-val->json (cdr kv))))
              (causal-frontier-move-overrides m))
    (hash ("id" (causal-frontier-move-move-id m)) ("factor_overrides" ov-h))))

(def (causal-opt-stratum0-json-payload
       (sess : opt-session) (domain-header : :string := "general optimization target")
       (domain-constraints : :string := "")) => :string
  (let* ((spec (opt-session-spec sess)) (base-rep (opt-session-baseline-report sess))
         (axes-js (map (lambda (ax)
                         (hash ("name" (symbol->string (OperatorFactorAxis-name ax)))
                               ("kind" (symbol->string (OperatorFactorAxis-kind ax)))
                               ("domain" (map %cc-axis-val->json (OperatorFactorAxis-domain ax)))
                               ("description" (OperatorFactorAxis-description ax))))
                       (.@ spec factor-axes)))
         (frontier (map %move->json-obj (causal-optimizer-action-frontier sess))))
    (json->string
      (hash ("stratum" 0) ("domain" domain-header) ("target" (symbol->string (.@ spec operator-name)))
            ("backend" (symbol->string (.@ spec backend))) ("roofline_gb_s" (.@ spec peak-bandwidth-gb-s))
            ("baseline_lat_us" (OperatorEvalReport-latency-us base-rep))
            ("baseline_config" (%cc-sexpr->str (OperatorEvalReport-config-alist base-rep)))
            ("constraints" domain-constraints) ("gql_grounded_query" (causal-opt-grounded-cone-gql))
            ("axes" axes-js) ("causal_frontier" frontier)))))

(def (causal-opt-stratum1-delta-json-payload
       (sess : opt-session) (rec : opt-step-record)
       include-frontier?: (include-frontier? : :boolean := #t)) => :string
  (let* ((spec    (opt-session-spec sess))
         (base-rep (opt-session-baseline-report sess))
         (rep     (opt-step-record-report rec))
         (inc-rep (opt-session-incumbent-report sess))
         (lsess   (opt-session-lineage-session sess))
         (unf-b   (let ((u (.@ spec logical-unfused-bytes)))
                    (if (and (integer? u) (> u 0)) u (OperatorEvalReport-memory-bytes base-rep))))
         (inc-b   (max 1 (OperatorEvalReport-memory-bytes inc-rep)))
         (inc-bw  (exact->inexact (OperatorEvalReport-achieved-gb-s inc-rep)))
         (inc-us  (exact->inexact (OperatorEvalReport-latency-us inc-rep)))
         (inc-tl  (flmax inc-us (exact->inexact (OperatorEvalReport-tail-latency-us inc-rep))))
         (pk-bw   (exact->inexact (.@ spec peak-bandwidth-gb-s)))
         (flops   (.@ spec workload-flops))
         (h-min   (.@ spec entropy-floor-bytes))
         (frontier (if include-frontier? (map %move->json-obj (causal-optimizer-action-frontier sess)) '())))
    (json->string
      (hash ("stratum" 1) ("iteration" (opt-step-record-iteration rec))
            ("outcome" (if (opt-step-record-promoted? rec) "PROMOTED" "REJECTED"))
            ("lat_us" (OperatorEvalReport-latency-us rep))
            ("tail_us" (OperatorEvalReport-tail-latency-us rep))
            ("active_incumbent_id" (opt-session-incumbent-node-id sess))
            ("active_incumbent_lat_us" inc-us)
            ("active_incumbent_tail_us" inc-tl)
            ("ceiling_regime" (symbol->string (classify-operator-ceiling-regime spec inc-rep)))
            ("roofline_tier" (symbol->string (.call spec roofline-tier flops inc-b inc-bw)))
            ("hier_roofline_pct" (.call spec hierarchical-roofline-pct flops inc-b inc-us inc-bw))
            ("shannon_gain" (.call spec shannon-compression-gain unf-b inc-b))
            ("shannon_super_roofline_mult" (.call spec shannon-super-roofline-multiplier unf-b inc-b inc-bw pk-bw))
            ("shannon_channel_eff_pct" (.call spec shannon-channel-efficiency-pct h-min inc-b))
            ("tail_jitter_ratio" (.call spec tail-jitter-ratio inc-us inc-tl))
            ("tail_stability_pct" (.call spec tail-stability-pct inc-us inc-tl))
            ("max_abs_err_budget" (.@ spec max-abs-err-budget))
            ("max_tail_jitter_ratio" (.@ spec max-tail-jitter-ratio))
            ("binding_bound_id"
             (let ((reg (classify-operator-ceiling-regime spec inc-rep)))
               (case reg
                 ((rate-distortion-violation dram-wall-shannon-headroom) "shannon-channel")
                 ((tail-jitter-violation tail-stability-headroom) "tail-stability")
                 ((theoretical-ceiling-saturated) "none")
                 (else "roofline"))))
            ("retracted_incumbents" (causal-opt-retracted-incumbents sess))
            ("dred_retracted_taboos" (causal-opt-retracted-taboos sess))
            ("lineage_immortal_bans" (if (causal-lineage-session? lsess) (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
            ("new_taboos" (map (lambda (kv) (causal-opt-taboo-key (car kv) (cdr kv))) (opt-step-record-tabooed-pairs rec)))
            ("causal_frontier" frontier)))))

(def (build-optimizer-llm-prompt (sess : opt-session) (domain-header : :string := "general optimization target")) => :string
  (causal-opt-stratum0-json-payload sess domain-header ""))

;; 6. Dynamic Closed-Set Causal-Frontier JSON Schema Projection (LALR(1) + Byte-DFA)
(def (causal-frontier-lookup-move (frontier : :list) (move-id : :string))
  (let lp ((xs frontier))
    (cond ((null? xs) #f)
          ((string=? (causal-frontier-move-move-id (car xs)) move-id) (car xs))
          (else (lp (cdr xs))))))

(def (build-causal-frontier-json-schema
       (sess : opt-session)
       max-frontier-moves: (max-moves : :fixnum := +causal-frontier-default-max-moves+))
  (let ((frontier (causal-optimizer-action-frontier sess max-moves: max-moves)))
    (if (null? frontier) #f
      (hash ("type" "json_schema")
            ("json_schema"
             (hash ("name" "causal_frontier_optimizer_proposal") ("strict" #t)
                   ("schema"
                    (hash ("type" "object") ("required" '("action" "hypothesis")) ("additionalProperties" #f)
                          ("properties"
                           (hash ("action" (hash ("type" "string") ("enum" (map causal-frontier-move-move-id frontier))))
                                 ("hypothesis" (hash ("type" "string") ("pattern" +causal-hypothesis-ascii-pattern+)))))))))))))

(def (build-optimizer-json-schema axes)
  (let ((props (make-hash-table)))
    (for-each (lambda (ax)
                (hash-put! props (symbol->string (OperatorFactorAxis-name ax))
                           (hash ("enum" (map %cc-axis-val->json (OperatorFactorAxis-domain ax))))))
              axes)
    (hash ("type" "json_schema")
          ("json_schema"
           (hash ("name" "optimizer_proposal") ("strict" #f)
                 ("schema"
                  (hash ("type" "object") ("required" '("factor_overrides" "hypothesis")) ("additionalProperties" #f)
                        ("properties"
                         (hash ("factor_overrides" (hash ("type" "object") ("additionalProperties" #f) ("properties" props)))
                               ("hypothesis" (hash ("type" "string"))))))))))))

(def (causal-context-sealed?) => :boolean
  (if (and (fx= +causal-frontier-default-max-moves+ 12)
           (fx> (string-length +causal-hypothesis-ascii-pattern+) 0)
           (fx> (string-length (causal-opt-grounded-cone-gql)) 0)) #t #f))
