// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Exact-Lossless Gateway RPC & Zombie-PID UMA Lease Reclamation:
//   - Exact-lossless gateway RPC flag forwarding & stability firewall
//   - Cross-process UMA lease zombie-PID reaping & single-primary exclusion

module exact_lossless_gateway_and_zombie_lease_spec {
  var exactLosslessReq: bool
  var wireFlags: int
  var btFold: bool
  var btBndOk: bool
  var cClose: bool
  var cHstop: bool
  var cStalls: int
  var inThink: bool
  var hasCloseTok: bool
  var forceClosed: bool

  var holderPid: int
  var selfPid: int
  var holderKillZeroOk: bool
  var holderIsZombie: bool
  var activePrimaries: int
  var nextPrimaryAdmitted: bool

  var swaSlack: int
  var rollbackLen: int
  var excisionAdmitted: bool

  pure def encodeFlags(el: bool): int = if (el) 1 else 0
  pure def decodeExactLossless(flags: int): bool = (flags % 2) == 1

  pure def forceCloseAllowed(
    ithk: bool, el: bool, btf: bool, bnd: bool,
    cc: bool, ch: bool, st: int, hct: bool
  ): bool =
    and {
      ithk,
      hct,
      if (el) ch
      else (btf or (bnd and (cc or st >= 3)) or st >= 5)
    }

  pure def pidAlive(pid: int, selfP: int, killOk: bool, zomb: bool): bool =
    if (pid <= 1) false
    else if (pid == selfP) true
    else (killOk and not(zomb))

  pure def swaExcisionSafe(slack: int, rb: int): bool =
    (slack <= 0) or (rb < slack)

  action init = all {
    exactLosslessReq' = true,
    wireFlags' = 1,
    btFold' = false,
    btBndOk' = true,
    cClose' = false,
    cHstop' = false,
    cStalls' = 0,
    inThink' = true,
    hasCloseTok' = true,
    forceClosed' = false,
    holderPid' = 13615,
    selfPid' = 20001,
    holderKillZeroOk' = true,
    holderIsZombie' = true,
    activePrimaries' = 0,
    nextPrimaryAdmitted' = true,
    swaSlack' = 1408,
    rollbackLen' = 2686,
    excisionAdmitted' = false,
  }

  action step = {
    nondet el = oneOf(Set(false, true))
    nondet btf = oneOf(Set(false, true))
    nondet bnd = oneOf(Set(false, true))
    nondet cc = oneOf(Set(false, true))
    nondet ch = oneOf(Set(false, true))
    nondet st = oneOf(0.to(8))
    nondet ithk = oneOf(Set(false, true))
    nondet hct = oneOf(Set(false, true))
    nondet hpid = oneOf(Set(0, 1, 13615, 20001))
    nondet k0 = oneOf(Set(false, true))
    nondet zmb = oneOf(Set(false, true))
    nondet slk = oneOf(Set(0, 1024, 1408))
    nondet rbl = oneOf(Set(0, 512, 1023, 1024, 1407, 1408, 2686))
    val wf = encodeFlags(el)
    val decEl = decodeExactLossless(wf)
    val fc = forceCloseAllowed(ithk, decEl, btf, bnd, cc, ch, st, hct)
    val alive = pidAlive(hpid, 20001, k0, zmb)
    val actP = if (alive) 1 else 0
    val excOk = swaExcisionSafe(slk, rbl)
    all {
      exactLosslessReq' = el,
      wireFlags' = wf,
      btFold' = btf,
      btBndOk' = bnd,
      cClose' = cc,
      cHstop' = ch,
      cStalls' = st,
      inThink' = ithk,
      hasCloseTok' = hct,
      forceClosed' = fc,
      holderPid' = hpid,
      selfPid' = 20001,
      holderKillZeroOk' = k0,
      holderIsZombie' = zmb,
      activePrimaries' = actP,
      nextPrimaryAdmitted' = (actP == 0),
      swaSlack' = slk,
      rollbackLen' = rbl,
      excisionAdmitted' = excOk,
    }
  }

  val invWireRoundTrip: bool =
    decodeExactLossless(wireFlags) == exactLosslessReq

  val invExactLosslessBlocksAllHeuristicClose: bool =
    (exactLosslessReq and not(cHstop)) implies not(forceClosed)

  val invExactLosslessKeepsCatastrophicStop: bool =
    (exactLosslessReq and inThink and hasCloseTok and cHstop) implies forceClosed

  val invZombieForeignPrimaryAlwaysReaped: bool =
    (holderPid != selfPid and holderIsZombie) implies (activePrimaries == 0 and nextPrimaryAdmitted)

  val invLiveForeignPrimaryBlocksSecondPrimary: bool =
    (holderPid > 1 and holderPid != selfPid and holderKillZeroOk and not(holderIsZombie))
      implies (activePrimaries == 1 and not(nextPrimaryAdmitted))

  val invQuiescentExcisionRejectsSwaRingAliasing: bool =
    (swaSlack > 0 and rollbackLen >= swaSlack) implies not(excisionAdmitted)

  val invAll: bool = all {
    invWireRoundTrip,
    invExactLosslessBlocksAllHeuristicClose,
    invExactLosslessKeepsCatastrophicStop,
    invZombieForeignPrimaryAlwaysReaped,
    invLiveForeignPrimaryBlocksSecondPrimary,
    invQuiescentExcisionRejectsSwaRingAliasing,
  }
}
