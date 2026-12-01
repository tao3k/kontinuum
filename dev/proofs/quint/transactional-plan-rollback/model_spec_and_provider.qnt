// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 17A Quint Protocol Spec: Declarative ModelSpec Graph IR &
// External Bare-Pointer Commodity Linear Provider Custody (`kappa -> 1.0`).

module model_spec_and_provider {
  type AttnTopology =
    | GqaDense
    | GqaQkNorm
    | MlaLatent
    | MlaSparseDsa

  type FfnTopology =
    | DenseSwiglu
    | SparseMoe

  type LinearMode =
    | FastCommodity
    | Audit0ULP

  type ProviderKind =
    | ProvNone
    | ProvBuiltin0Ulp
    | ProvExternalMpsFast

  type ModelMeta = {
    archTag: str,
    attn: AttnTopology,
    ffn: FfnTopology,
    kvBytesPerBlock: int,
    weightF16: bool,
  }

  pure def compileOpCount(attn: AttnTopology, ffn: FfnTopology): int = {
    val attnOps = match attn {
      | GqaDense     => 5
      | GqaQkNorm    => 6
      | MlaLatent    => 4
      | MlaSparseDsa => 4
    }
    val ffnOps = match ffn {
      | DenseSwiglu => 3
      | SparseMoe   => 3
    }
    attnOps + ffnOps
  }

  // Structural topology digest independent of `archTag` string!
  pure def structuralDigest(attn: AttnTopology, ffn: FfnTopology): int = {
    val a = match attn {
      | GqaDense     => 11
      | GqaQkNorm    => 17
      | MlaLatent    => 23
      | MlaSparseDsa => 31
    }
    val f = match ffn {
      | DenseSwiglu => 101
      | SparseMoe   => 211
    }
    a * 1000 + f
  }

  pure def providerSupportsAudit(p: ProviderKind): bool =
    p == ProvBuiltin0Ulp

  pure def selectProvider(mode: LinearMode, extRegistered: bool, weightF16: bool): ProviderKind =
    if (mode == Audit0ULP) {
      ProvBuiltin0Ulp
    } else if (extRegistered and weightF16) {
      ProvExternalMpsFast
    } else {
      ProvBuiltin0Ulp
    }

  var loadedModel: ModelMeta
  var compiledOps: int
  var compiledDigest: int
  var extMpsRegistered: bool
  var fastExtDispatches: int
  var auditExtDispatches: int
  var auditViolations: int
  var nameDriftViolations: int

  action init = all {
    loadedModel' = {
      archTag: "qwen2",
      attn: GqaDense,
      ffn: DenseSwiglu,
      kvBytesPerBlock: 4096,
      weightF16: true,
    },
    compiledOps' = compileOpCount(GqaDense, DenseSwiglu),
    compiledDigest' = structuralDigest(GqaDense, DenseSwiglu),
    extMpsRegistered' = false,
    fastExtDispatches' = 0,
    auditExtDispatches' = 0,
    auditViolations' = 0,
    nameDriftViolations' = 0,
  }

  action loadModelTopology(tag: str, attn: AttnTopology, ffn: FfnTopology, wF16: bool): bool = all {
    loadedModel' = {
      archTag: tag,
      attn: attn,
      ffn: ffn,
      kvBytesPerBlock: if (attn == MlaLatent or attn == MlaSparseDsa) 1024 else 4096,
      weightF16: wF16,
    },
    compiledOps' = compileOpCount(attn, ffn),
    compiledDigest' = structuralDigest(attn, ffn),
    extMpsRegistered' = extMpsRegistered,
    fastExtDispatches' = fastExtDispatches,
    auditExtDispatches' = auditExtDispatches,
    auditViolations' = auditViolations,
    nameDriftViolations' = nameDriftViolations,
  }

  // Renaming model arch tag with identical topology MUST keep compiledOps & digest identical.
  action renameArchSameTopology(newTag: str): bool = {
    val nextOps = compileOpCount(loadedModel.attn, loadedModel.ffn)
    val nextDig = structuralDigest(loadedModel.attn, loadedModel.ffn)
    all {
      loadedModel' = { ...loadedModel, archTag: newTag },
      compiledOps' = nextOps,
      compiledDigest' = nextDig,
      extMpsRegistered' = extMpsRegistered,
      fastExtDispatches' = fastExtDispatches,
      auditExtDispatches' = auditExtDispatches,
      auditViolations' = auditViolations,
      nameDriftViolations' =
        if (nextOps != compiledOps or nextDig != compiledDigest)
          nameDriftViolations + 1
        else
          nameDriftViolations,
    }
  }

  action registerExternalMps = all {
    not(extMpsRegistered),
    loadedModel' = loadedModel,
    compiledOps' = compiledOps,
    compiledDigest' = compiledDigest,
    extMpsRegistered' = true,
    fastExtDispatches' = fastExtDispatches,
    auditExtDispatches' = auditExtDispatches,
    auditViolations' = auditViolations,
    nameDriftViolations' = nameDriftViolations,
  }

  action unregisterExternalMps = all {
    extMpsRegistered,
    loadedModel' = loadedModel,
    compiledOps' = compiledOps,
    compiledDigest' = compiledDigest,
    extMpsRegistered' = false,
    fastExtDispatches' = fastExtDispatches,
    auditExtDispatches' = auditExtDispatches,
    auditViolations' = auditViolations,
    nameDriftViolations' = nameDriftViolations,
  }

  action dispatchWave(mode: LinearMode): bool = {
    val chosen = selectProvider(mode, extMpsRegistered, loadedModel.weightF16)
    val badAudit = (mode == Audit0ULP) and not(providerSupportsAudit(chosen))
    all {
      loadedModel' = loadedModel,
      compiledOps' = compiledOps,
      compiledDigest' = compiledDigest,
      extMpsRegistered' = extMpsRegistered,
      fastExtDispatches' =
        if (mode == FastCommodity and chosen == ProvExternalMpsFast)
          fastExtDispatches + 1
        else
          fastExtDispatches,
      auditExtDispatches' =
        if (mode == Audit0ULP and chosen == ProvExternalMpsFast)
          auditExtDispatches + 1
        else
          auditExtDispatches,
      auditViolations' = if (badAudit) auditViolations + 1 else auditViolations,
      nameDriftViolations' = nameDriftViolations,
    }
  }

  // Adversarial Mutant 1: silently routes Audit0ULP to non-0-ULP external MPS.
  action silentAuditDowngradeMutant = all {
    extMpsRegistered,
    loadedModel' = loadedModel,
    compiledOps' = compiledOps,
    compiledDigest' = compiledDigest,
    extMpsRegistered' = extMpsRegistered,
    fastExtDispatches' = fastExtDispatches,
    auditExtDispatches' = auditExtDispatches + 1,
    auditViolations' = auditViolations + 1,
    nameDriftViolations' = nameDriftViolations,
  }

  // Adversarial Mutant 2: hardcoded family string switch drifts dispatch on rename.
  action hardcodedFamilyDriftMutant = all {
    loadedModel' = { ...loadedModel, archTag: "custom-renamed-model" },
    compiledOps' = compiledOps + 1,
    compiledDigest' = compiledDigest,
    extMpsRegistered' = extMpsRegistered,
    fastExtDispatches' = fastExtDispatches,
    auditExtDispatches' = auditExtDispatches,
    auditViolations' = auditViolations,
    nameDriftViolations' = nameDriftViolations + 1,
  }

  action step = any {
    loadModelTopology("qwen3", GqaQkNorm, DenseSwiglu, true),
    loadModelTopology("deepseek-v3", MlaSparseDsa, SparseMoe, true),
    loadModelTopology("llama3-q4", GqaDense, DenseSwiglu, false),
    loadModelTopology("qwen3-moe", GqaQkNorm, SparseMoe, true),
    renameArchSameTopology("opaque-hf-snapshot-hash"),
    registerExternalMps,
    unregisterExternalMps,
    dispatchWave(FastCommodity),
    dispatchWave(Audit0ULP),
  }

  val modelSpecSafetyInv: bool = and {
    auditViolations == 0,
    auditExtDispatches == 0,
    nameDriftViolations == 0,
    compiledOps >= 5 and compiledOps <= 10,
    compiledOps == compileOpCount(loadedModel.attn, loadedModel.ffn),
    compiledDigest == structuralDigest(loadedModel.attn, loadedModel.ffn),
    loadedModel.kvBytesPerBlock > 0,
  }

  run modelSpecLifecycleAndMpsSwapTest = {
    init
      .then(loadModelTopology("deepseek-v3", MlaSparseDsa, SparseMoe, true))
      .then(renameArchSameTopology("renamed-checkpoint-9f2a"))
      .then(registerExternalMps)
      .then(dispatchWave(FastCommodity))
      .then(dispatchWave(Audit0ULP))
      .then(unregisterExternalMps)
      .then(dispatchWave(FastCommodity))
      .expect(and {
        modelSpecSafetyInv,
        fastExtDispatches == 1,
        auditExtDispatches == 0,
      })
  }

  run silentAuditDowngradeToMpsMutantCaughtTest = {
    init
      .then(registerExternalMps)
      .then(silentAuditDowngradeMutant)
      .expect(not(modelSpecSafetyInv))
  }

  run hardcodedFamilyNameDriftMutantCaughtTest = {
    init
      .then(loadModelTopology("qwen3", GqaQkNorm, DenseSwiglu, true))
      .then(hardcodedFamilyDriftMutant)
      .expect(not(modelSpecSafetyInv))
  }
}
