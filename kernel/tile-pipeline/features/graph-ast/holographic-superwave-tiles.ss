;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` GPU/NPU Kernels for:
;;;   1. `EMUU-KV` x `S2` Plane-0 Holographic Co-Routing Prefetch Gate
;;;      (`mg_holo_coroute_s2_prefetch_gate`, `HCPA-1a / 1b`);
;;;   2. Cross-Stage On-Chip Persistent Super-Wave Ordered-Spine `0-ULP`
;;;      Epilogue with `CEGAR` MSB-Margin Fast-Exit Certificate
;;;      (`mg_persistent_superwave_ordered_epilogue`, `Dim V` & `TMBP-1a`).
;;;
;;; Compiles to Metal / CUDA / HIP / Ascend / Vulkan with ZERO new C11 primitives.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +holo-plane0-header-cap-ast+
  emit-holographic-superwave-tiles-ast)

(def +holo-plane0-header-cap-ast+ 128)

;; Kernel 1: Plane-0 `<= 128 B` Holographic Co-Routing Indirect `S2` Prefetch Gate.
;; Enforces fail-closed `DRed` liveness, exact `(model_epoch, plasticity_epoch)`,
;; Plane-0 header cap (`<= 128 B`), and protected Base-Core partition
;; `[base_core_cap .. total_s2_slots)` so ZERO Base-Core slots are evicted and
;; ZERO zombie cold-expert DMA descriptors are emitted.
(def (%emit-holo-coroute-s2-prefetch-gate L)
  (.call L .kernel-1d-tid 'mg_holo_coroute_s2_prefetch_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_dred_live 0)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_model_epoch 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_plasticity_epoch 2)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_header_bytes 3)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_target_slot 4)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hint_expert_id 5)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'admitted_expert_ids 6)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'admitted_target_slots 7)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'indir_dma_args 8)
          (.call L .const-arg 'uint 'num_hints 9)
          (.call L .const-arg 'uint 'active_model_epoch 10)
          (.call L .const-arg 'uint 'active_plasticity_epoch 11)
          (.call L .const-arg 'uint 'base_core_cap 12)
          (.call L .const-arg 'uint 'total_s2_slots 13)
          (.call L .const-arg 'uint 'prefetch_cap 14))
    `((if (== tid (u 0))
        ((decl uint out_cnt (u 0))
         (for (decl uint i (u 0)) (< i num_hints) (+= i (u 1))
           (decl uint live (ref hint_dred_live i))
           (decl uint mep  (ref hint_model_epoch i))
           (decl uint pep  (ref hint_plasticity_epoch i))
           (decl uint hlen (ref hint_header_bytes i))
           (decl uint slot (ref hint_target_slot i))
           (if (&& (== live (u 1))
                   (&& (== mep active_model_epoch)
                       (&& (== pep active_plasticity_epoch)
                           (&& (> hlen (u 0))
                               (&& (<= hlen (u 128))
                                   (&& (>= slot base_core_cap)
                                       (&& (< slot total_s2_slots)
                                           (< out_cnt prefetch_cap))))))))
             ((set! (ref admitted_expert_ids out_cnt) (ref hint_expert_id i))
              (set! (ref admitted_target_slots out_cnt) slot)
              (+= out_cnt (u 1)))))
         (set! (ref indir_dma_args (int 0)) out_cnt)
         (set! (ref indir_dma_args (int 1)) (u 1))
         (set! (ref indir_dma_args (int 2)) (u 1)))))))

;; Kernel 2: Persistent Cross-Stage Super-Wave Ordered-Spine `0-ULP` Epilogue
;; + `CEGAR` MSB-Margin Certificate Gate (`margin > 2 * eps_rem`).
;; Fuses on-chip residual add + Ordered-Spine deterministic reduction + top-2
;; CEGAR MSB margin certification in ONE wave without inter-stage HBM flushes.
(def (%emit-persistent-superwave-ordered-epilogue L)
  (.call L .kernel-1d-tid 'mg_persistent_superwave_ordered_epilogue
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'stage_act_in 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'residual_in 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'norm_weight 2)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'fused_out 3)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'cegar_cert_flag 4)
          (.call L .const-arg 'uint 'D_dim 5)
          (.call L .const-arg 'float 'eps_norm 6)
          (.call L .const-arg 'float 'msb_best 7)
          (.call L .const-arg 'float 'msb_runner 8)
          (.call L .const-arg 'float 'eps_rem 9))
    `(,(.call L .local-arr 'float 'sh_sq 128)
      (decl float local_sq (f 0.0))
      (for (decl uint i tid) (< i D_dim) (+= i (u 128))
        (decl float v (+ (ref stage_act_in i) (ref residual_in i)))
        (set! (ref fused_out i) v)
        (+= local_sq (* v v)))
      (set! (ref sh_sq tid) local_sq)
      ,(.call L .local-sync)
      ;; Ordered-Spine deterministic power-of-two reduction tree (0-ULP invariant)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((+= (ref sh_sq tid) (ref sh_sq (+ tid st)))))
        ,(.call L .local-sync))
      (decl float inv_rms (rsqrt (+ (/ (ref sh_sq (int 0)) (call float D_dim)) eps_norm)))
      (for (decl uint i tid) (< i D_dim) (+= i (u 128))
        (set! (ref fused_out i) (* (* (ref fused_out i) inv_rms) (ref norm_weight i))))
      (if (== tid (u 0))
        ((decl float margin (- msb_best msb_runner))
         (decl float two_eps (* (f 2.0) eps_rem))
         (set! (ref cegar_cert_flag (int 0)) (if (> margin two_eps) (u 1) (u 0))))))))

(def (emit-holographic-superwave-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-holo-coroute-s2-prefetch-gate lowering)
    (%emit-persistent-superwave-ordered-epilogue lowering)))
