;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Apple Silicon Verification Test for Pre-Baked In-Place
;;; Patchable `256B` Dispatch Tape (`PTC-1`), Vector Native `half4 -> float4` FP16
;;; Weight Unpack (`VFP-2`), and GPU-Resident Argmax + Top-2 Margin Entropy Epilogue
;;; (`GEP-3`, `t/yanxu/Runtime/inference-engine/metal-prebaked-tape-and-gpu-argmax-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export metal-prebaked-tape-and-gpu-argmax-pbt-test)

(def (%tget snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))
(def (%now-ms) (fl* (host-clock-now-s) 1000.0))

(def (%run-decode-wall-ms eng model arena n-steps wl)
  (let ((seq (emmu-seq-create arena 16))
        (bc  (batch-ctx-create model 4 128))
        (vsz (model-vocab-size model)))
    (unwind-protect
      (begin
        ;; Warm step 0 to populate weights + compile pre-baked tape.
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

(def (%run-prefill-wall-ms eng model arena m-chunk)
  (let ((seq (emmu-seq-create arena 32))
        (bc  (batch-ctx-create model m-chunk 128))
        (vsz (model-vocab-size model)))
    (unwind-protect
      (begin
        (batch-reset! bc)
        (let wp ((i 0))
          (when (fx< i m-chunk)
            (batch-push-unmasked-ex! bc seq i (fxmodulo (fx+ 5 (fx* i 11)) vsz) (if (fx= (fx+ i 1) m-chunk) 1 0))
            (wp (fx+ i 1))))
        (engine-batch-exec! eng bc 1 2)
        (let ((t0 (%now-ms)))
          (batch-reset! bc)
          (let lp ((i 0))
            (when (fx< i m-chunk)
              (batch-push-unmasked-ex! bc seq (fx+ m-chunk i) (fxmodulo (fx+ 19 (fx* i 17)) vsz)
                                       (if (fx= (fx+ i 1) m-chunk) 1 0))
              (lp (fx+ i 1))))
          (engine-batch-exec! eng bc 1 2)
          (- (%now-ms) t0)))
      (batch-ctx-destroy! bc)
      (emmu-seq-release-all! seq))))

(def metal-prebaked-tape-and-gpu-argmax-pbt-test
  (test-suite "Pre-Baked Patchable 256B Tape, Vector half4 FP16 & GPU Argmax-Top2 Epilogue (G8)"

    (test-case "G8-1: Dual-target Metal MSL & CUDA AST Audit0ULP clean, vector half4 unpack & 0 SRAM argmax-top2"
      (let* ((cst-msl  (build-resident-fp16-weights-cst #f))
             (cst-cuda (build-resident-fp16-weights-cst #t))
             (src-msl  (render-resident-fp16-weights-source #f))
             (src-cuda (render-resident-fp16-weights-source #t)))
        (check (c-tree-audit-0ulp-clean? cst-msl) => #t)
        (check (c-tree-audit-0ulp-clean? cst-cuda) => #t)
        (check (c-tree-static-sram-bytes cst-msl) => 0)
        (check (c-tree-static-sram-bytes cst-cuda) => 0)
        (check (not (not (str-find-sub src-msl "kont_u16x4_to_f32x4"))) => #t)
        (check (not (not (str-find-sub src-msl "as_type<half4>"))) => #t)
        (check (not (not (str-find-sub src-msl "kont_res_argmax_top2_f32"))) => #t)
        (check (not (not (str-find-sub src-msl "simd_shuffle_down"))) => #t)
        (check (not (not (str-find-sub src-cuda "kont_u16x4_to_f32x4"))) => #t)
        (check (not (not (str-find-sub src-cuda "__half22float2"))) => #t)
        (check (not (not (str-find-sub src-cuda "kont_res_argmax_top2_f32"))) => #t)
        (check (not (not (str-find-sub src-cuda "__shfl_down_sync"))) => #t)))

    (test-case "G8-2: PTC-1 Pre-baked 256B tape cache hits, in-place patching, multi-seq M=4 & reclaim invalidation"
      (if (fx= (metal-available) 0)
        (displayln "[G8-SKIP] Metal unavailable on host")
        (let* ((old-fl (metal-resident-roofline-mac-floor))
               (old-dt (metal-resident-weight-dtype))
               (model  (model-create 4 256 4 2 512 512 16 1))
               (_sc    (model-set-scalar-controls! model 1.0 20.0 30.0))
               (arena  (emmu-arena-create 128 (model-kv-block-bytes model)))
               (eng-m  (engine-create "metal" model arena 32 128))
               (eng-c  (engine-create "cpu"   model arena 32 128))
               (bc     (batch-ctx-create model 16 128)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              (for-each
                (lambda (dt)
                  (metal-resident-set-weight-dtype! dt)
                  (metal-resident-telemetry-reset!)
                  (let ((sm (emmu-seq-create arena 16))
                        (sc (emmu-seq-create arena 16))
                        (m-toks (make-vector 8 0))
                        (m-fnvs (make-vector 8 0)))
                    (unwind-protect
                      (begin
                        ;; 8 steady M=1 decode steps: step 0 misses & compiles tape, steps 1..7 hit & patch in-place!
                        (let lp ((pos 0))
                          (when (fx< pos 8)
                            (let ((tok (fxmodulo (fx+ 9 (fx* pos 17)) 512)))
                              (batch-reset! bc) (batch-push-unmasked-ex! bc sm pos tok 1)
                              (check (engine-batch-exec! eng-m bc 1 1) => 1)
                              (vector-set! m-toks pos (batch-result-token bc 0))
                              (vector-set! m-fnvs pos (engine-batch-logits-fnv64 eng-m 0))
                              (when (eq? dt 'f32)
                                (batch-reset! bc) (batch-push-unmasked-ex! bc sc pos tok 1)
                                (check (engine-batch-exec! eng-c bc 1 1) => 1)
                                (check (vector-ref m-toks pos) => (batch-result-token bc 0))))
                            (lp (fx+ pos 1))))
                        (let ((snap (metal-resident-telemetry-snapshot)))
                          (check (%tget snap 'tape_cache_misses) => 1)
                          (check (%tget snap 'tape_cache_hits) => 7)
                          (check (%tget snap 'tape_in_place_patches) => 28)
                          (check (%tget snap 'kv_sync_deferred) => 8)
                          (check (%tget snap 'kv_sync_flushes) => 0))
                        ;; Reclaim clears cached tape -> next step must rebuild cleanly and stay 0-ULP bit-exact!
                        (engine-reclaim-idle-gpu-mem! eng-m)
                        (let ((s-re (emmu-seq-create arena 16)))
                          (unwind-protect
                            (begin
                              (batch-reset! bc) (batch-push-unmasked-ex! bc s-re 0 9 1)
                              (check (engine-batch-exec! eng-m bc 1 1) => 1)
                              (check (engine-batch-logits-fnv64 eng-m 0) => (vector-ref m-fnvs 0))
                              (batch-reset! bc) (batch-push-unmasked-ex! bc s-re 1 26 1)
                              (check (engine-batch-exec! eng-m bc 1 1) => 1)
                              (check (engine-batch-logits-fnv64 eng-m 0) => (vector-ref m-fnvs 1))
                              (let ((snap2 (metal-resident-telemetry-snapshot)))
                                (check (%tget snap2 'tape_cache_misses) => 2)
                                (check (%tget snap2 'tape_cache_hits) => 8)
                                (check (%tget snap2 'tape_in_place_patches) => 32)))
                            (emmu-seq-release-all! s-re)))
                        ;; Multi-sequence continuous batching M=4 also hits pre-baked tape with 4*L patches!
                        (let ((qs (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                                        (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
                          (unwind-protect
                            (begin
                              (metal-resident-telemetry-reset!)
                              (batch-reset! bc)
                              (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 9 1)) qs)
                              (check (engine-batch-exec! eng-m bc 1 1) => 4)
                              (let lp ((r 0))
                                (when (fx< r 4)
                                  (check (engine-batch-logits-fnv64 eng-m r) => (vector-ref m-fnvs 0))
                                  (lp (fx+ r 1))))
                              (batch-reset! bc)
                              (for-each (lambda (q) (batch-push-unmasked-ex! bc q 1 26 1)) qs)
                              (check (engine-batch-exec! eng-m bc 1 1) => 4)
                              (let lp ((r 0))
                                (when (fx< r 4)
                                  (check (engine-batch-logits-fnv64 eng-m r) => (vector-ref m-fnvs 1))
                                  (lp (fx+ r 1))))
                              (let ((snap3 (metal-resident-telemetry-snapshot)))
                                (check (%tget snap3 'tape_cache_misses) => 1)
                                (check (%tget snap3 'tape_cache_hits) => 1)
                                (check (%tget snap3 'tape_in_place_patches) => 16)))
                            (for-each emmu-seq-release-all! qs))))
                      (emmu-seq-release-all! sm)
                      (emmu-seq-release-all! sc))))
                '(f32 f16)))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (batch-ctx-destroy! bc)
            (engine-destroy! eng-m) (engine-destroy! eng-c)
            (emmu-arena-destroy! arena) (model-destroy! model)))))

    (test-case "G8-3: GEP-3 16B/row GPU argmax+top2 parity across M=1..16, exact ties, masked & FP64 firewall guards"
      (if (fx= (metal-available) 0)
        (displayln "[G8-SKIP] Metal unavailable on host")
        (let* ((old-fl (metal-resident-roofline-mac-floor))
               (old-dt (metal-resident-weight-dtype))
               (vsz    1024)
               (model  (model-create 2 256 4 2 512 vsz 16 2))
               (arena  (emmu-arena-create 128 (model-kv-block-bytes model)))
               (eng-m  (engine-create "metal" model arena 32 128))
               (eng-c  (engine-create "cpu"   model arena 32 128))
               (bc     (batch-ctx-create model 16 128)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              (metal-resident-set-weight-dtype! 'f16)
              ;; 1. Bit-exact winner token & top-2 margin entropy parity across M in {1, 4, 7, 16}.
              (for-each
                (lambda (m-cur)
                  (let ((qs-d (let lp ((i 0) (a '())) (if (fx>= i m-cur) (reverse a) (lp (fx+ i 1) (cons (emmu-seq-create arena 16) a)))))
                        (qs-g (let lp ((i 0) (a '())) (if (fx>= i m-cur) (reverse a) (lp (fx+ i 1) (cons (emmu-seq-create arena 16) a)))))
                        (dtoks (make-s32vector m-cur 0))
                        (dents (make-s32vector m-cur 0)))
                    (unwind-protect
                      (begin
                        ;; Dense want-logits=1 reference on GPU.
                        (metal-resident-telemetry-reset!)
                        (batch-reset! bc)
                        (let lp ((i 0) (xs qs-d))
                          (when (pair? xs)
                            (batch-push-unmasked-ex! bc (car xs) 0 (fxmodulo (fx+ 11 (fx* i 23)) vsz) 1)
                            (lp (fx+ i 1) (cdr xs))))
                        (check (engine-batch-exec! eng-m bc 1 1) => m-cur)
                        (check (%tget (metal-resident-telemetry-snapshot) 'gpu_argmax_epilogues) => 0)
                        (let lp ((i 0))
                          (when (fx< i m-cur)
                            (s32vector-set! dtoks i (batch-result-token bc i))
                            (s32vector-set! dents i (batch-result-entropy-mbits bc i))
                            (lp (fx+ i 1))))
                        ;; Compact want-logits=0 GPU argmax+top2 epilogue (16B/row!).
                        (metal-resident-telemetry-reset!)
                        (batch-reset! bc)
                        (let lp ((i 0) (xs qs-g))
                          (when (pair? xs)
                            (batch-push-unmasked-ex! bc (car xs) 0 (fxmodulo (fx+ 11 (fx* i 23)) vsz) 0)
                            (lp (fx+ i 1) (cdr xs))))
                        (check (engine-batch-exec! eng-m bc 1 1) => m-cur)
                        (let ((snap (metal-resident-telemetry-snapshot)))
                          (check (%tget snap 'gpu_argmax_epilogues) => m-cur)
                          (check (%tget snap 'logit_readback_bytes_saved) => (fx* m-cur (fx- (fx* vsz 4) 16))))
                        (let lp ((i 0))
                          (when (fx< i m-cur)
                            (check (batch-result-token bc i) => (s32vector-ref dtoks i))
                            (check (batch-result-entropy-mbits bc i) => (s32vector-ref dents i))
                            (lp (fx+ i 1)))))
                      (for-each emmu-seq-release-all! qs-d)
                      (for-each emmu-seq-release-all! qs-g))))
                '(1 4 7 16))
              ;; 2. Exact first-place tie test: lower index wins AND entropy == 1000 mbits!
              (let* ((tie-m  (model-create 2 128 4 2 256 256 16 3))
                     (lmw    (model-prop tie-m 'lm-head #f))
                     (t-ar   (emmu-arena-create 32 (model-kv-block-bytes tie-m)))
                     (t-eng  (engine-create "metal" tie-m t-ar 8 32))
                     (t-cpu  (engine-create "cpu"   tie-m t-ar 8 32))
                     (t-bc   (batch-ctx-create tie-m 4 32))
                     (s-gm   (emmu-seq-create t-ar 8))
                     (s-gc   (emmu-seq-create t-ar 8)))
                (unwind-protect
                  (begin
                    (let zl ((k 0))
                      (when (fx< k (f32vector-length lmw)) (f32vector-set! lmw k 0.0) (zl (fx+ k 1))))
                    (let sl ((k 0))
                      (when (fx< k 128)
                        (f32vector-set! lmw (fx+ (fx* 17 128) k) 1.0)
                        (f32vector-set! lmw (fx+ (fx* 93 128) k) 1.0)
                        (sl (fx+ k 1))))
                    (metal-resident-set-weight-dtype! 'f32)
                    (metal-resident-telemetry-reset!)
                    (batch-reset! t-bc) (batch-push-unmasked-ex! t-bc s-gm 0 5 0)
                    (check (engine-batch-exec! t-eng t-bc 1 1) => 1)
                    (let ((gt (batch-result-token t-bc 0))
                          (ge (batch-result-entropy-mbits t-bc 0)))
                      (batch-reset! t-bc) (batch-push-unmasked-ex! t-bc s-gc 0 5 1)
                      (check (engine-batch-exec! t-cpu t-bc 1 1) => 1)
                      (check gt => (batch-result-token t-bc 0))
                      (check ge => 1000)
                      (check (%tget (metal-resident-telemetry-snapshot) 'gpu_argmax_epilogues) => 1)))
                  (emmu-seq-release-all! s-gm) (emmu-seq-release-all! s-gc)
                  (batch-ctx-destroy! t-bc) (engine-destroy! t-eng) (engine-destroy! t-cpu)
                  (emmu-arena-destroy! t-ar) (model-destroy! tie-m)))
              ;; 3. Masked-row guard & FP64 precision firewall guard block compact GPU epilogue cleanly.
              (let ((s-msk (emmu-seq-create arena 16))
                    (s-fw  (emmu-seq-create arena 16))
                    (s-fwc (emmu-seq-create arena 16)))
                (unwind-protect
                  (begin
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc) (batch-push-ex! bc s-msk 0 7 #b10100 0)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (let ((mt (batch-result-token bc 0)))
                      (check (or (fx= mt 2) (fx= mt 4)) => #t)
                      (check (%tget (metal-resident-telemetry-snapshot) 'gpu_argmax_epilogues) => 0))
                    (let ((mf (create-edvm-seq-manifold 16 2)))
                      (edvm-manifold-set-force-exact-precision! mf #t)
                      (attach-edvm-manifold! s-fw mf))
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc) (batch-push-unmasked-ex! bc s-fw 0 7 0)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (let ((fwt (batch-result-token bc 0))
                          (snap (metal-resident-telemetry-snapshot)))
                      (check (%tget snap 'firewall_cpu_skips) => 1)
                      (check (%tget snap 'gpu_argmax_epilogues) => 0)
                      (check (%tget snap 'tape_cache_hits) => 0)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc s-fwc 0 7 1)
                      (check (engine-batch-exec! eng-c bc 1 1) => 1)
                      (check fwt => (batch-result-token bc 0))))
                  (emmu-seq-release-all! s-msk) (emmu-seq-release-all! s-fw) (emmu-seq-release-all! s-fwc))))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (batch-ctx-destroy! bc)
            (engine-destroy! eng-m) (engine-destroy! eng-c)
            (emmu-arena-destroy! arena) (model-destroy! model)))))

    (test-case "G8-4: Live Apple Silicon wall-clock speedup & large-vocab 4096x readback savings benchmark"
      (if (fx= (metal-available) 0)
        (displayln "[G8-SKIP] Metal unavailable on host")
        (let ((old-fl (metal-resident-roofline-mac-floor))
              (old-dt (metal-resident-weight-dtype)))
          (unwind-protect
            (begin
              (metal-resident-set-roofline-mac-floor! 0)
              (for-each
                (lambda (cfg)
                  (let* ((tag  (car cfg)) (nl (cadr cfg)) (hdim (caddr cfg))
                         (ffnd (cadddr cfg)) (nh (list-ref cfg 4)) (nkv (list-ref cfg 5))
                         (vsz  (list-ref cfg 6))
                         (model (model-create nl hdim nh nkv ffnd vsz 16 7))
                         (arena (emmu-arena-create 128 (model-kv-block-bytes model)))
                         (eng-m (engine-create "metal" model arena 32 128))
                         (eng-c (engine-create "cpu"   model arena 32 128)))
                    (unwind-protect
                      (begin
                        (metal-resident-set-weight-dtype! 'f32)
                        (metal-resident-telemetry-reset!)
                        (let* ((dec-f32-dense (%run-decode-wall-ms eng-m model arena 6 1))
                               (dec-f32-gep   (%run-decode-wall-ms eng-m model arena 6 0))
                               (dec-cpu       (%run-decode-wall-ms eng-c model arena 6 1)))
                          (metal-resident-set-weight-dtype! 'f16)
                          (metal-resident-telemetry-reset!)
                          (let* ((dec-f16-dense (%run-decode-wall-ms eng-m model arena 6 1))
                                 (dec-f16-gep   (%run-decode-wall-ms eng-m model arena 6 0))
                                 (snap-gep      (metal-resident-telemetry-snapshot))
                                 (pre-f16       (%run-prefill-wall-ms eng-m model arena 16))
                                 (pre-cpu       (%run-prefill-wall-ms eng-c model arena 16)))
                            (displayln
                              (string-append
                                "[G8-BENCH] " tag
                                " dec_cpu=" (number->string (/ (round (* dec-cpu 100.0)) 100.0)) "ms"
                                " dec_f32_dense=" (number->string (/ (round (* dec-f32-dense 100.0)) 100.0)) "ms"
                                " dec_f32_gep=" (number->string (/ (round (* dec-f32-gep 100.0)) 100.0)) "ms"
                                " dec_f16_dense=" (number->string (/ (round (* dec-f16-dense 100.0)) 100.0)) "ms"
                                " dec_f16_gep=" (number->string (/ (round (* dec-f16-gep 100.0)) 100.0)) "ms"
                                " (" (number->string (/ (round (* (/ dec-cpu (max 0.01 dec-f16-gep)) 100.0)) 100.0)) "x)"
                                " pre_cpu=" (number->string (/ (round (* pre-cpu 100.0)) 100.0)) "ms"
                                " pre_f16=" (number->string (/ (round (* pre-f16 100.0)) 100.0)) "ms"
                                " (" (number->string (/ (round (* (/ pre-cpu (max 0.01 pre-f16)) 100.0)) 100.0)) "x)"
                                " tape_hits=" (number->string (%tget snap-gep 'tape_cache_hits))
                                " gep_rows=" (number->string (%tget snap-gep 'gpu_argmax_epilogues))
                                " saved_B=" (number->string (%tget snap-gep 'logit_readback_bytes_saved))))
                            (force-output)
                            (check (> (/ dec-cpu (max 0.01 dec-f16-gep)) (if (fx>= hdim 1024) 5.0 2.0)) => #t)
                            (check (> (/ pre-cpu (max 0.01 pre-f16)) (if (fx>= hdim 1024) 5.0 2.5)) => #t)
                            (check (>= (%tget snap-gep 'tape_cache_hits) 12) => #t)
                            (check (>= (%tget snap-gep 'gpu_argmax_epilogues) 7) => #t)
                            (check (>= (%tget snap-gep 'logit_readback_bytes_saved)
                                       (fx* 7 (fx- (fx* vsz 4) 16))) => #t))))
                      (engine-destroy! eng-m) (engine-destroy! eng-c)
                      (emmu-arena-destroy! arena) (model-destroy! model))))
                '(("L8-h1024-f2048-v4096"  8 1024 2048 16 4  4096)
                  ("L2-h2048-f4096-v4096"  2 2048 4096 16 4  4096)
                  ("L2-h512-f1024-v16384"  2  512 1024  8 4 16384))))
            (metal-resident-set-weight-dtype! old-dt)
            (metal-resident-set-roofline-mac-floor! old-fl)))))))
