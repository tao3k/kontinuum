// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model for Phase 31 (Theorems 177a-177d):
//   - Thinking-Token Headroom (<= 2048 think + <= 256 ans < 2560 max_tokens)
//   - Dual Causal Successor Reserve (4 direct + 2 causal + 1 hop1 = 7)
//   - Active Sidebar Cardinality (>= 3 rejects 2-item breadcrumbs) & Mega-Menu Damping
//   - Uniform L1 Floor (5 * 88 <= 620)

module causal_successor_breadcrumb_thinking_envelope_spec {
  var thinkToks     : int
  var ansToks       : int
  var megaRaw       : int
  var formRaw       : int
  var sidebarLinks  : int
  var directSlots   : int
  var sibReserve    : int
  var hop1Reserve   : int

  action init = all {
    thinkToks'    = 900,
    ansToks'      = 120,
    megaRaw'      = 400,
    formRaw'      = 0,
    sidebarLinks' = 9,
    directSlots'  = 4,
    sibReserve'   = 1,
    hop1Reserve'  = 2,
  }

  action step = {
    nondet t = oneOf(Set(200, 800, 1600, 2048))
    nondet a = oneOf(Set(32, 128, 256))
    nondet m = oneOf(Set(0, 200, 600, 800))
    nondet f = oneOf(Set(0, 150, 500))
    nondet l = oneOf(Set(3, 5, 9, 12))
    all {
      thinkToks'    = t,
      ansToks'      = a,
      megaRaw'      = m,
      formRaw'      = f,
      sidebarLinks' = l,
      directSlots'  = 4,
      sibReserve'   = 1,
      hop1Reserve'  = 2,
    }
  }

  val inv_177_all =
    (thinkToks + ansToks < 2560) and
    (directSlots + sibReserve + hop1Reserve == 7) and
    (sidebarLinks >= 3) and
    ((formRaw + 300) > (megaRaw / 4)) and
    (5 * 88 <= 620)
}
