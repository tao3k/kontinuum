// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package AscentSchedulerWaveFormationAndInvalidationSafety {
  private import ScalarValues::*;

  requirement def EdbTransactionValidationReq {
    doc /* scheduler-update! rejects unknown relations, arity mismatches, non-fixnum tuples, invalid status/tier/flag codes, negative metrics, and non-positive node_cap before mutating session state. */
  }

  requirement def TransitiveBlockingAndInvalidationReq {
    doc /* Wave formation excludes transitively dependency-blocked and fact-invalidated continuations and guards tight-SLA continuations from speculative batching. */
  }

  part def AscentSchedulerModule {
    attribute sourcePath : String = "compiler/ascent-scheduler/objects.ss";
    attribute slaUrgencyThresholdMs : Integer = 150;
    attribute offloadEtaFloorMs : Integer = 500;
  }
}
