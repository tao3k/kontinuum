;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Layer Declarative `ModelSpec` -> CLOS-MOP Fused Blueprint Sequence
;;; -> Explicit EMMU Tier-Migration Ledger -> Zero-POO `CompiledModelPlan`
;;; (`kernel/tile-pipeline/features/tile-op-lattice/model-blueprint-compiler.ss`).
;;;
;;; Calibrates `Models.Spec` (`ModelSpec.` / `TransformerSpec.`) and any
;;; hardware profile (`UnifiedWorkstationProfile.`, `DiscreteAcceleratorProfile.`,
;;; or `Profiles.Platforms` hardware prototypes) directly down into:
;;;   1. Unfused POO operator blueprint sequence per layer
;;;   2. Greedy CLOS-MOP fusion pass (`op-fusion-admissible?` `contract-and`
;;;      + `fuse-op-pair` `around`)
;;;   3. Explicit cross-tier migration pass (`resolve-tier-migration/cached`)
;;;   4. Generic parameter/slot-walk EMMU residency ledger (`tile-op-slot-bytes-by-tier`)
;;;   5. Immutable Zero-POO / Zero-MOP `compiled-model-plan` + `ModelBlueprintPlanIface`
;;;
;;; Strictly ZERO vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :clan/poo/object .@ .cc .mix .slot? object?)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch)

(export
  (struct-out tier-migration-step)
  (struct-out compiled-model-plan)
  (interface-out ModelBlueprintPlanIface)
  calibrate-dispatch-profile-from-hardware
  model-spec->unfused-op-blueprints
  fuse-op-blueprint-sequence
  insert-explicit-tier-migrations
  compile-model-spec->blueprint-plan
  make-model-blueprint-plan-iface)

;; ---------------------------------------------------------------------------
;; 1. Explicit Cross-Tier Migration Step & Zero-POO Compiled Model Plan
;; ---------------------------------------------------------------------------

(defstruct tier-migration-step
  ((after-op-index : :fixnum)
   (producer-tier  : :symbol)
   (consumer-tier  : :symbol)
   (quant-dtype    : :symbol)
   (effect-symbol  : :symbol))
  id: tao3k/kontinuum/kernel/tile-pipeline#tier-migration-step
  transparent: #t
  final: #t)

(defstruct compiled-model-plan
  ((model-name        : :string)
   (backend-id        : :symbol)
   (original-op-count : :fixnum)
   (fused-op-count    : :fixnum)
   (saved-dispatches  : :fixnum)
   (vendor-blas-ops   : :fixnum)
   (portable-ast-ops  : :fixnum)
   (compiled-ops      : :list)   ;; list of `compiled-tile-op-plan`
   (migration-steps   : :list)   ;; list of `tier-migration-step`
   (tier-bytes-alist  : :list)   ;; `((hot-gpu . n) (warm-uma . n) ... (total . n))`
   (weight-slot-count : :fixnum)
   (state-slot-count  : :fixnum))
  id: tao3k/kontinuum/kernel/tile-pipeline#compiled-model-plan
  transparent: #t
  final: #t)

(interface ModelBlueprintPlanIface
  (model-name)
  (backend-id)
  (original-op-count)
  (fused-op-count)
  (saved-dispatches)
  (vendor-blas-ops)
  (portable-ast-ops)
  (compiled-ops)
  (migration-steps)
  (tier-bytes-alist)
  (weight-slot-count)
  (state-slot-count))

;; ---------------------------------------------------------------------------
;; 2. Hardware Profile Calibration (Accepts `Profiles.Platforms` or Dispatch Profiles)
;; ---------------------------------------------------------------------------

(def (calibrate-dispatch-profile-from-hardware hw-or-profile)
  (if (not (object? hw-or-profile))
    UnifiedWorkstationProfile.
    (let* ((sram (cond ((.slot? hw-or-profile 'core-sram-bytes) (.@ hw-or-profile core-sram-bytes))
                       ((.slot? hw-or-profile 'max-sram-bytes)  (.@ hw-or-profile max-sram-bytes))
                       (else 32768)))
           (mmas (cond ((.slot? hw-or-profile 'max-live-mma-tiles) (.@ hw-or-profile max-live-mma-tiles))
                       ((.slot? hw-or-profile 'max-live-mmas)      (.@ hw-or-profile max-live-mmas))
                       (else 8)))
           (be   (cond ((.slot? hw-or-profile 'backend) (.@ hw-or-profile backend))
                       (else #f)))
           (base (cond
                   ((and (.slot? hw-or-profile 'profile-class)
                         (eq? (.@ hw-or-profile profile-class) 'discrete-accelerator))
                    DiscreteAcceleratorProfile.)
                   ((and (symbol? be) (memq be '(cuda cuda-sm90 cuda-sm89 rocm ascend)))
                    DiscreteAcceleratorProfile.)
                   (else UnifiedWorkstationProfile.))))
      (.cc base max-sram-bytes: sram max-live-mmas: mmas))))

;; ---------------------------------------------------------------------------
;; 3. Declarative `ModelSpec.` -> Unfused POO Operator Blueprint Sequence
;; ---------------------------------------------------------------------------

(def (%model-slot-or spec slot default)
  (if (and (object? spec) (.slot? spec slot))
    (case slot
      ((name)            (.@ spec name))
      ((n-layers)        (.@ spec n-layers))
      ((norm-kind)       (.@ spec norm-kind))
      ((attention-kind)  (.@ spec attention-kind))
      ((state-kind)      (.@ spec state-kind))
      ((activation-kind) (.@ spec activation-kind))
      (else default))
    default))

(def (model-spec->unfused-op-blueprints spec
                                        (quant-sym : :symbol := 'q4_0)
                                        (batch-m   : :fixnum := 8)) => :list
  (let* ((n-layers  (:- (fxmax 1 (fxmin 4 (:- (%model-slot-or spec 'n-layers 1) :fixnum))) :fixnum))
         (norm-k    (%model-slot-or spec 'norm-kind 'rmsnorm))
         (attn-k    (%model-slot-or spec 'attention-kind 'gqa))
         (state-k   (%model-slot-or spec 'state-kind 'paged-kv))
         (act-k     (%model-slot-or spec 'activation-kind 'swiglu))
         (q-proto   (or (resolve-quantizer-proto quant-sym) QuantQ4_0.))
         (sched     (cond ((fx<= batch-m 8)  NarrowVerify8Pad4Schedule.)
                          ((fx<= batch-m 16) NarrowVerify16Pad4Schedule.)
                          (else              NarrowVerify32Pad4Schedule.)))
         (dense?    (eq? quant-sym 'fp16))
         (proj-op   (if dense?
                      (.cc DenseFp16LinearOp. bm: batch-m)
                      (.mix Fp16HighThroughput. q-proto sched LinearStoreEpilogue.
                            PairedKVerifyMatrixOp.)))
         (ffn-op    (if dense?
                      (.cc DenseFp16LinearOp. bm: batch-m)
                      (.mix Fp16HighThroughput. q-proto sched LinearStoreEpilogue.
                            PairedKVerifyMatrixOp.)))
         (seq-op    (if (or (eq? state-k 'hybrid-gdn) (eq? attn-k 'gdn))
                      (.mix Fp16HighThroughput. QuantQ8_0. sched LinearStoreEpilogue.
                            RecurrentGdnTileOp.)
                      (.mix Fp16HighThroughput. QuantQ6_K. sched LinearStoreEpilogue.
                            AttentionSuperTileOp.)))
         (acc '()))
    (let lp ((layer 0))
      (when (fx< layer n-layers)
        ;; 1. Attention/Recurrent block: Norm -> QKV Proj -> Sequence Mixer
        (when (eq? norm-k 'rmsnorm)
          (set! acc (cons RmsNormStageOp. acc)))
        (set! acc (cons proj-op acc))
        (set! acc (cons seq-op acc))
        ;; 2. FFN block: Norm -> FFN Proj -> SwiGLU
        (when (eq? norm-k 'rmsnorm)
          (set! acc (cons RmsNormStageOp. acc)))
        (set! acc (cons ffn-op acc))
        (when (eq? act-k 'swiglu)
          (set! acc (cons SwiGluStageOp. acc)))
        (lp (fx+ layer 1))))
    ;; 3. Output LM Head projection
    (set! acc (cons (.mix Fp16HighThroughput. q-proto sched SoftcapArgmaxEpilogue.
                          PairedKVerifyMatrixOp.)
                    acc))
    (reverse acc)))

;; ---------------------------------------------------------------------------
;; 4. Greedy CLOS-MOP Fusion Pass + Explicit Cross-Tier Migration Pass
;; ---------------------------------------------------------------------------

(def (fuse-op-blueprint-sequence (ops : :list) (limits DispatchMachineProfileBase.)) => :list
  (let lp ((xs ops) (acc '()))
    (cond
      ((null? xs) (reverse acc))
      ((null? (cdr xs)) (reverse (cons (car xs) acc)))
      (else
       (let ((p (car xs))
             (c (cadr xs)))
         (if (op-fusion-admissible? p c limits)
           (let ((fused (fuse-op-pair p c)))
             (if fused
               ;; Keep trying to fuse the newly fused op with the next consumer!
               ;; (e.g., RmsNorm + MatMul -> MatMul/RmsNormPrologue, then + SwiGLU -> Full Fused FFN!)
               (lp (cons fused (cddr xs)) acc)
               (lp (cdr xs) (cons p acc))))
           (lp (cdr xs) (cons p acc))))))))

(def (insert-explicit-tier-migrations (ops : :list)) => :list
  (let lp ((xs ops) (idx 0) (migs '()))
    (if (or (null? xs) (null? (cdr xs)))
      (reverse migs)
      (let* ((p        (car xs))
             (c        (cadr xs))
             (p-outs   (tile-op-dps-output-slots p))
             (c-ins    (.@ c port-slots))
             (p-tier   (if (pair? p-outs) (tensor-port-slot-residency-tier (car p-outs)) 'hot-gpu))
             (c-tier   (if (pair? c-ins)  (tensor-port-slot-residency-tier (car c-ins))  'hot-gpu)))
        (if (can-fuse-port-tiers? p-tier c-tier)
          (lp (cdr xs) (fx+ idx 1) migs)
          (let* ((p-proto (or (residency-tier-symbol->proto p-tier) HotGpuTier.))
                 (c-proto (or (residency-tier-symbol->proto c-tier) HotGpuTier.))
                 (q-dt    (:- (.@ c dtype-sym) :symbol))
                 (q-proto (or (resolve-quantizer-proto q-dt) QuantQ4_0.))
                 (eff     (resolve-tier-migration/cached p-proto c-proto q-proto)))
            (lp (cdr xs) (fx+ idx 1)
                (cons (make-tier-migration-step idx p-tier c-tier q-dt eff) migs))))))))

;; ---------------------------------------------------------------------------
;; 5. End-to-End Compilation to Immutable Zero-POO / Zero-MOP `CompiledModelPlan`
;; ---------------------------------------------------------------------------

(def (compile-model-spec->blueprint-plan spec
                                         (backend MetalBackendTarget.)
                                         (hw-or-profile UnifiedWorkstationProfile.)
                                         (quant-sym : :symbol := 'q4_0)
                                         (batch-m   : :fixnum := 8))
  => compiled-model-plan
  (let* ((profile   (calibrate-dispatch-profile-from-hardware hw-or-profile))
         (unfused   (model-spec->unfused-op-blueprints spec quant-sym batch-m))
         (fused     (fuse-op-blueprint-sequence unfused profile))
         (migs      (insert-explicit-tier-migrations fused))
         (vendor-n  0)
         (ast-n     0)
         (compiled
           (map (lambda (op)
                  (let* ((trk   (resolve-execution-track/cached op backend profile))
                         (bound (.cc op execution-track: trk))
                         (cplan (compile-tile-op-blueprint->plan bound)))
                    (if (eq? trk 'vendor-blas-primitive)
                      (set! vendor-n (fx+ vendor-n 1))
                      (set! ast-n (fx+ ast-n 1)))
                    cplan))
                fused))
         (tier-map  (tile-op-slot-bytes-by-tier compiled))
         (w-cnt     (length (tile-op-weight-slots compiled)))
         (s-cnt     (length (tile-op-state-slots compiled)))
         (orig-n    (length unfused))
         (fused-n   (length compiled))
         (mname     (let ((n (%model-slot-or spec 'name "unnamed-model")))
                      (if (string? n) n "unnamed-model"))))
    (make-compiled-model-plan
      mname
      (:- (.@ backend backend-id) :symbol)
      orig-n
      fused-n
      (fx- orig-n fused-n)
      vendor-n
      ast-n
      compiled
      migs
      tier-map
      w-cnt
      s-cnt)))

(defstruct %model-blueprint-plan-adapter
  ((plan : compiled-model-plan))
  final: #t)

(defmethod {model-name %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-model-name (%model-blueprint-plan-adapter-plan self))))
(defmethod {backend-id %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-backend-id (%model-blueprint-plan-adapter-plan self))))
(defmethod {original-op-count %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-original-op-count (%model-blueprint-plan-adapter-plan self))))
(defmethod {fused-op-count %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-fused-op-count (%model-blueprint-plan-adapter-plan self))))
(defmethod {saved-dispatches %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-saved-dispatches (%model-blueprint-plan-adapter-plan self))))
(defmethod {vendor-blas-ops %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-vendor-blas-ops (%model-blueprint-plan-adapter-plan self))))
(defmethod {portable-ast-ops %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-portable-ast-ops (%model-blueprint-plan-adapter-plan self))))
(defmethod {compiled-ops %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-compiled-ops (%model-blueprint-plan-adapter-plan self))))
(defmethod {migration-steps %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-migration-steps (%model-blueprint-plan-adapter-plan self))))
(defmethod {tier-bytes-alist %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-tier-bytes-alist (%model-blueprint-plan-adapter-plan self))))
(defmethod {weight-slot-count %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-weight-slot-count (%model-blueprint-plan-adapter-plan self))))
(defmethod {state-slot-count %model-blueprint-plan-adapter}
  (lambda (self) (compiled-model-plan-state-slot-count (%model-blueprint-plan-adapter-plan self))))

(def (make-model-blueprint-plan-iface (plan : compiled-model-plan))
  (ModelBlueprintPlanIface (make-%model-blueprint-plan-adapter plan)))
