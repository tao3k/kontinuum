// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: dev/proofs/quint/actor_protocol_zero_mutex_closure_spec
// Feature:   ActorProtocolZeroMutexClosure
//
// Bounded fine-grained multi-Actor concurrent CAS interleaving model for the
// final five `server/actor-protocol/` modules achieving plane-wide zero raw
// mutex closure (`AP_MUTEX = 0`):
//   Track A (`single-flight-forest`): 3 Actors racing CAS leader election,
//     follower attach, bi-temporal retraction, and 2-phase memo publish+recheck.
//   Track B (`merkle-kv-prefix`): 2 Actors registering chains concurrently with
//     a retractor advancing `(serverKt, dirtyMask)` and monotonic validLen CAS.
//   Track C (`offheap-session`): Rekey Actor racing Close Actor on `snap` CAS
//     so every dialed client is either installed or closed once (0 leaks, 0 double-close).
//   Track D (`ensemble-host` + `cluster-placement`): 2 Actors racing peer removal
//     (at-most-once disconnect hook) and concurrent epoch bumps + worker register
//     with monotonic CAS-max worker epoch sync.
//
// Unbounded algebraic & `tao3k/lean-poo` theorems live strictly in
// `ActorProtocolZeroMutexClosureSafety.lean` (zero duplicated obligations).

module actor_protocol_zero_mutex_closure_spec {

  // --- Track A: Single-Flight Sharded CAS Election + 2-Phase Memo Recheck ---
  // Actor states: 0=idle, 1=elected_leader, 2=attached_follower, 3=published_checked, 4=done
  var sfActorState: int -> int
  var sfLiveOwner: int         // 0=none, 1..3=leader actor id
  var sfLivePoisoned: bool
  var sfActiveLeaders: int     // concurrent active leaders for key (must always be <= 1)
  var sfLeaderCount: int       // total leaders elected across sequential flights
  var sfMemoValid: bool
  var sfMemoZoneMask: int
  var sfDirtyMask: int         // 0=clean, 1=zone0 dirty

  // --- Track B: Merkle-KV Concurrent Register vs Retract ---
  var mkvWaterMask: int        // 0 or 1
  var mkvChainInstalled: bool
  var mkvChainValidLen: int    // 0..4 (blocks 2..3 carry zone 1)
  var mkvRegPhase: int         // 0=idle, 1=computed_vlen_pre_retract, 2=installed_pre_recheck, 3=done
  var mkvRegSnapMask: int

  // --- Track C: Offheap Session CAS Snapshot Rekey vs Close ---
  var ohClosed: bool
  var ohSnapOpen: bool
  var ohSnapEpoch: int
  var ohRekeyPhase: int        // 0=idle, 1=dialed_candidate, 2=done
  var ohRekeyBaseEpoch: int
  var ohRekeyTargetEpoch: int
  var ohClientsOpened: int
  var ohClientsClosed: int
  var ohDoubleClose: bool

  // --- Track D: Ensemble Peer Remove Exact-Once + Cluster Epoch CAS-Max ---
  var peerPresent: bool
  var peerHookFires: int
  var clusterEpoch: int
  var workerEpoch: int
  var bumpPhaseA: int          // 0=idle, 1=fetched_ep, 2=synced
  var bumpEpA: int
  var bumpPhaseB: int          // 0=idle, 1=fetched_ep, 2=synced
  var bumpEpB: int

  action init = all {
    sfActorState' = Map(1 -> 0, 2 -> 0, 3 -> 0),
    sfLiveOwner' = 0,
    sfLivePoisoned' = false,
    sfActiveLeaders' = 0,
    sfLeaderCount' = 0,
    sfMemoValid' = false,
    sfMemoZoneMask' = 0,
    sfDirtyMask' = 0,

    mkvWaterMask' = 0,
    mkvChainInstalled' = false,
    mkvChainValidLen' = 0,
    mkvRegPhase' = 0,
    mkvRegSnapMask' = 0,

    ohClosed' = false,
    ohSnapOpen' = true,
    ohSnapEpoch' = 1,
    ohRekeyPhase' = 0,
    ohRekeyBaseEpoch' = 0,
    ohRekeyTargetEpoch' = 0,
    ohClientsOpened' = 1,
    ohClientsClosed' = 0,
    ohDoubleClose' = false,

    peerPresent' = true,
    peerHookFires' = 0,
    clusterEpoch' = 1,
    workerEpoch' = 1,
    bumpPhaseA' = 0,
    bumpEpA' = 0,
    bumpPhaseB' = 0,
    bumpEpB' = 0,
  }

  // --- Track A actions ---
  action sfTryElectOrFollow(aid: int): bool = all {
    sfActorState.get(aid) == 0,
    if (sfLiveOwner == 0 and not(sfMemoValid)) all {
      // CAS shard state: insert key -> live entry (winner becomes sole concurrent leader)
      sfLiveOwner' = aid,
      sfLivePoisoned' = false,
      sfActiveLeaders' = sfActiveLeaders + 1,
      sfLeaderCount' = sfLeaderCount + 1,
      sfActorState' = sfActorState.set(aid, 1),
    } else if (sfLiveOwner != 0 and not(sfLivePoisoned)) all {
      sfLiveOwner' = sfLiveOwner,
      sfLivePoisoned' = sfLivePoisoned,
      sfActiveLeaders' = sfActiveLeaders,
      sfLeaderCount' = sfLeaderCount,
      sfActorState' = sfActorState.set(aid, 2),
    } else all {
      sfLiveOwner' = sfLiveOwner,
      sfLivePoisoned' = sfLivePoisoned,
      sfActiveLeaders' = sfActiveLeaders,
      sfLeaderCount' = sfLeaderCount,
      sfActorState' = sfActorState.set(aid, 4),
    },
    sfMemoValid' = sfMemoValid,
    sfMemoZoneMask' = sfMemoZoneMask,
    sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action sfRetractZone: bool = all {
    sfDirtyMask == 0,
    sfDirtyMask' = 1,
    sfMemoValid' = false,
    sfLivePoisoned' = (sfLiveOwner != 0),
    sfActorState' = sfActorState,
    sfLiveOwner' = sfLiveOwner,
    sfActiveLeaders' = sfActiveLeaders,
    sfLeaderCount' = sfLeaderCount,
    sfMemoZoneMask' = sfMemoZoneMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action sfLeaderComplete(aid: int): bool = all {
    sfActorState.get(aid) == 1,
    sfLiveOwner == aid,
    sfLiveOwner' = 0,
    // 2-phase publish + retract-snap re-check: dirty or poisoned never leaves valid memo
    if (sfLivePoisoned or sfDirtyMask != 0) all {
      sfMemoValid' = false,
      sfMemoZoneMask' = 0,
    } else all {
      sfMemoValid' = true,
      sfMemoZoneMask' = 1,
    },
    sfActorState' = sfActorState.set(aid, 3),
    sfLivePoisoned' = false,
    sfActiveLeaders' = sfActiveLeaders - 1,
    sfLeaderCount' = sfLeaderCount,
    sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  // --- Track B actions ---
  action mkvRegReadWatermark: bool = all {
    mkvRegPhase == 0,
    mkvRegSnapMask' = mkvWaterMask,
    mkvRegPhase' = 1,
    mkvWaterMask' = mkvWaterMask,
    mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action mkvRegInstall: bool = all {
    mkvRegPhase == 1,
    mkvChainInstalled' = true,
    mkvChainValidLen' = if (mkvRegSnapMask == 0) 4 else 2,
    mkvRegPhase' = 2,
    mkvWaterMask' = mkvWaterMask,
    mkvRegSnapMask' = mkvRegSnapMask,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action mkvRegRecheck: bool = all {
    mkvRegPhase == 2,
    // Post-install recheck against current watermark shrinks validLen via CAS-min
    mkvChainValidLen' = if (mkvWaterMask != 0 and mkvChainValidLen > 2) 2 else mkvChainValidLen,
    mkvRegPhase' = 3,
    mkvWaterMask' = mkvWaterMask,
    mkvChainInstalled' = mkvChainInstalled,
    mkvRegSnapMask' = mkvRegSnapMask,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action mkvRetractZone: bool = all {
    mkvWaterMask == 0,
    mkvWaterMask' = 1,
    mkvChainValidLen' = if (mkvChainInstalled and mkvChainValidLen > 2) 2 else mkvChainValidLen,
    mkvChainInstalled' = mkvChainInstalled,
    mkvRegPhase' = mkvRegPhase,
    mkvRegSnapMask' = mkvRegSnapMask,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  // --- Track C actions: Offheap Session Rekey vs Close ---
  action ohRekeyDial: bool = all {
    ohRekeyPhase == 0,
    ohSnapOpen,
    ohRekeyPhase' = 1,
    ohRekeyBaseEpoch' = ohSnapEpoch,
    ohRekeyTargetEpoch' = ohSnapEpoch + 1,
    ohClientsOpened' = ohClientsOpened + 1,
    ohClosed' = ohClosed,
    ohSnapOpen' = ohSnapOpen,
    ohSnapEpoch' = ohSnapEpoch,
    ohClientsClosed' = ohClientsClosed,
    ohDoubleClose' = ohDoubleClose,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action ohRekeyCommitCas: bool = all {
    ohRekeyPhase == 1,
    ohRekeyPhase' = 2,
    if (ohSnapOpen and ohSnapEpoch == ohRekeyBaseEpoch) all {
      // CAS wins: install new client, close old client exactly once
      ohSnapOpen' = true,
      ohSnapEpoch' = ohRekeyTargetEpoch,
      ohClientsClosed' = ohClientsClosed + 1,
    } else all {
      // CAS lost (session closed mid-dial): immediately close newly dialed candidate
      ohSnapOpen' = ohSnapOpen,
      ohSnapEpoch' = ohSnapEpoch,
      ohClientsClosed' = ohClientsClosed + 1,
    },
    ohClosed' = ohClosed,
    ohRekeyBaseEpoch' = ohRekeyBaseEpoch,
    ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened,
    ohDoubleClose' = ohDoubleClose,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action ohCloseSwap: bool = all {
    not(ohClosed),
    ohClosed' = true,
    if (ohSnapOpen) all {
      ohSnapOpen' = false,
      ohClientsClosed' = ohClientsClosed + 1,
    } else all {
      ohSnapOpen' = false,
      ohClientsClosed' = ohClientsClosed,
    },
    ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase,
    ohRekeyBaseEpoch' = ohRekeyBaseEpoch,
    ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened,
    ohDoubleClose' = ohDoubleClose,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  // --- Track D actions: Peer CAS Remove + Concurrent Cluster Epoch Bumps ---
  action peerTryRemove: bool = all {
    if (peerPresent) all {
      peerPresent' = false,
      peerHookFires' = peerHookFires + 1,
    } else all {
      peerPresent' = false,
      peerHookFires' = peerHookFires,
    },
    clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
  }

  action clusterBumpFetchA: bool = all {
    bumpPhaseA == 0,
    clusterEpoch' = clusterEpoch + 1,
    bumpEpA' = clusterEpoch + 1,
    bumpPhaseA' = 1,
    workerEpoch' = workerEpoch,
    bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
  }

  action clusterBumpFetchB: bool = all {
    bumpPhaseB == 0,
    clusterEpoch' = clusterEpoch + 1,
    bumpEpB' = clusterEpoch + 1,
    bumpPhaseB' = 1,
    workerEpoch' = workerEpoch,
    bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
  }

  action clusterSyncWorkerA: bool = all {
    bumpPhaseA == 1,
    // Monotonic CAS-max prevents out-of-order lower epoch from regressing workerEpoch
    workerEpoch' = if (bumpEpA > workerEpoch) bumpEpA else workerEpoch,
    bumpPhaseA' = 2,
    clusterEpoch' = clusterEpoch,
    bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
  }

  action clusterSyncWorkerB: bool = all {
    bumpPhaseB == 1,
    workerEpoch' = if (bumpEpB > workerEpoch) bumpEpB else workerEpoch,
    bumpPhaseB' = 2,
    clusterEpoch' = clusterEpoch,
    bumpEpB' = bumpEpB, bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA,
    peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned,
    sfLeaderCount' = sfLeaderCount, sfActiveLeaders' = sfActiveLeaders, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask,
    mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled,
    mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch,
    ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose,
  }

  action step = any {
    nondet aid = Set(1, 2, 3).oneOf()
    sfTryElectOrFollow(aid),
    sfRetractZone,
    nondet lid = Set(1, 2, 3).oneOf()
    sfLeaderComplete(lid),
    mkvRegReadWatermark,
    mkvRegInstall,
    mkvRegRecheck,
    mkvRetractZone,
    ohRekeyDial,
    ohRekeyCommitCas,
    ohCloseSwap,
    peerTryRemove,
    clusterBumpFetchA,
    clusterBumpFetchB,
    clusterSyncWorkerA,
    clusterSyncWorkerB,
  }

  // --- Bounded Interleaving Invariants ---
  val invSingleLeaderAndZeroStaleMemo: bool =
    sfActiveLeaders <= 1 and
    ((sfActiveLeaders == 1) == (sfLiveOwner != 0)) and
    (sfDirtyMask != 0 implies not(sfMemoValid)) and
    ((sfDirtyMask == 0 and sfMemoValid) implies sfLeaderCount == 1)

  val invMerkleSettledRespectsRetraction: bool =
    (mkvRegPhase == 3 and mkvWaterMask != 0) implies mkvChainValidLen <= 2

  val invOffheapClientExactAccounting: bool =
    not(ohDoubleClose) and
    ohClientsClosed <= ohClientsOpened and
    ((ohClosed and ohRekeyPhase != 1) implies ohClientsClosed == ohClientsOpened) and
    (ohClosed implies not(ohSnapOpen))

  val invPeerHookAtMostOnce: bool =
    peerHookFires <= 1 and (peerPresent implies peerHookFires == 0)

  val invClusterEpochNeverRegresses: bool =
    workerEpoch <= clusterEpoch and
    ((bumpPhaseA == 2 and bumpPhaseB == 2) implies workerEpoch == clusterEpoch)

  val invAllZeroMutexInterleavings: bool =
    invSingleLeaderAndZeroStaleMemo and
    invMerkleSettledRespectsRetraction and
    invOffheapClientExactAccounting and
    invPeerHookAtMostOnce and
    invClusterEpochNeverRegresses

  // --- Adversarial Interleaving Tests ---
  run testSingleFlightLeaderAndRetractRace =
    init
      .then(sfTryElectOrFollow(1))
      .then(sfTryElectOrFollow(2))
      .then(sfRetractZone)
      .then(sfLeaderComplete(1))
      .expect(sfLeaderCount == 1 and not(sfMemoValid) and invAllZeroMutexInterleavings)

  run testMerkleRegisterMidRetractRecheck =
    init
      .then(mkvRegReadWatermark)
      .then(mkvRetractZone)
      .then(mkvRegInstall)
      .then(mkvRegRecheck)
      .expect(mkvChainValidLen == 2 and invAllZeroMutexInterleavings)

  run testOffheapRekeyMidCloseZeroLeak =
    init
      .then(ohRekeyDial)
      .then(ohCloseSwap)
      .then(ohRekeyCommitCas)
      .expect(ohClosed and not(ohSnapOpen) and ohClientsClosed == ohClientsOpened and invAllZeroMutexInterleavings)

  run testOutOfOrderClusterEpochAndPeerRemove =
    init
      .then(peerTryRemove)
      .then(peerTryRemove)
      .then(clusterBumpFetchA)
      .then(clusterBumpFetchB)
      .then(clusterSyncWorkerB)
      .then(clusterSyncWorkerA)
      .expect(peerHookFires == 1 and workerEpoch == 3 and clusterEpoch == 3 and invAllZeroMutexInterleavings)
}
