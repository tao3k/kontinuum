#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official Gerbil v0.19 `:std/make` incremental build driver for True-SMP
;;; FFI modules, runtime/compiler/server libraries, and `kontinuum-serve`
;;; executable (ADR-0021 Stage 21C — zero hand-rolled incremental shell logic).

(import :std/make
        (only-in :gerbil/expander current-expander-compiling?)
        (only-in :gerbil/compiler compile-module execute-pending-compile-jobs!)
        "./check-actuator-boundary.ss")

;;; BUILD-SPEED ARCHITECTURAL GUARD (Lever E):
;;; Reject any `server/**/*.ss` or `bin/kontinuum-serve.ss` importing the
;;; umbrella `:tao3k/kontinuum/csrc/ffi` facade. Callers MUST import only the
;;; minimal domain FFI modules (`ffi-platform`, `ffi-arena`, `ffi-model-props`,
;;; `ffi-engine`, `ffi-looped`, `ffi-verify`) so editing one FFI domain never
;;; triggers a 45-module server rebuild cascade.
(def (%strip-scheme-comment (line : :string)) => :string
  (let ((n (string-length line)))
    (let lp ((i 0) (in-str? #f) (esc? #f))
      (cond
       ((>= i n) line)
       (esc? (lp (+ i 1) in-str? #f))
       ((and in-str? (char=? (string-ref line i) #\\)) (lp (+ i 1) #t #t))
       ((char=? (string-ref line i) #\") (lp (+ i 1) (not in-str?) #f))
       ((and (not in-str?) (char=? (string-ref line i) #\;)) (substring line 0 i))
       (else (lp (+ i 1) in-str? #f))))))

(def (%file-imports-umbrella-ffi? (path : :string)) => :boolean
  (let ((needle ":tao3k/kontinuum/csrc/ffi")
        (nlen   25))
    (call-with-input-file path
      (lambda (p)
        (let lp ()
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              #f
              (let* ((code (%strip-scheme-comment ln))
                     (len  (string-length code)))
                (let scan ((i 0))
                  (if (> (+ i nlen) len)
                    (lp)
                    (if (and (string=? (substring code i (+ i nlen)) needle)
                             (or (= (+ i nlen) len)
                                 (let ((ch (string-ref code (+ i nlen))))
                                   (or (char-whitespace? ch) (char=? ch #\))))))
                      #t
                      (scan (+ i 1)))))))))))))

(def (%collect-ss-files (dir : :string)) => :list
  (if (not (file-exists? dir))
    '()
    (let lp ((entries (directory-files dir)) (acc '()))
      (if (null? entries)
        (reverse acc)
        (let* ((name (car entries))
               (full (string-append dir "/" name)))
          (cond
           ((eq? (file-type full) 'directory)
            (lp (cdr entries) (append (reverse (%collect-ss-files full)) acc)))
           ((and (> (string-length name) 3)
                 (string=? (substring name (- (string-length name) 3) (string-length name)) ".ss"))
            (lp (cdr entries) (cons full acc)))
           (else (lp (cdr entries) acc))))))))

(def (assert-no-server-umbrella-ffi-imports! (srcdir : :string) (lib-mods : :list)) => :void
  (let* ((seen    (make-hash-table))
         (targets '()))
    (def (add-target! p)
      (when (and (file-exists? p) (not (hash-get seen p)))
        (hash-put! seen p #t)
        (set! targets (cons p targets))))
    (for-each add-target! (%collect-ss-files (string-append srcdir "/server")))
    (for-each (lambda (m) (add-target! (string-append srcdir "/" m ".ss"))) lib-mods)
    (add-target! (string-append srcdir "/server/http-plane/kontinuum-serve.ss"))
    (add-target! (string-append srcdir "/server/http-plane/kontinuum.ss"))
    (let ((bad (filter %file-imports-umbrella-ffi? (reverse targets))))
      (unless (null? bad)
        (error "BUILD CONTRACT VIOLATION (Lever E): server/bin and Yuanxu Server __std-make-spec MUST NOT import umbrella :tao3k/kontinuum/csrc/ffi — import minimal domain FFI modules (ffi-platform / ffi-arena / ffi-model-props / ffi-engine / ffi-looped / ffi-verify) instead"
               bad))))
  (void))

;;; SCHEME / C-ACTUATOR ARCHITECTURAL BOUNDARY GUARD (Quint INV-15):
;;; Prevents Graph-Tree staging, DAG validation, greedy commit path walks, self-draft loops,
;;; or hardcoded model-family branches from leaking into C/ObjC hardware actuators.
;; Build-time Scheme/C boundary & zero-legacy Metal shader gate lives in `./check-actuator-boundary.ss`.

(def +ffi-modules+
  '("compiler/abi/spec-tables"
    "csrc/ffi-syntax"
    "csrc/ffi-platform"
    "csrc/ffi-arena"
    "csrc/ffi-shm"
    "csrc/ffi-emmu"
    "csrc/ffi-idwr-emmu"
    "csrc/ffi-mtl-graph"
    "csrc/ffi-superwave"
    "csrc/ffi-vpt-megawave"
    "csrc/ffi-tiered-pyramid-ring"
    "csrc/ffi-convergence-zerospill-wave"
    "csrc/ffi-unified-end-to-end-wave"
    "csrc/ffi-graded-sparse-serving"
    "csrc/ffi-ctx-governed-wave"
    "csrc/ffi-escape-residency-wave"
    "csrc/ffi-resumable-silicon-bank"
    "csrc/ffi-streaming-silicon-fabric"
    "csrc/ffi-durable-streaming-checkpoint"
    "csrc/ffi-graceful-drain-checkpoint"
    "csrc/ffi-observability-quota-drain"
    "csrc/ffi-audit-chain-policy-reload"
    "csrc/ffi-distributed-protocol-bridge"
    "csrc/ffi-distributed-handoff-mesh"
    "csrc/ffi-cluster-quorum-failover"
    "csrc/ffi-federated-quorum-reconciler"
    "csrc/ffi-topology-governor"
    "csrc/ffi-model-props"
    "csrc/ffi-engine"
    "csrc/ffi-looped"
    "csrc/ffi-verify"
    "csrc/ffi"))

;;; INCREMENTAL DIRTY-CLOSURE PRE-FILTER (Lever E):
;;; `:std/make` calls `(import/mx file)` serially on every module in `buildspec`
;;; even when 0–2 modules changed, spending 45+ seconds expanding 115 untouched
;;; `.ss` files on every incremental invocation. Computing the exact transitive
;;; dirty closure from lightweight `(import ...)`/`(include ...)` header reads
;;; and on-disk `.ssi`/`.bundle-obj/*.o`/`libgerbil-bundle.o1` timestamps cuts
;;; no-op builds from ~46s to < 0.5s and narrow FFI/server edits from ~95s to
;;; < 10s, while still delegating every dirty module + bundle link to official
;;; `:std/make`. Set `KONTINUUM_BUILD_FULL_SCAN=1` to bypass and scan all specs.
(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def (%str-suffix? (sfx : :string) (s : :string)) => :boolean
  (let ((sl (string-length sfx))
        (n  (string-length s)))
    (and (>= n sl)
         (string=? (substring s (- n sl) n) sfx))))

(def (%file-mtime (p : :string))
  (and (file-exists? p)
       (time->seconds (file-info-last-modification-time (file-info p)))))

(def (%strip-ss-ext (s : :string)) => :string
  (if (%str-suffix? ".ss" s)
    (substring s 0 (- (string-length s) 3))
    s))

(def (%normalize-local-dep (ref : :string) (src-dir : :string) (norm-srcdir : :string))
  (let* ((full (with-catch (lambda (_) #f)
                 (lambda () (path-normalize (path-expand ref src-dir)))))
         (pfx  (if (%str-suffix? "/" norm-srcdir)
                 norm-srcdir
                 (string-append norm-srcdir "/"))))
    (and full
         (%str-prefix? pfx full)
         (%strip-ss-ext (substring full (string-length pfx) (string-length full))))))

(def +module-deps-memo+ (make-hash-table))

(def (%read-module-deps (src-path : :string) (norm-srcdir : :string))
  ;; Returns (values local-mods external-mods include-files parse-ok?)
  (let ((hit (hash-get +module-deps-memo+ src-path)))
    (if hit
      (values (vector-ref hit 0) (vector-ref hit 1) (vector-ref hit 2) (vector-ref hit 3))
      (let ((local-mods '())
            (ext-mods   '())
            (includes   '())
            (src-dir    (path-directory src-path))
            (pkg-pfx    ":tao3k/kontinuum/"))
        (def (record-import! datum)
          (cond
           ((symbol? datum)
            (let ((txt (symbol->string datum)))
              (cond
               ((%str-prefix? pkg-pfx txt)
                (set! local-mods (cons (%strip-ss-ext (substring txt (string-length pkg-pfx) (string-length txt)))
                                       local-mods)))
               ((or (%str-prefix? "./" txt) (%str-prefix? "../" txt))
                (let ((loc (%normalize-local-dep txt src-dir norm-srcdir)))
                  (when loc
                    (set! local-mods (cons loc local-mods)))))
               ((and (> (string-length txt) 1)
                     (char=? (string-ref txt 0) #\:))
                (set! ext-mods (cons (substring txt 1 (string-length txt)) ext-mods))))))
           ((string? datum)
            (let ((loc (%normalize-local-dep datum src-dir norm-srcdir)))
              (when loc
                (set! local-mods (cons loc local-mods)))))
           ((pair? datum)
            (for-each record-import! datum))))
        (def (scan-json-proto! expr)
          (when (pair? expr)
            (if (and (eq? (car expr) 'json-proto)
                     (pair? (cdr expr))
                     (pair? (cddr expr))
                     (string? (caddr expr)))
              (set! includes (cons (path-expand (caddr expr) src-dir) includes))
              (begin
                (scan-json-proto! (car expr))
                (scan-json-proto! (cdr expr))))))
        (def (walk-form! form)
          (when (pair? form)
            (case (car form)
              ((import)
               (for-each record-import! (cdr form)))
              ((include)
               (when (and (pair? (cdr form)) (string? (cadr form)))
                 (set! includes (cons (path-expand (cadr form) src-dir) includes))))
              ((begin)
               (for-each walk-form! (cdr form)))
              ((cond-expand)
               (for-each (lambda (branch)
                           (when (pair? branch)
                             (for-each walk-form! (cdr branch))))
                         (cdr form)))
              (else
               (scan-json-proto! form)))))
        (let ((ok?
               (with-catch
                 (lambda (_) #f)
                 (lambda ()
                   (call-with-input-file src-path
                     (lambda (p)
                       (let lp ()
                         (let ((form (read p)))
                           (unless (eof-object? form)
                             (walk-form! form)
                             (lp))))))
                   #t))))
          (hash-put! +module-deps-memo+ src-path (vector local-mods ext-mods includes ok?))
          (values local-mods ext-mods includes ok?))))))

;;; YUANXU SERVER MODULE `__std-make-spec` PROJECTION:
;;; Derive the exact True-SMP server library list directly from `init.ss`'s
;;; `Server` mount via `(.get Server __std-make-spec)` — zero manual file
;;; parsing and zero manually maintained server module lists in `dev/`.
(def (%spec-entry->mod entry)
  (cond
   ((string? entry) entry)
   ((and (pair? entry) (eq? (car entry) 'gxc)
         (pair? (cdr entry)) (string? (cadr entry)))
    (cadr entry))
   (else #f)))

(def (%query-yuanxu-server-spec (norm-srcdir : :string)) => :list
  (let ((init-path (path-expand "init.ss" norm-srcdir)))
    (eval `(begin
             (import (only-in :clan/poo/object .get)
                     (only-in ,init-path Server))
             (.get Server __std-make-spec)))))

(def (%latest-server-build-mtime (norm-srcdir : :string))
  (let* ((sdir (path-expand "server" norm-srcdir))
         (init-t (or (%file-mtime (path-expand "init.ss" norm-srcdir)) 0)))
    (let lp ((ents (if (file-exists? sdir) (directory-files sdir) '())) (best init-t))
      (if (null? ents)
        best
        (let* ((p (path-expand "build.ss" (path-expand (car ents) sdir)))
               (t (or (%file-mtime p) 0)))
          (lp (cdr ents) (if (> t best) t best)))))))

(def (%find-yuanxu-exe-mod (norm-srcdir : :string) (libdir : :string) (bin-name : :string)) => :string
  (let lp ((xs (%read-cached-server-roots norm-srcdir libdir)))
    (if (null? xs)
      (error "Yuanxu Server __std-make-spec missing declared exe: slot" bin-name)
      (let ((e (car xs)))
        (if (and (pair? e) (eq? (car e) 'exe:) (pair? (cdr e)) (string? (cadr e))
                 (let ((bt (memq bin: (cddr e))))
                   (and bt (pair? (cdr bt)) (equal? (cadr bt) bin-name))))
          (cadr e)
          (lp (cdr xs)))))))

(def (%read-cached-server-roots (norm-srcdir : :string) (libdir : :string)) => :list
  (let* ((cache-path (path-expand ".yuanxu-server-roots.cache" libdir))
         (cache-t    (%file-mtime cache-path))
         (spec-t     (%latest-server-build-mtime norm-srcdir)))
    (or (and cache-t (>= cache-t spec-t)
             (with-catch (lambda (_) #f)
               (lambda ()
                 (let ((v (call-with-input-file cache-path read)))
                   (and (list? v) (pair? v) v)))))
        (let ((spec (%query-yuanxu-server-spec norm-srcdir)))
          (create-directory* libdir)
          (call-with-output-file (list path: cache-path truncate: #t)
            (lambda (p) (write spec p) (newline p)))
          spec))))

(def (%prune-stale-kernel-codegen-artifacts! (libdir : :string) (keep-mods : :list)) => :void
  (let ((keep (make-hash-table))
        (kdir (string-append libdir "/tao3k/kontinuum/kernel/tile-pipeline"))
        (bdir (string-append libdir "/.bundle-obj/tao3k/kontinuum/kernel/tile-pipeline")))
    (for-each (lambda (m)
                (when (%str-prefix? "kernel/tile-pipeline/" m)
                  (hash-put! keep (substring m 21 (string-length m)) #t)))
              keep-mods)
    (def (stem-of fname)
      (let ((n (string-length fname)))
        (let lp ((i 0))
          (cond
           ((>= i n) fname)
           ((or (char=? (string-ref fname i) #\.)
                (char=? (string-ref fname i) #\~))
            (substring fname 0 i))
           (else (lp (+ i 1)))))))
    (for-each
      (lambda (d)
        (when (and (file-exists? d) (eq? (file-type d) 'directory))
          (for-each
            (lambda (f)
              (let ((st (stem-of f)))
                (when (and (> (string-length st) 0) (not (hash-get keep st)))
                  (with-catch void (lambda () (delete-file (string-append d "/" f)))))))
            (directory-files d))))
      (list kdir bdir)))
  (void))

(def (%resolve-server-lib-modules (srcdir : :string) (libdir : :string) (full-scan? : :boolean)) => :list
  (let* ((ffi-set     (let ((h (make-hash-table)))
                        (for-each (lambda (m) (hash-put! h m #t)) +ffi-modules+)
                        h))
         (norm-srcdir (path-normalize (path-expand srcdir)))
         (mods
          (if full-scan?
            ;; Authoritative full Yuanxu expander-projected spec for the `Server` mount.
            (let ((seen (make-hash-table))
                  (out  '()))
              (for-each
                (lambda (entry)
                  (let ((m (%spec-entry->mod entry)))
                    (when (and m (not (hash-get ffi-set m)) (not (hash-get seen m)))
                      (hash-put! seen m #t)
                      (set! out (cons m out)))))
                (%query-yuanxu-server-spec norm-srcdir))
              (reverse out))
            ;; Fast incremental projection from cached Yuanxu `(.get Server __std-make-spec)`.
            (let* ((leaf-spec (%read-cached-server-roots norm-srcdir libdir))
                   (roots     (filter-map %spec-entry->mod leaf-spec))
                   (visited   (make-hash-table))
                   (order     '()))
              (def (visit! m)
                (unless (or (hash-get visited m) (hash-get ffi-set m))
                  (let ((src (string-append norm-srcdir "/" m ".ss")))
                    (when (file-exists? src)
                      (hash-put! visited m #t)
                      (let-values (((loc-deps _ext _incs _ok?) (%read-module-deps src norm-srcdir)))
                        (for-each visit! (reverse loc-deps)))
                      (set! order (cons m order))))))
              (for-each visit! roots)
              (reverse order)))))
    (let ((codegen-leaks
           (filter (lambda (m) (%str-prefix? "kernel/tile-pipeline/shader-bundle" m)) mods)))
      (unless (null? codegen-leaks)
        (error "BUILD CONTRACT VIOLATION (Lever E): Yuanxu Server __std-make-spec closure MUST NOT pull in build-time shader-bundle codegen modules"
               codegen-leaks)))
    mods))

(def (%latest-compiled-object-mtime (base : :string))
  (let lp ((n 1) (last-p #f))
    (let ((cand (string-append base ".o" (number->string n))))
      (if (file-exists? cand)
        (lp (+ n 1) cand)
        (and last-p (%file-mtime last-p))))))

(def (%module-outputs-status (mod : :string) (libdir : :string) (bundle-t : :t))
  ;; Returns 'ready | 'bundle-stale | 'dirty
  (let* ((ssi-dir   (path-directory (string-append libdir "/tao3k/kontinuum/" mod ".ssi")))
         (stem      (let ((slash (let lp ((i (- (string-length mod) 1)))
                                   (cond ((< i 0) -1)
                                         ((char=? (string-ref mod i) #\/) i)
                                         (else (lp (- i 1)))))))
                      (if (< slash 0) mod (substring mod (+ slash 1) (string-length mod)))))
         (phase-pfx (string-append stem "~"))
         (stage-dir (path-directory (string-append libdir "/.bundle-obj/tao3k/kontinuum/" mod ".o"))))
    (if (not (file-exists? ssi-dir))
      'dirty
      (let ((entries (directory-files ssi-dir))
            (need-bundle? #f))
        (let lp ((rest entries))
          (if (null? rest)
            (if need-bundle? 'bundle-stale 'ready)
            (let ((name (car rest)))
              (if (and (%str-prefix? phase-pfx name)
                       (%str-suffix? ".scm" name))
                (let* ((scm-path (string-append ssi-dir "/" name))
                       (scm-t    (%file-mtime scm-path))
                       (base     (substring name 0 (- (string-length name) 4)))
                       (stage-o  (string-append stage-dir "/" base ".o"))
                       (stage-t  (%file-mtime stage-o))
                       (disk-t   (%latest-compiled-object-mtime (string-append ssi-dir "/" base))))
                  (cond
                   ((and scm-t disk-t (>= disk-t scm-t))
                    ;; Fresh per-module disk `.oN` override takes runtime precedence over bundle.
                    (lp (cdr rest)))
                   ((and scm-t stage-t (>= stage-t scm-t))
                    ;; Served from `libgerbil-bundle.o1`: bundle must exist and be >= stage-t.
                    (when (or (not bundle-t) (> stage-t bundle-t))
                      (set! need-bundle? #t))
                    (lp (cdr rest)))
                   (else 'dirty)))
                (lp (cdr rest))))))))))

(def (%external-ssi-newer? (ext : :string) (load-dirs : :list) (ssi-t : :real)) => :boolean
  (let lp ((dirs load-dirs))
    (if (null? dirs)
      #f
      (let* ((cand (string-append (car dirs) "/" ext ".ssi"))
             (mt   (%file-mtime cand)))
        (if mt
          (> mt ssi-t)
          (lp (cdr dirs)))))))

(def (%compute-dirty-modules (mods : :list) (srcdir : :string) (libdir : :string))
  ;; Returns (values dirty-table bundle-needs-link? max-ssi-t)
  (let* ((norm-srcdir (path-normalize (path-expand srcdir)))
         (bundle-path (string-append libdir "/libgerbil-bundle.o1"))
         (bundle-t    (%file-mtime bundle-path))
         (load-dirs   (let ((lp (getenv "GERBIL_LOADPATH" "")))
                        (filter (lambda (d) (and (> (string-length d) 0) (file-exists? d)))
                                (string-split lp #\:))))
         (mod-set     (make-hash-table))
         (deps-tbl    (make-hash-table))
         (ssi-t-tbl   (make-hash-table))
         (dirty       (make-hash-table))
         (bundle-stale? (not bundle-t))
         (max-ssi-t   0.0))
    (for-each (lambda (m) (hash-put! mod-set m #t)) mods)
    ;; Pass 1: local mtime, outputs completeness, includes, and external `.ssi` checks.
    (for-each
      (lambda (m)
        (let* ((src   (string-append norm-srcdir "/" m ".ss"))
               (ssi   (string-append libdir "/tao3k/kontinuum/" m ".ssi"))
               (src-t (%file-mtime src))
               (ssi-t (%file-mtime ssi))
               (ost   (if ssi-t (%module-outputs-status m libdir bundle-t) 'dirty)))
          (when ssi-t
            (hash-put! ssi-t-tbl m ssi-t)
            (when (> ssi-t max-ssi-t)
              (set! max-ssi-t ssi-t)))
          (when (eq? ost 'bundle-stale)
            (set! bundle-stale? #t))
          (let-values (((loc-deps ext-deps incs ok?) (%read-module-deps src norm-srcdir)))
            (hash-put! deps-tbl m loc-deps)
            (when (or (not ok?)
                      (not src-t)
                      (not ssi-t)
                      (> src-t ssi-t)
                      (eq? ost 'dirty)
                      (ormap (lambda (inc)
                               (let ((it (%file-mtime inc)))
                                 (or (not it) (> it ssi-t))))
                             incs)
                      (ormap (lambda (ext) (%external-ssi-newer? ext load-dirs ssi-t))
                             ext-deps))
              (hash-put! dirty m #t)))))
      mods)
    ;; Pass 2: fixed-point forward propagation through the local dependency DAG.
    (let propagate ()
      (let ((changed? #f))
        (for-each
          (lambda (m)
            (unless (hash-get dirty m)
              (let ((m-t (hash-get ssi-t-tbl m)))
                (for-each
                  (lambda (d)
                    (unless (hash-get dirty m)
                      (cond
                       ((hash-get dirty d)
                        (hash-put! dirty m #t)
                        (set! changed? #t))
                       ((hash-get mod-set d)
                        (let ((d-t (hash-get ssi-t-tbl d)))
                          (when (or (not d-t) (not m-t) (> d-t m-t))
                            (hash-put! dirty m #t)
                            (set! changed? #t))))
                       (else
                        ;; Local module outside `mods` (e.g. auxiliary `.ss` imported directly)
                        (let ((ds-t (%file-mtime (string-append norm-srcdir "/" d ".ss"))))
                          (when (and ds-t (or (not m-t) (> ds-t m-t)))
                            (hash-put! dirty m #t)
                            (set! changed? #t)))))))
                  (or (hash-get deps-tbl m) '())))))
          mods)
        (when changed? (propagate))))
    (values dirty bundle-stale? max-ssi-t)))

(def (%is-disk-override-o-file? (name : :string)) => :boolean
  (let ((n (string-length name)))
    (let lp ((i (- n 1)) (saw-digit? #f))
      (cond
       ((< i 1) #f)
       ((char-numeric? (string-ref name i)) (lp (- i 1) #t))
       ((and saw-digit?
             (char=? (string-ref name i) #\o)
             (char=? (string-ref name (- i 1)) #\.))
        #t)
       (else #f)))))

;; Remove per-module disk `.oN` overrides for tracked `mods` so a full bundle
;; link (`libgerbil-bundle.o1`) never mixes stale `.oN` files with a newer bundle.
;; Returns the number of override objects deleted.
(def (%prune-disk-override-objects! (libdir : :string) (mods : :list)) => :fixnum
  (let ((removed 0)
        (seen    (make-hash-table)))
    (for-each
      (lambda (m)
        (let* ((ssi-path (path-expand (string-append m ".ssi")
                                      (path-expand "tao3k/kontinuum" libdir)))
               (dir      (path-directory ssi-path))
               (stem     (path-strip-directory m))
               (slen     (string-length stem)))
          (when (and (file-exists? dir) (eq? (file-type dir) 'directory))
            (for-each
              (lambda (f)
                (let ((flen (string-length f)))
                  (when (and (>= flen (+ slen 3))
                             (string=? (substring f 0 slen) stem)
                             (let ((ch (string-ref f slen)))
                               (or (char=? ch #\.) (char=? ch #\~)))
                             (%is-disk-override-o-file? f))
                    (let ((full (path-expand f dir)))
                      (unless (hash-get seen full)
                        (hash-put! seen full #t)
                        (with-catch void
                          (lambda ()
                            (delete-file full)
                            (set! removed (+ removed 1)))))))))
              (directory-files dir)))))
      mods)
    removed))

(def (%compile-disk-overrides! (dirty-ffi : :list) (dirty-libs : :list)
                               (srcdir : :string) (libdir : :string)
                               (cc-opts : :string) (ld-opts : :string)
                               (optimize? : :boolean) (debug : :t)
                               (verbose? : :boolean) (parallel? : :boolean))
  ;; Fast inner-loop dev path (Lever E): compile 1..16 dirty modules directly to
  ;; per-module `.o1`/`.oN` disk overrides alongside `libgerbil-bundle.o1`,
  ;; avoiding the 35-90s monolithic 50MB shared-bundle relink on every small edit.
  ;; Gerbil-SMP's runtime loader automatically serves newer disk `.oN` images
  ;; ahead of `libgerbil-bundle.o1`; `just build-serve` (or KONTINUUM_BUILD_REBUNDLE=1)
  ;; cleans overrides and relinks `libgerbil-bundle.o1` for production/E2E.
  (parameterize ((current-directory srcdir)
                 (current-expander-compiling? #t))
    (add-load-path! srcdir)
    (let ((compile-one
           (lambda (m extra-gsc)
             (displayln "... compile " m)
             ;; Invalidate any stale `.bundle-obj` for `m` so a subsequent rebundle
             ;; never links an older `.o` ahead of the updated disk override!
             (let* ((bdir (path-expand (string-append ".bundle-obj/tao3k/kontinuum/" (path-directory m)) libdir))
                    (stem (path-strip-directory m))
                    (slen (string-length stem)))
               (when (and (file-exists? bdir) (eq? (file-type bdir) 'directory))
                 (for-each
                   (lambda (f)
                     (let ((flen (string-length f)))
                       (when (and (>= flen (+ slen 1))
                                  (string=? (substring f 0 slen) stem)
                                  (let ((ch (string-ref f slen)))
                                    (or (char=? ch #\.) (char=? ch #\~))))
                         (with-catch void (lambda () (delete-file (string-append bdir "/" f)))))))
                   (directory-files bdir))))
             (let ((srcpath (path-expand (string-append m ".ss") srcdir)))
               (compile-module
                srcpath
                [invoke-gsc: #t
                 target: 'C
                 keep-scm: #f
                 output-dir: libdir
                 optimize: optimize?
                 debug: debug
                 generate-ssxi: #t
                 verbose: verbose?
                 parallel: parallel?
                 gsc-options: extra-gsc])))))
      (for-each (lambda (m) (compile-one m `("-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
                dirty-ffi)
      (for-each (lambda (m) (compile-one m `("-cc-options" ,cc-opts)))
                dirty-libs))
    (when parallel?
      (execute-pending-compile-jobs!))))

(def (main . args)
  (let* ((mode        (cond
                        ((and (pair? args) (string=? (car args) "--ffi-only"))  'ffi)
                        ((and (pair? args) (string=? (car args) "--libs-only")) 'libs)
                        (else 'serve)))
         ;; BUILD CONTRACT: Full `exe:` builds (`mode == 'serve`) MUST keep
         ;; `parallelize: #t` (separate parallel `.c -> .o` compilation via
         ;; `compile-executable-module/separate`). Setting
         ;; `KONTINUUM_BUILD_PARALLEL=0` on `exe:` falls back to a monolithic
         ;; single-file `gsc -exe` C compile that stalls for 5+ minutes.
         ;; To diagnose link/compile failures, use `KONTINUUM_BUILD_DEBUG=1` or
         ;; `KONTINUUM_BUILD_VERBOSE=1` (or `just build-serve-debug`), which
         ;; keeps parallel compilation enabled while surfacing full diagnostics.
         (parallel?   (not (equal? (getenv "KONTINUUM_BUILD_PARALLEL" "1") "0")))
         (debug?      (equal? (getenv "KONTINUUM_BUILD_DEBUG" "0") "1"))
         (verbose?    (or debug? (equal? (getenv "KONTINUUM_BUILD_VERBOSE" "0") "1")))
         (full-scan?  (equal? (getenv "KONTINUUM_BUILD_FULL_SCAN" "0") "1"))
         (_           (when (and (eq? mode 'serve) (not parallel?))
                        (error "BUILD CONTRACT VIOLATION: KONTINUUM_BUILD_PARALLEL=0 is forbidden for exe builds (`kontinuum-serve`) because serial monolithic `gsc -exe` stalls for 5+ minutes. Use `KONTINUUM_BUILD_DEBUG=1` or `just build-serve-debug` to inspect linker/compiler steps while keeping parallel separate-object compilation enabled.")))
         (srcdir      (or (getenv "KONTINUUM_SRCDIR" #f) "."))
         (libdir      (or (getenv "KONTINUUM_SMP_LIBDIR" #f) ".gerbil/smp-lib"))
         (server-mods (if (eq? mode 'ffi)
                        '()
                        (%resolve-server-lib-modules srcdir libdir full-scan?)))
         (_guard      (unless (eq? mode 'ffi)
                        (assert-no-server-umbrella-ffi-imports! srcdir server-mods)
                        (assert-pure-scheme-control-plane-boundary! srcdir)
                        (%prune-stale-kernel-codegen-artifacts! libdir server-mods)))
         (bindir      (or (getenv "KONTINUUM_BINDIR" #f) ".gerbil/bin"))
         (deps-file   (or (getenv "KONTINUUM_SMP_BUILD_DEPS" #f)
                          (string-append libdir "/smp-serve-build-deps")))
         (runtime-dir (or (getenv "KONTINUUM_NATIVE_RUNTIME_DIR" #f) ".gerbil/runtime"))
         (cc-opts     (string-append "-I" srcdir "/csrc/include -D___SINGLE_HOST_LIMIT=512"))
         (ld-opts     (string-append "-L" runtime-dir " -lkontinuum_substrate"))
         ;; Emit -rpath once on the final executable only (never on library .ldd files,
         ;; and omit GERBIL_HOME/lib since gxc#gerbil-rpath already injects it — avoids
         ;; Apple ld64 `duplicate -rpath` warnings).
         (exe-ld-opts (string-append "-L" runtime-dir " -lkontinuum_substrate -Wl,-rpath," runtime-dir))
         (mk-ffi      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
         (mk-mod      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
         (exe-mod     (if (eq? mode 'ffi)
                        "server/http-plane/kontinuum"
                        (%find-yuanxu-exe-mod srcdir libdir "kontinuum")))
         (exe-spec    `(exe: ,exe-mod
                             bin: "kontinuum"
                             "-cc-options" ,cc-opts
                             "-ld-options" ,exe-ld-opts))
         (all-mods    (if (eq? mode 'ffi)
                        +ffi-modules+
                        (append +ffi-modules+ server-mods)))
         (full-spec   (case mode
                        ((ffi)  (map mk-ffi +ffi-modules+))
                        ((libs) (append (map mk-ffi +ffi-modules+)
                                        (map mk-mod server-mods)))
                        (else   (append (map mk-ffi +ffi-modules+)
                                        (map mk-mod server-mods)
                                        (list exe-spec))))))
    (if full-scan?
      (make full-spec
            srcdir: srcdir
            libdir: libdir
            bindir: bindir
            build-deps: deps-file
            optimize: (not debug?)
            debug: (if debug? 'src #f)
            verbose: verbose?
            parallelize: parallel?)
      (let* ((rebundle? (equal? (getenv "KONTINUUM_BUILD_REBUNDLE" "0") "1"))
             (_pre-prune
              (when (and (not (eq? mode 'ffi)) (or rebundle? (eq? mode 'serve)))
                (let ((n (%prune-disk-override-objects! libdir all-mods)))
                  (when (> n 0)
                    (displayln "[build-smp-serve] pruned " n " stale disk .oN override(s) before rebundle"))))))
      (let-values (((dirty raw-bundle-stale? max-ssi-t) (%compute-dirty-modules all-mods srcdir libdir)))
        (let* ((bundle-stale? (and (not (eq? mode 'ffi)) raw-bundle-stale?))
               (dirty-ffi   (filter (lambda (m) (hash-get dirty m)) +ffi-modules+))
               (dirty-libs  (if (eq? mode 'ffi)
                              '()
                              (filter (lambda (m) (hash-get dirty m)) server-mods)))
               (dirty-count (+ (length dirty-ffi) (length dirty-libs)))
               (bundle-ok?  (and (not bundle-stale?)
                                 (file-exists? (string-append libdir "/libgerbil-bundle.o1"))))
               (exe-stale?  (and (eq? mode 'serve)
                                 (let* ((bin-t    (%file-mtime (string-append bindir "/kontinuum")))
                                        (entry-t  (%file-mtime (string-append srcdir "/" exe-mod ".ss")))
                                        (bundle-t (%file-mtime (string-append libdir "/libgerbil-bundle.o1"))))
                                   (or (> dirty-count 0)
                                       bundle-stale?
                                       (not bin-t)
                                       (> max-ssi-t bin-t)
                                       (and entry-t (> entry-t bin-t))
                                       (and bundle-t (> bundle-t bin-t))))))
               (target-spec (append (map mk-ffi dirty-ffi)
                                    (map mk-mod dirty-libs)
                                    (if exe-stale? (list exe-spec) '()))))
          (cond
           ((and (= dirty-count 0) (not bundle-stale?) (not exe-stale?))
            (displayln "[build-smp-serve] up-to-date (0/" (length all-mods) " modules dirty)"))
           ((and (= dirty-count 0) bundle-stale? (not exe-stale?))
            (displayln "[build-smp-serve] relinking shared bundle (0/" (length all-mods) " modules dirty)")
            (build-directory-bundle! libdir))
           ((and (eq? mode 'libs)
                 bundle-ok?
                 (not rebundle?)
                 (<= dirty-count 16))
            (let* ((dev-o0? (equal? (getenv "KONTINUUM_BUILD_DEV_O0" "0") "1"))
                   (dev-cc  (if dev-o0? (string-append "-O0 " cc-opts) cc-opts)))
              (displayln "[build-smp-serve] fast disk-override incremental build: "
                         dirty-count "/" (length all-mods) " modules (skipping 50MB bundle relink"
                         (if dev-o0? ", -O0 dev" "") ")")
              (%compile-disk-overrides! dirty-ffi dirty-libs srcdir libdir
                                        dev-cc ld-opts (and (not debug?) (not dev-o0?))
                                        (if debug? 'src #f) verbose? parallel?)))
           (else
            ;; When falling through to a full bundle relink (e.g. > 16 dirty modules),
            ;; prune any leftover disk `.oN` overrides first and recompute the dirty closure
            ;; so every previously overridden module is cleanly folded into `libgerbil-bundle.o1`.
            (let* ((pruned (if (not (eq? mode 'ffi))
                             (%prune-disk-override-objects! libdir all-mods)
                             0))
                   (eff-spec
                    (if (> pruned 0)
                      (begin
                        (displayln "[build-smp-serve] pruned " pruned " disk .oN override(s) for clean rebundle")
                        (let-values (((d2 _bs2 _mt2) (%compute-dirty-modules all-mods srcdir libdir)))
                          (append (map mk-ffi (filter (lambda (m) (hash-get d2 m)) +ffi-modules+))
                                  (map mk-mod (if (eq? mode 'ffi) '() (filter (lambda (m) (hash-get d2 m)) server-mods)))
                                  (if exe-stale? (list exe-spec) '()))))
                      target-spec)))
              (for-each
                (lambda (entry)
                  (when (and (pair? entry) (pair? (cdr entry)) (string? (cadr entry))
                             (memq (car entry) '(gxc: gsc:)))
                    (let* ((m     (cadr entry))
                           (src   (string-append srcdir "/" m ".ss"))
                           (ssi   (string-append libdir "/tao3k/kontinuum/" m ".ssi"))
                           (ssi-t (%file-mtime ssi)))
                      (when ssi-t
                        (let-values (((_ld _ed incs _ok?) (%read-module-deps src (path-normalize srcdir))))
                          (when (ormap (lambda (inc)
                                         (let ((it (%file-mtime inc)))
                                           (or (not it) (> it ssi-t))))
                                       incs)
                            (with-catch void (lambda () (delete-file ssi)))))))))
                eff-spec)
              (displayln "[build-smp-serve] incremental dirty set: "
                         (length eff-spec) "/" (length all-mods) " targets"
                         (if exe-stale? " (incl. kontinuum exe)" ""))
              (make eff-spec
                    srcdir: srcdir
                    libdir: libdir
                    bindir: bindir
                    build-deps: deps-file
                    optimize: (not debug?)
                    debug: (if debug? 'src #f)
                    verbose: verbose?
                    parallelize: parallel?))))))))))
