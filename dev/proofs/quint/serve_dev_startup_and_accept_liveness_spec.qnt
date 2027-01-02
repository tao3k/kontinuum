// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint executable state machine for:
//   - Law S-1: macOS `dyld4` `.o1` fan-out & forbidden-import startup ceilings
//   - Law S-2: Accept-loop fault containment & zero-silent-hang liveness
//   - Law S-3: Machine tile catalog-ID non-empty symbol contract
//   - Law S-4: `UM-1f` zero-ghost-wait liveness (0 active peers -> never wait 300s)
//
// Bound to `std/algorithms/serve-startup-budget-policy.ss` via LeanPoo ITF conformance.

module serve_dev_startup_and_accept_liveness_spec {
  var roleCode: int          // 0=coord-serve, 1=worker-main, 2=route-dispatch, 3=coord-cli, 4=worker-full-rt
  var o1Count: int
  var ascCount: int
  var prsCount: int
  var bootMs: int
  var listenOpen: bool
  var faultOccurred: bool
  var faultCaught: bool
  var errorReplied: bool
  var loopAlive: bool
  var catalogIsSym: bool
  var activePeers: int
  var headroomBlocked: bool
  var umaActionCode: int     // 0=admitNow, 1=queueFifoWait, 2=rejectTimeout, 3=rejectStatic
  var verdictCode: int       // 0=admit, 1=reject-o1, 2=reject-hang, 3=reject-cat, 4=reject-ghost
  var unsafeObserved: bool

  pure def o1OkFn(rc: int, o1: int, asc: int, prs: int, ms: int): bool =
    if (rc == 0) o1 <= 450 and asc == 0 and prs == 0 and ms <= 2500
    else if (rc == 1) o1 <= 650 and asc == 0 and prs == 0 and ms <= 2500
    else if (rc == 2) o1 <= 750 and asc == 0 and ms <= 4000
    else if (rc == 3) o1 <= 1250 and asc == 0 and prs == 0 and ms <= 15000
    else if (rc == 4) o1 <= 1500 and asc == 0 and prs == 0 and ms <= 15000
    else false

  pure def acceptOkFn(open: bool, fOcc: bool, fCat: bool, eRep: bool, alive: bool): bool =
    if (not(open)) true
    else if (not(alive)) false
    else if (not(fOcc)) true
    else fCat and eRep

  pure def ghostWaitOkFn(peers: int, hBlk: bool, act: int): bool =
    if (peers == 0 and hBlk) act != 1 else true

  pure def classifyVerdict(o1Ok: bool, accOk: bool, catOk: bool, umaOk: bool): int =
    if (not(o1Ok)) 1
    else if (not(accOk)) 2
    else if (not(catOk)) 3
    else if (not(umaOk)) 4
    else 0

  action init = all {
    roleCode' = 0,
    o1Count' = 415,
    ascCount' = 0,
    prsCount' = 0,
    bootMs' = 950,
    listenOpen' = true,
    faultOccurred' = false,
    faultCaught' = true,
    errorReplied' = true,
    loopAlive' = true,
    catalogIsSym' = true,
    activePeers' = 0,
    headroomBlocked' = false,
    umaActionCode' = 0,
    verdictCode' = 0,
    unsafeObserved' = false,
  }

  action evaluateCandidate(
    rc: int, o1: int, asc: int, prs: int, ms: int,
    open: bool, fOcc: bool, fCat: bool, eRep: bool, alive: bool,
    catSym: bool, peers: int, hBlk: bool, uAct: int
  ): bool = {
    val o1Ok = o1OkFn(rc, o1, asc, prs, ms)
    val accOk = acceptOkFn(open, fOcc, fCat, eRep, alive)
    val umaOk = ghostWaitOkFn(peers, hBlk, uAct)
    val vc = classifyVerdict(o1Ok, accOk, catSym, umaOk)
    all {
      roleCode' = rc,
      o1Count' = o1,
      ascCount' = asc,
      prsCount' = prs,
      bootMs' = ms,
      listenOpen' = open,
      faultOccurred' = fOcc,
      faultCaught' = fCat,
      errorReplied' = eRep,
      loopAlive' = alive,
      catalogIsSym' = catSym,
      activePeers' = peers,
      headroomBlocked' = hBlk,
      umaActionCode' = uAct,
      verdictCode' = vc,
      unsafeObserved' = if (vc == 0 and (not(o1Ok) or not(accOk) or not(catSym) or not(umaOk))) true else unsafeObserved,
    }
  }

  action stepHealthyWorkerFullRt =
    evaluateCandidate(4, 1358, 0, 0, 6835, true, true, true, true, true, true, 0, true, 2)

  action stepHealthyPeerQueue =
    evaluateCandidate(1, 592, 0, 0, 307, true, false, true, true, true, true, 1, true, 1)

  action stepRejectDyld4Explosion =
    evaluateCandidate(4, 1786, 148, 0, 15460, true, false, true, true, true, true, 0, false, 0)

  action stepRejectSilentAcceptDeath =
    evaluateCandidate(1, 592, 0, 0, 307, true, true, false, false, false, true, 0, false, 0)

  action stepRejectPairCatalogId =
    evaluateCandidate(4, 1358, 0, 0, 6835, true, false, true, true, true, false, 0, false, 0)

  action stepRejectUmaGhostWait =
    evaluateCandidate(4, 1358, 0, 0, 6835, true, false, true, true, true, true, 0, true, 1)

  action step = any {
    stepHealthyWorkerFullRt,
    stepHealthyPeerQueue,
    stepRejectDyld4Explosion,
    stepRejectSilentAcceptDeath,
    stepRejectPairCatalogId,
    stepRejectUmaGhostWait,
  }

  val invNoUnsafe = not(unsafeObserved)
  val invNoAdmitOnSilentHang = (listenOpen and not(loopAlive)) implies (verdictCode != 0)
  val invNoAdmitOnGhostWait = (activePeers == 0 and headroomBlocked and umaActionCode == 1) implies (verdictCode != 0)
  val invNoAdmitOnNonSymCat = (not(catalogIsSym)) implies (verdictCode != 0)
  val invAll = invNoUnsafe and invNoAdmitOnSilentHang and invNoAdmitOnGhostWait and invNoAdmitOnNonSymCat
}
