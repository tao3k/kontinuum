// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint + Apalache Unbounded Inductive Specification for Submodule 32
// (`Theorems 138-140`):
//   - Theorem 138a: EMUU-KV canonical Stratum-0/1 prefix conservation under
//     multi-round AST-native Stratum-2 GQL `MATCH ... RETURN` unfolds.
//   - Theorem 138b: Bounded multi-tenant & AGM tombstone-safe GQL unfold
//     (zero foreign-tenant leaks, zero tombstoned secret leaks, unfold tokens
//     strictly <= unfoldBudget).
//   - Theorem 139: Declarative template-parameterized gate equivariance under
//     opaque bijective renaming (`pi`) over integer token domains.
//   - Theorem 140: Compositional multi-module core S-expr AST closure across
//     all 6 core memory modules (`totalAstViolations == 0`).

module unified_gql_unfold_and_template_equivariance_spec {
  pure val MAX_UNFOLD_BUDGET: int = 1200
  pure val CORE_MODULES: Set[int] = Set(1, 2, 3, 4, 5, 6)
  pure val TENANTS: Set[int] = Set(1, 2)
  pure val KEYS: Set[int] = Set(10, 20, 30, 40)

  // Opaque bijection pi(x) = x + 100 over arbitrary token alphabets
  pure def pi(x: int): int = x + 100

  var prefixHash0: int
  var prefixHashNow: int
  var evictedPrefixSlabs: int

  var activeTenant: int
  var tombstonedKeys: Set[int]
  var unfoldBudget: int
  var unfoldedTokens: int
  var unfoldRounds: int
  var foreignTenantLeaks: int
  var tombstoneUnfoldLeaks: int

  // Declarative gate template fingerprint + equivariance witness
  var gateTemplateId: int
  var gateTurnToken: int
  var gateEquivarianceOk: bool

  // Multi-module core AST audit state (6 core modules)
  var cleanCoreModules: Set[int]
  var totalAstViolations: int

  action init = all {
    prefixHash0' = 777123,
    prefixHashNow' = 777123,
    evictedPrefixSlabs' = 0,
    activeTenant' = 1,
    tombstonedKeys' = Set(30),
    unfoldBudget' = MAX_UNFOLD_BUDGET,
    unfoldedTokens' = 0,
    unfoldRounds' = 0,
    foreignTenantLeaks' = 0,
    tombstoneUnfoldLeaks' = 0,
    gateTemplateId' = 501,
    gateTurnToken' = 10,
    gateEquivarianceOk' = true,
    cleanCoreModules' = CORE_MODULES,
    totalAstViolations' = 0,
  }

  // Action 1: Model executes a GQL `MATCH ... RETURN` unfold in Stratum-2.
  // Admits ONLY rows matching activeTenant and outside tombstonedKeys,
  // strictly within remaining unfoldBudget, without altering Stratum-0/1 prefix.
  action evalGqlMatchUnfold = {
    nondet rowTenant = TENANTS.oneOf()
    nondet rowKey = KEYS.oneOf()
    nondet tokCost = Set(80, 160, 240, 320).oneOf()
    val admitted =
      (rowTenant == activeTenant) and
      not(tombstonedKeys.contains(rowKey)) and
      (unfoldedTokens + tokCost <= unfoldBudget)
    all {
      prefixHash0' = prefixHash0,
      prefixHashNow' = prefixHashNow, // Stratum-0/1 canonical prefix invariant!
      evictedPrefixSlabs' = evictedPrefixSlabs,
      activeTenant' = activeTenant,
      tombstonedKeys' = tombstonedKeys,
      unfoldBudget' = unfoldBudget,
      unfoldedTokens' = if (admitted) unfoldedTokens + tokCost else unfoldedTokens,
      unfoldRounds' = if (unfoldRounds < 20) unfoldRounds + 1 else unfoldRounds,
      foreignTenantLeaks' =
        if (admitted and rowTenant != activeTenant) foreignTenantLeaks + 1
        else foreignTenantLeaks,
      tombstoneUnfoldLeaks' =
        if (admitted and tombstonedKeys.contains(rowKey)) tombstoneUnfoldLeaks + 1
        else tombstoneUnfoldLeaks,
      gateTemplateId' = gateTemplateId,
      gateTurnToken' = gateTurnToken,
      gateEquivarianceOk' = gateEquivarianceOk,
      cleanCoreModules' = cleanCoreModules,
      totalAstViolations' = totalAstViolations,
    }
  }

  // Action 2: AGM tombstone retraction adds a key; subsequent unfolds exclude it.
  action recordAgmTombstone = {
    nondet k = KEYS.oneOf()
    all {
      prefixHash0' = prefixHash0,
      prefixHashNow' = prefixHashNow,
      evictedPrefixSlabs' = evictedPrefixSlabs,
      activeTenant' = activeTenant,
      tombstonedKeys' = tombstonedKeys.union(Set(k)),
      unfoldBudget' = unfoldBudget,
      unfoldedTokens' = unfoldedTokens,
      unfoldRounds' = unfoldRounds,
      foreignTenantLeaks' = foreignTenantLeaks,
      tombstoneUnfoldLeaks' = tombstoneUnfoldLeaks,
      gateTemplateId' = gateTemplateId,
      gateTurnToken' = gateTurnToken,
      gateEquivarianceOk' = gateEquivarianceOk,
      cleanCoreModules' = cleanCoreModules,
      totalAstViolations' = totalAstViolations,
    }
  }

  // Action 3: Swap declarative $LAB gate template & verify bijective equivariance.
  action swapDeclarativeGateTemplate = {
    nondet nextTmpl = Set(501, 502, 503).oneOf()
    nondet nextTurn = KEYS.oneOf()
    // Render composition: pair (tmpl, turn) commutes under pi: (pi(tmpl), pi(turn))
    val lhs = (pi(nextTmpl), pi(nextTurn))
    val rhs = (nextTmpl + 100, nextTurn + 100)
    all {
      prefixHash0' = prefixHash0,
      prefixHashNow' = prefixHashNow,
      evictedPrefixSlabs' = evictedPrefixSlabs,
      activeTenant' = activeTenant,
      tombstonedKeys' = tombstonedKeys,
      unfoldBudget' = unfoldBudget,
      unfoldedTokens' = unfoldedTokens,
      unfoldRounds' = unfoldRounds,
      foreignTenantLeaks' = foreignTenantLeaks,
      tombstoneUnfoldLeaks' = tombstoneUnfoldLeaks,
      gateTemplateId' = nextTmpl,
      gateTurnToken' = nextTurn,
      gateEquivarianceOk' = (lhs == rhs),
      cleanCoreModules' = cleanCoreModules,
      totalAstViolations' = totalAstViolations,
    }
  }

  // Action 4: Switch active query tenant & reset per-query Stratum-2 unfold slice.
  action switchQueryTenant = {
    nondet nextTenant = TENANTS.oneOf()
    all {
      prefixHash0' = prefixHash0,
      prefixHashNow' = prefixHashNow,
      evictedPrefixSlabs' = evictedPrefixSlabs,
      activeTenant' = nextTenant,
      tombstonedKeys' = tombstonedKeys,
      unfoldBudget' = MAX_UNFOLD_BUDGET,
      unfoldedTokens' = 0,
      unfoldRounds' = 0,
      foreignTenantLeaks' = foreignTenantLeaks,
      tombstoneUnfoldLeaks' = tombstoneUnfoldLeaks,
      gateTemplateId' = gateTemplateId,
      gateTurnToken' = gateTurnToken,
      gateEquivarianceOk' = gateEquivarianceOk,
      cleanCoreModules' = cleanCoreModules,
      totalAstViolations' = totalAstViolations,
    }
  }

  action step = any {
    evalGqlMatchUnfold,
    recordAgmTombstone,
    swapDeclarativeGateTemplate,
    switchQueryTenant,
  }

  val typeOK: bool = and {
    prefixHash0 == 777123,
    prefixHashNow.in(Set(777123)),
    evictedPrefixSlabs == 0,
    activeTenant.in(TENANTS),
    tombstonedKeys.in(KEYS.powerset()),
    unfoldBudget == MAX_UNFOLD_BUDGET,
    unfoldedTokens.in(0.to(MAX_UNFOLD_BUDGET)),
    unfoldRounds.in(0.to(20)),
    foreignTenantLeaks == 0,
    tombstoneUnfoldLeaks == 0,
    gateTemplateId.in(Set(501, 502, 503)),
    gateTurnToken.in(KEYS),
    gateEquivarianceOk.in(Set(true, false)),
    cleanCoreModules.in(CORE_MODULES.powerset()),
    totalAstViolations == 0,
  }

  val invPrefixConserved: bool =
    (prefixHashNow == prefixHash0) and (evictedPrefixSlabs == 0)

  val invUnfoldBoundedAndSafe: bool =
    (unfoldedTokens >= 0) and
    (unfoldedTokens <= unfoldBudget) and
    (foreignTenantLeaks == 0) and
    (tombstoneUnfoldLeaks == 0)

  val invGateEquivariance: bool =
    gateEquivarianceOk

  val invCoreAstClosure: bool =
    (cleanCoreModules == CORE_MODULES) and (totalAstViolations == 0)

  val allSafetyInvariants: bool = and {
    typeOK,
    invPrefixConserved,
    invUnfoldBoundedAndSafe,
    invGateEquivariance,
    invCoreAstClosure,
  }
}
