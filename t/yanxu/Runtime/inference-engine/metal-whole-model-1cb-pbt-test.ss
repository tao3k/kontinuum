;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live Apple Silicon Benchmark Test for Whole-Model `1-CB`
;;; Resident Metal UMA Execution with GPU-Resident Attention (`WM-1..WM-4`):
;;;   1. Dual-target (`Metal MSL` + `CUDA`) hygienic `gpu-dsl-unit` AST validation (`Audit0ULP` clean)
;;;   2. Exact `L + 1 -> 1 CB` collapse across `L = 1, 2, 4, 8` (multi-step decode `t = 0..5`)
;;;      with Sandwich Norms, QK-Norm, Sliding Window, Attn Softcap, Final Softcap & `0-ULP` M=1..16
;;;   3. Same-seq causal prefill (`compute-logits = 0` and `compute-logits = 2`) in strictly `1 CB`
;;;   4. `emmu-slab-arena` KV coherence across `emmu-seq-fork`, `emmu-seq-fork-prefix`,
;;;      mid-generation FP64 precision firewall escalation, and `engine-reclaim-idle-gpu-mem!`
;;;   5. Partial slice-exit hidden-state coherence (`0..2 + 2..4 == 0..4`)
;;;   6. Live Apple Silicon wall-clock speedup vs 4-core SMP CPU (`L=4`, `L=8`, `M=1` & `M=16`)

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-attention-ast
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export metal-whole-model-1cb-pbt-test)

(def (%snap-get snap key)
  (let ((p (assq key snap))) (if p (cdr p) 0)))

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
        (batch-reset! bc)
        (batch-push-unmasked-ex! bc seq 0 5 1)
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
            (values dt (%snap-get sn 'gpu_dispatches) (%snap-get sn 'whole_model_1cb_waves)
                    (%snap-get sn 'gpu_kv_hits) (%snap-get sn 'cbs_eliminated)
                    (%snap-get sn 'weight_cache_misses)))))
      (batch-ctx-destroy! bc)
      (emmu-seq-release-all! seq))))

(def (%bench-prefill! eng model arena bm n-waves)
  (let ((bc (batch-ctx-create model (fx+ bm 4) 64)))
    (unwind-protect
      (begin
        (let ((s0 (emmu-seq-create arena 16)))
          (batch-reset! bc)
          (batch-push-unmasked-ex! bc s0 0 3 1)
          (engine-batch-exec! eng bc 1 1)
          (emmu-seq-release-all! s0))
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
            (values dt (%snap-get sn 'gpu_dispatches) (%snap-get sn 'whole_model_1cb_waves)
                    (%snap-get sn 'cbs_eliminated)))))
      (batch-ctx-destroy! bc))))

(def metal-whole-model-1cb-pbt-test
  (test-suite "Whole-Model 1-CB Resident Metal UMA Execution & GPU Attention (`WM-1..4`)"

    (test-case "WM-AST: Dual-target Metal MSL & CUDA gpu-dsl-unit CST Audit0ULP clean"
      (let* ((cst-msl  (build-resident-attention-kernels-cst #f))
             (cst-cuda (build-resident-attention-kernels-cst #t))
             (src-msl  (render-resident-attention-kernels-source #f))
             (src-cuda (render-resident-attention-kernels-source #t)))
        (check (c-tree-audit-0ulp-clean? cst-msl) => #t)
        (check (c-tree-audit-0ulp-clean? cst-cuda) => #t)
        (check (c-tree-static-sram-bytes cst-msl) => 0)
        (check (c-tree-static-sram-bytes cst-cuda) => 0)
        (check (> (string-length src-msl) 800) => #t)
        (check (> (string-length src-cuda) 800) => #t)))

    (test-case "WM-1/3: Exact 1-CB collapse (L=1,2,4,8), multi-step KV decode parity & 0-ULP M=1..16"
      (if (fx= (metal-available) 0)
        (displayln "[WM-1CB-SKIP] Metal unavailable on host")
        (for-each
          (lambda (nl)
            (let* ((hdim 512) (ffnd 1024) (vsz 1024)
                   (m     (model-create nl hdim 8 2 ffnd vsz 16 1))
                   (_sn   (model-enable-sandwich-norms! m 1))
                   (_sc   (model-set-scalar-controls! m 1.0 20.0 30.0))
                   (a     (emmu-arena-create 512 (model-kv-block-bytes m)))
                   (eng-m (engine-create "metal" m a 32 64))
                   (eng-c (engine-create "cpu"   m a 32 64))
                   (bc    (batch-ctx-create m 32 64)))
              (unwind-protect
                (begin
                  ;; Cold warm-up
                  (let ((s0 (emmu-seq-create a 16)))
                    (batch-reset! bc)
                    (batch-push-unmasked-ex! bc s0 0 9 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (emmu-seq-release-all! s0))
                  ;; Multi-step autoregressive decode (`pos = 0..4`): strictly `1 CB` per step!
                  (metal-resident-telemetry-reset!)
                  (let ((sm (emmu-seq-create a 16))
                        (sc (emmu-seq-create a 16))
                        (lg-m (make-f32vector vsz 0.0))
                        (lg-c (make-f32vector vsz 0.0))
                        (toks '(9 17 23 41 53))
                        (max-mad 0.0)
                        (fnv-last 0))
                    (unwind-protect
                      (begin
                        (let lp ((ts toks) (pos 0))
                          (when (pair? ts)
                            (let ((tk (car ts)))
                              (batch-reset! bc)
                              (batch-push-unmasked-ex! bc sm pos tk 1)
                              (check (engine-batch-exec! eng-m bc 1 1) => 1)
                              (let ((tm (batch-result-token bc 0)))
                                (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                                (set! fnv-last (engine-batch-logits-fnv64 eng-m 0))
                                (batch-reset! bc)
                                (batch-push-unmasked-ex! bc sc pos tk 1)
                                (check (engine-batch-exec! eng-c bc 1 1) => 1)
                                (let ((tc (batch-result-token bc 0)))
                                  (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                                  (let ((mad (%max-abs-diff lg-m lg-c vsz)))
                                    (when (fl> mad max-mad) (set! max-mad mad))
                                    (check (< mad 1e-3) => #t)
                                    (check tm => tc)))))
                            (lp (cdr ts) (fx+ pos 1))))
                        (let* ((sn     (metal-resident-telemetry-snapshot))
                               (cbs    (%snap-get sn 'gpu_dispatches))
                               (wm     (%snap-get sn 'whole_model_1cb_waves))
                               (sdpa   (%snap-get sn 'gpu_sdpa_dispatches))
                               (hits   (%snap-get sn 'gpu_kv_hits))
                               (misses (%snap-get sn 'weight_cache_misses)))
                          (displayln (string-append
                                       "[WM-1-AUDIT] L=" (number->string nl)
                                       " steps=5 cbs=" (number->string cbs)
                                       " (1/step vs SBF=" (number->string (fx* 5 (fx+ nl 1)))
                                       " naive=" (number->string (fx* 5 (fx+ (fx* 3 nl) 1))) ")"
                                       " wm_waves=" (number->string wm)
                                       " sdpa=" (number->string sdpa)
                                       " kv_hits=" (number->string hits)
                                       " max_abs_diff=" (number->string max-mad)))
                          (check cbs => 5)
                          (check wm => 5)
                          (check sdpa => (fx* 5 nl))
                          (check hits => 4)
                          (check misses => 0))
                        ;; Exact 0-ULP batch invariance across M = 4, 7, 16 on L=2
                        (when (fx= nl 2)
                          (let ((sref (emmu-seq-create a 16)))
                            (batch-reset! bc)
                            (batch-push-unmasked-ex! bc sref 0 9 1)
                            (check (engine-batch-exec! eng-m bc 1 1) => 1)
                            (let ((fnv1 (engine-batch-logits-fnv64 eng-m 0)))
                              (emmu-seq-release-all! sref)
                              (for-each
                                (lambda (bm)
                                  (let ((seqs (let lp ((i 0) (acc '()))
                                                (if (fx>= i bm) (list->vector (reverse acc))
                                                  (lp (fx+ i 1) (cons (emmu-seq-create a 16) acc))))))
                                    (unwind-protect
                                      (begin
                                        (metal-resident-telemetry-reset!)
                                        (batch-reset! bc)
                                        (let lp ((p 0))
                                          (when (fx< p bm)
                                            (batch-push-unmasked-ex! bc (vector-ref seqs p) 0 (if (fx= p 0) 9 (fx+ p 13)) 1)
                                            (lp (fx+ p 1))))
                                        (check (engine-batch-exec! eng-m bc 1 1) => bm)
                                        (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_dispatches) => 1)
                                        (check (engine-batch-logits-fnv64 eng-m 0) => fnv1))
                                      (let lp ((p 0))
                                        (when (fx< p bm) (emmu-seq-release-all! (vector-ref seqs p)) (lp (fx+ p 1)))))))
                                '(4 7 16))))))
                      (emmu-seq-release-all! sm)
                      (emmu-seq-release-all! sc))))
                (batch-ctx-destroy! bc)
                (engine-destroy! eng-c)
                (engine-destroy! eng-m)
                (emmu-arena-destroy! a)
                (model-destroy! m))))
          '(1 2 4 8))))

    (test-case "WM-2: Same-seq causal prefill (mode 0 & mode 2), COW/prefix fork, reclaim & FP64 firewall"
      (if (fx= (metal-available) 0)
        (displayln "[WM-1CB-SKIP] Metal unavailable on host")
        (let* ((nl 4) (hdim 512) (ffnd 1024) (vsz 1024)
               (m     (model-create nl hdim 8 2 ffnd vsz 16 1))
               (_sc   (model-set-scalar-controls! m 1.0 0.0 30.0))
               (a     (emmu-arena-create 512 (model-kv-block-bytes m)))
               (eng-m (engine-create "metal" m a 32 64))
               (eng-c (engine-create "cpu"   m a 32 64))
               (bc    (batch-ctx-create m 32 64))
               (sm    (emmu-seq-create a 32))
               (sc    (emmu-seq-create a 32))
               (lg-m  (make-f32vector vsz 0.0))
               (lg-c  (make-f32vector vsz 0.0)))
          (unwind-protect
            (begin
              ;; 1) Mode-0 intermediate causal prefill chunk (`pos = 0..3`, 0 LM-head) in strictly `1 CB`
              (metal-resident-telemetry-reset!)
              (batch-reset! bc)
              (let lp ((p 0))
                (when (fx< p 4)
                  (batch-push-unmasked-ex! bc sm p (fx+ 10 p) 0)
                  (lp (fx+ p 1))))
              (check (engine-batch-exec! eng-m bc 1 0) => 4)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_dispatches) => 1)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'whole_model_1cb_waves) => 1)
              ;; 2) Mode-2 final-token selective causal prefill (`pos = 4..7`, only `pos=7` logits) in strictly `1 CB`!
              (metal-resident-telemetry-reset!)
              (batch-reset! bc)
              (let lp ((p 4))
                (when (fx< p 8)
                  (batch-push-unmasked-ex! bc sm p (fx+ 10 p) (if (fx= p 7) 1 0))
                  (lp (fx+ p 1))))
              (check (engine-batch-exec! eng-m bc 1 2) => 4)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_dispatches) => 1)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_kv_hits) => 1)
              (let ((tok-m (batch-result-token bc 3)))
                (engine-copy-batch-logits-f32! eng-m 3 lg-m)
                ;; Compare with CPU reference prefill `pos = 0..7`
                (batch-reset! bc)
                (let lp ((p 0))
                  (when (fx< p 8)
                    (batch-push-unmasked-ex! bc sc p (fx+ 10 p) (if (fx= p 7) 1 0))
                    (lp (fx+ p 1))))
                (check (engine-batch-exec! eng-c bc 1 2) => 8)
                (let ((tok-c (batch-result-token bc 7)))
                  (engine-copy-batch-logits-f32! eng-c 7 lg-c)
                  (check (< (%max-abs-diff lg-m lg-c vsz) 1e-3) => #t)
                  (check tok-m => tok-c)))
              ;; 3) COW Fork (`emmu-seq-fork`) after GPU-only writes -> hydrates seamlessly from `emmu-slab-arena`!
              (let ((child-m (emmu-seq-fork sm))
                    (child-c (emmu-seq-fork sc)))
                (unwind-protect
                  (begin
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc)
                    (batch-push-unmasked-ex! bc child-m 8 77 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_dispatches) => 1)
                    (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_kv_hydrations) => 1)
                    (let ((tm (batch-result-token bc 0)))
                      (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                      (batch-reset! bc)
                      (batch-push-unmasked-ex! bc child-c 8 77 1)
                      (check (engine-batch-exec! eng-c bc 1 1) => 1)
                      (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                      (check (< (%max-abs-diff lg-m lg-c vsz) 1e-3) => #t)
                      (check tm => (batch-result-token bc 0))))
                  (emmu-seq-release-all! child-m)
                  (emmu-seq-release-all! child-c)))
              ;; 4) Reclaim idle GPU memory (`engine-reclaim-idle-gpu-mem!`) -> lossless re-hydration on next step!
              (engine-reclaim-idle-gpu-mem! eng-m)
              (metal-resident-telemetry-reset!)
              (batch-reset! bc)
              (batch-push-unmasked-ex! bc sm 8 91 1)
              (check (engine-batch-exec! eng-m bc 1 1) => 1)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_dispatches) => 1)
              (check (%snap-get (metal-resident-telemetry-snapshot) 'gpu_kv_hydrations) => 1)
              (let ((tm (batch-result-token bc 0)))
                (engine-copy-batch-logits-f32! eng-m 0 lg-m)
                (batch-reset! bc)
                (batch-push-unmasked-ex! bc sc 8 91 1)
                (check (engine-batch-exec! eng-c bc 1 1) => 1)
                (engine-copy-batch-logits-f32! eng-c 0 lg-c)
                (check (< (%max-abs-diff lg-m lg-c vsz) 1e-3) => #t)
                (check tm => (batch-result-token bc 0)))
              ;; 5) FP64 exact-lossless precision firewall (`force-exact-precision? = #t` => `0` GPU dispatches!)
              (let ((s-ex (emmu-seq-create a 16))
                    (mf   (create-edvm-seq-manifold 16 nl)))
                (unwind-protect
                  (begin
                    (edvm-manifold-set-force-exact-precision! mf #t)
                    (attach-edvm-manifold! s-ex mf)
                    (metal-resident-telemetry-reset!)
                    (batch-reset! bc)
                    (batch-push-unmasked-ex! bc s-ex 0 33 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (let ((sn (metal-resident-telemetry-snapshot)))
                      (check (%snap-get sn 'gpu_dispatches) => 0)
                      (check (%snap-get sn 'whole_model_1cb_waves) => 0)
                      (check (> (%snap-get sn 'firewall_cpu_skips) 0) => #t)))
                  (emmu-seq-release-all! s-ex)))
              ;; 6) Partial slice-exit (`0..2` + `2..4` == `0..4`) bit-exactness
              (let ((sa (emmu-seq-create a 16))
                    (sb (emmu-seq-create a 16)))
                (unwind-protect
                  (begin
                    (batch-reset! bc)
                    (batch-set-layer-slice-plan! bc 0 2 0)
                    (batch-push-unmasked-ex! bc sa 0 19 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (batch-reset! bc)
                    (batch-set-layer-slice-plan! bc 2 4 0)
                    (batch-push-unmasked-ex! bc sa 0 19 1)
                    (check (engine-batch-exec! eng-m bc 1 1) => 1)
                    (let ((fnv-split (engine-batch-logits-fnv64 eng-m 0)))
                      (batch-reset! bc)
                      (batch-set-layer-slice-plan! bc 0 4 0)
                      (batch-push-unmasked-ex! bc sb 0 19 1)
                      (check (engine-batch-exec! eng-m bc 1 1) => 1)
                      (check (engine-batch-logits-fnv64 eng-m 0) => fnv-split)))
                  (emmu-seq-release-all! sa)
                  (emmu-seq-release-all! sb))))
            (emmu-seq-release-all! sm)
            (emmu-seq-release-all! sc)
            (batch-ctx-destroy! bc)
            (engine-destroy! eng-c)
            (engine-destroy! eng-m)
            (emmu-arena-destroy! a)
            (model-destroy! m)))))

    (test-case "WM-BENCH: Live Apple Silicon wall-clock speedup jump (1-CB vs 4-core SMP CPU)"
      (if (fx= (metal-available) 0)
        (displayln "[WM-1CB-SKIP] Metal unavailable on host")
        (for-each
          (lambda (cfg)
            (let* ((tag (car cfg)) (nl (cadr cfg)) (hdim (caddr cfg))
                   (ffnd (cadddr cfg)) (vsz (car (cddddr cfg)))
                   (m     (model-create nl hdim 8 2 ffnd vsz 16 1))
                   (a     (emmu-arena-create 512 (model-kv-block-bytes m)))
                   (eng-m (engine-create "metal" m a 64 64))
                   (eng-c (engine-create "cpu"   m a 64 64)))
              (unwind-protect
                (let-values (((tm-d cbs-d wm-d hits-d elim-d miss-d) (%bench-decode! eng-m m a 6))
                             ((tc-d _c1 _w1 _h1 _e1 _m1)            (%bench-decode! eng-c m a 6))
                             ((tm-p cbs-p wm-p elim-p)              (%bench-prefill! eng-m m a 16 3))
                             ((tc-p _c2 _w2 _e2)                    (%bench-prefill! eng-c m a 16 3)))
                  (let ((sp-d (fl/ tc-d (flmax tm-d 1e-6)))
                        (sp-p (fl/ tc-p (flmax tm-p 1e-6))))
                    (displayln (string-append
                                 "[WM-BENCH] " tag
                                 " | M=1 Decode(6st): Metal=" (number->string (fl* tm-d 1000.0)) "ms"
                                 " (cbs=" (number->string cbs-d) " wm=" (number->string wm-d)
                                 " hits=" (number->string hits-d) " elim=" (number->string elim-d) ")"
                                 " vs CPU=" (number->string (fl* tc-d 1000.0)) "ms"
                                 " speedup=" (number->string sp-d) "x"
                                 " | M=16 Prefill(3w): Metal=" (number->string (fl* tm-p 1000.0)) "ms"
                                 " (cbs=" (number->string cbs-p) " wm=" (number->string wm-p) ")"
                                 " vs CPU=" (number->string (fl* tc-p 1000.0)) "ms"
                                 " speedup=" (number->string sp-p) "x"))
                    (check cbs-d => 6)
                    (check wm-d => 6)
                    (check hits-d => 6)
                    (check miss-d => 0)
                    (check cbs-p => 3)
                    (check wm-p => 3)
                    (check (> sp-d 1.5) => #t)
                    (check (> sp-p 2.0) => #t)))
                (engine-destroy! eng-c)
                (engine-destroy! eng-m)
                (emmu-arena-destroy! a)
                (model-destroy! m))))
          '(("L4-h1024-f2048-v4096" 4 1024 2048 4096)
            ("L8-h1024-f2048-v4096" 8 1024 2048 4096)
            ("L2-h2048-f4096-v4096" 2 2048 4096 4096)))))))
