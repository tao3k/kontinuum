package GlobalRuntimeFallbackCatchAccountingSafety {
  private import ScalarValues::*;

  part def RuntimeFallbackCatchPlane {
    attribute planeName : String;
    attribute silentRuntimeCatches : Integer = 0;
    attribute atomicCounterMode : String;
    attribute happyPathClosureAlloc : Integer = 0;
  }

  part def CompileTimeSyntaxProbeBoundary {
    attribute phase : String = "macro-expansion";
    attribute touchesRuntimeCounter : Boolean = false;
  }

  part def GlobalFallbackCatchAccountingArchitecture {
    part stdPlane : RuntimeFallbackCatchPlane;
    part compilerPlane : RuntimeFallbackCatchPlane;
    part profilesPlane : RuntimeFallbackCatchPlane;
    part kernelPlane : RuntimeFallbackCatchPlane;
    part modelsPlane : RuntimeFallbackCatchPlane;
    part reasoningPlane : RuntimeFallbackCatchPlane;
    part runtimePlane : RuntimeFallbackCatchPlane;
    part serverPlane : RuntimeFallbackCatchPlane;
    part syntaxProbe : CompileTimeSyntaxProbeBoundary;
  }

  requirement def ZeroSilentRuntimeFallbackCatches {
    doc /* Every runtime with-catch fallback across all 8 production planes must
         * atomically increment its module fault counter while preserving exact
         * typed fallback return values (#f, 0, -1, "", '(), or multi-value),
         * with zero closure allocation on constant-shape happy paths. */
  }
}
