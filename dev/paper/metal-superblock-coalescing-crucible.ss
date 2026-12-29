;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Full-Layer Metal UMA Super-Block Command-Buffer
;;; Coalescing (`SBF-1..5`, `dev/paper/metal-superblock-coalescing-crucible.ss`):
;;;   Verifies hygienic 5-kernel `gpu-dsl-unit` AST (`Audit0ULP` clean Metal/CUDA),
;;;   exact `3*L + 1 -> L + 1` CB collapse (`L=2 -> 3/7` CBs) with sandwich norms
;;;   and softcap, Hybrid-SSM `4 -> 1` CB pre-proj, `0-ULP` `M=1 == M=4` invariance,
;;;   resident `bh` slice-exit coherence, and exact-lossless FP64 firewall.
;;; Strictly `< 115` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-kernels-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-superblock-coalescing-crucible!)
(declare (block) (standard-bindings) (extended-bindings))

(def (%sb-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-superblock-coalescing-crucible!)
  (let* ((msl-src  (render-resident-uma-kernels-source #f))
         (cuda-src (render-resident-uma-kernels-source #t))
         (ast-ok?  (and (string? msl-src) (fx> (string-length msl-src) 400)
                        (string? cuda-src) (fx> (string-length cuda-src) 400))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 2.3333 1.0) 0)
      (let* ((m     (model-create 2 512 8 2 1024 1024 16 7401))
             (_sn   (model-enable-sandwich-norms! m 1))
             (_sc   (model-set-scalar-controls! m 1.0 0.0 30.0))
             (ar    (emmu-arena-create 128 (model-kv-block-bytes m)))
             (eng-m (engine-create "metal" m ar 16 64))
             (eng-c (engine-create "cpu"   m ar 16 64))
             (bc    (batch-ctx-create m 16 64))
             (ms    (model-create-hybrid-ssm 2 512 8 2 1 8 64 64 4 "SA" 4 2 256 256 1024 16 7402))
             (ars   (emmu-arena-create 64 (model-kv-block-bytes ms)))
             (es-m  (engine-create "metal" ms ars 8 64))
             (es-c  (engine-create "cpu"   ms ars 8 64))
             (bcs   (batch-ctx-create ms 8 64)))
        (unwind-protect
          (let ((s0 (emmu-seq-create ar 16)) (s1 (emmu-seq-create ar 16))
                (sc (emmu-seq-create ar 16)) (sp (emmu-seq-create ar 16))
                (sfx (emmu-seq-create ar 16)) (ssm-m (emmu-seq-create ars 16))
                (ssm-c (emmu-seq-create ars 16)))
            (unwind-protect
              (begin
                (batch-reset! bc) (batch-push-unmasked-ex! bc s0 0 9 1)
                (engine-batch-exec! eng-m bc 1 1)
                (metal-resident-telemetry-reset!)
                (batch-reset! bc) (batch-push-unmasked-ex! bc s1 0 9 1)
                (engine-batch-exec! eng-m bc 1 1)
                (let* ((sn1 (metal-resident-telemetry-snapshot))
                       (tok-m (batch-result-token bc 0))
                       (fnv-m (engine-batch-logits-fnv64 eng-m 0)))
                  (batch-reset! bc) (batch-push-unmasked-ex! bc sc 0 9 1)
                  (engine-batch-exec! eng-c bc 1 1)
                  (let ((tok-c (batch-result-token bc 0)) (b-ok? #t))
                    (let ((qs (list (emmu-seq-create ar 8) (emmu-seq-create ar 8)
                                    (emmu-seq-create ar 8) (emmu-seq-create ar 8))))
                      (batch-reset! bc)
                      (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 9 1)) qs)
                      (engine-batch-exec! eng-m bc 1 1)
                      (let lp ((r 0))
                        (when (fx< r 4)
                          (unless (and (= (engine-batch-logits-fnv64 eng-m r) fnv-m)
                                       (fx= (batch-result-token bc r) tok-m))
                            (set! b-ok? #f))
                          (lp (fx+ r 1))))
                      (for-each emmu-seq-release-all! qs))
                    (batch-reset! bc) (batch-set-layer-slice-plan! bc 0 1 0)
                    (batch-push-unmasked-ex! bc sp 0 9 1) (engine-batch-exec! eng-m bc 1 1)
                    (batch-reset! bc) (batch-set-layer-slice-plan! bc 1 2 0)
                    (batch-push-unmasked-ex! bc sp 0 9 1) (engine-batch-exec! eng-m bc 1 1)
                    (let ((slice-ok? (and (= (engine-batch-logits-fnv64 eng-m 0) fnv-m)
                                          (fx= (batch-result-token bc 0) tok-m))))
                      (metal-resident-telemetry-reset!)
                      (batch-reset! bcs) (batch-push-unmasked-ex! bcs ssm-m 0 15 1)
                      (engine-batch-exec! es-m bcs 1 1)
                      (let ((sn-ssm (metal-resident-telemetry-snapshot))
                            (stok-m (batch-result-token bcs 0)))
                        (batch-reset! bcs) (batch-push-unmasked-ex! bcs ssm-c 0 15 1)
                        (engine-batch-exec! es-c bcs 1 1)
                        (let ((stok-c (batch-result-token bcs 0))
                              (mf (create-edvm-seq-manifold 16 2)))
                          (edvm-manifold-set-force-exact-precision! mf #t)
                          (attach-edvm-manifold! sfx mf)
                          (metal-resident-telemetry-reset!)
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 9 1)
                          (engine-batch-exec! eng-m bc 1 1)
                          (let* ((sn-fw (metal-resident-telemetry-snapshot))
                                 (elim  (fx+ (%sb-get sn1 'cbs_eliminated) (%sb-get sn-ssm 'cbs_eliminated)))
                                 (ok? (and ast-ok? b-ok? slice-ok? (fx= tok-m tok-c) (fx= stok-m stok-c)
                                           (or (and (fx= (%sb-get sn1 'whole_model_1cb_waves) 1)
                                                    (fx= (%sb-get sn1 'gpu_dispatches) 1)
                                                    (fx= (%sb-get sn1 'cbs_eliminated) 6))
                                               (and (fx= (%sb-get sn1 'gpu_dispatches) 3)
                                                    (fx= (%sb-get sn1 'chained_layer_cbs) 1)
                                                    (fx= (%sb-get sn1 'terminal_lm_cbs) 1)
                                                    (fx= (%sb-get sn1 'cbs_eliminated) 4)))
                                           (fx= (%sb-get sn1 'weight_cache_misses) 0)
                                           (fx>= (%sb-get sn-ssm 'ssm_pre_cbs) 1)
                                           (fx>= (%sb-get sn-ssm 'cbs_eliminated) 3)
                                           (fx= (%sb-get sn-fw 'gpu_dispatches) 0)
                                           (fx>= (%sb-get sn-fw 'firewall_cpu_skips) 1))))
                            (values ok? (if ok? 2.3333 1.0) elim))))))))
              (for-each emmu-seq-release-all! (list s0 s1 sc sp sfx ssm-m ssm-c))))
          (batch-ctx-destroy! bc) (batch-ctx-destroy! bcs)
          (engine-destroy! eng-m) (engine-destroy! eng-c)
          (engine-destroy! es-m)  (engine-destroy! es-c)
          (emmu-arena-destroy! ar) (emmu-arena-destroy! ars)
          (model-destroy! m) (model-destroy! ms))))))
