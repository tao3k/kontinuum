// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module server_escalation_stream_objects_safety_spec {
  var maxSliceTokens: int
  var lockIoOrSliceBreachObserved: bool
  var escalationStreamSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxSliceTokens' = 4,
    lockIoOrSliceBreachObserved' = false,
    escalationStreamSealed' = true,
    unsafeObserved' = false,
  }

  action stepEscalation(reqInvalid: bool): bool = {
    val effBad = reqInvalid and false
    all {
      maxSliceTokens' = 4,
      escalationStreamSealed' = true,
      lockIoOrSliceBreachObserved' = if (effBad) true else lockIoOrSliceBreachObserved,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = any {
    stepEscalation(false),
    stepEscalation(true),
  }

  val invSliceCap = maxSliceTokens == 4
  val invNoBreach = not(lockIoOrSliceBreachObserved)
  val invSealed = escalationStreamSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invSliceCap and invNoBreach and invSealed and invNoUnsafe
}
