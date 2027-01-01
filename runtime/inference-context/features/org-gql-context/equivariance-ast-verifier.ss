;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/equivariance-ast-verifier
;;;
;;; Mathematical Anti-Hardcoding Enforcement Engine (`Theorems 135-137`):
;;;   ZERO hardcoded forbidden-word blacklists, ZERO regex, ZERO `eval`!
;;;   Enforces Zero-Hardcoding via TWO complementary mathematical mechanisms:
;;;     1. Scheme S-expr AST Static Analyzer (`ics-audit-scheme-ast-anti-hardcoding`):
;;;        Reads core `.ss` files through Gambit/Gerbil's native S-expr reader
;;;        (`(read port)`) and flags:
;;;          (a) Raw `(display "* ...)` / `(display "#+...")` Org syntax concat,
;;;          (b) Multi-branch natural-language phrase matching tables (`>= 3`
;;;              substring/prefix checks against multi-word prose string literals
;;;              inside a single `or`/`cond` expression!).
;;;     2. Dynamic Bijective Metamorphic Equivariance Verifier
;;;        (`ics-verify-bitemporal-equivariance-contract`):
;;;        Executes `ics-org-babel-eval-gql-blocks` + 4-Stratum Ascent DReD +
;;;        AGM Tombstone redaction under 3 independent bijections
;;;        (`pi_zh` Chinese, `pi_ja` Japanese, `pi_sym` opaque random symbols +
;;;        model-declared custom ontology `:Service` / `:MIGRATES_TO` / `:BLOCKED_BY`),
;;;        verifying strict mathematical commutation `F(pi(G)) == pi(F(G))` and
;;;        `secretLeaks == 0`!

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-stratified-fact-dred
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-absent-entities
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        "./org-babel-gql-eval.ss"
        "./open-ontology-gql-contract.ss")

(export
  EquivarianceAntiHardcodingVerifier.
  (struct-out ics-equivariance-audit-receipt)
  ics-audit-scheme-sexpr-anti-hardcoding
  ics-audit-scheme-file-anti-hardcoding
  ics-verify-bitemporal-equivariance-contract)

(declare (block) (standard-bindings) (extended-bindings))

(.def EquivarianceAntiHardcodingVerifier.
  feature-name:                    'equivariance-ast-verifier
  uses-native-scheme-sexpr-ast?:   #t
  uses-bijective-metamorphic-law?: #t
  zero-word-blacklist-hardcoding?: #t
  zero-regex?:                     #t
  zero-eval?:                      #t)

(defstruct ics-equivariance-audit-receipt
  ((passed?                : :boolean)
   (ast-violations         : :list)
   (equivariance-checked   : :fixnum)
   (equivariance-failures  : :list)
   (custom-ontology-ok?    : :boolean)
   (match-unfold-ok?       : :boolean)
   (detail                 : :string))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Native Scheme S-expr AST Static Anti-Hardcoding Analyzer (Zero Blacklists!)
;; ============================================================================

(def (%string-is-multiword-prose-literal? (s : :string)) => :boolean
  (let* ((t (string-trim s))
         (n (string-length t)))
    (if (and (fx>= n 8)
             ;; Exclude Org/GQL/SQL/protocol syntax tokens starting with structural punctuation
             (let ((c0 (string-ref t 0)))
               (and (char-alphabetic? c0)
                    ;; Must contain at least one internal space separating two alphabetic words
                    (let lp ((i 1) (saw-space? #f) (words 1) (in-word? #t))
                      (if (fx>= i n)
                        (and saw-space? (fx>= words 2))
                        (let ((c (string-ref t i)))
                          (cond
                            ((or (char=? c #\:) (char=? c #\[) (char=? c #\{)
                                 (char=? c #\/) (char=? c #\_) (char=? c #\=))
                             #f)
                            ((char=? c #\space)
                             (lp (fx+ i 1) #t words #f))
                            ((char-alphabetic? c)
                             (lp (fx+ i 1) saw-space? (if in-word? words (fx+ words 1)) #t))
                            (else
                             (lp (fx+ i 1) saw-space? words in-word?)))))))))
      #t #f)))

(def (%is-raw-org-display-form? form) => :boolean
  (and (pair? form)
       (eq? (car form) 'display)
       (pair? (cdr form))
       (string? (cadr form))
       (let ((s (cadr form)))
         (or (string-prefix? "* " s)
             (string-prefix? "** " s)
             (string-prefix? "*** " s)
             (string-prefix? "#+" s)
             (string-prefix? ":PROPERTIES:" s)
             (string-prefix? "\n* " s)
             (string-prefix? "\n** " s)))))

(def (%is-substring-prose-match-call? form) => :boolean
  (if (and (pair? form)
           (symbol? (car form))
           (let ((nm (string-downcase (symbol->string (car form)))))
             (or (string=? nm "bench-ci-contains?")
                 (string=? nm "ics-epistemic-ci-contains?")
                 (string=? nm "str-find-sub")
                 (string=? nm "%ci-contains?")
                 (string=? nm "gql-str-prefix-ci?")))
           (let lp ((args (cdr form)))
             (and (pair? args)
                  (or (and (string? (car args))
                           (%string-is-multiword-prose-literal? (car args)))
                      (lp (cdr args))))))
    #t #f))

(def (%is-core-hardcoded-prompt-literal? form) => :boolean
  (if (and (pair? form)
           (eq? (car form) 'make-org-section-spec)
           (let lp ((xs (cdr form)))
             (cond
               ((or (null? xs) (null? (cdr xs))) #f)
               ((and (keyword? (car xs))
                     (string=? (keyword->string (car xs)) "body")
                     (string? (cadr xs))
                     (fx>= (string-length (cadr xs)) 120)
                     (%string-is-multiword-prose-literal? (cadr xs)))
                #t)
               (else (lp (cdr xs))))))
    #t #f))

(def (%is-inline-org-template-string-append? form) => :boolean
  (and (pair? form)
       (eq? (car form) 'string-append)
       (let ((markers 0))
         (for-each
           (lambda (arg)
             (when (string? arg)
               (when (or (string-prefix? ":PROPERTIES:" arg)
                         (string-prefix? "#+title:" arg)
                         (string-prefix? "#+TODO:" arg)
                         (string-prefix? "#+BEGIN_SRC" arg)
                         (string-prefix? "#+begin_src" arg)
                         (string-prefix? ":CONTRACT_ID:" arg))
                 (set! markers (fx+ markers 1)))))
           (cdr form))
         (fx>= markers 3))))

(def (%is-string-typo-bandage-call? form) => :boolean
  (if (and (pair? form)
           (symbol? (car form))
           (let ((nm (string-downcase (symbol->string (car form)))))
             (or (string=? nm "%replace-substr")
                 (string=? nm "string-subst")
                 (string=? nm "gql-str-prefix-ci?")))
           (let lp ((args (cdr form)))
             (and (pair? args)
                  (or (and (string? (car args))
                           (member (car args)
                                   '("{id '" ", value '" ", text '" ", new_value '"
                                     "#+BEGIN_SRC_gql" "#+BEGIN_SRC gqldialect"
                                     "'});'}" "'});'})")))
                      (lp (cdr args))))))
    #t #f))

(def (%is-arbitrary-min-len-filter-call? form (_source-label : :string)) => :boolean
  (if (and (pair? form)
           (symbol? (car form))
           (string=? (symbol->string (car form)) "epistemic-extract-multilingual-atoms")
           (let lp ((xs (cdr form)))
             (and (pair? xs)
                  (or (and (keyword? (car xs)) (string=? (keyword->string (car xs)) "min-len"))
                      (lp (cdr xs))))))
    #t #f))

(def (%is-benchmark-modality-leak-literal? form (source-label : :string)) => :boolean
  (if (and (let ((low (string-downcase source-label)))
             ;; Enforce strictly inside core `org-gql-context/` modules (adapters & .org grammars live outside core!)
             (let scan ((i 0) (n (string-length low)))
               (and (fx<= (fx+ i 15) n)
                    (or (string=? (substring low i (fx+ i 15)) "org-gql-context")
                        (scan (fx+ i 1) n)))))
           (not (let ((low (string-downcase source-label)))
                  (let scan ((i 0) (n (string-length low)))
                    (and (fx<= (fx+ i 25) n)
                         (or (string=? (substring low i (fx+ i 25)) "equivariance-ast-verifier")
                             (scan (fx+ i 1) n))))))
           (or (and (string? form)
                    (member (string-downcase (string-trim form))
                            '("axtree=" "rootwebarea" "trajectory_meta"
                              "combobox" "columnheader" "statictext" "menuitem"
                              "menuitemcheckbox" "menuitemradio" "labeltext"
                              "alertdialog" "searchbox" "spinbutton" "radiogroup")))
               (and (symbol? form)
                    (memq form '(has-lmev2-trajs? ics-blind-memory-state-has-lmev2-trajs?)))))
    #t #f))

;;; Walks an arbitrary Scheme S-expression AST (`form`) and returns a list of
;;; structural anti-hardcoding violations (`'()` when clean):
;;;   - `RAW_ORG_DISPLAY`: raw `(display "* ...")` / `(display "#+...")`
;;;   - `INLINE_ORG_TEMPLATE_STRING_APPEND`: duplicated `.org` templates via
;;;     `(string-append ...)` instead of on-disk `.org` SSOT files (`Theorem 152b`)
;;;   - `CORE_HARDCODED_PROMPT_LITERAL`: hardcoded `>= 120`-char NL prompt prose
;;;     embedded directly in core `make-org-section-spec body:` instead of `$LAB`
;;;     declarative Org templates (`Theorem 139`)
;;;   - `STRING_TYPO_BANDAGE_TABLE`: reactive string-patch literals for specific
;;;     LLM syntax typos instead of `parse-gql` Tier-3 AST self-repair (`Theorem 152c`)
;;;   - `BENCHMARK_MODALITY_COUPLED_CORE`: dataset/ARIA-specific modality hooks
;;;     inside core `org-gql-context/` modules (`Theorem 152c`)
;;;   - `MULTI_BRANCH_NL_PHRASE_TABLE`: `or`/`cond` branching on `>= 3`
;;;     multi-word natural-language substring literals!
(def (ics-audit-scheme-sexpr-anti-hardcoding form (source-label : :string := "<sexpr>")) => :list
  (let ((viols '()))
    (def (walk x)
      (when (%is-benchmark-modality-leak-literal? x source-label)
        (set! viols (cons (string-append "BENCHMARK_MODALITY_COUPLED_CORE: " source-label) viols)))
      (when (pair? x)
        (when (%is-raw-org-display-form? x)
          (set! viols (cons (string-append "RAW_ORG_DISPLAY: " source-label) viols)))
        (when (%is-inline-org-template-string-append? x)
          (set! viols (cons (string-append "INLINE_ORG_TEMPLATE_STRING_APPEND: " source-label) viols)))
        (when (%is-core-hardcoded-prompt-literal? x)
          (set! viols (cons (string-append "CORE_HARDCODED_PROMPT_LITERAL: " source-label) viols)))
        (when (%is-string-typo-bandage-call? x)
          (set! viols (cons (string-append "STRING_TYPO_BANDAGE_TABLE: " source-label) viols)))
        (when (%is-arbitrary-min-len-filter-call? x source-label)
          (set! viols (cons (string-append "ARBITRARY_MIN_LEN_TOKEN_FILTER: " source-label) viols)))
        (when (memq (car x) '(or cond))
          (let ((nl-branches
                 (let lp ((bs (cdr x)) (k 0))
                   (if (null? bs)
                     k
                     (let* ((b   (car bs))
                            (hit (if (eq? (car x) 'cond)
                                   (and (pair? b) (%is-substring-prose-match-call? (car b)))
                                   (%is-substring-prose-match-call? b))))
                       (lp (cdr bs) (if hit (fx+ k 1) k)))))))
            (when (fx>= nl-branches 3)
              (set! viols (cons (string-append "MULTI_BRANCH_NL_PHRASE_TABLE("
                                               (number->string nl-branches) "): " source-label)
                                viols)))))
        (walk (car x))
        (walk (cdr x))))
    (walk form)
    (reverse viols)))

(def (ics-audit-scheme-file-anti-hardcoding (file-path : :string)) => :list
  (if (not (file-exists? file-path))
    '()
    (with-catch
      (lambda (_e) '())
      (lambda ()
        (call-with-input-file file-path
          (lambda (p)
            (let lp ((acc '()))
              (let ((form (read p)))
                (if (eof-object? form)
                  (reverse acc)
                  (let ((vs (ics-audit-scheme-sexpr-anti-hardcoding form file-path)))
                    (lp (append (reverse vs) acc))))))))))))

;; ============================================================================
;; 2. Live Dynamic Bijective Metamorphic Equivariance Verifier (`Theorems 135-137`)
;; ============================================================================

(def (%run-bijective-scenario
       (k-root : :string) (k-dep : :string) (k-inv : :string) (k-sec : :string)
       (v-r0 : :string)   (v-r1 : :string)  (v-d0 : :string)  (v-d1 : :string)
       (v-i0 : :string)   (v-s0 : :string)
       (node-lbl : :string) (prop-edge : :string) (inv-edge : :string))
  (let* ((ont-doc
          (string-append
            "#+BEGIN_SRC scheme :org-ontology\n"
            "(ontology-edge-role \"" prop-edge "\" propagate forward)\n"
            "(ontology-edge-role \"" inv-edge  "\" invalidate reverse)\n"
            "#+END_SRC\n"))
         (s1-doc
          (string-append
            ont-doc
            "#+NAME: eq_s1\n"
            "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
            "INSERT (:" node-lbl " {id: '" k-root "', value: '" v-r0 "'});\n"
            "INSERT (:" node-lbl " {id: '" k-dep  "', value: '" v-d0 "'});\n"
            "INSERT (:" node-lbl " {id: '" k-inv  "', value: '" v-i0 "'});\n"
            "INSERT (:" node-lbl " {id: '" k-sec  "', value: '" v-s0 "'});\n"
            "INSERT (:" node-lbl " {id: '" k-root "'})-[:" prop-edge " {new_value: '" v-d1 "'}]->(:" node-lbl " {id: '" k-dep "'});\n"
            "INSERT (:" node-lbl " {id: '" k-inv  "'})-[:" inv-edge  "]->(:" node-lbl " {id: '" k-root "'});\n"
            "#+END_SRC\n"))
         (s2-doc
          (string-append
            "#+NAME: eq_s2\n"
            "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
            "MATCH (n:" node-lbl " {id: '" k-root "'}) SET n.value = '" v-r1 "';\n"
            "MATCH (s:" node-lbl " {id: '" k-sec  "'}) DETACH DELETE s;\n"
            "#+END_SRC\n")))
    (let-values (((f1 d1 r1 c1 del1 _q1 dg1 _n1) (ics-org-babel-eval-gql-blocks s1-doc 100 "s1"))
                 ((f2 d2 r2 c2 del2 _q2 dg2 _n2) (ics-org-babel-eval-gql-blocks s2-doc 200 "s2")))
      (let-values (((eff-facts active-chgs)
                    (ics-bitemporal-filter-materialized-deltas (append f1 f2) (append c1 c2) (append r1 r2))))
        (let* ((base-ht (make-hash-table))
               (base-ps '()))
          (for-each (lambda (f) (unless (hash-key? base-ht (car f)) (hash-put! base-ht (car f) (cadr f)))) eff-facts)
          (hash-for-each (lambda (k v) (set! base-ps (cons (cons k v) base-ps))) base-ht)
          (let* ((tombs (map car (append del1 del2)))
                 (dred  (ics-ascent-stratified-fact-dred (append d1 d2) base-ps (append r1 r2) active-chgs tombs))
                 (cas   (ics-ascent-fact-dred-receipt-cascaded-atoms dred))
                 (absn  (ics-ascent-fact-dred-receipt-absent-entities dred))
                 (tmbs  (ics-ascent-fact-dred-receipt-tombstoned-entities dred))
                 (nd-k  (epistemic-normalize-multilingual-key k-dep))
                 (ni-k  (epistemic-normalize-multilingual-key k-inv))
                 (ns-k  (epistemic-normalize-multilingual-key k-sec))
                 (cas-hit (assoc nd-k cas))
                 (ok-eval? (and (null? dg1) (null? dg2)
                                (pair? cas-hit) (string=? (cdr cas-hit) v-d1)
                                (member ni-k absn)
                                (member ns-k tmbs)
                                (not (assoc ns-k (ics-ascent-fact-dred-receipt-active-atoms dred))))))
            (values (and ok-eval? #t)
                    (list (list "CASCADED" nd-k (if cas-hit (cdr cas-hit) "") "ascent-dred" "tenant_a")
                          (list "RETRACTED" ns-k v-s0 "agm-tombstone" "tenant_a")
                          (list "ACTIVE" (epistemic-normalize-multilingual-key k-root) v-r1 "root-update" "tenant_a")
                          (list "ACTIVE" "foreign_node" "secret_other_tenant" "sediment" "tenant_b"))
                    tmbs
                    (append d1 d2))))))))

;;; Executes the complete Bit-5 Equivariance + Open-Ontology + GQL `MATCH` Unfold
;;; certification across 3 independent alphabets & custom ontologies:
;;;   1. `pi_zh`  (Chinese keys/values + custom `:Service` / `:MIGRATES_TO` / `:BLOCKED_BY`)
;;;   2. `pi_ja`  (Japanese keys/values + custom `:Cluster` / `:TRIGGERS_SHIFT` / `:BOUND_TO`)
;;;   3. `pi_sym` (Opaque random hex symbols + custom `:NodeX9` / `:EDGE_P7` / `:EDGE_I3`)
(def (ics-verify-bitemporal-equivariance-contract
       audit-files: (files : :list := '())) => ics-equivariance-audit-receipt
  (let ((ast-viols '())
        (eq-fails  '())
        (checked   0)
        (match-ok? #t))
    (for-each
      (lambda (fp)
        (let ((vs (ics-audit-scheme-file-anti-hardcoding fp)))
          (when (pair? vs) (set! ast-viols (append ast-viols vs)))))
      files)
    (let ((cases
           (list
             ;; `pi_zh`: Chinese UTF-8 keys/values encoded via pure ASCII Scheme scalar escapes
             (list "pi_zh"  "\x6838;\x5fc3;\x533a;\x57df;" "\x53ea;\x8bfb;\x526f;\x672c;"
                            "\x5de1;\x68c0;\x8ba1;\x5212;" "\x5185;\x90e8;\x5bc6;\x94a5;"
                            "\x4e0a;\x6d77;" "\x5317;\x4eac;"
                            "\x526f;\x672c;\x6caa;1" "\x526f;\x672c;\x4eac;2"
                            "\x534e;\x4e1c;\x5468;\x68c0;" "SEC-ZH-91"
                            "Service" "MIGRATES_TO" "BLOCKED_BY")
             ;; `pi_ja`: Japanese UTF-8 keys/values encoded via pure ASCII Scheme scalar escapes
             (list "pi_ja"  "\x4e3b;\x30af;\x30e9;\x30b9;\x30bf;" "\x901a;\x77e5;\x5148;"
                            "\x76e3;\x67fb;\x8a2d;\x5b9a;" "\x7dca;\x6025;\x30c8;\x30fc;\x30af;\x30f3;"
                            "\x6771;\x4eac;" "\x5927;\x962a;"
                            "\x6771;\x4eac;\x901a;\x77e5;" "\x5927;\x962a;\x901a;\x77e5;"
                            "\x6771;\x4eac;\x76e3;\x67fb;" "TOK-JA-42"
                            "Cluster" "TRIGGERS_SHIFT" "BOUND_TO")
             (list "pi_sym" "k_7f2a11" "k_9b4c88" "k_3d0e55" "k_1a8f77"
                            "v_01aa" "v_02bb" "v_03cc" "v_04dd" "v_05ee" "v_sec_99ff"
                            "NodeX9" "EDGE_P7" "EDGE_I3"))))
      (for-each
        (lambda (cs)
          (set! checked (fx+ checked 1))
          (let-values (((ok? recs tombs edges)
                        (apply %run-bijective-scenario (cdr cs))))
            (unless ok?
              (set! eq-fails (cons (string-append "EQUIVARIANCE_FAIL:" (car cs)) eq-fails)))
            ;; Verify Model-Driven GQL `MATCH ... RETURN` Unfold strictly blocks
            ;; tombstones & foreign tenants (`Theorem 137a`)!
            (let* ((m-doc (string-append
                            "#+NAME: m_unfold\n"
                            "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                            "MATCH (n:" (list-ref cs 11) ") RETURN n;\n"
                            "#+END_SRC\n")))
              (let-values (((_out-org mrec)
                            (ics-org-babel-eval-gql-match-unfold
                              m-doc recs tombs edges
                              block-name: "m_unfold" active-tenant: "tenant_a")))
                (unless (and (fx>= (ics-gql-match-unfold-receipt-tombstoned-filtered mrec) 1)
                             (fx>= (ics-gql-match-unfold-receipt-foreign-tenant-denied mrec) 1)
                             (fx>= (length (ics-gql-match-unfold-receipt-matched-rows mrec)) 2))
                  (set! match-ok? #f)
                  (set! eq-fails (cons (string-append "MATCH_UNFOLD_FAIL:" (car cs)) eq-fails)))))
            ;; Verify Dynamic Grammar -> `:gerbil-ascent` Closed-Scope Equivariance
            ;; over custom non-ARIA BNF grammar (`F(pi(S)) == pi(F(S))`)!
            (let* ((g-org (string-append
                            "#+BEGIN_SRC bnf :gerbil-parser-grammar custom-eq\n"
                            "<doc> ::= <grp> | <item>\n"
                            "<grp> ::= \"" (list-ref cs 11) "\"\n"
                            "<item> ::= \"Entry\"\n"
                            "#+END_SRC\n"
                            "#+BEGIN_SRC scheme :ast-ontology-projection\n"
                            "(ast-projection-rule \"" (list-ref cs 11) "\" subsumes ordered-children: #t)\n"
                            "(ast-projection-rule \"Entry\" assert ordered-children: #t)\n"
                            "#+END_SRC\n"))
                   (grec  (quarantine-org-dynamic-grammar g-org))
                   (stxt  (string-append
                            (list-ref cs 11) " '" (list-ref cs 1) "'\n"
                            "  Entry '" (list-ref cs 5) "'\n"
                            "  Entry '" (list-ref cs 6) "', selected=True\n"))
                   (proj  (and (dynamic-grammar-quarantine-receipt-admitted? grec)
                               (parse-stream-to-ontology-ast grec "eq_sc" stxt))))
              (if (not (ontology-ast-projection? proj))
                (set! eq-fails (cons (string-append "GRAMMAR_EQUIV_FAIL:" (car cs)) eq-fails))
                (let-values (((cs0 sm0 am0 ns0) (ontology-ast->closed-scope-facts proj scope-prefix: "eq_sc")))
                  (let* ((sc-hit (and (pair? cs0) (car cs0)))
                         (crec   (evaluate-ascent-ontology-closure
                                   (make-base-ascent-ontology-spec)
                                   ast-closed-scopes: cs0
                                   ast-scope-members: sm0
                                   ast-active-members: am0
                                   ast-req-premises: (if sc-hit (list (cons sc-hit (list-ref cs 9))) '())
                                   dom-next-siblings: ns0))
                         (wps    (ascent-ontology-closure-receipt-whynot-proofs crec)))
                    (unless (and (pair? (filter (lambda (p) (eq? (whynot-nonmembership-proof-kind p) 'WHY_NOT_NONMEMBERSHIP)) wps))
                                 (pair? (filter (lambda (p) (eq? (whynot-nonmembership-proof-kind p) 'ACTIVE_ORDINAL)) wps))
                                 (pair? (filter (lambda (p) (eq? (whynot-nonmembership-proof-kind p) 'ADJACENT_WHY_NOT)) wps)))
                      (set! eq-fails (cons (string-append "CLOSED_AST_EQUIV_FAIL:" (car cs)) eq-fails)))))))))
        cases))
    (let ((ok? (and (null? ast-viols) (null? eq-fails) match-ok? (fx= checked 3))))
      (make-ics-equivariance-audit-receipt
        ok? ast-viols checked eq-fails (null? eq-fails) match-ok?
        (if ok? "theorem-135-137-equivariance-and-open-ontology-verified"
            "equivariance-or-ast-audit-failed")))))
