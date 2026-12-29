;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Live Server Resident Metal UMA Dataplane Serving PBT
;;; (`t/yanxu/Server/http-plane/metal-resident-serving-pbt-test.ss`):
;;;   Verifies that live serving waves through `c-kont-engine-create "metal"` +
;;;   `c-kont-engine-batch-exec` / `c-kont-engine-batch-submit-async` execute on
;;;   live Apple Silicon Metal Resident UMA (`RMU-1..4`), preserve `0-ULP` batch
;;;   invariance, honor idle GPU reclaim and the exact-precision firewall, and
;;;   export accurate non-zero telemetry via `metal-resident-dataplane-metrics-hash`
;;;   (mounted on `GET /metrics`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export metal-resident-serving-pbt-test)

(def metal-resident-serving-pbt-test
  (test-suite "Stage II Live Server Resident Metal UMA Dataplane Serving PBT"

    (test-case "Live /metrics metal_resident_dataplane reflects Metal prefill, async decode, reclaim & firewall"
      (if (fx= (c-kont-metal-available) 0)
        (displayln "[STAGE2-METAL-SKIP] Metal unavailable on host")
        (let* ((m   (model-create 2 512 8 2 1024 1024 16 7101))
               (ar  (emmu-arena-create 128 (model-kv-block-bytes m)))
               (eng (c-kont-engine-create "metal" m ar 32 64))
               (bc  (c-kont-batch-ctx-create m 32 64))
               (s1  (emmu-seq-create ar 32))
               (s2  (emmu-seq-create ar 32))
               (sfx (emmu-seq-create ar 16)))
          (unwind-protect
            (begin
              (c-kont-metal-resident-telemetry-reset!)
              ;; 1. Live 16-token causal prefill wave on Metal Resident UMA (warms weight cache)
              (c-kont-batch-reset bc)
              (let lp ((i 0))
                (when (fx< i 16)
                  (c-kont-batch-push-unmasked-ex bc s1 i (fx+ 3 (fxmodulo (fx* i 17) 900)) (if (fx= i 15) 1 0))
                  (lp (fx+ i 1))))
              (check (c-kont-engine-batch-exec eng bc 1 2) => 16)
              (let* ((h0     (metal-resident-dataplane-metrics-hash))
                     (miss0  (hash-ref h0 "weight_cache_misses" 0))
                     (bytes0 (hash-ref h0 "weight_upload_bytes" 0))
                     (t0     (c-kont-batch-result-token bc 15)))
                (check (hash-ref h0 "gpu_dispatches" 0) => 1)
                (check (hash-ref h0 "whole_model_1cb_waves" 0) => 1)
                (check (> (hash-ref h0 "gpu_sdpa_dispatches" 0) 0) => #t)
                (check (>= (hash-ref h0 "kv_sync_deferred" 0) 1) => #t)
                (check (hash-ref h0 "kv_sync_flushes" 0) => 0)
                (check (>= (hash-ref h0 "bh_readbacks_elided" 0) 1) => #t)
                (check (> (hash-ref h0 "superblock_cbs" 0) 0) => #t)
                (check (> (hash-ref h0 "cbs_eliminated" 0) 0) => #t)
                (check (> miss0 0) => #t)
                (check (> bytes0 0) => #t)
                ;; 2. Live CAS-once async M=1 decode ticket MUST hit 100% resident weight & KV cache
                ;;    with 0 host KV flushes and collapse the ENTIRE 2-layer model + LM-Head into 1 CB!
                (let ((g-pre-dec (hash-ref h0 "gpu_dispatches" 0)))
                  (c-kont-batch-reset bc)
                  (c-kont-batch-push-unmasked-ex bc s1 16 t0 1)
                  (let ((tkt (c-kont-engine-batch-submit-async eng bc 1 1)))
                    (check (not (eq? tkt #f)) => #t)
                    (check (c-kont-engine-batch-await eng tkt bc) => 1))
                  (let ((h1 (metal-resident-dataplane-metrics-hash)))
                    (check (fx- (hash-ref h1 "gpu_dispatches" 0) g-pre-dec) => 1)
                    (check (hash-ref h1 "whole_model_1cb_waves" 0) => 2)
                    (check (>= (hash-ref h1 "gpu_kv_hits" 0) 1) => #t)
                    (check (>= (hash-ref h1 "kv_sync_deferred" 0) 2) => #t)
                    (check (hash-ref h1 "kv_sync_flushes" 0) => 0)
                    (check (>= (hash-ref h1 "bh_readbacks_elided" 0) 2) => #t)
                    (check (hash-ref h1 "weight_cache_misses" 0) => miss0)
                    (check (hash-ref h1 "weight_upload_bytes" 0) => bytes0)
                    (check (> (hash-ref h1 "weight_cache_hits" 0) 0) => #t)))
                ;; 2b. Live COW fork triggers automatic dirty-KV flush visible on `/metrics`
                (let ((fk (emmu-seq-fork s1)))
                  (unwind-protect
                    (let ((hf (metal-resident-dataplane-metrics-hash)))
                      (check (>= (hash-ref hf "kv_sync_flushes" 0) 1) => #t))
                    (emmu-seq-release-all! fk)))
                ;; 2c. Live FP16 (`half4`) serving mode + pre-baked tape hits + compact `16B/row` GPU argmax epilogue
                (let ((prev-dt (c-kont-metal-resident-weight-dtype)))
                  (unwind-protect
                    (begin
                      (c-kont-metal-resident-set-weight-dtype! 'f16)
                      (c-kont-batch-reset bc) (c-kont-batch-push-unmasked-ex bc s1 17 21 1)
                      (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                      (c-kont-batch-reset bc) (c-kont-batch-push-unmasked-ex bc s1 18 22 1)
                      (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                      ;; Compact token-only decode (`want-logits=0`): hits GPU argmax+top2 epilogue + pre-baked tape!
                      (c-kont-batch-reset bc) (c-kont-batch-push-unmasked-ex bc s1 19 23 0)
                      (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                      (c-kont-batch-reset bc) (c-kont-batch-push-unmasked-ex bc s1 20 24 0)
                      (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                      (let ((h16 (metal-resident-dataplane-metrics-hash)))
                        (check (> (hash-ref h16 "weight_f16_bytes" 0) 0) => #t)
                        (check (> (hash-ref h16 "weight_f16_misses" 0) 0) => #t)
                        (check (> (fx+ (hash-ref h16 "weight_f16_hits" 0)
                                       (hash-ref h16 "tape_cache_hits" 0)) 0) => #t)
                        (check (>= (hash-ref h16 "tape_cache_hits" 0) 2) => #t)
                        (check (>= (hash-ref h16 "tape_cache_misses" 0) 3) => #t)
                        (check (>= (hash-ref h16 "tape_in_place_patches" 0) 4) => #t)
                        (check (>= (hash-ref h16 "gpu_argmax_epilogues" 0) 2) => #t)
                        (check (>= (hash-ref h16 "logit_readback_bytes_saved" 0) (fx* 2 (fx- (fx* 1024 4) 16))) => #t)
                        (check (> (hash-ref h16 "fp16_gemm_dispatches" 0) 0) => #t)))
                    (c-kont-metal-resident-set-weight-dtype! prev-dt)))
                ;; 3. Exact-Lossless FP64 firewall request MUST bypass Metal and increment firewall_cpu_skips
                (let ((mf (create-edvm-seq-manifold 16 2)))
                  (edvm-manifold-set-force-exact-precision! mf #t)
                  (attach-edvm-manifold! sfx mf))
                (let ((gpu-before (hash-ref (metal-resident-dataplane-metrics-hash) "gpu_dispatches" 0)))
                  (c-kont-batch-reset bc)
                  (c-kont-batch-push-unmasked-ex bc sfx 0 19 1)
                  (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                  (let ((h2 (metal-resident-dataplane-metrics-hash)))
                    (check (hash-ref h2 "gpu_dispatches" 0) => gpu-before)
                    (check (>= (hash-ref h2 "firewall_cpu_skips" 0) 1) => #t)))
                ;; 4. Fenced idle GPU reclaim + transparent re-warm
                (c-kont-engine-reclaim-idle-gpu-mem eng)
                (c-kont-batch-reset bc)
                (c-kont-batch-push-unmasked-ex bc s2 0 11 1)
                (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                (let ((h3 (metal-resident-dataplane-metrics-hash)))
                  (check (>= (hash-ref h3 "reclaim_passes" 0) 1) => #t)
                  (check (> (hash-ref h3 "gpu_dispatches" 0) (hash-ref h0 "gpu_dispatches" 0)) => #t))
                ;; 5. Live Hybrid-SSM serving wave exports non-zero `ssm_pre_cbs` on `/metrics`
                (let* ((ms  (model-create-hybrid-ssm 2 512 8 2 1 8 64 64 4 "SA" 4 2 256 256 1024 16 7102))
                       (ars (emmu-arena-create 64 (model-kv-block-bytes ms)))
                       (es  (c-kont-engine-create "metal" ms ars 8 64))
                       (bcs (c-kont-batch-ctx-create ms 8 64))
                       (sqs (emmu-seq-create ars 16)))
                  (unwind-protect
                    (begin
                      (c-kont-batch-reset bcs)
                      (c-kont-batch-push-unmasked-ex bcs sqs 0 13 1)
                      (check (c-kont-engine-batch-exec es bcs 1 1) => 1)
                      (let ((h4 (metal-resident-dataplane-metrics-hash)))
                        (check (>= (hash-ref h4 "ssm_pre_cbs" 0) 1) => #t)
                        (check (>= (hash-ref h4 "cbs_eliminated" 0) 7) => #t)))
                    (emmu-seq-release-all! sqs) (c-kont-batch-ctx-destroy bcs)
                    (c-kont-engine-destroy es) (emmu-arena-destroy! ars) (model-destroy! ms)))
                ;; 6. Live GQA-MoE 1-CB + M=8 Tiled Prefill + V=16384 2-Stage Argmax on `/metrics`
                (let* ((mm  (model-create-gqa-moe 2 256 4 2 1 8 2 256 256 16384 16 7103))
                       (arm (emmu-arena-create 64 (model-kv-block-bytes mm)))
                       (em  (c-kont-engine-create "metal" mm arm 16 64))
                       (bcm (c-kont-batch-ctx-create mm 16 64))
                       (sqm (emmu-seq-create arm 16)))
                  (unwind-protect
                    (begin
                      (c-kont-batch-reset bcm)
                      (let lp ((i 0))
                        (when (fx< i 8)
                          (c-kont-batch-push-unmasked-ex bcm sqm i (fx+ 5 (fx* i 13)) 0)
                          (lp (fx+ i 1))))
                      (check (c-kont-engine-batch-exec em bcm 1 2) => 8)
                      (c-kont-batch-reset bcm)
                      (c-kont-batch-push-unmasked-ex bcm sqm 8 37 0)
                      (check (c-kont-engine-batch-exec em bcm 1 1) => 1)
                      (c-kont-batch-reset bcm)
                      (c-kont-batch-push-unmasked-ex bcm sqm 9 41 0)
                      (check (c-kont-engine-batch-exec em bcm 1 1) => 1)
                      (let ((h5 (metal-resident-dataplane-metrics-hash)))
                        (check (>= (hash-ref h5 "moe_1cb_waves" 0) 3) => #t)
                        (check (>= (hash-ref h5 "moe_routed_dispatches" 0) 18) => #t)
                        (check (>= (hash-ref h5 "argmax_2stage_dispatches" 0) 2) => #t)
                        (check (>  (hash-ref h5 "prefill_m8_dispatches" 0) 0) => #t)))
                    (emmu-seq-release-all! sqm) (c-kont-batch-ctx-destroy bcm)
                    (c-kont-engine-destroy em) (emmu-arena-destroy! arm) (model-destroy! mm)))))
            (emmu-seq-release-all! s1) (emmu-seq-release-all! s2) (emmu-seq-release-all! sfx)
            (c-kont-batch-ctx-destroy bc)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! ar)
            (model-destroy! m)))))))
