// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneAuditPolicyServingSafety {
  requirement <'REQ-SERVER-HTTP-PLANE-AUDIT-POLICY-SERVING-01'> AuditPolicyServingSafety {
    doc /* server/http-plane/emmu-audit-policy-serving.ss enforces O(1) immutable route and event-kind LUT dispatch, fail-closed rejection of unknown explicit event kinds and CRLF/control-byte JSONL detail injection, and zero-allocation constant error responses without redundant response hash copies. */
  }
}
