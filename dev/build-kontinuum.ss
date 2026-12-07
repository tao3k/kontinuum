#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal Yuanxu `.get` build driver for the `kontinuum` unified CLI/Gateway
;;; binary (IDWR + native `:std/control` Delimited-Continuation Control Plane).
;;;
;;; Reads module & `(exe: "cli" bin: "kontinuum")` targets directly from
;;; `init.ss`'s `Server` mount:
;;;   - `(.get Server idwr-mesh __std-make-spec)`
;;;   - `(.get Server delimited-control __std-make-spec)`
;;; Zero hand-rolled dirty-closure scanners, zero `.oN` override hacks,
;;; zero hardcoded server module lists, zero `bin/` entrypoints, zero env-var overrides.

(import :std/make)

(def (%append-map f lst)
  (let lp ((xs lst) (acc '()))
    (if (null? xs) acc (lp (cdr xs) (append acc (f (car xs)))))))

(def +idwr-base-ffi+
  '("csrc/ffi-syntax"
    "csrc/ffi-idwr-emmu"
    "csrc/ffi-mtl-graph"))

(def +idwr-base-libs+
  '("profiles/inference/json-proto-codec"
    "profiles/inference/openjev-compact"
    "runtime/residency/serving-manifest-verify"
    "runtime/residency/serving-manifest-index"
    "runtime/residency/serving-manifest-proto"
    "models/mtl-graph/dsl"
    "models/mtl-graph/json-proto"
    "models/mtl-graph/contract"
    "models/mtl-graph/compiler"
    "models/qwen/module"
    "models/gemma/module"
    "models/mtl-graph/registry"
    "server/actor-protocol/idwr-inline-router"
    "server/actor-protocol/idwr-engine-mesh"
    "server/actor-protocol/idwr-sparse-pager"
    "server/actor-protocol/idwr-markov-moe-mesh"))

(def (%qualify-row (subdir : :string) entry (cc-opts : :string) (exe-ld-opts : :string) (libs-only? : :boolean))
  (let ((qual (lambda (m) (string-append "server/" subdir "/" m))))
    (cond
     ((string? entry)
      (list `(gxc: ,(qual entry) "-cc-options" ,cc-opts)))
     ((and (pair? entry) (eq? (car entry) 'gxc:) (pair? (cdr entry)) (string? (cadr entry)))
      (list `(gxc: ,(qual (cadr entry)) "-cc-options" ,cc-opts ,@(cddr entry))))
     ((and (pair? entry) (eq? (car entry) 'exe:) (pair? (cdr entry)) (string? (cadr entry)))
      (if libs-only?
        '()
        (list `(exe: ,(qual (cadr entry))
                     ,@(cddr entry)
                     "-cc-options" ,cc-opts
                     "-ld-options" ,exe-ld-opts))))
     (else '()))))

(def (%query-yuanxu-module-specs (srcdir : :string)) => :list
  (let ((init-path (path-expand "init.ss" (path-normalize (path-expand srcdir)))))
    (eval `(begin
             (import (only-in :clan/poo/object .get)
                     (only-in ,init-path Server))
             (list (cons "idwr-mesh"         (.get Server idwr-mesh __std-make-spec))
                   (cons "delimited-control" (.get Server delimited-control __std-make-spec)))))))

(def (%assemble-build-spec (srcdir : :string) (runtime-dir : :string)
                           (mod-specs : :list) (libs-only? : :boolean)) => :list
  (let* ((cc-opts     (string-append "-I" srcdir "/csrc/include -D___SINGLE_HOST_LIMIT=512"))
         (ld-opts     (string-append "-L" runtime-dir " -lkontinuum_substrate"))
         (exe-ld-opts (string-append "-L" runtime-dir " -lkontinuum_substrate -Wl,-rpath," runtime-dir))
         (ffi-rows    (map (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts "-ld-options" ,ld-opts))
                           +idwr-base-ffi+))
         (base-rows   (map (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts))
                           +idwr-base-libs+))
         (mod-rows    (%append-map
                        (lambda (pair)
                          (let ((subdir (car pair))
                                (rows   (cdr pair)))
                            (%append-map
                              (lambda (r) (%qualify-row subdir r cc-opts exe-ld-opts libs-only?))
                              rows)))
                        mod-specs)))
    (append ffi-rows base-rows mod-rows)))

(def (main . args)
  (let ((srcdir      ".")
        (libdir      ".gerbil/smp-lib")
        (bindir      ".gerbil/bin")
        (runtime-dir ".gerbil/runtime")
        (libs-only?  #f)
        (spec-only?  #f)
        (spec-file   #f)
        (debug?      #f)
        (verbose?    #f))
    (let lp ((rest args))
      (when (pair? rest)
        (let ((a (car rest)))
          (cond
           ((string=? a "--libs-only")  (set! libs-only? #t) (lp (cdr rest)))
           ((string=? a "--spec-only")  (set! spec-only? #t) (lp (cdr rest)))
           ((string=? a "--debug")      (set! debug? #t)     (lp (cdr rest)))
           ((string=? a "--verbose")    (set! verbose? #t)   (lp (cdr rest)))
           ((and (string=? a "--srcdir")      (pair? (cdr rest))) (set! srcdir (cadr rest))      (lp (cddr rest)))
           ((and (string=? a "--libdir")      (pair? (cdr rest))) (set! libdir (cadr rest))      (lp (cddr rest)))
           ((and (string=? a "--bindir")      (pair? (cdr rest))) (set! bindir (cadr rest))      (lp (cddr rest)))
           ((and (string=? a "--runtime-dir") (pair? (cdr rest))) (set! runtime-dir (cadr rest)) (lp (cddr rest)))
           ((and (string=? a "--spec-file")   (pair? (cdr rest))) (set! spec-file (cadr rest))   (lp (cddr rest)))
           (else (error "Unknown option for dev/build-kontinuum.ss" a))))))
    (let* ((mod-specs (if spec-file
                        (call-with-input-file spec-file read)
                        (%query-yuanxu-module-specs srcdir)))
           (full-spec (%assemble-build-spec srcdir runtime-dir mod-specs libs-only?)))
      (if spec-only?
        (begin (write mod-specs) (newline))
        (begin
          (create-directory* libdir)
          (create-directory* bindir)
          (make full-spec
                srcdir: srcdir
                libdir: libdir
                bindir: bindir
                build-deps: (string-append libdir "/kontinuum-build-deps")
                optimize: (not debug?)
                debug: (if debug? 'src #f)
                verbose: verbose?
                parallelize: #t))))))
