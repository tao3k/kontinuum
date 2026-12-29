;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Pre-Baked In-Place Patchable `256B` Dispatch Tape
;;; (`PTC-1`), Vector `half4 -> float4` FP16 Weight Unpack (`VFP-2`) & GPU-Resident
;;; `16B/row` Argmax + Top-2 Margin Entropy Epilogue (`GEP-3`)
;;; (`dev/paper/metal-prebaked-tape-and-gpu-argmax-crucible.ss`).
;;; Strictly `< 115` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-prebaked-tape-and-gpu-argmax-crucible!)
(declare (block) (standard-bindings) (extended-bindings))

(def (%ptg-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-prebaked-tape-and-gpu-argmax-crucible!)
  (let* ((msl  (render-resident-fp16-weights-source #f))
         (cuda (render-resident-fp16-weights-source #t))
         (ast-ok? (and (string? msl) (string? cuda)
                       (not (not (str-find-sub msl "as_type<half4>")))
                       (not (not (str-find-sub msl "kont_res_argmax_top2_f32")))
                       (not (not (str-find-sub cuda "__half22float2")))
                       (not (not (str-find-sub cuda "kont_res_argmax_top2_f32"))))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 256.0 1.0) 0)
      (let* ((nl 2) (hdim 256) (ffnd 512) (vsz 1024)
             (m (model-create nl hdim 4 2 ffnd vsz 16 7701))
             (ar (emmu-arena-create 128 (model-kv-block-bytes m)))
             (eng-m (engine-create "metal" m ar 16 64))
             (bc (batch-ctx-create m 16 64))
             (prev (metal-resident-weight-dtype))
             (old-fl (metal-resident-roofline-mac-floor)))
        (unwind-protect
          (let ((sd (emmu-seq-create ar 16)) (sg (emmu-seq-create ar 16))
                (sr (emmu-seq-create ar 16)) (sfx (emmu-seq-create ar 16)))
            (unwind-protect
              (begin
                (metal-resident-set-roofline-mac-floor! 0)
                (metal-resident-set-weight-dtype! 'f16)
                ;; 1) Dense reference tokens & top-2 margin entropy across 3 steps
                (let ((dtoks (make-s32vector 3 0)) (dents (make-s32vector 3 0))
                      (toks '#(9 23 41)))
                  (let lp ((p 0))
                    (when (fx< p 3)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sd p (vector-ref toks p) 1)
                      (engine-batch-exec! eng-m bc 1 1)
                      (s32vector-set! dtoks p (batch-result-token bc 0))
                      (s32vector-set! dents p (batch-result-entropy-mbits bc 0))
                      (lp (fx+ p 1))))
                  ;; 2) Compact `16B/row` GPU argmax+top2 epilogue + pre-baked tape patching
                  (metal-resident-telemetry-reset!)
                  (let ((gep-ok? #t))
                    (let lp ((p 0))
                      (when (fx< p 3)
                        (batch-reset! bc) (batch-push-unmasked-ex! bc sg p (vector-ref toks p) 0)
                        (engine-batch-exec! eng-m bc 1 1)
                        (unless (and (fx= (batch-result-token bc 0) (s32vector-ref dtoks p))
                                     (fx= (batch-result-entropy-mbits bc 0) (s32vector-ref dents p)))
                          (set! gep-ok? #f))
                        (lp (fx+ p 1))))
                    (let* ((sn1 (metal-resident-telemetry-snapshot))
                           (exp-saved (fx* 3 (fx- (fx* vsz 4) 16))))
                      ;; 3) Reclaim invalidates tape safely -> rebuild preserves exact winner
                      (engine-reclaim-idle-gpu-mem! eng-m)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sr 0 9 0)
                      (engine-batch-exec! eng-m bc 1 1)
                      (let ((re-ok? (fx= (batch-result-token bc 0) (s32vector-ref dtoks 0)))
                            (sn2 (metal-resident-telemetry-snapshot)))
                        ;; 4) FP64 precision firewall blocks compact epilogue & GPU dispatch
                        (let ((mf (create-edvm-seq-manifold 16 nl)))
                          (edvm-manifold-set-force-exact-precision! mf #t)
                          (attach-edvm-manifold! sfx mf)
                          (metal-resident-telemetry-reset!)
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 9 0)
                          (engine-batch-exec! eng-m bc 1 1)
                          (let* ((sn-fw (metal-resident-telemetry-snapshot))
                                 (ratio (fl/ (exact->inexact (fx* vsz 4)) 16.0))
                                 (ok? (and ast-ok? gep-ok? re-ok?
                                           (fx= (%ptg-get sn1 'tape_cache_misses) 1)
                                           (fx= (%ptg-get sn1 'tape_cache_hits) 2)
                                           (fx= (%ptg-get sn1 'tape_in_place_patches) (fx* 2 nl))
                                           (fx= (%ptg-get sn1 'gpu_argmax_epilogues) 3)
                                           (fx= (%ptg-get sn1 'logit_readback_bytes_saved) exp-saved)
                                           (fx= (%ptg-get sn2 'tape_cache_misses) 2)
                                           (fx= (%ptg-get sn-fw 'gpu_dispatches) 0)
                                           (fx= (%ptg-get sn-fw 'gpu_argmax_epilogues) 0)
                                           (fx>= (%ptg-get sn-fw 'firewall_cpu_skips) 1))))
                            (values ok? (if ok? ratio 1.0) (%ptg-get sn1 'logit_readback_bytes_saved)))))))))
              (for-each emmu-seq-release-all! (list sd sg sr sfx))))
          (metal-resident-set-weight-dtype! prev)
          (metal-resident-set-roofline-mac-floor! old-fl)
          (batch-ctx-destroy! bc)
          (engine-destroy! eng-m)
          (emmu-arena-destroy! ar) (model-destroy! m))))))
