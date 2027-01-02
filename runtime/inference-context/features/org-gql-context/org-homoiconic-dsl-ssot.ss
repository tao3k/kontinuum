;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-homoiconic-dsl-ssot
;;;
;;; Constitutional Law 12 — Zero-Sidecar Homoiconic Org-Babel DSL SSOT Persistence
;;; & Cold-Restart Re-Verification (`org-homoiconic-dsl-ssot.ss`).
;;;
;;; Owned strictly by `Runtime.InferenceContext` (Rule 7 & Rule 8):
;;;   - Persists admitted `Proto-Ascent-TC` rules directly into `.org` SSOT as
;;;     native Org-Babel `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent ... #+END_SRC` sections via CLOS-MOP
;;;     `orgize` (`make-org-section-spec` + `org-edit-append-section` +
;;;     `org-edit-upsert-properties` + `org-apply-edits`, `0` sidecars,
;;;     `0` `display` Org concatenation!).
;;;   - Persists dynamically synthesized `(org-workflow ...)` policies directly
;;;     as native `#+TODO:` headers reusing upstream `orgize`/`agentic-ai-lab`!
;;;   - On cold restart, extracts all `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` blocks via upstream
;;;     `org-scan-projection-document` and RE-VERIFIES every rule through
;;;     `SymbioticDslCalibrator.` + `StrictFourGateCompiler.` + independent
;;;     `Rank-3` `Proposer != Endorser` (`Theorem SE-6a` — tampered `.org` rules
;;;     fail closed!).
;;;
;;; Strictly pure Gerbil Scheme + POO/CLOS-MOP: ZERO C/FFI, ZERO `eval`, ZERO `with-catch`.

(import (only-in :clan/poo/object .def .ref)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/string/misc string-join string-trim string-split)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-set-todo
                 org-edit-upsert-properties
                 org-apply-edits)
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        "./org-temporal-memory-dsl.ss"
        "./org-symbiotic-enrich-persistence.ss")

(export
  (struct-out org-rule-ssot-descriptor)
  (struct-out org-dsl-hydration-receipt)
  OrgHomoiconicRuleEmitter.
  OrgHomoiconicDslSsot.
  ics-org-rule-section-id
  ics-org-append-homoiconic-rule
  ics-org-update-homoiconic-rule-lifecycle
  ics-org-upsert-workflow-todo-header
  ics-org-hydrate-homoiconic-dsl-ssot!)

;; ============================================================================
;; 1. Typed Homoiconic Rule SSOT Descriptor & CLOS-MOP `orgize` Emission
;; ============================================================================

(defstruct org-rule-ssot-descriptor
  ((section-id      : :string)
   (rule-id         : :string)
   (title           : :string)
   (proposer        : :string)
   (endorser        : :t)         ;; `#f` or independent endorser string
   (endorser-rank   : :fixnum)
   (lifecycle       : :symbol)    ;; 'quarantined | 'active-persistent | 'excised-zero-byte
   (rule-authority  : :fixnum)    ;; 0..3
   (tenant-scope    : :t)         ;; `#f` or tenant domain string
   (witness-digest  : :t)
   (canonical-sexpr : :string))
  transparent: #t
  final: #t)

(defstruct org-dsl-hydration-receipt
  ((scanned-blocks       : :fixnum)
   (admitted-quarantined : :fixnum)
   (regraduated-active   : :fixnum)
   (excised-skipped      : :fixnum)
   (rejected-tampered    : :fixnum)
   (rejected-ids         : :list)
   (workflow-open-kws    : :list)
   (workflow-done-kws    : :list))
  transparent: #t
  final: #t)

(def (ics-org-rule-section-id (rule-id : :string)) => :string
  (string-append "ascent-rule-" rule-id))

(def (%lifecycle->string (lc : :symbol)) => :string
  (case lc
    ((active-persistent) "active-persistent")
    ((excised-zero-byte) "excised-zero-byte")
    (else                "quarantined")))

(def (%lifecycle->todo-kw (lc : :symbol)) => :string
  (case lc
    ((excised-zero-byte) "CANCELLED")
    (else                "TODO")))

(def (%rule-descriptor->properties (d : org-rule-ssot-descriptor)) => :list
  (using (r d :- org-rule-ssot-descriptor)
    (let ((props (list (cons "ID" r.section-id)
                       (cons "RULE_ID" r.rule-id)
                       (cons "PROPOSER" r.proposer)
                       (cons "RULE_LIFECYCLE" (%lifecycle->string r.lifecycle))
                       (cons "RULE_AUTHORITY" (number->string r.rule-authority)))))
      (when (and (string? r.endorser) (fx> (string-length (string-trim r.endorser)) 0))
        (set! props (append props (list (cons "ENDORSER" (string-trim r.endorser))
                                        (cons "ENDORSER_RANK" (number->string r.endorser-rank))))))
      (when (and (string? r.witness-digest) (fx> (string-length (string-trim r.witness-digest)) 0))
        (set! props (append props (list (cons "WITNESS_DIGEST" (string-trim r.witness-digest))))))
      props)))

(def (%rule-descriptor->tags (d : org-rule-ssot-descriptor)) => :list
  (using (r d :- org-rule-ssot-descriptor)
    (if (and (string? r.tenant-scope) (fx> (string-length (string-trim r.tenant-scope)) 0))
      (list "ascent_rule" (string-append "tenant_" (string-trim r.tenant-scope)))
      (list "ascent_rule"))))

(def (%render-ascent-babel-body (canonical-sexpr : :string)) => :string
  (string-append "#+BEGIN_SRC scheme :dialect gerbil :dsl ascent\n" canonical-sexpr "\n#+END_SRC"))

;; POO child prototype inheriting `OrgSymbioticEnrichPersister.` & specializing
;; CLOS-MOP `org-emit-section-spec` for `org-rule-ssot-descriptor`!
(.def (OrgHomoiconicRuleEmitter. self [OrgSymbioticEnrichPersister.])
  feature-name: 'law12-homoiconic-org-babel-rule-emitter)

(without-observation
  (lambda ()
    (.defmethod (org-emit-section-spec
                  (emitter (prototype OrgHomoiconicRuleEmitter.))
                  payload
                  level)
      (if (org-rule-ssot-descriptor? payload)
        (using (d payload :- org-rule-ssot-descriptor)
          (make-org-section-spec
            level d.title
            todo:       (%lifecycle->todo-kw d.lifecycle)
            priority:   (epistemic-org-authority->priority d.rule-authority)
            tags:       (%rule-descriptor->tags d)
            properties: (%rule-descriptor->properties d)
            body:       (%render-ascent-babel-body d.canonical-sexpr)))
        (org-emit-section-spec OrgSymbioticEnrichPersister. payload level)))))

;; Append a newly admitted `homoiconic-rule-meta` into `.org` SSOT strictly via CLOS-MOP `orgize`.
(def (ics-org-append-homoiconic-rule
       (org-text : :string)
       (meta : homoiconic-rule-meta)
       lifecycle: (lifecycle : :symbol := 'quarantined)
       level:     (level : :fixnum := 2)
       emitter:   (emitter OrgHomoiconicRuleEmitter.)) => :string
  (using (m meta :- homoiconic-rule-meta)
    (let ((desc (make-org-rule-ssot-descriptor
                  (ics-org-rule-section-id m.rule-id)
                  m.rule-id
                  (string-append "Homoiconic Ascent Rule " m.rule-id)
                  m.proposer
                  m.endorser
                  m.endorser-rank
                  lifecycle
                  m.rule-authority
                  m.tenant-scope
                  m.witness-digest
                  m.canonical-sexpr)))
      (org-materialize-document emitter org-text desc level))))

;; Update an existing persisted rule section's lifecycle (`active-persistent` /
;; `excised-zero-byte`), `:ENDORSER:`, `:ENDORSER_RANK:`, and Org TODO keyword via `orgize`!
(def (ics-org-update-homoiconic-rule-lifecycle
       (org-text : :string)
       (rule-id : :string)
       (new-lifecycle : :symbol)
       endorser:      (endorser #f)
       endorser-rank: (endorser-rank : :fixnum := 0)) => :string
  (let-values (((doc-opens doc-dones) (ics-org-extract-document-todo-keywords org-text)))
    (let* ((sid   (ics-org-rule-section-id rule-id))
           (props (let ((base (list (cons "RULE_LIFECYCLE" (%lifecycle->string new-lifecycle)))))
                    (if (and (string? endorser) (fx> (string-length (string-trim endorser)) 0))
                      (append base (list (cons "ENDORSER" (string-trim endorser))
                                         (cons "ENDORSER_RANK" (number->string endorser-rank))))
                      base)))
           (ops   (append (list (org-edit-upsert-properties sid props))
                          (if (eq? new-lifecycle 'excised-zero-byte)
                            (list (org-edit-set-todo sid (if (member "CANCELLED" doc-dones)
                                                           "CANCELLED"
                                                           (car doc-dones))))
                            '())))
           (upd   (org-apply-edits org-text ops
                                   todo-keywords: doc-opens
                                   done-keywords: doc-dones))
           (out   (if (string? upd) upd (.ref upd 'output))))
      (org-scan-projection-document out)
      out)))

;; Compile a dynamic `(org-workflow ...)` S-Expr via `OrgStandardWorkflowPolicy.` +
;; POO `.mix` and upsert its native `#+TODO:` line at the top of `.org` SSOT!
(def (ics-org-upsert-workflow-todo-header
       (org-text : :string)
       workflow-sexpr)
  (let* ((policy (epistemic-dsl-compile-workflow-policy workflow-sexpr))
         (hdr    (epistemic-dsl-workflow-todo-header policy))
         (lines  (string-split org-text #\newline))
         (replaced? #f)
         (out-lines
          (let lp ((ls lines) (acc '()))
            (if (null? ls)
              (if replaced?
                (reverse acc)
                (cons hdr (reverse acc)))
              (let* ((ln (car ls))
                     (tr (string-trim ln))
                     (n  (string-length tr)))
                (if (and (not replaced?)
                         (or (and (fx>= n 7) (string-ci=? (substring tr 0 7) "#+TODO:"))
                             (and (fx>= n 11) (string-ci=? (substring tr 0 11) "#+SEQ_TODO:"))))
                  (begin
                    (set! replaced? #t)
                    (lp (cdr ls) (cons hdr acc)))
                  (lp (cdr ls) (cons ln acc)))))))
         (updated (string-join out-lines "\n")))
    (org-scan-projection-document updated)
    (values policy updated)))

;; ============================================================================
;; 2. Cold-Restart Homoiconic `.org` SSOT Hydration & Tamper Re-Verification
;; ============================================================================

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%extract-tenant-from-tags (tags : :list))
  (let lp ((xs tags))
    (cond
      ((null? xs) #f)
      ((and (string? (car xs))
            (fx> (string-length (car xs)) 7)
            (string-ci=? (substring (car xs) 0 7) "tenant_"))
       (substring (car xs) 7 (string-length (car xs))))
      (else (lp (cdr xs))))))

(def (%parse-int-or (s : :t) (fallback : :fixnum)) => :fixnum
  (if (not (string? s))
    fallback
    (let ((v (string->number (string-trim s))))
      (if (fixnum? v) v fallback))))

(def (%find-owning-headline (headlines : :list) (pos : :fixnum))
  (let lp ((hs headlines) (best #f))
    (if (null? hs)
      best
      (let* ((h  (car hs))
             (st (.ref h 'start)))
        (if (fx<= st pos)
          (lp (cdr hs) h)
          (lp (cdr hs) best))))))

;; Hydrate ALL `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` rules & `#+TODO:` workflows from a single
;; `.org` SSOT string into `eng`, RE-RUNNING `SymbioticDslCalibrator.` +
;; `StrictFourGateCompiler.` + independent `Rank-3` `Proposer != Endorser`
;; verification on every single persisted block (`Theorem SE-6a`)!
(def (ics-org-hydrate-homoiconic-dsl-ssot!
       (eng : epistemic-homoiconic-rule-engine)
       (org-text : :string)
       compiler: (compiler StrictFourGateCompiler.)) => org-dsl-hydration-receipt
  (let-values (((doc-opens doc-dones) (ics-org-extract-document-todo-keywords org-text)))
    (let* ((scanned    (org-scan-projection-document org-text))
           (headlines  (.ref scanned 'headlines))
           (src-blocks (.ref scanned 'src-blocks))
           (scanned-n  0)
           (adm-q      0)
           (regrad-a   0)
           (exc-skip   0)
           (rej-n      0)
           (rej-ids-r  '()))
      (for-each
        (lambda (sb)
          (let* ((lang  (string-trim (or (.ref sb 'language) "")))
                 (akeys (or (.ref sb 'argument-keys) '()))
                 (araws (or (.ref sb 'argument-raws) '()))
                 (ascent-dsl?
                  (and (string-ci=? lang "scheme")
                       (let lp ((ks akeys) (rs araws))
                         (and (pair? ks) (pair? rs)
                              (or (and (string-ci=? (string-trim (car ks)) "dsl")
                                       (let ((r (string-downcase (string-trim (car rs)))))
                                         (or (string=? r ":dsl ascent")
                                             (string=? r ":dsl proto-ascent"))))
                                  (lp (cdr ks) (cdr rs))))))))
            (when ascent-dsl?
              (set! scanned-n (fx+ scanned-n 1))
              (let* ((body      (or (.ref sb 'raw-body) ""))
                     (pos       (.ref sb 'start))
                     (owner     (%find-owning-headline headlines pos))
                     (props     (if owner (or (.ref owner 'properties) '()) '()))
                     (tags      (if owner (or (.ref owner 'tags) '()) '()))
                     (lc-str    (string-downcase (string-trim (or (%prop-ci props "RULE_LIFECYCLE") "quarantined"))))
                     (prop-p    (%prop-ci props "PROPOSER"))
                     (endorser  (%prop-ci props "ENDORSER"))
                     (erank     (%parse-int-or (%prop-ci props "ENDORSER_RANK") 0))
                     (wit       (%prop-ci props "WITNESS_DIGEST"))
                     (tag-ten   (%extract-tenant-from-tags tags))
                     (rid-hint  (or (%prop-ci props "RULE_ID") "unknown-rule")))
                (if (string=? lc-str "excised-zero-byte")
                  (set! exc-skip (fx+ exc-skip 1))
                  (let-values (((ok? _rsn _cal _verdict meta)
                                (epistemic-rule-engine-admit-sexpr!
                                  eng body
                                  proposer: (or prop-p "org-ssot/hydrated")
                                  witness-digest: wit
                                  compiler: compiler)))
                    (if (not ok?)
                      (begin
                        (set! rej-n (fx+ rej-n 1))
                        (set! rej-ids-r (cons rid-hint rej-ids-r)))
                      (begin
                        ;; Enforce owning section's inherited `:tenant_*:` scope if narrower!
                        (when (and (homoiconic-rule-meta? meta)
                                   (string? tag-ten)
                                   (not (string? (homoiconic-rule-meta-tenant-scope meta))))
                          (set! (homoiconic-rule-meta-tenant-scope meta) tag-ten))
                        (set! adm-q (fx+ adm-q 1))
                        ;; Theorem SE-6a: ONLY re-graduate if persisted lifecycle is
                        ;; `"active-persistent"` AND independent `Rank-3` `endorser != proposer` holds!
                        (when (and (string=? lc-str "active-persistent")
                                   (string? endorser)
                                   (fx>= erank 3)
                                   (homoiconic-rule-meta? meta))
                          (when (epistemic-rule-engine-endorse!
                                  eng (homoiconic-rule-meta-rule-id meta)
                                  endorser rank: erank compiler: compiler)
                            (set! regrad-a (fx+ regrad-a 1))))))))))))
        src-blocks)
      (make-org-dsl-hydration-receipt
        scanned-n adm-q regrad-a exc-skip rej-n (reverse rej-ids-r)
        doc-opens doc-dones))))

(.def OrgHomoiconicDslSsot.
  feature-name:                'law12-zero-sidecar-homoiconic-org-babel-dsl-ssot
  implementation-name:         'poo-mop-orgize-babel-ascent-persistence-and-cold-reverify
  zero-sidecars?:              #t
  reverify-four-gate-on-open?: #t
  rule-section-id:             ics-org-rule-section-id
  append-rule:                 ics-org-append-homoiconic-rule
  update-rule-lifecycle:       ics-org-update-homoiconic-rule-lifecycle
  upsert-workflow-header:      ics-org-upsert-workflow-todo-header
  hydrate-ssot!:               ics-org-hydrate-homoiconic-dsl-ssot!)
