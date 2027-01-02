;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Isolated Benchmark & Verification Harness (`REQ-IDWR-66`):
;;;   Zero-Copy Layer-Streaming Dense Skeleton + Real GGUF F32 NEON Router &
;;;   Shared-Expert FFN -> Feeds REAL GGUF-routed expert IDs/weights directly
;;;   into our 4D Zero-Copy Metal 3 AMX MoE (`run-spine-lda-wavefront!`)!
;;;
;;; Strictly 1 big model per OS process (`active_big <= 1`):
;;;   gxi t/yanxu/Server/idwr-zerocopy-dense-router-test.ss qwen35b
;;;   gxi t/yanxu/Server/idwr-zerocopy-dense-router-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router)

(def (alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (fmt1 x) (/ (round (* x 10.0)) 10.0))
(def (fmt2 x) (/ (round (* x 100.0)) 100.0))
(def (fmt3 x) (/ (round (* x 1000.0)) 1000.0))

(def (extract-top2-per-layer eids-u32 layers wave k-max n-experts)
  "Compute exact empirical Top-2 most-frequently routed real experts per layer."
  (let ((out (make-vector layers #f))
        (lstride (* wave k-max)))
    (let loop-l ((L 0))
      (when (< L layers)
        (let ((counts (make-u32vector n-experts 0)))
          (let loop-b ((b 0))
            (when (< b wave)
              (let loop-k ((k 0))
                (when (< k k-max)
                  (let ((e (u32vector-ref eids-u32 (+ (* L lstride) (* b k-max) k))))
                    (when (< e n-experts)
                      (u32vector-set! counts e (+ 1 (u32vector-ref counts e)))))
                  (loop-k (+ k 1))))
              (loop-b (+ b 1))))
          (let ((e0 0) (c0 -1) (e1 1) (c1 -1))
            (let loop-e ((e 0))
              (when (< e n-experts)
                (let ((c (u32vector-ref counts e)))
                  (cond
                    ((> c c0) (set! e1 e0) (set! c1 c0) (set! e0 e) (set! c0 c))
                    ((> c c1) (set! e1 e) (set! c1 c))))
                (loop-e (+ e 1))))
            (let ((v (make-u32vector 2 0)))
              (u32vector-set! v 0 e0)
              (u32vector-set! v 1 e1)
              (vector-set! out L v))))
        (loop-l (+ L 1))))
    out))

(def (run-dense-router-case! model-id gguf-path kidx-path layers wave k-max)
  (displayln "===================================================================")
  (displayln "REQ-IDWR-66 Live Zero-Copy Dense Skeleton + Real Router: " model-id " (" layers "L, B=" wave ", k=" k-max ")")
  (let* (;; 1. Real GGUF BPE Encode
         (tok  (open-gguf-bpe-tokenizer gguf-path))
         (prompt "Explain zero-copy sparse MoE routing on unified memory Apple Silicon.")
         (tbuf (make-s32vector 64 0))
         (ntok (gguf-tok-encode-into! tok prompt tbuf 64))
         (_    (gguf-tok-close! tok))
         (_    (unless (> ntok 0) (error "BPE encode returned 0 tokens" model-id)))
         (tids (make-u32vector wave 0))
         (_    (let loop ((i 0))
                 (when (< i wave)
                   (u32vector-set! tids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                   (loop (+ i 1)))))
         ;; 2. Real Zero-Copy Row Embeddings (`32 KiB` window)
         (eh   (open-zerocopy-embd-head! gguf-path))
         (e0   (zerocopy-embd-lookup-wave! eh tids))
         (H    (alist-ref e0 'hidden-dim))
         (embw (make-f32vector (* wave H) 0.0))
         (_    (zerocopy-embd-lookup-wave! eh tids embw))
         (_    (close-zerocopy-embd-head! eh))
         ;; 3. Zero-Copy Layer-Streaming Dense Skeleton + Real F32 NEON Router + Real Q8_0/Q4_0 Shared-Expert!
         (dr   (open-zerocopy-dense-router! gguf-path model-id layers))
         (dr-r (run-zerocopy-dense-router-all! dr embw wave k-max))
         (_    (close-zerocopy-dense-router! dr))
         (eids (alist-ref dr-r 'eids-u32))
         (wts  (alist-ref dr-r 'wts-f32))
         (nexp (alist-ref dr-r 'n-experts))
         (tdmb (alist-ref dr-r 'total-dense-mb))
         (plmb (alist-ref dr-r 'peak-layer-dense-mb))
         (pmmb (alist-ref dr-r 'peak-mapped-mb))
         (cx   (inexact->exact (floor (alist-ref dr-r 'dense-compression-x))))
         (shd  (alist-ref dr-r 'sh-ffn-dim))
         (shok (if (> shd 0) 1 0))
         ;; 4. Extract REAL empirical Top-2 Hot-Spine per layer & feed REAL GGUF routes into Metal 3 AMX MoE!
         (top2 (extract-top2-per-layer eids layers wave k-max nexp))
         (hitv (make-u32vector 1 0))
         (msv  (make-f64vector 1 0.0))
         (pgr  (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_    (unless pgr (error "Failed to open sparse pager" gguf-path)))
         (sw   (open-spine-lda-wavefront! pgr model-id layers wave k-max 2))
         (m0   (memory-audit-4metric sw))
         (_    (let loop-l ((L 0))
                 (when (< L layers)
                   (pin-layer-spine! sw L (vector-ref top2 L))
                   (loop-l (+ L 1)))))
         (moe  (run-spine-lda-wavefront! sw eids wts k-max 2 900 4 SLDA-ALIGN-L2-LDA #t))
         (mtl  (alist-ref moe 'peak-mtl-mb))
         (m1   (memory-audit-4metric sw))
         (_    (close-spine-lda-wavefront! sw))
         (_    (idwr-pager-close! pgr))
         ;; 5. Full-Model 100% Zero-Copy Working Set = Peak Layer Dense + Metal MoE Spine + 17 MiB LM-Head Tile
         (fmws (+ plmb mtl 17))
         (nan  (+ (alist-ref dr-r 'nan-inf) (alist-ref moe 'nan-inf)))
         (adm  (idwr-zc-dense-router-admitted?
                 (alist-ref dr-r 'anon-weight-slab-bytes)
                 tdmb plmb cx layers shok fmws 1 nan)))
    (displayln "  [1] Real GGUF Dense Skeleton: total=" tdmb " MiB -> peak_layer=" plmb " MiB (mapped=" pmmb " MiB, " (fmt1 (alist-ref dr-r 'dense-compression-x)) "x compression, 0 B MAP_ANON)")
    (displayln "  [2] Real F32 NEON Router + Shared-Expert (F=" shd "): wall=" (fmt2 (alist-ref dr-r 'wall-ms)) " ms (" (fmt1 (alist-ref dr-r 'tok-per-sec)) " tok/s) | emp_top3_mass=" (fmt3 (alist-ref dr-r 'mean-top3-mass)) " | top2_union_amort=" (fmt2 (alist-ref dr-r 'top2-union-amort-x)) "x | L2=" (fmt2 (alist-ref dr-r 'hidden-l2)))
    (displayln "  [3] Real-Routed 4D Metal 3 AMX MoE (L2-LDA): " (fmt2 (alist-ref moe 'tok-per-sec)) " tok/s | wall=" (fmt2 (alist-ref moe 'wall-ms)) " ms | mtlAlloc=" mtl " MiB | spine_hit=" (alist-ref moe 'spine-hit-pct) "% | cold_loads=" (alist-ref moe 'cold-mmap-loads) " | amort=" (fmt1 (alist-ref moe 'load-amortization-x)) "x")
    (displayln "  [4] FULL-MODEL 100% ZERO-COPY WORKING SET: dense(" plmb ") + moe(" mtl ") + head(17) = " fmws " MiB | phys_footprint: " (alist-ref m0 'phys-footprint-mb) "->" (alist-ref m1 'phys-footprint-mb) " MiB | resident=" (alist-ref m1 'resident-mb) " MiB | headroom=" (alist-ref m1 'darwin-headroom-mb) " MiB")
    (displayln "  [5] Contract Admission (REQ-IDWR-66): req66=" adm " nan=" nan)
    (unless adm
      (error "REQ-IDWR-66 contract rejected" model-id tdmb plmb cx fmws))
    (displayln "HARNESS-OK model=" model-id " req66=" adm " total_dense_mb=" tdmb " peak_layer_mb=" plmb " full_ws_mb=" fmws " moe_tps=" (fmt2 (alist-ref moe 'tok-per-sec)))))

(def (main . args)
  (let ((which (if (pair? args) (car args) "qwen35b")))
    (cond
      ((equal? which "qwen35b")
       (run-dense-router-case!
         "Qwen4-35B-A3B"
         ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
         "/tmp/idwr_p24_qwen35b_s1.kidx"
         40 32 8))
      ((equal? which "gemma26b")
       (run-dense-router-case!
         "Gemma-4-26B-A4B"
         ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
         "/tmp/idwr_p24_gemma26b.kidx"
         30 32 5))
      (else
       (error "Unknown model selector (use qwen35b or gemma26b)" which)))))
