;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/symbolic-dred-proof-projector
;;; Phase 21 Layer-3/5 Metaprogrammed `:gerbil-ascent` Ontology Closure, Word-Boundary
;;; Redactor & Dual-Stratum Proof-AST Projector (`Theorems 165a-165e, 167a-167e`).
;;;   - Delegates equivalence congruence, `functional` vs `multi-set` vs `verbatim-quote`
;;;     cardinality, bitemporal causal-cone (`rule_ts <= mut_ts`) cascades, `k`-hop
;;;     open-defeater `UNCERTAIN`, and AGM tombstones directly to upstream
;;;     `agentic-ai-lab` `evaluate-ascent-ontology-closure`!

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        :gerbil-ascent/program/api
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-normalize-multilingual-key
                 epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        (only-in "../../causal-mvcc-ascent.ss" make-ics-ascent-fact-dred-receipt ics-ascent-fact-dred-receipt?)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec format-org-section)
        "./open-ontology-gql-contract.ss"
        "./org-babel-gql-eval.ss" "./memory-reasoning-policy.ss"
        "./epistemic-dred-org-renderer.ss" "./epistemic-dred-ledger.ss" "./org-babel-three-plane-folder.ss")

(export SymbolicDredProofProjector. AdaptiveThinkingRouter. (struct-out ics-symbolic-dred-proof-receipt)
        ics-ascent-determined-cascade-dred ics-symbolic-dred-redact-secrets
        ics-symbolic-dred-materialize-and-project ics-symbolic-dred-store->unfold-records
        ics-adaptive-route-reasoning-effort)

(declare (block) (standard-bindings) (extended-bindings))

(.def SymbolicDredProofProjector.
  feature-name: 'symbolic-dred-proof-projector determined-cascade-sound?: #t
  ascent-ontology-closure-backed?: #t
  word-boundary-secret-scrub?: #t dual-stratum-kv-prefix-cached?: #t
  zero-old-value-cascade-leak?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

(.def AdaptiveThinkingRouter.
  feature-name: 'adaptive-epistemic-thinking-router fast-path-thinking-tokens: 0
  deliberative-thinking-tokens: 256 max-thinking-ceiling: 320)

(defstruct ics-symbolic-dred-proof-receipt
  ((dred-receipt : :t) (version-receipt : :t) (tombstoned-ids : :list) (uncertain-alist : :list)
   (cascaded-alist : :list) (updated-alist : :list) (version-spines : :list) (facet-groups : :list)
   (has-open-defeaters? : :boolean) (multi-facet-hit? : :boolean))
  transparent: #t final: #t)

;; 1. Standalone 4-Stratum `:gerbil-ascent` Determined-Cascade Helper (`Theorem 165b`)
(def (ics-ascent-determined-cascade-dred
       (dep-edges : :list) (base-facts : :list) (cond-rules : :list)
       (changed-entities : :list) (tombstoned-entities : :list))
  (let* ((spec (make-base-ascent-ontology-spec))
         (fobs (map (lambda (p) (list (car p) (cdr p) 1)) base-facts))
         ;; `dep-edges` is `((up . down) ...)`; `evaluate-ascent-ontology-closure` expects `((dep up ts) ...)`
         (deps (map (lambda (e) (list (cdr e) (car e) 1)) dep-edges))
         (crls (map (lambda (r) (list (car r) (cadr r) (caddr r) 1)) cond-rules))
         (rmts (map (lambda (e) (cons e 2)) changed-entities))
         (crec (evaluate-ascent-ontology-closure spec
                 functional-obs: fobs dep-edges: deps cond-rules: crls
                 root-mutations: rmts tombstones: tombstoned-entities))
         (casc (ascent-ontology-closure-receipt-cascaded-facts crec))
         (afun (ascent-ontology-closure-receipt-active-functional crec))
         (unc  (map car (ascent-ontology-closure-receipt-uncertain-entities crec)))
         (tmbs (ascent-ontology-closure-receipt-tombstoned-entities crec))
         (aff  (append changed-entities (map car casc) unc)))
    (make-ics-ascent-fact-dred-receipt #t #t (length deps) '() aff afun casc '() unc tmbs)))

;; 2. Word-Boundary-Safe AGM Secret Redactor (`Theorem 165c`)
(def (%ascii-alnum? (c : :char)) => :boolean
  (or (and (char>=? c #\a) (char<=? c #\z)) (and (char>=? c #\A) (char<=? c #\Z)) (and (char>=? c #\0) (char<=? c #\9))))

(def (ics-symbolic-dred-redact-secrets (txt : :string) (secrets : :list)) => :string
  (if (or (null? secrets) (fx= (string-length txt) 0)) txt
      (let lp ((cur txt) (ss secrets))
        (if (null? ss) cur
            (let* ((sec (car ss)) (sn (if (string? sec) (string-length sec) 0)))
              (if (fx< sn 2) (lp cur (cdr ss))
                  (let* ((low-c (string-downcase cur)) (low-s (string-downcase sec)) (cn (string-length cur))
                         (sl? (%ascii-alnum? (string-ref low-s 0))) (sr? (%ascii-alnum? (string-ref low-s (fx- sn 1))))
                         (os (open-output-string)))
                    (let scan ((i 0))
                      (cond ((fx>= i cn) (lp (get-output-string os) (cdr ss)))
                            ((and (fx<= (fx+ i sn) cn) (string=? (substring low-c i (fx+ i sn)) low-s)
                                  (not (and sl? (fx> i 0) (%ascii-alnum? (string-ref low-c (fx- i 1)))))
                                  (not (and sr? (fx< (fx+ i sn) cn) (%ascii-alnum? (string-ref low-c (fx+ i sn))))))
                             (display "[REDACTED:TOMBSTONED_DELETED]" os) (scan (fx+ i sn)))
                            (else (write-char (string-ref cur i) os) (scan (fx+ i 1))))))))))))

;; 3. Upstream `:gerbil-ascent` Ontology Materialization & Dual-Stratum Proof-AST (`Thm 165d, 167a-e`)
(def (%dedup-rules-latest (rules : :list)) => :list
  (let ((seen (make-hash-table)) (out '()))
    (for-each (lambda (r)
                (let ((k (string-append (car r) "\t" (cadr r))))
                  (unless (hash-key? seen k) (hash-put! seen k #t) (set! out (cons r out)))))
              (reverse rules))
    out))

(def (%find-upstream-witness (target : :string) (deps : :list) (chg-ht : :t) (cas-ht : :t) (tomb-ht : :t)) => :string
  (let ((parents (map car (filter (lambda (d) (string=? (cdr d) target)) deps)))
        (w-of    (lambda (p)
                   (let ((cv (or (hash-ref chg-ht p #f) (hash-ref cas-ht p #f))))
                     (cond ((string? cv) (string-append p " updated to " cv))
                           ((hash-key? tomb-ht p) (string-append p " resolved/retracted"))
                           (else #f))))))
    (let lp ((ps parents))
      (if (null? ps) "upstream dependency changed"
          (let* ((p (car ps)) (w (w-of p)))
            (if w w
                (let glp ((gps (map car (filter (lambda (d) (string=? (cdr d) p)) deps))))
                  (if (null? gps) (lp (cdr ps))
                      (let ((gw (w-of (car gps))))
                        (if gw (string-append gw " -> " p) (glp (cdr gps))))))))))))

(def (%atoms-overlap? (q-ht : :t) (txt : :string)) => :boolean
  (let lp ((as (epistemic-extract-multilingual-atoms txt)))
    (and (pair? as) (or (hash-key? q-ht (car as)) (lp (cdr as))))))

(def (ics-symbolic-dred-materialize-and-project
       (st : ics-blind-dred-store)
       question:      (question : :string := "")
       stratum1-cap:  (s1-cap : :fixnum := 1800)
       stratum2-cap:  (s2-cap : :fixnum := 1050))
  (let* ((ov      (ics-ensure-three-plane-overlay st))
         (spec    (ics-three-plane-ontology-overlay-ontology-spec ov))
         (fht     (ics-three-plane-ontology-overlay-entity->facet ov))
         (aht     (ics-three-plane-ontology-overlay-alias->canonical ov))
         (ets-ht  (ics-three-plane-ontology-overlay-edge-ts ov))
         (msht    (ics-three-plane-ontology-overlay-multiset-slots ov))
         (res-id  (lambda (x) (ics-three-plane-resolve-canonical-slot st ov x)))
         (cfacts  (map (lambda (f) (list (res-id (car f)) (cadr f) (if (integer? (caddr f)) (caddr f) 1) (cadddr f)))
                       (reverse (ics-blind-dred-store-base-facts st))))
         (cchgs   (map (lambda (c) (cons (res-id (car c)) (cdr c)))
                       (reverse (ics-blind-dred-store-changed-entities st))))
         (ctombs  (map (lambda (d) (cons (res-id (car d)) (cdr d)))
                       (reverse (ics-blind-dred-store-tombstones st))))
         (cdeps0  (filter (lambda (d) (not (string=? (car d) (cdr d))))
                          (map (lambda (d) (cons (res-id (car d)) (res-id (cdr d))))
                               (reverse (ics-blind-dred-store-dep-edges st)))))
         (crules0 (%dedup-rules-latest
                    (filter (lambda (r) (not (string=? (car r) (cadr r))))
                            (map (lambda (r) (list (res-id (car r)) (res-id (cadr r)) (caddr r)))
                                 (reverse (ics-blind-dred-store-cond-rules st))))))
         (secrets (ics-dred-collect-deleted-secrets ctombs cfacts)))
    (let-values (((eff-facts chg-names0) (ics-bitemporal-filter-materialized-deltas cfacts cchgs crules0)))
      (let* ((set-ht  (let ((h (make-hash-table))) (for-each (lambda (c) (hash-put! h (car c) #t)) cchgs) h))
             (caus-ht (let ((h (make-hash-table)))
                        (for-each (lambda (d) (hash-put! h (car d) #t) (hash-put! h (cdr d) #t)) cdeps0)
                        (for-each (lambda (r) (hash-put! h (car r) #t) (hash-put! h (cadr r) #t)) crules0) h))
             (tomb-names (let ((out '())) (for-each (lambda (d) (unless (member (car d) out) (set! out (cons (car d) out)))) ctombs) out))
             (tomb-ht (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) tomb-names) h))
             ;; Multi-set slot identification: explicit `:MultiFact` ontology cardinality OR non-SET non-causal multi-insert leaf
             (dvals-ht (let ((h (make-hash-table)))
                         (for-each (lambda (f)
                                     (let* ((e (car f)) (v (string-trim (cadr f))) (cur (hash-ref h e '())))
                                       (unless (let lp ((xs cur)) (and (pair? xs) (or (string-ci=? (car xs) v) (lp (cdr xs)))))
                                         (hash-put! h e (append cur (list v)))))) eff-facts) h))
             (is-mset? (lambda (e)
                         (or (hash-key? msht e)
                             (and (fx>= (length (hash-ref dvals-ht e '())) 2)
                                  (not (hash-key? set-ht e))
                                  (not (hash-key? caus-ht e))))))
             (f-obs   (let ((idx 0) (acc '()))
                        (for-each (lambda (f)
                                    (set! idx (fx+ idx 1))
                                    (unless (is-mset? (car f))
                                      ;; Monotonic sub-timestamp `ts*100 + idx` preserves intra-session order cleanly in ASCENT!
                                      (set! acc (cons (list (car f) (string-trim (cadr f)) (fx+ (fx* (max 1 (caddr f)) 100) idx)) acc))))
                                  eff-facts)
                        (reverse acc)))
             (m-obs   (let ((idx 0) (acc '()))
                        (for-each (lambda (f)
                                    (set! idx (fx+ idx 1))
                                    (when (is-mset? (car f))
                                      (set! acc (cons (list (car f) (string-trim (cadr f)) (fx+ (fx* (max 1 (caddr f)) 100) idx)) acc))))
                                  eff-facts)
                        (reverse acc)))
             (q-obs   (map (lambda (q) (list (res-id (car q)) (cadr q) (fx* (max 1 (if (and (pair? (cddr q)) (integer? (caddr q))) (caddr q) 1)) 100)))
                           (reverse (ics-blind-dred-store-verbatim-quotes st))))
             ;; Compute exact mutation timestamp per changed root (`ts*100 + 99`) & edge declaration timestamps (`ets*100`)
             (min-ets (let ((h (make-hash-table)))
                        (let ((upd! (lambda (u v)
                                      (let ((et (hash-ref ets-ht (string-append u "\t" v) 0)) (cur (hash-ref h u 0)))
                                        (when (> et 0) (hash-put! h u (if (> cur 0) (min cur et) et)))))))
                          (for-each (lambda (d) (upd! (car d) (cdr d))) cdeps0)
                          (for-each (lambda (r) (upd! (car r) (cadr r))) crules0)) h))
             (mut-ts-ht (let ((h (make-hash-table)) (cur-v (make-hash-table)))
                          (for-each (lambda (f)
                                      (unless (is-mset? (car f))
                                        (let* ((e (car f)) (v (string-trim (cadr f))) (ts (max 1 (caddr f)))
                                               (pv (hash-ref cur-v e #f)) (me (hash-ref min-ets e 0)))
                                          (cond ((not pv)
                                                 (hash-put! cur-v e v)
                                                 (when (and (> me 0) (> ts me)) (hash-put! h e (max (hash-ref h e 0) (fx- (fx* ts 100) 1)))))
                                                ((not (string-ci=? pv v))
                                                 (hash-put! cur-v e v)
                                                 ;; Implicit INSERT re-statement at session `ts` only fires rules declared at strictly earlier sessions (`ets < ts`),
                                                 ;; never prematurely firing rules declared in the same session (`ets == ts`) before the mutation event!
                                                 (hash-put! h e (max (hash-ref h e 0) (fx- (fx* ts 100) 1)))))))) eff-facts)
                          (for-each (lambda (c)
                                      (let ((ts (if (and (pair? (cddr c)) (integer? (cadddr c))) (cadddr c) 1)))
                                        (unless (is-mset? (car c))
                                          (hash-put! h (car c) (max (hash-ref h (car c) 0) (fx+ (fx* (max 1 ts) 100) 99)))))) cchgs)
                          (for-each (lambda (d)
                                      (let ((ts (if (and (pair? (cddr d)) (integer? (caddr d))) (caddr d) 1)))
                                        (hash-put! h (car d) (max (hash-ref h (car d) 0) (fx+ (fx* (max 1 ts) 100) 99))))) ctombs) h))
             (rmuts   (let ((acc '()))
                        (for-each (lambda (e)
                                    (unless (is-mset? e)
                                      (set! acc (cons (cons e (max 199 (hash-ref mut-ts-ht e 199))) acc))))
                                  chg-names0)
                        (for-each (lambda (te)
                                    (when (and (> (hash-ref mut-ts-ht te 0) 0) (not (assoc te acc)))
                                      (set! acc (cons (cons te (hash-ref mut-ts-ht te 199)) acc))))
                                  tomb-names)
                        (hash-for-each (lambda (u me)
                                         (when (and (> me 0) (> (hash-ref mut-ts-ht u 0) (fx* me 100))
                                                    (not (assoc u acc)) (not (is-mset? u)))
                                           (set! acc (cons (cons u (hash-ref mut-ts-ht u 199)) acc))))
                                       min-ets)
                        acc))
             (ascent-deps  (map (lambda (d)
                                  (let ((et (hash-ref ets-ht (string-append (car d) "\t" (cdr d)) 1)))
                                    (list (cdr d) (car d) (fx* (max 1 et) 100))))
                                cdeps0))
             (ascent-rules (map (lambda (r)
                                  (let ((et (hash-ref ets-ht (string-append (car r) "\t" (cadr r)) 1)))
                                    (list (car r) (cadr r) (caddr r) (fx* (max 1 et) 100))))
                                crules0))
             (crec    (evaluate-ascent-ontology-closure
                        spec
                        alias-links:    (hash->list aht)
                        functional-obs: f-obs
                        multiset-obs:   m-obs
                        quote-obs:      q-obs
                        dep-edges:      ascent-deps
                        cond-rules:     ascent-rules
                        root-mutations: rmuts
                        tombstones:     tomb-names
                        facet-members:  (hash->list fht)))
             (tomb    (ascent-ontology-closure-receipt-tombstoned-entities crec))
             (casc    (ascent-ontology-closure-receipt-cascaded-facts crec))
             (afun    (ascent-ontology-closure-receipt-active-functional crec))
             (amset   (ascent-ontology-closure-receipt-active-multiset crec))
             (unc-raw (let ((seen (make-hash-table)) (out '()))
                        (for-each (lambda (p) (unless (hash-key? seen (car p)) (hash-put! seen (car p) #t) (set! out (cons (car p) out))))
                                  (ascent-ontology-closure-receipt-uncertain-entities crec))
                        (c4-stable-sort out string<?)))
             (cas-ht  (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) (cdr p))) casc) h))
             (unc-ht  (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) unc-raw) h))
             (afun-ht (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) (cdr p))) afun) h))
             (chg-ht  (let ((h (make-hash-table)))
                        (for-each (lambda (rm)
                                    (let* ((e (car rm)) (lv (hash-ref afun-ht e #f)))
                                      (when (and (string? lv) (not (hash-key? tomb-ht e))
                                                 (not (hash-key? cas-ht e)) (not (hash-key? unc-ht e)))
                                        (hash-put! h e lv))))
                                  rmuts) h))
             (cas-al  (map (lambda (p) (cons (car p) (cons (cdr p) (%find-upstream-witness (car p) cdeps0 chg-ht cas-ht tomb-ht)))) casc))
             (unc-al  (map (lambda (e) (cons e (%find-upstream-witness e cdeps0 chg-ht cas-ht tomb-ht))) unc-raw))
             (upd-al  (map (lambda (e) (cons e (hash-ref chg-ht e ""))) (c4-stable-sort (hash-keys chg-ht) string<?)))
             (spines  (filter (lambda (x) x)
                        (map (lambda (sp)
                               (let ((e (car sp)) (vs (map cdr (cdr sp))))
                                 (and (fx>= (length vs) 2)
                                      (not (hash-key? cas-ht e)) (not (hash-key? unc-ht e))
                                      (cons e vs))))
                             (ascent-ontology-closure-receipt-temporal-spines crec))))
             (fg-ht   (make-hash-table))
             (_       (let ((all-cur (append (map (lambda (p) (cons (car p) (string-join (cdr p) " ; "))) amset)
                                             afun)))
                        (for-each (lambda (kv)
                                    (let ((fc (hash-ref fht (car kv) "general")))
                                      (hash-put! fg-ht fc (cons kv (hash-ref fg-ht fc '())))))
                                  all-cur)))
             (fgroups (map (lambda (fc)
                             (cons fc (c4-stable-sort (hash-ref fg-ht fc '()) (lambda (a b) (string<? (car a) (car b))))))
                           (c4-stable-sort (hash-keys fg-ht) string<?)))
             (dred    (make-ics-ascent-fact-dred-receipt #t #t (length cdeps0) '()
                        (append (map car rmuts) (map car casc) unc-raw) afun casc '() unc-raw tomb))
             (s1-rows (append
                        (map (lambda (e) (list "RETRACTED" e "[DELETED FROM MEMORY]" "agm-tombstone")) tomb)
                        (map (lambda (p) (list "UNCERTAIN" (car p) "STALE_CASCADE" (string-append (cdr p) "; old value stale — derive new value ONLY if explicit rule in L2, else UNCERTAIN"))) unc-al)
                        (map (lambda (p) (list "CASCADED_CURRENT" (car p) (cadr p) (cddr p))) cas-al)
                        (map (lambda (p) (list "UPDATED_CURRENT" (car p) (cdr p) "root-update")) upd-al)
                        (map (lambda (p) (list "VERSION_SPINE" (car p) (string-join (cdr p) " -> ") "chronological")) spines)
                        (let lp-fg ((fgs fgroups) (acc '()))
                          (if (null? fgs) (reverse acc)
                              (let ((fc (caar fgs)))
                                (lp-fg (cdr fgs)
                                       (append (reverse (map (lambda (kv) (list "ACTIVE" (car kv) (cdr kv) fc)) (cdar fgs)))
                                               acc)))))))
             (s1-raw  (if (pair? s1-rows)
                        (string-trim
                          (format-org-table
                            (make-org-table-spec
                              headers: '("status" "entity" "value" "lineage")
                              rows: s1-rows
                              name: "epistemic_state_ledger")))
                        ""))
             (q-ht    (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) (epistemic-extract-multilingual-atoms question)) h))
             (q-qts   (let ((hit (filter (lambda (q) (or (%atoms-overlap? q-ht (car q)) (%atoms-overlap? q-ht (cdr q))))
                                         (ascent-ontology-closure-receipt-active-quotes crec))))
                        (if (pair? hit) hit (ascent-ontology-closure-receipt-active-quotes crec))))
             (s2-act-rows
                      (let ((matched '()) (rest '()))
                        (for-each (lambda (fg)
                                    (let* ((fc (car fg)) (f-hit? (%atoms-overlap? q-ht fc)))
                                      (for-each (lambda (kv)
                                                  (let ((row (list "ACTIVE" (car kv) (cdr kv) fc)))
                                                    (if (or f-hit? (%atoms-overlap? q-ht (car kv)) (%atoms-overlap? q-ht (cdr kv)))
                                                      (set! matched (cons row matched))
                                                      (set! rest (cons row rest))))) (cdr fg)))) fgroups)
                        (append (reverse matched) (reverse rest))))
             (s2-rows (append
                        (map (lambda (e) (list "RETRACTED" e "[DELETED FROM MEMORY]" "agm-tombstone")) tomb)
                        (map (lambda (p) (list "UNCERTAIN" (car p) "STALE_CASCADE" (string-append (cdr p) "; old value stale — derive new value ONLY if explicit rule in L2, else UNCERTAIN"))) unc-al)
                        (map (lambda (p) (list "CASCADED_CURRENT" (car p) (cadr p) (string-append "sole current value; " (cddr p)))) cas-al)
                        (map (lambda (p) (list "UPDATED_CURRENT" (car p) (cdr p) "root-update")) upd-al)
                        (map (lambda (p) (list "VERSION_SPINE" (car p) (string-join (cdr p) " -> ") "chronological")) spines)
                        s2-act-rows))
             (s2-tbl  (if (pair? s2-rows)
                        (string-trim
                          (format-org-table
                            (make-org-table-spec
                              headers: '("status" "entity" "value" "lineage")
                              rows: s2-rows
                              results-for: "epistemic_dred_focus")))
                        ""))
             (s2-qsec (map (lambda (q)
                             (string-trim
                               (format-org-section
                                 (make-org-section-spec 2 (string-append "Verbatim Quote: " (car q))
                                   tags: '("verbatim")
                                   properties: (list (cons "ID" (car q)))
                                   body: (cdr q)))))
                           q-qts))
             (s2-raw  (string-join (filter (lambda (s) (fx> (string-length s) 0)) (append s2-qsec (list s2-tbl))) "\n\n")))
        (ics-blind-dred-store-fact-dred-receipt-set! st dred)
        (ics-blind-dred-store-active-change-names-set! st (map car rmuts))
        (let-values (((s1-cl _r1 _f1) (epistemic-truncate-to-calibrated-bpe s1-raw s1-cap))
                     ((s2-cl _r2 _f2) (epistemic-truncate-to-calibrated-bpe s2-raw s2-cap)))
          (values
            (make-ics-symbolic-dred-proof-receipt
              dred crec tomb unc-al cas-al upd-al spines fgroups
              (pair? unc-al) (fx>= (length s2-act-rows) 2))
            (ics-symbolic-dred-redact-secrets s1-cl secrets)
            (ics-symbolic-dred-redact-secrets s2-cl secrets)
            secrets))))))

(def (ics-symbolic-dred-store->unfold-records
       (st : ics-blind-dred-store) tenant: (tenant : :string := "tenant_primary"))
  (let-values (((rec _s1 _s2 _secs) (ics-symbolic-dred-materialize-and-project st)))
    (let ((rows '()))
      (for-each (lambda (p) (set! rows (cons (list "CASCADED" (car p) (cadr p) "ascent-dred" tenant) rows)))
                (ics-symbolic-dred-proof-receipt-cascaded-alist rec))
      (for-each (lambda (p) (set! rows (cons (list "UNCERTAIN" (car p) (string-append "UNCERTAIN (" (cdr p) ")") "open-defeater" tenant) rows)))
                (ics-symbolic-dred-proof-receipt-uncertain-alist rec))
      (for-each (lambda (p) (set! rows (cons (list "VERSION_SPINE" (car p) (string-join (cdr p) " -> ") "bitemporal" tenant) rows)))
                (ics-symbolic-dred-proof-receipt-version-spines rec))
      (for-each (lambda (fg)
                  (let ((fval (string-join (map (lambda (kv) (string-append (car kv) "=" (cdr kv))) (cdr fg)) " ; ")))
                    (set! rows (cons (list "FACET" (car fg) fval "open-ontology" tenant) rows))
                    (for-each (lambda (kv) (set! rows (cons (list "ACTIVE" (car kv) (cdr kv) (car fg) tenant) rows)))
                              (cdr fg))))
                (ics-symbolic-dred-proof-receipt-facet-groups rec))
      (for-each (lambda (q) (set! rows (cons (list "QUOTE" (car q) (cadr q) "verbatim-quote" tenant) rows)))
                (ics-blind-dred-store-verbatim-quotes st))
      (values (reverse rows)
              (ics-symbolic-dred-proof-receipt-tombstoned-ids rec)
              (ics-blind-dred-store-dep-edges st)))))

(def (ics-adaptive-route-reasoning-effort (rec : :t))
  (if (and (ics-symbolic-dred-proof-receipt? rec)
           (or (ics-symbolic-dred-proof-receipt-has-open-defeaters? rec)
               (ics-symbolic-dred-proof-receipt-multi-facet-hit? rec)))
    (values "low" 256)
    (values "none" 0)))
