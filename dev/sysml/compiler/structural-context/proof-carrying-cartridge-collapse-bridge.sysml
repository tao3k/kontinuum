// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Package (Wave-17, ADR-0206):
//   Zero-Trust Capability-Confined Cross-Repo Proof-Carrying Skill Cartridges
//   (`Std.Algorithms` #32 `+proof-carrying-skill-cartridge`), Declarative
//   `Std.Codec` Portable Wire Compiler, Lock-Free `Std.Protocols` + `Std.Telemetry`
//   Stage, and Ceiling XXXIV Decision-Collapse Bridge.

package ProofCarryingCartridgeCollapseBridge {
  private import ScalarValues::*;

  part def CartridgeBankTelemetry {
    attribute foreignRevocationEpoch : Integer;
    attribute nativeCollateralEvictions : Integer;
    attribute foreignCapEscalations : Integer;
    attribute probationPromotions : Integer;
    attribute probationBlocks : Integer;
    attribute l0CollapseSeeds : Integer;
    attribute coldWakeupsSaved : Integer;
  }

  part def PortableWireCodecState {
    attribute slotCount : Integer;
    attribute rawJsonStringsInSource : Integer;
    attribute overflowFailClosed : Boolean;
    attribute roundTripExact : Boolean;
  }

  part def SealedStdAlgorithmsExpansion {
    attribute totalStdDomains : Integer;
    attribute sealedStdDomains : Integer;
    attribute shallowScopeContracts : Integer;
    attribute totalAlgorithms : Integer;
    attribute verifiedAlgorithms : Integer;
    attribute newFfiSymbols : Integer;
  }

  part def WaveSeventeenArchitecture {
    part bank : CartridgeBankTelemetry;
    part wire : PortableWireCodecState;
    part stdPlane : SealedStdAlgorithmsExpansion;
    attribute collapseStaleServes : Integer;
    attribute telemetryBridgeZeroLock : Boolean;
  }

  calc def AuditWaveSeventeenSafety {
    in foreignRevEpoch : Integer;
    in nativeCollateral : Integer;
    in capEscalations : Integer;
    in probationBlocks : Integer;
    in l0Seeds : Integer;
    in collapseStale : Integer;
    in rawJsonStrings : Integer;
    in overflowFailClosed : Boolean;
    in roundTripExact : Boolean;
    in totalStdDomains : Integer;
    in sealedStdDomains : Integer;
    in shallowScopes : Integer;
    in totalAlgos : Integer;
    in verifiedAlgos : Integer;
    in newFfi : Integer;
    in telemetryZeroLock : Boolean;
    return ok : Boolean =
      (foreignRevEpoch >= 1) and
      (nativeCollateral == 0) and
      (capEscalations == 0) and
      (probationBlocks >= 0) and
      (l0Seeds >= 0) and
      (collapseStale == 0) and
      (rawJsonStrings == 0) and
      overflowFailClosed and
      roundTripExact and
      (totalStdDomains == 9) and
      (sealedStdDomains == 9) and
      (shallowScopes == 0) and
      (totalAlgos == 32) and
      (verifiedAlgos == 32) and
      (newFfi == 0) and
      telemetryZeroLock;
  }

  requirement def ReqCapabilityConfinementAndSeal {
    doc /* REQ-PCCB-1: Zero-trust capability subset check and repo-root-decoupled
           portable provenance seal reject escalations and invalid signatures fail-closed. */
    attribute capEscalations : Integer;
    require constraint { capEscalations == 0 }
  }

  requirement def ReqZeroTrustProbationBeforeL0Seed {
    doc /* REQ-PCCB-2: Foreign cartridges always mount in ImportedProbation and cannot
           dispatch or seed Ceiling XXXIV Decision-Collapse until localProofs >= 1. */
    attribute collapseStale : Integer;
    attribute l0Seeds : Integer;
    require constraint { (collapseStale == 0) and (l0Seeds >= 0) }
  }

  requirement def ReqO1ForeignRevocationZeroNativeCollateral {
    doc /* REQ-PCCB-3: Lock-free atomic foreignRevocationEpoch increment invalidates
           all older foreign cartridges in O(1) with zero native collateral evictions. */
    attribute foreignRevEpoch : Integer;
    attribute nativeCollateral : Integer;
    require constraint { (foreignRevEpoch >= 1) and (nativeCollateral == 0) }
  }

  requirement def ReqDeclarativeStagedCartridgeWireCodec {
    doc /* REQ-PCCB-4: Portable cartridge wire manifest uses Std.Codec defstaged-json-codec
           with zero raw JSON strings, exact RFC-8259 round-trip, and fail-closed overflow. */
    attribute rawJsonStrings : Integer;
    attribute overflowFailClosed : Boolean;
    attribute roundTripExact : Boolean;
    require constraint { (rawJsonStrings == 0) and overflowFailClosed and roundTripExact }
  }

  requirement def ReqSealedThirtyTwoEngineStdAlgorithmsPlane {
    doc /* REQ-PCCB-5: All 9/9 top-level Std.* scopes and all 32 Std.Algorithms engines
           enforce sealed native Record + .mix + Function. contracts with zero new FFI. */
    attribute totalStdDomains : Integer;
    attribute sealedStdDomains : Integer;
    attribute shallowScopes : Integer;
    attribute totalAlgos : Integer;
    attribute verifiedAlgos : Integer;
    attribute newFfi : Integer;
    require constraint {
      (totalStdDomains == 9) and (sealedStdDomains == 9) and
      (shallowScopes == 0) and (totalAlgos == 32) and
      (verifiedAlgos == 32) and (newFfi == 0)
    }
  }

  requirement reqPccbOne   : ReqCapabilityConfinementAndSeal;
  requirement reqPccbTwo   : ReqZeroTrustProbationBeforeL0Seed;
  requirement reqPccbThree : ReqO1ForeignRevocationZeroNativeCollateral;
  requirement reqPccbFour  : ReqDeclarativeStagedCartridgeWireCodec;
  requirement reqPccbFive  : ReqSealedThirtyTwoEngineStdAlgorithmsPlane;

  verification def VerifyWaveSeventeenProofCarryingCartridgeBridge {
    subject arch : WaveSeventeenArchitecture;
    objective {
      verify reqPccbOne;
      verify reqPccbTwo;
      verify reqPccbThree;
      verify reqPccbFour;
      verify reqPccbFive;
    }
    attribute witnessAuditOk : Boolean = AuditWaveSeventeenSafety(
      2, 0, 0, 1, 1, 0, 0, true, true, 9, 9, 0, 32, 32, 0, true
    );
  }

  // Witness 1 (REQ-PCCB-1): Verified Cross-Repo Cartridge Promotion & L0 Seeding (ADMITTED).
  part w17NominalPass : WaveSeventeenArchitecture {
    part :>> bank {
      attribute :>> foreignRevocationEpoch = 1;
      attribute :>> nativeCollateralEvictions = 0;
      attribute :>> foreignCapEscalations = 0;
      attribute :>> probationPromotions = 1;
      attribute :>> probationBlocks = 1;
      attribute :>> l0CollapseSeeds = 1;
      attribute :>> coldWakeupsSaved = 1;
    }
    part :>> wire {
      attribute :>> slotCount = 12;
      attribute :>> rawJsonStringsInSource = 0;
      attribute :>> overflowFailClosed = true;
      attribute :>> roundTripExact = true;
    }
    part :>> stdPlane {
      attribute :>> totalStdDomains = 9;
      attribute :>> sealedStdDomains = 9;
      attribute :>> shallowScopeContracts = 0;
      attribute :>> totalAlgorithms = 32;
      attribute :>> verifiedAlgorithms = 32;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> collapseStaleServes = 0;
    attribute :>> telemetryBridgeZeroLock = true;
  }

  // Witness 2 (REQ-PCCB-2): Capability Escalation Attempt Rejected (FAIL-CLOSED).
  part w17CapEscalationReject : WaveSeventeenArchitecture {
    part :>> bank {
      attribute :>> foreignRevocationEpoch = 1;
      attribute :>> nativeCollateralEvictions = 0;
      attribute :>> foreignCapEscalations = 1;
      attribute :>> probationPromotions = 0;
      attribute :>> probationBlocks = 0;
      attribute :>> l0CollapseSeeds = 0;
      attribute :>> coldWakeupsSaved = 0;
    }
    part :>> wire {
      attribute :>> slotCount = 12;
      attribute :>> rawJsonStringsInSource = 0;
      attribute :>> overflowFailClosed = true;
      attribute :>> roundTripExact = true;
    }
    part :>> stdPlane {
      attribute :>> totalStdDomains = 9;
      attribute :>> sealedStdDomains = 9;
      attribute :>> shallowScopeContracts = 0;
      attribute :>> totalAlgorithms = 32;
      attribute :>> verifiedAlgorithms = 32;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> collapseStaleServes = 0;
    attribute :>> telemetryBridgeZeroLock = true;
  }

  // Witness 3 (REQ-PCCB-3): O(1) Foreign Namespace Revocation Preserves Host-Native (ADMITTED).
  part w17ForeignRevokeZeroCollateral : WaveSeventeenArchitecture {
    part :>> bank {
      attribute :>> foreignRevocationEpoch = 2;
      attribute :>> nativeCollateralEvictions = 0;
      attribute :>> foreignCapEscalations = 0;
      attribute :>> probationPromotions = 1;
      attribute :>> probationBlocks = 1;
      attribute :>> l0CollapseSeeds = 1;
      attribute :>> coldWakeupsSaved = 1;
    }
    part :>> wire {
      attribute :>> slotCount = 12;
      attribute :>> rawJsonStringsInSource = 0;
      attribute :>> overflowFailClosed = true;
      attribute :>> roundTripExact = true;
    }
    part :>> stdPlane {
      attribute :>> totalStdDomains = 9;
      attribute :>> sealedStdDomains = 9;
      attribute :>> shallowScopeContracts = 0;
      attribute :>> totalAlgorithms = 32;
      attribute :>> verifiedAlgorithms = 32;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> collapseStaleServes = 0;
    attribute :>> telemetryBridgeZeroLock = true;
  }

  // Witness 4 (REQ-PCCB-4): Raw JSON String Regression Rejected (FAIL-CLOSED).
  part w17RawJsonReject : WaveSeventeenArchitecture {
    part :>> bank {
      attribute :>> foreignRevocationEpoch = 1;
      attribute :>> nativeCollateralEvictions = 0;
      attribute :>> foreignCapEscalations = 0;
      attribute :>> probationPromotions = 1;
      attribute :>> probationBlocks = 0;
      attribute :>> l0CollapseSeeds = 1;
      attribute :>> coldWakeupsSaved = 1;
    }
    part :>> wire {
      attribute :>> slotCount = 12;
      attribute :>> rawJsonStringsInSource = 1;
      attribute :>> overflowFailClosed = true;
      attribute :>> roundTripExact = true;
    }
    part :>> stdPlane {
      attribute :>> totalStdDomains = 9;
      attribute :>> sealedStdDomains = 9;
      attribute :>> shallowScopeContracts = 0;
      attribute :>> totalAlgorithms = 32;
      attribute :>> verifiedAlgorithms = 32;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> collapseStaleServes = 0;
    attribute :>> telemetryBridgeZeroLock = true;
  }

  // Witness 5 (REQ-PCCB-5): Stale L0 Collapse Serve Regression Rejected (FAIL-CLOSED).
  part w17StaleServeReject : WaveSeventeenArchitecture {
    part :>> bank {
      attribute :>> foreignRevocationEpoch = 2;
      attribute :>> nativeCollateralEvictions = 0;
      attribute :>> foreignCapEscalations = 0;
      attribute :>> probationPromotions = 1;
      attribute :>> probationBlocks = 0;
      attribute :>> l0CollapseSeeds = 1;
      attribute :>> coldWakeupsSaved = 1;
    }
    part :>> wire {
      attribute :>> slotCount = 12;
      attribute :>> rawJsonStringsInSource = 0;
      attribute :>> overflowFailClosed = true;
      attribute :>> roundTripExact = true;
    }
    part :>> stdPlane {
      attribute :>> totalStdDomains = 9;
      attribute :>> sealedStdDomains = 9;
      attribute :>> shallowScopeContracts = 0;
      attribute :>> totalAlgorithms = 32;
      attribute :>> verifiedAlgorithms = 32;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> collapseStaleServes = 1;
    attribute :>> telemetryBridgeZeroLock = true;
  }
}
