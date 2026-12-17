// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeFastRpcEncodeSafety {
  requirement def RuntimeFastRpcEncodeSafetyReq {
    doc /* Bit-30 fast-lane control RPC encoder enforces O(1) 16-opcode registry,
           single-pass UTF-8 and u16 port validation, fail-closed u64/u32 vector bounds,
           and IDWR chosen-slot and confidence invariants before frame allocation. */
  }
  part def FastRpcEncode {
    attribute sourceModule = "runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_fast_rpc_encode_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/GraphKvStructuralWake.lean";
    attribute opcodeCount = 16;
  }
}
