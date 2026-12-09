;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Zero-Digit S-exp AST / Reader Contract Test Kit (`ADR-0152`, `REQ-JPROTO-41`).
;;;
;;; Replaces all duplicated fragile raw substring scanners on `.ss` source text
;;; across integration tests with single-pass Scheme reader AST queries that are strictly invariant under `;`, `#| ... |#`, and
;;; `#;` comments. Keeps zero `server/` and zero `:clan/poo/mop` imports so
;;; Plane-1, Plane-2, and Plane-3 tests can all import it directly.

(import :std/encoding/json)

(export
  ;; Canonical L1 json-proto owner lists
  +canonical-manifest-owners+
  +canonical-platform-owners+
  +canonical-inference-owners+
  ;; Zero-allocation string helpers (HTTP framing / CLI usage / non-Scheme text ONLY)
  str-has-prefix?
  str-has-suffix?
  str-index-of
  str-contains?
  str-trim-ws
  has-ascii-digit?
  split-method-path
  materialize-template-path
  ;; Single-pass S-exp AST / reader scanners (comment-invariant)
  read-string-sexps
  read-file-sexps
  sexp-collect-json-protos
  sexp-scan-json-protos
  sexp-scan-canonical-json-protos
  sexp-import-specs
  sexp-file-import-specs
  sexp-file-imports-symbol?
  sexp-file-imports-prefix?
  sexp-file-imports-string?
  sexp-file-imports-mop?
  sexp-file-has-symbol?
  sexp-file-has-call?
  sexp-file-has-form?
  sexp-file-has-string-literal?
  sexp-file-has-string-prefix-literal?
  sexp-file-def-quoted-list
  sexp-file-contains-pkg-dep?
  sexp-file-build-exe-count
  sexp-resolve-server-lib-order
  ;; Filesystem, list, JSON, shell & loopback HTTP helpers
  read-file-text
  count-file-lines
  list-dir-files
  list-files-recursive
  audit-repo-modularity-hygiene
  list-index-of
  route-index-of
  thunk-raises?
  run-shell-trimmed
  parse-json-object
  read-json-file
  read-all-port-bytes
  read-all-port-text
  http-loopback-roundtrip
  http-loopback-status-body)

(def +canonical-manifest-owners+
  '("runtime/residency/serving-manifest-proto.ss"))

(def +canonical-platform-owners+
  '("profiles/platforms/cuda-nvidia.ss"
    "profiles/platforms/macos-apple-silicon.ss"))

(def +canonical-inference-owners+
  '("profiles/config/objects.ss"
    "profiles/inference/openjev-compact.ss"
    "profiles/inference/deepseek-mla.ss"
    "profiles/inference/llama-moe.ss"
    "profiles/inference/qwen-moe.ss"
    "profiles/inference/gemma-family.ss"
    "profiles/inference/headroom-overclock.ss"
    "profiles/inference/concurrency-core.ss"
    "profiles/inference/spec-profile.ss"))

(def +json-read-opts+
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;;; =========================================================================
;;; 1. Zero-Allocation String Helpers (Wire Framing / CLI Output / Plain Text)
;;; =========================================================================

(def (str-has-prefix? (s : :string) (pfx : :string))
  (let ((sn (string-length s))
        (pn (string-length pfx)))
    (and (fx>= sn pn)
         (let lp ((i 0))
           (cond
            ((fx>= i pn) #t)
            ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
            (else #f))))))

(def (str-has-suffix? (s : :string) (sfx : :string))
  (let ((sn (string-length s))
        (xn (string-length sfx)))
    (and (fx>= sn xn)
         (let ((off (fx- sn xn)))
           (let lp ((i 0))
             (cond
              ((fx>= i xn) #t)
              ((char=? (string-ref s (fx+ off i)) (string-ref sfx i)) (lp (fx+ i 1)))
              (else #f)))))))

;; Zero-allocation character-by-character substring search for HTTP wire framing
;; and plain-text outputs (CLI usage / `.just` files). Never use on `.ss` ASTs.
(def (str-index-of (hay : :string) (needle : :string) (start : :fixnum := 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx= nn 0) (and (fx>= start 0) (fx<= start hn) start))
     ((or (fx< start 0) (fx> (fx+ start nn) hn)) #f)
     (else
      (let ((limit (fx- hn nn))
            (c0    (string-ref needle 0)))
        (let lp ((i start))
          (cond
           ((fx> i limit) #f)
           ((and (char=? (string-ref hay i) c0)
                 (let cmp ((j 1))
                   (cond
                    ((fx>= j nn) #t)
                    ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                     (cmp (fx+ j 1)))
                    (else #f))))
            i)
           (else (lp (fx+ i 1))))))))))

(def (str-contains? (hay : :string) (needle : :string))
  (and (str-index-of hay needle 0) #t))

(def (str-trim-ws (s : :string))
  (let* ((n  (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (char-whitespace? (string-ref s i)))
                 (lp (fx+ i 1))
                 i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (char-whitespace? (string-ref s (fx- j 1))))
                 (lp (fx- j 1))
                 j))))
    (substring s lo hi)))

(def (has-ascii-digit? (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let ((ci (char->integer (string-ref s i))))
          (if (and (fx>= ci 48) (fx<= ci 57)) #t (lp (fx+ i 1))))))))

(def (split-method-path (spec : :string))
  (let ((sp (str-index-of spec " " 0)))
    (if sp
      (values (substring spec 0 sp)
              (substring spec (fx+ sp 1) (string-length spec)))
      (error "split-method-path: missing space separator" spec))))

(def (materialize-template-path (p : :string))
  (let ((pos (str-index-of p "{id}" 0)))
    (if pos
      (string-append (substring p 0 pos)
                     "sample-item-id"
                     (substring p (fx+ pos 4) (string-length p)))
      p)))

;;; =========================================================================
;;; 2. Comment-Invariant S-exp AST / Reader Scanners
;;; =========================================================================

(def (%strip-leading-shebang (txt : :string))
  (if (str-has-prefix? txt "#!")
    (let ((nl (str-index-of txt "\n" 0)))
      (if nl (substring txt (fx+ nl 1) (string-length txt)) ""))
    txt))

(def (read-string-sexps (txt : :string))
  (let ((p (open-input-string (%strip-leading-shebang txt))))
    (let lp ((acc '()))
      (let ((form (read p)))
        (if (eof-object? form)
          (reverse acc)
          (lp (cons form acc)))))))

(def (read-file-text (path : :string))
  (let ((s (call-with-input-file path (lambda (p) (read-line p #f)))))
    (if (string? s) s "")))

(def (read-file-sexps (path : :string))
  (read-string-sexps (read-file-text path)))

(def (%resolve-proto-path (rel : :string) (base-dir : :string))
  (let* ((clean-rel (if (str-has-prefix? rel "./")
                      (substring rel 2 (string-length rel))
                      rel))
         (expanded  (path-expand clean-rel base-dir)))
    (if (file-exists? expanded)
      (path-normalize expanded)
      expanded)))

(def (sexp-collect-json-protos forms (base-dir : :string))
  (let ((acc '()))
    (def (walk x)
      (cond
       ((pair? x)
        (if (and (eq? (car x) 'json-proto)
                 (pair? (cdr x))
                 (pair? (cddr x))
                 (string? (caddr x))
                 (str-has-suffix? (caddr x) ".json"))
          (set! acc (cons (%resolve-proto-path (caddr x) base-dir) acc))
          (begin
            (walk (car x))
            (walk (cdr x)))))
       ((vector? x)
        (let ((n (vector-length x)))
          (let lp ((i 0))
            (when (fx< i n)
              (walk (vector-ref x i))
              (lp (fx+ i 1))))))))
    (for-each walk forms)
    (reverse acc)))

(def (sexp-scan-json-protos (path : :string))
  (sexp-collect-json-protos (read-file-sexps path) (path-directory path)))

(def (sexp-scan-canonical-json-protos)
  (let* ((m-js (apply append (map sexp-scan-json-protos +canonical-manifest-owners+)))
         (p-js (apply append (map sexp-scan-json-protos +canonical-platform-owners+)))
         (i-js (apply append (map sexp-scan-json-protos +canonical-inference-owners+))))
    (values m-js p-js i-js (append m-js p-js i-js))))

(def (%keyword-named? x (name : :string))
  (or (and (keyword? x) (string=? (keyword->string x) name))
      (and (symbol? x) (string=? (symbol->string x) (string-append name ":")))))

(def (%extract-import-spec spec acc)
  (cond
   ((or (symbol? spec) (string? spec))
    (cons spec acc))
   ((pair? spec)
    (let ((hd (car spec)))
      (cond
       ((memq hd '(only-in except-in rename-in prefix-in))
        (if (pair? (cdr spec))
          (%extract-import-spec (cadr spec) acc)
          acc))
       ((memq hd '(for-syntax for-template))
        (let lp ((xs (cdr spec)) (a acc))
          (if (null? xs) a (lp (cdr xs) (%extract-import-spec (car xs) a)))))
       ((%keyword-named? hd "phi")
        (if (and (pair? (cdr spec)) (pair? (cddr spec)))
          (let lp ((xs (cddr spec)) (a acc))
            (if (null? xs) a (lp (cdr xs) (%extract-import-spec (car xs) a))))
          acc))
       ((and (eq? hd 'group-in) (pair? (cdr spec)) (symbol? (cadr spec)))
        (let ((base (symbol->string (cadr spec))))
          (let lp ((xs (cddr spec)) (a acc))
            (if (null? xs)
              a
              (let ((sub (car xs)))
                (if (symbol? sub)
                  (lp (cdr xs) (cons (string->symbol (string-append base "/" (symbol->string sub))) a))
                  (lp (cdr xs) (%extract-import-spec sub a))))))))
       (else acc))))
   (else acc)))

(def (sexp-import-specs forms)
  (let lp ((xs forms) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((f (car xs)))
        (if (and (pair? f) (eq? (car f) 'import))
          (let ilp ((specs (cdr f)) (a acc))
            (if (null? specs)
              (lp (cdr xs) a)
              (ilp (cdr specs) (%extract-import-spec (car specs) a))))
          (lp (cdr xs) acc))))))

;; Fast header-only top-level `(import ...)` reader: parses `(import ...)`
;; forms via the Scheme reader (skipping `;`, `#|...|#`, `#;` comments) and
;; stops on the first non-header form so repository-wide layering audits run
;; in milliseconds without scanning module bodies.
(def (sexp-file-import-specs (path : :string))
  (let ((p (open-input-string (%strip-leading-shebang (read-file-text path)))))
    (let lp ((acc '()))
      (let ((f (read p)))
        (cond
         ((eof-object? f) (reverse acc))
         ((and (pair? f) (eq? (car f) 'import))
          (let ilp ((specs (cdr f)) (a acc))
            (if (null? specs)
              (lp a)
              (ilp (cdr specs) (%extract-import-spec (car specs) a)))))
         ((or (and (keyword? f) (member (keyword->string f) '("prelude" "package" "namespace")))
              (and (pair? f) (memq (car f) '(package: namespace: prelude: export extern))))
          (lp acc))
         ((and (symbol? f) (pair? acc))
          (reverse acc))
         ((or (symbol? f) (keyword? f))
          (lp acc))
         (else (reverse acc)))))))

(def (sexp-file-imports-symbol? (path : :string) target-sym)
  (let lp ((xs (sexp-file-import-specs path)))
    (cond
     ((null? xs) #f)
     ((eq? (car xs) target-sym) #t)
     (else (lp (cdr xs))))))

(def (sexp-file-imports-prefix? (path : :string) (pfx : :string))
  (let lp ((xs (sexp-file-import-specs path)))
    (cond
     ((null? xs) #f)
     ((and (symbol? (car xs)) (str-has-prefix? (symbol->string (car xs)) pfx)) #t)
     ((and (string? (car xs)) (str-has-prefix? (car xs) pfx)) #t)
     (else (lp (cdr xs))))))

(def (sexp-file-imports-string? (path : :string) (target : :string))
  (let lp ((xs (sexp-file-import-specs path)))
    (cond
     ((null? xs) #f)
     ((and (string? (car xs)) (string=? (car xs) target)) #t)
     (else (lp (cdr xs))))))

(def (sexp-file-imports-mop? (path : :string))
  (sexp-file-imports-prefix? path ":clan/poo/mop"))

(def (%sexp-any? x pred)
  (cond
   ((pred x) #t)
   ((pair? x) (or (%sexp-any? (car x) pred) (%sexp-any? (cdr x) pred)))
   ((vector? x)
    (let ((n (vector-length x)))
      (let lp ((i 0))
        (and (fx< i n) (or (%sexp-any? (vector-ref x i) pred) (lp (fx+ i 1)))))))
   (else #f)))

(def (sexp-file-has-form? (path : :string) pred)
  (let lp ((xs (read-file-sexps path)))
    (and (pair? xs) (or (%sexp-any? (car xs) pred) (lp (cdr xs))))))

(def (sexp-file-has-symbol? (path : :string) target-sym)
  (sexp-file-has-form? path (lambda (x) (eq? x target-sym))))

(def (sexp-file-has-call? (path : :string) head-sym)
  (sexp-file-has-form? path (lambda (x) (and (pair? x) (eq? (car x) head-sym)))))

(def (sexp-file-has-string-literal? (path : :string) (target : :string))
  (sexp-file-has-form? path (lambda (x) (and (string? x) (string=? x target)))))

(def (sexp-file-has-string-prefix-literal? (path : :string) (pfx : :string))
  (sexp-file-has-form? path (lambda (x) (and (string? x) (str-has-prefix? x pfx)))))

(def (sexp-file-def-quoted-list (path : :string) def-sym)
  (let lp ((xs (read-file-sexps path)))
    (cond
     ((null? xs) #f)
     ((and (pair? (car xs))
           (eq? (caar xs) 'def)
           (pair? (cdar xs))
           (eq? (cadar xs) def-sym)
           (pair? (cddar xs))
           (pair? (caddar xs))
           (eq? (car (caddar xs)) 'quote)
           (pair? (cdr (caddar xs)))
           (list? (cadr (caddar xs))))
      (cadr (caddar xs)))
     (else (lp (cdr xs))))))

(def (sexp-file-contains-pkg-dep? (pkg-path : :string) (dep-str : :string))
  (let lp ((xs (read-file-sexps pkg-path)))
    (and (pair? xs)
         (let ((form (car xs)))
           (or (and (list? form)
                    (let plp ((ps form))
                      (and (pair? ps)
                           (pair? (cdr ps))
                           (if (and (%keyword-named? (car ps) "depend")
                                    (list? (cadr ps)))
                             (and (member dep-str (cadr ps)) #t)
                             (plp (cddr ps))))))
               (lp (cdr xs)))))))

(def (sexp-file-build-exe-count (path : :string))
  (let ((cnt 0))
    (def (walk x)
      (when (pair? x)
        (if (%keyword-named? (car x) "exe")
          (set! cnt (fx+ cnt 1))
          (begin (walk (car x)) (walk (cdr x))))))
    (for-each walk (read-file-sexps path))
    cnt))

;; Pure in-process DFS post-order topological closure of `Server` library modules
;; derived directly from declarative `server/*/build.ss` Yuanxu specs (zero subprocesses,
;; zero hardcoded module lists).
(def (sexp-resolve-server-lib-order)
  (let ((roots   '())
        (visited (make-hash-table))
        (order   '())
        (pkg-pfx ":tao3k/kontinuum/"))
    (def (strip-ss s)
      (if (str-has-suffix? s ".ss") (substring s 0 (fx- (string-length s) 3)) s))
    (def (collect-spec! subdir expr)
      (cond
       ((string? expr)
        (set! roots (cons (string-append "server/" subdir "/" expr) roots)))
       ((and (pair? expr) (memq (car expr) '(quote quasiquote)) (pair? (cdr expr)))
        (collect-spec! subdir (cadr expr)))
       ((and (pair? expr) (%keyword-named? (car expr) "gxc") (pair? (cdr expr)) (string? (cadr expr)))
        (set! roots (cons (string-append "server/" subdir "/" (cadr expr)) roots)))
       ((and (pair? expr) (%keyword-named? (car expr) "exe")) #f)
       ((pair? expr)
        (for-each (lambda (x) (collect-spec! subdir x)) expr))))
    (def (walk-build! subdir form)
      (when (pair? form)
        (if (and (%keyword-named? (car form) "spec") (pair? (cdr form)))
          (collect-spec! subdir (cadr form))
          (begin (walk-build! subdir (car form)) (walk-build! subdir (cdr form))))))
    (for-each
      (lambda (bf)
        (when (str-has-suffix? bf "/build.ss")
          (let* ((rest (substring bf 7 (fx- (string-length bf) 9))))
            (for-each (lambda (f) (walk-build! rest f)) (read-file-sexps bf)))))
      (list-sort string<? (list-files-recursive "server" "build.ss")))
    (def (file-local-deps src)
      (let ((deps '())
            (sdir (path-directory src)))
        (def (rec! d)
          (cond
           ((symbol? d)
            (let ((txt (symbol->string d)))
              (when (str-has-prefix? txt pkg-pfx)
                (set! deps (cons (strip-ss (substring txt (string-length pkg-pfx) (string-length txt))) deps)))))
           ((string? d)
            (let ((cand (string-append sdir "/" (strip-ss d) ".ss")))
              (when (file-exists? cand)
                (let* ((norm (path-normalize cand))
                       (cwd  (let ((c (path-normalize (current-directory))))
                               (if (str-has-suffix? c "/") c (string-append c "/")))))
                  (when (str-has-prefix? norm cwd)
                    (set! deps (cons (strip-ss (substring norm (string-length cwd) (string-length norm))) deps)))))))
           ((pair? d) (for-each rec! d))))
        (for-each (lambda (f)
                    (when (and (pair? f) (eq? (car f) 'import))
                      (for-each rec! (cdr f))))
                  (read-file-sexps src))
        (reverse deps)))
    (def (visit! m)
      (unless (hash-get visited m)
        (let ((src (string-append m ".ss")))
          (when (file-exists? src)
            (hash-put! visited m #t)
            (for-each visit! (file-local-deps src))
            (set! order (cons m order))))))
    (for-each visit! (reverse roots))
    (reverse order)))

;;; =========================================================================
;;; 3. Filesystem, List, JSON, Shell & Loopback HTTP Helpers
;;; =========================================================================

(def (count-file-lines (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (if (eof-object? (read-line p)) n (lp (fx+ n 1)))))))

(def (list-dir-files (dir : :string) (suffix : :string))
  (if (not (file-exists? dir))
    '()
    (let lp ((ents (directory-files dir)) (acc '()))
      (if (null? ents)
        acc
        (let* ((nm (car ents))
               (p  (string-append dir "/" nm)))
          (if (and (not (str-has-prefix? nm "."))
                   (not (eq? (file-type p) 'directory))
                   (str-has-suffix? nm suffix))
            (lp (cdr ents) (cons p acc))
            (lp (cdr ents) acc)))))))

(def (list-files-recursive (dir : :string) (suffix : :string))
  (if (not (file-exists? dir))
    '()
    (let lp ((ents (directory-files dir)) (acc '()))
      (if (null? ents)
        acc
        (let* ((nm (car ents))
               (p  (string-append dir "/" nm)))
          (cond
           ((str-has-prefix? nm ".")
            (lp (cdr ents) acc))
           ((eq? (file-type p) 'directory)
            (lp (cdr ents) (append (list-files-recursive p suffix) acc)))
           ((str-has-suffix? nm suffix)
            (lp (cdr ents) (cons p acc)))
           (else (lp (cdr ents) acc))))))))

;; Exact upstream standard-encoding/math filename allowlist (ADR-0154 `cabc3137`, ADR-0178 `afe08b19`).
;; Keeps `exec_digits` fail-closed (`0`) against any new phase/version digit in executable `.ss` paths.
;; Empty as of Wave-11 (`c4-diamond-salvage.ss` converged into `Std.Algorithms` `+diamond-suffix-salvage`).
(def +upstream-encoding-ss-allowlist+
  '())

;; Pure in-process modularity, layering & zero-digit hygiene audit (zero `/bin/sh` forks,
;; comment-invariant S-exp AST import & `build.ss` `(exe: ...)` checks).
(def (audit-repo-modularity-hygiene)
  (let* ((prof-ss   (list-files-recursive "profiles" ".ss"))
         (rt-ss     (list-files-recursive "runtime" ".ss"))
         (res-ss    (list-files-recursive "runtime/residency" ".ss"))
         (srv-ss    (list-files-recursive "server" ".ss"))
         (exec-ss   (append (list-files-recursive "compiler" ".ss")
                            (list-dir-files "csrc" ".ss")
                            (list-files-recursive "kernel" ".ss")
                            (list-files-recursive "models" ".ss")
                            prof-ss
                            (list-files-recursive "reasoning" ".ss")
                            rt-ss
                            (list-files-recursive "scenarios" ".ss")
                            srv-ss))
         (m-jsons   (list-files-recursive "runtime/residency/manifests" ".json"))
         (p-jsons   (list-files-recursive "profiles" ".json"))
         (all-jsons (append m-jsons p-jsons))
         (cnt-if    (lambda (pred xs)
                      (let lp ((ys xs) (n 0))
                        (if (null? ys) n (lp (cdr ys) (if (pred (car ys)) (fx+ n 1) n))))))
         (prof-rt   (cnt-if (lambda (f)
                              (or (sexp-file-imports-prefix? f ":tao3k/kontinuum/runtime")
                                  (sexp-file-imports-prefix? f ":tao3k/kontinuum/server")))
                            prof-ss))
         (rt-srv    (cnt-if (lambda (f)
                              (sexp-file-imports-prefix? f ":tao3k/kontinuum/server"))
                            rt-ss))
         (exe-slots (let lp ((xs (list-files-recursive "server" "build.ss")) (n 0))
                      (if (null? xs) n
                        (lp (cdr xs)
                            (if (str-has-suffix? (car xs) "/build.ss")
                              (fx+ n (sexp-file-build-exe-count (car xs)))
                              n)))))
         (max-res   (if (null? res-ss) 0 (apply max (map count-file-lines res-ss))))
         (max-srv   (if (null? srv-ss) 0 (apply max (map count-file-lines srv-ss)))))
    (hash ("prof_imp_rt" prof-rt)
          ("rt_srv" rt-srv)
          ("exec_digits" (cnt-if (lambda (f)
                                   (and (has-ascii-digit? f)
                                        (not (member f +upstream-encoding-ss-allowlist+))))
                                 exec-ss))
          ("exec_digits_raw" (cnt-if has-ascii-digit? exec-ss))
          ("json_digits" (cnt-if has-ascii-digit? all-jsons))
          ("manifest_json_digits" (cnt-if has-ascii-digit? m-jsons))
          ("manifest_disk_jsons" (length m-jsons))
          ("on_disk_jsons" (length all-jsons))
          ("top_srv_ss" (length (list-dir-files "server" ".ss")))
          ("top_bin" (if (file-exists? "bin") 1 0))
          ("exe_slots" exe-slots)
          ("max_residency_loc" max-res)
          ("max_server_loc" max-srv))))

(def (list-index-of pred xs)
  (let lp ((ys xs) (i 0))
    (cond
     ((null? ys) #f)
     ((pred (car ys)) i)
     (else (lp (cdr ys) (fx+ i 1))))))

(def (route-index-of routes (target-path : :string))
  (list-index-of (lambda (r) (string=? (hash-get r "prefix") target-path)) routes))

(def (thunk-raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (run-shell-trimmed (cmd : :string))
  (let* ((full (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
         (p    (open-process (list path: "/bin/sh"
                                   arguments: (list "-c" full)
                                   stdin-redirection: #f
                                   stdout-redirection: #t
                                   stderr-redirection: #f)))
         (out  (read-line p #f)))
    (process-status p)
    (close-port p)
    (str-trim-ws (if (string? out) out ""))))

(def (parse-json-object (s : :string))
  (string->json s +json-read-opts+))

(def (read-json-file (path : :string))
  (parse-json-object (read-file-text path)))

(def (read-all-port-bytes port)
  (let ((buf (make-u8vector 4096))
        (out (open-output-u8vector)))
    (let lp ()
      (let ((n (read-subu8vector buf 0 4096 port)))
        (when (and (fixnum? n) (fx> n 0))
          (write-subu8vector buf 0 n out)
          (lp))))
    (get-output-u8vector out)))

(def (read-all-port-text port)
  (bytes->string (read-all-port-bytes port)))

(def (http-loopback-roundtrip port method target (body "") (bearer #f))
  (let* ((bbytes   (string->bytes body))
         (auth-hdr (if (string? bearer)
                     (string-append "Authorization: Bearer " bearer "\r\n")
                     ""))
         (req-str  (string-append
                     method " " target " HTTP/1.1\r\n"
                     "Host: 127.0.0.1:" (number->string port) "\r\n"
                     auth-hdr
                     "Content-Type: application/json\r\n"
                     "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n"
                     "Connection: close\r\n\r\n"))
         (rbytes   (string->bytes req-str))
         (conn     (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) conn)
      (when (fx> (u8vector-length bbytes) 0)
        (write-subu8vector bbytes 0 (u8vector-length bbytes) conn))
      (force-output conn)
      (let* ((raw  (read-all-port-text conn))
             (sep  (str-index-of raw "\r\n\r\n" 0))
             (hdrs (if sep (substring raw 0 sep) raw))
             (resp (if sep (substring raw (fx+ sep 4) (string-length raw)) ""))
             (sp1  (str-index-of hdrs " " 0))
             (sp2  (and sp1 (str-index-of hdrs " " (fx+ sp1 1))))
             (code (cond
                    ((and sp1 sp2)
                     (or (string->number (substring hdrs (fx+ sp1 1) sp2)) 0))
                    ((and sp1 (fx<= (fx+ sp1 4) (string-length hdrs)))
                     (or (string->number (substring hdrs (fx+ sp1 1) (fx+ sp1 4))) 0))
                    (else 0))))
        (values code hdrs resp))
      (finally
        (with-catch (lambda (_e) #f) (lambda () (close-port conn)))))))

(def (http-loopback-status-body port method target (body "") (bearer #f))
  (let-values (((code _hdrs resp) (http-loopback-roundtrip port method target body bearer)))
    (values code resp)))
