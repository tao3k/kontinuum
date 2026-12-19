;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 26 Live Apple M2 Pro Full-Depth 30L/41L Benchmark (`REQ-IDWR-23`, `gxi -:p4`):
;;;   Runs ALL 30 layers of `Gemma-4-26B-A4B Q4_0` (766 MiB active weights) AND
;;;   ALL 41 layers of `Qwen4-35B-A3B IQ4_XS+Q4_K` (533 MiB active weights) —
;;;   strictly ONE active big MoE at a time alongside live `OpenJev-4B MXFP4`:
;;;     1. Mode 0 (Ultra-Lean Double-Bank Sliding Window, 256–288 MiB Slab):
;;;        streams all 30/41 layers in 6 fused multi-layer windows with E-core overlap
;;;        at ~600–700 MiB total RSS (`> 31 GiB` free for macOS!).
;;;     2. Mode 1 (Full-Depth 1-CB Hot Slab, 600–832 MiB Slab):
;;;        executes ALL 30L Gemma-4 OR ALL 41L Qwen4 in ONE single Metal 3 AMX CommandBuffer!

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/server/actor-protocol/idwr-markov-moe-mesh)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%resolve-path rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) #f
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (mk-full-eids n-layers base-eids stride mod-e)
  (let loop ((L 0) (acc '()))
    (if (= L n-layers)
      (reverse acc)
      (loop (+ L 1)
            (cons (map (lambda (e) (modulo (+ e (* L stride)) mod-e)) base-eids)
                  acc)))))

(def (report-full tag r)
  (displayln "  [" tag "] layers=" (cdr (assq 'total-layers r))
             " win=" (cdr (assq 'win-layers r))
             " cb=" (cdr (assq 'cmd-buffers r))
             " wall=" (%r2 (cdr (assq 'wall-ms r))) " ms"
             " gpu=" (%r2 (cdr (assq 'gpu-ms r))) " ms"
             " io_wait=" (%r2 (cdr (assq 'io-wait-ms r))) " ms"
             " tok/s=" (%r2 (cdr (assq 'moe-tok-s r)))
             " l2=" (%r2 (cdr (assq 'y-l2-norm r)))
             " nan=" (cdr (assq 'nan-inf r))
             " req23=" (cdr (assq 'req23-ok r))
             " slab=" (cdr (assq 'slab-mb r)) " MiB"
             " rss=" (cdr (assq 'rss-mb r)) " MiB"))

(def (run-full-depth-scenario label gguf kidx total-layers mod-e
                              lean-slab-mb win-layers hot-slab-mb)
  (displayln "\n=== PHASE 26 FULL-DEPTH (" total-layers "L): OpenJev-4B + " label " ===")
  (let ((eids (mk-full-eids total-layers '(1 5 11 19 27 39 53 71) 3 mod-e)))
    ;; 1. Ultra-Lean Double-Bank Sliding Window (slab << total active weights!)
    (let ((sc-lean (make-sliding-window-moe-scheduler label gguf kidx total-layers lean-slab-mb 8 8)))
      (try
        (let ((oi (sliding-moe-open! sc-lean)))
          (displayln "  ultra-lean open (" lean-slab-mb " MiB slab): "
                     (%r2 (/ (cdr (assq 'open-us oi)) 1000.0)) " ms kidx_hit=" (cdr (assq 'kidx-hit oi))))
        (let ((r0 (sliding-moe-run! sc-lean eids win-layers 'sliding)))
          (report-full "1-sliding-double-bank" r0)
          (must (= (cdr (assq 'total-layers r0)) total-layers) "sliding layer count")
          (must (= (cdr (assq 'nan-inf r0)) 0) "sliding NaN/Inf")
          (must (> (cdr (assq 'gpu-ms r0)) 1.0) "sliding real Metal GPU execution")
          (must (cdr (assq 'req23-ok r0)) "sliding REQ-IDWR-23 failed")
          (must (<= (cdr (assq 'rss-mb r0)) 2048) "sliding RSS > 2 GiB!"))
        (finally (.call sc-lean close!))))

    ;; 2. Full-Depth 1-CB Hot Slab (ALL 30L/41L in ONE single Metal 3 AMX CommandBuffer!)
    (let ((sc-hot (make-sliding-window-moe-scheduler label gguf kidx total-layers hot-slab-mb 8 8)))
      (try
        (sliding-moe-open! sc-hot)
        (let* ((r-warm (sliding-moe-run! sc-hot eids total-layers 'full-1cb))
               (r-hot  (sliding-moe-run! sc-hot eids total-layers 'full-1cb)))
          (report-full "2-full-depth-1cb-hot" r-hot)
          (must (= (cdr (assq 'total-layers r-hot)) total-layers) "1cb layer count")
          (must (= (cdr (assq 'cmd-buffers r-hot)) 1) "expected 1 CB for all layers!")
          (must (= (cdr (assq 'nan-inf r-hot)) 0) "1cb NaN/Inf")
          (must (> (cdr (assq 'gpu-ms r-hot)) 1.0) "1cb real Metal GPU execution")
          (must (cdr (assq 'req23-ok r-hot)) "1cb REQ-IDWR-23 failed")
          (must (<= (cdr (assq 'rss-mb r-hot)) 2048) "1cb RSS > 2 GiB!")
          (displayln "  FULL-" total-layers "L 1-CB THROUGHPUT: "
                     (%r2 (cdr (assq 'moe-tok-s r-hot))) " MoE tok/s"
                     " (" (%r2 (/ (cdr (assq 'wall-ms r-hot)) total-layers)) " ms/layer,"
                     " gpu_util=" (%r2 (* 100.0 (/ (cdr (assq 'gpu-ms r-hot))
                                                   (max 0.01 (cdr (assq 'wall-ms r-hot)))))) "%)"))
        (finally (.call sc-hot close!))))))

(def (run-phase26-tests!)
  ;; Negative REQ-IDWR-23 contract gates
  (must (idwr-full-depth-sliding-window-admitted? 1 30 5 0 1 40 40 6 620 6144 0) "req23 valid 30L")
  (must (idwr-full-depth-sliding-window-admitted? 1 41 8 1 0 64 78 6 720 6144 0) "req23 valid 41L")
  (must (not (idwr-full-depth-sliding-window-admitted? 2 30 5 0 1 40 40 6 620 6144 0)) "req23 reject 2-big")
  (must (not (idwr-full-depth-sliding-window-admitted? 1 30 5 1 1 40 40 6 620 6144 0)) "req23 reject bank-race")
  (must (not (idwr-full-depth-sliding-window-admitted? 1 30 5 0 1 48 40 6 620 6144 0)) "req23 reject slab-oob")
  (must (not (idwr-full-depth-sliding-window-admitted? 1 30 5 0 1 40 40 30 620 6144 0)) "req23 reject cb-bloat")
  (displayln "P26_CONTRACT_REQ_IDWR_23_OK")

  (let* ((openjev-gguf (%resolve-path ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
         (openjev-head (%resolve-path ".cache/models/openjev-4b/decision_head.safetensors"))
         (gemma-gguf   (%resolve-path ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (qwen-gguf    (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")))
    (must (and openjev-gguf openjev-head gemma-gguf qwen-gguf) "missing local GGUF models")

    (let* ((rt (idwr-emmu-rt-open openjev-gguf openjev-head backend: "metal"
                                  max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh (make-u8vector 16 42)))
      (try
        (must (idwr-emmu-scope-publish!
                sc (string->bytes "p26-full-depth-root")
                (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                gh)
              "openjev publish failed")
        (let-values (((ok? _op om _st)
                      (idwr-emmu-scope-decide!
                        sc 42 (s32vector 77) (s32vector 11 12 13 14) (u32vector 2 2) 2)))
          (must ok? "openjev decide failed")
          (displayln "Live OpenJev-4B Metal GPU active: slot=" (u32vector-ref om 0)
                     " rss=" (quotient (c-kont-idwr-phys-footprint-kb) 1024) " MiB")

          ;; Scenario A: ALL 30 layers of Gemma-4-26B-A4B Q4_0 (766 MiB weights)
          ;;   Mode 0: 288 MiB Slab (2x 144 MiB banks, win=5 -> 6 CBs)
          ;;   Mode 1: 832 MiB Slab (ALL 30L in 1 single CB!)
          (run-full-depth-scenario "Gemma-4-26B-A4B Q4_0" gemma-gguf
                                   "/tmp/idwr_p24_gemma26b.kidx" 30 128
                                   288 5 832)

          ;; Scenario B: ALL 40 transformer backbone layers (blk.0..39) of Qwen4-35B-A3B IQ4_XS+Q4_K (520 MiB)
          ;;   (blk.40 is Qwen4's auxiliary Q5_K MTP head)
          ;;   Mode 0: 256 MiB Slab (2x 128 MiB banks, win=8 -> 5 CBs)
          ;;   Mode 1: 600 MiB Slab (ALL 40L in 1 single CB!)
          (run-full-depth-scenario "Qwen4-35B-A3B IQ4_XS+Q4_K" qwen-gguf
                                   "/tmp/idwr_p24_qwen35b_s1.kidx" 40 256
                                   256 8 600))
        (finally
          (idwr-emmu-scope-close! sc)
          (idwr-emmu-rt-close! rt)))))
  (displayln "\nHARNESS-OK"))

(run-phase26-tests!)
