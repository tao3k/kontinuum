;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for the Four-Layer Fused Tile-Op Blueprint
;;; Lattice, First-Class POO Prologue Mixin Axis, Explicit Port-Slot Ledger,
;;; Generic Parameter/Slot Traversal, Dual-Track Routing, and Zero-POO
;;; Linear DPS Compiled Plans (`TileOpPlanIface`).

(import :std/test
        (only-in :clan/poo/object .def .@ .call .mix .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/model-blueprint-compiler
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/coalesced-lmhead-mma-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/epistemic-super-attn-tiles
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/compiler/graph-ir/blueprint-port-contract
        (only-in :tao3k/kontinuum/std/protocols/objects clos-gen-cache-hits))

(export fused-tile-op-blueprint-linear-dps-pbt-test)

(def (%lcg-next (s : :fixnum)) => :fixnum
  (modulo (+ (* s 1103515245) 12345) 1073741824))

(def (%tier-at (idx : :fixnum)) => :symbol
  (case (fxmodulo idx 4)
    ((0) 'hot-gpu)
    ((1) 'warm-uma)
    ((2) 'cold-bitplane)
    (else 'packstore)))

(def fused-tile-op-blueprint-linear-dps-pbt-test
  (test-suite "Four-Layer Fused Tile-Op Blueprint & Linear DPS PBT"

    (test-case "1. Five-axis POO C3-MRO composition with Prologue axis & SRAM accounting"
      (let* ((op-id   (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                            NarrowVerify8Pad4Schedule. SwiGluEpilogue.
                            PairedKVerifyMatrixOp.))
             (op-norm (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                            NarrowVerify8Pad4Schedule. SwiGluEpilogue.
                            PairedKVerifyMatrixOp.)))
        (check (element? TileOpContract op-id) => #t)
        (check (element? TileOpContract op-norm) => #t)
        (check (.@ op-id prologue-id) => 'identity)
        (check (.@ op-norm prologue-id) => 'rmsnorm-q8)
        (check (fx= (.@ op-norm sram-bytes)
                    (fx+ (.@ op-id sram-bytes) (.@ RmsNormQ8Prologue. prologue-sram-bytes)))
               => #t)
        (check (not (string=? (.@ op-id content-key) (.@ op-norm content-key))) => #t)
        (check (not (string=? (.@ op-id pso-name) (.@ op-norm pso-name))) => #t)
        (check (port-slots-aliasing-sound? (.@ op-id port-slots)) => #t)
        (check (port-slots-aliasing-sound? (.@ op-norm port-slots)) => #t)))

    (test-case "2. Complete & disjoint dual-track backend routing (Vendor BLAS vs Portable Tile AST)"
      (let* ((dense-linear (.mix Fp16HighThroughput. IdentityPrologue. QuantFp16.
                                 NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                                 TileOpBase.))
             (dense-pro    (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantFp16.
                                 NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                                 TileOpBase.))
             (dense-swiglu (.mix Fp16HighThroughput. IdentityPrologue. QuantFp16.
                                 NarrowVerify8Pad4Schedule. SwiGluEpilogue.
                                 TileOpBase.))
             (dense-xform  (.cc dense-linear transforms: '(relu)))
             (quant-linear (.mix Fp16HighThroughput. IdentityPrologue. QuantQ4_0.
                                 NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                                 PairedKVerifyMatrixOp.)))
        (check (.@ dense-linear execution-track) => 'vendor-blas-primitive)
        (check (.@ dense-pro execution-track)    => 'portable-tile-ast)
        (check (.@ dense-swiglu execution-track) => 'portable-tile-ast)
        (check (.@ dense-xform execution-track)  => 'portable-tile-ast)
        (check (.@ quant-linear execution-track) => 'portable-tile-ast)))

    (test-case "3. Randomized 200-trial PBT: DPS aliasing disjointness & zero silent cross-tier migration"
      (let lp ((i 0) (st 20261211))
        (when (fx< i 200)
          (let* ((st1   (%lcg-next st))
                 (t1    (%tier-at st1))
                 (st2   (%lcg-next st1))
                 (t2    (%tier-at st2))
                 (st3   (%lcg-next st2))
                 (ro-sz (fx* (fx+ 1 (fxmodulo st3 16)) 64))
                 (st4   (%lcg-next st3))
                 (gap   (fx* (fxmodulo st4 8) 64))
                 (dps-ok (make-tensor-port-slot 'y 'output t1 'fp32 64 (fx+ ro-sz gap) 256 'dps-out #t))
                 (ro-ok  (make-tensor-port-slot 'w 'weight t1 'q4_0 64 0 ro-sz 'read-only #f))
                 (dps-overlap (make-tensor-port-slot 'y 'output t1 'fp32 64 (fx- ro-sz 64) 256 'dps-out #t))
                 (dps-nolease (make-tensor-port-slot 'y 'output t1 'fp32 64 (fx+ ro-sz gap) 256 'dps-out #f))
                 (dps-misalign (make-tensor-port-slot 'y 'output t1 'fp32 64 (fx+ ro-sz 16) 256 'dps-out #t)))
            ;; Residency edge invariant
            (check (can-fuse-port-tiers? t1 t2) => (eq? t1 t2))
            (check (port-edge-admitted? t1 t2 #f) => (eq? t1 t2))
            (check (port-edge-admitted? t1 t2 #t) => #t)
            ;; Linear DPS aliasing invariants
            (check (port-slots-aliasing-sound? (list ro-ok dps-ok)) => #t)
            (check (port-slots-aliasing-sound? (list ro-ok dps-overlap)) => #f)
            (check (port-slots-aliasing-sound? (list ro-ok dps-nolease)) => #f)
            (check (port-slots-aliasing-sound? (list ro-ok dps-misalign)) => #f)
            (lp (fx+ i 1) st4)))))

    (test-case "4. Generic model-agnostic slot-walk additivity & exact tier partition across heterogeneous ops"
      (let* ((op-ffn  (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                            NarrowVerify8Pad4Schedule. SwiGluEpilogue.
                            PairedKVerifyMatrixOp.))
             (op-gdn  (.mix Fp16HighThroughput. RopeRotatePrologue. QuantQ8_0.
                            NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                            RecurrentGdnTileOp.))
             (op-attn (.mix Fp16HighThroughput. SparseIndexGatherPrologue. QuantQ6_K.
                            NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                            AttentionSuperTileOp.))
             (chain   (list op-ffn op-gdn op-attn))
             (m-ffn   (tile-op-slot-bytes-by-tier op-ffn))
             (m-gdn   (tile-op-slot-bytes-by-tier op-gdn))
             (m-attn  (tile-op-slot-bytes-by-tier op-attn))
             (m-all   (tile-op-slot-bytes-by-tier chain))
             (sum-parts (fx+ (cdr (assq 'hot-gpu m-all))
                             (fx+ (cdr (assq 'warm-uma m-all))
                                  (fx+ (cdr (assq 'cold-bitplane m-all))
                                       (cdr (assq 'packstore m-all)))))))
        (check (fx= sum-parts (cdr (assq 'total m-all))) => #t)
        (check (fx= (cdr (assq 'total m-all))
                    (fx+ (cdr (assq 'total m-ffn))
                         (fx+ (cdr (assq 'total m-gdn))
                              (cdr (assq 'total m-attn)))))
               => #t)
        ;; Heterogeneous chain contains weights (including norm-w and w-up), CoW states, and DPS outputs
        (check (fx>= (length (tile-op-weight-slots chain)) 5) => #t)
        (check (fx= (length (tile-op-state-slots chain)) 2) => #t)
        (check (fx= (length (tile-op-dps-output-slots chain)) 3) => #t)
        ;; SparseIndexGatherPrologue placed idx-map in warm-uma
        (check (fx> (cdr (assq 'warm-uma m-all)) 0) => #t)))

    (test-case "5. Zero-POO CompiledTileOpPlan & static TileOpPlanIface dispatch"
      (let* ((op    (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                          NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                          PairedKVerifyMatrixOp.))
             (plan  (.call op .compile-plan))
             (iface (make-tile-op-plan-iface plan))
             (slots (TileOpPlanIface-port-slots iface)))
        (check (compiled-tile-op-plan? plan) => #t)
        (check (TileOpPlanIface? iface) => #t)
        (check (TileOpPlanIface-prologue-id iface) => 'rmsnorm-q8)
        (check (TileOpPlanIface-epilogue-id iface) => 'linear-store)
        (check (TileOpPlanIface-execution-track iface) => 'portable-tile-ast)
        (check (fx= (TileOpPlanIface-sram-bytes iface) (.@ op sram-bytes)) => #t)
        (check (fx> (TileOpPlanIface-total-slot-bytes iface) 0) => #t)
        (check (TileOpPlanIface-admit-dps-bindings? iface slots) => #t)
        ;; Mutating the DPS output binding to overlap offset 0 MUST be rejected
        (let ((bad-slots
               (map (lambda ((s : tensor-port-slot))
                      (if (eq? (tensor-port-slot-ownership s) 'dps-out)
                        (make-tensor-port-slot
                          (tensor-port-slot-port-id s)
                          (tensor-port-slot-role s)
                          (tensor-port-slot-residency-tier s)
                          (tensor-port-slot-dtype s)
                          (tensor-port-slot-alignment-bytes s)
                          0
                          (tensor-port-slot-byte-length s)
                          'dps-out
                          #t)
                        s))
                    slots)))
          (check (TileOpPlanIface-admit-dps-bindings? iface bad-slots) => #f))))

    (test-case "6. Frontend JSON synthesis with Prologue + CAS hit + fail-closed rejection"
      (tile-op-cas-clear!)
      (let* ((j-ok  "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"rmsnorm-q8\",\"quant\":\"q4_0\",\"epilogue\":\"swiglu\",\"profile\":\"narrow-verify-8-pad4\"}")
             (j-bad "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"unknown-hack\",\"quant\":\"q4_0\",\"epilogue\":\"swiglu\",\"profile\":\"narrow-verify-8-pad4\"}")
             (r1    (synthesize-tile-op-from-json j-ok))
             (r2    (synthesize-tile-op-from-json j-ok))
             (rb    (synthesize-tile-op-from-json j-bad)))
        (check (.@ r1 admitted?) => #t)
        (check (.@ r1 execution-track) => 'portable-tile-ast)
        (check (compiled-tile-op-plan? (.@ r1 compiled-plan)) => #t)
        (check (TileOpPlanIface? (.@ r1 plan-iface)) => #t)
        (check (TileOpPlanIface-prologue-id (.@ r1 plan-iface)) => 'rmsnorm-q8)
        (check (string=? (.@ r1 content-key) (.@ r2 content-key)) => #t)
        (check (fx>= (cdr (assq 'hits (tile-op-cas-stats))) 1) => #t)
        (check (.@ rb admitted?) => #f)
        (check (.@ rb reason) => 'unknown-prologue)))

    (test-case "7. CLOS-MOP multi-dispatch: contract-and guards & around-guarded binary fusion"
      (let* ((mat  (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.
                         LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (gdn  (.mix Fp16HighThroughput. QuantQ8_0. NarrowVerify8Pad4Schedule.
                         LinearStoreEpilogue. RecurrentGdnTileOp.))
             (attn (.mix Fp16HighThroughput. QuantQ6_K. NarrowVerify8Pad4Schedule.
                         LinearStoreEpilogue. AttentionSuperTileOp.))
             (tight (.cc UnifiedWorkstationProfile. max-sram-bytes: 1024)))
        ;; Fail-closed `contract-and` guards
        (check (op-fusion-admissible? RmsNormStageOp. mat UnifiedWorkstationProfile.) => #t)
        (check (op-fusion-admissible? RmsNormStageOp. mat tight) => #f)
        (check (op-fusion-admissible? gdn attn UnifiedWorkstationProfile.) => #f)
        ;; Binary fusion dispatch + `around` safety gate
        (let ((fused-pro (fuse-op-pair RmsNormStageOp. mat))
              (fused-epi (fuse-op-pair mat SwiGluStageOp.))
              (unfused   (fuse-op-pair gdn attn)))
          (check (.@ fused-pro prologue-id) => 'rmsnorm-q8)
          (check (.@ fused-epi epilogue-id) => 'swiglu)
          (check unfused => #f))))

    (test-case "8. CLOS-MOP 3-arg dispatch: dual-track routing, tier migration & clos-gen-cache"
      (let ((dense-small DenseFp16LinearOp.)
            (dense-large (.cc DenseFp16LinearOp. bm: 64))
            (hits-before (clos-gen-cache-hits +execution-track-dispatch-cache+)))
        ;; Ternary dispatch: Op x Backend x MachineProfile
        (check (resolve-execution-track/cached dense-small CudaBackendTarget. DiscreteAcceleratorProfile.)
               => 'vendor-blas-primitive)
        (check (resolve-execution-track/cached dense-small MetalBackendTarget. UnifiedWorkstationProfile.)
               => 'portable-tile-ast)
        (check (resolve-execution-track/cached dense-large MetalBackendTarget. UnifiedWorkstationProfile.)
               => 'vendor-blas-primitive)
        (check (fx>= (clos-gen-cache-hits +execution-track-dispatch-cache+) (fx+ hits-before 3))
               => #t)
        ;; Ternary dispatch: SrcTier x DstTier x QuantCodec
        (check (resolve-tier-migration/cached HotGpuTier. HotGpuTier. QuantQ4_0.)
               => 'no-migration-needed)
        (check (resolve-tier-migration/cached ColdBitplaneTier. HotGpuTier. QuantQ2Lm64.)
               => 'emmu/stream-bitplane-unpack)
        (check (resolve-tier-migration/cached WarmUmaTier. HotGpuTier. QuantQ4_0.)
               => 'emmu/zero-copy-uma-map)
        (check (resolve-tier-migration/cached PackStoreTier. WarmUmaTier. QuantQ4_0.)
               => 'emmu/async-mmap-page-in)))

    (test-case "9. End-to-end compile-fused-pair->plan-iface lowers CLOS-MOP to Zero-POO/Zero-MOP plan"
      (let* ((mat   (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.
                          LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (iface (compile-fused-pair->plan-iface
                      RmsNormStageOp. mat MetalBackendTarget. UnifiedWorkstationProfile.
                      UnifiedWorkstationProfile.)))
        (check (TileOpPlanIface? iface) => #t)
        (check (TileOpPlanIface-prologue-id iface) => 'rmsnorm-q8)
        (check (TileOpPlanIface-execution-track iface) => 'portable-tile-ast)
        (check (TileOpPlanIface-admit-dps-bindings? iface (TileOpPlanIface-port-slots iface))
               => #t)))

    (test-case "10. Real 5-backend portable AST emission for RmsNormQ8, RopeRotate & SparseIndexGather Prologues"
      (let ((ls (all-tile-lowerings)))
        (check (fx= (length ls) 5) => #t)
        (for-each
          (lambda (pro-proto)
            (let ((op (.mix Fp16HighThroughput. pro-proto QuantQ4_0.
                            NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                            PairedKVerifyMatrixOp.)))
              (for-each
                (lambda (L)
                  (let ((ast (.call op .emit-ast L)))
                    (check (pair? ast) => #t)
                    (check (not (not (memq (car ast)
                                           '(kernel cuda-global-kernel ascend-aicore-kernel vk-compute-kernel))))
                           => #t)))
                ls)))
          (list IdentityPrologue. RmsNormQ8Prologue. RopeRotatePrologue. SparseIndexGatherPrologue.))))

    (test-case "11. Frontend backend/profile CLOS-MOP routing & synthesize-fused-pair-from-specs"
      (tile-op-cas-clear!)
      (let* ((j-cuda "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"dense-linear\",\"prologue\":\"identity\",\"quant\":\"fp16\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\",\"backend\":\"cuda\",\"machine_profile\":\"discrete-accelerator\"}")
             (j-mtl  "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"dense-linear\",\"prologue\":\"identity\",\"quant\":\"fp16\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\",\"backend\":\"metal\",\"machine_profile\":\"unified-workstation\"}")
             (rc     (synthesize-tile-op-from-json j-cuda))
             (rm     (synthesize-tile-op-from-json j-mtl))
             (rpair  (synthesize-fused-pair-from-specs
                       '((schema . "dsl/tile-op-spec-v1") (base-op . rmsnorm-stage) (quant . q4_0) (epilogue . linear-store) (profile . narrow-verify-8-pad4))
                       '((schema . "dsl/tile-op-spec-v1") (base-op . paired-k-verify) (quant . q4_0) (epilogue . linear-store) (profile . narrow-verify-8-pad4))
                       'metal 'unified-workstation)))
        (check (.@ rc admitted?) => #t)
        (check (.@ rc execution-track) => 'vendor-blas-primitive)
        (check (.@ rm admitted?) => #t)
        (check (.@ rm execution-track) => 'portable-tile-ast)
        (check (.@ rpair admitted?) => #t)
        (check (.@ rpair reason) => 'admitted-fused-pair)
        (check (TileOpPlanIface-prologue-id (.@ rpair plan-iface)) => 'rmsnorm-q8)))

    (test-case "12. Cross-layer ModelSpec x HardwareProfile -> CLOS-MOP CompiledModelPlan & explicit tier migrations"
      (let* ((spec  (.cc TransformerSpec. name: "qwen-hybrid-cal" n-layers: 2 state-kind: 'hybrid-gdn))
             (plan-m (compile-model-spec->blueprint-plan
                       spec MetalBackendTarget. MacOSAppleSiliconHardwareProfile. 'q4_0 8))
             (iface-m (make-model-blueprint-plan-iface plan-m))
             (plan-c (compile-model-spec->blueprint-plan
                       spec CudaBackendTarget. CudaSm90HardwareProfile. 'fp16 16))
             (iface-c (make-model-blueprint-plan-iface plan-c))
             (tm     (ModelBlueprintPlanIface-tier-bytes-alist iface-m))
             (sum-m  (fx+ (cdr (assq 'hot-gpu tm))
                          (fx+ (cdr (assq 'warm-uma tm))
                               (fx+ (cdr (assq 'cold-bitplane tm))
                                    (cdr (assq 'packstore tm)))))))
        (check (ModelBlueprintPlanIface? iface-m) => #t)
        (check (ModelBlueprintPlanIface-model-name iface-m) => "qwen-hybrid-cal")
        (check (fx> (ModelBlueprintPlanIface-saved-dispatches iface-m) 0) => #t)
        (check (fx= (fx- (ModelBlueprintPlanIface-original-op-count iface-m)
                         (ModelBlueprintPlanIface-fused-op-count iface-m))
                    (ModelBlueprintPlanIface-saved-dispatches iface-m))
               => #t)
        (check (fx= sum-m (cdr (assq 'total tm))) => #t)
        (check (fx> (ModelBlueprintPlanIface-weight-slot-count iface-m) 0) => #t)
        (check (fx= (ModelBlueprintPlanIface-state-slot-count iface-m) 2) => #t)
        ;; Dense FP16 on discrete CUDA routes dense linear layers to vendor-blas-primitive!
        (check (fx> (ModelBlueprintPlanIface-vendor-blas-ops iface-c) 0) => #t)
        ;; Explicit cross-tier migration emitted whenever producer & consumer tiers differ
        (let* ((op-cold (.cc PairedKVerifyMatrixOp.
                          port-slots: (list (make-tensor-port-slot 'x 'activation 'cold-bitplane 'q2_lm64 64 0 256 'read-only #f)
                                            (make-tensor-port-slot 'y 'output 'cold-bitplane 'q2_lm64 64 256 256 'dps-out #t))))
               (op-hot  (.mix Fp16HighThroughput. QuantQ2Lm64. NarrowVerify8Pad4Schedule. LinearStoreEpilogue. TileOpBase.))
               (migs    (insert-explicit-tier-migrations (list op-cold op-hot))))
          (check (fx= (length migs) 1) => #t)
          (check (tier-migration-step-effect-symbol (car migs)) => 'emmu/stream-bitplane-unpack))))

    (test-case "13. Compiler Graph-IR lowered-dag residency & DPS contract calibration"
      (for-each
        (lambda (arch)
          (let* ((dag (compile-scheme-dag 'apple-metal #t 16 1 'decode arch 2 #f))
                 (rep (verify-lowered-dag-residency-and-dps-contract dag)))
            (check (dag-blueprint-contract-report-admitted? rep) => #t)
            (check (dag-blueprint-contract-report-reason rep) => 'admitted)
            (check (dag-blueprint-contract-report-silent-cross-tier-edges rep) => 0)
            (check (dag-blueprint-contract-report-dispatch-accounting-ok? rep) => #t)
            (check (fx> (dag-blueprint-contract-report-dps-output-nodes rep) 0) => #t)))
        '(gqa-dense gqa-moe hybrid-ssm-moe)))

    (test-case "14. Structured IR 1-to-1 port-slot bijection across all 4 Prologues x 5 backends (zero ghost buffers)"
      (let ((ls (all-tile-lowerings)))
        (for-each
          (lambda (pro-proto)
            (let ((op (.mix Fp16HighThroughput. pro-proto QuantQ4_0.
                            NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                            PairedKVerifyMatrixOp.)))
              (for-each
                (lambda (L)
                  (let ((sir (.call op .emit-structured-ir L)))
                    (check (structured-tile-kernel-ir? sir) => #t)
                    (check (verify-structured-ir-port-bijection sir) => #t)))
                ls)))
          (list IdentityPrologue. RmsNormQ8Prologue. RopeRotatePrologue. SparseIndexGatherPrologue.))))

    (test-case "15. Open-Closed POO fixed-point proof: ad-hoc custom Prologue mixes cleanly with zero Core edits"
      (.def (CustomScalePrologue. self [PrologueBase.])
        prologue-id:         'custom-scale
        prologue-sram-bytes: 512
        identity-prologue?:  #f
        .prologue-port-specs:
          (lambda (_bm _bn bk)
            (list (list 'scale-vec 'weight 'hot-gpu 'fp32 64 (fx* bk 4))))
        .prologue-arg-names: (lambda () '(scale-vec))
        .prologue-args:
          (lambda (L next-slot)
            (list (.call L .buf-arg (.call L .gptr-ro 'float) 'scale_vec next-slot)))
        .emit-prologue-vec4:
          (lambda (L vec-sym _r-expr col-expr)
            (tile-ir-stmts L
              (decl float4 sv (ld-ro float4 (+ scale_vec ,col-expr)))
              (set! (field ,vec-sym x) (* (field ,vec-sym x) (field sv x)))
              (set! (field ,vec-sym y) (* (field ,vec-sym y) (field sv y)))
              (set! (field ,vec-sym z) (* (field ,vec-sym z) (field sv z)))
              (set! (field ,vec-sym w) (* (field ,vec-sym w) (field sv w)))))
        .eval-prologue-vec4:
          (lambda (x0 x1 x2 x3 aux)
            (values (* x0 (list-ref aux 0)) (* x1 (list-ref aux 1))
                    (* x2 (list-ref aux 2)) (* x3 (list-ref aux 3)))))
      (let ((op (.mix Fp16HighThroughput. CustomScalePrologue. QuantQ4_0.
                      NarrowVerify8Pad4Schedule. LinearStoreEpilogue.
                      PairedKVerifyMatrixOp.)))
        (check (element? TileOpContract op) => #t)
        (check (.@ op prologue-id) => 'custom-scale)
        (for-each
          (lambda (L)
            (check (verify-structured-ir-port-bijection (.call op .emit-structured-ir L)) => #t))
          (all-tile-lowerings))))

    (test-case "16. Host numerical oracle PBT: exact RMSNorm-Affine scaling & RoPE orthogonal norm conservation"
      (let lp ((i 0) (st 20261211))
        (when (fx< i 200)
          (let* ((st1   (%lcg-next st))
                 (x0    (/ (exact->inexact (fx- (fxmodulo st1 200) 100)) 25.0))
                 (st2   (%lcg-next st1))
                 (y0    (/ (exact->inexact (fx- (fxmodulo st2 200) 100)) 25.0))
                 (st3   (%lcg-next st2))
                 (x1    (/ (exact->inexact (fx- (fxmodulo st3 200) 100)) 25.0))
                 (st4   (%lcg-next st3))
                 (y1    (/ (exact->inexact (fx- (fxmodulo st4 200) 100)) 25.0))
                 (th0   (* (exact->inexact (fxmodulo st1 360)) 0.017453292519943295))
                 (th1   (* (exact->inexact (fxmodulo st2 360)) 0.017453292519943295))
                 (c0    (cos th0)) (s0 (sin th0))
                 (c1    (cos th1)) (s1 (sin th1))
                 (rms-v (sqrt (+ (* 0.25 (+ (* x0 x0) (* y0 y0) (* x1 x1) (* y1 y1))) 1e-6)))
                 (inv-r (/ 1.0 rms-v)))
            ;; 1) Exact RMSNorm-Affine oracle parity vs two-pass reference
            (let-values (((a0 a1 a2 a3)
                          (.call RmsNormQ8Prologue. .eval-prologue-vec4
                                 x0 y0 x1 y1 (list inv-r 1.5 -0.75 2.0 0.5))))
              (check (< (abs (- a0 (* (/ x0 rms-v) 1.5))) 1e-6) => #t)
              (check (< (abs (- a1 (* (/ y0 rms-v) -0.75))) 1e-6) => #t)
              (check (< (abs (- a2 (* (/ x1 rms-v) 2.0))) 1e-6) => #t)
              (check (< (abs (- a3 (* (/ y1 rms-v) 0.5))) 1e-6) => #t))
            ;; 2) Exact RoPE orthogonal Euclidean norm conservation
            (let-values (((rx0 ry0 rx1 ry1)
                          (.call RopeRotatePrologue. .eval-prologue-vec4
                                 x0 y0 x1 y1 (list c0 s0 c1 s1))))
              (let ((n0-before (+ (* x0 x0) (* y0 y0)))
                    (n0-after  (+ (* rx0 rx0) (* ry0 ry0)))
                    (n1-before (+ (* x1 x1) (* y1 y1)))
                    (n1-after  (+ (* rx1 rx1) (* ry1 ry1))))
                (check (< (abs (- n0-after n0-before)) 1e-5) => #t)
                (check (< (abs (- n1-after n1-before)) 1e-5) => #t)))
            (lp (fx+ i 1) st4)))))

    (test-case "17. Tile Geometry Algebra PBT: 32-bank conflict freedom, coop-copy bijection & mma-warp-grid partition"
      ;; 1) Affine tile-layout 8B-alignment & 32-bank conflict freedom
      (check (tile-layout-bank-conflict-free? (make-affine-tile-layout 8 64 4 2)) => #t)
      (check (tile-layout-bank-conflict-free? (make-affine-tile-layout 16 64 8 2)) => #t)
      (check (tile-layout-bank-conflict-free? (make-affine-tile-layout 32 64 0 2)) => #f)
      (check (tile-layout-bank-conflict-free? (make-affine-tile-layout 16 64 2 2)) => #f)
      ;; 2) Exact cooperative partition left & right bijection across 200 randomized trials
      (let ((bms  '#(8 16 32 64))
            (bks  '#(32 64 128))
            (vecs '#(2 4)))
        (let lp ((i 0) (st 20261212))
          (when (fx< i 200)
            (let* ((st1  (%lcg-next st))
                   (bm   (vector-ref bms (fxmodulo st1 4)))
                   (st2  (%lcg-next st1))
                   (bk   (vector-ref bks (fxmodulo st2 3)))
                   (st3  (%lcg-next st2))
                   (vec  (vector-ref vecs (fxmodulo st3 2)))
                   (plan (make-coop-copy-plan 256 bm bk vec))
                   (r    (fxmodulo st1 bm))
                   (cv   (fxmodulo st2 (fxquotient bk vec))))
              ;; Left inverse: decode(encode(r, cv)) == (r, cv)
              (let-values (((p tid) (coop-copy-encode plan r cv)))
                (let-values (((r2 cv2) (coop-copy-decode plan p tid)))
                  (check r2 => r)
                  (check cv2 => cv)))
              ;; Right inverse: encode(decode(p, tid)) == (p, tid)
              (let* ((np  (coop-copy-plan-num-passes plan))
                     (act (coop-copy-plan-active-threads plan))
                     (p0  (fxmodulo st3 np))
                     (t0  (fxmodulo st2 act)))
                (let-values (((r3 cv3) (coop-copy-decode plan p0 t0)))
                  (let-values (((p1 t1) (coop-copy-encode plan r3 cv3)))
                    (check p1 => p0)
                    (check t1 => t0))))
              (lp (fx+ i 1) st3)))))
      ;; 3) Exact subgroup MMA warp-grid disjointness & completeness across all 6 (BM x streams) regimes
      (for-each
        (lambda (cfg)
          (let* ((bm      (car cfg))
                 (bn      (cadr cfg))
                 (streams (caddr cfg))
                 (g       (make-mma-warp-grid bm bn 64 8 'fp16-high-throughput streams))
                 (cm      (fxquotient bm 8))
                 (cn      (fxquotient bn 8))
                 (seen    (make-hash-table)))
            ;; Every cell (gm, gn) has a unique owner (sg, ltm, ltn) whose forward map returns (gm, gn)
            (let lp-m ((gm 0))
              (when (fx< gm cm)
                (let lp-n ((gn 0))
                  (when (fx< gn cn)
                    (let-values (((sg ltm ltn) (mma-warp-grid-owner g gm gn)))
                      (check (and (fx>= sg 0) (fx< sg (mma-warp-grid-eff-warps g))) => #t)
                      (let-values (((gm2 gn2) (mma-warp-grid-cell g sg ltm ltn)))
                        (check gm2 => gm)
                        (check gn2 => gn))
                      (let ((k (cons gm gn)))
                        (check (hash-key? seen k) => #f)
                        (hash-put! seen k (list sg ltm ltn))))
                    (lp-n (fx+ gn 1))))
                (lp-m (fx+ gm 1))))
            (check (hash-length seen) => (fx* cm cn))))
        '((8 64 1) (16 64 1) (32 64 1)
          (8 32 2) (16 32 2) (32 32 2))))

    (test-case "18. Zero manual m8/m32/dual branches: 5-backend AST emission across all 3 schedules x 4 epilogues"
      (let ((scheds (list NarrowVerify8Pad4Schedule.
                          NarrowVerify16Pad4Schedule.
                          NarrowVerify32Pad4Schedule.))
            (epis   (list LinearStoreEpilogue.
                          SwiGluEpilogue.
                          WarpArgmaxEpilogue.
                          ClosedSetShortlistEpilogue.))
            (count  0))
        (for-each
          (lambda (sc)
            (for-each
              (lambda (ep)
                (let ((op (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                                sc ep TiledMmaSkeleton.)))
                  (check (element? TileOpContract op) => #t)
                  (check (tile-layout-bank-conflict-free? (.@ op sA-layout)) => #t)
                  (check (mma-warp-grid? (.@ op mma-grid)) => #t)
                  (check (coop-copy-plan? (.@ op coop-copy-a)) => #t)
                  (for-each
                    (lambda (L)
                      (let ((sir (.call op .emit-structured-ir L)))
                        (check (verify-structured-ir-port-bijection sir) => #t)
                        (set! count (fx+ count 1))))
                    (all-tile-lowerings))))
              epis))
          scheds)
        ;; 3 schedules x 4 epilogues x 5 backends = 60 verified portable kernels!
        (check count => 60)))

    (test-case "19. Canonical Algebraic Skeletons: TiledMmaSkeleton & RegisterStreamSkeleton composition"
      (let* ((mma-op (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                           NarrowVerify16Pad4Schedule. SwiGluEpilogue. TiledMmaSkeleton.))
             (reg-op (.mix Fp32ZeroUlp. IdentityPrologue. QuantQ4_0.
                           HoistedGemv1Schedule. LinearStoreEpilogue. RegisterStreamSkeleton.)))
        (check (mma-warp-grid? (.@ mma-op mma-grid)) => #t)
        (check (.@ mma-op register-stream) => #f)
        (check (mma-warp-grid-live-acc-count (.@ mma-op mma-grid)) => 2)
        (check (.@ reg-op mma-grid) => #f)
        (check (register-stream-plan? (.@ reg-op register-stream)) => #t)
        (check (register-stream-plan-static-sram-bytes (.@ reg-op register-stream)) => 0)
        (check (register-stream-plan-hoisted-bias-zero? (.@ reg-op register-stream)) => #t)
        (check (.@ reg-op sram-bytes) => 0)))

    (test-case "20. Recast paired-k-amx (22 kernels) & compact-amx (29 kernels) x 5 backends = 255 portable kernels + 2D tiles-m grid bijection"
      ;; 1) Verify general 2D `tiles-m > 1` MMA warp-grid bijection for BM=64 mega-wave & 4-warp compact-amx
      (for-each
        (lambda (cfg)
          (let* ((bm      (list-ref cfg 0))
                 (bn      (list-ref cfg 1))
                 (bk      (list-ref cfg 2))
                 (warps   (list-ref cfg 3))
                 (streams (list-ref cfg 4))
                 (wm-ovr  (list-ref cfg 5))
                 (g       (make-mma-warp-grid bm bn bk warps 'fp16-high-throughput streams
                                              warps-m-override: wm-ovr))
                 (cm      (fxquotient bm 8))
                 (cn      (fxquotient bn 8))
                 (seen    (make-hash-table)))
            (let lp-m ((gm 0))
              (when (fx< gm cm)
                (let lp-n ((gn 0))
                  (when (fx< gn cn)
                    (let-values (((sg ltm ltn) (mma-warp-grid-owner g gm gn)))
                      (let-values (((gm2 gn2) (mma-warp-grid-cell g sg ltm ltn)))
                        (check gm2 => gm)
                        (check gn2 => gn))
                      (let ((k (cons gm gn)))
                        (check (hash-key? seen k) => #f)
                        (hash-put! seen k #t)))
                    (lp-n (fx+ gn 1))))
                (lp-m (fx+ gm 1))))
            (check (hash-length seen) => (fx* cm cn))))
        '((64 64 64 8 1 #f)
          (64 32 64 8 2 #f)
          (8  64 32 4 1 1)
          (16 64 32 4 1 1)
          (32 64 32 4 1 2)
          (64 64 32 4 1 2)
          (8  32 32 4 2 1)
          (16 32 32 4 2 1)
          (32 32 32 4 2 2)
          (64 32 32 4 2 2)))
      ;; 2) Verify all 22 paired-k-amx + 29 compact-amx kernels emit cleanly across all 5 backends
      (let ((pk-total 0)
            (cm-total 0))
        (for-each
          (lambda (L)
            (let ((pks (emit-paired-k-amx-tiles-ast L))
                  (cms (emit-compact-amx-tiles-ast L)))
              (check (length pks) => 22)
              (check (length cms) => 29)
              (check (andmap pair? pks) => #t)
              (check (andmap pair? cms) => #t)
              (set! pk-total (fx+ pk-total (length pks)))
              (set! cm-total (fx+ cm-total (length cms)))))
          (all-tile-lowerings))
        (check pk-total => 110)
        (check cm-total => 145)))

    (test-case "21. Symmetric EpilogueBase. open-recursive port-bijection & ClosedSetShortlistEpilogue. column contraction"
      (let* ((op    (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                          NarrowVerify16Pad4Schedule. ClosedSetShortlistEpilogue.
                          TiledMmaSkeleton.))
             (slots (.@ op port-slots))
             (pids  (map tensor-port-slot-port-id slots))
             (outs  (tile-op-dps-output-slots op)))
        (check (element? TileOpContract op) => #t)
        ;; Logical column domain contracts from full vocabulary / hidden width to `shortlist-k = 64`
        (check (.call op .logical-n-domain 1024) => 64)
        (check (.call op .logical-n-domain 152064) => 64)
        ;; Co-derived Prologue (`inv-rms`, `norm-w`) AND Epilogue (`cand-ids`, `y`, `blk-idx`) ports
        (check (not (not (memq 'inv-rms pids))) => #t)
        (check (not (not (memq 'norm-w pids))) => #t)
        (check (not (not (memq 'cand-ids pids))) => #t)
        (check (not (not (memq 'y pids))) => #t)
        (check (not (not (memq 'blk-idx pids))) => #t)
        (check (length outs) => 2)
        (check (port-slots-aliasing-sound? slots) => #t)
        ;; 5-backend structured IR bijection + fail-closed rejection when `cand-ids` is stripped
        (for-each
          (lambda (L)
            (let* ((sir (.call op .emit-structured-ir L))
                   (tampered (make-structured-tile-kernel-ir
                               (structured-tile-kernel-ir-pso-name sir)
                               (structured-tile-kernel-ir-prologue-id sir)
                               (structured-tile-kernel-ir-epilogue-id sir)
                               '(x w inv-rms norm-w y blk-idx)
                               (structured-tile-kernel-ir-prologue-arg-names sir)
                               (structured-tile-kernel-ir-epilogue-arg-names sir)
                               (structured-tile-kernel-ir-emitted-arg-count sir)
                               (structured-tile-kernel-ir-kernel-ast sir))))
              (check (verify-structured-ir-port-bijection sir) => #t)
              (check (verify-structured-ir-port-bijection tampered) => #f)))
          (all-tile-lowerings))))

    (test-case "22. Layer-4 Vendor BLAS Custody Gate (R2-3): Audit0ULP non-Split-K lock & 1500 us Chunked-M VSync slicing"
      (let* ((dense-op (.mix Fp16HighThroughput. IdentityPrologue. QuantFp16.
                             MegaPrefill64Schedule. LinearStoreEpilogue. TileOpBase.))
             (fused-op (.mix Fp16HighThroughput. RmsNormQ8Prologue. QuantQ4_0.
                             NarrowVerify16Pad4Schedule. ClosedSetShortlistEpilogue.
                             TiledMmaSkeleton.))
             (c-det    (plan-vendor-blas-custody dense-op 512 4200.0
                                                 audit-0ulp?: #t vendor-non-split-k?: #t
                                                 max-vsync-slice-us: 1500))
             (c-splitk (plan-vendor-blas-custody dense-op 512 4200.0
                                                 audit-0ulp?: #t vendor-non-split-k?: #f
                                                 max-vsync-slice-us: 1500))
             (c-port   (plan-vendor-blas-custody fused-op 16 320.0
                                                 audit-0ulp?: #t vendor-non-split-k?: #f
                                                 max-vsync-slice-us: 1500)))
        (check (vendor-blas-custody-plan-admitted-track c-det) => 'audit-0ulp)
        (check (vendor-blas-custody-plan-deterministic-non-split-k? c-det) => #t)
        (check (fx>= (vendor-blas-custody-plan-num-chunks c-det) 3) => #t)
        (check (<= (vendor-blas-custody-plan-slice-us c-det) 1500.0) => #t)
        ;; Non-deterministic Split-K vendor kernel MUST demote fail-closed to FastCommodity
        (check (vendor-blas-custody-plan-admitted-track c-splitk) => 'fast-commodity)
        (check (vendor-blas-custody-plan-deterministic-non-split-k? c-splitk) => #f)
        (check (<= (vendor-blas-custody-plan-slice-us c-splitk) 1500.0) => #t)
        ;; Fused / quantized operator stays on portable Tile AST track
        (check (vendor-blas-custody-plan-admitted-track c-port) => 'portable-tile-ast)))

    (test-case "23. OnlineAttentionSkeleton & ChunkRecurrentSkeleton algebra + 5-backend coalesced-lmhead (20) & super-attn (30) emission"
      ;; 1) OnlineAttentionPlan bijective row partition & zero-spill register budget
      (for-each
        (lambda (cfg)
          (let* ((D   (car cfg))
                 (Br  (cadr cfg))
                 (pl  (make-online-attention-plan Br 32 D 64 8)))
            (check (fx<= (online-attention-plan-o-acc-regs pl) 32) => #t)
            (let lp ((r 0))
              (when (fx< r Br)
                (let-values (((sg lr) (online-attention-row-owner pl r)))
                  (check (and (fx>= sg 0) (fx< sg 8)) => #t)
                  (check (online-attention-row-index pl sg lr) => r))
                (lp (fx+ r 1))))))
        '((128 32) (256 32) (512 16)))
      ;; 2) ChunkRecurrentPlan exact partition & affine chunk-fold parity
      (let ((cr (make-chunk-recurrent-plan 128 8 8 4)))
        (check (chunk-recurrent-plan-state-regs-lane cr) => 32)
        (let lp ((t 0))
          (when (fx< t 64)
            (let-values (((ci ii) (chunk-recurrent-partition cr t)))
              (check (fx+ (fx* ci 8) ii) => t))
            (lp (fx+ t 1))))
        (let* ((steps '((0.9 . 1.25) (0.85 . -0.5) (0.95 . 0.75) (0.8 . 2.0)))
               (s0    3.5)
               (step-by-step
                 (let lp ((xs steps) (s s0))
                   (if (null? xs) s (lp (cdr xs) (+ (* (caar xs) s) (cdar xs))))))
               (au    (chunk-recurrent-affine-fold steps))
               (folded (+ (* (car au) s0) (cdr au))))
          (check (< (abs (- step-by-step folded)) 1e-12) => #t)))
      ;; 3) All 4 Canonical Algebraic Skeletons compose cleanly
      (check (online-attention-plan? (.@ OnlineAttentionSkeleton. online-attn-plan)) => #t)
      (check (chunk-recurrent-plan? (.@ ChunkRecurrentSkeleton. chunk-recurrent-plan)) => #t)
      ;; 4) 5-backend portable AST emission of folded coalesced-lmhead & epistemic-super-attn
      (let ((clm-tot 0) (esa-tot 0))
        (for-each
          (lambda (L)
            (let ((clm (emit-coalesced-lmhead-mma-tiles-ast L))
                  (esa (emit-epistemic-super-attn-tiles-ast L)))
              (check (length clm) => 4)
              (check (length esa) => 6)
              (set! clm-tot (fx+ clm-tot (length clm)))
              (set! esa-tot (fx+ esa-tot (length esa)))))
          (all-tile-lowerings))
        (check clm-tot => 20)
        (check esa-tot => 30)))))
