;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +offheap-session)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./session.ss")

(export make-offheap-session-iface
        ResidencyOffheapSessionExports
        EnableResidencyOffheapSession)

(defstruct offheap-session-adapter () final: #t)
(defmethod {session-stats offheap-session-adapter}
  (lambda (_self sess) (offheap-session-stats sess)))

(def (make-offheap-session-iface)
  (OffheapSessionIface (make-offheap-session-adapter)))

(def ResidencyOffheapSessionExports
  (.o (feature := 'residency-offheap-session)
      (implementation := 'residency-authenticated-offheap-session-merkle-prefix-and-branch-steal)
      (library := 'tao3k/kontinuum/runtime/residency/features/offheap-session/interface)
      (offheap-session-iface := (make-offheap-session-iface))
      (offheap-session-stats := offheap-session-stats)))

(def (EnableResidencyOffheapSession (inherited :~ object?))
  (.o (:: self inherited)
      (offheap-session := ResidencyOffheapSessionExports)))
