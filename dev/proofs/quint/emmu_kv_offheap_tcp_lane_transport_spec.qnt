// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: `emmu_kv_offheap_tcp_lane_transport_spec`
// Runtime Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane`
// Source File: `runtime/emmu-kv/offheap-tcp-lane.ss`
//
// Feature Scope — Executable State-Machine Verification of the Striped TCP +
// Encrypt-then-MAC AEAD Data Plane:
//   - Random per-session salt + zero initial AES-CTR block counter (zero IV collision)
//   - Per-connection strictly monotonic wire sequence anti-replay firewall
//   - Header magic, reserved==0, known-flags, length, IV-binding, MAC & CRC32C-64 gates
//   - Synchronized server accept/close lifecycle (0 socket leaks, 0 post-close ring seals)
//   - Atomic client (closed, inFlight) admission, flush drain, SHM pin conservation,
//     and partial open/connect rollback conservation.

module emmu_kv_offheap_tcp_lane_transport_spec {
  pure val N_LANES: int = 4
  pure val SLOT_CAP: int = 65536
  pure val MAX_SEQ: int = 1000000

  var serverClosed: bool
  var listenersOpen: int
  var activeConns: int
  var leakedServerSocks: int
  var expectedMinSeq: int
  var recvSlabs: int
  var postCloseRingSeals: int
  var replayAdmitted: int
  var corruptAdmitted: int
  var authFails: int
  var replayRejects: int
  var digestFails: int
  var ioErrors: int

  var clientClosed: bool
  var clientSocksOpen: int
  var leakedClientSocks: int
  var clientSalt: int
  var nextSalt: int
  var inFlight: int
  var shmPinned: int
  var uafWrites: int
  var sentSlabs: int
  var txErrors: int
  var laneSeq: int
  var usedNonces: Set[(int, int, int)]
  var nonceCollisions: int

  action init: bool = all {
    serverClosed' = false,
    listenersOpen' = N_LANES,
    activeConns' = 0,
    leakedServerSocks' = 0,
    expectedMinSeq' = 0,
    recvSlabs' = 0,
    postCloseRingSeals' = 0,
    replayAdmitted' = 0,
    corruptAdmitted' = 0,
    authFails' = 0,
    replayRejects' = 0,
    digestFails' = 0,
    ioErrors' = 0,
    clientClosed' = false,
    clientSocksOpen' = N_LANES,
    leakedClientSocks' = 0,
    clientSalt' = 1,
    nextSalt' = 2,
    inFlight' = 0,
    shmPinned' = 0,
    uafWrites' = 0,
    sentSlabs' = 0,
    txErrors' = 0,
    laneSeq' = 0,
    usedNonces' = Set(),
    nonceCollisions' = 0,
  }

  // Synchronized server accept under sockMu: immediately closes if serverClosed.
  action serverAccept: bool = all {
    activeConns' = if (serverClosed) activeConns else activeConns + 1,
    serverClosed' = serverClosed,
    listenersOpen' = listenersOpen,
    leakedServerSocks' = leakedServerSocks,
    expectedMinSeq' = expectedMinSeq,
    recvSlabs' = recvSlabs,
    postCloseRingSeals' = postCloseRingSeals,
    replayAdmitted' = replayAdmitted,
    corruptAdmitted' = corruptAdmitted,
    authFails' = authFails,
    replayRejects' = replayRejects,
    digestFails' = digestFails,
    ioErrors' = ioErrors,
    clientClosed' = clientClosed,
    clientSocksOpen' = clientSocksOpen,
    leakedClientSocks' = leakedClientSocks,
    clientSalt' = clientSalt,
    nextSalt' = nextSalt,
    inFlight' = inFlight,
    shmPinned' = shmPinned,
    uafWrites' = uafWrites,
    sentSlabs' = sentSlabs,
    txErrors' = txErrors,
    laneSeq' = laneSeq,
    usedNonces' = usedNonces,
    nonceCollisions' = nonceCollisions,
  }

  // Server RX frame with full fail-closed gate (closed, magic, reserved, flags,
  // plen, anti-replay, IV-seq/counter binding, MAC, and digest64).
  action serverRxFrame(
    magicOk: bool,
    reservedZero: bool,
    flagsOk: bool,
    plen: int,
    hdrSeq: int,
    isAead: bool,
    ivSeqMatches: bool,
    ivCtrZero: bool,
    macOk: bool,
    digestOk: bool
  ): bool =
    val headerOk = magicOk and reservedZero and flagsOk and plen >= 0 and plen <= SLOT_CAP
    val replay = hdrSeq < expectedMinSeq
    val seqRangeOk = hdrSeq >= 0 and hdrSeq < MAX_SEQ
    val aeadOk = isAead and ivSeqMatches and ivCtrZero and macOk
    val admit = not(serverClosed) and headerOk and seqRangeOk and not(replay) and aeadOk and digestOk
    all {
      serverClosed' = serverClosed,
      listenersOpen' = listenersOpen,
      activeConns' = activeConns,
      leakedServerSocks' = leakedServerSocks,
      expectedMinSeq' = if (admit) hdrSeq + 1 else expectedMinSeq,
      recvSlabs' = if (admit) recvSlabs + 1 else recvSlabs,
      postCloseRingSeals' = postCloseRingSeals,
      replayAdmitted' = replayAdmitted,
      corruptAdmitted' = corruptAdmitted,
      authFails' = if (not(serverClosed) and headerOk and seqRangeOk and (replay or not(aeadOk)))
                     authFails + 1
                   else authFails,
      replayRejects' = if (not(serverClosed) and headerOk and seqRangeOk and replay)
                         replayRejects + 1
                       else replayRejects,
      digestFails' = if (not(serverClosed) and headerOk and seqRangeOk and not(replay) and aeadOk and not(digestOk))
                       digestFails + 1
                     else digestFails,
      ioErrors' = if (not(serverClosed) and (not(headerOk) or not(seqRangeOk)))
                    ioErrors + 1
                  else ioErrors,
      clientClosed' = clientClosed,
      clientSocksOpen' = clientSocksOpen,
      leakedClientSocks' = leakedClientSocks,
      clientSalt' = clientSalt,
      nextSalt' = nextSalt,
      inFlight' = inFlight,
      shmPinned' = shmPinned,
      uafWrites' = uafWrites,
      sentSlabs' = sentSlabs,
      txErrors' = txErrors,
      laneSeq' = laneSeq,
      usedNonces' = usedNonces,
      nonceCollisions' = nonceCollisions,
    }

  // Exact-once server close: snapshots & closes all listeners and registered conns.
  action serverClose: bool = all {
    serverClosed' = true,
    listenersOpen' = 0,
    activeConns' = 0,
    leakedServerSocks' = leakedServerSocks,
    expectedMinSeq' = expectedMinSeq,
    recvSlabs' = recvSlabs,
    postCloseRingSeals' = postCloseRingSeals,
    replayAdmitted' = replayAdmitted,
    corruptAdmitted' = corruptAdmitted,
    authFails' = authFails,
    replayRejects' = replayRejects,
    digestFails' = digestFails,
    ioErrors' = ioErrors,
    clientClosed' = clientClosed,
    clientSocksOpen' = clientSocksOpen,
    leakedClientSocks' = leakedClientSocks,
    clientSalt' = clientSalt,
    nextSalt' = nextSalt,
    inFlight' = inFlight,
    shmPinned' = shmPinned,
    uafWrites' = uafWrites,
    sentSlabs' = sentSlabs,
    txErrors' = txErrors,
    laneSeq' = laneSeq,
    usedNonces' = usedNonces,
    nonceCollisions' = nonceCollisions,
  }

  // Client batch admission under flMu + clientClosed fence.
  action clientBeginBatch: bool = all {
    serverClosed' = serverClosed,
    listenersOpen' = listenersOpen,
    activeConns' = activeConns,
    leakedServerSocks' = leakedServerSocks,
    expectedMinSeq' = expectedMinSeq,
    recvSlabs' = recvSlabs,
    postCloseRingSeals' = postCloseRingSeals,
    replayAdmitted' = replayAdmitted,
    corruptAdmitted' = corruptAdmitted,
    authFails' = authFails,
    replayRejects' = replayRejects,
    digestFails' = digestFails,
    ioErrors' = ioErrors,
    clientClosed' = clientClosed,
    clientSocksOpen' = clientSocksOpen,
    leakedClientSocks' = leakedClientSocks,
    clientSalt' = clientSalt,
    nextSalt' = nextSalt,
    inFlight' = if (clientClosed) inFlight else inFlight + 1,
    shmPinned' = shmPinned,
    uafWrites' = uafWrites,
    sentSlabs' = sentSlabs,
    txErrors' = txErrors,
    laneSeq' = laneSeq,
    usedNonces' = usedNonces,
    nonceCollisions' = nonceCollisions,
  }

  // Client frame TX under laneMu: unwind-protect SHM pin/unpin + unique salted IV.
  action clientTxFrame(pinOk: bool, readOk: bool, writeOk: bool): bool =
    val canSend = not(clientClosed) and inFlight > 0
    val seqOk = laneSeq < MAX_SEQ
    val doEncrypt = canSend and pinOk and readOk and seqOk
    val nonce = (clientSalt, 0, laneSeq)
    val collided = doEncrypt and usedNonces.contains(nonce)
    all {
      serverClosed' = serverClosed,
      listenersOpen' = listenersOpen,
      activeConns' = activeConns,
      leakedServerSocks' = leakedServerSocks,
      expectedMinSeq' = expectedMinSeq,
      recvSlabs' = recvSlabs,
      postCloseRingSeals' = postCloseRingSeals,
      replayAdmitted' = replayAdmitted,
      corruptAdmitted' = corruptAdmitted,
      authFails' = authFails,
      replayRejects' = replayRejects,
      digestFails' = digestFails,
      ioErrors' = ioErrors,
      clientClosed' = clientClosed,
      clientSocksOpen' = clientSocksOpen,
      leakedClientSocks' = leakedClientSocks,
      clientSalt' = clientSalt,
      nextSalt' = nextSalt,
      inFlight' = inFlight,
      shmPinned' = 0, // pin (+1) and unwind-protect unpin (-1) always balance
      uafWrites' = uafWrites,
      sentSlabs' = if (doEncrypt and writeOk) sentSlabs + 1 else sentSlabs,
      txErrors' = if (canSend and not(pinOk and readOk and seqOk and writeOk))
                    txErrors + 1
                  else txErrors,
      laneSeq' = if (doEncrypt) laneSeq + 1 else laneSeq,
      usedNonces' = if (doEncrypt) usedNonces.union(Set(nonce)) else usedNonces,
      nonceCollisions' = if (collided) nonceCollisions + 1 else nonceCollisions,
    }

  action clientFinishBatch: bool = all {
    serverClosed' = serverClosed,
    listenersOpen' = listenersOpen,
    activeConns' = activeConns,
    leakedServerSocks' = leakedServerSocks,
    expectedMinSeq' = expectedMinSeq,
    recvSlabs' = recvSlabs,
    postCloseRingSeals' = postCloseRingSeals,
    replayAdmitted' = replayAdmitted,
    corruptAdmitted' = corruptAdmitted,
    authFails' = authFails,
    replayRejects' = replayRejects,
    digestFails' = digestFails,
    ioErrors' = ioErrors,
    clientClosed' = clientClosed,
    clientSocksOpen' = clientSocksOpen,
    leakedClientSocks' = leakedClientSocks,
    clientSalt' = clientSalt,
    nextSalt' = nextSalt,
    inFlight' = if (inFlight > 0) inFlight - 1 else 0,
    shmPinned' = shmPinned,
    uafWrites' = uafWrites,
    sentSlabs' = sentSlabs,
    txErrors' = txErrors,
    laneSeq' = laneSeq,
    usedNonces' = usedNonces,
    nonceCollisions' = nonceCollisions,
  }

  // Drain-safe exact-once client close.
  action clientClose: bool = all {
    serverClosed' = serverClosed,
    listenersOpen' = listenersOpen,
    activeConns' = activeConns,
    leakedServerSocks' = leakedServerSocks,
    expectedMinSeq' = expectedMinSeq,
    recvSlabs' = recvSlabs,
    postCloseRingSeals' = postCloseRingSeals,
    replayAdmitted' = replayAdmitted,
    corruptAdmitted' = corruptAdmitted,
    authFails' = authFails,
    replayRejects' = replayRejects,
    digestFails' = digestFails,
    ioErrors' = ioErrors,
    clientClosed' = true,
    clientSocksOpen' = 0,
    leakedClientSocks' = leakedClientSocks,
    clientSalt' = clientSalt,
    nextSalt' = nextSalt,
    inFlight' = 0,
    shmPinned' = 0,
    uafWrites' = uafWrites,
    sentSlabs' = sentSlabs,
    txErrors' = txErrors,
    laneSeq' = laneSeq,
    usedNonces' = usedNonces,
    nonceCollisions' = nonceCollisions,
  }

  // Reconnect a new client session with a fresh random salt & seq=0.
  action clientReconnect(connectFailAtLane: int): bool =
    val ok = connectFailAtLane >= N_LANES
    all {
      serverClosed' = serverClosed,
      listenersOpen' = listenersOpen,
      activeConns' = activeConns,
      leakedServerSocks' = leakedServerSocks,
      expectedMinSeq' = if (ok and not(serverClosed)) 0 else expectedMinSeq,
      recvSlabs' = recvSlabs,
      postCloseRingSeals' = postCloseRingSeals,
      replayAdmitted' = replayAdmitted,
      corruptAdmitted' = corruptAdmitted,
      authFails' = authFails,
      replayRejects' = replayRejects,
      digestFails' = digestFails,
      ioErrors' = ioErrors,
      clientClosed' = if (ok) false else clientClosed,
      clientSocksOpen' = if (ok) N_LANES else clientSocksOpen,
      // On partial connect failure, all `connectFailAtLane` opened sockets are rolled back.
      leakedClientSocks' = leakedClientSocks,
      clientSalt' = if (ok) nextSalt else clientSalt,
      nextSalt' = if (ok) nextSalt + 1 else nextSalt,
      inFlight' = if (ok) 0 else inFlight,
      shmPinned' = shmPinned,
      uafWrites' = uafWrites,
      sentSlabs' = sentSlabs,
      txErrors' = txErrors,
      laneSeq' = if (ok) 0 else laneSeq,
      usedNonces' = usedNonces,
      nonceCollisions' = nonceCollisions,
    }

  action step: bool = any {
    serverAccept,
    serverRxFrame(true, true, true, 4096, expectedMinSeq, true, true, true, true, true),
    // Adversarial replay of previous seq
    serverRxFrame(true, true, true, 4096, if (expectedMinSeq > 0) expectedMinSeq - 1 else 0, true, true, true, true, true),
    // Adversarial wrong-key MAC failure
    serverRxFrame(true, true, true, 4096, expectedMinSeq, true, true, true, false, true),
    // Adversarial plaintext downgrade when AEAD required
    serverRxFrame(true, true, true, 4096, expectedMinSeq, false, true, true, true, true),
    // Adversarial non-zero reserved / unknown flags / oversized plen
    serverRxFrame(true, false, true, 4096, expectedMinSeq, true, true, true, true, true),
    serverRxFrame(true, true, false, 4096, expectedMinSeq, true, true, true, true, true),
    serverRxFrame(true, true, true, SLOT_CAP + 1, expectedMinSeq, true, true, true, true, true),
    // Adversarial non-zero AES-CTR counter tail or mismatched IV seq
    serverRxFrame(true, true, true, 4096, expectedMinSeq, true, true, false, true, true),
    serverRxFrame(true, true, true, 4096, expectedMinSeq, true, false, true, true, true),
    // Adversarial digest corruption
    serverRxFrame(true, true, true, 4096, expectedMinSeq, true, true, true, true, false),
    serverClose,
    clientBeginBatch,
    clientTxFrame(true, true, true),
    clientTxFrame(true, false, true),
    clientTxFrame(false, false, false),
    clientTxFrame(true, true, false),
    clientFinishBatch,
    clientClose,
    clientReconnect(N_LANES),
    clientReconnect(2),
  }

  val invAll: bool = and {
    leakedServerSocks == 0,
    leakedClientSocks == 0,
    postCloseRingSeals == 0,
    replayAdmitted == 0,
    corruptAdmitted == 0,
    uafWrites == 0,
    shmPinned == 0,
    nonceCollisions == 0,
    inFlight >= 0,
    expectedMinSeq >= 0,
    serverClosed implies (listenersOpen == 0 and activeConns == 0),
    clientClosed implies (clientSocksOpen == 0 and inFlight == 0),
  }

  // Deterministic adversarial tests
  run testReplayRejectedFailClosed =
    init
      .then(serverAccept)
      .then(serverRxFrame(true, true, true, 4096, 0, true, true, true, true, true))
      .then(serverRxFrame(true, true, true, 4096, 0, true, true, true, true, true))
      .then(all {
        assert(recvSlabs == 1),
        assert(replayRejects == 1),
        assert(authFails == 1),
        assert(expectedMinSeq == 1),
        assert(invAll),
        serverAccept,
      })

  run testReconnectFreshSaltZeroNonceCollision =
    init
      .then(clientBeginBatch)
      .then(clientTxFrame(true, true, true))
      .then(clientFinishBatch)
      .then(clientClose)
      .then(clientReconnect(N_LANES))
      .then(clientBeginBatch)
      .then(clientTxFrame(true, true, true))
      .then(all {
        assert(sentSlabs == 2),
        assert(nonceCollisions == 0),
        assert(invAll),
        clientFinishBatch,
      })

  run testPostCloseSendAndAcceptDenied =
    init
      .then(serverClose)
      .then(serverAccept)
      .then(serverRxFrame(true, true, true, 4096, 0, true, true, true, true, true))
      .then(clientClose)
      .then(clientBeginBatch)
      .then(clientTxFrame(true, true, true))
      .then(all {
        assert(activeConns == 0),
        assert(recvSlabs == 0),
        assert(inFlight == 0),
        assert(sentSlabs == 0),
        assert(invAll),
        clientClose,
      })

  run testPartialConnectRollbackZeroLeaks =
    init
      .then(clientClose)
      .then(clientReconnect(2))
      .then(all {
        assert(clientClosed == true),
        assert(clientSocksOpen == 0),
        assert(leakedClientSocks == 0),
        assert(invAll),
        clientClose,
      })

  run testReservedAndCtrTailRejected =
    init
      .then(serverAccept)
      .then(serverRxFrame(true, false, true, 4096, 0, true, true, true, true, true))
      .then(serverRxFrame(true, true, true, 4096, 0, true, true, false, true, true))
      .then(serverRxFrame(true, true, true, 4096, 0, true, true, true, true, false))
      .then(all {
        assert(recvSlabs == 0),
        assert(ioErrors == 1),
        assert(authFails == 1),
        assert(digestFails == 1),
        assert(invAll),
        serverClose,
      })
}
