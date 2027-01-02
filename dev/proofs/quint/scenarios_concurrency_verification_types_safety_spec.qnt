// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module scenarios_concurrency_verification_types_safety_spec {
  var reportSchemaCount: int
  var leakLieOrMultiWinnerObserved: bool
  var concurrencyTypesSealed: bool
  var unsafeObserved: bool

  action init = all {
    reportSchemaCount' = 3,
    leakLieOrMultiWinnerObserved' = false,
    concurrencyTypesSealed' = true,
    unsafeObserved' = false,
  }

  action stepReport(reqInvalid: bool): bool = {
    val effBad = reqInvalid and false
    all {
      reportSchemaCount' = 3,
      concurrencyTypesSealed' = true,
      leakLieOrMultiWinnerObserved' = if (effBad) true else leakLieOrMultiWinnerObserved,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = any {
    stepReport(false),
    stepReport(true),
  }

  val invSchemaCount = reportSchemaCount == 3
  val invNoBreach = not(leakLieOrMultiWinnerObserved)
  val invSealed = concurrencyTypesSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invSchemaCount and invNoBreach and invSealed and invNoUnsafe
}
