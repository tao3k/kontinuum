;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/topic-directory/interface
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  identity: 'topic-directory
  tags: '(kontinuum kontinuum.layer.runtime kontinuum.feature.topic-directory)
  requires: '()
  implied-modules: '()
  refine: EnableTopicDirectory
  contract: TopicDirectoryFeatureContract
  exports: TopicDirectoryExports
  enable: EnableTopicDirectory)
