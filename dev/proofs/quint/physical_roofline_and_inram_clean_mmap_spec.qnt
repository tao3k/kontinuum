// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PhysicalRooflineAndInRamCleanMmapSpec.lean`.
// POO-unified Pillar B Clean-Mmap In-RAM Recovery + B=1 Fusion & Warp Argmax + 6 mutants.

module physical_roofline_and_inram_clean_mmap_positive {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_overram_file_admitted {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 1,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_pressure_or_swap_bypass {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 1,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_inram_staging_bloat {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 1,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_rmsnorm_k_overflow {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 1,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_live_xnorm_clobber {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 1,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 0,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}

module neg_warp_argmax_tie_drift {
  var fuseStage: int
  var rmsnormKOverflow: int
  var liveXnormClobber: int
  var warpArgmaxTieDrift: int
  var pbStage: int
  var overRamFileAdmitted: int
  var pressureOrSwapBypass: int
  var inRamStagingBloat: int

  action init = all {
    fuseStage' = 0,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = 0,
    pbStage' = 0,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    inRamStagingBloat' = 0,
  }

  action stepFuseB1RmsNormGluAndQkv: bool = all {
    (fuseStage == 0),
    fuseStage' = 1,
    rmsnormKOverflow' = 0,
    liveXnormClobber' = 0,
    warpArgmaxTieDrift' = warpArgmaxTieDrift, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepRunWarpSimdLmHeadArgmax: bool = all {
    (fuseStage == 1),
    fuseStage' = 2,
    warpArgmaxTieDrift' = 1,
    rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, pbStage' = pbStage, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClassifyCleanMmapInRam: bool = all {
    (pbStage == 0),
    pbStage' = 1,
    overRamFileAdmitted' = 0,
    pressureOrSwapBypass' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, inRamStagingBloat' = inRamStagingBloat,
  }

  action stepClampInRamStagingToMin: bool = all {
    (pbStage == 1),
    pbStage' = 2,
    inRamStagingBloat' = 0,
    fuseStage' = fuseStage, rmsnormKOverflow' = rmsnormKOverflow, liveXnormClobber' = liveXnormClobber, warpArgmaxTieDrift' = warpArgmaxTieDrift, overRamFileAdmitted' = overRamFileAdmitted, pressureOrSwapBypass' = pressureOrSwapBypass,
  }

  action step = any {
    stepFuseB1RmsNormGluAndQkv,
    stepRunWarpSimdLmHeadArgmax,
    stepClassifyCleanMmapInRam,
    stepClampInRamStagingToMin,
  }

  val invZeroRmsNormKOverflow = (rmsnormKOverflow == 0)
  val invZeroLiveXnormClobber = (liveXnormClobber == 0)
  val invZeroWarpArgmaxTieDrift = (warpArgmaxTieDrift == 0)
  val invZeroOverRamFileAdmitted = (overRamFileAdmitted == 0)
  val invZeroPressureOrSwapBypass = (pressureOrSwapBypass == 0)
  val invZeroInRamStagingBloat = (inRamStagingBloat == 0)

  val invAll = all {
    invZeroRmsNormKOverflow,
    invZeroLiveXnormClobber,
    invZeroWarpArgmaxTieDrift,
    invZeroOverRamFileAdmitted,
    invZeroPressureOrSwapBypass,
    invZeroInRamStagingBloat,
  }

  run runPhysicalRooflineAndInRamCleanMmapLifecycle =
    init
      .then(init)
      .then(stepClassifyCleanMmapInRam)
      .then(stepClampInRamStagingToMin)
      .then(stepFuseB1RmsNormGluAndQkv)
      .then(stepRunWarpSimdLmHeadArgmax)
}
