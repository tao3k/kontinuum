;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Scheme S-Expression (`.ss`) & JSON (`.json`) Fixture Loader and
;;; Zero-Restart Dynamic Config Overlay Sync (`std/testing/scenario-suite-fixture.ss`).
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, native S-expression
;;; `read`/`pretty-print` for `interface.ss` and `.ss` schemas.
;;; Synchronized with:
;;;   - `docs/20-29-contributing/21.01-declarative-machine-and-json-proto-profiles.org`
;;;   - `docs/40-49-specs/44.01-dynamic-config-poo-profiles-and-boot-plan.org`

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/format
        :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/type element?)
        "scenario-suite-contract.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-mtime-s host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-directory-files host-storage-file-exists? host-storage-file-info host-storage-file-type host-storage-path-expand host-storage-read-file-string host-storage-rename-file host-storage-set-mtime-s!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get host-process-current-pid))

(export
  %ls-json-opts
  %hget
  %hpath
  %strip-trailing-slash
  %atomic-write-proc!
  %atomic-write-string!
  %atomic-write-sexp!
  %atomic-write-advancing-mtime!
  %snapshot-config-dir
  %normalize-dynamic-config-domains
  %compose-interface-sexp
  scenario-known-config-domain?
  scenario-fixture-relpath-safe?
  ScenarioSuiteFixtureContract.
  scenario-suite-fixture-sealed?
  scaffold-scenario-fixture-suite!
  load-scenario-fixture-suite
  scenario-suite-fixture-fault-count
  reset-scenario-suite-fixture-fault-count!)

(def *scenario-suite-fixture-fault-count* (make-atomic-fxbox 0))

(def (scenario-suite-fixture-fault-count) => :fixnum
  (atomic-fxbox-ref *scenario-suite-fixture-fault-count* (memory-order acquire)))

(def (reset-scenario-suite-fixture-fault-count!) => :void
  (atomic-fxbox-set! *scenario-suite-fixture-fault-count* 0 (memory-order release))
  (void))

(def (%scenario-suite-fixture-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *scenario-suite-fixture-fault-count* 1 (memory-order relaxed))
  #f)

(def +known-config-domains-lut+
  (hash ("serving"   #t)
        ("scheduler" #t)
        ("decode"    #t)
        ("memory"    #t)
        ("routing"   #t)
        ("telemetry" #t)))

(def (scenario-known-config-domain? name) => :boolean
  (and (string? name) (hash-key? +known-config-domains-lut+ name)))

(def (scenario-fixture-relpath-safe? rel) => :boolean
  (and (string? rel)
       (let ((n (string-length rel)))
         (and (fx> n 0)
              (not (char=? (string-ref rel 0) #\/))
              (not (char=? (string-ref rel 0) #\\))
              (let lp ((i 0) (seg-start 0)) => :boolean
                (if (fx> i n)
                  #t
                  (let ((at-end? (fx= i n))
                        (ch (if (fx< i n) (string-ref rel i) #\/)))
                    (cond
                     ((and (not at-end?) (or (char=? ch #\nul) (char=? ch #\\)))
                      #f)
                     ((or at-end? (char=? ch #\/))
                      (let ((seg-len (fx- i seg-start)))
                        (if (and (fx= seg-len 2)
                                 (char=? (string-ref rel seg-start) #\.)
                                 (char=? (string-ref rel (fx+ seg-start 1)) #\.))
                          #f
                          (lp (fx+ i 1) (fx+ i 1)))))
                     (else (lp (fx+ i 1) seg-start))))))))))

(def (%list-ref-safe xs (idx : :fixnum))
  (let lp ((cur xs) (i 0))
    (cond
     ((not (pair? cur)) (values #f #f))
     ((fx= i idx) (values #t (car cur)))
     (else (lp (cdr cur) (fx+ i 1))))))

(def %ls-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%hget h k (default #f))
  (if (and (hash-table? h) (hash-key? h k))
    (hash-get h k)
    default))

(def (%hpath h keys)
  (let lp ((cur h) (ks keys))
    (cond
      ((null? ks) cur)
      ((and (hash-table? cur) (string? (car ks)))
       (if (hash-key? cur (car ks)) (lp (hash-get cur (car ks)) (cdr ks)) #f))
      ((and (list? cur) (fixnum? (car ks)) (fx>= (car ks) 0))
       (let-values (((ok? val) (%list-ref-safe cur (car ks))))
         (if ok? (lp val (cdr ks)) #f)))
      (else #f))))

(def (%strip-trailing-slash url)
  (let lp ((n (string-length url)))
    (if (and (fx> n 1) (char=? (string-ref url (fx- n 1)) #\/))
      (lp (fx- n 1))
      (if (fx= n (string-length url)) url (substring url 0 n)))))

(def (%file-mtime-sec path)
  (if (host-storage-file-exists? path)
    (host-file-info-mtime-s (host-storage-file-info path #t))
    -1.0))

(def (%atomic-write-proc! path writer)
  (let ((tmp (format "%a.tmp.%a" path (host-process-current-pid))))
    (host-storage-call-with-output-file
      (list path: tmp create: 'maybe truncate: #t)
      (lambda (p) (writer p) (force-output p)))
    (host-storage-rename-file tmp path)
    path))

(def (%atomic-write-string! path content)
  (%atomic-write-proc! path (lambda (p) (display content p))))

(def (%atomic-write-sexp! path form)
  (%atomic-write-proc! path (lambda (p) (pretty-print form p))))

;; Guarantee strictly advancing mtime when updating watched `interface.ss` / JSON overlays
;; even on filesystems with coarse 1-second timestamp granularity, via Tier-1
;; `HostStorageCap.` (`host-storage-set-mtime-s!`, zero polling sleep, hermetic-safe).
(def (%atomic-write-advancing-mtime! path writer)
  (let ((prev (%file-mtime-sec path)))
    (%atomic-write-proc! path writer)
    (when (and (>= prev 0.0) (<= (%file-mtime-sec path) prev))
      (host-storage-set-mtime-s! path (+ (max prev (host-clock-now-s)) 1.0)))
    path))

;; -------------------------------------------------------------------------
;; 1. Native Scheme S-Expression `interface.ss` Composition (`REQ-DLTS-2`)
;; -------------------------------------------------------------------------

(def (%normalize-dynamic-config-domains cfg-ht)
  (if (not (hash-table? cfg-ht))
    '()
    (let* ((ks (hash-keys cfg-ht))
           (has-dom? (ormap (lambda (k)
                              (and (scenario-known-config-domain? k)
                                   (hash-table? (hash-get cfg-ht k))))
                            ks)))
      (if has-dom?
        (let lp ((rs ks) (acc '()))
          (if (null? rs)
            (reverse acc)
            (let* ((k (car rs))
                   (v (hash-get cfg-ht k)))
              (if (and (string? k) (hash-table? v))
                (lp (cdr rs) (cons (cons k v) acc))
                (lp (cdr rs) acc)))))
        (list (cons "serving" cfg-ht))))))

(def (%compose-interface-sexp base-sexp dom-file-pairs)
  (let* ((base-entries (if (and (pair? base-sexp) (eq? (car base-sexp) 'config-interface))
                         (cdr base-sexp)
                         '()))
         (case-entries (map (lambda (p)
                              `(domain ,(string->symbol (car p))
                                       (case ,(format "./%a" (cdr p)))))
                            dom-file-pairs)))
    `(config-interface ,@base-entries ,@case-entries)))

(def (%snapshot-config-dir config-dir)
  (if (and (string? config-dir) (host-storage-file-exists? config-dir))
    (let ((ifile (host-storage-path-expand "interface.ss" config-dir)))
      (if (host-storage-file-exists? ifile)
        (let ((form (with-catch %scenario-suite-fixture-record-fault-false! (lambda () (host-storage-call-with-input-file ifile read)))))
          (cons #t form))
        (cons #f #f)))
    (cons #f #f)))

;; -------------------------------------------------------------------------
;; 2. Dual Native Scheme (`.ss`) & JSON (`.json`) Fixture Directory Loader (`REQ-DLTS-3`)
;; -------------------------------------------------------------------------

(def (%sym-key->str k)
  (let* ((raw (if (symbol? k) (symbol->string k) (format "%a" k)))
         (n   (string-length raw))
         (out (make-string n)))
    (let lp ((i 0))
      (if (fx>= i n)
        out
        (let ((ch (string-ref raw i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))))

(def (%sexp-val->datum v)
  (cond
    ((hash-table? v) v)
    ((or (boolean? v) (number? v) (string? v)) v)
    ((symbol? v) (symbol->string v))
    ((null? v) '())
    ((and (pair? v) (eq? (car v) 'obj))
     (%sexp-clauses->hash (cdr v)))
    ((and (pair? v) (eq? (car v) 'list))
     (map %sexp-val->datum (cdr v)))
    ((and (pair? v) (pair? (car v))
          (andmap (lambda (e) (and (pair? e) (or (symbol? (car e)) (string? (car e))))) v))
     (%sexp-clauses->hash v))
    ((list? v) (map %sexp-val->datum v))
    (else v)))

(def (%sexp-clauses->hash clauses)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (cl)
        (when (and (pair? cl) (or (symbol? (car cl)) (string? (car cl))))
          (let ((k   (if (string? (car cl)) (car cl) (%sym-key->str (car cl))))
                (rhs (cdr cl)))
            (hash-put! ht k
              (cond
                ((null? rhs) #t)
                ((null? (cdr rhs)) (%sexp-val->datum (car rhs)))
                (else (map %sexp-val->datum rhs)))))))
      clauses)
    ht))

(def (%read-fixture-doc path)
  (unless (host-storage-file-exists? path)
    (error "live fixture schema file not found" path))
  (cond
    ((or (string-suffix? ".ss" path) (string-suffix? ".scm" path))
     (let ((form (host-storage-call-with-input-file path read)))
       (cond
         ((and (pair? form) (memq (car form) '(live-suite test-case dynamic-config)))
          (let* ((rest (cdr form))
                 (has-id? (and (pair? rest) (string? (car rest))))
                 (ht (%sexp-clauses->hash (if has-id? (cdr rest) rest))))
            (when has-id?
              (hash-put! ht (if (eq? (car form) 'live-suite) "suite_id" "id") (car rest)))
            ht))
         ((pair? form) (%sexp-clauses->hash form))
         (else (error "invalid Scheme fixture document" path form)))))
    (else
     (let ((datum (string->json (host-storage-read-file-string path) %ls-json-opts)))
       (unless (hash-table? datum)
         (error "live fixture JSON root must be an object" path))
       datum))))

(def (%parse-assertion-datum a)
  (unless (hash-table? a)
    (error "live assertion spec must be an object" a))
  (let* ((kind-s (or (%hget a "kind") (%hget a "type") ""))
         (kind   (if (and (string? kind-s) (fx> (string-length kind-s) 0))
                   (string->symbol kind-s)
                   (error "assertion missing kind" a)))
         (path   (%hget a "path" #f))
         (exp    (%hget a "expected" #f))
         (ctr    (let ((v (or (%hget a "contrast" #f) (%hget a "contrast_hypothesis" #f))))
                   (and (string? v) (fx> (string-length v) 0) v)))
         (minv   (let ((v (%hget a "min" #f))) (and (real? v) (exact->inexact v))))
         (maxv   (let ((v (or (%hget a "max" #f) (%hget a "min_margin" #f))))
                   (and (real? v) (exact->inexact v))))
         (desc   (or (%hget a "description")
                     (if (list? path) (format "%a %a" kind-s (json->string path)) kind-s))))
    (unless (element? AssertionKindSymbol kind)
      (error "unsupported live assertion kind" kind))
    (make-scenario-assertion-spec kind path exp ctr minv maxv desc)))

(def (%parse-case-datum datum default-model fallback-id)
  (let* ((cid      (or (%hget datum "id") (%hget datum "case_id") fallback-id))
         (title    (or (%hget datum "title") (%hget datum "name") cid))
         (obj      (or (%hget datum "objective") (%hget datum "description") title))
         (model    (or (%hget datum "model") default-model))
         (ep-str   (or (%hget datum "endpoint") "/v1/chat/completions"))
         (ep-sym   (assert-admitted-scenario-route! ep-str))
         (stream?  (eq? (%hget datum "stream") #t))
         (prompt   (%hget datum "prompt" #f))
         (sysp     (%hget datum "system_prompt" #f))
         (msgs-raw (%hget datum "messages" #f))
         (msgs     (cond ((list? msgs-raw) msgs-raw) ((hash-table? msgs-raw) (list msgs-raw)) (else #f)))
         (conv-id  (let ((v (%hget datum "conversation_id" #f)))
                     (and (string? v) (fx> (string-length v) 0) v)))
         (dreq     (%hget datum "decision_request" #f))
         (fupd-raw (%hget datum "fact_updates" #f))
         (fupd     (cond ((list? fupd-raw) fupd-raw) ((hash-table? fupd-raw) (list fupd-raw)) (else #f)))
         (dcfg     (%hget datum "dynamic_config" #f))
         (extra    (%hget datum "extra_payload" #f))
         (raw-as   (let ((a (%hget datum "assertions")))
                     (cond ((list? a) a) ((hash-table? a) (list a)) (else '()))))
         (asserts  (map %parse-assertion-datum raw-as))
         (tags     (let ((ts (%hget datum "tags")))
                     (cond ((list? ts) ts) ((string? ts) (list ts)) (else '())))))
    (make-scenario-case-spec cid title obj model ep-sym stream?
                         prompt sysp msgs conv-id dreq fupd dcfg extra asserts tags)))

(def (%list-sorted-case-files dir)
  (if (not (and (host-storage-file-exists? dir) (eq? (host-storage-file-type dir) 'directory)))
    '()
    (list-sort string<?
               (filter (lambda (f)
                         (or (string-suffix? ".ss" f)
                             (string-suffix? ".scm" f)
                             (string-suffix? ".json" f)))
                       (host-storage-directory-files dir)))))

;; Dynamically load a fixture suite folder from disk (`suite.ss` or `suite.json`,
;; `dynamic-config.json`, and ordered `cases/*.{ss,json}`) with ZERO caching across runs.
(def (load-scenario-fixture-suite (fixture-dir : :string))
  (let* ((fdir       (%strip-trailing-slash fixture-dir))
         (ss-path    (host-storage-path-expand "suite.ss" fdir))
         (js-path    (host-storage-path-expand "suite.json" fdir))
         (suite-path (if (host-storage-file-exists? ss-path) ss-path js-path))
         (sdoc       (%read-fixture-doc suite-path))
         (sid        (or (%hget sdoc "suite_id") (%hget sdoc "id") (path-strip-directory fdir)))
         (title      (or (%hget sdoc "title") sid))
         (desc       (or (%hget sdoc "description") ""))
         (tmodel     (or (host-env-get "KONTINUUM_TEST_MODEL" #f)
                         (%hget sdoc "model")
                         (%hget sdoc "target_model")
                         "openjev-4b"))
         (proto-s    (or (%hget sdoc "protocol") "openai"))
         (dcfg-rel   (or (%hget sdoc "dynamic_config_file") "dynamic-config.json"))
         (_dcfg-ok   (unless (scenario-fixture-relpath-safe? dcfg-rel)
                       (error "unsafe fixture dynamic_config_file relative path" dcfg-rel)))
         (dcfg-path  (let ((p (host-storage-path-expand dcfg-rel fdir))) (and (host-storage-file-exists? p) p)))
         (dcfg       (cond
                       ((hash-table? (%hget sdoc "dynamic_config")) (%hget sdoc "dynamic_config"))
                       (dcfg-path (%read-fixture-doc dcfg-path))
                       (else #f)))
         (raw-cases  (%hget sdoc "cases"))
         (cases
           (cond
             ((and (list? raw-cases) (pair? raw-cases))
              (let lp ((xs raw-cases) (idx 1) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let* ((item (car xs))
                         (fbid (format "Test%a" idx))
                         (doc  (cond
                                 ((string? item)
                                  (unless (scenario-fixture-relpath-safe? item)
                                    (error "unsafe fixture case relative path" item))
                                  (%read-fixture-doc (host-storage-path-expand item fdir)))
                                 ((hash-table? item) item)
                                 (else (error "invalid suite case entry" item)))))
                    (lp (cdr xs) (fx+ idx 1)
                        (cons (%parse-case-datum doc tmodel fbid) acc))))))
             (else
              (let* ((cdir  (host-storage-path-expand "cases" fdir))
                     (files (%list-sorted-case-files cdir)))
                (let lp ((fs files) (idx 1) (acc '()))
                  (if (null? fs)
                    (reverse acc)
                    (let ((doc (%read-fixture-doc (host-storage-path-expand (car fs) cdir))))
                      (lp (cdr fs) (fx+ idx 1)
                          (cons (%parse-case-datum doc tmodel (format "Test%a" idx)) acc))))))))))
    (make-scenario-suite-manifest sid title desc tmodel (string->symbol proto-s)
                              fdir dcfg-path dcfg cases)))

;; Scaffold a new declarative fixture suite folder on disk (`suite.ss` or `suite.json`,
;; `dynamic-config.json`, `cases/test-*.{ss,json}`).
(def (scaffold-scenario-fixture-suite! (fixture-dir : :string)
                                   suite-doc
                                   dynamic-config-doc
                                   case-file-alist)
  (let ((cdir (host-storage-path-expand "cases" fixture-dir)))
    (host-storage-create-directory* cdir)
    (when (hash-table? dynamic-config-doc)
      (%atomic-write-string! (host-storage-path-expand "dynamic-config.json" fixture-dir)
                             (json->string dynamic-config-doc)))
    (for-each
      (lambda (p)
        (unless (scenario-fixture-relpath-safe? (car p))
          (error "unsafe scaffold case relative path" (car p)))
        (let ((fpath (host-storage-path-expand (car p) cdir))
              (val   (cdr p)))
          (if (pair? val)
            (%atomic-write-sexp! fpath val)
            (%atomic-write-string! fpath (json->string val)))))
      case-file-alist)
    (if (pair? suite-doc)
      (%atomic-write-sexp! (host-storage-path-expand "suite.ss" fixture-dir) suite-doc)
      (%atomic-write-string! (host-storage-path-expand "suite.json" fixture-dir) (json->string suite-doc)))
    fixture-dir))

;; Eagerly sealed POO contract facade (`p8` multicore safe, zero lazy init race).
(.def (ScenarioSuiteFixtureContract. self)
  contract-version:      'scenario-suite-fixture-contract
  known-domain-count:    6
  fail-closed-relpath?:  #t
  atomic-write-rename?:  #t
  zero-ffi?:             #t)

(force-object ScenarioSuiteFixtureContract.)

(def (scenario-suite-fixture-sealed?) => :boolean
  (and (eq? (.@ ScenarioSuiteFixtureContract. contract-version) 'scenario-suite-fixture-contract)
       (fx= (.@ ScenarioSuiteFixtureContract. known-domain-count) (hash-length +known-config-domains-lut+))
       (eq? (.@ ScenarioSuiteFixtureContract. fail-closed-relpath?) #t)
       (eq? (.@ ScenarioSuiteFixtureContract. atomic-write-rename?) #t)
       (eq? (.@ ScenarioSuiteFixtureContract. zero-ffi?) #t)))
