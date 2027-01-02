;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(scheduler-plane +continuation-session)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 QuaternaryStateManifoldMixin.))

(export ContinuationSessionPolicy.
        ContinuationSessionExports
        EnableContinuationSession)

(.def (ContinuationSessionPolicy. self [QuaternaryStateManifoldMixin.])
  feature-name:        'scheduler-srfi226-continuation-session
  implementation-name: 'srfi226-continuation-vm-and-device-span-actuator
  zero-ulp-exact?:     #t)

(def ContinuationSessionExports
  (force-object
    (.o (feature := 'continuation-session)
        (implementation := 'srfi226-continuation-vm-and-device-span-actuator)
        (policy := ContinuationSessionPolicy.))))

(def (EnableContinuationSession (inherited :~ object?))
  (.o (:: self inherited)
                 (continuation-session := ContinuationSessionExports)))
