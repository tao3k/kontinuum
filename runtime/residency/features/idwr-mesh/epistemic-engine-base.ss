;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lightweight Leaf Base Prototype for `EpistemicEngine.`
;;; (`runtime/residency/features/idwr-mesh/epistemic-engine-base.ss`).
;;;
;;; Decouples `Server.delimited-control` and `Server.idwr-mesh` coordinator
;;; modules from `engine-mesh` -> `inline-router` -> `request-cascade` ->
;;; `offheap-data-lane` -> `shm-slab-lane` (~250 loose `.o1` modules) while
;;; preserving 100% identical POO prototype identity (re-exported by `engine-mesh.ss`).

(import (only-in :clan/poo/object .def .@ .has? force-object))

(export EpistemicEngine.)

(defrule (%slot-or obj key default)
  (if (.has? obj key) (.@ obj key) default))

(.def (EpistemicEngine. self [])
  engine-id: 'epistemic-engine
  role:      'custom
  profile:   #f
  profile-meta:
    (lambda ()
      (let ((mp (.@ self profile)))
        (if mp
          `((engine-id    . ,(.@ self engine-id))
            (role         . ,(.@ self role))
            (profile-id   . ,(%slot-or mp profile-id 'unknown-profile))
            (family       . ,(%slot-or mp family (%slot-or mp arch 'generic)))
            (state-kind   . ,(%slot-or mp state-kind 'kv-paged))
            (weight-dtype . ,(%slot-or mp weight-dtype 'mxfp4)))
          `((engine-id    . ,(.@ self engine-id))
            (role         . ,(.@ self role))
            (profile-id   . symbolic-oracle))))))
(force-object EpistemicEngine.)
