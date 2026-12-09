#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Warning-free True-SMP `:std/make` driver for upstream `gerbil-poo`.
;;; Avoids `gerbil-poo/build.ss`'s hardcoded `-O2` + unbounded/10000
;;; `___SINGLE_HOST_LIMIT`, which causes GCC 16 to blow `max-gcse-memory`
;;; on 6k-23k basic-block single-host functions (`[-Wdisabled-optimization]`).

(import :std/make)

(def +poo-modules+
  '("brace"
    "support/base" "support/index" "support/debug" "support/io" "support/json"
    "support/list" "support/option" "support/rationaldict" "support/repr"
    "support/syntax" "support/object-syntax" "support/testing"
    "graph/closure" "graph/cyclic-publication" "support/cli" "debug"
    "number/finite-field"
    "recursive/evaluation" "recursive/cache" "recursive/handling"
    "fun" "io"
    "types/validation-rebinding" "types/value-diagnostics"
    "types/class-validation" "types/function-signature"
    "mop/prototype" "object/read-projection"
    "mop/clos/class-declaration-ir" "mop/clos/classes"
    "mop/clos/declaration-ir" "mop/clos/declaration-ir-core"
    "mop/clos/dispatch" "mop/clos/evolution" "mop/clos/funcs"
    "mop/clos/generic-evolution" "mop/clos/generic-syntax"
    "mop/clos/instance-state" "mop/clos/lambda-list" "mop/clos/lifecycle"
    "mop/clos/load-form" "mop/clos/method-bundle-syntax"
    "mop/clos/method-combination" "mop/clos/method-combination-declaration-ir"
    "mop/clos/model" "mop/clos/profile" "mop/clos/objects"
    "mop/clos/reflection" "mop/clos/syntax" "mop/clos/types" "mop"
    "types/parameters" "types/syntax" "types/relation" "types/prototype-types"
    "mop/methods/combination" "mop/methods/dispatch" "mop/methods/extension"
    "mop/declarative-metadata" "types/validation" "types/variant-validation"
    "types/optional-validation" "types/object-contract"
    "recursive/validation" "recursive/topology" "recursive/staging"
    "recursive/publication" "recursive/approvals" "recursive/coordination"
    "mop/generic-family" "mop/contract-family"
    "graph/computation" "graph/schedule"
    "graph/component/revision" "graph/component/publication" "graph/component/joint"
    "mop/generalized-prototype" "graph/construction" "graph/staged-publication"
    "number" "object/prototype-map" "object/slot-layout" "object/read-route"
    "object/slot-observation" "object/state" "mop/meta-prototype"
    "object/declaration" "recursive/declaration" "mop/methods/declaration"
    "mop/generalized-declaration" "mop/lens-laws"
    "mop/generalized-closure" "mop/focused-closure"
    "graph/feedback/closure" "graph/feedback/cache" "graph/feedback/builder"
    "graph/scc" "graph/feedback" "object/reflection" "object"
    "number/polynomial" "mop/prototype-composition"
    "table/rationaldict" "table" "trie" "type"))

(def (mk-poo-spec m)
  (let ((cc (cond-expand (darwin "-O1 -D___SINGLE_HOST_LIMIT=512 -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization")
                         (else   "-O1 -D___SINGLE_HOST_LIMIT=512")))
        (ld (cond-expand (darwin '("-ld-options" "-Wl,-no_compact_unwind")) (else '()))))
    (cond
     ((or (string=? m "io") (string=? m "object/slot-layout"))
      `(gxc: ,m "-cc-options" ,cc ,@ld ,@(include-gambit-sharp)))
     ((string=? m "number/finite-field")
      (cond-expand
       (darwin `(gxc: ,m "-cc-options" ,cc "-ld-options" "-Wl,-undefined,dynamic_lookup -Wl,-no_compact_unwind"))
       (else `(gxc: ,m "-cc-options" ,cc))))
     (else
      `(gxc: ,m "-cc-options" ,cc ,@ld)))))

(def (main srcdir libdir)
  (let* ((existing (filter (lambda (m) (file-exists? (string-append srcdir "/" m ".ss")))
                           +poo-modules+))
         (spec (map mk-poo-spec existing)))
    (make spec
          srcdir: srcdir
          libdir: libdir
          optimize: #t
          parallelize: #t)))
