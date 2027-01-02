;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scientific Revision-Guarded & Dual-Channel CLOS-MOP Inline-Cache Guards
;;; (`std/protocols/dispatch-guard.ss`).
;;;
;;; Provides a single, reusable, zero-allocation (`< 20 ns`) coherence guard
;;; aligning Gerbil Scheme's `:clan/poo/object` native `(object-revision gf)`
;;; and `:tao3k/kontinuum/std/protocols/objects`'s lock-free `clos-epoch-box-for`
;;; with `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment` and `RuntimeMonitor`.
;;;
;;; Any mutation via `defmethod/tracked`, raw `.defmethod`, or method removal
;;; bumps `(object-revision gf)`, immediately invalidating the guard and routing
;;; callers to full CLOS-MOP dispatch without hardcoded bypasses.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object object-revision)
        (only-in "objects.ss" clos-epoch-box-for))

(export
  (struct-out clos-dispatch-guard)
  make-clos-revision-guard
  make-clos-dual-channel-guard
  clos-dispatch-guard-coherent?
  clos-dispatch-guard-baseline-revision
  clos-dispatch-guard-live-revision)

(defstruct clos-dispatch-guard
  ((gf-obj     : :t)
   (base-rev   : :fixnum)
   (epoch-box  : :t)
   (base-epoch : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/protocols#clos-dispatch-guard)

;; Create a pure O(1) `(object-revision gf)` inline-cache guard for a CLOS generic.
(def (make-clos-revision-guard gf-obj) => clos-dispatch-guard
  (make-clos-dispatch-guard
    gf-obj
    (:- (object-revision gf-obj) :fixnum)
    #f
    0))

;; Create a dual-channel `(clos-epoch-box-for gf-sym, object-revision gf-obj)`
;; inline-cache guard detecting both `defmethod/tracked` and raw `.defmethod`.
(def (make-clos-dual-channel-guard (gf-sym : :symbol) gf-obj) => clos-dispatch-guard
  (let* ((ebox (clos-epoch-box-for gf-sym))
         (ep   (atomic-fxbox-ref ebox (memory-order acquire))))
    (make-clos-dispatch-guard
      gf-obj
      (:- (object-revision gf-obj) :fixnum)
      ebox
      ep)))

;; O(1) `< 20 ns`, `0 B/op` coherence predicate: returns `#t` iff the CLOS generic
;; retains its exact baseline revision (and tracked epoch, if dual-channel).
(def (clos-dispatch-guard-coherent? (g : clos-dispatch-guard)) => :boolean
  (let ((ebox (clos-dispatch-guard-epoch-box g)))
    (and (##fx= (object-revision (clos-dispatch-guard-gf-obj g))
                (clos-dispatch-guard-base-rev g))
         (or (not ebox)
             (##fx= (atomic-fxbox-ref (:- ebox AtomicFxBox) (memory-order acquire))
                    (clos-dispatch-guard-base-epoch g))))))

(def (clos-dispatch-guard-baseline-revision (g : clos-dispatch-guard)) => :fixnum
  (clos-dispatch-guard-base-rev g))

(def (clos-dispatch-guard-live-revision (g : clos-dispatch-guard)) => :fixnum
  (:- (object-revision (clos-dispatch-guard-gf-obj g)) :fixnum))
