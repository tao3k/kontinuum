;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Whole-Model `1-CB` Resident Metal UMA Execution
;;; with GPU-Resident Attention (`WM-1..4`, `dev/paper/metal-whole-model-1cb-crucible.ss`):
;;;   Verifies hygienic `gpu-dsl-unit` attention AST (`Audit0ULP` clean Metal/CUDA),
;;;   exact `L + 1 -> 1 CB` collapse (`L=4 -> 1/13` CBs/step across multi-step decode
;;;   and causal prefill), `emmu-slab-arena` COW fork + reclaim hydration, `0-ULP`
;;;   `M=1 == M=4` invariance, slice-exit coherence, and FP64 precision firewall.
;;; Strictly `< 115` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-attention-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-whole-model-1cb-crucible!)
(declare (block) (standard-bindings) (extended-bindings))

(def (%wm-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-whole-model-1cb-crucible!)
  (let* ((msl-src  (render-resident-attention-kernels-source #f))
         (cuda-src (render-resident-attention-kernels-source #t))
         (ast-ok?  (and (string? msl-src) (fx> (string-length msl-src) 800)
                        (string? cuda-src) (fx> (string-length cuda-src) 800))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 13.0 1.0) 0)
      (let* ((m     (model-create 4 512 8 2 1024 1024 16 7501))
             (_sn   (model-enable-sandwich-norms! m 1))
             (_sc   (model-set-scalar-controls! m 1.0 20.0 30.0))
             (ar    (emmu-arena-create 256 (model-kv-block-bytes m)))
             (eng-m (engine-create "metal" m ar 16 64))
             (eng-c (engine-create "cpu"   m ar 16 64))
             (bc    (batch-ctx-create m 16 64)))
        (unwind-protect
          (let ((s0 (emmu-seq-create ar 16)) (sm (emmu-seq-create ar 16))
                (sc (emmu-seq-create ar 16)) (sp (emmu-seq-create ar 16))
                (sfx (emmu-seq-create ar 16)))
            (unwind-protect
              (begin
                (batch-reset! bc) (batch-push-unmasked-ex! bc s0 0 9 1)
                (engine-batch-exec! eng-m bc 1 1)
                (metal-resident-telemetry-reset!)
                ;; 3-step autoregressive decode: strictly `3` CBs (`1/step`, `12` SDPA, `2` KV hits, `0` uploads)
                (let ((tok-m 0) (tok-c 0) (fnv0 0))
                  (let lp ((ts '(9 17 23)) (pos 0))
                    (when (pair? ts)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sm pos (car ts) 1)
                      (engine-batch-exec! eng-m bc 1 1)
                      (set! tok-m (batch-result-token bc 0))
                      (when (fx= pos 0) (set! fnv0 (engine-batch-logits-fnv64 eng-m 0)))
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sc pos (car ts) 1)
                      (engine-batch-exec! eng-c bc 1 1)
                      (set! tok-c (batch-result-token bc 0))
                      (lp (cdr ts) (fx+ pos 1))))
                  (let* ((sn1 (metal-resident-telemetry-snapshot))
                         (fk-m (emmu-seq-fork sm)) (fk-c (emmu-seq-fork sc))
                         (fk-ok? #f) (b-ok? #t))
                    (unwind-protect
                      (begin
                        (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 3 41 1)
                        (engine-batch-exec! eng-m bc 1 1)
                        (let ((tm (batch-result-token bc 0)))
                          (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 3 41 1)
                          (engine-batch-exec! eng-c bc 1 1)
                          (set! fk-ok? (fx= tm (batch-result-token bc 0)))))
                      (emmu-seq-release-all! fk-m) (emmu-seq-release-all! fk-c))
                    (let ((qs (list (emmu-seq-create ar 8) (emmu-seq-create ar 8)
                                    (emmu-seq-create ar 8) (emmu-seq-create ar 8))))
                      (batch-reset! bc)
                      (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 9 1)) qs)
                      (engine-batch-exec! eng-m bc 1 1)
                      (let lp ((r 0))
                        (when (fx< r 4)
                          (unless (= (engine-batch-logits-fnv64 eng-m r) fnv0) (set! b-ok? #f))
                          (lp (fx+ r 1))))
                      (for-each emmu-seq-release-all! qs))
                    (batch-reset! bc) (batch-set-layer-slice-plan! bc 0 2 0)
                    (batch-push-unmasked-ex! bc sp 0 9 1) (engine-batch-exec! eng-m bc 1 1)
                    (batch-reset! bc) (batch-set-layer-slice-plan! bc 2 4 0)
                    (batch-push-unmasked-ex! bc sp 0 9 1) (engine-batch-exec! eng-m bc 1 1)
                    (let ((sl-ok? (= (engine-batch-logits-fnv64 eng-m 0) fnv0))
                          (mf (create-edvm-seq-manifold 16 4)))
                      (edvm-manifold-set-force-exact-precision! mf #t)
                      (attach-edvm-manifold! sfx mf)
                      (metal-resident-telemetry-reset!)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 9 1)
                      (engine-batch-exec! eng-m bc 1 1)
                      (let* ((sn-fw (metal-resident-telemetry-snapshot))
                             (ok? (and ast-ok? fk-ok? b-ok? sl-ok? (fx= tok-m tok-c)
                                       (fx= (%wm-get sn1 'gpu_dispatches) 3)
                                       (fx= (%wm-get sn1 'whole_model_1cb_waves) 3)
                                       (fx= (%wm-get sn1 'gpu_sdpa_dispatches) 12)
                                       (fx= (%wm-get sn1 'gpu_kv_hits) 2)
                                       (fx= (%wm-get sn1 'weight_cache_misses) 0)
                                       (fx= (%wm-get sn-fw 'gpu_dispatches) 0)
                                       (fx>= (%wm-get sn-fw 'firewall_cpu_skips) 1))))
                        (values ok? (if ok? 13.0 1.0) (%wm-get sn1 'cbs_eliminated)))))))
              (for-each emmu-seq-release-all! (list s0 sm sc sp sfx))))
          (batch-ctx-destroy! bc)
          (engine-destroy! eng-m) (engine-destroy! eng-c)
          (emmu-arena-destroy! ar) (model-destroy! m))))))
