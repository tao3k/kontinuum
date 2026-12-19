;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Process Major-Page-Fault Probe Capability
;;; (`std/contracts/platform-probe-capability.ss`).
;;;
;;; Replaces the thread-local `make-parameter` DI hook (`current-process-majflt-probe`)
;;; in `profiles/platforms/platform-profile.ss` with Kontinuum's native
;;; `:clan/poo/mop` wait-free `CapabilityRegistry.` protocol:
;;;   - Wait-free cross-actor visibility upon registration (eliminating
;;;     thread-local parameter drift across worker actors).
;;;   - Checked `:clan/poo/type` `Record` `ProcedureType` contract at registration
;;;     and scoped override boundaries.
;;;   - Portable zero-default prototype (`DefaultZeroProcessMajfltProbe.`) when
;;;     no OS/native probe is docked.
;;;
;;; Proven in `DecisionHeadClosureAndDiMopSafety.lean` (Theorem 5).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ProcessMajfltProbeContract
  ProcessMajfltProbeCap.
  DefaultZeroProcessMajfltProbe.
  make-process-majflt-probe-capability
  process-majflt-probe-capability?
  register-process-majflt-probe-capability!
  unregister-process-majflt-probe-capability!
  active-process-majflt-probe-capability
  with-process-majflt-probe
  sample-process-majflt)

(declare (block) (standard-bindings) (extended-bindings))

(define-type ProcessMajfltProbeContract
  (.mix (Record sample-majflt: [ProcedureType])
        CapabilitySliceContract))

(.def (ProcessMajfltProbeCap. self [CapabilitySliceBase.])
  feature-name: 'platform-process-majflt-probe-capability
  slice-name:   'platform.process-majflt-probe
  .contract:    ProcessMajfltProbeContract)

(.def (DefaultZeroProcessMajfltProbe. self [ProcessMajfltProbeCap.])
  provider-id:   'default-zero-process-majflt-probe
  registered?:   #t
  sample-majflt: (lambda () 0))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ProcessMajfltProbeCap.)))
      (qualifier policy-append)
      '(clos-mop-process-majflt-probe
        cross-actor-wait-free-visibility
        portable-zero-default))))

(def (make-process-majflt-probe-capability (id : :symbol) %sample-majflt)
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       sample-majflt: %sample-majflt)
                   ProcessMajfltProbeCap.)))
    (.call cap .validate!)
    cap))

(def (process-majflt-probe-capability? x) => :boolean
  (capability-slice-instance? x ProcessMajfltProbeCap.))

(def (register-process-majflt-probe-capability! cap)
  (unless (process-majflt-probe-capability? cap)
    (error "register-process-majflt-probe-capability!: expected ProcessMajfltProbeCap." cap))
  (register-capability-slice! 'platform.process-majflt-probe cap))

(def (unregister-process-majflt-probe-capability!)
  (unregister-capability-slice! 'platform.process-majflt-probe))

(def (active-process-majflt-probe-capability)
  (or (active-capability-slice 'platform.process-majflt-probe)
      DefaultZeroProcessMajfltProbe.))

(def (with-process-majflt-probe cap thunk)
  (unless (process-majflt-probe-capability? cap)
    (error "with-process-majflt-probe: expected ProcessMajfltProbeCap." cap))
  (with-capability-slice 'platform.process-majflt-probe cap thunk))

;; Hot-path O(1) wait-free probe read (provider verified by CLOS `contract-and`
;; at registration/override; zero allocation when unregistered).
(def (sample-process-majflt)
  (let ((cap (active-capability-slice 'platform.process-majflt-probe)))
    (if cap
      ((.@ cap sample-majflt))
      0)))

(for-each materialize-capability-slice! (list ProcessMajfltProbeCap. DefaultZeroProcessMajfltProbe.))
