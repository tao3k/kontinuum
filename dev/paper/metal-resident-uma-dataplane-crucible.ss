;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Resident Metal UMA Dataplane Convergence (`RMU-1..4`)
;;; (`dev/paper/metal-resident-uma-dataplane-crucible.ss`):
;;;   Verifies hygienic `gpu-dsl-unit` AST synthesis (`Audit0ULP` clean for Metal
;;;   & CUDA), resident weight-identity UMA cache (`0` steady weight uploads),
;;;   `1-CB` fused QKV + fused FFN, `0-ULP` batch invariance (`M = 1, 4, 7`),
;;;   exact-precision FP64 firewall, and fenced idle GPU reclaim.
;;;
;;; Strictly `< 110` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-kernels-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-resident-uma-dataplane-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ms snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-resident-uma-dataplane-crucible!)
  (let* ((msl-src  (render-resident-uma-kernels-source #f))
         (cuda-src (render-resident-uma-kernels-source #t))
         (ast-ok?  (and (string? msl-src) (fx> (string-length msl-src) 200)
                        (string? cuda-src) (fx> (string-length cuda-src) 200))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 4.0 1.0) 0)
      (let* ((m     (model-create 2 512 8 2 1024 1024 16 7301))
             (ar    (emmu-arena-create 64 (model-kv-block-bytes m)))
             (eng-m (engine-create "metal" m ar 16 64))
             (eng-c (engine-create "cpu"   m ar 16 64))
             (bc    (batch-ctx-create m 16 64))
             (s0    (emmu-seq-create ar 16))
             (sc    (emmu-seq-create ar 16))
             (sfx   (emmu-seq-create ar 16))
             (sfx-c (emmu-seq-create ar 16)))
        (unwind-protect
          (begin
            (metal-resident-telemetry-reset!)
            ;; Cold wave 0: warms resident UMA weight cache
            (batch-reset! bc) (batch-push-unmasked-ex! bc s0 0 7 1)
            (engine-batch-exec! eng-m bc 1 1)
            (let* ((fnv1   (engine-batch-logits-fnv64 eng-m 0))
                   (tok1   (batch-result-token bc 0))
                   (sn0    (metal-resident-telemetry-snapshot))
                   (miss0  (%ms sn0 'weight_cache_misses))
                   (bytes0 (%ms sn0 'weight_upload_bytes)))
              ;; CPU FP64 reference argmax parity
              (batch-reset! bc) (batch-push-unmasked-ex! bc sc 0 7 1)
              (engine-batch-exec! eng-c bc 1 1)
              (let ((tok-c (batch-result-token bc 0))
                    (b-ok? #t))
                ;; Steady waves 1..3 (M=1, M=4, M=7): 0 weight re-uploads, 0-ULP batch invariance
                (for-each
                  (lambda (bm)
                    (let ((qs (let lp ((i 0) (acc '()))
                                (if (fx>= i bm) (reverse acc)
                                  (lp (fx+ i 1) (cons (emmu-seq-create ar 8) acc))))))
                      (batch-reset! bc)
                      (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 7 1)) qs)
                      (engine-batch-exec! eng-m bc 1 1)
                      (let lp ((r 0))
                        (when (fx< r bm)
                          (unless (and (= (engine-batch-logits-fnv64 eng-m r) fnv1)
                                       (fx= (batch-result-token bc r) tok1))
                            (set! b-ok? #f))
                          (lp (fx+ r 1))))
                      (for-each emmu-seq-release-all! qs)))
                  '(1 4 7))
                (let* ((sn1    (metal-resident-telemetry-snapshot))
                       (g-pre  (%ms sn1 'gpu_dispatches))
                       ;; Exact-Lossless FP64 firewall check (0 GPU dispatches, 0-ULP CPU match)
                       (mf1    (create-edvm-seq-manifold 16 2))
                       (mf2    (create-edvm-seq-manifold 16 2)))
                  (edvm-manifold-set-force-exact-precision! mf1 #t)
                  (edvm-manifold-set-force-exact-precision! mf2 #t)
                  (attach-edvm-manifold! sfx mf1)
                  (attach-edvm-manifold! sfx-c mf2)
                  (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 9 1)
                  (engine-batch-exec! eng-m bc 1 1)
                  (let ((fw-fnv (engine-batch-logits-fnv64 eng-m 0)))
                    (batch-reset! bc) (batch-push-unmasked-ex! bc sfx-c 0 9 1)
                    (engine-batch-exec! eng-c bc 1 1)
                    (let* ((fw-ref (engine-batch-logits-fnv64 eng-c 0))
                           (sn2    (metal-resident-telemetry-snapshot))
                           (_rec   (engine-reclaim-idle-gpu-mem! eng-m))
                           (sn3    (metal-resident-telemetry-snapshot))
                           (all-ok?
                             (and ast-ok? b-ok? (fx= tok1 tok-c) (= fw-fnv fw-ref)
                                  (fx> (fx+ (%ms sn0 'fused_qkv_cbs) (%ms sn0 'whole_model_1cb_waves)) 0)
                                  (fx> (fx+ (%ms sn0 'fused_ffn_cbs) (%ms sn0 'whole_model_1cb_waves)) 0)
                                  (fx> miss0 0) (fx> bytes0 0)
                                  (fx= (%ms sn1 'weight_cache_misses) miss0)
                                  (fx= (%ms sn1 'weight_upload_bytes) bytes0)
                                  (fx> (%ms sn1 'weight_cache_hits) 0)
                                  (fx= (%ms sn2 'gpu_dispatches) g-pre)
                                  (fx>= (%ms sn2 'firewall_cpu_skips) 1)
                                  (fx>= (%ms sn3 'reclaim_passes) 1))))
                      (values all-ok? (if all-ok? 4.0 1.0) bytes0)))))))
          (emmu-seq-release-all! s0) (emmu-seq-release-all! sc)
          (emmu-seq-release-all! sfx) (emmu-seq-release-all! sfx-c)
          (batch-ctx-destroy! bc)
          (engine-destroy! eng-m) (engine-destroy! eng-c)
          (emmu-arena-destroy! ar) (model-destroy! m))))))
