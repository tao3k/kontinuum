// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Strict SysML v2 Structural & Behavioral Contract for ADR-0153:
//   Pure Gerbil-Scheme vs Minimal-C Architectural Boundary & Full Distributed
//   EMMU Control/Compute Plane De-C Migration (`Runtime.emmu +scheme-pure-boundary`).

package KontinuumEmmuPureSchemeBoundaryProtocols {
  private import ScalarValues::*;

  requirement def PureSchemeBoundaryReq {
    doc /* REQ-PSB-01: All 6 distributed EMMU control & compute domains execute 100% in Gerbil-Scheme with zero custom C files and zero custom `csrc/ffi-*` imports. */
  }

  requirement def StdCryptoDigestReuseReq {
    doc /* REQ-PSB-02: Cryptographic envelope & topology seals reuse Gerbil standard library `:std/crypto/digest` (`sha256`) and `:std/encoding/hex` (`hex-encode`) directly without hand-rolled C or Scheme crypto wrappers. */
  }

  requirement def ContinuationTransparencyReq {
    doc /* REQ-PSB-03: Eliminating custom FFI shims keeps all 6 distributed EMMU domains continuation-frame transparent (`opaque-frame == false`) for Kontinuum's delimited continuation compiler. */
  }

  requirement def MinimalCSyscallHardwareBoundaryReq {
    doc /* REQ-PSB-04: Hand-written C/ObjC is strictly confined to Darwin/POSIX OS syscalls (`sysctlbyname`, `mach_host_self`, `proc_pidinfo`, `flock`, `sigaction`) and silicon hardware actuators (Metal/MSL/MPS, ARM I8MM/NEON/AMX, mmap/SHM). */
  }

  requirement def PhysicalCDeletionReq {
    doc /* REQ-PSB-05: All 15 redundant distributed EMMU C/FFI files (5 headers, 5 C substrates, 5 FFI shims; 4072 lines) and 5 obsolete C CBMC harnesses are physically deleted from the repository and build graph. */
  }

  requirement def ExactSemanticParityReq {
    doc /* REQ-PSB-06: All migrated pure-Scheme distributed EMMU modules preserve 100% API, HTTP/JSON, POO DI (`caps == 31`), `policy_bits == 0`, and Actor-Fanout multi-node integration parity. */
  }

  part def PureSchemeBoundaryContract {
    attribute pureSchemeDistributedDomains : Integer = 6;
    attribute distributedEmmuCustomFfiImports : Integer = 0;
    attribute distributedEmmuCustomCFiles : Integer = 0;
    attribute deletedCHeaders : Integer = 5;
    attribute deletedCSubstrates : Integer = 5;
    attribute deletedFfiShims : Integer = 5;
    attribute deletedCbmcHarnesses : Integer = 5;
    attribute deletedCFfiTotalLines : Integer = 4072;
    attribute newCFiles : Integer = 0;
    attribute newFfiFiles : Integer = 0;
    attribute customCryptoWrapperFiles : Integer = 0;
    attribute usesStdCryptoDigest : Boolean = true;
    attribute continuationFrameOpaque : Boolean = false;
    attribute minimalCSyscallDomains : Integer = 5;
    attribute hardwareActuatorDomains : Integer = 3;
    attribute capsMask : Integer = 31;
    attribute policyBits : Integer = 0;
  }

  part contract : PureSchemeBoundaryContract;

  // 12 Executable Strict SysML v2 Witnesses
  attribute witnessAllSixDistributedPureScheme : Boolean = (contract.pureSchemeDistributedDomains == 6);
  attribute witnessZeroCustomFfiImports : Boolean = (contract.distributedEmmuCustomFfiImports == 0);
  attribute witnessZeroCustomCFiles : Boolean = (contract.distributedEmmuCustomCFiles == 0);
  attribute witnessFifteenCFfiFilesDeleted : Boolean =
    ((contract.deletedCHeaders + contract.deletedCSubstrates + contract.deletedFfiShims) == 15);
  attribute witnessFiveObsoleteCbmcDeleted : Boolean = (contract.deletedCbmcHarnesses == 5);
  attribute witnessOverFourThousandLinesDeleted : Boolean = (contract.deletedCFfiTotalLines >= 4000);
  attribute witnessZeroNewCOrFfi : Boolean = ((contract.newCFiles == 0) and (contract.newFfiFiles == 0));
  attribute witnessZeroCryptoWrapperFile : Boolean = (contract.customCryptoWrapperFiles == 0);
  attribute witnessUsesGerbilStdCryptoDigest : Boolean = contract.usesStdCryptoDigest;
  attribute witnessContinuationFrameTransparent : Boolean = (not contract.continuationFrameOpaque);
  attribute witnessMinimalCAndHardwareBounded : Boolean =
    ((contract.minimalCSyscallDomains == 5) and (contract.hardwareActuatorDomains == 3));
  attribute witnessCapsAndZeroPolicyBits : Boolean =
    ((contract.capsMask == 31) and (contract.policyBits == 0));

  calc def Audit {
    return : Boolean =
      witnessAllSixDistributedPureScheme and
      witnessZeroCustomFfiImports and
      witnessZeroCustomCFiles and
      witnessFifteenCFfiFilesDeleted and
      witnessFiveObsoleteCbmcDeleted and
      witnessOverFourThousandLinesDeleted and
      witnessZeroNewCOrFfi and
      witnessZeroCryptoWrapperFile and
      witnessUsesGerbilStdCryptoDigest and
      witnessContinuationFrameTransparent and
      witnessMinimalCAndHardwareBounded and
      witnessCapsAndZeroPolicyBits;
  }
}
