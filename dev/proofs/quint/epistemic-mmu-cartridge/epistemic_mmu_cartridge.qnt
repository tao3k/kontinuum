// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 0.33.0 State-Machine Model for EMMU Tier-3 Zero-Copy Epistemic
// Cartridge Crash-Atomic Sealing, Tenant Isolation & CoW Parent Chains (REQ-EMMU-8..9).

module epistemic_mmu_cartridge {
  type CartRec = {
    sealed: bool,
    magicOk: bool,
    crcOk: bool,
    domain: int,
    spineId: int,
    conv1dSeamOk: bool,
    cowHeads: int,
    parentId: int,       // -1 if standalone
    parentHashOk: bool
  }

  pure val CART_IDS: Set[int] = Set(0, 1, 2, 3)

  var carts: int -> CartRec
  var lastRestoredId: int
  var lastRestoredDomain: int
  var lastRestoredCrcOk: bool
  var lastRestoredSeamOk: bool
  var lastRestoredCowOk: bool
  var restoreSucceeded: bool

  action init = all {
    carts' = CART_IDS.mapBy(c => {
      sealed: false, magicOk: false, crcOk: false, domain: 0,
      spineId: 0, conv1dSeamOk: false, cowHeads: 0, parentId: -1, parentHashOk: false
    }),
    lastRestoredId' = -1,
    lastRestoredDomain' = 0,
    lastRestoredCrcOk' = false,
    lastRestoredSeamOk' = false,
    lastRestoredCowOk' = false,
    restoreSucceeded' = false
  }

  // Crash-atomic write-once seal: sealed cartridges are content-addressed and
  // immutable (never overwritten in place while CoW children may reference them).
  action sealCartridge(cid: int, dom: int, spine: int, cowCnt: int, pid: int, seamOk: bool): bool =
    val writeOnceOk = not(carts.get(cid).sealed)
    val parentSealed = (pid >= 0) and (pid != cid) and carts.get(pid).sealed and (carts.get(pid).domain == dom)
    val canCow = (cowCnt == 0) or parentSealed
    all {
      carts' = if (writeOnceOk and dom > 0 and spine > 0 and seamOk and canCow)
        carts.set(cid, {
          sealed: true, magicOk: true, crcOk: true, domain: dom,
          spineId: spine, conv1dSeamOk: true, cowHeads: cowCnt,
          parentId: if (cowCnt > 0) pid else -1,
          parentHashOk: if (cowCnt > 0) true else false
        })
      else carts,
      lastRestoredId' = lastRestoredId,
      lastRestoredDomain' = lastRestoredDomain,
      lastRestoredCrcOk' = lastRestoredCrcOk,
      lastRestoredSeamOk' = lastRestoredSeamOk,
      lastRestoredCowOk' = lastRestoredCowOk,
      restoreSucceeded' = restoreSucceeded
    }

  // Adversarial storage fault: bit-flip corrupts CRC on disk.
  action corruptOnDisk(cid: int): bool =
    val r = carts.get(cid)
    all {
      carts' = carts.set(cid, { ...r, crcOk: false }),
      lastRestoredId' = lastRestoredId,
      lastRestoredDomain' = lastRestoredDomain,
      lastRestoredCrcOk' = lastRestoredCrcOk,
      lastRestoredSeamOk' = lastRestoredSeamOk,
      lastRestoredCowOk' = lastRestoredCowOk,
      restoreSucceeded' = restoreSucceeded
    }

  // Fail-closed zero-copy mmap restore.
  action restoreCartridge(cid: int, reqDom: int, reqSpine: int): bool =
    val r = carts.get(cid)
    val cowReady = (r.cowHeads == 0) or
                   (r.parentHashOk and r.parentId >= 0 and carts.get(r.parentId).sealed and
                    carts.get(r.parentId).crcOk and carts.get(r.parentId).domain == reqDom)
    val ok = r.sealed and r.magicOk and r.crcOk and reqDom > 0 and
             r.domain == reqDom and r.spineId == reqSpine and
             r.conv1dSeamOk and cowReady
    all {
      carts' = carts,
      lastRestoredId' = if (ok) cid else lastRestoredId,
      lastRestoredDomain' = if (ok) reqDom else lastRestoredDomain,
      lastRestoredCrcOk' = if (ok) r.crcOk else lastRestoredCrcOk,
      lastRestoredSeamOk' = if (ok) r.conv1dSeamOk else lastRestoredSeamOk,
      lastRestoredCowOk' = if (ok) cowReady else lastRestoredCowOk,
      restoreSucceeded' = if (ok) true else restoreSucceeded
    }

  action step = any {
    nondet cid = oneOf(CART_IDS)
    nondet dom = oneOf(Set(0, 1, 2))
    nondet spine = oneOf(Set(0, 10, 20))
    nondet cowCnt = oneOf(Set(0, 128, 394))
    nondet pid = oneOf(Set(-1, 0, 1, 2, 3))
    nondet seamOk = oneOf(Set(true, false))
    sealCartridge(cid, dom, spine, cowCnt, pid, seamOk),

    nondet cid = oneOf(CART_IDS)
    corruptOnDisk(cid),

    nondet cid = oneOf(CART_IDS)
    nondet reqDom = oneOf(Set(0, 1, 2))
    nondet reqSpine = oneOf(Set(0, 10, 20))
    restoreCartridge(cid, reqDom, reqSpine)
  }

  // --- Safety Invariants (REQ-EMMU-8) ---

  val invNoUnsealedRestore =
    (not(restoreSucceeded)) or
    (lastRestoredDomain > 0 and lastRestoredCrcOk and lastRestoredSeamOk and lastRestoredCowOk)

  val invCowParentSameDomain = CART_IDS.forall(c =>
    val r = carts.get(c)
    (not(r.sealed) or r.cowHeads == 0) or
    (r.parentId >= 0 and r.parentId != c and carts.get(r.parentId).domain == r.domain)
  )

  val invAll = invNoUnsealedRestore and invCowParentSameDomain
}
