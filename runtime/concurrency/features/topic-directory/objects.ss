;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/topic-directory/objects
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)
;;;
;;; Pure immutable COW count-map & CAS atomic-box update primitives powering
;;; zero-mutex `topic-directory` and `affinity-directory` (`REQ-DELC-67`).

(import :std/sync/atomic
        (only-in :clan/poo/object .o object?)
        "types.ss")

(export
  cow-count-alist-inc
  cow-count-alist-dec
  cow-count-alist-remove
  cow-count-alist-keys
  cow-assoc-set
  cow-assoc-remove
  cas-update-atomic-box!
  TopicDirectoryExports
  EnableTopicDirectory)

(declare (block) (standard-bindings) (extended-bindings))

;; Immutable `equal?` count-alist increment: returns `(values next-alist newly-added?)`.
(def (cow-count-alist-inc (xs : :list) key (delta : :fixnum))
  (let lp ((rest xs) (acc '()) (found? #f))
    (if (null? rest)
      (if found?
        (values (reverse acc) #f)
        (values (cons (cons key delta) xs) #t))
      (let ((pr (car rest)))
        (if (equal? (car pr) key)
          (lp (cdr rest) (cons (cons key (fx+ (:- (cdr pr) :fixnum) delta)) acc) #t)
          (lp (cdr rest) (cons pr acc) found?))))))

;; Immutable `equal?` count-alist decrement: returns `(values next-alist removed?)`.
(def (cow-count-alist-dec (xs : :list) key (delta : :fixnum))
  (let lp ((rest xs) (acc '()) (removed? #f))
    (if (null? rest)
      (values (reverse acc) removed?)
      (let ((pr (car rest)))
        (if (equal? (car pr) key)
          (let ((nxt (fx- (:- (cdr pr) :fixnum) delta)))
            (if (fx> nxt 0)
              (lp (cdr rest) (cons (cons key nxt) acc) removed?)
              (lp (cdr rest) acc #t)))
          (lp (cdr rest) (cons pr acc) removed?))))))

;; Immutable `equal?` key removal: returns `(values next-alist removed-val-or-false)`.
(def (cow-count-alist-remove (xs : :list) key)
  (let lp ((rest xs) (acc '()) (hit #f))
    (if (null? rest)
      (values (reverse acc) hit)
      (let ((pr (car rest)))
        (if (equal? (car pr) key)
          (lp (cdr rest) acc (cdr pr))
          (lp (cdr rest) (cons pr acc) hit))))))

(def (cow-count-alist-keys (xs : :list)) => :list
  (map car xs))

(def (cow-assoc-set (xs : :list) key val) => :list
  (let lp ((rest xs) (acc '()) (found? #f))
    (if (null? rest)
      (if found? (reverse acc) (cons (cons key val) xs))
      (let ((pr (car rest)))
        (if (equal? (car pr) key)
          (lp (cdr rest) (cons (cons key val) acc) #t)
          (lp (cdr rest) (cons pr acc) found?))))))

(def (cow-assoc-remove (xs : :list) key) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let ((pr (car rest)))
        (if (equal? (car pr) key)
          (lp (cdr rest) acc)
          (lp (cdr rest) (cons pr acc)))))))

;; Lock-free CAS update loop on `atomic-box`. `step-fn` takes `cur` and returns
;; `(values next result)`; commits `next` via CAS and returns `result`.
(def (cas-update-atomic-box! ab (step-fn : :procedure))
  (let lp ()
    (let ((cur (atomic-box-ref ab (memory-order acquire))))
      (let-values (((next res) (step-fn cur)))
        (if (eq? next cur)
          res
          (if (eq? (atomic-box-compare-and-swap! ab cur next (memory-order acquire-release)) cur)
            res
            (lp)))))))

(def TopicDirectoryExports
  (.o (feature := 'topic-directory)
      (implementation := 'lockfree-cas-cow-topic-and-affinity-directory)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/topic-directory/interface)
      (base-policy := TopicDirectoryPolicyBase.)
      (policy := LockFreeCowTopicDirectoryPolicy.)
      (cow-inc := cow-count-alist-inc)
      (cow-dec := cow-count-alist-dec)
      (cow-remove := cow-count-alist-remove)
      (cas-update! := cas-update-atomic-box!)))

(def (EnableTopicDirectory (inherited :~ object?))
  (.o (:: self inherited)
      (topic-directory := TopicDirectoryExports)))
