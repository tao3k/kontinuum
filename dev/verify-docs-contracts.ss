;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Converged Pure-S-Expression Org-SDD, Johnny.Decimal Coordinate Algebra,
;;; Multi-Relational Org-Mode Graph (`:RELATIONS:`, `::#custom-id`, `::Symbol`),
;;; Strict Property-Schema & Settlement-Fixture Verifier (`dev/verify-docs-contracts.ss`).
;;;
;;; Built on `:tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/{doc-ast,inline-rules}`:
;;;   - ZERO `eval`, ZERO regex, ZERO raw `mutex-lock!`, Fail-Closed, < 650L.
;;;   1. Evaluates all 10 S-expression `#+begin_src scheme :org-contract` definitions in
;;;      `docs/contracts/*.org` (including `johnny-decimal-contract.org`).
;;;   2. Enforces `docs/contracts/property-schema-registry.json` (`allowUnknownProperties: false`).
;;;   3. Enforces Johnny.Decimal `AA-BB` Area <-> `CC.ID` Coordinate Coherence,
;;;      `<CC.ID>-<slug>.org` filename isomorphism (banning ugly `l1-`/`u1-` prefixes),
;;;      root `* <CC.ID> <Title>` parity, and global `:JD_ID:` uniqueness.
;;;   4. Verifies live `:RELATIONS:` drawer edges (`[[file:<doc.org>::#<custom-id>]]`
;;;      `:CUSTOM_ID:` AST resolution + `[[file:<code.ss>::<Symbol>]]` symbol anchors),
;;;      `:IMPL_INTERFACE:` / `:SETTLEMENT_FIXTURE:` / `:POO_CONTRACT:` bindings,
;;;      `user-guide` CLI `--flag` parity, anti-process-cruft, and `<= 600L` budget.

(import (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :std/encoding/json
                 string->json
                 make-JSONReadOptions
                 current-json-read-options)
        (only-in :std/list/list filter filter-map find)
        (only-in :std/misc/ports read-file-string)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/doc-ast
                 org-doc-context-basic
                 org-doc-root-basic
                 org-doc-children-basic
                 org-doc-descendants-basic
                 org-doc-field-basic)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/inline-rules
                 extract-inline-org-contract-definitions
                 evaluate-org-document-rules)
        :tao3k/kontinuum/dev/docs-contract-helpers)

(export make-kontinuum-docs-profile
        load-kontinuum-contract-definitions
        load-property-schema-registry
        load-allowed-cli-flags
        detect-process-cruft-signals
        anchor-present-in-target-text?
        evaluate-single-org-document
        verify-docs-directory!
        verify-single-org-file!
        verify-sdd-parent-edges!
        index-sysml-symbols
        verify-sysml-bindings!
        verify-active-file-links!
        main)

;; ---------------------------------------------------------------------------
;; POO Profile, S-Expression Contract Loader & Property Schema Registry
;; ---------------------------------------------------------------------------

(def (make-kontinuum-docs-profile (doc-dir "docs") (ws-dir (current-directory))
                                  (contracts-dir "docs/contracts")
                                  strict-settlement?: (strict-settlement? #f)
                                  max-settled-lines: (max-settled-lines 600))
  (.o bind-these: #f
      workspace: ws-dir
      directory: doc-dir
      contracts-dir: contracts-dir
      strict-settlement?: strict-settlement?
      max-settled-lines: max-settled-lines))

(def (load-kontinuum-contract-definitions (contracts-dir "docs/contracts"))
  (let ((files (docs-collect-files-with-ext contracts-dir ".org" #f))
        (defs-acc '()))
    (when (null? files)
      (error "No .org contract files found in contracts-dir" contracts-dir))
    (for-each
      (lambda (cpath)
        (let* ((txt (read-file-string cpath))
               (ctx (org-doc-context-basic cpath txt)))
          (when (.ref ctx 'parse-error)
            (error "Failed to parse Org contract file" cpath (.ref ctx 'parse-error)))
          (let-values (((defs errs) (extract-inline-org-contract-definitions cpath ctx)))
            (when (pair? errs)
              (error "Invalid inline :org-contract block in contract file"
                     cpath (map (lambda (e) (.ref e 'message)) errs)))
            (set! defs-acc (append defs-acc defs)))))
      files)
    defs-acc))

(def (load-property-schema-registry (contracts-dir "docs/contracts"))
  (let ((reg-path (path-expand "property-schema-registry.json" contracts-dir)))
    (if (not (file-exists? reg-path))
      (.o bind-these: #f by-id: (make-hash-table) by-kind: (make-hash-table))
      (let* ((raw (read-file-string reg-path))
             (parsed (parameterize ((current-json-read-options (make-JSONReadOptions object-as-hash: #t)))
                       (string->json raw)))
             (entries (or (and (hash-table? parsed) (hash-get parsed "contracts")) '()))
             (by-id (make-hash-table))
             (by-kind (make-hash-table)))
        (for-each
          (lambda (schema)
            (when (hash-table? schema)
              (let ((sid (hash-get schema "id"))
                    (kinds (or (hash-get schema "artifactKinds") '())))
                (when (string? sid) (hash-put! by-id sid schema))
                (when (list? kinds)
                  (for-each (lambda (k) (when (string? k) (hash-put! by-kind k schema))) kinds)))))
          entries)
        (.o bind-these: #f by-id: by-id by-kind: by-kind)))))

(def (%headline-direct-props ctx hl)
  (let ((drawer (find (lambda (c) (equal? (.ref c 'kind) "property-drawer"))
                      (org-doc-children-basic ctx hl))))
    (if (not drawer)
      '()
      (filter-map
        (lambda (c)
          (and (equal? (.ref c 'kind) "node-property")
               (let ((k (org-doc-field-basic c "key"))
                     (v (or (org-doc-field-basic c "value") "")))
                 (and (string? k) (cons (string-upcase (docs-str-trim k)) (docs-str-trim v))))))
        (org-doc-children-basic ctx drawer)))))

(def (%prop-ref props (key : :string))
  (let ((p (assoc (string-upcase key) props)))
    (and p (cdr p))))

;; Supports BOTH `::Symbol` code/proof anchors AND `::#custom-id` Org `:CUSTOM_ID:` section selectors!
(def (anchor-present-in-target-text? (content : :string) (anchor : :string)) => :boolean
  (if (docs-str-prefix? "#" anchor)
    (let ((cid (substring anchor 1 (string-length anchor))))
      (and (not (string=? cid ""))
           (if (or (docs-str-contains content (string-append ":CUSTOM_ID: " cid))
                   (docs-str-contains content (string-append ":CUSTOM_ID:\t" cid)))
             #t #f)))
    (if (docs-str-contains content anchor) #t #f)))

;; ---------------------------------------------------------------------------
;; Johnny.Decimal Coordinate Algebra (`AA-BB` <-> `CC.ID` <-> `<CC.ID>-<slug>.org`)
;; ---------------------------------------------------------------------------

(def (%two-digits->int (s : :string) (start : :fixnum))
  (and (fx<= (fx+ start 2) (string-length s))
       (char-numeric? (string-ref s start))
       (char-numeric? (string-ref s (fx+ start 1)))
       (fx+ (fx* 10 (fx- (char->integer (string-ref s start)) (char->integer #\0)))
            (fx- (char->integer (string-ref s (fx+ start 1))) (char->integer #\0)))))

(def (%parse-jd-area-bounds (area : :string))
  (and (fx= (string-length area) 5)
       (char=? (string-ref area 2) #\-)
       (let ((lo (%two-digits->int area 0))
             (hi (%two-digits->int area 3)))
         (and lo hi (fx<= lo hi) (cons lo hi)))))

(def (%parse-jd-id-cat (jd-id : :string))
  (and (fx= (string-length jd-id) 5)
       (char=? (string-ref jd-id 2) #\.)
       (let ((cat (%two-digits->int jd-id 0))
             (itm (%two-digits->int jd-id 3)))
         (and cat itm cat))))

(def (%jd-plane-dir-area (doc-path : :string))
  (cond
    ((docs-str-contains doc-path "00-09-rfcs/") "00-09")
    ((docs-str-contains doc-path "10-19-users/") "10-19")
    ((docs-str-contains doc-path "20-29-contributing/") "20-29")
    ((docs-str-contains doc-path "30-39-architecture/") "30-39")
    ((docs-str-contains doc-path "40-49-specs/") "40-49")
    ((docs-str-contains doc-path "50-59-decisions/") "50-59")
    (else #f)))

(def (%verify-authorized-docs-directory (doc-path : :string) (repo-root : :string) (akind : :string))
  (let ((rel (docs-repo-relative-path doc-path repo-root)))
    (if (not (docs-str-prefix? "docs/" rel))
      '()
      (cond
        ((or (string=? rel "docs/README.org")
             (docs-str-prefix? "docs/contracts/" rel)
             (docs-str-prefix? "docs/templates/" rel))
         '())
        ((not (%jd-plane-dir-area rel))
         (list (string-append "jd.unauthorized-doc-directory:" rel)))
        ((and (string=? akind "rfc") (not (docs-str-prefix? "docs/00-09-rfcs/" rel)))
         (list (string-append "jd.rfc-must-reside-in-00-09-rfcs:" rel)))
        (else '())))))

(def (%verify-johnny-decimal-coherence ctx (doc-path : :string) (repo-root : :string) root-props)
  (let* ((akind (or (%prop-ref root-props "ARTIFACT_KIND") ""))
         (dir-area (%jd-plane-dir-area doc-path))
         (jd-area (%prop-ref root-props "JD_AREA"))
         (jd-id   (%prop-ref root-props "JD_ID"))
         (bname   (path-strip-directory doc-path))
         (errs (%verify-authorized-docs-directory doc-path repo-root akind)))
    (when (and (not (string=? akind "template"))
               (or dir-area (and jd-area (not (string=? jd-area ""))) (and jd-id (not (string=? jd-id "")))))
      (cond
        ((or (not jd-area) (string=? jd-area ""))
         (set! errs (cons "jd.missing-jd-area" errs)))
        ((or (not jd-id) (string=? jd-id ""))
         (set! errs (cons "jd.missing-jd-id" errs)))
        (else
         (let ((bounds (%parse-jd-area-bounds jd-area))
               (cat    (%parse-jd-id-cat jd-id)))
           (when (and dir-area (not (string=? dir-area jd-area)))
             (set! errs (cons (string-append "jd.dir-area-mismatch:dir=" dir-area ",prop=" jd-area) errs)))
           (cond
             ((not bounds)
              (set! errs (cons (string-append "jd.malformed-area:" jd-area) errs)))
             ((not cat)
              (set! errs (cons (string-append "jd.malformed-id(expected-CC.NN):" jd-id) errs)))
             ((not (and (fx>= cat (car bounds)) (fx<= cat (cdr bounds))))
              (set! errs (cons (string-append "jd.category-out-of-area-range:" jd-id "-not-in-" jd-area) errs))))
           (unless (or (string=? bname "README.org")
                       (string=? bname "00-index.org")
                       (docs-str-prefix? (string-append jd-id "-") bname))
             (set! errs (cons (string-append "jd.filename-prefix-mismatch:expected=" jd-id "-,actual=" bname) errs)))
           (let* ((root (org-doc-root-basic ctx))
                  (top-hls (if root
                             (filter (lambda (c) (equal? (.ref c 'kind) "headline"))
                                     (org-doc-children-basic ctx root))
                             '())))
             (when (pair? top-hls)
               (let ((stitle (or (org-doc-field-basic (car top-hls) "source-title") "")))
                 (unless (docs-str-prefix? (string-append jd-id " ") stitle)
                   (set! errs (cons (string-append "jd.headline-prefix-mismatch:expected=" jd-id) errs))))))))))
    (reverse errs)))

(def (%verify-relations-drawer-links ctx (doc-path : :string) (repo-root : :string) file-cache)
  (let ((base-dir (path-directory (path-expand doc-path repo-root)))
        (errs '()))
    (for-each
      (lambda (dr)
        (when (and (equal? (.ref dr 'kind) "drawer")
                   (equal? (string-upcase (or (org-doc-field-basic dr "name") "")) "RELATIONS"))
          (for-each
            (lambda (rec)
              (when (and (equal? (.ref rec 'kind) "link")
                         (equal? (org-doc-field-basic rec "protocol") "file"))
                (let* ((raw-p (or (org-doc-field-basic rec "path") ""))
                       (raw (if (docs-str-prefix? "file:" raw-p)
                              (substring raw-p 5 (string-length raw-p))
                              raw-p))
                       (sep (docs-str-contains raw "::"))
                       (rel (if sep (substring raw 0 sep) raw))
                       (anchor (if sep (substring raw (fx+ sep 2) (string-length raw)) #f)))
                  (if (docs-str-prefix? "/" rel)
                    (set! errs (cons (string-append "relations.absolute-path-forbidden:" raw) errs))
                    (let ((tgt (let ((p1 (path-expand rel base-dir)))
                                 (if (file-exists? p1) p1 (path-expand rel repo-root)))))
                      (cond
                        ((not (file-exists? tgt))
                         (set! errs (cons (string-append "relations.missing-target-file:" rel) errs)))
                        ((and anchor (not (string=? anchor "")))
                         (let ((txt (or (hash-get file-cache tgt)
                                        (let ((s (read-file-string tgt)))
                                          (hash-put! file-cache tgt s)
                                          s))))
                           (unless (anchor-present-in-target-text? txt anchor)
                             (set! errs (cons (string-append "relations.missing-target-anchor:" rel "::" anchor)
                                              errs)))))))))))
            (org-doc-descendants-basic ctx dr))))
      (.ref ctx 'records))
    (reverse errs)))

;; ---------------------------------------------------------------------------
;; Strict Property Schema Registry Validation (`allowUnknownProperties: false`)
;; ---------------------------------------------------------------------------

(def (%value-rule-satisfied? rule (val : :string)) => :boolean
  (cond
    ((not rule) #t)
    ((and (string? rule) (string=? rule "nonEmpty"))
     (not (string=? (docs-str-trim val) "")))
    ((hash-table? rule)
     (let ((k (hash-get rule "kind")))
       (cond
         ((equal? k "prefix")
          (let ((p (hash-get rule "value"))) (and (string? p) (docs-str-prefix? p val))))
         ((equal? k "contains")
          (let ((sub (hash-get rule "value"))) (and (string? sub) (if (docs-str-contains val sub) #t #f))))
         ((equal? k "oneOf")
          (let ((vals (hash-get rule "values"))) (and (list? vals) (if (member val vals) #t #f))))
         (else #t))))
    (else #t)))

(def (%verify-root-property-schema ctx registry)
  (let* ((root (org-doc-root-basic ctx))
         (top-hls (if root
                    (filter (lambda (c) (equal? (.ref c 'kind) "headline"))
                            (org-doc-children-basic ctx root))
                    '())))
    (if (not (pair? top-hls))
      '()
      (let* ((props (%headline-direct-props ctx (car top-hls)))
             (decl-schema (%prop-ref props "PROPERTY_SCHEMA"))
             (akind (%prop-ref props "ARTIFACT_KIND"))
             (schema (cond
                       ((and decl-schema (not (string=? decl-schema "")))
                        (hash-get (.ref registry 'by-id) decl-schema))
                       ((and akind (not (string=? akind "")))
                        (hash-get (.ref registry 'by-kind) akind))
                       (else #f))))
        (cond
          ((and decl-schema (not (string=? decl-schema "")) (not schema))
           (list (string-append "schema.unregistered-property-schema:" decl-schema)))
          ((not schema) '())
          (else
           (let* ((sid (or (hash-get schema "id") "unknown-schema"))
                  (allow-unk? (hash-get schema "allowUnknownProperties"))
                  (fields (or (hash-get schema "fields") '()))
                  (field-map (make-hash-table))
                  (errs '()))
             (for-each
               (lambda (f)
                 (when (hash-table? f)
                   (let ((fk (hash-get f "key")))
                     (when (string? fk) (hash-put! field-map (string-upcase fk) f)))))
               fields)
             (when (eq? allow-unk? #f)
               (for-each
                 (lambda (kv)
                   (unless (hash-get field-map (car kv))
                     (set! errs (cons (string-append "schema.unknown-property[" sid "]:" (car kv)) errs))))
                 props))
             (for-each
               (lambda (f)
                 (when (hash-table? f)
                   (let* ((fk (string-upcase (or (hash-get f "key") "")))
                          (req? (eq? (hash-get f "required") #t))
                          (vrule (hash-get f "valueRule"))
                          (actual (%prop-ref props fk)))
                     (cond
                       ((and req? (or (not actual) (string=? actual "")))
                        (set! errs (cons (string-append "schema.missing-required[" sid "]:" fk) errs)))
                       ((and actual (not (string=? actual ""))
                             (not (%value-rule-satisfied? vrule actual)))
                        (set! errs (cons (string-append "schema.invalid-value[" sid "]:" fk "=" actual) errs)))))))
               fields)
             (reverse errs))))))))

;; ---------------------------------------------------------------------------
;; Settlement Bindings, User-Guide CLI Flags & Prose Hygiene
;; ---------------------------------------------------------------------------

(def (%verify-user-guide-cli-flags ctx allowed-flags)
  (let ((errs '()))
    (for-each
      (lambda (rec)
        (when (equal? (.ref rec 'kind) "src-block")
          (for-each
            (lambda (ln)
              (for-each
                (lambda (fl)
                  (unless (hash-get allowed-flags fl)
                    (let ((tag (string-append "user-guide.unknown-cli-flag:" fl)))
                      (unless (member tag errs) (set! errs (cons tag errs))))))
                (extract-kontinuum-cli-flags-in-line ln)))
            (docs-split-lines (or (org-doc-field-basic rec "body") "")))))
      (.ref ctx 'records))
    (reverse errs)))

(def (%verify-settlement-property-targets ctx doc-path repo-root file-cache)
  (let* ((root (org-doc-root-basic ctx))
         (top-hls (if root
                    (filter (lambda (c) (equal? (.ref c 'kind) "headline"))
                            (org-doc-children-basic ctx root))
                    '())))
    (if (not (pair? top-hls))
      '()
      (let ((props (%headline-direct-props ctx (car top-hls)))
            (errs '()))
        (for-each
          (lambda (spec)
            (let* ((pkey (car spec))
                   (require-anchor? (cdr spec))
                   (val (%prop-ref props pkey)))
              (when (and val (not (string=? val "")))
                (let-values (((rel anchor) (docs-split-path-and-anchor val)))
                  (if (or (docs-str-prefix? "/" rel) (docs-str-contains rel "C:\\"))
                    (set! errs (cons (string-append "settlement.absolute-path-forbidden:" pkey "=" val) errs))
                    (let ((tgt (docs-resolve-doc-or-repo-target rel doc-path repo-root)))
                      (cond
                        ((not (file-exists? tgt))
                         (set! errs (cons (string-append "settlement.missing-target-file:" pkey "=" rel) errs)))
                        ((and require-anchor? (or (not anchor) (string=? anchor "")))
                         (set! errs (cons (string-append "settlement.missing-symbol-anchor:" pkey "=" val) errs)))
                        ((and anchor (not (string=? anchor "")))
                         (let ((txt (or (hash-get file-cache tgt)
                                        (let ((s (read-file-string tgt)))
                                          (hash-put! file-cache tgt s)
                                          s))))
                           (unless (anchor-present-in-target-text? txt anchor)
                             (set! errs (cons (string-append "settlement.missing-target-symbol:"
                                                             pkey "=" rel "::" anchor)
                                              errs))))))))))))
          '(("IMPL_INTERFACE" . #f)
            ("SETTLEMENT_FIXTURE" . #f)
            ("POO_CONTRACT" . #t)
            ("LEAN_PROOF" . #f)
            ("QUINT_SPEC" . #f)))
        (reverse errs)))))

(def (%verify-host-home-prose-hygiene (source-text : :string)) => :list
  (cond
    ((docs-str-contains source-text "/Users/") '("doc.no-host-home-leak:/Users/"))
    ((docs-str-contains source-text "/home/")  '("doc.no-host-home-leak:/home/"))
    ((docs-str-contains source-text "C:\\")    '("doc.no-host-home-leak:C:\\"))
    (else '())))

(def (%requires-strict-settlement? ctx (doc-path : :string) (force-strict? : :boolean)) => :boolean
  (or force-strict?
      (if (%jd-plane-dir-area doc-path) #t #f)
      (let* ((root (org-doc-root-basic ctx))
             (top-hls (if root
                        (filter (lambda (c) (equal? (.ref c 'kind) "headline"))
                                (org-doc-children-basic ctx root))
                        '())))
        (and (pair? top-hls)
             (let* ((props (%headline-direct-props ctx (car top-hls)))
                    (akind (or (%prop-ref props "ARTIFACT_KIND") ""))
                    (pschema (or (%prop-ref props "PROPERTY_SCHEMA") ""))
                    (cref (or (%prop-ref props "CONTRACT_REF") ""))
                    (status (or (%prop-ref props "SDD_STATUS") "")))
               (or (string=? pschema "kontinuum.sdd.settled-spec.v1")
                   (docs-str-contains cref "kontinuum.settled-spec.v1")
                   (and (member akind '("user-guide" "contrib-guide"))
                        (string=? status "accepted"))))))))

;; ---------------------------------------------------------------------------
;; Converged Single-Document & Directory S-Expression Evaluator
;; ---------------------------------------------------------------------------

(def (evaluate-single-org-document
      (doc-path : :string)
      (source-text : :string)
      contract-defs: (contract-defs #f)
      schema-registry: (schema-registry #f)
      allowed-cli-flags: (allowed-cli-flags #f)
      repo-root: (repo-root ".")
      contracts-dir: (contracts-dir "docs/contracts")
      strict-settlement?: (strict-settlement? #f)
      max-settled-lines: (max-settled-lines 600)
      file-cache: (file-cache #f))
  (let* ((defs (or contract-defs (load-kontinuum-contract-definitions contracts-dir)))
         (reg  (or schema-registry (load-property-schema-registry contracts-dir)))
         (fls  (or allowed-cli-flags (load-allowed-cli-flags repo-root)))
         (fcache (or file-cache (make-hash-table)))
         (ctx  (org-doc-context-basic doc-path source-text))
         (eval-res (evaluate-org-document-rules doc-path ctx defs #t #f))
         (rule-fails (map (lambda (d)
                            (string-append (.ref d 'contract-id) ":" (.ref d 'assertion-id)))
                          (.ref eval-res 'failures)))
         (host-fails (%verify-host-home-prose-hygiene source-text))
         (schema-fails (%verify-root-property-schema ctx reg))
         (bind-fails (%verify-settlement-property-targets ctx doc-path repo-root fcache))
         (root (org-doc-root-basic ctx))
         (top-hls (if root
                    (filter (lambda (c) (equal? (.ref c 'kind) "headline"))
                            (org-doc-children-basic ctx root))
                    '()))
         (root-props (if (pair? top-hls) (%headline-direct-props ctx (car top-hls)) '()))
         (jd-fails (%verify-johnny-decimal-coherence ctx doc-path repo-root root-props))
         (rel-fails (%verify-relations-drawer-links ctx doc-path repo-root fcache))
         (akind (or (%prop-ref root-props "ARTIFACT_KIND") ""))
         (cli-fails (if (string=? akind "user-guide") (%verify-user-guide-cli-flags ctx fls) '()))
         (settled? (%requires-strict-settlement? ctx doc-path strict-settlement?))
         (eff-max-lines (if (string=? akind "rfc") (max 1000 max-settled-lines) max-settled-lines))
         (cruft-fails (if (or settled? (string=? akind "rfc")) (detect-process-cruft-signals source-text eff-max-lines) '()))
         (all-failures (append rule-fails host-fails schema-fails jd-fails rel-fails
                               bind-fails cli-fails cruft-fails)))
    (.o bind-these: #f
        path: doc-path
        ctx: ctx
        root-props: root-props
        passed?: (null? all-failures)
        failures: all-failures
        strict-settled?: settled?)))

(def (verify-docs-directory! (dir-or-prof "docs") (workspace (current-directory))
                             (contracts-dir "docs/contracts")
                             strict-settlement?: (strict-settlement? #f)
                             max-settled-lines: (max-settled-lines 600))
  (let* ((prof? (object? dir-or-prof))
         (dir (if prof? (.ref dir-or-prof 'directory) dir-or-prof))
         (ws  (if (and prof? (.slot? dir-or-prof 'workspace)) (.ref dir-or-prof 'workspace) workspace))
         (cdir (cond
                 ((and prof? (.slot? dir-or-prof 'contracts-dir)) (.ref dir-or-prof 'contracts-dir))
                 ((and prof? (.slot? dir-or-prof 'contracts) (object? (.ref dir-or-prof 'contracts))
                       (.slot? (.ref dir-or-prof 'contracts) 'directory))
                  (.ref (.ref dir-or-prof 'contracts) 'directory))
                 (else contracts-dir)))
         (strict? (if (and prof? (.slot? dir-or-prof 'strict-settlement?))
                    (.ref dir-or-prof 'strict-settlement?)
                    strict-settlement?))
         (max-lns (if (and prof? (.slot? dir-or-prof 'max-settled-lines))
                    (.ref dir-or-prof 'max-settled-lines)
                    max-settled-lines))
         (defs (load-kontinuum-contract-definitions cdir))
         (reg  (load-property-schema-registry cdir))
         (fls  (load-allowed-cli-flags ws))
         (fcache (make-hash-table))
         (seen-ids (make-hash-table))
         (seen-jd-ids (make-hash-table))
         (files (docs-collect-org-files dir))
         (evals '())
         (all-ok? #t))
    (for-each
      (lambda (fpath)
        (let* ((txt (read-file-string fpath))
               (ev  (evaluate-single-org-document
                      fpath txt
                      contract-defs: defs schema-registry: reg allowed-cli-flags: fls
                      repo-root: ws contracts-dir: cdir
                      strict-settlement?: strict? max-settled-lines: max-lns
                      file-cache: fcache))
               (ctx (.ref ev 'ctx))
               (rprops (.ref ev 'root-props))
               (dup-errs '()))
          (let ((jdv (%prop-ref rprops "JD_ID"))
                (ak  (or (%prop-ref rprops "ARTIFACT_KIND") "")))
            (when (and jdv (not (string=? jdv "")) (not (string=? ak "template")))
              (let ((prev-jd (hash-get seen-jd-ids jdv)))
                (if prev-jd
                  (set! dup-errs (cons (string-append "jd.duplicate-jd-id:" jdv " (also in " prev-jd ")") dup-errs))
                  (hash-put! seen-jd-ids jdv fpath)))))
          (for-each
            (lambda (hl)
              (let ((idv (%prop-ref (%headline-direct-props ctx hl) "ID")))
                (when (and idv (not (string=? idv "")))
                  (let ((prev (hash-get seen-ids idv)))
                    (if prev
                      (set! dup-errs (cons (string-append "doc.duplicate-id:" idv " (also in " prev ")") dup-errs))
                      (hash-put! seen-ids idv fpath))))))
            (.ref ctx 'headlines))
          (let* ((fails (append (.ref ev 'failures) (reverse dup-errs)))
                 (ok? (null? fails))
                 (ev-rec (.o bind-these: #f path: fpath passed?: ok? failures: fails)))
            (unless ok? (set! all-ok? #f))
            (set! evals (cons ev-rec evals)))))
      files)
    (let* ((ordered-evals (reverse evals))
           (res (.o bind-these: #f passed?: all-ok? files: files evaluations: ordered-evals)))
      (unless all-ok?
        (for-each
          (lambda (ev)
            (unless (.ref ev 'passed?)
              (displayln "CONTRACT_FAIL " (.ref ev 'path))
              (for-each (lambda (msg) (displayln "  - " msg)) (.ref ev 'failures))))
          ordered-evals)
        (error "verify-docs-directory! failed" dir))
      (values (length files) (length ordered-evals) res))))

(def (verify-single-org-file! (path : :string) (workspace (current-directory))
                              (contracts-dir "docs/contracts")
                              strict-settlement?: (strict-settlement? #f))
  (let* ((txt (read-file-string path))
         (ev  (evaluate-single-org-document
                path txt
                repo-root: workspace
                contracts-dir: contracts-dir
                strict-settlement?: strict-settlement?)))
    (unless (.ref ev 'passed?)
      (displayln "CONTRACT_FAIL " path)
      (for-each (lambda (msg) (displayln "  - " msg)) (.ref ev 'failures))
      (error "verify-single-org-file! failed" path))
    (values 1 (length (load-kontinuum-contract-definitions contracts-dir)) ev)))

;; ---------------------------------------------------------------------------
;; Global SDD DAG, SysML v2 Bijection & Active File/`::#custom-id` Anti-Drift
;; ---------------------------------------------------------------------------

(def (verify-sdd-parent-edges! (root "docs"))
  (let ((ids (make-hash-table))
        (parents (make-hash-table))
        (supersedes (make-hash-table))
        (files (docs-collect-org-files root)))
    (for-each
      (lambda (path)
        (call-with-input-file path
          (lambda (port)
            (let ((cur-id #f) (in-blk? #f))
              (let lp ((line (read-line port)))
                (unless (eof-object? line)
                  (let* ((t (docs-str-trim line))
                         (tl (string-downcase t)))
                    (cond
                      ((docs-str-prefix? "#+begin_" tl) (set! in-blk? #t))
                      ((docs-str-prefix? "#+end_" tl)   (set! in-blk? #f))
                      (in-blk? (void))
                      ((docs-str-prefix? ":ID:" t)
                       (let ((v (docs-str-trim (substring t 4 (string-length t)))))
                         (when (or (string=? v "") (hash-get ids v))
                           (error "Duplicate or empty :ID: in docs/" v path))
                         (hash-put! ids v path)
                         (set! cur-id v)))
                      ((docs-str-prefix? ":SDD_PARENT:" t)
                       (let ((v (docs-str-trim (substring t 12 (string-length t)))))
                         (unless (string=? v "none")
                           (let ((tgt (docs-extract-id-link-target v)))
                             (unless tgt (error "Malformed :SDD_PARENT: (expected [[id:...]] or none)" v path))
                             (when cur-id (hash-put! parents cur-id tgt))))))
                      ((docs-str-prefix? ":SUPERSEDED_BY:" t)
                       (let ((v (docs-str-trim (substring t 15 (string-length t)))))
                         (let ((tgt (docs-extract-id-link-target v)))
                           (unless tgt (error "Malformed :SUPERSEDED_BY: (expected [[id:...]])" v path))
                           (when cur-id (hash-put! supersedes cur-id tgt)))))
                      ((string=? ":END:" t) (set! cur-id #f))))
                  (lp (read-line port))))))))
      files)
    (hash-for-each
      (lambda (src tgt)
        (unless (hash-get ids tgt) (error "Dangling :SDD_PARENT: target ID" src tgt))
        (let ((vis (make-hash-table)))
          (hash-put! vis src #t)
          (let walk ((cur tgt))
            (when (hash-get vis cur) (error "Cycle detected in :SDD_PARENT: graph" src cur))
            (hash-put! vis cur #t)
            (let ((nxt (hash-get parents cur))) (when nxt (walk nxt))))))
      parents)
    (hash-for-each
      (lambda (src tgt)
        (unless (hash-get ids tgt) (error "Dangling :SUPERSEDED_BY: target ID" src tgt)))
      supersedes)
    (values (length files) (hash-length ids) (hash-length parents))))

(def (verify-sysml-bindings! (docs-root "docs") (repo-root ".")
                             unique-package-owners?: (unique-package-owners? #f))
  (let-values (((pkgs reqs n-sysml) (index-sysml-symbols repo-root)))
    (let ((checked-pkgs 0)
          (checked-reqs 0)
          (pkg-owners (make-hash-table))
          (files (docs-collect-org-files docs-root)))
      (for-each
        (lambda (path)
          (call-with-input-file path
            (lambda (port)
              (let ((in-blk? #f) (cur-kind #f) (cur-status #f) (cur-schema #f) (cur-pkg #f))
                (let lp ((line (read-line port)))
                  (unless (eof-object? line)
                    (let* ((t (docs-str-trim line))
                           (tl (string-downcase t)))
                      (cond
                        ((docs-str-prefix? "#+begin_" tl) (set! in-blk? #t))
                        ((docs-str-prefix? "#+end_" tl)   (set! in-blk? #f))
                        (in-blk? (void))
                        ((docs-str-prefix? ":ARTIFACT_KIND:" t)
                         (set! cur-kind (docs-str-trim (substring t 15 (string-length t)))))
                        ((docs-str-prefix? ":SDD_STATUS:" t)
                         (set! cur-status (docs-str-trim (substring t 12 (string-length t)))))
                        ((docs-str-prefix? ":PROPERTY_SCHEMA:" t)
                         (set! cur-schema (docs-str-trim (substring t 17 (string-length t)))))
                        ((docs-str-prefix? ":SYSML_PACKAGE:" t)
                         (let ((v (docs-str-trim (substring t 15 (string-length t)))))
                           (unless (hash-get pkgs v)
                             (error "Unresolved :SYSML_PACKAGE: (not declared in project.sysml or dev/sysml/)" v path))
                           (set! cur-pkg v)
                           (set! checked-pkgs (fx+ checked-pkgs 1))))
                        ((docs-str-prefix? ":SYSML_REQ:" t)
                         (let ((v (docs-str-trim (substring t 11 (string-length t)))))
                           (unless (hash-get reqs v)
                             (error "Unresolved :SYSML_REQ: (not declared as requirement <'...'> in SysML v2)" v path))
                           (set! checked-reqs (fx+ checked-reqs 1))))
                        ((string=? ":END:" t)
                         (when (and cur-pkg
                                    (equal? cur-kind "design")
                                    (equal? cur-status "accepted")
                                    (or unique-package-owners?
                                        (equal? cur-schema "kontinuum.sdd.settled-spec.v1")
                                        (docs-str-contains path "40-49-specs/")))
                           (let ((prev (hash-get pkg-owners cur-pkg)))
                             (if (and prev (not (string=? prev path)))
                               (error "1-Package-1-Active-Spec bijection violated: duplicate accepted design specs for :SYSML_PACKAGE:"
                                      cur-pkg prev path)
                               (hash-put! pkg-owners cur-pkg path))))
                         (set! cur-kind #f) (set! cur-status #f) (set! cur-schema #f) (set! cur-pkg #f))))
                    (lp (read-line port))))))))
        files)
      (values checked-pkgs checked-reqs n-sysml))))

(def (verify-active-file-links! (docs-root "docs/40-49-specs"))
  (if (not (file-exists? docs-root))
    (values 0 0)
    (let ((files (docs-collect-org-files docs-root))
          (file-cache (make-hash-table))
          (checked-links 0)
          (checked-anchors 0))
      (for-each
        (lambda (path)
          (let ((base-dir (path-directory path)))
            (call-with-input-file path
              (lambda (port)
                (let ((in-blk? #f))
                  (let lp ((line (read-line port)))
                    (unless (eof-object? line)
                      (let* ((t (docs-str-trim line))
                             (tl (string-downcase t)))
                        (cond
                          ((docs-str-prefix? "#+begin_" tl) (set! in-blk? #t))
                          ((docs-str-prefix? "#+end_" tl)   (set! in-blk? #f))
                          (in-blk? (void))
                          (else
                           (for-each
                             (lambda (raw)
                               (unless (docs-str-prefix? "/" raw)
                                 (let* ((sep (docs-str-contains raw "::"))
                                        (rel (if sep (substring raw 0 sep) raw))
                                        (anchor (if sep (substring raw (fx+ sep 2) (string-length raw)) #f))
                                        (target (path-expand rel base-dir)))
                                   (unless (file-exists? target)
                                     (error "Broken relative file: link in active spec" raw path target))
                                   (set! checked-links (fx+ checked-links 1))
                                   (when (and anchor (not (string=? anchor "")))
                                     (let ((content (or (hash-get file-cache target)
                                                        (let ((s (read-file-string target)))
                                                          (hash-put! file-cache target s)
                                                          s))))
                                       (unless (anchor-present-in-target-text? content anchor)
                                         (error "Missing ::anchor or ::#custom-id in linked target file" anchor raw path target))
                                       (set! checked-anchors (fx+ checked-anchors 1)))))))
                             (docs-extract-file-links-in-line line)))))
                      (lp (read-line port)))))))))
        files)
      (values checked-links checked-anchors))))

(def (main . args)
  (let ((graph-only? #f) (contracts-only? #f) (contract-file? #f)
        (strict-settle? #f) (unique-owners? #f) (targets '()))
    (let lp ((xs args))
      (unless (null? xs)
        (let ((a (car xs)))
          (cond
            ((string=? a "--graph-only")         (set! graph-only? #t)     (lp (cdr xs)))
            ((string=? a "--contracts-only")     (set! contracts-only? #t) (lp (cdr xs)))
            ((string=? a "--contract-file")      (set! contract-file? #t)  (lp (cdr xs)))
            ((string=? a "--strict-settlement")  (set! strict-settle? #t)  (lp (cdr xs)))
            ((string=? a "--unique-sysml-owners")(set! unique-owners? #t)  (lp (cdr xs)))
            (else (set! targets (cons a targets)) (lp (cdr xs)))))))
    (set! targets (if (null? targets)
                    '("docs")
                    (reverse targets)))
    (unless (or contracts-only? contract-file?)
      (let-values (((nf ni np) (verify-sdd-parent-edges! "docs")))
        (displayln "SDD_GRAPH_OK files=" nf " unique_ids=" ni " parent_edges=" np))
      (let-values (((cp cr ns) (verify-sysml-bindings! "docs" "." unique-package-owners?: unique-owners?)))
        (displayln "SYSML_TRACE_OK sysml_files=" ns " bound_packages=" cp " bound_reqs=" cr))
      (for-each
        (lambda (active-dir)
          (when (file-exists? active-dir)
            (let-values (((cl ca) (verify-active-file-links! active-dir)))
              (displayln "ACTIVE_LINKS_OK dir=" active-dir " checked_links=" cl " checked_anchors=" ca))))
        '("docs")))
    (cond
      (contract-file?
       (for-each
         (lambda (f)
           (let-values (((nfiles nevals _) (verify-single-org-file! f (current-directory) "docs/contracts"
                                                                    strict-settlement?: strict-settle?)))
             (displayln "ORG_CONTRACT_FILE_OK file=" f " files=" nfiles " evaluations=" nevals)))
         targets))
      ((not graph-only?)
       (for-each
         (lambda (d)
           (when (file-exists? d)
             (let-values (((nfiles nevals _) (verify-docs-directory! d (current-directory) "docs/contracts"
                                                                     strict-settlement?: strict-settle?)))
               (displayln "ORG_CONTRACT_OK dir=" d " files=" nfiles " evaluations=" nevals))))
         targets)))
    (displayln "DOCS_CONTRACTS_VERIFIED_OK")))
