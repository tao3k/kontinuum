// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: `KontinuumEmmuKvOffheapTcpLaneTransport`
// Runtime Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane`
// Source File: `runtime/emmu-kv/offheap-tcp-lane.ss`
//
// Feature Scope — Structural Context for the Striped TCP + Encrypt-then-MAC
// AEAD Data Plane:
//   - Per-session random 32-bit salt + zero initial 32-bit AES-CTR counter
//   - Per-connection strictly monotonic wire sequence anti-replay firewall
//   - Fail-closed frame gate (magic, reserved==0, known flags, length, IV
//     binding, constant-time HMAC-SHA256, and optional CRC32C-64 audit)
//   - Synchronized server accept/close socket registry & partial-open rollback
//   - Atomic client (closed, inFlight) admission, genuine flush barrier,
//     drain-safe close, non-negative modular lane index, and SHM pin conservation.

package KontinuumEmmuKvOffheapTcpLaneTransport {
  private import ScalarValues::*;

  requirement def SaltedZeroCounterIvUniquenessDef {
    doc /* Every TCP AEAD session binds a random 32-bit session salt, 16-bit lane ID, 48-bit monotonic sequence, and 32-bit zero initial AES-CTR block counter. */
  }

  requirement def MonotonicAntiReplayAndFrameGateDef {
    doc /* Every received frame enforces magic, reserved==0, known flag bits, slotCap ceiling, strict monotonic hdrSeq >= expectedMinSeq, IV sequence/counter binding, constant-time HMAC-SHA256, and optional CRC32C-64 audit before sealing. */
  }

  requirement def SynchronizedServerAcceptCloseLifecycleDef {
    doc /* Server accept registration and exact-once atomic close synchronize on sockMu so accepted sockets are never leaked and post-close frames never seal into dstRing. */
  }

  requirement def AtomicClientAdmissionFlushAndPinConservationDef {
    doc /* Client send-batch atomically checks closed-b and tracks inFlight under flMu, tcp-client-flush! genuinely drains inFlight==0, close drains workers before returning, and unwind-protect conserves SHM pins. */
  }

  part def OffheapTcpDataServer {
    attribute nLanes : Integer;
    attribute requireAead : Boolean;
    attribute requireDigest : Boolean;
    attribute closedFence : Integer;
    attribute expectedMinSeq : Integer;
    attribute replayRejects : Integer;
    attribute authFailures : Integer;
    attribute digestFailures : Integer;
  }

  part def OffheapTcpDataClient {
    attribute nLanes : Integer;
    attribute sessionSalt : Integer;
    attribute closedFence : Integer;
    attribute inFlight : Integer;
    attribute sentSlabs : Integer;
    attribute unpinnedSlabs : Integer;
  }

  part def OffheapTcpLaneEngine {
    part server : OffheapTcpDataServer;
    part client : OffheapTcpDataClient;
  }

  part transportPlane : OffheapTcpLaneEngine;

  requirement saltedIvReq : SaltedZeroCounterIvUniquenessDef;
  requirement antiReplayReq : MonotonicAntiReplayAndFrameGateDef;
  requirement serverLifecycleReq : SynchronizedServerAcceptCloseLifecycleDef;
  requirement clientAdmissionReq : AtomicClientAdmissionFlushAndPinConservationDef;

  satisfy saltedIvReq by transportPlane.client;
  satisfy antiReplayReq by transportPlane.server;
  satisfy serverLifecycleReq by transportPlane.server;
  satisfy clientAdmissionReq by transportPlane.client;
}
