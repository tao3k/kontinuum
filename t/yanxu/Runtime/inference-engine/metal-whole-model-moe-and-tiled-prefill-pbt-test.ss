;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Apple Silicon Verification Test for Whole-Model `1-CB`
;;; GPU-Resident GQA-MoE (`WMO-1`), Two-Stage Multi-Threadgroup Deterministic
;;; Argmax (`MTA-2`), and `0-ULP` `M=8` Row-Tiled Prefill GEMM (`TPG-3`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-moe-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export metal-whole-model-moe-and-tiled-prefill-pbt-test)

(def (%tget snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))
(def (%now-ms) (fl* (host-clock-now-s) 1000.0))

(def (%run-decode-ms eng model arena n-steps wl)
  (let ((seq (emmu-seq-create arena 16))
        (bc  (batch-ctx-create model 4 128))
        (vsz (model-vocab-size model)))
    (unwind-protect
      (begin
        (batch-reset! bc)
        (batch-push-unmasked-ex! bc seq 0 7 wl)
        (engine-batch-exec! eng bc 1 1)
        (let ((t0 (%now-ms)))
          (let lp ((s 1))
            (when (fx<= s n-steps)
              (batch-reset! bc)
              (batch-push-unmasked-ex! bc seq s (fxmodulo (fx+ 7 (fx* s 13)) vsz) wl)
              (engine-batch-exec! eng bc 1 1)
              (lp (fx+ s 1))))
          (- (%now-ms) t0)))
      (batch-ctx-destroy! bc)
      (emmu-seq-release-all! seq))))

(def (%run-prefill-ms eng model arena m-chunk wl-last)
  (let ((seq (emmu-seq-create arena 32))
        (bc  (batch-ctx-create model m-chunk 128))
        (vsz (model-vocab-size model)))
    (unwind-protect
      (begin
        (batch-reset! bc)
        (let wp ((i 0))
          (when (fx< i m-chunk)
            (batch-push-unmasked-ex! bc seq i (fxmodulo (fx+ 5 (fx* i 11)) vsz)
                                     (if (fx= (fx+ i 1) m-chunk) wl-last 0))
            (wp (fx+ i 1))))
        (engine-batch-exec! eng bc 1 2)
        (let ((t0 (%now-ms)))
          (batch-reset! bc)
          (let lp ((i 0))
            (when (fx< i m-chunk)
              (batch-push-unmasked-ex! bc seq (fx+ m-chunk i) (fxmodulo (fx+ 19 (fx* i 17)) vsz)
                                       (if (fx= (fx+ i 1) m-chunk) wl-last 0))
              (lp (fx+ i 1))))
          (engine-batch-exec! eng bc 1 2)
          (- (%now-ms) t0)))
      (batch-ctx-destroy! bc)
      (emmu-seq-release-all! seq))))

(def (%eval-moe-parity! model rkind f16?)
  (model-set-moe-routing-kind! model rkind)
  (let* ((arena  (emmu-arena-create 64 (model-kv-block-bytes model)))
         (ecpu   (engine-create "cpu"   model arena 16 64))
         (emet   (engine-create "metal" model arena 16 64))
         (s-cpu  (emmu-seq-create arena 16))
         (s-met  (emmu-seq-create arena 16))
         (bc-c   (batch-ctx-create model 4 64))
         (bc-m   (batch-ctx-create model 4 64))
         (old-fl (metal-resident-roofline-mac-floor))
         (old-dt (metal-resident-weight-dtype)))
    (unwind-protect
      (begin
        (metal-resident-set-roofline-mac-floor! 0)
        (metal-resident-set-weight-dtype! (if f16? 'f16 'f32))
        (metal-resident-telemetry-reset!)
        ;; 4 steady M=1 decode steps (`wl = 1`): verify winner & entropy match CPU + tape hits.
        (let lp ((st 0))
          (when (fx< st 4)
            (let ((tok (fxmodulo (fx+ 3 (fx* st 17)) (model-vocab-size model))))
              (batch-reset! bc-c) (batch-push-unmasked-ex! bc-c s-cpu st tok 1)
              (check (engine-batch-exec! ecpu bc-c 1 1) => 1)
              (batch-reset! bc-m) (batch-push-unmasked-ex! bc-m s-met st tok 1)
              (check (engine-batch-exec! emet bc-m 1 1) => 1)
              (check (batch-result-token bc-m 0) => (batch-result-token bc-c 0))
              (check (<= (fxabs (fx- (batch-result-entropy-mbits bc-m 0)
                                     (batch-result-entropy-mbits bc-c 0)))
                         (if f16? 15 2)) => #t))
            (lp (fx+ st 1))))
        ;; Compact GPU argmax epilogue (`wl = 0`) also matches CPU winner.
        (batch-reset! bc-c) (batch-push-unmasked-ex! bc-c s-cpu 4 11 0)
        (check (engine-batch-exec! ecpu bc-c 1 1) => 1)
        (batch-reset! bc-m) (batch-push-unmasked-ex! bc-m s-met 4 11 0)
        (check (engine-batch-exec! emet bc-m 1 1) => 1)
        (check (batch-result-token bc-m 0) => (batch-result-token bc-c 0))
        (let ((snap (metal-resident-telemetry-snapshot)))
          (check (>= (%tget snap 'moe_1cb_waves) 5) => #t)
          (check (> (%tget snap 'moe_routed_dispatches) 0) => #t)
          (check (>= (%tget snap 'tape_cache_hits) 3) => #t)
          (check (%tget snap 'kv_sync_flushes) => 0)))
      (metal-resident-set-weight-dtype! old-dt)
      (metal-resident-set-roofline-mac-floor! old-fl)
      (batch-ctx-destroy! bc-c) (batch-ctx-destroy! bc-m)
      (emmu-seq-release-all! s-cpu) (emmu-seq-release-all! s-met)
      (engine-destroy! ecpu) (engine-destroy! emet)
      (emmu-arena-destroy! arena))))

(def metal-whole-model-moe-and-tiled-prefill-pbt-test
  (test-suite "Whole-Model 1-CB GQA-MoE, Two-Stage Multi-TG Argmax & M=8 Tiled Prefill (G9)"

    (test-case "G9-1: Dual-target Metal MSL & CUDA AST Audit0ULP clean, 0 SRAM & all 9 kernels"
      (let* ((cst-msl  (build-resident-moe-and-tiled-cst #f))
             (cst-cuda (build-resident-moe-and-tiled-cst #t))
             (src-msl  (render-resident-moe-and-tiled-source #f))
             (src-cuda (render-resident-moe-and-tiled-source #t)))
        (check (c-tree-audit-0ulp-clean? cst-msl) => #t)
        (check (c-tree-audit-0ulp-clean? cst-cuda) => #t)
        (check (c-tree-static-sram-bytes cst-msl) => 0)
        (check (c-tree-static-sram-bytes cst-cuda) => 0)
        (for-each
          (lambda (kn)
            (check (not (not (str-find-sub src-msl kn))) => #t)
            (check (not (not (str-find-sub src-cuda kn))) => #t))
          '("kont_res_moe_topk_route_f32"
            "kont_res_moe_routed_glu_f32" "kont_res_moe_routed_glu_f16w_f32"
            "kont_res_moe_routed_down_accum_f32" "kont_res_moe_routed_down_accum_f16w_f32"
            "kont_res_argmax_top2_part_f32" "kont_res_argmax_top2_merge_f32"
            "kont_res_gemm_m8_f32" "kont_res_gemm_m8_f16w_f32"))
        (check (not (not (str-find-sub src-msl "as_type<half4>"))) => #t)
        (check (not (not (str-find-sub src-cuda "__half22float2"))) => #t)))

    (test-case "G9-2: Whole-model 1-CB GQA-MoE parity (Softmax & Sigmoid+Bias, Shared & Non-Shared, F32 & F16)"
      (if (fx= (metal-available) 0)
        (displayln "[G9-SKIP] Metal unavailable on host")
        (let ((m-sh   (model-create-gqa-moe 2 256 4 2 1 8 2 256 256 512 16 101))
              (m-nosh (model-create-gqa-moe 2 256 4 2 0 8 2 256 0   512 16 202)))
          (unwind-protect
            (begin
              (%eval-moe-parity! m-sh   0 #f)
              (%eval-moe-parity! m-sh   1 #f)
              (%eval-moe-parity! m-sh   0 #t)
              (%eval-moe-parity! m-nosh 0 #f))
            (model-destroy! m-sh)
            (model-destroy! m-nosh)))))

    (test-case "G9-3: Exact 0-ULP batch invariance M=1 == 4 == 8 == 16 with TPG-3 M=8 tiled GEMM (F32 & F16) + FP64 firewall"
      (if (fx= (metal-available) 0)
        (displayln "[G9-SKIP] Metal unavailable on host")
        (let* ((model  (model-create-gqa-moe 2 256 4 2 1 8 2 256 256 512 16 303))
               (arena  (emmu-arena-create 128 (model-kv-block-bytes model)))
               (emet   (engine-create "metal" model arena 32 128))
               (old-fl (metal-resident-roofline-mac-floor))
               (old-dt (metal-resident-weight-dtype)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              (for-each
                (lambda (dt)
                  (metal-resident-set-weight-dtype! dt)
                  (metal-resident-telemetry-reset!)
                  (let ((h-ref #f))
                    (for-each
                      (lambda (m-sz)
                        (let* ((seqs (let lp ((i 0) (acc '()))
                                       (if (fx>= i m-sz) (reverse acc)
                                         (lp (fx+ i 1) (cons (emmu-seq-create arena 8) acc)))))
                               (bc   (batch-ctx-create model m-sz 64)))
                          (unwind-protect
                            (begin
                              (batch-reset! bc)
                              (for-each (lambda (s) (batch-push-unmasked-ex! bc s 0 42 1)) seqs)
                              (check (engine-batch-exec! emet bc 1 1) => m-sz)
                              (let ((h0 (engine-batch-logits-fnv64 emet 0)))
                                (if (not h-ref) (set! h-ref h0)
                                  (check h0 => h-ref))
                                (let vl ((i 1))
                                  (when (fx< i m-sz)
                                    (check (engine-batch-logits-fnv64 emet i) => h-ref)
                                    (vl (fx+ i 1))))))
                            (batch-ctx-destroy! bc)
                            (for-each emmu-seq-release-all! seqs))))
                      '(1 4 8 16)))
                  (let ((snap (metal-resident-telemetry-snapshot)))
                    (check (> (%tget snap 'prefill_m8_dispatches) 0) => #t)
                    (check (> (%tget snap 'moe_1cb_waves) 0) => #t)))
                '(f32 f16))
              ;; FP64 firewall guard must cleanly bypass 1-CB on MoE too.
              (let* ((s-fw (emmu-seq-create arena 8))
                     (mf   (create-edvm-seq-manifold 16 2))
                     (bc   (batch-ctx-create model 2 32)))
                (unwind-protect
                  (begin
                    (edvm-manifold-set-force-exact-precision! mf #t)
                    (attach-edvm-manifold! s-fw mf)
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc) (batch-push-unmasked-ex! bc s-fw 0 9 1)
                    (check (engine-batch-exec! emet bc 1 1) => 1)
                    (check (%tget (metal-resident-telemetry-snapshot) 'moe_1cb_waves) => 0))
                  (batch-ctx-destroy! bc)
                  (emmu-seq-release-all! s-fw))))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (engine-destroy! emet) (emmu-arena-destroy! arena) (model-destroy! model)))))

    (test-case "G9-4: MTA-2 two-stage P=32 multi-TG argmax bit-exact parity (V=16387 non-mult-4 & exact tie lower-index-wins)"
      (if (fx= (metal-available) 0)
        (displayln "[G9-SKIP] Metal unavailable on host")
        (let* ((vsz    16387)
               (hdim   128)
               (model  (model-create 1 hdim 4 2 256 vsz 16 404))
               (arena  (emmu-arena-create 64 (model-kv-block-bytes model)))
               (ecpu   (engine-create "cpu"   model arena 16 64))
               (emet   (engine-create "metal" model arena 16 64))
               (old-fl (metal-resident-roofline-mac-floor))
               (old-dt (metal-resident-weight-dtype)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              (metal-resident-set-weight-dtype! 'f32)
              (for-each
                (lambda (m-sz)
                  (let ((sc (emmu-seq-create arena 16)) (sm (emmu-seq-create arena 16))
                        (bc-c (batch-ctx-create model m-sz 64)) (bc-m (batch-ctx-create model m-sz 64)))
                    (unwind-protect
                      (begin
                        (metal-resident-telemetry-reset!)
                        (batch-reset! bc-c) (batch-reset! bc-m)
                        (let lp ((i 0))
                          (when (fx< i m-sz)
                            (let ((tok (fxmodulo (fx+ 11 (fx* i 29)) vsz)))
                              (batch-push-unmasked-ex! bc-c sc i tok 0)
                              (batch-push-unmasked-ex! bc-m sm i tok 0))
                            (lp (fx+ i 1))))
                        (check (engine-batch-exec! ecpu bc-c 1 1) => m-sz)
                        (check (engine-batch-exec! emet bc-m 1 1) => m-sz)
                        (let ((snap (metal-resident-telemetry-snapshot)))
                          (check (> (%tget snap 'argmax_2stage_dispatches) 0) => #t)
                          (check (%tget snap 'gpu_argmax_epilogues) => m-sz))
                        (let vl ((i 0))
                          (when (fx< i m-sz)
                            (check (batch-result-token bc-m i) => (batch-result-token bc-c i))
                            (check (<= (fxabs (fx- (batch-result-entropy-mbits bc-m i)
                                                   (batch-result-entropy-mbits bc-c i))) 2) => #t)
                            (vl (fx+ i 1)))))
                      (batch-ctx-destroy! bc-c) (batch-ctx-destroy! bc-m)
                      (emmu-seq-release-all! sc) (emmu-seq-release-all! sm))))
                '(1 8))
              ;; Exact cross-partition tie: row 17 == row 12345 (dominant) -> lower index 17 wins, entropy=1000.
              (let ((lmh (model-prop model 'lm-head #f)))
                (let cl ((j 0))
                  (when (fx< j (f32vector-length lmh)) (f32vector-set! lmh j 0.0) (cl (fx+ j 1))))
                (let sl ((k 0))
                  (when (fx< k hdim)
                    (f32vector-set! lmh (fx+ (fx* 17 hdim) k) 1.0)
                    (f32vector-set! lmh (fx+ (fx* 12345 hdim) k) 1.0)
                    (sl (fx+ k 1)))))
              (engine-reclaim-idle-gpu-mem! emet)
              (let ((sm (emmu-seq-create arena 8)) (bc-m (batch-ctx-create model 2 32)))
                (unwind-protect
                  (begin
                    (batch-reset! bc-m) (batch-push-unmasked-ex! bc-m sm 0 5 0)
                    (check (engine-batch-exec! emet bc-m 1 1) => 1)
                    (check (batch-result-token bc-m 0) => 17)
                    (check (batch-result-entropy-mbits bc-m 0) => 1000))
                  (batch-ctx-destroy! bc-m)
                  (emmu-seq-release-all! sm))))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (engine-destroy! ecpu) (engine-destroy! emet)
            (emmu-arena-destroy! arena) (model-destroy! model)))))

    (test-case "G9-5: Live Apple Silicon wall-clock benchmarks (GQA-MoE 1-CB, M=16 TPG-3 Prefill & V=65536 MTA-2)"
      (if (fx= (metal-available) 0)
        (displayln "[G9-SKIP] Metal unavailable on host")
        (let* ((old-fl (metal-resident-roofline-mac-floor))
               (old-dt (metal-resident-weight-dtype))
               (m-moe  (model-create-gqa-moe 4 512 8 2 1 8 2 512 512 2048 16 505))
               (a-moe  (emmu-arena-create 64 (model-kv-block-bytes m-moe)))
               (ec-moe (engine-create "cpu"   m-moe a-moe 16 64))
               (em-moe (engine-create "metal" m-moe a-moe 16 64))
               (m-bigv (model-create 2 256 4 2 512 65536 16 606))
               (a-bigv (emmu-arena-create 64 (model-kv-block-bytes m-bigv)))
               (ec-bv  (engine-create "cpu"   m-bigv a-bigv 16 64))
               (em-bv  (engine-create "metal" m-bigv a-bigv 16 64)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              ;; Benchmark A: GQA-MoE L4-h512-e8-k2-moed512-sh512-v2048
              (let* ((cpu-dec (%run-decode-ms ec-moe m-moe a-moe 6 0))
                     (cpu-pre (%run-prefill-ms ec-moe m-moe a-moe 16 0)))
                (metal-resident-set-weight-dtype! 'f32)
                (metal-resident-telemetry-reset!)
                (let ((m32-dec (%run-decode-ms em-moe m-moe a-moe 6 0))
                      (m32-pre (%run-prefill-ms em-moe m-moe a-moe 16 0))
                      (s32     (metal-resident-telemetry-snapshot)))
                  (metal-resident-set-weight-dtype! 'f16)
                  (metal-resident-telemetry-reset!)
                  (let ((m16-dec (%run-decode-ms em-moe m-moe a-moe 6 0))
                        (m16-pre (%run-prefill-ms em-moe m-moe a-moe 16 0))
                        (s16     (metal-resident-telemetry-snapshot)))
                    (displayln "G9-BENCH-MOE[L4-h512-e8-k2-moed512-sh512-v2048]: dec_cpu=" cpu-dec
                               "ms dec_f32=" m32-dec "ms (" (/ cpu-dec (max 0.01 m32-dec)) "x)"
                               " dec_f16=" m16-dec "ms (" (/ cpu-dec (max 0.01 m16-dec)) "x)"
                               " pre16_cpu=" cpu-pre "ms pre16_f32=" m32-pre "ms pre16_f16=" m16-pre
                               "ms (" (/ cpu-pre (max 0.01 m16-pre)) "x)"
                               " moe_waves=" (%tget s16 'moe_1cb_waves)
                               " m8_disp=" (%tget s16 'prefill_m8_dispatches)
                               " tape_hits=" (%tget s16 'tape_cache_hits))
                    (check (> (%tget s32 'moe_1cb_waves) 0) => #t)
                    (check (> (%tget s16 'prefill_m8_dispatches) 0) => #t)
                    (check (< m16-dec cpu-dec) => #t)
                    (check (< m16-pre cpu-pre) => #t))))
              ;; Benchmark B: Large-Vocab L2-h512-f1024-v65536 (Dense readback vs MTA-2 16B readback)
              (metal-resident-set-weight-dtype! 'f16)
              (metal-resident-telemetry-reset!)
              (let* ((cpu-bv  (%run-decode-ms ec-bv m-bigv a-bigv 4 0))
                     (m-dense (%run-decode-ms em-bv m-bigv a-bigv 4 1))
                     (m-mta2  (%run-decode-ms em-bv m-bigv a-bigv 4 0))
                     (sbv     (metal-resident-telemetry-snapshot)))
                (displayln "G9-BENCH-BIGV[L2-h512-f1024-v65536]: dec_cpu=" cpu-bv
                           "ms f16_dense=" m-dense "ms f16_mta2=" m-mta2
                           "ms (" (/ cpu-bv (max 0.01 m-mta2)) "x)"
                           " arg2_disp=" (%tget sbv 'argmax_2stage_dispatches)
                           " saved_bytes=" (%tget sbv 'logit_readback_bytes_saved))
                (check (> (%tget sbv 'argmax_2stage_dispatches) 0) => #t)
                (check (> (%tget sbv 'logit_readback_bytes_saved) 1000000) => #t)
                (check (< m-mta2 cpu-bv) => #t)))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (engine-destroy! ec-moe) (engine-destroy! em-moe)
            (engine-destroy! ec-bv)  (engine-destroy! em-bv)
            (emmu-arena-destroy! a-moe) (emmu-arena-destroy! a-bigv)
            (model-destroy! m-moe) (model-destroy! m-bigv)))))))
