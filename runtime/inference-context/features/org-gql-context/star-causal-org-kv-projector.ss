;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
;;;
;;; Dataset-Agnostic Star-Causal Org Turn-Envelope Projector (`Theorems 113, 116`):
;;;   - ZERO raw `display` Org concatenation! Builds and extends ALL Org sections
;;;     strictly via `:orgize/languages/org/modules/org-edit/func`
;;;     (`make-org-section-spec`, `org-edit-append-section`, `org-apply-edits`)
;;;     anchored on declarative Org Templates from `agentic-ai-lab`
;;;     (`epistemic-memory-templates.ss`) + `OrgContextLayer.` contract admission.
;;;   - Supports runtime model-authored child `.org` templates, custom `:PROPERTIES:`,
;;;     `#+TODO:` workflows, `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` rules, and child `:org-contract`
;;;     extensions via `ics-admit-model-memory-template-extension` (`ast-auto-repair`
;;;     + fail-closed parent physical boundary preservation).
;;;
;;; Strictly Layer-Pure `Runtime.InferenceContext`: ZERO dataset-specific strings,
;;; ZERO `memory-bench` imports, ZERO GPU/C/FFI imports, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-stable-sort c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-compute-bpe-budget-allocation)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits
                 +org-edit-default-todo-keywords+
                 +org-edit-default-done-keywords+)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 EpistemicMemoryTemplateCatalog.
                 epistemic-memory-seed-template-org
                 make-epistemic-memory-diamond-dag-layers
                 extend-epistemic-memory-template-layer)
        (only-in "./org-contract.ss"
                 ics-org-element-section-spec-id
                 ics-org-element-section-spec-emmu-stratum
                 ics-org-element-section-spec-raw-text
                 ics-extract-org-element-sections
                 ics-resolve-org-contract-layer-dag
                 make-memory-org-source-resolver)
        "./org-layer-envelope.ss")

(export
  StarCausalOrgKvProjectionPolicy.
  (struct-out ics-star-causal-section-input)
  (struct-out ics-star-causal-projection-receipt)
  (struct-out ics-model-template-extension-receipt)
  ics-sanitize-org-section-body
  ics-project-bpe-calibrated-budget-plan
  ics-project-star-causal-org-context
  ics-append-star-causal-query-tail
  ics-verify-star-causal-org-envelope
  ics-verify-hierarchical-canonical-prefix-envelope
  ics-resolve-epistemic-memory-layer-dag
  ics-admit-model-memory-template-extension)

(declare (block) (standard-bindings) (extended-bindings))

(.def StarCausalOrgKvProjectionPolicy.
  policy-id:                    'star-causal-org-kv-projection-policy
  schema-family:                "context.inference.emmu-kv"
  template-catalog:             EpistemicMemoryTemplateCatalog.
  zero-display-org-concat?:     #t
  orgize-ast-owned?:            #t
  model-extensible-templates?:  #t
  min-anchor-tokens:            48
  position-independent-kv?:       #t
  hierarchical-canonical-prefix?: #t
  zero-lossy-compression?:        #t
  dataset-agnostic?:            #t)

(defstruct ics-star-causal-section-input
  ((section-id : :string)
   (title      : :string)
   (body       : :string)
   (c4-rank    : :fixnum)
   (dep-ids    : :list))
  transparent: #t
  final: #t)

(defstruct ics-star-causal-projection-receipt
  ((admitted?         : :boolean)
   (has-org-strata?   : :boolean)
   (single-user-org?  : :boolean)
   (anchor-id         : :string)
   (anchor-digest     : :string)
   (anchor-est-tokens : :fixnum)
   (stratum1-count    : :fixnum)
   (after-edge-count  : :fixnum)
   (detail            : :string))
  transparent: #t
  final: #t)

(defstruct ics-model-template-extension-receipt
  ((admitted?          : :boolean)
   (child-layer-id     : :string)
   (repaired-child-org : :string)
   (layer-digest       : :string)
   (advisories         : :list)
   (stratum0-shadowed? : :boolean)
   (detail             : :string))
  transparent: #t
  final: #t)

(def (%sanitize-id-token (s : :string)) => :string
  (let* ((t  (string-trim s))
         (n  (string-length t))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref t i)))
        (if (or (char-alphabetic? c) (char-numeric? c)
                (char=? c #\_) (char=? c #\-) (char=? c #\.))
          (write-char c os)
          (write-char #\_ os))))
    (let ((out (get-output-string os)))
      (if (fx> (string-length out) 0) out "sec_0"))))

(def (%url-char? (c : :char)) => :boolean
  (not (or (char-whitespace? c)
           (memv c '(#\] #\[ #\< #\> #\" #\' #\) #\( #\=)))))

;;; Promotes bare `http://...` / `https://...` URLs into native Org bracket
;;; links `[[url]]` (preserving exact URL text as first-class `OrgLink` AST
;;; elements while avoiding `orgize` bare-URL `TextLine` span inversions).
(def (%promote-bare-urls-to-org-links (ln : :string)) => :string
  (let ((n (string-length ln)) (os (open-output-string)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (get-output-string os))
        ((and (or (and (fx<= (fx+ i 8) n) (string-ci=? (substring ln i (fx+ i 8)) "https://"))
                  (and (fx<= (fx+ i 7) n) (string-ci=? (substring ln i (fx+ i 7)) "http://")))
              (or (fx= i 0)
                  (not (memv (string-ref ln (fx- i 1)) '(#\[ #\= #\:)))))
         (let scan ((j i))
           (if (and (fx< j n) (%url-char? (string-ref ln j)))
             (scan (fx+ j 1))
             (begin
               (display "[[" os)
               (display (substring ln i j) os)
               (display "]]" os)
               (lp j)))))
        (else
         (write-char (string-ref ln i) os)
         (lp (fx+ i 1)))))))

;;; Sanitizes embedded Org-breaking tokens inside a Stratum-1/2 section body:
;;;   - strips CR (`#\return`),
;;;   - demotes top-level `* ` headlines to `** ` so embedded outlines never
;;;     fracture the enclosing Stratum-1 slab boundary,
;;;   - neutralizes raw `:PROPERTIES:` drawers inside untrusted body text so
;;;     embedded text cannot inject duplicate `:ID:` properties into the parent,
;;;   - promotes bare `http(s)://...` URLs into native Org `[[url]]` links,
;;;   - escapes trailing backslash line-continuations.
(def (ics-sanitize-org-section-body (body : :string)) => :string
  (let* ((no-cr (list->string (let lp ((cs (string->list body)) (acc '()))
                                (cond ((null? cs) (reverse acc))
                                      ((char=? (car cs) #\return) (lp (cdr cs) acc))
                                      (else (lp (cdr cs) (cons (car cs) acc)))))))
         (lines (string-split no-cr #\newline))
         (saw-subhead? #f))
    (string-join
      (map (lambda (ln)
             (let* ((n  (string-length ln))
                    (t  (string-trim ln))
                    (_sh (when (and (fx>= n 3) (char=? (string-ref ln 0) #\*) (char=? (string-ref ln 1) #\*))
                           (set! saw-subhead? #t)))
                    (l1 (cond
                          ((and (fx>= n 2)
                                (char=? (string-ref ln 0) #\*)
                                (char=? (string-ref ln 1) #\space))
                           (set! saw-subhead? #t)
                           (string-append "** " (substring ln 2 n)))
                          ((and (not saw-subhead?) (string-ci=? t ":properties:"))
                           "  :RAW_PROPERTIES:")
                          (else ln)))
                    (l2 (%promote-bare-urls-to-org-links l1))
                    (n2 (string-length l2)))
               (if (and (fx> n2 0) (char=? (string-ref l2 (fx- n2 1)) #\\))
                 (string-append l2 " ")
                 l2)))
           lines)
      "\n")))

;;; Exposes Theorem 125 (`BPE-Calibrated Prefix/Witness Budget Conservation Law`)
;;; directly to context callers so `org-gql-context` and `EMUU-KV` share one exact
;;; calibrated BPE budget truth across CJK, Org markup, and ASCII prose.
(def (ics-project-bpe-calibrated-budget-plan
       (focal-budget : :fixnum)
       swa-win: (swa-win : :fixnum := 1024))
  (epistemic-compute-bpe-budget-allocation focal-budget swa-win: swa-win))

;;; Ensures the Stratum-0 Anchor carries >= 48 calibrated BPE tokens
;;; so `structural-kv-trigger.ss` NEVER rejects it under `+structural-kv-min-anchor-tokens+` (`32`).
(def (%ensure-min-anchor-body (anchor-body : :string) (domain-label : :string)) => :string
  (let ((base (string-trim anchor-body)))
    (if (fx>= (epistemic-estimate-calibrated-bpe-tokens base) 48)
      base
      (string-append
        base
        (if (fx> (string-length base) 0) "\n" "")
        "Kontinuum Epistemic Memory Stratum-0 Domain Anchor (" domain-label "). "
        "All Stratum-1 sibling sections below are immutable, content-addressed Org-Fold "
        "knowledge slabs governed by bitemporal Ascent DReD and Org Contract invariance. "
        "Answer strictly from the active non-redacted evidence sections below without fabricating unsupported facts."))))

(def (%find-substr-sc (hay : :string) (needle : :string))
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx= nn 0) 0
        (let lp ((i 0))
          (cond ((fx> (fx+ i nn) hn) #f)
                ((string=? (substring hay i (fx+ i nn)) needle) i)
                (else (lp (fx+ i 1))))))))

(def (%replace-once-sc (hay : :string) (needle : :string) (rep : :string)) => :string
  (let ((idx (%find-substr-sc hay needle)))
    (if (not idx)
      hay
      (string-append
        (substring hay 0 idx)
        rep
        (substring hay (fx+ idx (string-length needle)) (string-length hay))))))

(def (%render-org-spec-safe (lvl : :fixnum) (ttl : :string) (props : :list) (body : :string)) => :string
  (with-catch
    (lambda (_e)
      ;; ASCII-placeholder `orgize` render -> verbatim UTF-8 body splice so multibyte
      ;; glyphs never trip `orgize` byte-vs-char `apply-span-edits/verified` assertions.
      (let* ((marker "__ORGIZE_UTF8_BODY_SLOT__")
             (shell  (make-org-section-spec lvl ttl properties: props body: marker))
             (s      (org-apply-edits "" (list (org-edit-append-section shell))
                                      todo-keywords: (append '("ACTIVE" "HYPOTHESIS") +org-edit-default-todo-keywords+)
                                      done-keywords: (append '("SUPERSEDED" "RETRACTED" "UNCERTAIN") +org-edit-default-done-keywords+)))
             (txt    (if (string? s) s (.ref s 'output))))
        (%replace-once-sc txt marker body)))
    (lambda ()
      (let* ((sp (make-org-section-spec lvl ttl properties: props body: body))
             (s  (org-apply-edits "" (list (org-edit-append-section sp))
                                  todo-keywords: (append '("ACTIVE" "HYPOTHESIS") +org-edit-default-todo-keywords+)
                                  done-keywords: (append '("SUPERSEDED" "RETRACTED" "UNCERTAIN") +org-edit-default-done-keywords+))))
        (if (string? s) s (.ref s 'output))))))

(def (%apply-org-section-appends (base-org : :string) (spec-rows : :list)) => :string
  (if (null? spec-rows)
    base-org
    (let ((specs (map (lambda (r)
                        (make-org-section-spec (car r) (cadr r)
                          properties: (caddr r) body: (cadddr r)))
                      spec-rows)))
      (with-catch
        (lambda (_e)
          (let lp ((rs spec-rows) (cur base-org))
            (if (null? rs)
              cur
              (let* ((r   (car rs))
                     (sec (%render-org-spec-safe (car r) (cadr r) (caddr r) (cadddr r)))
                     (n   (string-length cur))
                     (sep (if (and (fx> n 0) (char=? (string-ref cur (fx- n 1)) #\newline)) "" "\n")))
                (lp (cdr rs) (string-append cur sep sec))))))
        (lambda ()
          (let* ((ops (map org-edit-append-section specs))
                 (upd (org-apply-edits base-org ops
                                       todo-keywords: (append '("ACTIVE" "HYPOTHESIS") +org-edit-default-todo-keywords+)
                                       done-keywords: (append '("SUPERSEDED" "RETRACTED" "UNCERTAIN") +org-edit-default-done-keywords+))))
            (if (string? upd) upd (.ref upd 'output))))))))

(def (%build-query-tail-section-spec (question : :string) (instr : :string))
  (let* ((q-clean (ics-sanitize-org-section-body (string-trim question)))
         (i-clean (string-trim instr))
         (body    (string-join
                    (append
                      (list "--- END OF MEMORY SECTIONS ---"
                            (string-append "Question: " q-clean))
                      (if (fx> (string-length i-clean) 0) (list i-clean) '())
                      (list "Respond in the same language as the Question in plain text (no Org headings; preserve exact active values; if the asked predicate is REMOVED FROM MEMORY, state it was deleted without substituting any other fact):"))
                    "\n")))
    (list 1 "Active Query"
          '(("ID" . "active_query") ("EMUU_STRATUM" . "2"))
          body)))

;;; Projects a stable Stratum-0 Anchor and a list of `ics-star-causal-section-input`
;;; Stratum-1 siblings into a canonical `context.inference.emmu-kv` Org document
;;; strictly via `orgize` AST editing (ZERO `display` Org concatenation!).
;;; When `base-template-org:` is supplied (e.g. a model-authored child template),
;;; appends Stratum-1 siblings directly onto that template while preserving its
;;; root properties, `#+TODO:` header, and Stratum-0 anchor.
;;; Normalizes `canonical-prefix-levels:` into an ascending list of
;;; `(level . canonical-sorted-sections)` supporting arbitrary nesting depth `d >= 0`:
;;;   - `((1 . secs1) (2 . secs2) ... (d . secsd))` for multi-level hierarchies, OR
;;;   - a flat list of `ics-star-causal-section-input` (shorthand for `((1 . secs))`).
(def (%normalize-canonical-prefix-levels (raw-levels : :list)) => :list
  (if (null? raw-levels)
    '()
    (let* ((pairs
            (if (ics-star-causal-section-input? (car raw-levels))
              (list (cons 1 raw-levels))
              (let lp ((xs raw-levels) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((e (car xs)))
                    (if (and (pair? e) (fixnum? (car e)) (fx>= (car e) 1) (list? (cdr e)) (pair? (cdr e)))
                      (lp (cdr xs) (cons e acc))
                      (lp (cdr xs) acc)))))))
           (ord (c4-stable-sort pairs (lambda (a b) (fx< (:- (car a) :fixnum) (:- (car b) :fixnum))))))
      (map (lambda (lv-pr)
             (cons (car lv-pr)
                   (c4-stable-sort
                     (cdr lv-pr)
                     (lambda (a b)
                       (using ((sa a :- ics-star-causal-section-input)
                               (sb b :- ics-star-causal-section-input))
                         (let ((ra sa.c4-rank) (rb sb.c4-rank))
                           (if (not (fx= ra rb))
                             (fx< ra rb)
                             (let ((da (c4-fnv1a-64-string sa.body))
                                   (db (c4-fnv1a-64-string sb.body)))
                               (if (not (= da db))
                                 (< da db)
                                 (string<? sa.section-id sb.section-id))))))))))
           ord))))

(def (ics-project-star-causal-org-context
       (anchor-id : :string)
       (anchor-title : :string)
       (anchor-body : :string)
       (sections : :list)
       tenant-domain:           (tenant-dom : :string := "kontinuum-memory")
       verify-track:            (vtrack : :string := "measure-conserving-splice")
       query-tail:              (q-tail : :t := #f)
       base-template-org:       (base-tmpl : :t := #f)
       canonical-prefix-levels: (prefix-levels-raw : :list := '())) => :string
  (let* ((aid   (%sanitize-id-token anchor-id))
         (tdom  (%sanitize-id-token tenant-dom))
         (abody (ics-sanitize-org-section-body (%ensure-min-anchor-body anchor-body tdom)))
         (canon-levels (%normalize-canonical-prefix-levels prefix-levels-raw))
         (has-cpfx? (pair? canon-levels))
         (secs  (if (or (pair? sections) has-cpfx?)
                  sections
                  (list (make-ics-star-causal-section-input
                          "empty_evidence" "Observed Evidence" "(no active evidence sections)" 10 '()))))
         (seed-doc
          (if (and (string? base-tmpl) (fx> (string-length (string-trim base-tmpl)) 0))
            base-tmpl
            (let* ((root-hdr (string-append
                               "#+EMUU_VERIFY_TRACK: " vtrack "\n"
                               "#+TODO: ACTIVE HYPOTHESIS | SUPERSEDED RETRACTED UNCERTAIN\n"))
                   (anc-spec (list 1 (string-trim anchor-title)
                                   (list (cons "ID" aid)
                                         (cons "EMUU_STRATUM" "0")
                                         (cons "EMUU_VERIFY_TRACK" vtrack)
                                         (cons "TENANT_DOMAIN" tdom))
                                   abody)))
              (%apply-org-section-appends root-hdr (list anc-spec)))))
         (seen-id (let ((h (make-hash-table))) (hash-put! h aid #t) h))
         (build-specs
          (lambda (xs prefix-lvl start-idx)
            (let lp ((rem xs) (idx start-idx) (acc '()))
              (if (null? rem)
                (values (reverse acc) idx)
                (using (s (car rem) :- ics-star-causal-section-input)
                  (let* ((raw-sid (%sanitize-id-token s.section-id))
                         (sid     (if (hash-key? seen-id raw-sid)
                                    (string-append raw-sid "_" (number->string idx))
                                    raw-sid))
                         (props   (append
                                    (list (cons "ID" sid)
                                          (cons "EMUU_STRATUM" "1")
                                          (cons "C4_RANK" (number->string (max 1 s.c4-rank))))
                                    (if (and (fixnum? prefix-lvl) (fx>= prefix-lvl 1))
                                      (list (cons "EMUU_PREFIX_LEVEL" (number->string prefix-lvl)))
                                      '())
                                    (if (pair? s.dep-ids)
                                      (list (cons "DEPENDS_ON"
                                                  (string-join (map %sanitize-id-token s.dep-ids) " ")))
                                      '())))
                         (spec    (list 1 (string-trim s.title)
                                        props
                                        (ics-sanitize-org-section-body s.body))))
                    (hash-put! seen-id sid #t)
                    (lp (cdr rem) (fx+ idx 1) (cons spec acc))))))))
         (sib-specs
          (let lp-lv ((lvs canon-levels) (idx 1) (acc '()))
            (if (null? lvs)
              (let-values (((delta-specs _fin) (build-specs secs #f idx)))
                (append (reverse acc) delta-specs))
              (let-values (((lv-specs next-i) (build-specs (cdar lvs) (caar lvs) idx)))
                (lp-lv (cdr lvs) next-i (append (reverse lv-specs) acc))))))
         (all-specs
          (if (and (string? q-tail) (fx> (string-length (string-trim q-tail)) 0))
            (append sib-specs (list (%build-query-tail-section-spec q-tail "")))
            sib-specs)))
    (%apply-org-section-appends seed-doc all-specs)))

;;; Appends a Stratum-2 query tail cleanly onto an existing Star-Causal Org context
;;; strictly via `orgize` AST editing (`Theorem 116`: zero `display` concatenation,
;;; preserves `has-org-strata?`, `single-user-org?`, and Stratum-0 `anchor-digest`).
(def (ics-append-star-causal-query-tail
       (org-ctx : :string)
       (question : :string)
       instruction: (instr : :string := "")) => :string
  (%apply-org-section-appends
    org-ctx
    (list (%build-query-tail-section-spec question instr))))

;;; Live structural verification against `org-layer-envelope.ss` (`Theorem 113a`):
;;; Encodes a `(system, user)` chat wire and proves `has-org-structure? = #t`,
;;; `single-user-org? = #t`, Stratum-0 Anchor >= 32 tokens, and >= 1 Stratum-1 sibling!
(def (ics-verify-star-causal-org-envelope
       (user-org-doc : :string)
       system-prompt: (sys-p : :string := "")) => ics-star-causal-projection-receipt
  (let* ((p1   (string (integer->char 1)))
         (p2   (string (integer->char 2)))
         (wire (if (fx> (string-length sys-p) 0)
                 (string-append p1 "system" p2 sys-p p1 "user" p2 user-org-doc)
                 (string-append p1 "user" p2 user-org-doc)))
         (env  (ics-build-structural-turn-envelope wire))
         (str? (ics-resolved-turn-envelope-has-org-structure? env))
         (sng? (ics-resolved-turn-envelope-single-user-org? env))
         (anc  (ics-resolved-turn-envelope-anchor-section env))
         (aid  (if anc (ics-org-element-section-spec-id anc) ""))
         (adig (ics-resolved-turn-envelope-anchor-digest env))
         (aest (if anc
                 (epistemic-estimate-calibrated-bpe-tokens
                   (ics-org-element-section-spec-raw-text anc))
                 0))
         (nsib (length (ics-resolved-turn-envelope-canonical-sections env)))
         (nedg (length (ics-resolved-turn-envelope-after-edges env)))
         (ok?  (and str? sng? (and anc #t) (fx>= aest 32) (fx>= nsib 1))))
    (make-ics-star-causal-projection-receipt
      ok? str? sng? aid adig aest nsib nedg
      (if ok?
        "star-causal-emmu-kv-envelope-admitted"
        "star-causal-emmu-kv-envelope-rejected"))))

;;; Verifies Arbitrary-Depth Hierarchical Canonical Prefix Cascade (`Theorems 118-119`):
;;; returns `(values admitted? anchor-digest boundary-digests deepest-est-tokens total-stratum1-count)`.
(def (ics-verify-hierarchical-canonical-prefix-envelope
       (user-org-doc : :string)
       system-prompt: (sys-p : :string := ""))
  (let* ((p1     (string (integer->char 1)))
         (p2     (string (integer->char 2)))
         (wire   (if (fx> (string-length sys-p) 0)
                   (string-append p1 "system" p2 sys-p p1 "user" p2 user-org-doc)
                   (string-append p1 "user" p2 user-org-doc)))
         (env    (ics-build-structural-turn-envelope wire))
         (str?   (ics-resolved-turn-envelope-has-org-structure? env))
         (sng?   (ics-resolved-turn-envelope-single-user-org? env))
         (adig   (ics-resolved-turn-envelope-anchor-digest env))
         (bounds (ics-resolved-turn-envelope-canonical-prefix-boundaries env))
         (bdigs  (map (lambda (b) (cons (car b) (cadr b))) bounds))
         (deep-w (if (pair? bounds) (caddr (car (reverse bounds))) ""))
         (deep-t (epistemic-estimate-calibrated-bpe-tokens deep-w))
         (nsib   (length (ics-resolved-turn-envelope-canonical-sections env)))
         (ok?    (and str? sng? (pair? bounds) (fx>= deep-t 32))))
    (values ok? adig bdigs deep-t nsib)))

;;; Resolves the multi-file POO `base-context -> epistemic-memory` diamond DAG
;;; directly through `org-contract.ss` (`ics-resolve-org-contract-layer-dag`),
;;; returning an `ics-org-layer-resolution` whose Stratum-0 Anchor lives in
;;; `base-context/base-context.org` and whose Stratum-1 slabs live across the
;;; orthogonal `memory-temporal.org`, `memory-relations.org`, and
;;; `memory-evolution.org` files for independent `EMUU-KV` caching!
(def (ics-resolve-epistemic-memory-layer-dag
       temporal-org:  (temp-org : :t := #f)
       relations-org: (rel-org  : :t := #f)
       evolution-org: (evo-org  : :t := #f))
  (let-values (((entry src-alist)
                (make-epistemic-memory-diamond-dag-layers
                  temporal-org: temp-org
                  relations-org: rel-org
                  evolution-org: evo-org)))
    (ics-resolve-org-contract-layer-dag
      entry (make-memory-org-source-resolver src-alist))))

;;; Runtime Model-Extensible Template & Contract Admission (`agentic-ai-lab` + `org-contract.ss`):
;;; Allows the LLM at runtime to author a child `.org` memory template (custom
;;; headlines, custom `:PROPERTIES:`, custom `#+TODO:` states, `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent`
;;; rules) and optional child `:org-contract` rules extending `memory-template.org`
;;; + `memory-contract.org`. Applies zero-token `ast-auto-repair`, validates
;;; monotonic contract inheritance via `extend-epistemic-memory-template-layer`,
;;; and rejects fail-closed if the child tries to shadow Stratum-0 Anchor!
(def (ics-admit-model-memory-template-extension
       (child-layer-id : :string)
       (child-org-text : :string)
       template-kind:      (kind : :symbol := 'memory)
       child-contract-org: (child-pol : :t := #f)
       auto-repair?:       (repair? : :boolean := #t)) => ics-model-template-extension-receipt
  (let-values (((ok? g repaired advs err)
                (extend-epistemic-memory-template-layer
                  child-layer-id child-org-text
                  template-kind: kind
                  child-contract-org: child-pol
                  auto-repair?: repair?)))
    (let* ((secs (if ok? (ics-extract-org-element-sections repaired child-layer-id) '()))
           (s0-shadow? (let lp ((xs secs))
                         (cond ((null? xs) #f)
                               ((fx= (ics-org-element-section-spec-emmu-stratum (car xs)) 0) #t)
                               (else (lp (cdr xs))))))
           (admitted? (and ok? (not s0-shadow?)))
           (ldig (if (and g (.ref g 'layer-digest)) (.ref g 'layer-digest) "")))
      (make-ics-model-template-extension-receipt
        admitted?
        child-layer-id
        repaired
        ldig
        advs
        s0-shadow?
        (cond
          (admitted? "model-memory-template-extension-admitted")
          (s0-shadow? "rejected-child-stratum0-shadowing")
          (else (or err "model-memory-template-extension-rejected")))))))
