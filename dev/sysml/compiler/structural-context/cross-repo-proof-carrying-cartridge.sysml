// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Ceiling Break VIII — Zero-Trust Capability-Confined Cross-Repo
//   Proof-Carrying Skill Cartridges.

package KontinuumCrossRepoProofCarryingCartridge {
    private import ScalarValues::*;

    part def PortableSkillCartridgeStore {
        attribute packstoreNamespace : String = "Std.algorithms";
        attribute evidenceNamespace : String = "Runtime.evidence";
        attribute schemaEpochMatchRequired : Boolean = true;
        attribute ifaceAndGrammarDigestRequired : Boolean = true;
        attribute cryptographicSignatureRequired : Boolean = true;
    }

    part def ZeroTrustCapabilityAdmissionGate {
        attribute emmuNamespace : String = "Runtime.emmu";
        attribute reasoningNamespace : String = "Reasoning.ascent-think";
        attribute capSubsetHostCeilingRequired : Boolean = true;
        attribute minLocalProofPassesForL0 : Integer = 1;
        attribute directL0ImportForbidden : Boolean = true;
        attribute foreignNamespaceO1Revocation : Boolean = true;
        attribute nativeCollateralEvictionsOnRevoke : Integer = 0;
    }

    part def CrossRepoSkillCartridgeArchitecture {
        part store : PortableSkillCartridgeStore;
        part admissionGate : ZeroTrustCapabilityAdmissionGate;
    }

    requirement <'REQ-CRPC-1'> CapabilityConfinementRequirement {
        doc /* Runtime.emmu MUST reject any foreign skill cartridge whose requested
             * capability mask is not a subset of hostCapCeiling, preventing
             * cross-repo privilege escalation. */
    }

    requirement <'REQ-CRPC-2'> PortableStructuralProvenanceSealRequirement {
        doc /* Std.algorithms +content-packstore and Runtime.evidence MUST seal
             * portable cartridges by (schemaEpoch, ifaceDigest, grammarDigest,
             * signature) independently of repoRootHash to break single-repo
             * cold-start amnesia. */
    }

    requirement <'REQ-CRPC-3'> ZeroTrustLocalProbationGateRequirement {
        doc /* Imported cartridges MUST mount in ImportedProbation and pass at
             * least one deterministic local verification pass under the target
             * repository contract DFA before promotion to L0Active. */
    }

    requirement <'REQ-CRPC-4'> NamespaceIsolatedO1RevocationRequirement {
        doc /* Bumping foreignRevocationEpoch MUST revoke foreign cartridges in
             * O(1) while causing zero collateral evictions of host-native L0
             * morphisms. */
    }

    calc def AuditCrossRepoProofCarryingCartridge {
        in minLocalProofs : Integer;
        in nativeCollateralEvictions : Integer;
        in capSubsetReq : Boolean;
        in sigReq : Boolean;
        in directL0Forbidden : Boolean;
        in o1Revoke : Boolean;
        return ok : Boolean =
            (minLocalProofs >= 1) and
            (nativeCollateralEvictions == 0) and
            capSubsetReq and
            sigReq and
            directL0Forbidden and
            o1Revoke;
    }

    calc def Audit {
        return ok : Boolean = AuditCrossRepoProofCarryingCartridge(
            1,
            0,
            true,
            true,
            true,
            true
        );
    }
}
