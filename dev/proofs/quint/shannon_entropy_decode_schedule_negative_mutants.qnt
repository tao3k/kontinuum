// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint verification for Shannon Predictive Entropy-Governed Decode &
// Speculative Scheduling Closure:
//   - Zero reduced-K `self-draft-fn` tombstone reachability in `decode-backend`
//   - Live `EntropyTreeGovernor.` BPAT wave accounting inside `decode-engine-run!`
//   - Maxwell's Demon thermodynamic observer admissibility in `mode-selector.ss`
//   - Zero dead `+mode-ridge-cap+` roofline branch dispatch
//   - Fail-closed rejection of purged `'external` / `'topk-tree` draft providers
// Positive invariant `InvSafe` + 5 adversarial negative mutants (`stepMut1..5`).

module shannon_entropy_decode_schedule_negative_mutants {
  var engine_waves: int
  var gov_waves_observed: int
  var gov_acc_toks: int
  var gov_wave_bytes: int
  var self_draft_calls: int

  var maxwell_throttles: int
  var maxwell_violations_admitted: int
  var ridge_cap_dispatches: int

  var provider_gen: int
  var active_provider_kind: str
  var purged_provider_registrations: int

  action init = all {
    engine_waves' = 0,
    gov_waves_observed' = 0,
    gov_acc_toks' = 0,
    gov_wave_bytes' = 0,
    self_draft_calls' = 0,

    maxwell_throttles' = 0,
    maxwell_violations_admitted' = 0,
    ridge_cap_dispatches' = 0,

    provider_gen' = 0,
    active_provider_kind' = "none",
    purged_provider_registrations' = 0,
  }

  pure def isAdmissibleKind(k: str): bool =
    k == "symbolic-dfa" or k == "lineage" or k == "mtp" or
    k == "endogenous" or k == "eagle3" or k == "dflash"

  pure def maxwellOk(obsMilli: int, elMilli: int, tauMilli: int, maxObsMilli: int): bool =
    elMilli > 1000 and
    obsMilli * elMilli <= maxObsMilli * (elMilli - 1000) and
    elMilli > tauMilli + obsMilli

  // Safe B=1 wave with live EntropyTreeGovernor BPAT observation
  action stepEngineB1Wave = all {
    engine_waves' = engine_waves + 1,
    gov_waves_observed' = gov_waves_observed + 1,
    gov_acc_toks' = gov_acc_toks + 1,
    gov_wave_bytes' = gov_wave_bytes + 1000,
    self_draft_calls' = self_draft_calls,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted,
    ridge_cap_dispatches' = ridge_cap_dispatches,

    provider_gen' = provider_gen,
    active_provider_kind' = active_provider_kind,
    purged_provider_registrations' = purged_provider_registrations,
  }

  // Safe speculative wave (cold-probe + EntropyTreeGovernor observed)
  action stepEngineSpecWave = {
    nondet nAcc = oneOf(Set(1, 2, 3, 4))
    all {
      engine_waves' = engine_waves + 1,
      gov_waves_observed' = gov_waves_observed + 1,
      gov_acc_toks' = gov_acc_toks + nAcc,
      gov_wave_bytes' = gov_wave_bytes + 1420,
      self_draft_calls' = self_draft_calls,

      maxwell_throttles' = maxwell_throttles,
      maxwell_violations_admitted' = maxwell_violations_admitted,
      ridge_cap_dispatches' = ridge_cap_dispatches,

      provider_gen' = provider_gen,
      active_provider_kind' = active_provider_kind,
      purged_provider_registrations' = purged_provider_registrations,
    }
  }

  // Safe mode-selector Maxwell's Demon gate: throttles when observer cost exceeds bound
  action stepModeSelectMaxwell = {
    nondet obsM = oneOf(Set(0, 50, 200, 600))
    nondet elM  = oneOf(Set(1200, 2400, 3200))
    nondet tauM = oneOf(Set(1100, 1400, 2000))
    val ok = (obsM == 0) or maxwellOk(obsM, elM, tauM, 250)
    all {
      engine_waves' = engine_waves,
      gov_waves_observed' = gov_waves_observed,
      gov_acc_toks' = gov_acc_toks,
      gov_wave_bytes' = gov_wave_bytes,
      self_draft_calls' = self_draft_calls,

      maxwell_throttles' = if (ok) maxwell_throttles else maxwell_throttles + 1,
      maxwell_violations_admitted' = maxwell_violations_admitted,
      ridge_cap_dispatches' = ridge_cap_dispatches,

      provider_gen' = provider_gen,
      active_provider_kind' = active_provider_kind,
      purged_provider_registrations' = purged_provider_registrations,
    }
  }

  // Safe provider registration: fail-closed on purged 'external / 'topk-tree kinds
  action stepRegisterProvider = {
    nondet k = oneOf(Set("endogenous", "mtp", "eagle3", "dflash", "external", "topk-tree"))
    val adm = isAdmissibleKind(k)
    all {
      engine_waves' = engine_waves,
      gov_waves_observed' = gov_waves_observed,
      gov_acc_toks' = gov_acc_toks,
      gov_wave_bytes' = gov_wave_bytes,
      self_draft_calls' = self_draft_calls,

      maxwell_throttles' = maxwell_throttles,
      maxwell_violations_admitted' = maxwell_violations_admitted,
      ridge_cap_dispatches' = ridge_cap_dispatches,

      provider_gen' = if (adm) provider_gen + 1 else provider_gen,
      active_provider_kind' = if (adm) k else active_provider_kind,
      purged_provider_registrations' = purged_provider_registrations,
    }
  }

  action step = any {
    stepEngineB1Wave,
    stepEngineSpecWave,
    stepModeSelectMaxwell,
    stepRegisterProvider,
  }

  // [RED-NEG 1]: Re-introducing dead reduced-K self-draft-fn invocation
  action stepMut1 = all {
    engine_waves' = engine_waves + 1,
    gov_waves_observed' = gov_waves_observed + 1,
    gov_acc_toks' = gov_acc_toks + 1,
    gov_wave_bytes' = gov_wave_bytes + 1000,
    self_draft_calls' = self_draft_calls + 1,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted,
    ridge_cap_dispatches' = ridge_cap_dispatches,

    provider_gen' = provider_gen,
    active_provider_kind' = active_provider_kind,
    purged_provider_registrations' = purged_provider_registrations,
  }

  // [RED-NEG 2]: Bypassing EntropyTreeGovernor BPAT observation on a wave
  action stepMut2 = all {
    engine_waves' = engine_waves + 1,
    gov_waves_observed' = gov_waves_observed,
    gov_acc_toks' = gov_acc_toks,
    gov_wave_bytes' = gov_wave_bytes,
    self_draft_calls' = self_draft_calls,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted,
    ridge_cap_dispatches' = ridge_cap_dispatches,

    provider_gen' = provider_gen,
    active_provider_kind' = active_provider_kind,
    purged_provider_registrations' = purged_provider_registrations,
  }

  // [RED-NEG 3]: Admitting a Maxwell's-Demon-violating speculative wave in mode-selector
  action stepMut3 = all {
    engine_waves' = engine_waves,
    gov_waves_observed' = gov_waves_observed,
    gov_acc_toks' = gov_acc_toks,
    gov_wave_bytes' = gov_wave_bytes,
    self_draft_calls' = self_draft_calls,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted + 1,
    ridge_cap_dispatches' = ridge_cap_dispatches,

    provider_gen' = provider_gen,
    active_provider_kind' = active_provider_kind,
    purged_provider_registrations' = purged_provider_registrations,
  }

  // [RED-NEG 4]: Dispatching dead roofline +mode-ridge-cap+ branch
  action stepMut4 = all {
    engine_waves' = engine_waves,
    gov_waves_observed' = gov_waves_observed,
    gov_acc_toks' = gov_acc_toks,
    gov_wave_bytes' = gov_wave_bytes,
    self_draft_calls' = self_draft_calls,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted,
    ridge_cap_dispatches' = ridge_cap_dispatches + 1,

    provider_gen' = provider_gen,
    active_provider_kind' = active_provider_kind,
    purged_provider_registrations' = purged_provider_registrations,
  }

  // [RED-NEG 5]: Registering purged 'external or 'topk-tree draft provider
  action stepMut5 = all {
    engine_waves' = engine_waves,
    gov_waves_observed' = gov_waves_observed,
    gov_acc_toks' = gov_acc_toks,
    gov_wave_bytes' = gov_wave_bytes,
    self_draft_calls' = self_draft_calls,

    maxwell_throttles' = maxwell_throttles,
    maxwell_violations_admitted' = maxwell_violations_admitted,
    ridge_cap_dispatches' = ridge_cap_dispatches,

    provider_gen' = provider_gen + 1,
    active_provider_kind' = "external",
    purged_provider_registrations' = purged_provider_registrations + 1,
  }

  val InvSafe = and {
    self_draft_calls == 0,
    gov_waves_observed == engine_waves,
    gov_acc_toks >= engine_waves,
    (engine_waves == 0 or gov_wave_bytes > 0),
    maxwell_violations_admitted == 0,
    ridge_cap_dispatches == 0,
    purged_provider_registrations == 0,
    active_provider_kind != "external",
    active_provider_kind != "topk-tree",
  }
}
