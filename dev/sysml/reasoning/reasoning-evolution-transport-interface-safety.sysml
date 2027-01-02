// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionTransportInterfaceSafety {
  requirement <'REQ-REASONING-EVOLUTION-TRANSPORT-IFACE-01'> EvolutionTransportInterfaceSafety {
    doc /* reasoning/evolution/transport-interface.ss enforces fail-closed tagged raw-slab wire message construction and zero-alloc single-pass validation (non-empty peer-did and tag, non-negative fixnum stream-id and block-idx, bounded u8vector payload, overflow-safe span validation) plus exact 2-element peer-disconnected reply validation. */
  }
}
