;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/func
;;; Plane:     Models.MtlGraph (Module-Top Functional-First Shared Pure Helpers
;;;            Built on Gerbil Standard Library `:std/list/list` & `:std/iter`;
;;;            zero duplicated list/hash utilities across feature modules).

(import :std/list/list
        :std/iter)

(export
  take-up-to
  tail-up-to
  count-unique-fixnums
  all-nonneg-fixnums?
  clamp-fixnum
  clamp-flonum
  flonum->bps
  hash-get-default
  hash-put-alist!
  as-fixnum-or
  as-flonum-or)

(declare (block) (standard-bindings) (extended-bindings))

(def (take-up-to (xs : :list) (n : :fixnum)) => :list
  (let ((len (length xs)))
    (cond ((fx<= n 0) '())
          ((fx>= n len) xs)
          (else (take xs n)))))

(def (tail-up-to (xs : :list) (n : :fixnum)) => :list
  (let ((len (length xs)))
    (cond ((fx<= n 0) '())
          ((fx>= n len) xs)
          (else (take-right xs n)))))

(def (count-unique-fixnums (xs : :list)) => :fixnum
  (let ((ht (make-hash-table)))
    (for ((x (in-list xs))) (hash-put! ht x #t))
    (hash-length ht)))

(def (all-nonneg-fixnums? (xs : :list)) => :boolean
  (andmap (lambda (x) (and (fixnum? x) (fx>= x 0))) xs))

(def (clamp-fixnum (v : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (fxmax lo (fxmin hi v)))

(def (clamp-flonum v (lo : :flonum) (hi : :flonum)) => :flonum
  (flmax lo (flmin hi (exact->inexact v))))

(def (flonum->bps (v : :flonum)) => :fixnum
  (inexact->exact (round (fl* v 100.0))))

(def (hash-get-default tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (hash-put-alist! ht (kvs : :list)) => :void
  (hash-merge! ht (list->hash-table kvs))
  (void))

(def (as-fixnum-or v (fallback : :fixnum)) => :fixnum
  (if (fixnum? v) v fallback))

(def (as-flonum-or v (fallback : :flonum)) => :flonum
  (if (real? v) (exact->inexact v) fallback))
