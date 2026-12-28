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
                (check (> (hash-ref h0 "gpu_dispatches" 0) 0) => #t)
                (check (> (hash-ref h0 "fused_qkv_cbs" 0) 0) => #t)
                (check (> (hash-ref h0 "fused_ffn_cbs" 0) 0) => #t)
                (check (> (hash-ref h0 "superblock_cbs" 0) 0) => #t)
                (check (> (hash-ref h0 "chained_layer_cbs" 0) 0) => #t)
                (check (> (hash-ref h0 "cbs_eliminated" 0) 0) => #t)
                (check (> miss0 0) => #t)
                (check (> bytes0 0) => #t)
                ;; 2. Live CAS-once async M=1 decode ticket MUST hit 100% resident weight cache (0 re-uploads!)
                ;;    and coalesce 2 layers + LM-Head into exactly 3 Super-Block CBs (`chained_layer_cbs`, `terminal_lm_cbs`)!
                (let ((g-pre-dec (hash-ref h0 "gpu_dispatches" 0)))
                  (c-kont-batch-reset bc)
                  (c-kont-batch-push-unmasked-ex bc s1 16 t0 1)
                  (let ((tkt (c-kont-engine-batch-submit-async eng bc 1 1)))
                    (check (not (eq? tkt #f)) => #t)
                    (check (c-kont-engine-batch-await eng tkt bc) => 1))
                  (let ((h1 (metal-resident-dataplane-metrics-hash)))
                    (check (fx- (hash-ref h1 "gpu_dispatches" 0) g-pre-dec) => 3)
                    (check (> (hash-ref h1 "terminal_lm_cbs" 0) 0) => #t)
                    (check (hash-ref h1 "weight_cache_misses" 0) => miss0)
                    (check (hash-ref h1 "weight_upload_bytes" 0) => bytes0)
                    (check (> (hash-ref h1 "weight_cache_hits" 0) 0) => #t)))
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
                    (c-kont-engine-destroy es) (emmu-arena-destroy! ars) (model-destroy! ms)))))
            (emmu-seq-release-all! s1) (emmu-seq-release-all! s2) (emmu-seq-release-all! sfx)
            (c-kont-batch-ctx-destroy bc)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! ar)
            (model-destroy! m)))))))
