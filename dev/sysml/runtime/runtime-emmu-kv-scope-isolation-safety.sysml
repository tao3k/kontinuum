// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvScopeIsolationSafety {
  requirement <'REQ-RUNTIME-EMMU-KV-SCOPE-ISOLATION-01'> KvScopeIsolationSafety {
    doc /* runtime/emmu-kv/features/kv-scope/scope.ss enforces physical 4-tuple KV prefix non-aliasing, rejects delimiter '|' and control-byte injection in components via zero-alloc fixnum scans, validates composite-scope-key coherence fail-closed, and accelerates hot-path prefix admission with pre-interned reason strings and eq? fast paths. */
  }
}
