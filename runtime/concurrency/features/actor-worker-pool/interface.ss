;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(thread-scheduler +actor-worker-pool)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ThreadSchedulerActorPoolFeatureContract)
        (only-in "./objects.ss" EnableThreadSchedulerActorPool))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableThreadSchedulerActorPool
  contract: ThreadSchedulerActorPoolFeatureContract)
