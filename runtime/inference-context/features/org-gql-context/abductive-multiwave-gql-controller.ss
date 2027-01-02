;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
;;;
;;; Domain-Agnostic Lyapunov-Bounded Multi-Wave Abductive GQL Unfold &
;;; Declarative Contract-Driven Structural AST Tree Projector (ZERO hardcoded UI buckets,
;;; ZERO prompt-format leakage into production chat).

(import (only-in :clan/poo/object .def) (only-in :std/list/list filter) (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-extract-quoted-anchors epistemic-extract-allcaps-initialisms
                 epistemic-text-matches-initialism?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise closed-world-premise-receipt-verdict closed-world-premise-receipt-missing-witnesses)
        "./org-fold-atomic-store.ss" (only-in "./org-fold-lineage-router.ss" org-fold-shannon-idf)
        "./structural-ast-scope-projector.ss"
        "./open-ontology-gql-contract.ss" "./org-babel-gql-eval.ss" "./epistemic-dred-unfold.ss" "./interactive-gql-unfold-controller.ss")

(export AbductiveMultiWaveGqlController. (struct-out ics-abductive-multiwave-receipt)
        ics-extract-structural-ast-inventory ics-render-structural-ast-inventory
        ics-extract-aria-ast-role-inventory ics-render-aria-ast-role-inventory
        ics-rank-and-enrich-unfold-rows ics-eval-abductive-gql-unfold-wave ics-run-abductive-multiwave-gql-loop)
(declare (block) (standard-bindings) (extended-bindings))

(.def AbductiveMultiWaveGqlController.
  feature-name: 'abductive-multiwave-gql-controller lean-submodule: 'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  max-waves-ceiling: 3 max-wave-bpe-ceiling: 900 complete-ast-premise-trichotomy?: #t
  contract-driven-ast-projection?: #t emuu-kv-prefix-conserving?: #t
  zero-nl-phrase-hardcoding?: #t zero-benchmark-format-leakage?: #t zero-regex?: #t)

(defstruct ics-abductive-multiwave-receipt
  ((waves-used : :fixnum) (turns-used : :fixnum) (max-waves : :fixnum) (unfolded? : :boolean)
   (prefix-conserved? : :boolean) (swa-slack-preserved? : :boolean) (premise-verdict : :symbol)
   (missing-witnesses : :list) (total-unfold-tokens : :fixnum) (unfolded-entity-ids : :list)
   (cold-cut-sections : :fixnum) (final-answer : :string)) transparent: #t final: #t)

(def (%prev-sec-id (rid : :string))
  (let ((n (string-length rid)))
    (let lp ((i (fx- n 1)))
      (cond ((fx<= i 0) #f)
            ((char=? (string-ref rid i) #\#)
             (let ((idx (string->number (substring rid (fx+ i 1) n))))
               (and (fixnum? idx) (fx> idx 0) (string-append (substring rid 0 (fx+ i 1)) (number->string (fx- idx 1))))))
            ((char-numeric? (string-ref rid i)) (lp (fx- i 1)))
            (else #f)))))

(def (%row-seen-in-org? (rid : :string) (mounted-org : :string)) => :boolean
  (and (fx> (string-length mounted-org) 0) (fx> (string-length rid) 0)
       (or (org-fold-ci-contains? mounted-org (string-join [":ID:" rid] " "))
           (org-fold-ci-contains? mounted-org (string-join ["[id='" rid "'"] "")))))

(def (%score-unfold-row (row : :list) (row-atoms : :list) (idf-ht : :t) (phrases : :list) (anc-ht : :t) (mounted-org : :string) (inits : :list := '()) (avg-len : :fixnum := 64)) => :fixnum
  (let* ((kind (if (pair? row) (car row) "")) (rid (if (fx>= (length row) 2) (cadr row) "")) (val (if (fx>= (length row) 3) (caddr row) ""))
         (prev (%prev-sec-id rid)) (lns (string-split val #\newline)) (hdr (if (pair? lns) (car lns) ""))
         (seen-b (make-hash-table)) (body-sc 0)
         (base-sc (cond ((string=? kind "L1_OUTLINE") -6000) ((and (string? prev) (%row-seen-in-org? prev mounted-org)) 260) (else 20))))
    (for-each (lambda (w)
                (when (and (hash-key? idf-ht w) (not (hash-key? seen-b w)))
                  (hash-put! seen-b w #t)
                  (let ((wt (hash-ref idf-ht w 0)))
                    (set! body-sc (fx+ body-sc (if (hash-key? anc-ht w) (fx* wt 2) wt))))))
              row-atoms)
    (let* ((rlen (max 24 (length row-atoms)))
           (norm-b (fxquotient (fx* body-sc (fx* 100 (max 24 avg-len)))
                               (max 1 (fx+ (fx* 35 (max 24 avg-len)) (fx* 65 rlen)))))
           (sc (fx+ base-sc norm-b)))
      (for-each (lambda (ph) (when (org-fold-ci-contains? val ph) (set! sc (fx+ sc 650)))) phrases)
      (for-each (lambda (it) (when (epistemic-text-matches-initialism? val it) (set! sc (fx+ sc 650)))) inits)
      (let ((seen-h (make-hash-table)))
        (for-each (lambda (w)
                    (when (and (hash-key? idf-ht w) (not (hash-key? seen-h w)) (fx>= (hash-ref idf-ht w 0) 24))
                      (hash-put! seen-h w #t)
                      (set! sc (fx+ sc (fx* 3 (hash-ref idf-ht w 0))))))
                  (epistemic-extract-multilingual-atoms hdr)))
      sc)))

(def (%enrich-l2-row-with-ast-inventory (row : :list) (idf-opt : :t := #f) (phs : :list := '()) (inv-bpe : :fixnum := 280)) => :list
  (if (not (and (fx>= (length row) 4) (string=? (car row) "L2_SECTION") (string? (caddr row)))) row
    (let* ((val (caddr row)) (lines (string-split val #\newline)) (inv (ics-extract-structural-ast-inventory lines))
           (itxt (ics-render-structural-ast-inventory inv max-bpe: inv-bpe idf-ht: idf-opt phrases: phs)))
      (if (fx= (string-length itxt) 0) row
        (let ((hdr (if (pair? lines) (car lines) "")) (rst (if (pair? lines) (string-join (cdr lines) "\n") "")))
          (cons (car row) (cons (cadr row) (cons (string-append hdr "\n" itxt "\n" rst) (cdddr row)))))))))

(def (ics-rank-and-enrich-unfold-rows (rows : :list) (question : :string) max-l2: (max-l2 : :fixnum := 4) mounted-org: (mounted-org : :string := "")) => :list
  (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
    ;; Preserve full chronological `L1_OUTLINE` rows whenever a document handle is unfolded (crucial for action counting!),
    ;; AND preserve explicitly targeted `L2_SECTION`s (<= 3 matched sections) at high AST resolution even if truncated excerpts were mounted!
    (let* ((l1-rows   (filter (lambda (r) (and (pair? r) (string=? (car r) "L1_OUTLINE"))) rows))
           (l2-all    (filter (lambda (r) (and (pair? r) (string=? (car r) "L2_SECTION"))) rows))
           (exact-sec? (and (null? l1-rows) (fx<= (length l2-all) 3)))
           (inv-bpe   (if exact-sec? 420 280))
           (unseen-l2 (if exact-sec? l2-all
                        (filter (lambda (r) (and (fx>= (length r) 2) (not (%row-seen-in-org? (cadr r) mounted-org)))) l2-all)))
           (eff-rows  (append (filter (lambda (r) (not (or (string=? (car r) "L2_SECTION") (string=? (car r) "L1_OUTLINE")))) rows)
                              (if (pair? unseen-l2) unseen-l2 l2-all)))
           (q-atoms   (epistemic-extract-multilingual-atoms question)) (inits (epistemic-extract-allcaps-initialisms question)))
      (if (fx<= (length eff-rows) 1)
        (let ((q-idf (let ((h (make-hash-table))) (for-each (lambda (w) (hash-put! h w 120)) q-atoms) (for-each (lambda (a) (hash-put! h a 300)) ancs) h)))
          (append l1-rows (map (lambda (r) (%enrich-l2-row-with-ast-inventory r q-idf phrases inv-bpe)) eff-rows)))
        (let* ((anc-ht  (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) ancs) h))
               (n-rows  (max 1 (length eff-rows))) (dfht (make-hash-table))
               (r-atms  (map (lambda (r) (let ((as (epistemic-extract-multilingual-atoms (if (fx>= (length r) 3) (caddr r) ""))))
                                           (for-each (lambda (w) (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))) as) as)) eff-rows))
               (avg-len (max 24 (fxquotient (let lp ((xs r-atms) (tot 0)) (if (null? xs) tot (lp (cdr xs) (fx+ tot (length (car xs)))))) n-rows)))
               (idf-ht  (let ((h (make-hash-table)))
                          (for-each (lambda (w) (unless (hash-key? h w) (hash-put! h w (max 1 (org-fold-shannon-idf n-rows (hash-ref dfht w 0)))))) (append ancs q-atoms)) h))
               (sorted  (c4-stable-sort (map (lambda (r as) (cons (%score-unfold-row r as idf-ht phrases anc-ht mounted-org inits avg-len) r)) eff-rows r-atms)
                                        (lambda (a b) (fx> (car a) (car b)))))
               (l2-top  (let lp ((xs sorted) (k 0) (acc '()))
                          (cond ((or (null? xs) (fx>= k max-l2)) (reverse acc))
                                ((string=? (cadr (car xs)) "L2_SECTION") (lp (cdr xs) (fx+ k 1) (cons (%enrich-l2-row-with-ast-inventory (cdar xs) idf-ht phrases inv-bpe) acc)))
                                (else (lp (cdr xs) k acc)))))
               (others  (filter (lambda (r) (not (or (string=? (car r) "L2_SECTION") (string=? (car r) "L1_OUTLINE")))) (map cdr sorted)))
               (l1-cap  (if (pair? l1-rows) (let take2 ((xs l1-rows) (k 0) (a '())) (if (or (null? xs) (fx>= k 2)) (reverse a) (take2 (cdr xs) (fx+ k 1) (cons (car xs) a)))) '())))
          (if (pair? l2-top)
            (append l1-cap others l2-top)
            (append l1-cap (map (lambda (r) (%enrich-l2-row-with-ast-inventory r idf-ht phrases inv-bpe)) (map cdr sorted)))))))))

(def (%eval-abductive-gql-unfold-records (records : :list) (tombs : :list) (dep-edges : :list) (base-org : :string) (qorg : :string) (bname : :string) (ten : :string) (bud : :fixnum) (ont : :t) (qt : :string))
  (ics-eval-gql-match-unfold-records-into-context records tombs dep-edges base-org qorg block-name: bname active-tenant: ten unfold-budget: bud ontology-contract: ont query-text: qt))

(def (ics-eval-abductive-gql-unfold-wave
       (records : :list) (tombs : :list) (dep-edges : :list) (base-context-org : :string) (query-org : :string)
       question: (qtext : :string := "") wave-idx: (widx : :fixnum := 1) unfold-budget: (budget : :fixnum := 720)
       active-tenant: (tenant : :string := "tenant_primary") ontology-contract: (ont-opt : :t := #f))
  (let* ((eff-bud (min 900 (max 240 budget))) (bname (string-append "unfold_wave_" (number->string widx))))
    (let-values (((_edoc mrec) (ics-org-babel-eval-gql-match-unfold query-org records tombs dep-edges block-name: bname active-tenant: tenant ontology-contract: ont-opt attach-results?: #f)))
      (let* ((ranked (ics-rank-and-enrich-unfold-rows (ics-gql-match-unfold-receipt-matched-rows mrec) qtext max-l2: 2 mounted-org: base-context-org))
             (cut-cnt (length ranked)))
        (let-values (((full-ctx full-urec)
                      (if (null? ranked)
                        (%eval-abductive-gql-unfold-records '() tombs dep-edges base-context-org query-org bname tenant eff-bud ont-opt qtext)
                        (%eval-abductive-gql-unfold-records
                          (map (lambda (r) (list (car r) (cadr r) (caddr r) (cadddr r) tenant "abductive_ranked_scope")) ranked)
                          tombs dep-edges base-context-org
                          (string-append "#+NAME: " bname "\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results table\nMATCH (n:Entity {scope_id: 'abductive_ranked_scope'}) RETURN n;\n#+END_SRC\n")
                          bname tenant eff-bud ont-opt qtext))))
          (let-values (((_phs ancs) (epistemic-extract-quoted-anchors qtext)))
            (let* ((obs-atoms (epistemic-extract-multilingual-atoms full-ctx))
                   (cw-rec (epistemic-verify-closed-world-premise (if (pair? ranked) '("unfolded_ast_scope") '()) ancs (if (pair? ranked) '("unfolded_ast_scope") '()) obs-atoms)))
              (values full-ctx full-urec cw-rec cut-cnt))))))))

(def (ics-run-abductive-multiwave-gql-loop
       (base-context-org : :string) (question : :string) (llm-turn-fn : :t) (wave-unfold-fn : :t)
       max-waves: (max-w : :fixnum := 2) unfold-budget: (ubud : :fixnum := 720)
       swa-ring-slack: (swa-slack : :fixnum := 1600) prefix-bpe: (pfx-bpe : :fixnum := 1400))
  (let ((eff-max (min 3 (max 1 max-w))) (pfx-h0 (c4-fnv1a-64-string base-context-org)) (pfx-len (string-length base-context-org)))
    (let lp ((cur-ctx base-context-org) (wave 0) (tot-utoks 0) (all-ids '()) (tot-cut 0) (last-verdict 'insufficient-scope) (last-miss '()) (pfx-ok-all? #t))
      (let* ((allow-unfold? (and (fx< wave eff-max) (eq? last-verdict 'insufficient-scope)))
             (raw-reply (string-trim (llm-turn-fn cur-ctx question (if allow-unfold? 1 2)))))
        (let-values (((kind gql-blk diag) (if allow-unfold? (ics-inspect-gql-unfold-turn raw-reply) (values 'none "" ""))))
          (cond
            ((and allow-unfold? (eq? kind 'valid-unfold))
             (let-values (((nxt-ctx urec cw-rec cut-n) (wave-unfold-fn cur-ctx gql-blk (fx+ wave 1) (min 900 ubud))))
               (let* ((p-ok? (and pfx-ok-all? (fx>= (string-length nxt-ctx) pfx-len) (= pfx-h0 (c4-fnv1a-64-string (substring nxt-ctx 0 pfx-len)))))
                      (v (closed-world-premise-receipt-verdict cw-rec)) (miss (closed-world-premise-receipt-missing-witnesses cw-rec))
                      (ut (ics-dred-gql-unfold-context-receipt-unfold-tokens urec)) (uids (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids urec))
                      (new? (and (fx> ut 0) (let lp-u ((xs uids)) (and (pair? xs) (or (not (member (car xs) all-ids)) (lp-u (cdr xs))))))))
                 (if new?
                   (lp nxt-ctx (fx+ wave 1) (fx+ tot-utoks ut) (append all-ids uids) (fx+ tot-cut cut-n) (if (fx< (fx+ wave 1) eff-max) 'insufficient-scope v) miss p-ok?)
                   (lp cur-ctx eff-max tot-utoks all-ids tot-cut v miss pfx-ok-all?)))))
            ((and allow-unfold? (eq? kind 'invalid-gql-block))
             (let ((ans2 (string-trim (llm-turn-fn cur-ctx (string-append question "\n[ORG_CONTRACT_GQL_REPAIR: Invalid GQL (" diag "). Answer directly from the grounded context.]") 2))))
               (values ans2 (make-ics-abductive-multiwave-receipt wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) last-verdict last-miss tot-utoks all-ids tot-cut ans2))))
            (else
             (let-values (((fk _fp _fd) (ics-inspect-gql-unfold-turn raw-reply)))
               (if (not (eq? fk 'no-unfold))
                 (let ((ans-fin (string-trim (llm-turn-fn cur-ctx (string-append question "\n[ORG_CONTRACT_FINALIZE: Unfold budget complete. Answer directly from the grounded context without emitting another GQL block.]") 2))))
                   (values ans-fin (make-ics-abductive-multiwave-receipt wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported) last-miss tot-utoks all-ids tot-cut ans-fin)))
                 (values raw-reply (make-ics-abductive-multiwave-receipt wave (fx+ wave 1) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported) last-miss tot-utoks all-ids tot-cut raw-reply)))))))))))
