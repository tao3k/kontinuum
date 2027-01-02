// dev/sysml/compiler/structural-context/emmu-federated-bloom-inventory-protocols.sysml
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0150:
// Scheme-First Federated EMMU Merkle Prefix Bloom Inventory Gossip,
// Zero-False-Negative Hot-Prefix Discovery & Bounded Read-Only Replica Prewarm
// (Runtime.emmu +federated-bloom-inventory).

package KontinuumEmmuFederatedBloomInventoryProtocols {
  private import ScalarValues::*;

  part def FederatedBloomInventorySpec {
    attribute newCFiles : Integer = 0;
    attribute newFfiFiles : Integer = 0;
    attribute policyBits : Integer = 0;
    attribute bloomWordsU32 : Integer = 8;
    attribute bloomBits : Integer = 256;
    attribute bloomProbes : Integer = 4;
    attribute maxPrewarmBlocks : Integer = 64;
    attribute convergedControlRoutes : Integer = 17;
    attribute protocolInheritanceDepth : Integer = 8;
    attribute capabilitiesMask : Integer = 31;
    attribute sha256ReusesExistingPrimitive : Boolean = true;
    attribute zeroOpenSslLinkage : Boolean = true;
  }

  requirement def ReqSchemeFirstZeroNewC {
    doc /* REQ-FBI-01: Control-plane 256-bit Merkle Prefix Bloom filter, gossip anti-entropy, and replica prewarm execute in AOT-compiled Gerbil-Scheme (8 x u32 unboxed fixnums) with zero new C files and zero new FFI shims, reusing only existing raw-byte SHA-256. */
  }

  requirement def ReqZeroFalseNegativeBloom {
    doc /* REQ-FBI-02: Deterministic 4-probe 256-bit Merkle Prefix Bloom filter guarantees zero false negatives on insert and monotone preservation under bitwise OR merge across peers. */
  }

  requirement def ReqGossipAntiEntropySeal {
    doc /* REQ-FBI-03: Cross-node gossip digests enforce zero-tenant 403, tampered FIPS 180-4 SHA-256 seal 422, stale/replayed epoch 409, and expired TTL 410, advancing peer epoch strictly monotonically. */
  }

  requirement def ReqBoundedHeadroomSafePrewarm {
    doc /* REQ-FBI-04: Read-only replica prewarm skips already-warm and cold prefixes with 0 blocks, rejects draining/circuit-open or reserve-breaching targets with 503, and guarantees remaining_free >= min_reserve_kv_blocks and planned <= 64. */
  }

  requirement def ReqTableConvergedEightLevelProto {
    doc /* REQ-FBI-05: Four /v1/protocols/inventory/* routes converge into the single declarative control-plane table (17 routes total) with zero gateway/listener edits and 8-level json-proto inheritance (kontinuum-emmu-federated-bloom-v1). */
  }

  requirement def ReqExplicitYuanxuDiNoAny {
    doc /* REQ-FBI-06: Runtime.emmu +federated-bloom-inventory is mounted explicitly with sealed POO types and three domain enums, zero untyped wildcards, and policy_bits == 0. */
  }

  calc def Audit {
    in newCFiles : Integer = 0;
    in newFfiFiles : Integer = 0;
    in policyBits : Integer = 0;
    in bloomWords : Integer = 8;
    in bloomBits : Integer = 256;
    in convergedRoutes : Integer = 17;
    in inheritanceDepth : Integer = 8;
    in capsMask : Integer = 31;
    in freeKv : Integer = 96;
    in reserveKv : Integer = 80;
    in requestedBlocks : Integer = 32;
    in maxPrewarm : Integer = 64;
    in plannedBlocks : Integer = 16;
    in remainingKv : Integer = 80;
    in gossipOldEpoch : Integer = 4;
    in gossipNewEpoch : Integer = 5;

    attribute w1ZeroNewC : Boolean = (newCFiles == 0) and (newFfiFiles == 0);
    attribute w2ZeroPolicyBits : Boolean = (policyBits == 0);
    attribute w3BloomGeometry : Boolean = (bloomWords * 32 == bloomBits) and (bloomBits == 256);
    attribute w4CapsComplete : Boolean = (capsMask == 31);
    attribute w5ConvergedRoutes : Boolean = (convergedRoutes == 17);
    attribute w6ProtoDepth : Boolean = (inheritanceDepth == 8);
    attribute w7PrewarmPositive : Boolean = (plannedBlocks > 0);
    attribute w8PrewarmBounded : Boolean = (plannedBlocks <= requestedBlocks) and (plannedBlocks <= maxPrewarm);
    attribute w9ReservePreserved : Boolean = (remainingKv >= reserveKv);
    attribute w10KvConserved : Boolean = (plannedBlocks + remainingKv == freeKv);
    attribute w11EpochMonotone : Boolean = (gossipNewEpoch > gossipOldEpoch);
    attribute w12OverlapCapped : Boolean = (16 <= bloomBits);

    return : Boolean =
      w1ZeroNewC and
      w2ZeroPolicyBits and
      w3BloomGeometry and
      w4CapsComplete and
      w5ConvergedRoutes and
      w6ProtoDepth and
      w7PrewarmPositive and
      w8PrewarmBounded and
      w9ReservePreserved and
      w10KvConserved and
      w11EpochMonotone and
      w12OverlapCapped;
  }
}
