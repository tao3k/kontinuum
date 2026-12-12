;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable `orgize` Org-SDD, `org-contract`, SysML v2 Traceability &
;;; Cross-Asset Anti-Drift Verifier (`dev/verify-docs-contracts.ss`):
;;;   1. Native POO `OrgDirectoryProfile.` + `org-directory-validate` against
;;;      `docs/contracts/*.org`.
;;;   2. Global `[[id:...]]` `:SDD_PARENT:` referential-integrity & DAG checks.
;;;   3. Live Org Properties <-> SysML v2 traceability (`:SYSML_PACKAGE:` and
;;;      `:SYSML_REQ:` verified against `project.sysml` + `dev/sysml/**/*.sysml`).
;;;   4. Active design-spec cross-asset anti-drift (`[[file:<path>::<anchor>]]`
;;;      verified for file existence and verbatim anchor presence).
;;;
;;; Usage:
;;;   gxi dev/verify-docs-contracts.ss [subdir ...]

(import (only-in :std/misc/ports read-file-string)
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .o .ref)
        (only-in :orgize/languages/org/modules/org-contract/config
                 OrgDirectoryProfile.)
        (only-in :orgize/languages/org/modules/org-contract/directory-runtime
                 org-directory-validate)
        (only-in :orgize/languages/org/modules/org-contract/values
                 org-contract-result-assertion-id
                 org-contract-result-passed?
                 org-contract-result-matched-count))

(export make-kontinuum-docs-profile
        verify-docs-directory!
        verify-single-org-file!
        verify-sdd-parent-edges!
        index-sysml-symbols
        verify-sysml-bindings!
        verify-active-file-links!
        main)

(def (make-kontinuum-docs-profile (doc-dir "docs") (ws-dir (current-directory))
                                  (contracts-dir "docs/contracts"))
  (.o (:: @ OrgDirectoryProfile.)
      workspace: ws-dir
      directory: doc-dir
      contracts: (.o directory: contracts-dir)))

(def (verify-docs-directory! (dir "docs") (workspace (current-directory))
                             (contracts-dir "docs/contracts"))
  (let* ((prof (make-kontinuum-docs-profile dir workspace contracts-dir))
         (res  (org-directory-validate prof))
         (ok?  (.ref res 'passed?))
         (nfiles (length (.ref res 'files)))
         (nevals (length (.ref res 'evaluations))))
    (unless ok?
      (for-each
        (lambda (ev)
          (let ((v (.ref ev 'validation)))
            (unless (.ref v 'passed?)
              (displayln "CONTRACT_FAIL " (.ref ev 'path)
                         " [" (.ref ev 'contract-id) "]")
              (for-each
                (lambda (r)
                  (unless (org-contract-result-passed? r)
                    (displayln "  - " (org-contract-result-assertion-id r)
                               " matched=" (org-contract-result-matched-count r))))
                (.ref v 'results)))))
        (.ref res 'evaluations))
      (error "org-directory-validate failed" dir))
    (values nfiles nevals res)))

;; Zero-dependency string helpers
(def (%str-trim (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((i n))
               (if (and (fx> i lo) (char-whitespace? (string-ref s (fx- i 1)))) (lp (fx- i 1)) i))))
    (substring s lo hi)))

(def (%str-prefix? (pre : :string) (s : :string)) => :boolean
  (let ((m (string-length pre)))
    (and (fx<= m (string-length s))
         (string=? pre (substring s 0 m)))))

(def (%str-contains-from (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (let lp ((i start))
      (cond ((fx> (fx+ i m) n) #f)
            ((let eq? ((j 0))
               (cond ((fx>= j m) #t)
                     ((char=? (string-ref s (fx+ i j)) (string-ref sub j)) (eq? (fx+ j 1)))
                     (else #f)))
             i)
            (else (lp (fx+ i 1)))))))

(def (%str-contains (s : :string) (sub : :string))
  (%str-contains-from s sub 0))

(def (%str-index-char (s : :string) (ch : :char) (start : :fixnum))
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref s i) ch) i)
            (else (lp (fx+ i 1)))))))

(def (%read-file-string path)
  (read-file-string path))

(def (%extract-id-link-target val)
  (let ((i (%str-contains val "[[id:")))
    (and i
         (let ((j (%str-index-char val #\] (+ i 5))))
           (and j (substring val (+ i 5) j))))))

(def (%collect-files-with-ext root ext skip-dir)
  (if (not (file-exists? root))
    '()
    (let walk ((p root))
      (case (file-info-type (file-info p #f))
        ((directory)
         (if (and skip-dir (string=? (path-strip-directory p) skip-dir))
           '()
           (apply append
                  (map (lambda (name) (walk (path-expand name p)))
                       (list-sort string<? (directory-files p))))))
        ((regular)
         (if (equal? (path-extension p) ext) (list p) '()))
        (else '())))))

(def (%collect-org-files root)
  (%collect-files-with-ext root ".org" "contracts"))

;; ---------------------------------------------------------------------------
;; 1. Global SDD `:ID:` uniqueness + `:SDD_PARENT:` DAG verification
;; ---------------------------------------------------------------------------
(def (verify-sdd-parent-edges! (root "docs"))
  (let ((ids (make-hash-table))
        (parents (make-hash-table))
        (files (%collect-org-files root)))
    (for-each
      (lambda (path)
        (call-with-input-file path
          (lambda (port)
            (let ((cur-id #f)
                  (in-blk? #f))
              (let lp ((line (read-line port)))
                (unless (eof-object? line)
                  (let* ((t (%str-trim line))
                         (tl (string-downcase t)))
                    (cond
                      ((%str-prefix? "#+begin_" tl) (set! in-blk? #t))
                      ((%str-prefix? "#+end_" tl)   (set! in-blk? #f))
                      (in-blk? (void))
                      ((%str-prefix? ":ID:" t)
                       (let ((v (%str-trim (substring t 4 (string-length t)))))
                         (when (or (string=? v "") (hash-get ids v))
                           (error "Duplicate or empty :ID: in docs/" v path))
                         (hash-put! ids v path)
                         (set! cur-id v)))
                      ((%str-prefix? ":SDD_PARENT:" t)
                       (let ((v (%str-trim (substring t 12 (string-length t)))))
                         (unless (string=? v "none")
                           (let ((tgt (%extract-id-link-target v)))
                             (unless tgt
                               (error "Malformed :SDD_PARENT: (expected [[id:...]] or none)" v path))
                             (when cur-id
                               (hash-put! parents cur-id tgt))))))
                      ((string=? ":END:" t)
                       (set! cur-id #f))))
                  (lp (read-line port))))))))
      files)
    (hash-for-each
      (lambda (src tgt)
        (unless (hash-get ids tgt)
          (error "Dangling :SDD_PARENT: target ID" src tgt))
        (let ((vis (make-hash-table)))
          (hash-put! vis src #t)
          (let walk ((cur tgt))
            (when (hash-get vis cur)
              (error "Cycle detected in :SDD_PARENT: graph" src cur))
            (hash-put! vis cur #t)
            (let ((nxt (hash-get parents cur)))
              (when nxt (walk nxt))))))
      parents)
    (values (length files) (hash-length ids) (hash-length parents))))

;; ---------------------------------------------------------------------------
;; 2. Live Org Properties <-> SysML v2 Package & Requirement Verification
;; ---------------------------------------------------------------------------
(def (%strip-sysml-line-comment (line : :string)) => :string
  (let ((i (%str-contains line "//")))
    (if i (substring line 0 i) line)))

(def (%ident-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%extract-sysml-package-name (line : :string))
  (let ((t (%str-trim (%strip-sysml-line-comment line))))
    (and (%str-prefix? "package " t)
         (let* ((rest (%str-trim (substring t 8 (string-length t))))
                (n (string-length rest))
                (end (let lp ((i 0))
                       (if (and (fx< i n) (%ident-char? (string-ref rest i)))
                         (lp (fx+ i 1))
                         i))))
           (and (fx> end 0) (substring rest 0 end))))))

(def (%extract-sysml-req-id (line : :string))
  (let* ((t (%str-trim (%strip-sysml-line-comment line)))
         (p (%str-contains t "requirement <'")))
    (and p
         (let* ((start (fx+ p 14))
                (end (%str-contains-from t "'>" start)))
           (and end (fx> end start) (substring t start end))))))

(def (index-sysml-symbols (repo-root "."))
  (let* ((pkgs (make-hash-table))
         (reqs (make-hash-table))
         (proj (path-expand "project.sysml" repo-root))
         (dev-sysml (path-expand "dev/sysml" repo-root))
         (files (append (if (file-exists? proj) (list proj) '())
                        (%collect-files-with-ext dev-sysml ".sysml" #f))))
    (for-each
      (lambda (path)
        (call-with-input-file path
          (lambda (port)
            (let lp ((line (read-line port)))
              (unless (eof-object? line)
                (let ((pkg (%extract-sysml-package-name line)))
                  (when pkg (hash-put! pkgs pkg path)))
                (let ((rid (%extract-sysml-req-id line)))
                  (when rid (hash-put! reqs rid path)))
                (lp (read-line port)))))))
      files)
    (values pkgs reqs (length files))))

(def (verify-sysml-bindings! (docs-root "docs") (repo-root "."))
  (let-values (((pkgs reqs n-sysml) (index-sysml-symbols repo-root)))
    (let ((checked-pkgs 0)
          (checked-reqs 0)
          (files (%collect-org-files docs-root)))
      (for-each
        (lambda (path)
          (call-with-input-file path
            (lambda (port)
              (let ((in-blk? #f))
                (let lp ((line (read-line port)))
                  (unless (eof-object? line)
                    (let* ((t (%str-trim line))
                           (tl (string-downcase t)))
                      (cond
                        ((%str-prefix? "#+begin_" tl) (set! in-blk? #t))
                        ((%str-prefix? "#+end_" tl)   (set! in-blk? #f))
                        (in-blk? (void))
                        ((%str-prefix? ":SYSML_PACKAGE:" t)
                         (let ((v (%str-trim (substring t 15 (string-length t)))))
                           (unless (hash-get pkgs v)
                             (error "Unresolved :SYSML_PACKAGE: (not declared in project.sysml or dev/sysml/)"
                                    v path))
                           (set! checked-pkgs (fx+ checked-pkgs 1))))
                        ((%str-prefix? ":SYSML_REQ:" t)
                         (let ((v (%str-trim (substring t 11 (string-length t)))))
                           (unless (hash-get reqs v)
                             (error "Unresolved :SYSML_REQ: (not declared as requirement <'...'> in SysML v2)"
                                    v path))
                           (set! checked-reqs (fx+ checked-reqs 1))))))
                    (lp (read-line port))))))))
        files)
      (values checked-pkgs checked-reqs n-sysml))))

;; ---------------------------------------------------------------------------
;; 3. Active Spec Cross-Asset File & Anchor Anti-Drift Verification
;; ---------------------------------------------------------------------------
(def (%extract-file-links-in-line (line : :string))
  (let ((n (string-length line)))
    (let lp ((pos 0) (acc '()))
      (let ((i (%str-contains-from line "[[file:" pos)))
        (if (not i)
          (reverse acc)
          (let ((j (%str-index-char line #\] (fx+ i 7))))
            (if (not j)
              (reverse acc)
              (lp (fx+ j 1)
                  (cons (substring line (fx+ i 7) j) acc)))))))))

(def (verify-active-file-links! (docs-root "docs/designs"))
  (let ((files (%collect-org-files docs-root))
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
                    (let* ((t (%str-trim line))
                           (tl (string-downcase t)))
                      (cond
                        ((%str-prefix? "#+begin_" tl) (set! in-blk? #t))
                        ((%str-prefix? "#+end_" tl)   (set! in-blk? #f))
                        (in-blk? (void))
                        (else
                         (for-each
                           (lambda (raw)
                             (unless (%str-prefix? "/" raw)
                               (let* ((sep (%str-contains raw "::"))
                                      (rel (if sep (substring raw 0 sep) raw))
                                      (anchor (if sep (substring raw (fx+ sep 2) (string-length raw)) #f))
                                      (target (path-expand rel base-dir)))
                                 (unless (file-exists? target)
                                   (error "Broken relative file: link in active spec" raw path target))
                                 (set! checked-links (fx+ checked-links 1))
                                 (when (and anchor (not (string=? anchor "")))
                                   (let ((content (or (hash-get file-cache target)
                                                      (let ((s (%read-file-string target)))
                                                        (hash-put! file-cache target s)
                                                        s))))
                                     (unless (%str-contains content anchor)
                                       (error "Missing ::anchor symbol in linked target file"
                                              anchor raw path target))
                                     (set! checked-anchors (fx+ checked-anchors 1)))))))
                           (%extract-file-links-in-line line)))))
                    (lp (read-line port)))))))))
      files)
    (values checked-links checked-anchors)))

(def (verify-single-org-file! (path : :string) (workspace (current-directory))
                              (contracts-dir "docs/contracts"))
  (let* ((tmp (path-expand (string-append "kont-doc-one-"
                                          (number->string (getpid)) "-"
                                          (number->string (inexact->exact (floor (* 1000.0 (time->seconds (current-time)))))))
                           (or (getenv "TMPDIR" #f) "/tmp")))
         (base (path-strip-directory path))
         (dst  (path-expand base tmp))
         (contracts-abs (path-expand contracts-dir workspace)))
    (create-directory* tmp)
    (try
      (call-with-output-file dst (lambda (p) (display (read-file-string path) p)))
      (verify-docs-directory! tmp tmp contracts-abs)
      (finally
        (when (file-exists? dst) (with-catch void (lambda () (delete-file dst))))
        (when (file-exists? tmp) (with-catch void (lambda () (delete-directory tmp))))))))

(def (main . args)
  (let* ((graph-only?     (and (pair? args) (string=? (car args) "--graph-only")))
         (contracts-only? (and (pair? args) (string=? (car args) "--contracts-only")))
         (contract-file?  (and (pair? args) (string=? (car args) "--contract-file")))
         (rest            (if (or graph-only? contracts-only? contract-file?) (cdr args) args))
         (dirs            (if (pair? rest) rest '("docs"))))
    (unless (or contracts-only? contract-file?)
      (let-values (((nf ni np) (verify-sdd-parent-edges! "docs")))
        (displayln "SDD_GRAPH_OK files=" nf " unique_ids=" ni " parent_edges=" np))
      (let-values (((cp cr ns) (verify-sysml-bindings! "docs" ".")))
        (displayln "SYSML_TRACE_OK sysml_files=" ns " bound_packages=" cp " bound_reqs=" cr))
      (when (file-exists? "docs/designs")
        (let-values (((cl ca) (verify-active-file-links! "docs/designs")))
          (displayln "ACTIVE_LINKS_OK checked_links=" cl " checked_anchors=" ca))))
    (cond
      (contract-file?
       (for-each
         (lambda (f)
           (let-values (((nfiles nevals _) (verify-single-org-file! f)))
             (displayln "ORG_CONTRACT_FILE_OK file=" f " files=" nfiles " evaluations=" nevals)))
         dirs))
      ((not graph-only?)
       (for-each
         (lambda (d)
           (let-values (((nfiles nevals _) (verify-docs-directory! d)))
             (displayln "ORG_CONTRACT_OK dir=" d " files=" nfiles " evaluations=" nevals)))
         dirs)))
    (displayln "DOCS_CONTRACTS_VERIFIED_OK")))
