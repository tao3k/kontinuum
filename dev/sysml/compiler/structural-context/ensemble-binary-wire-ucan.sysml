/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Network-Layer Structural & Witness SysML v2 Model:
 *   RT-4 Binary `:std/ensemble/network` Actor Transport, UCAN Capability
 *   Leases, Cryptographic mTLS Sender-DID Binding & Automatic Quarantine
 *   Revocation + mTLS Link Severance
 *   (`dev/sysml/compiler/structural-context/ensemble-binary-wire-ucan.sysml`).
 *
 * 100% Pure Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI).
 */

package KontinuumEnsembleBinaryWireUcan {
    private import ScalarValues::*;

    part def WireTransportPolicyProfile {
        attribute rpcTimeoutMs : Integer = 3000;
        attribute maxDeltaBatch : Integer = 4;
        attribute ucanLeaseTtlS : Integer = 600;
        attribute antiEntropyPollMs : Integer = 1000;
        /* Sealed zero-trust transport invariants */
        attribute requireMtlsDid : Boolean = true;
        attribute requireUcanLease : Boolean = true;
        attribute revokeUcanOnQuarantine : Boolean = true;
        attribute maxPayloadBytes : Integer = 262144;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def UcanLeaseAuthority {
        attribute capabilityScope : String = "/evolution/gossip";
        attribute stolenLeaseBlocked : Integer = 1;
        attribute senderSpoofBlocked : Integer = 1;
        attribute quarantineRevocations : Integer = 1;
        attribute physicalDisconnects : Integer = 1;
        attribute postRevocationDrops : Integer = 2;
        attribute postRevocationOracleCalls : Integer = 0;
    }

    part def LazyWireAntiEntropy {
        attribute protocolUri : String = "/tao3k/kontinuum/evolution-gossip/v1";
        attribute roundOneMissingKeys : Integer = 2;
        attribute roundOnePromoted : Integer = 2;
        attribute roundTwoMissingKeys : Integer = 0;
        attribute roundTwoDeltaRpcSkipped : Boolean = true;
        attribute roundTwoDeltaEnvelopes : Integer = 0;
        attribute defederatedPushBlocked : Integer = 1;
    }

    part def EnsembleBinaryWireNode {
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        attribute scoringModule : String = "runtime/evolution/gossip-scoring.ss";
        attribute srfiRollbackBytes : Integer = 0;
        part transportPolicy : WireTransportPolicyProfile;
        part ucanAuthority : UcanLeaseAuthority;
        part lazySync : LazyWireAntiEntropy;
    }

    calc def WirePolicyBoundsValid {
        in timeoutMs : Integer;
        in maxBatch : Integer;
        in leaseTtlS : Integer;
        in pollMs : Integer;
        in maxPayload : Integer;
        return ok : Boolean =
            (timeoutMs >= 500) and (timeoutMs <= 15000)
            and (maxBatch >= 1) and (maxBatch <= 16)
            and (leaseTtlS >= 60) and (leaseTtlS <= 3600)
            and (pollMs >= 250) and (pollMs <= 10000)
            and (maxPayload >= 1024) and (maxPayload <= 262144);
    }

    calc def BinaryWireUcanAdmitted {
        in boundsOk : Boolean;
        in reqMtls : Boolean;
        in reqUcan : Boolean;
        in revOnQuarantine : Boolean;
        in stolenBlocked : Integer;
        in spoofBlocked : Integer;
        in revocations : Integer;
        in disconnects : Integer;
        in postRevDrops : Integer;
        in postRevOracleCalls : Integer;
        in r1Promoted : Integer;
        in r2Missing : Integer;
        in r2Skipped : Boolean;
        in r2Envs : Integer;
        in defedBlocked : Integer;
        in srfiRollbackBytes : Integer;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            boundsOk and reqMtls and reqUcan and revOnQuarantine
            and (stolenBlocked >= 1) and (spoofBlocked >= 1)
            and (revocations >= 1) and (disconnects >= 1)
            and (postRevDrops >= 1) and (postRevOracleCalls == 0)
            and (r1Promoted >= 1) and (r2Missing == 0)
            and r2Skipped and (r2Envs == 0)
            and (defedBlocked >= 1) and (srfiRollbackBytes == 0)
            and (parityPct == 100) and (driftPpm == 0)
            and (physMb >= 1) and (physMb <= 512);
    }

    part witnessWireNode : EnsembleBinaryWireNode;

    calc def Audit {
        in boundsOk : Boolean = WirePolicyBoundsValid(
            witnessWireNode.transportPolicy.rpcTimeoutMs,
            witnessWireNode.transportPolicy.maxDeltaBatch,
            witnessWireNode.transportPolicy.ucanLeaseTtlS,
            witnessWireNode.transportPolicy.antiEntropyPollMs,
            witnessWireNode.transportPolicy.maxPayloadBytes
        );
        return ok : Boolean = BinaryWireUcanAdmitted(
            boundsOk,
            witnessWireNode.transportPolicy.requireMtlsDid,
            witnessWireNode.transportPolicy.requireUcanLease,
            witnessWireNode.transportPolicy.revokeUcanOnQuarantine,
            witnessWireNode.ucanAuthority.stolenLeaseBlocked,
            witnessWireNode.ucanAuthority.senderSpoofBlocked,
            witnessWireNode.ucanAuthority.quarantineRevocations,
            witnessWireNode.ucanAuthority.physicalDisconnects,
            witnessWireNode.ucanAuthority.postRevocationDrops,
            witnessWireNode.ucanAuthority.postRevocationOracleCalls,
            witnessWireNode.lazySync.roundOnePromoted,
            witnessWireNode.lazySync.roundTwoMissingKeys,
            witnessWireNode.lazySync.roundTwoDeltaRpcSkipped,
            witnessWireNode.lazySync.roundTwoDeltaEnvelopes,
            witnessWireNode.lazySync.defederatedPushBlocked,
            witnessWireNode.srfiRollbackBytes,
            witnessWireNode.transportPolicy.requireParityPct,
            witnessWireNode.transportPolicy.maxDriftPpm,
            witnessWireNode.transportPolicy.maxPhysMb
        );
    }
}
