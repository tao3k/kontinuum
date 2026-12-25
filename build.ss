#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/cli/getopt
        (only-in :std/build-script defbuild-script)
        (only-in :clan/poo/object .call .get)
        (only-in "./init.ss" tao3k/kontinuum.init.exports Server)
        (only-in "./csrc/build.ss" ffi-sidecar-spec attach-ffi-sidecar-flags)
        (only-in "./dev/check-actuator-boundary.ss" assert-no-server-umbrella-ffi-imports! assert-pure-scheme-control-plane-boundary!))

(def %cli
  (getopt (flag 'ffi "--ffi") (flag 'server "--server") (flag 'benchmarks "--benchmarks")
          (option 'libdir "--libdir" default: #f) (option 'bindir "--bindir" default: #f) (rest-arguments 'rest)))

;; Keep local `gerbil build` / `gxpkg` (`compile --cas [--cas-dir DIR]`) on native
;; `:std/make` (4-tier CAS ON by default + single `libgerbil-bundle.o1`/`delta` linking).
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

(def (main . args)
  (let* ((opt      (getopt-parse %cli args))
         (raw-rest (or (hash-get opt 'rest) '()))
         (exe?     (and (hash-get opt 'server) #t))
         (cmd      (and (pair? raw-rest) (car raw-rest)))
         (skip?    (or (equal? raw-rest '("meta")) (equal? cmd "cas")))
         (spec     (cond
                    (skip? '("kontinuum-cas-meta"))
                    ((hash-get opt 'ffi) (ffi-sidecar-spec))
                    ((hash-get opt 'benchmarks)
                     (attach-ffi-sidecar-flags
                       (.call tao3k/kontinuum.init.exports .make-spec-for mounts: '(Benchmarks)) #f))
                    (else
                     (let ((raw (.get Server __std-make-spec)))
                       (assert-no-server-umbrella-ffi-imports! raw)
                       (assert-pure-scheme-control-plane-boundary! ".")
                       (attach-ffi-sidecar-flags raw exe?))))))
    (let-values (((rest cas-dir) (%normalize-make-compile-args raw-rest)))
      (let ()
        (defbuild-script spec libdir: (hash-get opt 'libdir) bindir: (hash-get opt 'bindir)
          cas-dir: cas-dir max-heap-mb: 4096 optimize: #t parallelize: #t)
        (apply main rest)))))
