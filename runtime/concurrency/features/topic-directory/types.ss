;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/topic-directory/types
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)
;;;
;;; Pure `:clan/poo` prototypes and lock-free CAS COW snapshot structures for
;;; partitioned topic routing & prefix/expert affinity directories (ZERO mutexes!).

(import (only-in :clan/poo/object .def .o force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  TopicDirectoryPolicyBase.
  LockFreeCowTopicDirectoryPolicy.
  TopicDirectoryFeatureContract)

(.def (TopicDirectoryPolicyBase. @ [])
  feature-name:        'topic-directory
  implementation-name: 'lockfree-cas-cow-topic-and-affinity-directory
  default-min-buckets: 1024
  zero-mutex?:         #t)

(.def (LockFreeCowTopicDirectoryPolicy. @ TopicDirectoryPolicyBase.)
  policy-id:           'lock-free-cow-topic-directory)

(def TopicDirectoryFeatureContract
  (make-feature-scope-contract
    'concurrency/topic-directory-feature
    'topic-directory
    'topic-directory
    'lockfree-cas-cow-topic-and-affinity-directory
    required-export-slot: 'policy))

(for-each force-object
          (list TopicDirectoryPolicyBase.
                LockFreeCowTopicDirectoryPolicy.
                TopicDirectoryFeatureContract))
