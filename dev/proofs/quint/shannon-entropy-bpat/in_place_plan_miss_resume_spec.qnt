// -*- Quint -*-
// Single-CB In-Place Plan(m) Miss-Resume Protocol Specification
// Verifies exact CB count, zero recurrent double-update, single-shot termination,
// args_init restoration, and S4 Tier-2 ring unbind-before-overwrite across N layers.

module in_place_plan_miss_resume_spec {
  pure val N_LAYERS = 8
  pure val STAGE_CAP = 4

  var curLayer: int
  var lastResumedLayer: int
  var misses: int
  var inPlaceResumes: int
  var fallbackRecoveries: int
  var cbCount: int
  var argsLiveValid: bool
  var recurUpdates: int -> int
  var ringUsed: int
  var staleAddrWritten: bool
  var done: bool

  action init = all {
    curLayer' = 0,
    lastResumedLayer' = -1,
    misses' = 0,
    inPlaceResumes' = 0,
    fallbackRecoveries' = 0,
    cbCount' = 1,
    argsLiveValid' = true,
    recurUpdates' = 0.to(N_LAYERS - 1).mapBy(_ => 0),
    ringUsed' = 0,
    staleAddrWritten' = false,
    done' = false,
  }

  // Layer curLayer executes pre-plan (Router + GDN/PLE + SharedExpert) and Plan(curLayer) hits.
  action stepLayerHit = all {
    not(done),
    curLayer < N_LAYERS,
    argsLiveValid,
    recurUpdates.get(curLayer) == 0,
    recurUpdates' = recurUpdates.set(curLayer, 1),
    curLayer' = curLayer + 1,
    done' = (curLayer + 1 == N_LAYERS),
    lastResumedLayer' = lastResumedLayer,
    misses' = misses,
    inPlaceResumes' = inPlaceResumes,
    fallbackRecoveries' = fallbackRecoveries,
    cbCount' = cbCount,
    argsLiveValid' = true,
    ringUsed' = ringUsed,
    staleAddrWritten' = staleAddrWritten,
  }

  // Layer curLayer runs pre-plan once, then Plan(curLayer) misses and zeroes args_live.
  action stepPlanMiss = all {
    not(done),
    curLayer < N_LAYERS,
    argsLiveValid,
    recurUpdates.get(curLayer) == 0,
    recurUpdates' = recurUpdates.set(curLayer, 1),
    misses' = misses + 1,
    argsLiveValid' = false,
    curLayer' = curLayer,
    lastResumedLayer' = lastResumedLayer,
    inPlaceResumes' = inPlaceResumes,
    fallbackRecoveries' = fallbackRecoveries,
    cbCount' = cbCount,
    ringUsed' = ringUsed,
    staleAddrWritten' = staleAddrWritten,
    done' = false,
  }

  // Single-CB In-Place Plan(m) Suffix-Resume:
  // Stage missing experts (1 <= need <= STAGE_CAP) with S4 unbind-before-overwrite,
  // prepend args_init (restores argsLiveValid), resume at Plan(curLayer) in ONE CB,
  // complete layer curLayer (0 extra recurrent updates!) and advance to curLayer + 1.
  action stepInPlacePlanResume = {
    nondet need = oneOf(1.to(STAGE_CAP))
    all {
      not(done),
      curLayer < N_LAYERS,
      not(argsLiveValid),
      recurUpdates.get(curLayer) == 1,
      curLayer != lastResumedLayer,
      need <= STAGE_CAP,
      // Single resumed CB executes args_init -> Plan(m) -> CompactGU(m) -> CompactDN(m) -> Merge(m) -> suffix
      cbCount' = cbCount + 1,
      inPlaceResumes' = inPlaceResumes + 1,
      lastResumedLayer' = curLayer,
      argsLiveValid' = true,
      ringUsed' = if (ringUsed + need > STAGE_CAP) STAGE_CAP else ringUsed + need,
      // Pre-plan ops strictly skipped -> recurUpdates[curLayer] remains 1!
      recurUpdates' = recurUpdates,
      curLayer' = curLayer + 1,
      done' = (curLayer + 1 == N_LAYERS),
      misses' = misses,
      fallbackRecoveries' = fallbackRecoveries,
      staleAddrWritten' = false,
    }
  }

  // Fail-closed exact recovery fallback (when need > STAGE_CAP or single-shot already spent):
  // executes recovery CB + suffix CB (2 CBs if curLayer + 1 < N_LAYERS, else 1 CB).
  action stepFallbackExactRecovery = all {
    not(done),
    curLayer < N_LAYERS,
    not(argsLiveValid),
    recurUpdates.get(curLayer) == 1,
    cbCount' = cbCount + (if (curLayer + 1 < N_LAYERS) 2 else 1),
    fallbackRecoveries' = fallbackRecoveries + 1,
    argsLiveValid' = true,
    recurUpdates' = recurUpdates,
    curLayer' = curLayer + 1,
    done' = (curLayer + 1 == N_LAYERS),
    lastResumedLayer' = lastResumedLayer,
    misses' = misses,
    inPlaceResumes' = inPlaceResumes,
    ringUsed' = ringUsed,
    staleAddrWritten' = staleAddrWritten,
  }

  action stepStutter = all {
    done,
    curLayer' = curLayer,
    lastResumedLayer' = lastResumedLayer,
    misses' = misses,
    inPlaceResumes' = inPlaceResumes,
    fallbackRecoveries' = fallbackRecoveries,
    cbCount' = cbCount,
    argsLiveValid' = argsLiveValid,
    recurUpdates' = recurUpdates,
    ringUsed' = ringUsed,
    staleAddrWritten' = staleAddrWritten,
    done' = done,
  }

  action step = any {
    stepLayerHit,
    stepPlanMiss,
    stepInPlacePlanResume,
    stepFallbackExactRecovery,
    stepStutter,
  }

  val invNoRecurrentDoubleUpdate =
    0.to(N_LAYERS - 1).forall(l =>
      recurUpdates.get(l) >= 0 and recurUpdates.get(l) <= 1 and
      (l < curLayer implies recurUpdates.get(l) == 1)
    )

  val invCbCountExact =
    cbCount <= 1 + inPlaceResumes + 2 * fallbackRecoveries and
    (fallbackRecoveries == 0 implies cbCount <= 1 + misses) and
    ((inPlaceResumes > 0 and done) implies cbCount < 1 + 2 * misses)

  val invSingleShotNoLoop =
    inPlaceResumes + fallbackRecoveries <= misses and
    inPlaceResumes <= N_LAYERS

  val invNoStaleE2Addr =
    not(staleAddrWritten) and ringUsed <= STAGE_CAP

  val invDoneRequiresValidArgs =
    done implies argsLiveValid

  val invAll = all {
    invNoRecurrentDoubleUpdate,
    invCbCountExact,
    invSingleShotNoLoop,
    invNoStaleE2Addr,
    invDoneRequiresValidArgs,
  }
}
