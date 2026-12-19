// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerWireHttpFramingSafety {
  requirement def HttpFramingReq {
    doc /* Fail-closed RFC-9112 HTTP/1.1 framing: Transfer-Encoding smuggling 400,
         * duplicate/invalid Content-Length 400, 413 header/body cap, 503 conn cap,
         * atomic fault accounting, and eager POO sealing. */
  }
  part def HttpFramingComponent {
    attribute sourcePath = "server/wire/http-framing.ss";
    attribute quintSpec  = "dev/proofs/quint/server_wire_http_framing_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/CasDefaultBuildUnanchoredRoutePurgeAndTenantStreamHardeningSafety.lean";
    attribute maxHeaderBytes = 16384;
    attribute maxBodyBytes = 1048576;
  }
}
