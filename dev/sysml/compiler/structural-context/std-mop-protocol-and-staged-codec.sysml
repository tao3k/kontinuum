// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Package #67 (Wave-15, ADR-0202):
//   Top-Level `Std.Protocols` + `Std.Codec` Native `:clan/poo/type`
//   `Record` + `.mix` + `Function.` + `sealed: #t`, Deep `:clan/poo/mop`
//   CLOS Generation-Checked Dispatch & Compile-Time Staged Wire Codecs.

package StdMopProtocolAndStagedCodecProtocols {
  private import ScalarValues::*;

  part def NativeRecordSealedContractConfig {
    attribute requiredFieldsPresent : Boolean;
    attribute fnSlotsValid : Boolean;
    attribute hasExtraFields : Boolean;
    attribute sealed : Boolean;
  }

  part def ClosGenCacheTelemetry {
    attribute liveGen : Integer;
    attribute cachedGen : Integer;
    attribute hits : Integer;
    attribute misses : Integer;
    attribute refreshes : Integer;
    attribute staleHits : Integer;
  }

  part def StagedCodecPlanSpec {
    attribute slotCount : Integer;
    attribute holeCount : Integer;
    attribute sliceCount : Integer;
    attribute minBytes : Integer;
    attribute rawJsonStringsInSource : Integer;
    attribute newFfiSymbols : Integer;
  }

  part def StdMopProtocolAndCodecArchitecture {
    part recordCfg : NativeRecordSealedContractConfig;
    part cacheTel : ClosGenCacheTelemetry;
    part planSpec : StagedCodecPlanSpec;
    attribute beforeQualifierValidates : Boolean;
    attribute nonDetStageBlocked : Boolean;
  }

  calc def AuditWaveFifteenMopAndCodecSafety {
    in reqPresent : Boolean;
    in fnValid : Boolean;
    in sealed : Boolean;
    in hasExtra : Boolean;
    in liveGen : Integer;
    in cachedGen : Integer;
    in staleHits : Integer;
    in holeCount : Integer;
    in sliceCount : Integer;
    in rawJsonStrings : Integer;
    in newFfi : Integer;
    in beforeValidates : Boolean;
    in nonDetBlocked : Boolean;
    return ok : Boolean =
      reqPresent and fnValid and ((not sealed) or (not hasExtra)) and
      (staleHits == 0) and (cachedGen == liveGen) and
      (sliceCount == (holeCount + 1)) and (rawJsonStrings == 0) and (newFfi == 0) and
      beforeValidates and nonDetBlocked;
  }

  // Witness 1 (REQ-SMPC-1): Nominal Sealed Native Record + CLOS Cache + Staged Codec (PASS).
  part w15Nominal : StdMopProtocolAndCodecArchitecture {
    part :>> recordCfg {
      attribute :>> requiredFieldsPresent = true;
      attribute :>> fnSlotsValid = true;
      attribute :>> hasExtraFields = false;
      attribute :>> sealed = true;
    }
    part :>> cacheTel {
      attribute :>> liveGen = 4;
      attribute :>> cachedGen = 4;
      attribute :>> hits = 26;
      attribute :>> misses = 1;
      attribute :>> refreshes = 1;
      attribute :>> staleHits = 0;
    }
    part :>> planSpec {
      attribute :>> slotCount = 9;
      attribute :>> holeCount = 11;
      attribute :>> sliceCount = 12;
      attribute :>> minBytes = 216;
      attribute :>> rawJsonStringsInSource = 0;
      attribute :>> newFfiSymbols = 0;
    }
    attribute :>> beforeQualifierValidates = true;
    attribute :>> nonDetStageBlocked = true;
  }

  // Witness 2 (REQ-SMPC-2): Rejects extra rogue field on sealed: #t Record (FAIL).
  part w15RejectSealedExtraField : NativeRecordSealedContractConfig {
    attribute :>> requiredFieldsPresent = true;
    attribute :>> fnSlotsValid = true;
    attribute :>> hasExtraFields = true;
    attribute :>> sealed = true;
  }

  // Witness 3 (REQ-SMPC-3): Rejects stale CLOS dispatch after live .defmethod gen bump (FAIL).
  part w15RejectStaleClosGen : ClosGenCacheTelemetry {
    attribute :>> liveGen = 5;
    attribute :>> cachedGen = 4;
    attribute :>> hits = 10;
    attribute :>> misses = 0;
    attribute :>> refreshes = 0;
    attribute :>> staleHits = 1;
  }

  // Witness 4 (REQ-SMPC-4): Rejects non-procedure Function. slot violation (FAIL).
  part w15RejectInvalidFunctionSlot : NativeRecordSealedContractConfig {
    attribute :>> requiredFieldsPresent = true;
    attribute :>> fnSlotsValid = false;
    attribute :>> hasExtraFields = false;
    attribute :>> sealed = true;
  }

  // Witness 5 (REQ-SMPC-5): Rejects raw JSON string literal or malformed slice count (FAIL).
  part w15RejectRawJsonOrSliceMismatch : StagedCodecPlanSpec {
    attribute :>> slotCount = 9;
    attribute :>> holeCount = 11;
    attribute :>> sliceCount = 10;
    attribute :>> minBytes = 216;
    attribute :>> rawJsonStringsInSource = 3;
    attribute :>> newFfiSymbols = 0;
  }

  requirement def <'REQ-SMPC-1'> SealedNativeRecordContractEnforcement {
    doc /* Every top-level Std.* scope and sealed Record rejects extra fields and invalid Function. slots fail-closed. */
  }
  requirement def <'REQ-SMPC-2'> ConstructionTimeCheckedAdmission {
    doc /* Construction-time .new/checked enforces zero-FFI, positive version, unique slots, and valid format. */
  }
  requirement def <'REQ-SMPC-3'> ClosGenCacheCoherence {
    doc /* Generation-checked O(1) CLOS cache refreshes immediately whenever clos-generic-generation advances. */
  }
  requirement def <'REQ-SMPC-4'> SpecCompleteQualifierDeterminism {
    doc /* Under spec-complete, CLOS before-qualifier validates contracts and blocks non-deterministic stages. */
  }
  requirement def <'REQ-SMPC-5'> StagedCodecZeroRawJsonAndBoundedWrite {
    doc /* defstaged-json-codec compiles N+1 still slices for N holes via :std/encoding/json with 0 raw JSON and 0 FFI. */
  }
}
