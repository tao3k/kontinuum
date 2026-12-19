#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/cli/getopt
        (only-in :std/io/file read-file-string)
        (only-in :std/misc/process run-process)
        (only-in :std/string/misc string-split string-trim-eol)
        (only-in :std/build-script defbuild-script)
        (only-in :clan/poo/object .call .get)
        (only-in "./init.ss" tao3k/kontinuum.init.exports Server)
        (only-in "./csrc/build.ss" ffi-sidecar-spec attach-ffi-sidecar-flags)
        (only-in "./dev/check-actuator-boundary.ss" assert-no-server-umbrella-ffi-imports! assert-pure-scheme-control-plane-boundary!))

(def %cli
  (getopt (flag 'ffi "--ffi") (flag 'server-libs "--server-libs") (flag 'server "--server") (flag 'benchmarks "--benchmarks")
          (option 'mounts "--mounts" default: #f)
          (option 'libdir "--libdir" default: #f) (option 'bindir "--bindir" default: #f) (rest-arguments 'rest)))

(def (%parse-mounts s)
  (let lp ((xs (string-split s #\,)) (acc '()))
    (if (null? xs) (reverse acc)
      (lp (cdr xs) (if (> (string-length (car xs)) 0) (cons (string->symbol (car xs)) acc) acc)))))

(def (%mount->match? p m)
  (let* ((ms (string-downcase (symbol->string m)))
         (ml (string-length ms))
         (pl (string-length p)))
    (or (string=? p ms)
        (and (> pl ml)
             (char=? (string-ref p ml) #\/)
             (string=? (substring p 0 ml) ms)))))

(def (%spec-entry-path e)
  (cond ((string? e) e)
        ((and (pair? e) (pair? (cdr e)) (string? (cadr e))) (cadr e))
        (else #f)))

(def (%filter-spec-by-mounts spec mounts)
  (let* ((seen (make-hash-table))
         (from-spec
           (let lp ((xs spec) (acc '()))
             (if (null? xs) (reverse acc)
               (let* ((e (car xs)) (p (%spec-entry-path e)))
                 (lp (cdr xs)
                     (if (and (string? p)
                              (let mp ((ms mounts))
                                (and (pair? ms) (or (%mount->match? p (car ms)) (mp (cdr ms))))))
                       (begin (hash-put! seen p #t) (cons e acc))
                       acc))))))
         (extras
           (let lp ((ms mounts) (acc '()))
             (if (null? ms) (reverse acc)
               (let ((s (symbol->string (car ms))))
                 (lp (cdr ms)
                     (if (and (not (hash-ref seen s #f))
                              (file-exists? (string-append s ".ss")))
                       (begin (hash-put! seen s #t) (cons s acc))
                       acc)))))))
    (append from-spec extras)))

;; Keep local `gerbil build` / `gxpkg` (`compile --cas [--cas-dir DIR]`) on native
;; `:std/make` (which already enables 4-tier CAS by default AND links the single
;; `libgerbil-bundle.o1` / $O(K)$ `libgerbil-bundle-delta.o1` image with zero
;; loose `.o1` shadowing) instead of routing into legacy unbundled compiler-graph.
(def (%normalize-make-compile-args rest)
  (if (or (not (pair? rest))
          (not (equal? (car rest) "compile"))
          (member "--remote-cas" rest)
          (member "--push-cas" rest))
    (values rest #f)
    (let lp ((xs (cdr rest)) (acc '()) (cdir #f))
      (cond
       ((null? xs) (values (cons "compile" (reverse acc)) cdir))
       ((equal? (car xs) "--cas") (lp (cdr xs) acc cdir))
       ((and (equal? (car xs) "--cas-dir") (pair? (cdr xs)))
        (lp (cddr xs) acc (cadr xs)))
       (else (lp (cdr xs) (cons (car xs) acc) cdir))))))

;; Self-contained `(json-proto ...)` extra-input scanner in `build.ss`:
;; NEVER source-import `json-proto-codec` by relative file path into the build
;; process (doing so caches ~70 `tao3k/kontinuum` source modules in Gerbil's
;; expander and forces `:std/make` `prepare.ss` to mark all ~70 stale on every NO-OP).
(def (%jp-entry-mod entry)
  (cond ((string? entry) entry)
        ((and (pair? entry) (memq (car entry) '(gxc gxc:))
              (pair? (cdr entry)) (string? (cadr entry)))
         (cadr entry))
        (else #f)))

(def (%scan-json-proto-paths expr sdir acc)
  (if (not (pair? expr))
    acc
    (if (and (eq? (car expr) 'json-proto)
             (pair? (cdr expr))
             (pair? (cddr expr))
             (string? (caddr expr)))
      (let ((p (path-expand (caddr expr) sdir)))
        (if (member p acc) acc (cons p acc)))
      (%scan-json-proto-paths (cdr expr) sdir
        (%scan-json-proto-paths (car expr) sdir acc)))))

(def (%module-json-proto-files src)
  (if (not (file-exists? src))
    '()
    (let ((txt (with-catch (lambda (_) "") (lambda () (read-file-string src)))))
      (if (not (string-contains txt "json-proto"))
        '()
        (let ((sdir (path-directory src)))
          (with-catch (lambda (_) '())
            (lambda ()
              (call-with-input-string txt
                (lambda (p)
                  (let lp ((acc '()))
                    (let ((form (read p)))
                      (if (eof-object? form)
                        (reverse acc)
                        (lp (%scan-json-proto-paths form sdir acc))))))))))))))

(def (%attach-json-proto-extra-inputs spec srcdir)
  (map
    (lambda (entry)
      (let ((m (%jp-entry-mod entry)))
        (if (not m)
          entry
          (let ((jfs (%module-json-proto-files (path-expand (string-append m ".ss") srcdir))))
            (if (null? jfs)
              entry
              (let* ((rest  (if (pair? entry) (cddr entry) '()))
                     (plist (if (and (pair? rest) (pair? (car rest)) (keyword? (caar rest))) (car rest) '()))
                     (opts  (if (pair? plist) (cdr rest) rest))
                     (prev  (let ((p (memq extra-inputs: plist))) (if (and p (pair? (cdr p))) (cadr p) '())))
                     (all   (append prev jfs)))
                `(gxc: ,m (extra-inputs: ,all) ,@opts)))))))
    spec))

(def (%invalidate-stale-json-protos! spec srcdir libdir)
  (for-each
    (lambda (entry)
      (let ((m (%jp-entry-mod entry)))
        (when m
          (let* ((src (path-expand (string-append m ".ss") srcdir))
                 (ssi (path-expand (string-append "tao3k/kontinuum/" m ".ssi") libdir)))
            (when (file-exists? ssi)
              (let ((ssi-t (time->seconds (file-info-last-modification-time (file-info ssi)))))
                (when (ormap (lambda (jf)
                               (or (not (file-exists? jf))
                                   (> (time->seconds (file-info-last-modification-time (file-info jf))) ssi-t)))
                             (%module-json-proto-files src))
                  (with-catch void (lambda () (delete-file ssi))))))))))
    spec))

;; Harmonize macOS deployment target with host Darwin major version (e.g. `26.0`) for
;; BOTH `MACOSX_DEPLOYMENT_TARGET` and Nix/cc-wrapper `MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin`,
;; eliminating `ld: warning: object file (...) was built for newer macOS version (26.0) than being linked (14.0)`.
(def (%harmonize-darwin-deployment-target!)
  (when (file-exists? "/usr/bin/sw_vers")
    (with-catch void
      (lambda ()
        (let* ((cur (getenv "MACOSX_DEPLOYMENT_TARGET" #f))
               (tgt (or (and (string? cur) (> (string-length cur) 0) cur)
                        (let* ((ver   (string-trim-eol (run-process '("/usr/bin/sw_vers" "-productVersion"))))
                               (parts (string-split ver #\.)))
                          (and (pair? parts) (> (string-length (car parts)) 0)
                               (string-append (car parts) ".0"))))))
          (when tgt
            (unless (and (string? cur) (> (string-length cur) 0))
              (setenv "MACOSX_DEPLOYMENT_TARGET" tgt))
            (unless (getenv "MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin" #f)
              (setenv "MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin" tgt))))))))

(def (main . args)
  (%harmonize-darwin-deployment-target!)
  (let* ((opt  (getopt-parse %cli args))
         (raw-rest (or (hash-get opt 'rest) '()))
         (srv? (or (hash-get opt 'server-libs) (hash-get opt 'server)))
         (mstr (hash-get opt 'mounts))
         (msym (and (string? mstr) (%parse-mounts mstr)))
         (cmd  (and (pair? raw-rest) (car raw-rest)))
         (skip? (or (equal? raw-rest '("meta")) (equal? cmd "cas")))
         (spec (cond
                (skip? '("kontinuum-cas-meta"))
                ((hash-get opt 'ffi) (ffi-sidecar-spec))
                ((or srv? (pair? msym))
                 (let ((raw (.get Server __std-make-spec)))
                   (assert-no-server-umbrella-ffi-imports! raw)
                   (assert-pure-scheme-control-plane-boundary! ".")
                   (let ((sel (if (pair? msym) (%filter-spec-by-mounts raw msym) raw)))
                     (attach-ffi-sidecar-flags sel (and (hash-get opt 'server) #t)))))
                ((hash-get opt 'benchmarks) (attach-ffi-sidecar-flags (.call tao3k/kontinuum.init.exports .make-spec-for mounts: '(Benchmarks)) #f))
                (else (attach-ffi-sidecar-flags (.call tao3k/kontinuum.init.exports .make-spec-without mounts: '(Proofs Server Benchmarks YuanxuModules)) #f)))))
    (let-values (((rest cas-dir) (%normalize-make-compile-args raw-rest)))
      (when (and (or srv? (pair? msym)) (not skip?) (not (equal? rest '("spec"))))
        (if (and (pair? rest) (not (member "--no-cas" rest)))
          (set! spec (%attach-json-proto-extra-inputs spec "."))
          (%invalidate-stale-json-protos! spec "." (or (hash-get opt 'libdir) (path-expand "lib" (gerbil-path))))))
      (let ()
        ;; Omit explicit compiler-graph CAS override so `:std/build-script` runs native `:std/make`
        ;; with 4-tier CAS ON by default + `libgerbil-bundle.o1`/`delta` linking.
        (defbuild-script spec libdir: (hash-get opt 'libdir) bindir: (hash-get opt 'bindir)
          cas-dir: cas-dir max-heap-mb: 4096 optimize: #t parallelize: (not (pair? msym)))
        (apply main rest)))))
