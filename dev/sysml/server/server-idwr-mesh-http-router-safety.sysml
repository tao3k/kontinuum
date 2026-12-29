// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshHttpRouterSafety {
  requirement <'REQ-SERVER-IDWR-MESH-HTTP-ROUTER-01'> MeshHttpRouterSafety {
    doc /* server/http-plane/features/cluster-gateway/mesh-http-router.ss enforces strict fail-closed Content-Length parsing bounded by 64 MiB with duplicate-conflict rejection, blocks CRLF response splitting in pure response-head formatting, validates request-line origin paths and u32 tenants, and eliminates per-header string-downcase and string->utf8 heap allocations. */
  }
}
