// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshClusterRouterPolicySafety {
  requirement <'REQ-SERVER-IDWR-CLUSTER-ROUTER-POLICY-01'> ClusterRouterPolicySafety {
    doc /* server/http-plane/features/cluster-gateway/cluster-router-policy.ss validates cluster router policy coherence, enforces CR/LF-safe hosts and 1..65535 ports in router-parse-backend-spec, parses HTTP status codes in zero-alloc fixnum arithmetic within [100, 599], and filters hop-by-hop proxy headers without string-downcase heap allocations. */
  }
}
