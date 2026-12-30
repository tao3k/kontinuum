// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Multi-Org-Turn Primary Selection,
// Pre-Turn Merkle-Bound Canonical Prefix KV Reuse, and Adaptive Host-RAM
// EMKV2 Anchor Pool Sizing across Large SWA Models.

module structural_org_prefix_kv_trigger_spec {
  var sysHasStrata: bool
  var usrHasStrata: bool
  var usrHasCpfx: bool
  var selectedIdx: int
  var preTurnDigest: int
  var corpusDigest: int
  var cpfxDigest: int
  var cachedDigests: Set[int]
  var availRamMib: int
  var pressureLvl: int
  var hostCapMib: int
  var swaBundleMib: int
  var lastHitSaved: int

  pure def computeSelectedIdx(sStr: bool, uStr: bool, uCpfx: bool): int =
    if (uStr and uCpfx) 1
    else if (uStr) 1
    else if (sStr) 0
    else -1

  pure def computeHostCapMib(avail: int, pres: int, staticCap: int): int =
    if (pres >= 2) 0
    else if (avail <= 0) (if (staticCap < 256) staticCap else 256)
    else if (pres >= 1) {
      val w = if (avail >= 1536) {
        val d = avail / 7
        if (d < 320) d else 320
      } else {
        val d = if ((avail / 24) > 32) (avail / 24) else 32
        if (d < 64) d else 64
      }
      if (w < staticCap) w else staticCap
    } else {
      val n = if ((avail / 8) > 64) (avail / 8) else 64
      if (n < staticCap) n else staticCap
    }

  action init = all {
    sysHasStrata' = true,
    usrHasStrata' = true,
    usrHasCpfx' = true,
    selectedIdx' = 1,
    preTurnDigest' = 101,
    corpusDigest' = 500,
    cpfxDigest' = 101 * 1000 + 500,
    cachedDigests' = Set(),
    availRamMib' = 16384,
    pressureLvl' = 0,
    hostCapMib' = 640,
    swaBundleMib' = 238,
    lastHitSaved' = 0,
  }

  action stepQueryTurn = {
    nondet sStr = Set(true, false).oneOf()
    nondet uStr = Set(true, false).oneOf()
    nondet uCpfx = Set(true, false).oneOf()
    nondet preD = Set(101, 202).oneOf()
    nondet corpD = Set(500, 600).oneOf()
    nondet avail = Set(2048, 4096, 8192, 16384).oneOf()
    nondet pres = Set(0, 1, 2).oneOf()
    val sel = computeSelectedIdx(sStr, uStr, uCpfx)
    val cap = computeHostCapMib(avail, pres, 640)
    val dig = preD * 1000 + corpD
    val canCapture = (sel == 1) and uStr and uCpfx and (cap >= 238)
    val hit = (sel == 1) and uStr and uCpfx and (pres < 2) and cachedDigests.contains(dig)
    val nextCached =
      if (pres >= 2) Set()
      else if (canCapture) cachedDigests.union(Set(dig))
      else cachedDigests
    all {
      sysHasStrata' = sStr,
      usrHasStrata' = uStr,
      usrHasCpfx' = uCpfx,
      selectedIdx' = sel,
      preTurnDigest' = preD,
      corpusDigest' = corpD,
      cpfxDigest' = dig,
      cachedDigests' = nextCached,
      availRamMib' = avail,
      pressureLvl' = pres,
      hostCapMib' = cap,
      swaBundleMib' = 238,
      lastHitSaved' = if (hit) 1800 else 0,
    }
  }

  action step = stepQueryTurn

  val invUserOrgPrecedence =
    (sysHasStrata and usrHasStrata and usrHasCpfx) implies (selectedIdx == 1)

  val invSystemFallbackWhenUserPlain =
    (sysHasStrata and not(usrHasStrata)) implies (selectedIdx == 0)

  val invHostCapBoundedAndCriticalFailClosed =
    hostCapMib >= 0 and hostCapMib <= 640 and ((pressureLvl >= 2) implies (hostCapMib == 0 and cachedDigests == Set()))

  val invHealthy26BSwaAdmitted =
    ((availRamMib >= 2048) and (pressureLvl < 2)) implies (hostCapMib >= swaBundleMib)

  val invCrossSystemDigestIsolation =
    (preTurnDigest == 101 and corpusDigest == 500) implies (cpfxDigest != (202 * 1000 + 500))

  val invAll =
    invUserOrgPrecedence and
    invSystemFallbackWhenUserPlain and
    invHostCapBoundedAndCriticalFailClosed and
    invHealthy26BSwaAdmitted and
    invCrossSystemDigestIsolation
}
