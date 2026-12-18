;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/types
;;; Feature:   LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`)
;;;
;;; Pure `:clan/poo` prototype and lock-free COW index structure replacing the
;;; global `*engine-state-index-mu*` mutex on the hot `%try-eng-st` lookup path.

(import (only-in :clan/poo/object .def .o force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  EngineStateIndexBase.
  LockFreeEngineStateIndexPolicy.
  EngineStateIndexFeatureContract
  (struct-out engine-state-index))

(.def (EngineStateIndexBase. @ [])
  feature-name:        'engine-state-index
  implementation-name: 'poo-slot-fastpath-and-lockfree-cow-index
  poo-fastpath-first?: #t
  max-fallback-entries: 4096)

(.def (LockFreeEngineStateIndexPolicy. @ EngineStateIndexBase.)
  policy-id:           'lock-free-poo-first-engine-state-index)

(def EngineStateIndexFeatureContract
  (make-feature-scope-contract
    'inference-engine/engine-state-index-feature
    'engine-state-index
    'engine-state-index
    'poo-slot-fastpath-and-lockfree-cow-index
    required-export-slot: 'policy))

(for-each force-object
          (list EngineStateIndexBase.
                LockFreeEngineStateIndexPolicy.
                EngineStateIndexFeatureContract))

;; Wait-free read / lock-free CAS write fallback index for non-POO handles.
;; Entries are stored as an immutable list of `(handle . state)` pairs inside
;; `entries-box`, read with acquire ordering and updated with CAS.
(defstruct engine-state-index
  ((entries-box  : :t)     ;; atomic-box holding immutable alist `((handle . state) ...)`
   (gen-box      : :t)     ;; atomic-fxbox monotonic generation counter
   (poo-hits-box : :t)     ;; atomic-fxbox telemetry: fast-path POO slot hits
   (cow-hits-box : :t)     ;; atomic-fxbox telemetry: fallback COW hits
   (reg-cnt-box  : :t))    ;; atomic-fxbox telemetry: registrations
  id: tao3k/kontinuum#engine-state-index
  final: #t)
