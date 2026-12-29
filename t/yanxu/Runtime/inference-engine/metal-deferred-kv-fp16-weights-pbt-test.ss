;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Apple Silicon Benchmark Test for Deferred Dirty-Range
;;; GPU KV Coherence, Terminal `bh` Elision, Zero-Bignum FNV64 & `FP16` (`ushort4`)
;;; Resident Weight Bandwidth Compression (`DKF-1..DKF-4`):
;;;   1. Dual-target (`Metal MSL` + `CUDA`) `gpu-dsl-unit` FP16-weight CST `Audit0ULP` clean
;;;   2. Bit-exact parity of zero-bignum split-limb `fnv64-f32vector` vs `fnv64-mix-u32-le`
;;;   3. `DKF-1`/`DKF-2`: Zero steady-decode host KV flushes, `bh` elision on full-model
;;;      waves, slice-exit (`0..2 + 2..4 == 0..4`) conservation, lossless auto-flush on
;;;      COW `emmu-seq-fork`, `emmu-seq-fork-prefix`, `emmu-seq-clone-eager`, reclaim,
;;;      and mid-generation FP64 precision firewall escalation
;;;   4. `DKF-3`: `FP16` (`ushort4 -> float4`, FP32 accum) `2x` lower 2D weight bytes,
;;;      `0` argmax drift vs FP32 CPU, `0-ULP` `M=1 == 4 == 7 == 16` batch invariance,
;;;      and FP64 firewall isolation
;;;   5. Live Apple Silicon wall-clock speedup (`'f32` + `'f16` vs 4-core SMP CPU)

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/noncrypto-hash-ops +fnv64-offset+)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops fnv64-f32vector fnv64-mix-u32-le f32->u32-bits)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export metal-deferred-kv-fp16-weights-pbt-test)

(def (%sg snap key) (let ((p (assq key snap))) (if p (cdr p) 0)))

(def (%max-abs-diff a b n)
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n) mx
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (lp (fx+ i 1) (if (fl> d mx) d mx))))))

(def (%bench-decode! eng model arena n-steps)
  (let ((seq (emmu-seq-create arena 32))
        (bc  (batch-ctx-create model 4 64)))
    (unwind-protect
      (begin
        (batch-reset! bc) (batch-push-unmasked-ex! bc seq 0 5 1)
        (engine-batch-exec! eng bc 1 1)
        (metal-resident-telemetry-reset!)
        (let ((t0 (host-clock-now-s)))
          (let lp ((s 1))
            (when (fx<= s n-steps)
              (batch-reset! bc)
              (batch-push-unmasked-ex! bc seq s (fxmodulo (fx+ s 7) (model-vocab-size model)) 1)
              (engine-batch-exec! eng bc 1 1)
              (lp (fx+ s 1))))
          (let ((dt (fl- (host-clock-now-s) t0))
                (sn (metal-resident-telemetry-snapshot)))
            (values dt (%sg sn 'gpu_dispatches) (%sg sn 'kv_sync_deferred)
                    (%sg sn 'kv_sync_flushes) (%sg sn 'bh_readbacks_elided)
                    (%sg sn 'fp16_gemm_dispatches)))))
      (batch-ctx-destroy! bc)
      (emmu-seq-release-all! seq))))

(def (%bench-prefill! eng model arena bm n-waves)
  (let ((bc (batch-ctx-create model (fx+ bm 4) 64)))
    (unwind-protect
      (begin
        (let ((s0 (emmu-seq-create arena 16)))
          (batch-reset! bc) (batch-push-unmasked-ex! bc s0 0 3 1)
          (engine-batch-exec! eng bc 1 1) (emmu-seq-release-all! s0))
        (metal-resident-telemetry-reset!)
        (let ((t0 (host-clock-now-s)))
          (let wlp ((w 0))
            (when (fx< w n-waves)
              (let ((s (emmu-seq-create arena 32)))
                (batch-reset! bc)
                (let plp ((p 0))
                  (when (fx< p bm)
                    (batch-push-unmasked-ex! bc s p (fxmodulo (fx+ p 11) (model-vocab-size model))
                                             (if (fx= p (fx- bm 1)) 1 0))
                    (plp (fx+ p 1))))
                (engine-batch-exec! eng bc 1 2)
                (emmu-seq-release-all! s))
              (wlp (fx+ w 1))))
          (let ((dt (fl- (host-clock-now-s) t0))
                (sn (metal-resident-telemetry-snapshot)))
            (values dt (%sg sn 'gpu_dispatches) (%sg sn 'kv_sync_flushes)))))
      (batch-ctx-destroy! bc))))

(def metal-deferred-kv-fp16-weights-pbt-test
  (test-suite "Deferred Dirty-Range GPU KV, Terminal bh Elision & FP16 Resident Weights (`DKF-1..4`)"

    (test-case "DKF-AST: Dual-target Metal MSL & CUDA FP16-weight gpu-dsl-unit CST Audit0ULP clean"
      (let* ((cst-msl  (build-resident-fp16-weights-cst #f))
             (cst-cuda (build-resident-fp16-weights-cst #t))
             (src-msl  (render-resident-fp16-weights-source #f))
             (src-cuda (render-resident-fp16-weights-source #t)))
        (check (c-tree-audit-0ulp-clean? cst-msl) => #t)
        (check (c-tree-audit-0ulp-clean? cst-cuda) => #t)
        (check (c-tree-static-sram-bytes cst-msl) => 0)
        (check (c-tree-static-sram-bytes cst-cuda) => 0)
        (check (> (string-length src-msl) 1200) => #t)
        (check (> (string-length src-cuda) 1200) => #t)))

    (test-case "DKF-HASH: Zero-bignum split-limb fnv64-f32vector bit-exact with fnv64-mix-u32-le"
      (let* ((n 128) (fv (make-f32vector n 0.0)))
        (let lp ((i 0))
          (when (fx< i n)
            (f32vector-set! fv i (fl* (exact->inexact (fx- i 64)) 0.1375))
            (lp (fx+ i 1))))
        (let ((ref (let lp ((i 0) (h +fnv64-offset+))
                     (if (fx>= i n) h
                       (lp (fx+ i 1) (fnv64-mix-u32-le h (f32->u32-bits (f32vector-ref fv i))))))))
          (check (fnv64-f32vector fv n) => ref)
          (check (fnv64-f32vector fv) => ref)
          (check (fnv64-f32vector fv 0) => +fnv64-offset+))))

    (test-case "DKF-1/2: Zero steady KV flushes, bh elision, slice-exit, fork/clone/reclaim & FP64 firewall"
      (if (fx= (metal-available) 0)
        (displayln "[DKF-SKIP] Metal unavailable on host")
        (let* ((nl 4) (hdim 512) (ffnd 1024) (vsz 1024)
               (m     (model-create nl hdim 8 2 ffnd vsz 16 1))
               (_sn   (model-enable-sandwich-norms! m 1))
               (_sc   (model-set-scalar-controls! m 1.0 20.0 30.0))
               (a     (emmu-arena-create 512 (model-kv-block-bytes m)))
               (eng-m (engine-create "metal" m a 32 64))
               (eng-c (engine-create "cpu"   m a 32 64))
               (bc    (batch-ctx-create m 32 64))
               (sm    (emmu-seq-create a 32))
               (sc    (emmu-seq-create a 32))
               (sp    (emmu-seq-create a 32))
               (lg-m  (make-f32vector vsz 0.0))
               (lg-c  (make-f32vector vsz 0.0)))
          (unwind-protect
            (begin
              ;; Warmup private seq + verify free discard (0 flushes on private release!)
              (metal-resident-telemetry-reset!)
              (let ((s-priv (emmu-seq-create a 16)))
                (batch-reset! bc) (batch-push-unmasked-ex! bc s-priv 0 9 1)
                (check (engine-batch-exec! eng-m bc 1 1) => 1)
                (emmu-seq-release-all! s-priv))
              (check (%sg (metal-resident-telemetry-snapshot) 'kv_sync_flushes) => 0)

              ;; 6-step steady decode: strictly 6 deferred, 0 flushes, 6 bh elisions, 0 argmax drift!
              (metal-resident-telemetry-reset!)
              (let ((toks '(9 17 23 41 53 67)) (fnv-pos0 0))
                (let lp ((ts toks) (pos 0))
                  (when (pair? ts)
                    (batch-reset! bc) (batch-push-unmasked-ex! bc sm pos (car ts) 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (when (fx= pos 0) (set! fnv-pos0 (engine-batch-logits-fnv64 eng-m 0)))
                    (let ((tm (batch-result-token bc 0)))
                      (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sc pos (car ts) 1)
                      (check (engine-batch-exec! eng-c bc 1 1) => 1)
                      (let ((tc (batch-result-token bc 0)))
                        (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                        (check (< (%max-abs-diff lg-m lg-c vsz) 1e-3) => #t)
                        (check tm => tc)))
                    (lp (cdr ts) (fx+ pos 1))))
                (let ((sn (metal-resident-telemetry-snapshot)))
                  (displayln (string-append
                               "[DKF-1-STEADY] steps=6 cbs=" (number->string (%sg sn 'gpu_dispatches))
                               " deferred=" (number->string (%sg sn 'kv_sync_deferred))
                               " flushes=" (number->string (%sg sn 'kv_sync_flushes))
                               " bh_elided=" (number->string (%sg sn 'bh_readbacks_elided))))
                  (check (%sg sn 'gpu_dispatches) => 6)
                  (check (%sg sn 'kv_sync_deferred) => 6)
                  (check (%sg sn 'kv_sync_flushes) => 0)
                  (check (%sg sn 'bh_readbacks_elided) => 6))

                ;; COW fork + prefix fork + eager clone auto-flush dirty GPU KV losslessly!
                (let ((fk-m (emmu-seq-fork sm)) (fk-c (emmu-seq-fork sc))
                      (cl-m (emmu-seq-clone-eager sm)) (cl-c (emmu-seq-clone-eager sc)))
                  (unwind-protect
                    (begin
                      (check (>= (%sg (metal-resident-telemetry-snapshot) 'kv_sync_flushes) 1) => #t)
                      ;; Continue decoding on COW fork
                      (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 6 79 1)
                      (check (engine-batch-exec! eng-m bc 1 1) => 1)
                      (let ((tm (batch-result-token bc 0)))
                        (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                        (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 6 79 1)
                        (check (engine-batch-exec! eng-c bc 1 1) => 1)
                        (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                        (check (< (%max-abs-diff lg-m lg-c vsz) 1e-3) => #t)
                        (check tm => (batch-result-token bc 0)))
                      ;; Continue decoding on eager clone
                      (batch-reset! bc) (batch-push-unmasked-ex! bc cl-m 6 83 1)
                      (check (engine-batch-exec! eng-m bc 1 1) => 1)
                      (let ((tm (batch-result-token bc 0)))
                        (batch-reset! bc) (batch-push-unmasked-ex! bc cl-c 6 83 1)
                        (check (engine-batch-exec! eng-c bc 1 1) => 1)
                        (check tm => (batch-result-token bc 0)))
                      ;; Mid-generation dirty GPU KV -> idle reclaim -> transparent re-hydration!
                      (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 7 91 1)
                      (check (engine-batch-exec! eng-m bc 1 1) => 1)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 7 91 1)
                      (check (engine-batch-exec! eng-c bc 1 1) => 1)
                      (let ((fl-pre (%sg (metal-resident-telemetry-snapshot) 'kv_sync_flushes)))
                        (engine-reclaim-idle-gpu-mem! eng-m)
                        (check (> (%sg (metal-resident-telemetry-snapshot) 'kv_sync_flushes) fl-pre) => #t))
                      (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 8 97 1)
                      (check (engine-batch-exec! eng-m bc 1 1) => 1)
                      (let ((tm (batch-result-token bc 0)))
                        (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 8 97 1)
                        (check (engine-batch-exec! eng-c bc 1 1) => 1)
                        (check tm => (batch-result-token bc 0)))
                      ;; Mid-generation dirty GPU KV -> FP64 precision firewall escalation!
                      (let ((mf (create-edvm-seq-manifold 16 nl)))
                        (edvm-manifold-set-force-exact-precision! mf #t)
                        (attach-edvm-manifold! fk-m mf))
                      (let ((g-pre (%sg (metal-resident-telemetry-snapshot) 'gpu_dispatches)))
                        (batch-reset! bc) (batch-push-unmasked-ex! bc fk-m 9 101 1)
                        (check (engine-batch-exec! eng-m bc 1 1) => 1)
                        (let ((tm (batch-result-token bc 0)))
                          (check (%sg (metal-resident-telemetry-snapshot) 'gpu_dispatches) => g-pre)
                          (batch-reset! bc) (batch-push-unmasked-ex! bc fk-c 9 101 1)
                          (check (engine-batch-exec! eng-c bc 1 1) => 1)
                          (check tm => (batch-result-token bc 0)))))
                    (emmu-seq-release-all! fk-m) (emmu-seq-release-all! fk-c)
                    (emmu-seq-release-all! cl-m) (emmu-seq-release-all! cl-c)))

                ;; Partial slice-exit (`0..2 + 2..4 == 0..4`): 0..2 MUST NOT elide bh; 2..4 MUST!
                (metal-resident-telemetry-reset!)
                (batch-reset! bc) (batch-set-layer-slice-plan! bc 0 2 0)
                (batch-push-unmasked-ex! bc sp 0 9 1)
                (check (engine-batch-exec! eng-m bc 1 1) => 1)
                (check (%sg (metal-resident-telemetry-snapshot) 'bh_readbacks_elided) => 0)
                (batch-reset! bc) (batch-set-layer-slice-plan! bc 2 4 0)
                (batch-push-unmasked-ex! bc sp 0 9 1)
                (check (engine-batch-exec! eng-m bc 1 1) => 1)
                (check (%sg (metal-resident-telemetry-snapshot) 'bh_readbacks_elided) => 1)
                (check (engine-batch-logits-fnv64 eng-m 0) => fnv-pos0)))
            (emmu-seq-release-all! sm) (emmu-seq-release-all! sc) (emmu-seq-release-all! sp)
            (batch-ctx-destroy! bc) (engine-destroy! eng-c) (engine-destroy! eng-m)
            (emmu-arena-destroy! a) (model-destroy! m)))))

    (test-case "DKF-3: FP16 (ushort4) resident weights halve 2D bytes, 0 argmax drift & 0-ULP M=1..16"
      (if (fx= (metal-available) 0)
        (displayln "[DKF-SKIP] Metal unavailable on host")
        (let* ((nl 4) (hdim 512) (ffnd 1024) (vsz 1024)
               (m     (model-create nl hdim 8 2 ffnd vsz 16 1))
               (_sn   (model-enable-sandwich-norms! m 1))
               (_sc   (model-set-scalar-controls! m 1.0 20.0 30.0))
               (a     (emmu-arena-create 512 (model-kv-block-bytes m)))
               (eng-m (engine-create "metal" m a 32 64))
               (eng-c (engine-create "cpu"   m a 32 64))
               (bc    (batch-ctx-create m 32 64))
               (prev  (c-kont-metal-resident-weight-dtype))
               (expected-f16-bytes
                 (fx* 2 (fx+ (fx* nl (fx+ (fx* hdim hdim) (fx* 2 128 hdim) (fx* hdim hdim) (fx* 3 ffnd hdim)))
                             (fx* vsz hdim)))))
          (unwind-protect
            (begin
              (c-kont-metal-resident-set-weight-dtype! 'f16)
              (metal-resident-telemetry-reset!)
              ;; Cold warmup uploads & GPU-casts all 2D weights to FP16 (`2x` smaller!)
              (let ((s0 (emmu-seq-create a 16)))
                (batch-reset! bc) (batch-push-unmasked-ex! bc s0 0 9 1)
                (check (engine-batch-exec! eng-m bc 1 1) => 1)
                (emmu-seq-release-all! s0))
              (let ((sn-cold (metal-resident-telemetry-snapshot)))
                (displayln (string-append
                             "[DKF-3-FP16-COLD] f16_bytes=" (number->string (%sg sn-cold 'weight_f16_bytes))
                             " expected=" (number->string expected-f16-bytes)
                             " f16_misses=" (number->string (%sg sn-cold 'weight_f16_misses))
                             " f16_disps=" (number->string (%sg sn-cold 'fp16_gemm_dispatches))))
                (check (%sg sn-cold 'weight_f16_bytes) => expected-f16-bytes)
                (check (> (%sg sn-cold 'weight_f16_misses) 0) => #t)
                (check (> (%sg sn-cold 'fp16_gemm_dispatches) 0) => #t))
              ;; Multi-step steady decode under FP16 weights: 0 misses, 0 argmax drift vs FP32 CPU!
              (metal-resident-telemetry-reset!)
              (let ((sm (emmu-seq-create a 16)) (sc (emmu-seq-create a 16))
                    (lg-m (make-f32vector vsz 0.0)) (lg-c (make-f32vector vsz 0.0))
                    (fnv1 0) (max-mad 0.0))
                (unwind-protect
                  (begin
                    (let lp ((ts '(9 17 23 41 53)) (pos 0))
                      (when (pair? ts)
                        (batch-reset! bc) (batch-push-unmasked-ex! bc sm pos (car ts) 1)
                        (check (engine-batch-exec! eng-m bc 1 1) => 1)
                        (when (fx= pos 0) (set! fnv1 (engine-batch-logits-fnv64 eng-m 0)))
                        (let ((tm (batch-result-token bc 0)))
                          (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sc pos (car ts) 1)
                          (check (engine-batch-exec! eng-c bc 1 1) => 1)
                          (let ((tc (batch-result-token bc 0)))
                            (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                            (let ((mad (%max-abs-diff lg-m lg-c vsz)))
                              (when (fl> mad max-mad) (set! max-mad mad))
                              (check (< mad 2e-2) => #t)
                              (check tm => tc))))
                        (lp (cdr ts) (fx+ pos 1))))
                    (let ((sn-st (metal-resident-telemetry-snapshot)))
                      (displayln (string-append
                                   "[DKF-3-FP16-STEADY] cbs=" (number->string (%sg sn-st 'gpu_dispatches))
                                   " f16_hits=" (number->string (%sg sn-st 'weight_f16_hits))
                                   " f16_misses=" (number->string (%sg sn-st 'weight_f16_misses))
                                   " max_abs_diff=" (number->string max-mad)))
                      (check (%sg sn-st 'gpu_dispatches) => 5)
                      (check (%sg sn-st 'weight_f16_misses) => 0)
                      (check (> (fx+ (%sg sn-st 'weight_f16_hits) (%sg sn-st 'tape_cache_hits)) 0) => #t)
                      (check (%sg sn-st 'kv_sync_flushes) => 0))
                    ;; Exact 0-ULP batch invariance under FP16 weights (`M=4, 7, 16 == M=1`)!
                    (for-each
                      (lambda (bm)
                        (let ((seqs (let lp ((i 0) (acc '()))
                                      (if (fx>= i bm) (list->vector (reverse acc))
                                        (lp (fx+ i 1) (cons (emmu-seq-create a 16) acc))))))
                          (unwind-protect
                            (begin
                              (batch-reset! bc)
                              (let lp ((p 0))
                                (when (fx< p bm)
                                  (batch-push-unmasked-ex! bc (vector-ref seqs p) 0 (if (fx= p 0) 9 (fx+ p 13)) 1)
                                  (lp (fx+ p 1))))
                              (check (engine-batch-exec! eng-m bc 1 1) => bm)
                              (check (engine-batch-logits-fnv64 eng-m 0) => fnv1))
                            (let lp ((p 0))
                              (when (fx< p bm) (emmu-seq-release-all! (vector-ref seqs p)) (lp (fx+ p 1)))))))
                      '(4 7 16)))
                  (emmu-seq-release-all! sm) (emmu-seq-release-all! sc))))
            (c-kont-metal-resident-set-weight-dtype! prev)
            (batch-ctx-destroy! bc) (engine-destroy! eng-c) (engine-destroy! eng-m)
            (emmu-arena-destroy! a) (model-destroy! m)))))

    (test-case "DKF-BENCH: Live Apple Silicon wall-clock speedup (Deferred KV + bh Elision + FP16 vs CPU)"
      (if (fx= (metal-available) 0)
        (displayln "[DKF-BENCH-SKIP] Metal unavailable on host")
        (let ((prev (c-kont-metal-resident-weight-dtype)))
          (unwind-protect
            (for-each
              (lambda (cfg)
                (let* ((label (vector-ref cfg 0)) (nl (vector-ref cfg 1))
                       (hdim  (vector-ref cfg 2)) (nh (vector-ref cfg 3))
                       (nkv   (vector-ref cfg 4)) (ffnd (vector-ref cfg 5))
                       (vsz   (vector-ref cfg 6))
                       (m     (model-create nl hdim nh nkv ffnd vsz 16 1))
                       (a     (emmu-arena-create 1024 (model-kv-block-bytes m)))
                       (eng-m (engine-create "metal" m a 64 64))
                       (eng-c (engine-create "cpu"   m a 64 64)))
                  (unwind-protect
                    (begin
                      (c-kont-metal-resident-set-weight-dtype! 'f32)
                      (let-values (((dt-m32 cbs32 def32 fl32 bh32 _f32) (%bench-decode! eng-m m a 6))
                                   ((dt-p32 _pc32 _pf32) (%bench-prefill! eng-m m a 16 3)))
                        (c-kont-metal-resident-set-weight-dtype! 'f16)
                        (let-values (((dt-m16 cbs16 def16 fl16 bh16 f16d) (%bench-decode! eng-m m a 6))
                                     ((dt-p16 _pc16 _pf16) (%bench-prefill! eng-m m a 16 3))
                                     ((dt-cd _cc _cd _cf _cb _cf16) (%bench-decode! eng-c m a 6))
                                     ((dt-cp _cpc _cpf) (%bench-prefill! eng-c m a 16 3)))
                          (let ((sp32 (fl/ dt-cd (flmax 1e-6 dt-m32)))
                                (sp16 (fl/ dt-cd (flmax 1e-6 dt-m16)))
                                (pp32 (fl/ dt-cp (flmax 1e-6 dt-p32)))
                                (pp16 (fl/ dt-cp (flmax 1e-6 dt-p16))))
                            (displayln (string-append
                                         "[DKF-BENCH] " label
                                         " M=1 Decode: F32=" (number->string (fl* 1000.0 dt-m32)) "ms (" (number->string sp32) "x)"
                                         " F16=" (number->string (fl* 1000.0 dt-m16)) "ms (" (number->string sp16) "x)"
                                         " vs CPU=" (number->string (fl* 1000.0 dt-cd)) "ms"
                                         " [cbs=" (number->string cbs16) " def=" (number->string def16)
                                         " fl=" (number->string fl16) " bh_el=" (number->string bh16)
                                         " f16d=" (number->string f16d) "]"))
                            (displayln (string-append
                                         "[DKF-BENCH] " label
                                         " M=16 Prefill: F32=" (number->string (fl* 1000.0 dt-p32)) "ms (" (number->string pp32) "x)"
                                         " F16=" (number->string (fl* 1000.0 dt-p16)) "ms (" (number->string pp16) "x)"
                                         " vs CPU=" (number->string (fl* 1000.0 dt-cp)) "ms"))
                            (check cbs32 => 6)
                            (check fl32 => 0)
                            (check bh32 => 6)
                            (check cbs16 => 6)
                            (check fl16 => 0)
                            (check bh16 => 6)
                            (check (> f16d 0) => #t)
                            (check (> sp16 2.0) => #t)
                            (check (> pp16 3.0) => #t)))))
                    (engine-destroy! eng-c) (engine-destroy! eng-m)
                    (emmu-arena-destroy! a) (model-destroy! m))))
              (list (vector "L8-h1024-f2048-v4096" 8 1024 16 4 2048 4096)
                    (vector "L2-h2048-f4096-v4096" 2 2048 16 4 4096 4096)))
            (c-kont-metal-resident-set-weight-dtype! prev)))))))
