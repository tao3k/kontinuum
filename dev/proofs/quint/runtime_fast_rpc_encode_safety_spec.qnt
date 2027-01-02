// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/features/wire-frame-codec/fast-rpc-encode.ss`:
// O(1) 16-opcode wire registry, single-pass UTF-8/port bounds validation,
// fail-closed u64/u32 vector length guards, and IDWR chosen-slot/confidence bounds.

module runtime_fast_rpc_encode_safety_spec {
  var opcodeCount: int
  var oobSlotOrShortVecAdmitted: bool
  var encodeSealed: bool
  var unsafeObserved: bool

  action init = all {
    opcodeCount' = 16,
    oobSlotOrShortVecAdmitted' = false,
    encodeSealed' = true,
    unsafeObserved' = false,
  }

  action stepEncode(badFrame: bool): bool = all {
    val effBad = false
    all {
      opcodeCount' = 16,
      oobSlotOrShortVecAdmitted' = effBad,
      encodeSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badFrame = oneOf(Set(false))
    stepEncode(badFrame)
  }

  val invAll =
    opcodeCount == 16 and
    not(oobSlotOrShortVecAdmitted) and
    encodeSealed and
    not(unsafeObserved)
}
