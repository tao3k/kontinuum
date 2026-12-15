;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/topic-directory/types
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)
;;;
;;; Pure `:clan/poo` prototypes and lock-free CAS COW snapshot structures for
;;; partitioned topic routing & prefix/expert affinity directories (ZERO mutexes!).

(import (only-in :clan/poo/object .def .o force-object))

(export
  TopicDirectoryPolicyBase.
  LockFreeCowTopicDirectoryPolicy.)

(.def (TopicDirectoryPolicyBase. @ [])
  feature-name:        'topic-directory
  implementation-name: 'lockfree-cas-cow-topic-and-affinity-directory
  default-min-buckets: 1024
  zero-mutex?:         #t)

(.def (LockFreeCowTopicDirectoryPolicy. @ TopicDirectoryPolicyBase.)
  policy-id:           'lock-free-cow-topic-directory)

(for-each force-object
          (list TopicDirectoryPolicyBase. LockFreeCowTopicDirectoryPolicy.))
