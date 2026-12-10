;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture for LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`).

(import (only-in :clan/poo/object .o)
        :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/types
        :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/objects
        :tao3k/kontinuum/runtime/concurrency/features/topic-directory/types
        :tao3k/kontinuum/runtime/concurrency/features/topic-directory/objects
        :tao3k/kontinuum/runtime/concurrency/topic-directory)

(def (check! cond? msg)
  (unless cond?
    (error (string-append "REQ-DELC-67 ADVERSARIAL FAILURE: " msg))))

(def (run-adversarial-lockfree-index-and-topic-test!)
  ;; 1. POO-slot-first wait-free engine state index + COW fallback exactness.
  (let* ((idx   (create-engine-state-index))
         (st-a  (vector 'fake-state 'a))
         (st-b  (vector 'fake-state 'b))
         (poo-e (.o engine-state: st-a))
         (raw-h (cons 'non-poo-handle 1))
         (pred? (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'fake-state)))))
    ;; POO object resolves via fast path WITHOUT registering in fallback index!
    (check! (eq? (engine-state-index-lookup idx poo-e pred?) st-a)
            "POO-slot-first fast path must resolve without fallback registration")
    (let ((s1 (engine-state-index-stats idx)))
      (check! (fx= (cdr (assq 'poo-fast-hits s1)) 1) "poo-fast-hits must be 1")
      (check! (fx= (cdr (assq 'cow-fallback-hits s1)) 0) "cow-fallback-hits must be 0"))
    ;; Non-POO handle registers, resolves, and unregisters cleanly via COW CAS.
    (engine-state-index-register! idx raw-h st-b)
    (check! (eq? (engine-state-index-lookup idx raw-h pred?) st-b)
            "COW fallback lookup after register must return exact state")
    (check! (engine-state-index-unregister! idx raw-h)
            "COW unregister of existing handle must return #t")
    (check! (not (engine-state-index-lookup idx raw-h pred?))
            "COW lookup after unregister must return #f")
    (check! (not (engine-state-index-unregister! idx raw-h))
            "duplicate COW unregister must return #f"))

  ;; 2. Zero-mutex CAS COW `topic-directory` subscribe / unsubscribe / opaque / crash remove-node.
  (let ((td (new-topic-directory 64)))
    (topic-directory-subscribe! td "node-1" '("fact:a" "fact:b"))
    (topic-directory-subscribe! td "node-2" '("fact:b" "fact:c"))
    (topic-directory-subscribe! td "node-op" '() #t)
    (check! (topic-directory-has-topic? td "fact:a") "fact:a must exist")
    (check! (topic-directory-has-topic? td "fact:b") "fact:b must exist")
    (let ((t-a (topic-directory-targets td '("fact:a"))))
      (check! (and (member "node-1" t-a) (member "node-op" t-a) (not (member "node-2" t-a)))
              "fact:a targets must include node-1 + opaque node-op only"))
    ;; Crash cleanup of node-1 must leave node-2 intact and remove fact:a completely.
    (check! (fx= (topic-directory-remove-node! td "node-1") 2)
            "remove-node! node-1 must report 2 keys")
    (check! (not (topic-directory-has-topic? td "fact:a"))
            "fact:a must be empty after node-1 crash")
    (check! (topic-directory-has-topic? td "fact:b")
            "fact:b must remain live for node-2")
    ;; Remove opaque node -> wait-free single-key fast path returns node-2 only.
    (check! (fx= (topic-directory-remove-node! td "node-op") 1)
            "remove-node! node-op must report 1 opaque entry")
    (check! (equal? (topic-directory-targets td '("fact:b")) '("node-2"))
            "wait-free single-key fast path must return exact node-2")
    (topic-directory-unsubscribe! td "node-2" '("fact:b" "fact:c"))
    (check! (not (topic-directory-has-topic? td "fact:b")) "fact:b must close after unsubscribe")
    (check! (fx= (cdr (assq 'topic_keys_count (topic-directory-stats td))) 0)
            "topic_keys_count must return to 0"))

  ;; 3. Zero-mutex CAS COW `affinity-directory` put / lookup / epoch-advance / evict-node.
  (let ((ad (new-affinity-directory 64)))
    (affinity-put! ad "pfx:1" "node-1" 1 8 "dig1")
    (affinity-put! ad "pfx:2" "node-2" 1 4 "dig2")
    (check! (affinity-entry? (affinity-lookup ad "pfx:1" 1)) "affinity lookup epoch 1 hit")
    (check! (not (affinity-lookup ad "pfx:1" 2)) "affinity lookup epoch 2 must miss before advance")
    (affinity-advance-epoch! ad 2 "node-1")
    (check! (not (affinity-lookup ad "pfx:1" 2)) "evicted dead node-1 key must be gone")
    (check! (affinity-entry? (affinity-lookup ad "pfx:2" 2)) "surviving node-2 key must advance to epoch 2"))

  (displayln "LOCKFREE_ENGINE_INDEX_AND_TOPIC_DIRECTORY_ADVERSARIAL_OK"))

(run-adversarial-lockfree-index-and-topic-test!)
