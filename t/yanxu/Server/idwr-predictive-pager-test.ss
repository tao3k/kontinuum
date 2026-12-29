;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness (`REQ-IDWR-69`, 192-Mutant Milestone!):
;;;   1. 7D Epistemic Predictive User-Space Pager (`F_RDADVISE` + `MADV_WILLNEED`
;;;      2-layer lookahead + real XNU `mincore()` residency telemetry + proactive
;;;      `MADV_FREE`/`MADV_DONTNEED` cold-page eviction) on REAL `Qwen4-35B-A3B`
;;;      (`29.23 GiB`, 40L) and `Gemma-4-26B-A4B` (`13.43 GiB`, 30L) GGUF routes.
;;;   2. 5D Bit-Plane Progressive Top-K Candidate Refinement (`Plane-0` 2-bit screen
;;;      -> sparse `Plane-1` zero-recompute residual ONLY on Top-64 candidates)
;;;      achieving `32/32` (100%) exact argmax match & `< 1 ppm` top-1 logit parity!

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/pager)

(def (alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (fmt1 x) (/ (round (* x 10.0)) 10.0))
(def (fmt2 x) (/ (round (* x 100.0)) 100.0))
(def (fmt4 x) (/ (round (* x 10000.0)) 10000.0))

(def (prepare-real-emb-and-routes! model-id gguf-path layers wave k-max prompt)
  (let* ((tok  (open-gguf-bpe-tokenizer gguf-path))
         (tbuf (make-s32vector 64 0))
         (ntok (gguf-tok-encode-into! tok prompt tbuf 64))
         (_    (gguf-tok-close! tok))
         (tids (make-u32vector wave 0))
         (_    (let loop ((i 0))
                 (when (< i wave)
                   (u32vector-set! tids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                   (loop (+ i 1)))))
         (eh   (open-zerocopy-embd-head! gguf-path))
         (e0   (zerocopy-embd-lookup-wave! eh tids))
         (H    (alist-ref e0 'hidden-dim))
         (embw (make-f32vector (* wave H) 0.0))
         (_    (zerocopy-embd-lookup-wave! eh tids embw))
         (_    (close-zerocopy-embd-head! eh))
         (dr   (open-zerocopy-dense-router! gguf-path model-id layers))
         (dr-r (run-zerocopy-dense-router-all! dr embw wave k-max))
         (_    (close-zerocopy-dense-router! dr)))
    (list embw H (alist-ref dr-r 'eids-u32))))

(def (ref-row-argmax ref-y wave row-count)
  (let ((brows (make-u32vector wave 0))
        (bvals (make-f32vector wave 0.0)))
    (let loop-b ((b 0))
      (when (< b wave)
        (let ((base (* b row-count))
              (br 0)
              (bv -1e30))
          (let loop-r ((r 0))
            (when (< r row-count)
              (let ((v (f32vector-ref ref-y (+ base r))))
                (when (or (= r 0) (> v bv)) (set! bv v) (set! br r)))
              (loop-r (+ r 1))))
          (u32vector-set! brows b br)
          (f32vector-set! bvals b bv))
        (loop-b (+ b 1))))
    (cons brows bvals)))

(def (run-req69-live-suite!)
  (displayln "=======================================================================")
  (displayln "REQ-IDWR-69 LIVE M2 PRO: 7D Predictive Pager (mincore) + 5D Top-K Bit-Plane Refinement")
  (displayln "=======================================================================")
  (let* ((wave 32) (k-max 4)
         (q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (hitv   (make-u32vector 1 0)) (msv (make-f64vector 1 0.0))
         ;; --- STAGE 1: 7D Epistemic Predictive Pager on REAL Qwen4-35B-A3B (29.23 GiB, 40L) ---
         (q-prep (prepare-real-emb-and-routes! "Qwen4-35B-A3B" q-gguf 40 wave k-max
                   "Predict cold MoE expert page faults two layers ahead on Apple Silicon UMA."))
         (q-pgr  (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached q-gguf q-kidx 512 16))) _pg))
         (q-pp   (predictive-pager-benchmark! q-pgr (list-ref q-prep 2) 40 wave k-max
                   lookahead-layers: 2 max-cold-per-layer: 3))
         (_      (idwr-pager-close! q-pgr))
         (_      (displayln "[STAGE-1 7D Predictive Pager: Qwen4-35B 40L (29.23 GiB)]"
                            " experts=" (.@ q-pp experts-prefetched)
                            " pages_16k=" (.@ q-pp total-16k-pages)
                            " mincore=" (fmt1 (.@ q-pp mincore-before-pct)) "%->"
                            (fmt1 (.@ q-pp mincore-after-prefetch-pct)) "%"
                            " | blind=" (fmt2 (.@ q-pp blind-fault-ms)) " ms"
                            " vs pred=" (fmt2 (.@ q-pp predictive-fault-ms)) " ms"
                            " (" (fmt2 (.@ q-pp fault-speedup-x)) "x)"
                            " | evicted=" (.@ q-pp evicted-cold-pages) " pages ("
                            (fmt1 (.@ q-pp evicted-mb)) " MiB)"))
         ;; --- STAGE 2: 7D Epistemic Predictive Pager on REAL Gemma-4-26B-A4B (13.43 GiB, 30L) ---
         (g-prep (prepare-real-emb-and-routes! "Gemma-4-26B-A4B" g-gguf 30 wave k-max
                   "Run 7D predictive lookahead and 5D bit-plane Top-K refinement on Gemma-4-26B."))
         (g-emb  (list-ref g-prep 0))
         (g-pgr  (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached g-gguf g-kidx 512 16))) _pg))
         (g-pp   (predictive-pager-benchmark! g-pgr (list-ref g-prep 2) 30 wave k-max
                   lookahead-layers: 2 max-cold-per-layer: 3))
         (_      (idwr-pager-close! g-pgr))
         (_      (displayln "[STAGE-2 7D Predictive Pager: Gemma-4-26B 30L (13.43 GiB)]"
                            " experts=" (.@ g-pp experts-prefetched)
                            " pages_16k=" (.@ g-pp total-16k-pages)
                            " mincore=" (fmt1 (.@ g-pp mincore-before-pct)) "%->"
                            (fmt1 (.@ g-pp mincore-after-prefetch-pct)) "%"
                            " | blind=" (fmt2 (.@ g-pp blind-fault-ms)) " ms"
                            " vs pred=" (fmt2 (.@ g-pp predictive-fault-ms)) " ms"
                            " (" (fmt2 (.@ g-pp fault-speedup-x)) "x)"
                            " | evicted=" (.@ g-pp evicted-cold-pages) " pages ("
                            (fmt1 (.@ g-pp evicted-mb)) " MiB)"))
         ;; --- STAGE 3: 5D Bit-Plane Progressive Top-K Refinement on REAL Gemma-4-26B Q4_0 (`22,528` rows!) ---
         (tname  "blk.0.ffn_gate_up_exps.weight")
         (kbp    "/tmp/idwr_req69_gemma26b_topk.kbp")
         (_      (bitplane-split-gguf-tensor! g-gguf tname kbp))
         (eval-r 22528)
         (topk   64)
         (ref    (bitplane-ref-q4-0-matmul! g-gguf tname g-emb wave 0 eval-r n-threads: 8))
         (ref-am (ref-row-argmax (.@ ref y-f32) wave eval-r))
         (ref-r  (car ref-am))
         (ref-v  (cdr ref-am))
         (bp     (open-bitplane-pager! kbp))
         (tk     (bitplane-topk-refine! bp g-emb wave 0 eval-r topk n-threads: 8))
         (_      (close-bitplane-pager! bp))
         ;; Verify 32/32 EXACT argmax match & `< 1 ppm` top-1 logit value parity vs monolithic Q4_0!
         (tk-r   (.@ tk best-rows-u32))
         (tk-v   (.@ tk best-vals-f32))
         (matched 0)
         (max-ppm 0.0)
         (_      (let loop ((b 0))
                   (when (< b wave)
                     (let* ((rr (u32vector-ref ref-r b)) (tr (u32vector-ref tk-r b))
                            (rv (f32vector-ref ref-v b)) (tv (f32vector-ref tk-v b))
                            (ppm (* (/ (abs (- rv tv)) (max (abs rv) 1e-9)) 1000000.0)))
                       (when (= rr tr) (set! matched (+ matched 1)))
                       (when (> ppm max-ppm) (set! max-ppm ppm)))
                     (loop (+ b 1)))))
         (mc-pct (inexact->exact (round (min (.@ q-pp mincore-after-prefetch-pct)
                                             (.@ g-pp mincore-after-prefetch-pct)))))
         (sv-pct (inexact->exact (round (.@ tk plane1-io-saving-pct))))
         (ev-tot (+ (.@ q-pp evicted-cold-pages) (.@ g-pp evicted-cold-pages)))
         (nan    (+ (.@ q-pp nan-inf) (.@ g-pp nan-inf) (.@ tk nan-inf)))
         (ok69   (predictive-5d-contract-admitted?
                   0 2 mc-pct ev-tot sv-pct (.@ tk plane0-recompute-ops)
                   matched wave (inexact->exact (round max-ppm)) nan)))
    (displayln "[STAGE-3 5D Bit-Plane Progressive Top-K Refinement (22,528 rows, K=" topk ", B=" wave ")]"
               " ref_Q4_0=" (fmt2 (.@ ref wall-ms)) " ms"
               " | Plane-0=" (fmt2 (.@ tk plane0-ms)) " ms + TopK_Plane1=" (fmt2 (.@ tk refine-ms)) " ms"
               " = " (fmt2 (.@ tk total-ms)) " ms (" (fmt2 (/ (.@ ref wall-ms) (.@ tk total-ms))) "x)")
    (displayln "  unique_cand_rows=" (.@ tk unique-cand-rows) "/" eval-r
               " | Plane-1 I/O saved=" (fmt2 (.@ tk plane1-io-saving-pct)) "%"
               " | plane0_recomp=" (.@ tk plane0-recompute-ops)
               " | EXACT_ARGMAX=" matched "/" wave
               " | top1_parity=" (fmt4 max-ppm) " ppm")
    (let ((aud (memory-audit-4metric #f 4096)))
      (displayln "[STAGE-4 Formal REQ-IDWR-69 Contract] req69=" ok69
                 " phys=" (cdr (assq 'phys-footprint-mb aud)) " MiB resident=" (cdr (assq 'resident-mb aud)) " MiB"
                 " headroom=" (cdr (assq 'darwin-headroom-mb aud)) " MiB nan=" nan))
    (unless (and ok69 (= matched wave) (< max-ppm 1.0) (>= sv-pct 85) (>= mc-pct 90) (= nan 0))
      (error "REQ-IDWR-69 verification assertion failed!"
             (list ok69: ok69 matched: matched max-ppm: max-ppm sv-pct: sv-pct mc-pct: mc-pct)))
    (displayln "HARNESS-OK")))

(run-req69-live-suite!)
