// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module server_idwr_mesh_zerocopy_head_safety_spec {
  var waveTokens: int
  var tileMb: int
  var targetSlots: int
  var headOpen: bool
  var unsafeObserved: bool

  action init: bool = all {
    waveTokens' = 1,
    tileMb' = 32,
    targetSlots' = 8,
    headOpen' = true,
    unsafeObserved' = false,
  }

  action stepValid(wt: int, tm: int, ts: int, ho: bool): bool = all {
    wt >= 1,
    wt <= 4096,
    tm >= 1,
    tm <= 4096,
    ts >= 0,
    ts <= 4096,
    ho == true,
    waveTokens' = wt,
    tileMb' = tm,
    targetSlots' = ts,
    headOpen' = ho,
    unsafeObserved' = if (wt < 1 or tm < 1 or ts < 0 or not(ho)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(1, 32, 0, true),
    stepValid(4, 64, 8, true),
    stepValid(16, 128, 32, true),
    stepValid(64, 256, 128, true),
  }

  val invAll: bool =
    waveTokens >= 1 and waveTokens <= 4096 and
    tileMb >= 1 and tileMb <= 4096 and
    targetSlots >= 0 and targetSlots <= 4096 and
    headOpen and
    not(unsafeObserved)
}
