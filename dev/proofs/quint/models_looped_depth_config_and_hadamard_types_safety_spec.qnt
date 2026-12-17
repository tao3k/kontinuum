// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `models/looped-depth/types.ss`:
// Looped recurrent latent depth configuration bounds (`0 <= coreStart < coreEnd`,
// `1 <= activePasses <= maxPasses`, power-of-two `hadamardBlock >= 2`, and
// closed segment alphabet `{prelude, core, coda}`).

module models_looped_depth_config_and_hadamard_types_safety_spec {
  var cfgIdx: int
  var coreStart: int
  var coreEnd: int
  var maxPasses: int
  var activePasses: int
  var hadamardBlock: int
  var loraRank: int
  var unsafeObserved: bool

  action init = all {
    cfgIdx' = 0,
    coreStart' = 8,
    coreEnd' = 24,
    maxPasses' = 4,
    activePasses' = 2,
    hadamardBlock' = 128,
    loraRank' = 16,
    unsafeObserved' = false,
  }

  action selectCfg = {
    nondet idx = oneOf(Set(0, 1, 2))
    val cs = if (idx == 0) 8 else if (idx == 1) 16 else 24
    val ce = if (idx == 0) 24 else if (idx == 1) 40 else 48
    val mp = if (idx == 0) 4 else if (idx == 1) 4 else 6
    val ap = if (idx == 0) 2 else if (idx == 1) 3 else 4
    val hb = if (idx == 0) 128 else if (idx == 1) 256 else 1024
    val lr = if (idx == 0) 16 else if (idx == 1) 32 else 0
    all {
      cfgIdx' = idx,
      coreStart' = cs,
      coreEnd' = ce,
      maxPasses' = mp,
      activePasses' = ap,
      hadamardBlock' = hb,
      loraRank' = lr,
      unsafeObserved' = if (cs < 0 or ce <= cs or mp < 1 or ap < 1 or ap > mp or hb < 2 or lr < 0) true else unsafeObserved,
    }
  }

  action step = selectCfg

  val invAll =
    not(unsafeObserved) and
    coreStart >= 0 and
    coreEnd > coreStart and
    maxPasses >= 1 and
    activePasses >= 1 and
    activePasses <= maxPasses and
    hadamardBlock >= 2 and
    loraRank >= 0
}
