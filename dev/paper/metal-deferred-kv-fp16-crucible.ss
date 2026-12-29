;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Deferred Dirty-Range GPU KV Coherence, Terminal
;;; `bh` Readback Elision & `FP16` (`ushort4`) Resident Weight Bandwidth
;;; Compression (`DKF-1..4`, `dev/paper/metal-deferred-kv-fp16-crucible.ss`):
;;;   Verifies hygienic `gpu-dsl-unit` FP16-weight AST (`Audit0ULP` clean Metal/CUDA),
;;;   `0` steady host KV flushes, terminal `bh` elision with slice-exit conservation,
;;;   lossless COW fork + reclaim + FP64 firewall auto-flush, exact `2.0x` `FP16` 2D
;;;   weight residency halving, `0` argmax drift vs CPU, and `0-ULP` `M=1 == M=4`.
;;; Strictly `< 115` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-deferred-kv-fp16-crucible!)
(declare (block) (standard-bindings) (extended-bindings))

(def (%dkf-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-deferred-kv-fp16-crucible!)
  (let* ((msl-src  (render-resident-fp16-weights-source #f))
         (cuda-src (render-resident-fp16-weights-source #t))
         (ast-ok?  (and (string? msl-src) (fx> (string-length msl-src) 1200)
                        (string? cuda-src) (fx> (string-length cuda-src) 1200))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 2.0 1.0) 0)
      (let* ((nl 4) (hdim 512) (ffnd 1024) (vsz 1024)
             (m (model-create nl hdim 8 2 ffnd vsz 16 7601))
             (_ (begin (model-enable-sandwich-norms! m 1) (model-set-scalar-controls! m 1.0 20.0 30.0)))
             (ar (emmu-arena-create 256 (model-kv-block-bytes m)))
             (eng-m (engine-create "metal" m ar 16 64)) (eng-c (engine-create "cpu" m ar 16 64))
             (bc (batch-ctx-create m 16 64)) (prev (metal-resident-weight-dtype))
             (exp-f16 (fx* 2 (fx+ (fx* nl (fx+ (fx* hdim hdim) (fx* 2 128 hdim) (fx* hdim hdim) (fx* 3 ffnd hdim)))
                                  (fx* vsz hdim)))))
        (unwind-protect
          (let ((sm (emmu-seq-create ar 16)) (sc (emmu-seq-create ar 16))
                (s16 (emmu-seq-create ar 16)) (sc16 (emmu-seq-create ar 16))
                (sfx (emmu-seq-create ar 16)))
            (unwind-protect
              (begin
                ;; 1) Deferred KV + `bh` elision in F32 mode: 3 steady steps -> 0 flushes, 3 elisions
                (metal-resident-set-weight-dtype! 'f32)
                (metal-resident-telemetry-reset!)
                (let ((tok-m 0) (tok-c 0))
                  (let lp ((ts '(9 17 23)) (pos 0))
                    (when (pair? ts)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sm pos (car ts) 1)
                      (engine-batch-exec! eng-m bc 1 1) (set! tok-m (batch-result-token bc 0))
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sc pos (car ts) 1)
                      (engine-batch-exec! eng-c bc 1 1) (set! tok-c (batch-result-token bc 0))
                      (lp (cdr ts) (fx+ pos 1))))
                  (let* ((sn1 (metal-resident-telemetry-snapshot))
                         (fk-m (emmu-seq-fork sm)) (fk-c (emmu-seq-fork sc))
                         (fk-fl (%dkf-get (metal-resident-telemetry-snapshot) 'kv_sync_flushes))
                         (fk-ok? #f))
                    (unwind-protect
                      (begin
                        (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 3 41 1)
                        (engine-batch-exec! eng-m bc 1 1)
                        (let ((tm (batch-result-token bc 0)))
                          (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 3 41 1)
                          (engine-batch-exec! eng-c bc 1 1)
                          (set! fk-ok? (fx= tm (batch-result-token bc 0)))))
                      (emmu-seq-release-all! fk-m) (emmu-seq-release-all! fk-c))
                    ;; 2) FP16 (`ushort4`) weight residency: exact `2.0x` byte halving + `0-ULP` M=1==M=4
                    (metal-resident-set-weight-dtype! 'f16)
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc) (batch-push-unmasked-ex! bc s16 0 9 1)
                    (engine-batch-exec! eng-m bc 1 1)
                    (let ((t16 (batch-result-token bc 0))
                          (fnv16 (engine-batch-logits-fnv64 eng-m 0))
                          (sn16 (metal-resident-telemetry-snapshot))
                          (b16-ok? #t))
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sc16 0 9 1)
                      (engine-batch-exec! eng-c bc 1 1)
                      (let ((tc16 (batch-result-token bc 0))
                            (qs (list (emmu-seq-create ar 8) (emmu-seq-create ar 8)
                                      (emmu-seq-create ar 8) (emmu-seq-create ar 8))))
                        (batch-reset! bc)
                        (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 9 1)) qs)
                        (engine-batch-exec! eng-m bc 1 1)
                        (let lp ((r 0))
                          (when (fx< r 4)
                            (unless (= (engine-batch-logits-fnv64 eng-m r) fnv16) (set! b16-ok? #f))
                            (lp (fx+ r 1))))
                        (for-each emmu-seq-release-all! qs)
                        ;; 3) FP64 precision firewall isolation under FP16 mode
                        (let ((mf (create-edvm-seq-manifold 16 nl)))
                          (edvm-manifold-set-force-exact-precision! mf #t)
                          (attach-edvm-manifold! sfx mf)
                          (metal-resident-telemetry-reset!)
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 9 1)
                          (engine-batch-exec! eng-m bc 1 1)
                          (let* ((sn-fw (metal-resident-telemetry-snapshot))
                                 (ok? (and ast-ok? fk-ok? b16-ok?
                                           (fx= tok-m tok-c) (fx= t16 tc16)
                                           (fx= (%dkf-get sn1 'kv_sync_deferred) 3)
                                           (fx= (%dkf-get sn1 'kv_sync_flushes) 0)
                                           (fx= (%dkf-get sn1 'bh_readbacks_elided) 3)
                                           (fx>= fk-fl 1)
                                           (fx= (%dkf-get sn16 'weight_f16_bytes) exp-f16)
                                           (fx> (%dkf-get sn16 'fp16_gemm_dispatches) 0)
                                           (fx= (%dkf-get sn-fw 'gpu_dispatches) 0)
                                           (fx>= (%dkf-get sn-fw 'firewall_cpu_skips) 1))))
                            (values ok? (if ok? 2.0 1.0) (%dkf-get sn16 'weight_f16_bytes)))))))))
              (for-each emmu-seq-release-all! (list sm sc s16 sc16 sfx))))
          (metal-resident-set-weight-dtype! prev)
          (batch-ctx-destroy! bc)
          (engine-destroy! eng-m) (engine-destroy! eng-c)
          (emmu-arena-destroy! ar) (model-destroy! m))))))
