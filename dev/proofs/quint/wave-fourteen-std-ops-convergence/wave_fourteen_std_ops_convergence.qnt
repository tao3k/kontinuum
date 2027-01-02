// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Fourteen Cross-Plane POO/MOP Std.Ops Convergence & Minimal 21-FFI
// Hardware Floor Protocol Specification (ADR-0207).

module wave_fourteen_std_ops_convergence {
  val MAX_FFI_FLOOR: int = 13
  val MAX_METAL_FILES: int = 1
  val SEALED_STD_OPS_PROTOS: int = 20
  val SEALED_STD_OPS_GENERICS: int = 12
  val GPU_TAPE_RECORD_BYTES: int = 256
  val CONVERGED_CONSUMERS: int = 98
  val PLACEHOLDER_BACKENDS: int = 4

  var stdOpsPrototypes: int
  var stdOpsGenerics: int
  var convergedConsumers: int
  var dupHexOutsideStd: int
  var dupRmsNormLoops: int
  var dupCtComparators: int
  var deadFfiImports: int
  var csrcDotC: int
  var metalFiles: int
  var explicitFfi: int
  var placeholderSlots: int
  var placeholderNative: int
  var tapeRecordBytes: int
  var stdOpsRevision: int
  var consumersAtRevision: int
  var sealedScopeValid: bool

  action init = all {
    stdOpsPrototypes' = SEALED_STD_OPS_PROTOS,
    stdOpsGenerics' = SEALED_STD_OPS_GENERICS,
    convergedConsumers' = CONVERGED_CONSUMERS,
    dupHexOutsideStd' = 0,
    dupRmsNormLoops' = 0,
    dupCtComparators' = 0,
    deadFfiImports' = 0,
    csrcDotC' = 0,
    metalFiles' = MAX_METAL_FILES,
    explicitFfi' = MAX_FFI_FLOOR,
    placeholderSlots' = PLACEHOLDER_BACKENDS,
    placeholderNative' = 0,
    tapeRecordBytes' = GPU_TAPE_RECORD_BYTES,
    stdOpsRevision' = 1,
    consumersAtRevision' = CONVERGED_CONSUMERS,
    sealedScopeValid' = true,
  }

  // Optimizing a Std.Ops prototype/kernel propagates atomically to all converged consumers.
  action optimizeStdOpsKernel = all {
    stdOpsRevision < 100,
    stdOpsRevision' = stdOpsRevision + 1,
    consumersAtRevision' = convergedConsumers,
    stdOpsPrototypes' = stdOpsPrototypes,
    stdOpsGenerics' = stdOpsGenerics,
    convergedConsumers' = convergedConsumers,
    dupHexOutsideStd' = dupHexOutsideStd,
    dupRmsNormLoops' = dupRmsNormLoops,
    dupCtComparators' = dupCtComparators,
    deadFfiImports' = deadFfiImports,
    csrcDotC' = csrcDotC,
    metalFiles' = metalFiles,
    explicitFfi' = explicitFfi,
    placeholderSlots' = placeholderSlots,
    placeholderNative' = placeholderNative,
    tapeRecordBytes' = tapeRecordBytes,
    sealedScopeValid' = sealedScopeValid,
  }

  // Converging an additional downstream module onto Std.Ops strictly grows coverage.
  action convergeAdditionalConsumer = all {
    convergedConsumers < 300,
    convergedConsumers' = convergedConsumers + 1,
    consumersAtRevision' = convergedConsumers + 1,
    stdOpsPrototypes' = stdOpsPrototypes,
    stdOpsGenerics' = stdOpsGenerics,
    dupHexOutsideStd' = dupHexOutsideStd,
    dupRmsNormLoops' = dupRmsNormLoops,
    dupCtComparators' = dupCtComparators,
    deadFfiImports' = deadFfiImports,
    csrcDotC' = csrcDotC,
    metalFiles' = metalFiles,
    explicitFfi' = explicitFfi,
    placeholderSlots' = placeholderSlots,
    placeholderNative' = placeholderNative,
    tapeRecordBytes' = tapeRecordBytes,
    stdOpsRevision' = stdOpsRevision,
    sealedScopeValid' = sealedScopeValid,
  }

  // Packing a 256B blind GPU dispatch tape for any of the 5 GPU backends preserves stride.
  action packBlindGpuTape = all {
    tapeRecordBytes == GPU_TAPE_RECORD_BYTES,
    tapeRecordBytes' = GPU_TAPE_RECORD_BYTES,
    stdOpsPrototypes' = stdOpsPrototypes,
    stdOpsGenerics' = stdOpsGenerics,
    convergedConsumers' = convergedConsumers,
    dupHexOutsideStd' = dupHexOutsideStd,
    dupRmsNormLoops' = dupRmsNormLoops,
    dupCtComparators' = dupCtComparators,
    deadFfiImports' = deadFfiImports,
    csrcDotC' = csrcDotC,
    metalFiles' = metalFiles,
    explicitFfi' = explicitFfi,
    placeholderSlots' = placeholderSlots,
    placeholderNative' = placeholderNative,
    stdOpsRevision' = stdOpsRevision,
    consumersAtRevision' = consumersAtRevision,
    sealedScopeValid' = sealedScopeValid,
  }

  action step = any {
    optimizeStdOpsKernel,
    convergeAdditionalConsumer,
    packBlindGpuTape,
  }

  val invZeroRedundancy =
    dupHexOutsideStd == 0 and dupRmsNormLoops == 0 and
    dupCtComparators == 0 and deadFfiImports == 0

  val invSealedStdOpsScope =
    sealedScopeValid and
    stdOpsPrototypes == SEALED_STD_OPS_PROTOS and
    stdOpsGenerics == SEALED_STD_OPS_GENERICS

  val invHardwareOnlyFloor =
    csrcDotC == 0 and
    metalFiles <= MAX_METAL_FILES and
    explicitFfi <= MAX_FFI_FLOOR and
    placeholderSlots == PLACEHOLDER_BACKENDS and
    placeholderNative == 0

  val invAtomicPropagation =
    convergedConsumers >= CONVERGED_CONSUMERS and
    consumersAtRevision == convergedConsumers and
    tapeRecordBytes == GPU_TAPE_RECORD_BYTES

  val invAll =
    invZeroRedundancy and
    invSealedStdOpsScope and
    invHardwareOnlyFloor and
    invAtomicPropagation
}
