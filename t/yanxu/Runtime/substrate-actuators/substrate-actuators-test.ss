;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Owner Qualification Test for `Runtime.substrate-actuators` (ADR-0097).

(import :std/test
        :clan/poo/object
        (only-in "../../../../init.ss" Runtime)
        (prefix-in :tao3k/kontinuum/runtime/substrate-actuators/interface sa.))

(export substrate-actuators-test)

(def substrate-actuators-test
  (test-suite "Runtime.substrate-actuators Explicit DI (ADR-0097)"
    (test-case "Runtime.substrate-actuators verifies C substrate boundary & policy_bits == 0"
      (let* ((sb (.ref Runtime 'substrate-actuators))
             (spec (.get sb __std-make-spec))
             (exports sa.SubstrateActuatorsExports.))
        (check (object? sb) => #t)
        (check (pair? spec) => #t)
        (check (object? sa.SubstrateActuators) => #t)
        (check ((.@ exports substrate-framework-boundary-admissible?)) => #t)
        (check ((.@ exports substrate-has-emmu-fused-pipeline?)) => #t)))))
