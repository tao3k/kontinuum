// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package CaptureReplay {
    private import ScalarValues::*;

    calc def GateUpPrivateBytesSaved {
        doc /* Logical FP32 intermediate stores and loads at the FFN cut.
           Qualify both projection bindings, reduction and activation bits,
           buffer lifetimes and all consumers at the immutable plan generation.
           An already fused reference earns zero incremental credit. */
        in splitEligible : Integer; in rows : Integer; in width : Integer;
        return : Integer;
        if splitEligible<0 or rows<0 or width<0 ? -1 else 16*splitEligible*rows*width
    }
    calc def RawWeightPasses {
        in rows : Integer; return : Integer;
        if rows<=0 ? 0 else 1+RawWeightPasses(rows-8)
    }
    calc def GateUpFusionDecisions {
        return : Boolean;
        GateUpPrivateBytesSaved(64,1,17408)==17825792 and
        GateUpPrivateBytesSaved(32,1,17408)==8912896 and
        GateUpPrivateBytesSaved(0,1,17408)==0 and
        (RawWeightPasses(4)+RawWeightPasses(4)-RawWeightPasses(8))*2*17408*40*28==38993920 and
        RawWeightPasses(4)+RawWeightPasses(5)==RawWeightPasses(9)
    }

    calc def DemandedBodyCertificate {
        doc /* Both programs lower to total ordered primitives and observable
           writes over the same bound words, addresses and numeric regime.
           A backwards demand slice keeps every write and both operands of
           every live operation. Compare the resulting instruction streams. */
        in sameBinding : Boolean; in faithfulLowerings : Boolean;
        in allEffectsAndConsumersKnown : Boolean; in equalCores : Boolean;
        return : Boolean;
        sameBinding and faithfulLowerings and allEffectsAndConsumersKnown and equalCores
    }

    calc def QualifiesParsedKernel {
        doc /* The provider owns binding identity, operation order, reads/writes
           and numerical evidence, including any allowed arithmetic error.
           Parser round-trip and resource reflection supply structural evidence. */
        in projectedFieldsMatch : Boolean; in qualifiedBodyAndEffects : Boolean;
        in qualifiedNumerics : Boolean; return : Boolean;
        projectedFieldsMatch and qualifiedBodyAndEffects and qualifiedNumerics
    }

    calc def CanReplay {
        doc /* Tile pipeline seals an ordered region of admitted dispatches. The capture key binds plan, backend binary, shape regime and capture ABI. Per-replay addresses are either stable for this capture or patched through the backend's qualified binding mechanism. The original queue submission still owns its fence. */
        in recordedKey : Integer; in requestedKey : Integer;
        in kernelsQualified : Boolean; in effectsOrdered : Boolean;
        in bindingsCurrent : Boolean; in leasesHeld : Boolean;
        in inputsKnownOrDeviceProduced : Boolean; in unresolvedHostDecision : Boolean;
        return : Boolean;
        recordedKey == requestedKey and kernelsQualified and effectsOrdered and bindingsCurrent and leasesHeld and
            inputsKnownOrDeviceProduced and not unresolvedHostDecision
    }
}
