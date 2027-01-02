;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Zero-Regex String, File, Anti-Process-Cruft, CLI-Manifest & SysML v2
;;; Helpers shared by `dev/verify-docs-contracts.ss` and `dev/docs-settlement-plan.ss`.

(import (only-in :std/encoding/json
                 string->json
                 make-JSONReadOptions
                 current-json-read-options)
        (only-in :std/list/list filter filter-map)
        (only-in :std/misc/ports read-file-string))

(export docs-str-trim
        docs-str-prefix?
        docs-str-suffix?
        docs-str-contains-from
        docs-str-contains
        docs-str-index-char
        docs-split-lines
        docs-count-lines
        docs-dedup-sorted-strings
        docs-collect-files-with-ext
        docs-collect-org-files
        docs-repo-relative-path
        docs-extract-id-link-target
        docs-split-path-and-anchor
        docs-resolve-doc-or-repo-target
        docs-extract-file-links-in-line
        docs-extract-file-links-in-text
        detect-process-cruft-signals
        load-allowed-cli-flags
        extract-kontinuum-cli-flags-in-line
        index-sysml-symbols)

(def (docs-str-trim (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((i n))
               (if (and (fx> i lo) (char-whitespace? (string-ref s (fx- i 1)))) (lp (fx- i 1)) i))))
    (substring s lo hi)))

(def (docs-str-prefix? (pre : :string) (s : :string)) => :boolean
  (let ((m (string-length pre)))
    (and (fx<= m (string-length s))
         (string=? pre (substring s 0 m)))))

(def (docs-str-suffix? (suf : :string) (s : :string)) => :boolean
  (let ((m (string-length suf)) (n (string-length s)))
    (and (fx<= m n)
         (string=? suf (substring s (fx- n m) n)))))

(def (docs-str-contains-from (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (let lp ((i start))
      (cond ((fx> (fx+ i m) n) #f)
            ((let eq? ((j 0))
               (cond ((fx>= j m) #t)
                     ((char=? (string-ref s (fx+ i j)) (string-ref sub j)) (eq? (fx+ j 1)))
                     (else #f)))
             i)
            (else (lp (fx+ i 1)))))))

(def (docs-str-contains (s : :string) (sub : :string))
  (docs-str-contains-from s sub 0))

(def (docs-str-index-char (s : :string) (ch : :char) (start : :fixnum))
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref s i) ch) i)
            (else (lp (fx+ i 1)))))))

(def (docs-split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
        ((fx>= i n) (reverse (cons (substring s start n) acc)))
        ((char=? (string-ref s i) #\newline)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
        (else (lp (fx+ i 1) start acc))))))

(def (docs-count-lines (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (if (fx= n 0)
      0
      (let lp ((i 0) (cnt 1))
        (cond ((fx>= i n) cnt)
              ((char=? (string-ref s i) #\newline)
               (lp (fx+ i 1) (if (fx= (fx+ i 1) n) cnt (fx+ cnt 1))))
              (else (lp (fx+ i 1) cnt)))))))

(def (docs-dedup-sorted-strings xs)
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (x)
        (when (and (string? x) (not (string=? x "")) (not (hash-get seen x)))
          (hash-put! seen x #t)
          (set! acc (cons (string-copy x) acc))))
      xs)
    (list-sort string<? acc)))

(def (docs-collect-files-with-ext root ext skip-dir)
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

(def (docs-collect-org-files root)
  (docs-collect-files-with-ext root ".org" "contracts"))

(def (docs-repo-relative-path (abs-or-rel : :string) (repo-root : :string)) => :string
  (let* ((root-norm (let ((r (path-normalize repo-root)))
                      (if (docs-str-suffix? "/" r) r (string-append r "/"))))
         (p-norm (if (file-exists? abs-or-rel)
                   (path-normalize abs-or-rel)
                   (path-expand abs-or-rel repo-root))))
    (string-copy
      (if (docs-str-prefix? root-norm p-norm)
        (substring p-norm (string-length root-norm) (string-length p-norm))
        abs-or-rel))))

(def (docs-extract-id-link-target val)
  (let ((i (docs-str-contains val "[[id:")))
    (and i
         (let ((j (docs-str-index-char val #\] (fx+ i 5))))
           (and j (substring val (fx+ i 5) j))))))

(def (%unwrap-org-file-ref (raw : :string)) => :string
  (let ((t (docs-str-trim raw)))
    (if (docs-str-prefix? "[[file:" t)
      (let ((j (docs-str-index-char t #\] 7)))
        (if j (substring t 7 j) t))
      t)))

(def (docs-split-path-and-anchor (raw : :string))
  (let* ((unwrapped (%unwrap-org-file-ref raw))
         (sep (docs-str-contains unwrapped "::")))
    (if sep
      (values (substring unwrapped 0 sep)
              (substring unwrapped (fx+ sep 2) (string-length unwrapped)))
      (values unwrapped #f))))

(def (docs-resolve-doc-or-repo-target (rel : :string) (doc-path : :string) (repo-root : :string))
  (cond
    ((or (docs-str-prefix? "./" rel) (docs-str-prefix? "../" rel))
     (path-expand rel (path-directory doc-path)))
    (else
     (let ((from-repo (path-expand rel repo-root)))
       (if (file-exists? from-repo)
         from-repo
         (path-expand rel (path-directory doc-path)))))))

(def (docs-extract-file-links-in-line (line : :string)) => :list
  (let lp ((pos 0) (acc '()))
    (let ((i (docs-str-contains-from line "[[file:" pos)))
      (if (not i)
        (reverse acc)
        (let ((j (docs-str-index-char line #\] (fx+ i 7))))
          (if (not j)
            (reverse acc)
            (lp (fx+ j 1)
                (cons (substring line (fx+ i 7) j) acc))))))))

(def (docs-extract-file-links-in-text (txt : :string)) => :list
  (let ((in-blk? #f) (acc '()))
    (for-each
      (lambda (ln)
        (let* ((t (docs-str-trim ln))
               (tl (string-downcase t)))
          (cond
            ((docs-str-prefix? "#+begin_" tl) (set! in-blk? #t))
            ((docs-str-prefix? "#+end_" tl)   (set! in-blk? #f))
            (in-blk? (void))
            (else
             (for-each (lambda (lk) (set! acc (cons lk acc)))
                       (docs-extract-file-links-in-line ln))))))
      (docs-split-lines txt))
    (docs-dedup-sorted-strings acc)))

;; ---------------------------------------------------------------------------
;; Anti-Process-Cruft & Line-Budget Detector
;; ---------------------------------------------------------------------------

(def (%digits-at? (s : :string) (idx : :fixnum)) => :boolean
  (and (fx< idx (string-length s))
       (char-numeric? (string-ref s idx))))

(def (%hex-run-at? (s : :string) (idx : :fixnum) (min-len : :fixnum)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i idx) (k 0))
      (if (and (fx< i n)
               (let ((c (char-downcase (string-ref s i))))
                 (or (char-numeric? c) (and (char>=? c #\a) (char<=? c #\f)))))
        (lp (fx+ i 1) (fx+ k 1))
        (fx>= k min-len)))))

(def (%has-token-followed-by-digit? (line : :string) (prefix : :string)) => :boolean
  (let ((plen (string-length prefix)))
    (let lp ((pos 0))
      (let ((i (docs-str-contains-from line prefix pos)))
        (cond
          ((not i) #f)
          ((and (or (fx= i 0) (not (char-alphabetic? (string-ref line (fx- i 1)))))
                (%digits-at? line (fx+ i plen)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%has-pushed-at-sha? (line : :string)) => :boolean
  (let ((low (string-downcase line)))
    (let ((i (or (docs-str-contains low "pushed at `")
                 (docs-str-contains low "pushed at =")
                 (docs-str-contains low "pushed at "))))
      (and i
           (let ((off (if (or (docs-str-contains low "pushed at `")
                              (docs-str-contains low "pushed at ="))
                        11
                        10)))
             (%hex-run-at? low (fx+ i off) 7))))))

(def (detect-process-cruft-signals (source-text : :string) (max-lines : :fixnum := 600)) => :list
  (let ((nlines (docs-count-lines source-text))
        (in-blk? #f)
        (signals '()))
    (def (add-sig! tag)
      (unless (member tag signals) (set! signals (cons tag signals))))
    (when (fx> nlines max-lines)
      (add-sig! (string-append "settlement.over-line-budget:"
                               (number->string nlines) ">" (number->string max-lines))))
    (for-each
      (lambda (ln)
        (let* ((t (docs-str-trim ln))
               (tl (string-downcase t)))
          (cond
            ((docs-str-prefix? "#+begin_" tl) (set! in-blk? #t))
            ((docs-str-prefix? "#+end_" tl)   (set! in-blk? #f))
            (in-blk? (void))
            (else
             (when (or (%has-token-followed-by-digit? t "Wave-")
                       (%has-token-followed-by-digit? t "Wave ")
                       (%has-token-followed-by-digit? t "wave-"))
               (add-sig! "settlement.process-cruft:Wave-N"))
             (when (%has-token-followed-by-digit? t "Phase ")
               (add-sig! "settlement.process-cruft:Phase-N"))
             (when (or (docs-str-contains tl "shrunk from ")
                       (docs-str-contains tl "shrinking from "))
               (add-sig! "settlement.process-cruft:line-count-burndown"))
             (when (%has-pushed-at-sha? t)
               (add-sig! "settlement.process-cruft:git-commit-diary"))
             (when (and (docs-str-contains t "(-") (docs-str-contains t " FFI:"))
               (add-sig! "settlement.process-cruft:ffi-burndown-diary"))))))
      (docs-split-lines source-text))
    (reverse signals)))

;; ---------------------------------------------------------------------------
;; Allowed CLI Flags Manifest & SysML v2 Symbol Indexer
;; ---------------------------------------------------------------------------

(def +workstation-and-config-cli-flags+
  '("--model" "--model-dir" "--port" "--backend" "--dtype" "--format"
    "--linear-mode" "--kv-dtype" "--max-seq-len" "--config-dir" "--preset"
    "--dry-run-boot" "--27b-low-ram" "--stage-msl" "--audit-0ulp" "--fast"
    "--max-mem-mb" "--cartridge-dir" "--providers" "--workers" "--max-heap"
    "--domain" "--help"))

(def (load-allowed-cli-flags (repo-root "."))
  (let ((tbl (make-hash-table))
        (mpath (path-expand "runtime/residency/manifests/cli-serve-flags.json" repo-root)))
    (for-each (lambda (f) (hash-put! tbl f #t)) +workstation-and-config-cli-flags+)
    (when (file-exists? mpath)
      (let* ((parsed (parameterize ((current-json-read-options (make-JSONReadOptions object-as-hash: #t)))
                       (string->json (read-file-string mpath))))
             (flags (or (and (hash-table? parsed) (hash-get parsed "flags")) '())))
        (for-each
          (lambda (entry)
            (when (hash-table? entry)
              (let ((fl (hash-get entry "flag")))
                (when (string? fl) (hash-put! tbl fl #t)))))
          flags)))
    tbl))

(def (extract-kontinuum-cli-flags-in-line (line : :string)) => :list
  (let ((t (docs-str-trim line)))
    (if (not (or (docs-str-prefix? "kontinuum " t)
                 (docs-str-prefix? "bin/kontinuum " t)
                 (docs-str-prefix? "./bin/kontinuum " t)))
      '()
      (filter-map
        (lambda (tok)
          (and (docs-str-prefix? "--" tok)
               (fx> (string-length tok) 2)
               (let ((eq (docs-str-index-char tok #\= 2)))
                 (if eq (substring tok 0 eq) tok))))
        (filter (lambda (w) (not (string=? w ""))) (string-split t #\space))))))

(def (%strip-sysml-comment (line : :string)) => :string
  (let ((i (docs-str-contains line "//")))
    (if i (substring line 0 i) line)))

(def (%ident-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%extract-sysml-pkg (line : :string))
  (let ((t (docs-str-trim (%strip-sysml-comment line))))
    (and (docs-str-prefix? "package " t)
         (let* ((rest (docs-str-trim (substring t 8 (string-length t))))
                (n (string-length rest))
                (end (let lp ((i 0))
                       (if (and (fx< i n) (%ident-char? (string-ref rest i))) (lp (fx+ i 1)) i))))
           (and (fx> end 0) (substring rest 0 end))))))

(def (%extract-sysml-req (line : :string))
  (let* ((t (docs-str-trim (%strip-sysml-comment line)))
         (p (docs-str-contains t "requirement <'")))
    (and p
         (let* ((start (fx+ p 14))
                (end (docs-str-contains-from t "'>" start)))
           (and end (fx> end start) (substring t start end))))))

(def (index-sysml-symbols (repo-root "."))
  (let* ((pkgs (make-hash-table))
         (reqs (make-hash-table))
         (proj (path-expand "project.sysml" repo-root))
         (dev-sysml (path-expand "dev/sysml" repo-root))
         (files (append (if (file-exists? proj) (list proj) '())
                        (docs-collect-files-with-ext dev-sysml ".sysml" #f))))
    (for-each
      (lambda (path)
        (call-with-input-file path
          (lambda (port)
            (let lp ((line (read-line port)))
              (unless (eof-object? line)
                (let ((pkg (%extract-sysml-pkg line)))
                  (when pkg (hash-put! pkgs pkg path)))
                (let ((rid (%extract-sysml-req line)))
                  (when rid (hash-put! reqs rid path)))
                (lp (read-line port)))))))
      files)
    (values pkgs reqs (length files))))
