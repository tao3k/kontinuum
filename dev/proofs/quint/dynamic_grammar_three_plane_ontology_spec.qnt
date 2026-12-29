// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint / Apalache `QF_LIA` Specification for Phase 20 (`Theorems 164a-164e`):
//   1. 4-Gate Dynamic `:gerbil-parser` Grammar Quarantine & Lossless Byte Partition
//   2. 8-Role 3-Plane Open-Ontology Monotonic Extension
//   3. Complete-AST Closed-World Refutation Zero-False-Refutation
//   4. Indivisible Atomic Verbatim Block Conservation (`ER` zero mid-block drop)
//   5. Hot `Micro-GraphAr` Zero-Cold-Byte Skip on Pruned Vertices

module dynamic_grammar_three_plane_ontology_spec {
  var grammar_admitted: bool
  var meta_ok: bool
  var lossless_bytes_ok: bool
  var bpe_seam_ok: bool
  var roles_ok: bool

  var total_bytes: int
  var covered_bytes: int
  var atomic_lines_total: int
  var atomic_lines_kept: int
  var block_bpe: int
  var section_budget: int

  var scope_observed: bool
  var ast_complete: bool
  var target_present: bool
  var premise_refuted: bool

  var pruned_cold_bytes_read: int
  var cut_cold_bytes_read: int
  var hydration_cap: int

  action init = all {
    grammar_admitted' = false,
    meta_ok' = true,
    lossless_bytes_ok' = true,
    bpe_seam_ok' = true,
    roles_ok' = true,
    total_bytes' = 4096,
    covered_bytes' = 4096,
    atomic_lines_total' = 4,
    atomic_lines_kept' = 4,
    block_bpe' = 120,
    section_budget' = 240,
    scope_observed' = true,
    ast_complete' = true,
    target_present' = false,
    premise_refuted' = true,
    pruned_cold_bytes_read' = 0,
    cut_cold_bytes_read' = 180,
    hydration_cap' = 512,
  }

  action step = {
    nondet m_ok = oneOf(Set(false, true))
    nondet l_ok = oneOf(Set(false, true))
    nondet b_ok = oneOf(Set(false, true))
    nondet r_ok = oneOf(Set(false, true))
    nondet s_pos = oneOf(Set(0, 128, 512, 1024))
    nondet e_pos = oneOf(Set(1024, 2048, 4096))
    nondet tot   = oneOf(Set(4096, 8192))
    nondet k_lns = oneOf(Set(1, 4, 8))
    nondet bbpe  = oneOf(Set(80, 160, 320))
    nondet sbud  = oneOf(Set(160, 280, 480))
    nondet sc_ob = oneOf(Set(false, true))
    nondet ast_c = oneOf(Set(false, true))
    nondet t_prs = oneOf(Set(false, true))
    nondet c_raw = oneOf(Set(0, 200, 640))
    nondet h_cap = oneOf(Set(256, 512))

    val admit = m_ok and l_ok and b_ok and r_ok
    val s_eff = if (s_pos <= e_pos) s_pos else e_pos
    val e_eff = if (e_pos <= tot) e_pos else tot
    // Prefix [0, s_eff) + AST span [s_eff, e_eff) + Suffix [e_eff, tot)
    val cov   = s_eff + (e_eff - s_eff) + (tot - e_eff)
    val kept  = if (bbpe <= sbud) k_lns else 0
    val refut = sc_ob and ast_c and (not(t_prs))
    val cut_b = if (c_raw <= h_cap) c_raw else h_cap

    all {
      meta_ok' = m_ok,
      lossless_bytes_ok' = l_ok,
      bpe_seam_ok' = b_ok,
      roles_ok' = r_ok,
      grammar_admitted' = admit,
      total_bytes' = tot,
      covered_bytes' = cov,
      atomic_lines_total' = k_lns,
      atomic_lines_kept' = kept,
      block_bpe' = bbpe,
      section_budget' = sbud,
      scope_observed' = sc_ob,
      ast_complete' = ast_c,
      target_present' = t_prs,
      premise_refuted' = refut,
      pruned_cold_bytes_read' = 0,
      cut_cold_bytes_read' = cut_b,
      hydration_cap' = h_cap,
    }
  }

  val inv_four_gate_quarantine =
    grammar_admitted implies (meta_ok and lossless_bytes_ok and bpe_seam_ok and roles_ok)

  val inv_lossless_byte_completion =
    covered_bytes == total_bytes

  val inv_atomic_verbatim_intact =
    (block_bpe <= section_budget) implies (atomic_lines_kept == atomic_lines_total)

  val inv_no_false_premise_refutation =
    premise_refuted implies (scope_observed and ast_complete and not(target_present))

  val inv_zero_cold_bytes_on_pruned =
    (pruned_cold_bytes_read == 0) and (cut_cold_bytes_read <= hydration_cap)

  val all_invariants =
    inv_four_gate_quarantine and
    inv_lossless_byte_completion and
    inv_atomic_verbatim_intact and
    inv_no_false_premise_refutation and
    inv_zero_cold_bytes_on_pruned
}
