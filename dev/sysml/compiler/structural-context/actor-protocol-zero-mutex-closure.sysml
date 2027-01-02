// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: dev/sysml/compiler/structural-context/actor-protocol-zero-mutex-closure
// Feature:   ActorProtocolZeroMutexClosure

package KontinuumActorProtocolZeroMutexClosure {
  private import ScalarValues::*;

  part def SingleFlightShardedCasForest {
    attribute rawMutexCount : Integer = 0;
    attribute shardCount : Integer = 64;
    attribute usesTwoPhaseMemoRecheck : Boolean = true;
    attribute usesInlineAtomics : Boolean = true;
  }

  part def MerkleKvLockFreeIndex {
    attribute rawMutexCount : Integer = 0;
    attribute chainShardCount : Integer = 32;
    attribute usesConcurrentTableUpdateCas : Boolean = true;
    attribute usesMonotonicShrinkCas : Boolean = true;
  }

  part def OffheapSessionActorAndCasSnap {
    attribute rawMutexCount : Integer = 0;
    attribute acceptorSingleOwnerActor : Boolean = true;
    attribute clientSnapAtomicSwap : Boolean = true;
    attribute zeroLeakedClientsOnCloseRace : Boolean = true;
  }

  part def EnsembleHostLockFreeDirectory {
    attribute rawMutexCount : Integer = 0;
    attribute peerAddrsConcurrentTable : Boolean = true;
    attribute inlineCasLists : Boolean = true;
    attribute exactOnceDisconnectHook : Boolean = true;
  }

  part def ClusterPlacementLockFreeRegistry {
    attribute rawMutexCount : Integer = 0;
    attribute inlineCasWorkerList : Boolean = true;
    attribute monotonicCasMaxWorkerEpoch : Boolean = true;
    attribute usesWaitFreeAffinityDirectory : Boolean = true;
  }

  part def ActorProtocolPlaneZeroMutexClosure {
    attribute totalActorProtocolMutexes : Integer = 0;
    attribute totalMutexGuardImports : Integer = 0;
    attribute maxActorProtocolModuleLines : Integer = 650;
    attribute rawSpawnCount : Integer = 0;
    attribute legacyThreadReceiveCount : Integer = 0;
    attribute productionCondvarCount : Integer = 0;
  }

  requirement def <'REQ-APZMC-1'> SingleFlightZeroMutexShardedCasReq {
    doc /* single-flight-forest.ss eliminates kont-sf-forest mutex and boxed counters via 64-shard inline struct-atomic-cas! election, retract-snap join-semilattice, and 2-phase memo publish+recheck. */
  }

  requirement def <'REQ-APZMC-2'> MerkleKvZeroMutexIndexReq {
    doc /* merkle-kv-prefix.ss eliminates kont-mkv-index mutex and boxed counters via 32-shard CAS chain registry, ConcurrentTable atomic update!, watermark-snap lattice, and monotonic validLen CAS-min. */
  }

  requirement def <'REQ-APZMC-3'> OffheapSessionZeroMutexReq {
    doc /* offheap-session.ss eliminates both kont-oh-acceptor and kont-oh-cli-sess mutexes via single-owner Actor teardown + ConcurrentTable peer-servers and atomic CAS snapshot rekey-vs-close. */
  }

  requirement def <'REQ-APZMC-4'> EnsembleHostZeroMutexDirectoryReq {
    doc /* ensemble-host.ss and ensemble-peer-rx.ss eliminate kont-ehost mutex via ConcurrentTable peer-addrs, inline CAS immutable list slots, and exact-once CAS disconnect hook removal. */
  }

  requirement def <'REQ-APZMC-5'> ClusterPlacementZeroMutexRegistryReq {
    doc /* cluster-router.ss, cluster-placement.ss, cluster-race-quorum-dispatch.ss, and pd-handoff.ss eliminate kont-cluster mutex via inline CAS workers list, wait-free AffinityDirectory, monotonic CAS-max worker epoch sync, and inline CAS fallback pool. */
  }

  requirement def <'REQ-APZMC-6'> PlaneWideZeroMutexClosureReq {
    doc /* All 76 modules across server/actor-protocol/ maintain zero make-mutex calls, zero :std/sync/mutex-guard imports, zero raw spawn/thread-receive/condvars, and <= 650 lines per module. */
  }

  part closureSystem {
    part sf : SingleFlightShardedCasForest;
    part mkv : MerkleKvLockFreeIndex;
    part oh : OffheapSessionActorAndCasSnap;
    part eh : EnsembleHostLockFreeDirectory;
    part cr : ClusterPlacementLockFreeRegistry;
    part plane : ActorProtocolPlaneZeroMutexClosure;
  }

  calc def Audit {
    in sfMutex : Integer;
    in mkvMutex : Integer;
    in ohMutex : Integer;
    in ehMutex : Integer;
    in crMutex : Integer;
    in guardImports : Integer;
    return ok : Boolean =
      (sfMutex == 0) and (mkvMutex == 0) and (ohMutex == 0) and
      (ehMutex == 0) and (crMutex == 0) and (guardImports == 0);
  }
}
