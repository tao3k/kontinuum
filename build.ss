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
  (getopt (flag 'ffi "--ffi") (flag 'server-libs "--server-libs") (flag 'server "--server") (flag 'benchmarks "--benchmarks")
          (option 'libdir "--libdir" default: #f) (option 'bindir "--bindir" default: #f) (rest-arguments 'rest)))

(def (main . args)
  (let* ((opt  (getopt-parse %cli args))
         (rest (or (hash-get opt 'rest) '()))
         (srv? (or (hash-get opt 'server-libs) (hash-get opt 'server)))
         (cmd  (and (pair? rest) (car rest)))
         (skip? (or (equal? rest '("meta")) (equal? cmd "cas")))
         (spec (cond
                (skip? '("kontinuum-cas-meta"))
                ((hash-get opt 'ffi) (ffi-sidecar-spec))
                (srv? (let ((raw (.get Server __std-make-spec)))
                        (assert-no-server-umbrella-ffi-imports! raw)
                        (assert-pure-scheme-control-plane-boundary! ".")
                        (attach-ffi-sidecar-flags raw (and (hash-get opt 'server) #t))))
                ((hash-get opt 'benchmarks) (attach-ffi-sidecar-flags (.call tao3k/kontinuum.init.exports .make-spec-for mounts: '(Benchmarks)) #f))
                (else (attach-ffi-sidecar-flags (.call tao3k/kontinuum.init.exports .make-spec-without mounts: '(Proofs Server Benchmarks YuanxuModules)) #f)))))
    (when (and srv? (not skip?) (not (equal? rest '("spec"))))
      (if (and (pair? rest) (not (member "--no-cas" rest)))
        (set! spec ((eval '(begin (import (only-in "./profiles/inference/json-proto-codec.ss" attach-json-proto-extra-inputs)) attach-json-proto-extra-inputs)) spec "."))
        ((eval '(begin (import (only-in "./profiles/inference/json-proto-codec.ss" invalidate-stale-json-protos!)) invalidate-stale-json-protos!)) spec "." (or (hash-get opt 'libdir) (path-expand "lib" (gerbil-path))))))
    (let ()
      (defbuild-script spec libdir: (hash-get opt 'libdir) bindir: (hash-get opt 'bindir) max-heap-mb: 4096 cas: #t
        optimize: #t parallelize: #t)
      (apply main rest))))
