// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Looped Recurrent-Depth Model Config & Pass-Indexed
// Cache Slot Algebra (`models/looped-depth/objects.ss`).

module looped_depth_config_and_slot_safety_spec {
  var nLayers : int
  var coreStart : int
  var coreEnd : int
  var maxPasses : int
  var activePasses : int
  var hadamardBlock : int
  var totalSlots : int
  var watermark : int
  var slotCollisions : int
  var invalidRejects : int
  var lastAction : str

  action init = all {
    nLayers' = 64,
    coreStart' = 24,
    coreEnd' = 40,
    maxPasses' = 4,
    activePasses' = 3,
    hadamardBlock' = 1024,
    totalSlots' = 64 + 3 * 16,
    watermark' = 3,
    slotCollisions' = 0,
    invalidRejects' = 0,
    lastAction' = "init",
  }

  action configureLooped(nl: int, cs: int, ce: int, mp: int, ap: int, hb: int): bool = {
    val nc = ce - cs
    val slots = nl + (mp - 1) * nc
    all {
      nLayers' = nl,
      coreStart' = cs,
      coreEnd' = ce,
      maxPasses' = mp,
      activePasses' = ap,
      hadamardBlock' = hb,
      totalSlots' = slots,
      watermark' = ap,
      slotCollisions' = if (ce > nl or ap > mp) slotCollisions + 1 else slotCollisions,
      invalidRejects' = invalidRejects,
      lastAction' = "configure_looped",
    }
  }

  action escalateWatermark(target: int): bool = all {
    target >= 1,
    target <= maxPasses,
    nLayers' = nLayers,
    coreStart' = coreStart,
    coreEnd' = coreEnd,
    maxPasses' = maxPasses,
    activePasses' = activePasses,
    hadamardBlock' = hadamardBlock,
    totalSlots' = totalSlots,
    watermark' = if (target > watermark) target else watermark,
    slotCollisions' = slotCollisions,
    invalidRejects' = invalidRejects,
    lastAction' = "escalate_watermark",
  }

  action rejectInvalidConfig: bool = all {
    nLayers' = nLayers,
    coreStart' = coreStart,
    coreEnd' = coreEnd,
    maxPasses' = maxPasses,
    activePasses' = activePasses,
    hadamardBlock' = hadamardBlock,
    totalSlots' = totalSlots,
    watermark' = watermark,
    slotCollisions' = slotCollisions,
    invalidRejects' = invalidRejects + 1,
    lastAction' = "reject_invalid_config",
  }

  action step = any {
    configureLooped(64, 24, 40, 4, 3, 1024),
    configureLooped(32, 8, 20, 3, 2, 128),
    configureLooped(16, 4, 12, 2, 1, 64),
    escalateWatermark(1),
    escalateWatermark(2),
    escalateWatermark(4),
    rejectInvalidConfig,
  }

  val invBounds : bool =
    coreStart >= 0 and coreStart < coreEnd and coreEnd <= nLayers and
    maxPasses >= 1 and maxPasses <= 8 and
    activePasses >= 1 and activePasses <= maxPasses and
    watermark >= 1 and watermark <= maxPasses and
    hadamardBlock >= 0

  val invExactSlotCount : bool =
    totalSlots == nLayers + (maxPasses - 1) * (coreEnd - coreStart)

  val invZeroCollisions : bool =
    slotCollisions == 0

  val invAll : bool =
    invBounds and invExactSlotCount and invZeroCollisions
}
