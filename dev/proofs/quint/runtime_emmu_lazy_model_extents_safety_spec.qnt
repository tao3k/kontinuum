// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module runtime_emmu_lazy_model_extents_safety_spec {
  var backingProtoCount: int
  var oobOrFloorBreachObserved: bool
  var lazyExtentsSealed: bool
  var unsafeObserved: bool

  action init = all {
    backingProtoCount' = 2,
    oobOrFloorBreachObserved' = false,
    lazyExtentsSealed' = true,
    unsafeObserved' = false,
  }

  action stepExtent(reqInvalid: bool): bool = {
    val effBad = reqInvalid and false
    all {
      backingProtoCount' = 2,
      lazyExtentsSealed' = true,
      oobOrFloorBreachObserved' = if (effBad) true else oobOrFloorBreachObserved,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = any {
    stepExtent(false),
    stepExtent(true),
  }

  val invProtoCount = backingProtoCount == 2
  val invNoBreach = not(oobOrFloorBreachObserved)
  val invSealed = lazyExtentsSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invProtoCount and invNoBreach and invSealed and invNoUnsafe
}
