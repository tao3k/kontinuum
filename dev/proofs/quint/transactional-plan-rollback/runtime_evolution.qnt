// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module live_evolution {
  // Formal protocol model for Kontinuum four-plane Live Evolution + Marlin Agent CORE
  // candidate delivery envelope.
  // Models:
  //   1. Atomic POO EngineRevision publication (EpochHandle)
  //   2. Graph-KV ProducerDigest-gated prefix reuse & independent ticket retirement
  //   3. Dual-revision live rollout vs protected peer-B budget (Adversary 1)
  //   4. Isolated fail-closed eval worker for unverified Marlin native binaries (Adversary 3)
  //   5. Cross-epoch ClauseCut migration guard & SRFI-226 one-shot linearity (Adversary 4)

  type Epoch = {
    epochId: int,
    producer: int,
    parserRev: int,
    domain: str,       // "managedLogic" | "nativeProd" | "nativeEval"
    certified: bool,
    workspaceCost: int
  }

  type KvRoot = {
    rootId: int,
    producer: int
  }

  type Ticket = {
    ticketId: int,
    epochId: int,
    producer: int,
    parserRev: int,
    rootId: int,
    cutMigratable: bool,
    isPeerB: bool,
    cells: int
  }

  type EvalWorker = {
    healthy: bool,
    activeSha: int,
    weightsIntact: bool
  }

  type CommitRecord = {
    ticketId: int,
    epochId: int,
    producer: int,
    rootProducer: int,
    migrated: bool,
    cutMigratable: bool
  }

  pure val TOTAL_CELLS = 12
  pure val PEER_B_RESERVE = 3

  // Pure admissibility predicates matching Lean (LiveEvolutionChoice & LiveEvolutionActorHandoff)
  pure def prodDomainOk(e: Epoch): bool =
    e.domain == "managedLogic" or (e.domain == "nativeProd" and e.certified)

  pure def kvReusable(r: KvRoot, e: Epoch): bool =
    r.producer == e.producer

  pure def liveRolloutBudgetOk(free: int, extraWorkspace: int, peerBActive: bool): bool =
    if (peerBActive) (free - extraWorkspace >= PEER_B_RESERVE)
    else (free - extraWorkspace >= 0)

  pure def cutAdoptionOk(t: Ticket, cur: Epoch): bool =
    (t.epochId == cur.epochId and t.parserRev == cur.parserRev) or t.cutMigratable

  // Mutable protocol state for bounded model checking
  var activeEpoch: Epoch
  var nextTicketId: int
  var freeCells: int
  var roots: Set[KvRoot]
  var tickets: Set[Ticket]
  var retiredOneShots: Set[int]
  var commits: Set[CommitRecord]
  var evalWorker: EvalWorker
  var peerBProtected: bool

  pure def rootById(rs: Set[KvRoot], rid: int): KvRoot =
    rs.fold({ rootId: -1, producer: -1 }, (acc, r) => if (r.rootId == rid) r else acc)

  pure def leaseCount(ts: Set[Ticket], rid: int): int =
    ts.filter(t => t.rootId == rid).size()

  action init = all {
    activeEpoch' = {
      epochId: 1, producer: 100, parserRev: 1,
      domain: "managedLogic", certified: true, workspaceCost: 1
    },
    nextTicketId' = 1,
    freeCells' = TOTAL_CELLS - 1,
    roots' = Set(
      { rootId: 10, producer: 100 },
      { rootId: 20, producer: 200 }
    ),
    tickets' = Set(),
    retiredOneShots' = Set(),
    commits' = Set(),
    evalWorker' = { healthy: true, activeSha: 0, weightsIntact: true },
    peerBProtected' = true
  }

  // Admit a branch ticket under activeEpoch, reusing a Graph-KV root ONLY when
  // ProducerDigest matches (Adversary 2 guard) and preserving peer-B reserve.
  action admitTicket(rid: int, isB: bool, migratable: bool): bool = {
    val r = rootById(roots, rid)
    val cost = 2
    val budgetOk =
      if (isB) (freeCells >= cost)
      else (not(peerBProtected) and freeCells >= cost) or (freeCells - cost >= PEER_B_RESERVE)
    all {
      nextTicketId <= 6,
      r.rootId == rid,
      kvReusable(r, activeEpoch),
      budgetOk,
      tickets' = tickets.union(Set({
        ticketId: nextTicketId,
        epochId: activeEpoch.epochId,
        producer: activeEpoch.producer,
        parserRev: activeEpoch.parserRev,
        rootId: rid,
        cutMigratable: migratable,
        isPeerB: isB,
        cells: cost
      })),
      nextTicketId' = nextTicketId + 1,
      freeCells' = freeCells - cost,
      activeEpoch' = activeEpoch,
      roots' = roots,
      retiredOneShots' = retiredOneShots,
      commits' = commits,
      evalWorker' = evalWorker,
      peerBProtected' = peerBProtected
    }
  }

  // Publish a new EngineRevision into the production EpochHandle.
  // Rejects unverified native artifacts and rejects rollout if dual-revision
  // workspace surge violates peer-B reserve (Adversary 1 & 3).
  action publishRevision(nextProducer: int, nextParser: int, dom: str, cert: bool, extraWs: int): bool = {
    val cand = {
      epochId: activeEpoch.epochId + 1,
      producer: nextProducer,
      parserRev: nextParser,
      domain: dom,
      certified: cert,
      workspaceCost: activeEpoch.workspaceCost + extraWs
    }
    all {
      activeEpoch.epochId < 4,
      prodDomainOk(cand),
      liveRolloutBudgetOk(freeCells, extraWs, peerBProtected),
      activeEpoch' = cand,
      freeCells' = freeCells - extraWs,
      nextTicketId' = nextTicketId,
      roots' = roots,
      tickets' = tickets,
      retiredOneShots' = retiredOneShots,
      commits' = commits,
      evalWorker' = evalWorker,
      peerBProtected' = peerBProtected
    }
  }

  // Retire an in-flight ticket at an actor safe point:
  // - One-shot cell is consumed linearly (never twice)
  // - If cutAdoptionOk(t, activeEpoch), commit result; otherwise drain/reject cleanly
  //   without cross-epoch skew (Adversary 4), always releasing cells & KV lease.
  action retireTicket(t: Ticket): bool = {
    val r = rootById(roots, t.rootId)
    val adopted = cutAdoptionOk(t, activeEpoch)
    val migrated = not(t.epochId == activeEpoch.epochId and t.parserRev == activeEpoch.parserRev)
    all {
      tickets.contains(t),
      not(retiredOneShots.contains(t.ticketId)),
      tickets' = tickets.exclude(Set(t)),
      retiredOneShots' = retiredOneShots.union(Set(t.ticketId)),
      freeCells' = freeCells + t.cells,
      commits' = if (adopted) commits.union(Set({
        ticketId: t.ticketId,
        epochId: activeEpoch.epochId,
        producer: t.producer,
        rootProducer: r.producer,
        migrated: migrated,
        cutMigratable: t.cutMigratable
      })) else commits,
      activeEpoch' = activeEpoch,
      nextTicketId' = nextTicketId,
      roots' = roots,
      evalWorker' = evalWorker,
      peerBProtected' = peerBProtected
    }
  }

  // Marlin Agent CORE submits an unverified native candidate to the isolated eval worker.
  action sandboxEvalCandidate(sha: int): bool = all {
    evalWorker.healthy,
    evalWorker.weightsIntact,
    sha > 0,
    evalWorker' = { ...evalWorker, activeSha: sha },
    activeEpoch' = activeEpoch,
    nextTicketId' = nextTicketId,
    freeCells' = freeCells,
    roots' = roots,
    tickets' = tickets,
    retiredOneShots' = retiredOneShots,
    commits' = commits,
    peerBProtected' = peerBProtected
  }

  // Hardware fault / weight-integrity breach on isolated eval worker trips fail-closed latch.
  action tripEvalFault: bool = all {
    evalWorker.healthy,
    evalWorker' = { healthy: false, activeSha: 0, weightsIntact: false },
    activeEpoch' = activeEpoch,
    nextTicketId' = nextTicketId,
    freeCells' = freeCells,
    roots' = roots,
    tickets' = tickets,
    retiredOneShots' = retiredOneShots,
    commits' = commits,
    peerBProtected' = peerBProtected
  }

  // Destroy and recreate a fresh isolated eval worker from read-only weights.
  action recreateEvalWorker: bool = all {
    not(evalWorker.healthy),
    evalWorker' = { healthy: true, activeSha: 0, weightsIntact: true },
    activeEpoch' = activeEpoch,
    nextTicketId' = nextTicketId,
    freeCells' = freeCells,
    roots' = roots,
    tickets' = tickets,
    retiredOneShots' = retiredOneShots,
    commits' = commits,
    peerBProtected' = peerBProtected
  }

  action step = any {
    nondet rid = oneOf(Set(10, 20))
    nondet isB = oneOf(Set(true, false))
    nondet mig = oneOf(Set(true, false))
    admitTicket(rid, isB, mig),
    nondet prod = oneOf(Set(100, 200))
    nondet pRev = oneOf(Set(1, 2))
    nondet dom = oneOf(Set("managedLogic", "nativeProd", "nativeEval"))
    nondet cert = oneOf(Set(true, false))
    nondet ws = oneOf(Set(0, 1))
    publishRevision(prod, pRev, dom, cert, ws),
    nondet t = oneOf(tickets)
    retireTicket(t),
    nondet sha = oneOf(Set(101, 202))
    sandboxEvalCandidate(sha),
    tripEvalFault,
    recreateEvalWorker
  }

  // === Formal Safety Invariants ===
  val invProdNeverUnverified = prodDomainOk(activeEpoch)

  val invNoContaminatedKv =
    tickets.forall(t => rootById(roots, t.rootId).producer == t.producer) and
    commits.forall(c => c.rootProducer == c.producer)

  val invNoCrossEpochSkew =
    commits.forall(c => not(c.migrated) or c.cutMigratable)

  val invPeerBReserveHonored =
    freeCells >= 0 and
    (not(peerBProtected) or tickets.exists(t => t.isPeerB) or freeCells >= PEER_B_RESERVE)

  val invOneShotDisjoint =
    tickets.forall(t => not(retiredOneShots.contains(t.ticketId)))

  val invFaultedWorkerFailClosed =
    evalWorker.healthy or (evalWorker.activeSha == 0)

  val invAll = and {
    invProdNeverUnverified,
    invNoContaminatedKv,
    invNoCrossEpochSkew,
    invPeerBReserveHonored,
    invOneShotDisjoint,
    invFaultedWorkerFailClosed
  }

  // === Deterministic Protocol & Adversarial Mutant Negative-Control Tests ===

  run dualRevisionSafeDrainTest = {
    init
    .then(admitTicket(10, false, false))          // Ticket 1 on epoch 1 (producer 100, non-migratable)
    .then(admitTicket(10, true, true))            // Ticket 2 (Peer B) on epoch 1 (migratable)
    .then(publishRevision(200, 2, "nativeProd", true, 1)) // Epoch 2 (certified, producer 200)
    .then(admitTicket(20, false, true))           // Ticket 3 on epoch 2 using producer-200 root
    .then(all {
      // Ticket 1 and Ticket 3 coexist safely on distinct Graph-KV roots
      assert(invAll),
      assert(leaseCount(tickets, 10) == 2),
      assert(leaseCount(tickets, 20) == 1),
      retireTicket({
        ticketId: 1, epochId: 1, producer: 100, parserRev: 1,
        rootId: 10, cutMigratable: false, isPeerB: false, cells: 2
      })
    })
    .then(all {
      // Non-migratable ticket 1 drained without committing skewed output
      assert(invAll),
      assert(commits.size() == 0),
      retireTicket({
        ticketId: 2, epochId: 1, producer: 100, parserRev: 1,
        rootId: 10, cutMigratable: true, isPeerB: true, cells: 2
      })
    })
    .then(all {
      // Migratable peer-B ticket 2 committed cleanly; root 10 lease count reached 0
      assert(invAll),
      assert(commits.size() == 1),
      assert(leaseCount(tickets, 10) == 0),
      activeEpoch' = activeEpoch, nextTicketId' = nextTicketId, freeCells' = freeCells,
      roots' = roots, tickets' = tickets, retiredOneShots' = retiredOneShots,
      commits' = commits, evalWorker' = evalWorker, peerBProtected' = peerBProtected
    })
  }

  run evalSandboxFaultIsolationTest = {
    init
    .then(sandboxEvalCandidate(101))
    .then(tripEvalFault)
    .then(all {
      // Faulted worker latches closed while production epoch stays completely intact
      assert(invAll),
      assert(not(evalWorker.healthy)),
      assert(evalWorker.activeSha == 0),
      assert(activeEpoch.epochId == 1),
      recreateEvalWorker
    })
    .then(sandboxEvalCandidate(202))
    .then(all {
      assert(invAll),
      assert(evalWorker.activeSha == 202),
      activeEpoch' = activeEpoch, nextTicketId' = nextTicketId, freeCells' = freeCells,
      roots' = roots, tickets' = tickets, retiredOneShots' = retiredOneShots,
      commits' = commits, evalWorker' = evalWorker, peerBProtected' = peerBProtected
    })
  }

  // Adversarial Negative Controls (Mutants): verify each guard catches its exact fault.
  run adversarialMutantsCaughtTest = assert({
    val prodEpoch = { epochId: 2, producer: 200, parserRev: 2, domain: "nativeProd", certified: true, workspaceCost: 2 }
    val uncertNative = { epochId: 2, producer: 200, parserRev: 2, domain: "nativeProd", certified: false, workspaceCost: 2 }
    val evalNative = { epochId: 2, producer: 200, parserRev: 2, domain: "nativeEval", certified: true, workspaceCost: 2 }
    val oldRoot = { rootId: 10, producer: 100 }
    val newRoot = { rootId: 20, producer: 200 }
    val staleNonMig = { ticketId: 1, epochId: 1, producer: 100, parserRev: 1, rootId: 10, cutMigratable: false, isPeerB: false, cells: 2 }
    val staleMig = { ...staleNonMig, cutMigratable: true }
    and {
      // Mutant 1: unverified or sandbox native candidate rejected from prod
      prodDomainOk(prodEpoch),
      not(prodDomainOk(uncertNative)),
      not(prodDomainOk(evalNative)),
      // Mutant 2: contaminated Graph-KV prefix rejected on ProducerDigest mismatch
      not(kvReusable(oldRoot, prodEpoch)),
      kvReusable(newRoot, prodEpoch),
      // Mutant 3: live rollout rejected when workspace surge violates peer-B reserve
      not(liveRolloutBudgetOk(3, 1, true)),
      liveRolloutBudgetOk(4, 1, true),
      // Mutant 4: non-migratable stale-parser cut rejected across epoch change
      not(cutAdoptionOk(staleNonMig, prodEpoch)),
      cutAdoptionOk(staleMig, prodEpoch)
    }
  })
}
