;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/structural-context-feed/context-feed
;;;
;;; Unified Multi-Mode Structural Org+C4+GQL Context Feed for
;;; `Evolution.Optimizing` (`Runtime.InferenceContext` Feature
;;; `+structural-context-feed`).
;;;
;;; Architecture:
;;;   - Breaks out of linear prefix-only framing: emits a parser-verified Orgize
;;;     AST whose sections carry explicit C4 strata & DReD causal edges:
;;;       * Stratum-0 (`:EMUU_STRATUM: 0`): shared cross-experiment domain
;;;         constraints, ISO-GQL query schema, and JSON frontier contract
;;;         -> triggers Mode 1A Star-Causal EMUU-KV anchor reuse across tasks!
;;;       * Stratum-1 (`:EMUU_STRATUM: 1`): per-operator spec, orthogonal trial
;;;         observations, `:DEPENDS_ON:` / `:SUPERSEDES:` / `:INVALIDATES:` DReD
;;;         edges -> triggers Mode 0 (linear append), Mode 2 (commutative sibling
;;;         isomorphism), and Mode 3 (`O(blast_radius)` DReD diff splice)!
;;;   - Implements `Evolution.Optimizing`'s narrow-waist CLOS-MOP
;;;     `StructuralContextFeedPort.` (`optimizer-render-stratum0-context`,
;;;     `optimizer-render-stratum1-delta`) via `:clan/poo/mop`, sourcing all 3
;;;     causality pillars (`TemporalCausality` + `Evidence` + `Lineage`) through
;;;     `+reasoning-causality` and rendering strictly via `orgize` AST (ZERO
;;;     `display` Org concatenation!).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :std/string/misc string-join)
        (only-in :clan/poo/object .def .o .@ .mix object? force-object)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/constraint-revision
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/superwave-mixin
        "../org-gql-context/org-contract.ss"
        "../org-gql-context/org-layer-envelope.ss"
        "../org-gql-context/org-temporal-memory-dsl.ss"
        "../org-gql-context/org-symbiotic-enrich-persistence.ss"
        "../reasoning-causality/unified-causality-graph.ss")

(export
  IcsStructuralContextFeedMixin.
  IcsStructuralContextSuperwaveOptimizer.
  make-ics-structural-context-superwave-optimizer
  ics-structural-feed-render-stratum0
  ics-structural-feed-render-stratum1-delta
  ics-structural-feed-extract-org-sections
  ics-structural-feed-c4-layer-stack
  ics-structural-context-feed-sealed?)

(def (%scf-axis-val->json v)
  (cond ((symbol? v) (symbol->string v))
        ((boolean? v) v)
        ((integer? v) v)
        (else (call-with-output-string (lambda (p) (write v p))))))

(def (%scf-fmt-dec x) => :string
  (if (not (and (real? x) (finite? x)))
    "NaN"
    (let* ((v (exact->inexact x))
           (s (inexact->exact (round (fl* v 100.0))))
           (neg? (< s 0))
           (a (abs s))
           (w (quotient a 100))
           (f (remainder a 100)))
      (string-append (if neg? "-" "")
                     (number->string w) "."
                     (if (< f 10) "0" "")
                     (number->string f)))))

(def (%scf-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%scf-move->json-line (m : causal-frontier-move)) => :string
  (let ((ov-h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! ov-h (symbol->string (car kv)) (%scf-axis-val->json (cdr kv))))
              (causal-frontier-move-overrides m))
    (string-append (causal-frontier-move-move-id m) ": " (json->string ov-h))))

;; Active Stratum-1 frontier JSON block (GQL cone query is anchored ONCE in Stratum-0
;; `s0-domain`, eliminating per-turn GQL duplication per Lean Theorem 26!).
(def (%format-frontier-babel-body (frontier : :list)) => :string
  (if (null? frontier)
    "Causal Action Frontier: EXHAUSTED (0 untried non-banned moves)."
    (string-append
      (ge.format-org-babel-block "json" (string-join (map %scf-move->json-line frontier) "\n"))
      "\n\nSelect ONE untried move ID above (e.g. M1). Reply strictly with one compact JSON object: "
      "{\"action\":\"M1\",\"hypothesis\":\"<concise ASCII <= 48 chars>\"}.")))

;; Materialize multi-stratum Turn-0 Structural Context as a parser-verified Orgize AST:
;;   1. Shared Stratum-0 Domain Anchor (`:EMUU_STRATUM: 0`, operator-agnostic):
;;      shared domain constraints + ISO-GQL protocol -> 100% Mode-1A EMUU-KV reuse
;;      across DIFFERENT operator optimization experiments!
;;   2. Per-Operator Stratum-1 Spec (`:EMUU_STRATUM: 1`, `:DEPENDS_ON: OPT:DOMAIN:...`):
;;      operator factor axes, baseline roofline telemetry, initial factor attribution.
;;   3. Per-Operator Stratum-1 Initial Frontier (`:EMUU_STRATUM: 1`, `:DEPENDS_ON: OPT:SPEC:...`):
;;      grounded Causal Action Frontier & closed-set JSON contract.
(def (ics-structural-feed-render-stratum0
       (sess : opt-session)
       (domain-header : :string := "S-Tile-Lang Optimization")
       (domain-constraints : :string := "")) => :string
  (let* ((spec      (opt-session-spec sess))
         (axes      (.@ spec factor-axes))
         (base-rep  (opt-session-baseline-report sess))
         (spec-id   (causal-opt-spec-node-id spec))
         (base-cfg  (OperatorEvalReport-config-alist base-rep))
         (cfg-dig   (causal-opt-cfg-digest base-cfg))
         (dom-key   (string-append domain-header "|" domain-constraints))
         (dom-dig   (number->string (c4-fnv1a-64-string dom-key) 16))
         (dom-id    (string-append "OPT:DOMAIN:" dom-dig))
         (attrs     (diagnose-operator-factors spec base-rep (list base-rep)))
         (min-it    (causal-opt-last-constraint-rev-iter sess))
         (has-hist? (let lp ((rs (opt-session-history-rev sess)))
                      (and (pair? rs)
                           (or (fx> (opt-step-record-iteration (car rs)) min-it)
                               (lp (cdr rs))))))
         (frontier  (if has-hist? '() (causal-optimizer-action-frontier sess)))
         (axes-json (json->string
                      (map (lambda (ax)
                             (hash ("name" (symbol->string (OperatorFactorAxis-name ax)))
                                   ("kind" (symbol->string (OperatorFactorAxis-kind ax)))
                                   ("domain" (map %scf-axis-val->json (OperatorFactorAxis-domain ax)))
                                   ("description" (OperatorFactorAxis-description ax))))
                           axes)))
         (attr-lines (string-join
                       (map (lambda (a)
                              (string-append
                                "- [" (symbol->string (OperatorFactorAttribution-verdict a))
                                " score=" (%scf-fmt-dec (OperatorFactorAttribution-headroom-score a))
                                "] " (OperatorFactorAttribution-rationale a)))
                            attrs)
                       "\n"))
         (s0-domain (ge.make-stratum-org-section-spec
                      1 (string-append "Stratum-0 Domain Anchor: " domain-header)
                      dom-id
                      stratum: 0
                      c4-rank: 0
                      priority: "A"
                      tags: '("opt_domain" "stratum0")
                      witness-digest: dom-dig
                      extra-properties: (list (cons "EMUU_VERIFY_TRACK" "strict-bit-zero-ulp")
                                              (cons "DOMAIN" domain-header))
                      body: (string-append
                              (if (fx> (string-length domain-constraints) 0)
                                (string-append domain-constraints "\n\n")
                                "")
                              "Shared Grounded Causal Cone Query Protocol:\n"
                              (ge.format-org-babel-block "gql" (causal-opt-grounded-cone-gql))
                              "\n\nResponse Contract:\n"
                              "- Choose ONE untried move ID from the active Causal Action Frontier.\n"
                              "- Reply strictly with one compact JSON object: "
                              "{\"action\":\"M1\",\"hypothesis\":\"<concise ASCII <= 48 chars>\"}.")))
          (crev      (causal-opt-constraint-rev sess))
          (clabel    (causal-opt-constraint-label sess))
          (s1-spec   (ge.make-stratum-org-section-spec
                       1 (string-append "Stratum-1 Operator Spec: " (symbol->string (.@ spec operator-name))
                                        " (" (symbol->string (.@ spec backend)) ")"
                                        (if (fx> crev 0)
                                          (string-append " [ConstraintRev=" (number->string crev) ":" clabel "]")
                                          ""))
                       spec-id
                       stratum: 1
                       c4-rank: 1
                       priority: "A"
                       tags: '("opt_spec" "stratum1")
                       depends-on: (list dom-id)
                       witness-digest: cfg-dig
                       extra-properties: (append
                                           (list (cons "OPERATOR" (symbol->string (.@ spec operator-name)))
                                                 (cons "BACKEND" (symbol->string (.@ spec backend)))
                                                 (cons "ROOFLINE_GB_S" (%scf-fmt-dec (.@ spec peak-bandwidth-gb-s)))
                                                 (cons "BASELINE_LAT_US" (%scf-fmt-dec (OperatorEvalReport-latency-us base-rep)))
                                                 (cons "BASELINE_BW_GB_S" (%scf-fmt-dec (OperatorEvalReport-achieved-gb-s base-rep)))
                                                 (cons "CFG_DIGEST" cfg-dig))
                                           (if (fx> crev 0)
                                             (list (cons "CONSTRAINT_REV" (number->string crev))
                                                   (cons "CONSTRAINT_LABEL" clabel))
                                             '()))
                       body: (string-append
                               (if (fx> crev 0)
                                 (string-append "Active Hardware Constraint Revision #" (number->string crev)
                                                " (" clabel "): incumbent=" (%scf-sexpr->str (opt-session-incumbent-config sess))
                                                " lat=" (%scf-fmt-dec (OperatorEvalReport-latency-us (opt-session-incumbent-report sess))) "us\n")
                                 "")
                               "Baseline config: " (%scf-sexpr->str base-cfg) "\n\n"
                               (ge.format-org-babel-block "json" axes-json)
                               "\n\nInitial Factor Attribution:\n" attr-lines)))
         (secs      (if has-hist?
                      (list s0-domain s1-spec)
                      (list s0-domain s1-spec
                            (ge.make-stratum-org-section-spec
                              1 "Initial Grounded Causal Action Frontier"
                              (string-append spec-id ":FRONTIER:0")
                              stratum: 1
                              c4-rank: 2
                              priority: "A"
                              tags: '("opt_frontier" "stratum1")
                              depends-on: (list spec-id)
                              body: (%format-frontier-babel-body frontier))))))
    (let-values (((doc _scanned)
                  (ge.compile-stratum-org-document
                   (string-append "ICS Structural Context Feed: " domain-header)
                   secs)))
      doc)))

;; Materialize Stratum-1 Causal Delta section via Law-11
;; `epistemic-memory-make-descriptor` + `OrgSymbioticEnrichPersister.`
;; (`org-emit-section-spec`) + `org-document-from-specs` (carries Temporal DReD
;; retirements + Rank-3 Evidence count + Lineage generation & immortal `noneOf` bans).
(def (ics-structural-feed-render-stratum1-delta
       (sess : opt-session)
       (rec : opt-step-record)) => :string
  (let* ((spec      (opt-session-spec sess))
         (iter      (opt-step-record-iteration rec))
         (rep       (opt-step-record-report rec))
         (ver       (opt-step-record-verdict rec))
         (base-rep  (opt-session-baseline-report sess))
         (inc-rep   (opt-session-incumbent-report sess))
         (inc-ver   (check-operator-non-regression spec base-rep base-rep inc-rep))
         (lsess     (opt-session-lineage-session sess))
         (cand-cfg  (opt-step-record-config-alist rec))
         (cfg-dig   (causal-opt-cfg-digest cand-cfg))
         (prom?     (opt-step-record-promoted? rec))
         (retired   (causal-opt-retracted-incumbents sess))
         (ret-tabs  (causal-opt-retracted-taboos sess))
         (ntaboos   (opt-step-record-tabooed-pairs rec))
         (inc-fr?   (and (current-optimizer-delta-include-frontier?) #t))
         (frontier  (if inc-fr? (causal-optimizer-action-frontier sess) '()))
         (tr-id     (causal-opt-trial-node-id iter))
         (sup-ids   (if (and prom? (pair? retired)) (list (car (reverse retired))) '()))
         (inv-ids   (map (lambda (kv) (causal-opt-taboo-node-id (car kv) (cdr kv) (opt-session-incumbent-node-id sess))) ntaboos))
         (ev-cnt    (if (causal-lineage-session? lsess)
                      (evidence-store-count (causal-lineage-session-estore lsess)) 0))
         (ban-cnt   (if (causal-lineage-session? lsess)
                      (hash-length (causal-lineage-session-immortal-bans lsess)) 0))
         (gen-id    (if (causal-lineage-session? lsess)
                      (causal-lineage-session-active-gen lsess) 0))
         (desc      (epistemic-memory-make-descriptor
                      tr-id
                      (string-append "Trial " (number->string iter)
                                     (if prom? " PROMOTED" " REJECTED")
                                     " lat=" (%scf-fmt-dec (OperatorEvalReport-latency-us rep)) "us")
                      (if prom? 'incumbent-promotion 'trial-observation)
                      (string-append
                        "Evaluated config: " (%scf-sexpr->str cand-cfg)
                        " | audit_ok=" (if (OperatorEvalReport-audit-ok? rep) "true" "false")
                        " | bw=" (%scf-fmt-dec (OperatorEvalReport-achieved-gb-s rep)) "GB/s"
                        " | bubble=" (%scf-fmt-dec (OperatorEvalReport-pipe-bubble-pct rep)) "%"
                        " | regime=" (symbol->string (OperatorNonRegressionVerdict-bottleneck-regime ver))
                        " | diag=" (OperatorEvalReport-diagnostics rep) "\n"
                        "Active Incumbent (" (opt-session-incumbent-node-id sess) "): "
                        "lat=" (%scf-fmt-dec (OperatorEvalReport-latency-us inc-rep)) "us"
                        " speedup=" (%scf-fmt-dec (OperatorNonRegressionVerdict-speedup-vs-baseline inc-ver)) "x"
                        " cfg=" (%scf-sexpr->str (opt-session-incumbent-config sess)) "\n"
                        "3-Pillar Causality: lineage_gen=" (number->string gen-id)
                        " evidence_seals=" (number->string ev-cnt)
                        " immortal_noneof_bans=" (number->string ban-cnt) "\n"
                        (if (pair? retired)
                          (string-append "DReD Retired Incumbents: " (string-join retired " ") "\n")
                          "")
                        (if (and prom? (pair? ret-tabs))
                          (string-append "DReD Retracted Taboos (Unlocked by New Incumbent): " (string-join ret-tabs " ") "\n")
                          "")
                        (if (pair? ntaboos)
                          (string-append "New Conditioned Taboos (Active Only Under Current Incumbent): " (%scf-sexpr->str ntaboos) "\n")
                          "")
                        "\n"
                        (if inc-fr?
                          (%format-frontier-babel-body frontier)
                          "Intermediate observation recorded (superseded by trailing frontier delta)."))
                      parent-id: (causal-opt-spec-node-id spec)
                      todo-keyword: (if prom? "DONE" "CANCELLED")
                      authority: 3
                      valid-start: iter
                      tx-time: iter
                      witness-digest: cfg-dig
                      supersedes-ids: sup-ids
                      invalidates-ids: inv-ids
                      depends-on-ids: (list (opt-session-incumbent-node-id sess))
                      tags: (if prom? '("opt_trial" "opt_promoted" "stratum1")
                              '("opt_trial" "opt_rejected" "stratum1"))
                      facts: (list (string-append "CFG_DIGEST=" cfg-dig)
                                   (string-append "LINEAGE_GEN=" (number->string gen-id))
                                   (string-append "EMUU_STRATUM=1"))))
         (sec-spec  (org-emit-section-spec OrgSymbioticEnrichPersister. desc 1)))
    (let-values (((doc _scanned)
                  (ge.compile-stratum-org-document
                   (string-append "Stratum-1 Causal Delta iter=" (number->string iter))
                   (list sec-spec))))
      doc)))

;; Single-pass lossless Orgize projection of any structural context document into
;; typed `ics-org-element-section-spec` descriptors for downstream 5-mode EMUU-KV planning.
(def (ics-structural-feed-extract-org-sections (org-doc : :string) (path : :string := "structural-feed.org")) => :list
  (let ((scanned (org-scan-projection-document org-doc)))
    (ics-extract-org-element-sections-from-scanned scanned path)))

;; Project a live `opt-session` directly into its native `:clan/poo` C4 Object Layer
;; stack (`ics-build-structural-turn-envelope` -> `org-layer-precedence-chain`),
;; unifying `Evolution.Optimizing` multi-turn history with `Runtime.InferenceContext`!
(def (ics-structural-feed-c4-layer-stack proposer (sess : opt-session))
  (let* ((msgs (optimizer-build-messages proposer sess))
         (p1   (string (integer->char 1)))
         (p2   (string (integer->char 2)))
         (wire (apply string-append
                      (map (lambda (m)
                             (string-append p1 (or (hash-get m "role") "user")
                                            p2 (or (hash-get m "content") "")))
                           msgs)))
         (env  (ics-build-structural-turn-envelope wire)))
    (values env (org-layer-precedence-chain (ics-resolved-turn-envelope-top-org-layer env)))))

;; POO/CLOS-MOP Mixin connecting `Runtime.InferenceContext` `+structural-context-feed`
;; downward into `Evolution.Optimizing` (`+optimizer`) via `StructuralContextFeedPort.`.
(.def (IcsStructuralContextFeedMixin. @ [])
  ics-context-mode: 'ics-structural-feed-orgize-c4-gql)

(.def (IcsStructuralContextSuperwaveOptimizer. @ [IcsStructuralContextFeedMixin. SuperwaveOpenAiAgentOptimizer.])
  proposer-id: 'ics-structural-context-superwave-optimizer
  use-json-schema?: #t)

(without-observation
  (lambda ()
    (.defmethod (optimizer-render-stratum0-context
                  (p (prototype IcsStructuralContextFeedMixin.)) session)
      (ics-structural-feed-render-stratum0
        session (.@ p domain-label) (optimizer-stratum0-constraints p session)))

    (.defmethod (optimizer-render-stratum1-delta
                  (p (prototype IcsStructuralContextFeedMixin.)) session step-record)
      (ics-structural-feed-render-stratum1-delta session step-record))))

(def (make-ics-structural-context-superwave-optimizer base-url: (url "http://127.0.0.1:18440")
                                                      model: (mdl "gemma-4-26b-a4b")
                                                      max-tokens: (mtok 160)
                                                      temperature: (temp 0.0)
                                                      enable-thinking?: (think? #f)
                                                      use-json-schema?: (jschema? #t))
  (.mix (.o base-url: url
            model: mdl
            max-tokens: mtok
            temperature: temp
            enable-thinking?: think?
            use-json-schema?: jschema?)
        IcsStructuralContextSuperwaveOptimizer.))

(for-each force-object
          (list IcsStructuralContextFeedMixin.
                IcsStructuralContextSuperwaveOptimizer.))

(def (ics-structural-context-feed-sealed?) => :boolean
  (if (and (object? IcsStructuralContextFeedMixin.)
           (object? IcsStructuralContextSuperwaveOptimizer.)
           (superwave-optimizer-sealed?))
    #t
    #f))
