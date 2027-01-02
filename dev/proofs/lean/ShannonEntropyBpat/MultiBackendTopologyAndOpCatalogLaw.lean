/-
  Formal Architectural Laws for Unified Multi-Backend & Operator Topology:
  1. 5-Backend Bijective Registry & 1:1 `csrc/backends/<target>` Mirror Law
  2. SIMT vs Bulk-Pipe NPU Execution-Model Disjointness & Alignment Law
  3. Tier-1 `Std.Ops` Disjoint Feature Partition & Acyclicity Law
  4. Unified 7-Target Pipeline Lowering Totality Law
-/

namespace MultiBackendTopologyAndOpCatalogLaw

-- ============================================================================
-- Section 1: 5-Backend Bijective Registry & 1:1 csrc Mirror Law
-- ============================================================================

inductive BackendId where
  | metal
  | cuda
  | rocm
  | vulkan
  | ascend
  deriving DecidableEq, Repr

def backendName : BackendId → String
  | .metal  => "metal"
  | .cuda   => "cuda"
  | .rocm   => "rocm"
  | .vulkan => "vulkan"
  | .ascend => "ascend"

def sTileLangBackendDir (b : BackendId) : String :=
  "kernel/s-tile-lang/features/" ++ backendName b

def csrcBackendDir (b : BackendId) : String :=
  "csrc/backends/" ++ backendName b

def resolveBackendId? : String → Option BackendId
  | "metal"  => some .metal
  | "cuda"   => some .cuda
  | "rocm"   => some .rocm
  | "vulkan" => some .vulkan
  | "ascend" => some .ascend
  | _        => none

theorem backend_registry_roundtrip (b : BackendId) :
    resolveBackendId? (backendName b) = some b := by
  cases b <;> rfl

theorem backend_registry_injective (b1 b2 : BackendId)
    (h : backendName b1 = backendName b2) : b1 = b2 := by
  cases b1 <;> cases b2 <;> simp [backendName] at h <;> rfl

theorem backend_csrc_mirror_injective (b1 b2 : BackendId)
    (h : csrcBackendDir b1 = csrcBackendDir b2) : b1 = b2 := by
  cases b1 <;> cases b2 <;> simp [csrcBackendDir, backendName] at h <;> rfl

theorem backend_stl_dir_injective (b1 b2 : BackendId)
    (h : sTileLangBackendDir b1 = sTileLangBackendDir b2) : b1 = b2 := by
  cases b1 <;> cases b2 <;> simp [sTileLangBackendDir, backendName] at h <;> rfl

-- ============================================================================
-- Section 2: SIMT vs Bulk-Pipe NPU Execution-Model Disjointness Law
-- ============================================================================

inductive ExecModel where
  | simtWarp
  | npuBulkPipe
  deriving DecidableEq

structure LoweringDescriptor where
  backendId         : BackendId
  execModel         : ExecModel
  warpSize          : Option Nat
  warpShift         : Option Nat
  warpMask          : Option Nat
  cubeFractal       : Nat × Nat × Nat
  dmaAlignBytes     : Nat
  fractalAlignBytes : Nat
  hasSramPools      : Bool
  deriving DecidableEq

def loweringValid (d : LoweringDescriptor) : Prop :=
  match d.execModel with
  | .simtWarp =>
      ∃ ws sh mk,
        d.warpSize = some ws ∧
        d.warpShift = some sh ∧
        d.warpMask = some mk ∧
        (ws = 32 ∨ ws = 64) ∧
        ws = 2 ^ sh ∧
        mk + 1 = ws
  | .npuBulkPipe =>
      d.warpSize = none ∧
      d.cubeFractal = (16, 16, 16) ∧
      d.dmaAlignBytes ≥ 32 ∧
      d.fractalAlignBytes ≥ 512 ∧
      d.hasSramPools = true

def canonicalSimtLowering (b : BackendId) : LoweringDescriptor :=
  match b with
  | .rocm =>
      { backendId := .rocm, execModel := .simtWarp
      , warpSize := some 64, warpShift := some 6, warpMask := some 63
      , cubeFractal := (8, 8, 8), dmaAlignBytes := 16, fractalAlignBytes := 16
      , hasSramPools := true }
  | other =>
      { backendId := other, execModel := .simtWarp
      , warpSize := some 32, warpShift := some 5, warpMask := some 31
      , cubeFractal := (8, 8, 8), dmaAlignBytes := 16, fractalAlignBytes := 16
      , hasSramPools := true }

def canonicalAscendPipeLowering : LoweringDescriptor :=
  { backendId := .ascend, execModel := .npuBulkPipe
  , warpSize := none, warpShift := none, warpMask := none
  , cubeFractal := (16, 16, 16), dmaAlignBytes := 32, fractalAlignBytes := 512
  , hasSramPools := true }

theorem canonical_simt_all_valid (b : BackendId) :
    loweringValid (canonicalSimtLowering b) := by
  cases b
  · exact ⟨32, 5, 31, rfl, rfl, rfl, Or.inl rfl, rfl, rfl⟩
  · exact ⟨32, 5, 31, rfl, rfl, rfl, Or.inl rfl, rfl, rfl⟩
  · exact ⟨64, 6, 63, rfl, rfl, rfl, Or.inr rfl, rfl, rfl⟩
  · exact ⟨32, 5, 31, rfl, rfl, rfl, Or.inl rfl, rfl, rfl⟩
  · exact ⟨32, 5, 31, rfl, rfl, rfl, Or.inl rfl, rfl, rfl⟩

theorem canonical_ascend_pipe_valid :
    loweringValid canonicalAscendPipeLowering := by
  simp [loweringValid, canonicalAscendPipeLowering]

theorem npu_bulkpipe_rejects_simt_warp (d : LoweringDescriptor)
    (hExec : d.execModel = .npuBulkPipe) (hValid : loweringValid d) :
    d.warpSize = none := by
  unfold loweringValid at hValid
  rw [hExec] at hValid
  exact hValid.1

-- ============================================================================
-- Section 3: Tier-1 `Std.Ops` Feature Partition & Layer Acyclicity Law
-- ============================================================================

inductive ArchLayer where
  | stdOps            -- Rank 0: Pure mathematical ops & low-level primitives (zero FFI)
  | sTileLang         -- Rank 1: Portable tile IR + symmetric 5-backend lowerings & physics
  | tilePipeline      -- Rank 2: Device operator kernel library
  | csrcBackend       -- Rank 3: Thin native device actuators
  deriving DecidableEq

def layerRank : ArchLayer → Nat
  | .stdOps       => 0
  | .sTileLang    => 1
  | .tilePipeline => 2
  | .csrcBackend  => 3

def depAdmissible (fromLayer toLayer : ArchLayer) : Prop :=
  layerRank toLayer ≤ layerRank fromLayer

theorem std_ops_no_upward_dep (target : ArchLayer)
    (h : depAdmissible .stdOps target) : target = .stdOps := by
  unfold depAdmissible layerRank at h
  cases target <;> simp at h ⊢

inductive StdOpsDomain where
  | tensorAlgebra
  | binaryCodec
  | concurrencyPrimitive
  deriving DecidableEq

inductive StdOpsModule where
  | fusionSyntax | transformAlgebra | tensorOps | simdKernels
  | hashOps | noncryptoHashOps | byteCodecOps | binaryCursorOps
  | clock | completionGate | atomicCellOps | controlOps | eventLatchOps | runtimePaths
  deriving DecidableEq

def classifyStdOpsModule : StdOpsModule → StdOpsDomain
  | .fusionSyntax | .transformAlgebra | .tensorOps | .simdKernels => .tensorAlgebra
  | .hashOps | .noncryptoHashOps | .byteCodecOps | .binaryCursorOps => .binaryCodec
  | .clock | .completionGate | .atomicCellOps | .controlOps
  | .eventLatchOps | .runtimePaths => .concurrencyPrimitive

theorem std_ops_partition_unique (m : StdOpsModule) :
    ∃ d : StdOpsDomain, classifyStdOpsModule m = d ∧ ∀ d', classifyStdOpsModule m = d' → d' = d :=
  ⟨classifyStdOpsModule m, rfl, fun _ h => h.symm⟩

-- ============================================================================
-- Section 4: Unified 7-Target Pipeline Lowering Totality Law
-- ============================================================================

inductive PipelineTarget where
  | appleAmx
  | appleMetal
  | cudaSm90
  | rocmCdna
  | vulkanSubgroup
  | ascend910b
  | ascend910c
  deriving DecidableEq

def targetBackendOf : PipelineTarget → Option BackendId
  | .appleAmx       => none
  | .appleMetal     => some .metal
  | .cudaSm90       => some .cuda
  | .rocmCdna       => some .rocm
  | .vulkanSubgroup => some .vulkan
  | .ascend910b     => some .ascend
  | .ascend910c     => some .ascend

theorem every_backend_covered_by_pipeline_target (b : BackendId) :
    ∃ t : PipelineTarget, targetBackendOf t = some b := by
  cases b
  · exact ⟨.appleMetal, rfl⟩
  · exact ⟨.cudaSm90, rfl⟩
  · exact ⟨.rocmCdna, rfl⟩
  · exact ⟨.vulkanSubgroup, rfl⟩
  · exact ⟨.ascend910b, rfl⟩

-- ============================================================================
-- Section 5: Zero-Shim Single-Authority Ownership Law
-- ============================================================================

/-- Every canonical operator/backend module has a unique authoritative home;
    no shadow re-export shim may coexist under a secondary feature directory. -/
inductive CanonicalOwner where
  | sTileLangFeature (b : BackendId)
  | sTileLangCore
  | tilePipelineDflash
  | tilePipelineEagle
  | tilePipelineAttentionMoe
  deriving DecidableEq

structure ModulePlacement where
  canonicalOwner : CanonicalOwner
  shimCount      : Nat
  modelBranded   : Bool
  deriving DecidableEq

def placementClean (p : ModulePlacement) : Prop :=
  p.shimCount = 0 ∧ p.modelBranded = false

theorem zero_shim_and_brand_free_sound (p : ModulePlacement)
    (hShim : p.shimCount = 0) (hBrand : p.modelBranded = false) :
    placementClean p :=
  ⟨hShim, hBrand⟩

theorem legacy_shim_violates_clean (p : ModulePlacement) (h : p.shimCount > 0) :
    ¬ placementClean p := by
  intro hc
  have := hc.1
  omega

end MultiBackendTopologyAndOpCatalogLaw
