;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/concurrency/features/topic-directory/objects.ss`.

(import :std/sync/atomic
        :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .o object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/concurrency/features/topic-directory/types
        :tao3k/kontinuum/runtime/concurrency/features/topic-directory/objects
        (prefix-in :tao3k/kontinuum/runtime/concurrency/features/topic-directory/interface td-))

(include "conformance-funflow-runner.ss")

(def %p8-shared-box (make-atomic-box '()))

(.def (RuntimeConcurrencyTopicDirectoryObjectsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-concurrency-topic-directory-objects-safety"
  source-path:          "runtime/concurrency/features/topic-directory/objects.ss"
  boundary-probe-id:    "runtime-concurrency-topic-directory-objects-safety:bounds"
  concurrency-probe-id: "runtime-concurrency-topic-directory-objects-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & canonical Yuanxu Feature Scope Contract satisfaction
    (cf-assert-true! "sealed"      (topic-directory-objects-sealed?))
    (cf-assert-true! "facade"      (object? TopicDirectoryObjectsContract.))
    (cf-assert-true! "exports-obj" (object? TopicDirectoryExports))
    (let* ((ref (.@ td-Feature refine))
           (ctr (.@ td-Feature contract))
           (scope (ref (.o))))
      (cf-assert-true! "feat-contract-ok" (element? ctr scope))
      (cf-assert-true! "feat-contract-t"  (element? TopicDirectoryFeatureContract (EnableTopicDirectory (.o)))))

    ;; 2. Fail-closed zero-alloc non-positive delta guards
    (let ((xs '(("a" . 2))))
      (let-values (((n0 added0) (cow-count-alist-inc xs "a" 0)))
        (cf-assert-true!  "inc-0-id"  (eq? n0 xs))
        (cf-assert-false! "inc-0-add" added0))
      (let-values (((nn addedn) (cow-count-alist-inc xs "b" -3)))
        (cf-assert-true!  "inc-neg-id"  (eq? nn xs))
        (cf-assert-false! "inc-neg-add" addedn))
      (let-values (((d0 rem0) (cow-count-alist-dec xs "a" 0)))
        (cf-assert-true!  "dec-0-id"  (eq? d0 xs))
        (cf-assert-false! "dec-0-rem" rem0))
      (let-values (((dm remm) (cow-count-alist-dec xs "missing" 1)))
        (cf-assert-true!  "dec-miss-id"  (eq? dm xs))
        (cf-assert-false! "dec-miss-rem" remm))
      (let-values (((rm hitm) (cow-count-alist-remove xs "missing")))
        (cf-assert-true!  "rem-miss-id"  (eq? rm xs))
        (cf-assert-false! "rem-miss-hit" hitm)))

    ;; 3. Normal COW count-alist increment, update, decrement, pruning, remove, keys
    (let-values (((xs1 add1) (cow-count-alist-inc '() "t1" 2)))
      (cf-assert-true! "inc-new" add1)
      (cf-assert-eq!   "inc-v1"  (cdr (assoc "t1" xs1)) 2)
      (let-values (((xs2 add2) (cow-count-alist-inc xs1 "t1" 3)))
        (cf-assert-false! "inc-upd" add2)
        (cf-assert-eq!    "inc-v2"  (cdr (assoc "t1" xs2)) 5)
        (let-values (((xs3 add3) (cow-count-alist-inc xs2 "t2" 1)))
          (cf-assert-true! "inc-t2" add3)
          (cf-assert-eq!   "keys-len" (length (cow-count-alist-keys xs3)) 2)
          ;; Partial decrement keeps key
          (let-values (((xs4 rem4) (cow-count-alist-dec xs3 "t1" 2)))
            (cf-assert-false! "dec-part" rem4)
            (cf-assert-eq!    "dec-val"  (cdr (assoc "t1" xs4)) 3)
            ;; Exact decrement removes key
            (let-values (((xs5 rem5) (cow-count-alist-dec xs4 "t1" 3)))
              (cf-assert-true!  "dec-gone" rem5)
              (cf-assert-false! "dec-no-t1" (assoc "t1" xs5))
              ;; Explicit remove returns removed count
              (let-values (((xs6 hit6) (cow-count-alist-remove xs5 "t2")))
                (cf-assert-eq!   "rem-hit" hit6 1)
                (cf-assert-true! "rem-nil" (null? xs6))))))))

    ;; 4. COW assoc set/remove zero-alloc identity + update
    (let* ((a1 (cow-assoc-set '() "k1" 'v1))
           (a1-same (cow-assoc-set a1 "k1" 'v1))
           (a2 (cow-assoc-set a1 "k1" 'v2))
           (a2-miss (cow-assoc-remove a2 "nope"))
           (a3 (cow-assoc-remove a2 "k1")))
      (cf-assert-true! "assoc-same-id" (eq? a1-same a1))
      (cf-assert-eq!   "assoc-v2"      (cdr (assoc "k1" a2)) 'v2)
      (cf-assert-true! "assoc-miss-id" (eq? a2-miss a2))
      (cf-assert-true! "assoc-empty"   (null? a3)))

    ;; 5. Lock-free CAS update loop on atomic-box (no-op + mutating commit)
    (let ((ab (make-atomic-box '())))
      (let ((r0 (cas-update-atomic-box! ab (lambda (cur) (values cur 'unchanged)))))
        (cf-assert-eq! "cas-noop" r0 'unchanged))
      (let ((r1 (cas-update-atomic-box! ab (lambda (cur) (cow-count-alist-inc cur "topic-x" 4)))))
        (cf-assert-true! "cas-inc" r1)
        (cf-assert-eq!   "cas-val" (cdr (assoc "topic-x" (atomic-box-ref ab (memory-order acquire)))) 4))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((k (string-append "w" (number->string wid))))
      (cf-assert-true! "p8-sealed" (topic-directory-objects-sealed?))
      (cas-update-atomic-box! %p8-shared-box
        (lambda (cur) (cow-count-alist-inc cur k 1)))
      (when (fx= (fxmodulo iter 3) 0)
        (cas-update-atomic-box! %p8-shared-box
          (lambda (cur) (cow-count-alist-dec cur k 1))))
      (let ((snap (atomic-box-ref %p8-shared-box (memory-order acquire))))
        (cf-assert-true! "p8-list" (list? snap)))))

  check-state!:
  (lambda (st tag)
    (let ((kc   (cf-st-get st "keyCount" -1))
          (npd  (cf-st-get st "nonPositiveDeltaAdmitted" #f))
          (mu   (cf-st-get st "mutexUsed" #f))
          (seal (cf-st-get st "contractSealed" #f))
          (unsf (cf-st-get st "unsafeObserved" #f)))
      (cf-assert-true!  (string-append tag ":kc")   (and (fixnum? kc) (fx>= kc 0)))
      (cf-assert-false! (string-append tag ":npd")  npd)
      (cf-assert-false! (string-append tag ":mu")   mu)
      (cf-assert-true!  (string-append tag ":seal") seal)
      (cf-assert-false! (string-append tag ":unsf") unsf))))

(def (main . args)
  (conformance-funflow-main! RuntimeConcurrencyTopicDirectoryObjectsSafetySpec. args))
