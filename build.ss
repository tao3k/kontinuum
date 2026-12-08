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
  (getopt (flag 'ffi "--ffi") (flag 'server-libs "--server-libs") (flag 'server "--server")
          (flag 'benchmarks "--benchmarks")
          (option 'libdir "--libdir" default: #f) (option 'bindir "--bindir" default: #f) (rest-arguments 'rest)))

(def (daemon-manifest-fresh? ddir)
  (def (mtime f) (time->seconds (file-info-last-modification-time (file-info f #t))))
  (let ((ep (path-expand "daemon.endpoint" ddir)))
    (and (file-exists? ep)
         (let ((et (mtime ep)))
           (andmap (lambda (f) (or (not (file-exists? f)) (<= (mtime f) et)))
                   (cons* "build.ss" "init.ss" "csrc/build.ss" "server"
                          (map (lambda (d) (string-append "server/" d "/build.ss")) (if (file-exists? "server") (directory-files "server") '()))))))))

(def (main . args)
  (let* ((opt    (getopt-parse %cli args))
         (rest   (or (hash-get opt 'rest) '()))
         (srv?   (or (hash-get opt 'server-libs) (hash-get opt 'server)))
         (ddir   (path-expand (cond ((hash-get opt 'ffi) "daemon/ffi") ((hash-get opt 'server) "daemon/server")
                                    ((hash-get opt 'server-libs) "daemon/server-libs")
                                    ((hash-get opt 'benchmarks) "daemon/benchmarks")
                                    (else "daemon/core")) (gerbil-path)))
         (cmd    (and (pair? rest) (car rest)))
         (sub    (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
         (ep?    (file-exists? (path-expand "daemon.endpoint" ddir)))
         (fresh? (and ep? (daemon-manifest-fresh? ddir)))
         (live?  (and fresh? (equal? rest '("compile" "--cas"))
                      ((eval '(begin (import (only-in :std/make/daemon workspace-daemon-try-port)) workspace-daemon-try-port)) ddir)))
         (skip?  (or (equal? rest '("meta")) (equal? cmd "cas")
                     (and (equal? cmd "daemon") (not (member sub '(#f "start" "watch")))) (and live? #t)))
         (rest   (if (and ep? (not fresh?) (equal? cmd "compile") (not (member "--no-daemon" rest))) (append rest '("--no-daemon")) rest))
         (spec   (cond
                  (skip? (when (and srv? live?) (assert-pure-scheme-control-plane-boundary! ".")) '("kontinuum-daemon-attach"))
                  ((hash-get opt 'ffi) (ffi-sidecar-spec))
                  (srv? (let ((raw (.get Server __std-make-spec)))
                          (assert-no-server-umbrella-ffi-imports! raw)
                          (assert-pure-scheme-control-plane-boundary! ".")
                          (attach-ffi-sidecar-flags raw (and (hash-get opt 'server) #t))))
                  ((hash-get opt 'benchmarks)
                   (.call tao3k/kontinuum.init.exports .make-spec-for mounts: '(Benchmarks)))
                  (else (.call tao3k/kontinuum.init.exports .make-spec-without mounts: '(Proofs Server Benchmarks))))))
    (when (and srv? (not skip?) (not (equal? rest '("spec"))))
      (if (and (pair? rest) (or (member "--cas" rest) (member "--cas-dir" rest) (member cmd '("daemon" "watch"))))
        (set! spec ((eval '(begin (import (only-in "./profiles/inference/json-proto-codec.ss" attach-json-proto-extra-inputs)) attach-json-proto-extra-inputs)) spec "."))
        ((eval '(begin (import (only-in "./profiles/inference/json-proto-codec.ss" invalidate-stale-json-protos!)) invalidate-stale-json-protos!)) spec "." (or (hash-get opt 'libdir) (path-expand "lib" (gerbil-path))))))
    (let ()
      (defbuild-script spec libdir: (hash-get opt 'libdir) bindir: (hash-get opt 'bindir) daemon-dir: ddir max-heap-mb: 4096
        optimize: (cond-expand (darwin (and (or (hash-get opt 'ffi) srv?) #t)) (else #t)) parallelize: #t)
      (apply main rest))))
