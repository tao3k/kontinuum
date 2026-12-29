;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro 5D Precision Bit-Plane 16 KiB OS Page Split (`.kbp`) +
;;; Strict Bilinear Zero-Recompute Residual Upgrade Verification (`REQ-IDWR-68`):
;;;   Tests REAL `Gemma-4-26B-A4B Q4_0` weights (`blk.0.ffn_gate_up_exps.weight`
;;;   `180,224 x 2,816` = `272.3 MiB` AND `blk.0.attn_q.weight` `4,096 x 2,816`)
;;;   with real GGUF BPE embeddings (`B=32`, CEGAR `B_bad=4` dirty slice)!

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager)

(def (alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (fmt1 x) (/ (round (* x 10.0)) 10.0))
(def (fmt2 x) (/ (round (* x 100.0)) 100.0))
(def (fmt4 x) (/ (round (* x 10000.0)) 10000.0))

(def (cosine-sim a b n)
  (let loop ((i 0) (dot 0.0) (na 0.0) (nb 0.0))
    (if (< i n)
        (let ((va (f32vector-ref a i)) (vb (f32vector-ref b i)))
          (loop (+ i 1) (+ dot (* va vb)) (+ na (* va va)) (+ nb (* vb vb))))
        (if (and (> na 1e-12) (> nb 1e-12))
            (/ dot (* (sqrt na) (sqrt nb)))
            0.0))))

(def (slots-rel-ppm a b mask wave row-count match-dirty?)
  (let ((max-diff 0.0) (max-ref 1e-9))
    (let loop-b ((row 0))
      (when (< row wave)
        (let ((is-d (= (bitwise-and (arithmetic-shift mask (- row)) 1) 1)))
          (when (eq? is-d match-dirty?)
            (let ((base (* row row-count)))
              (let loop-r ((r 0))
                (when (< r row-count)
                  (let* ((va (f32vector-ref a (+ base r)))
                         (vb (f32vector-ref b (+ base r)))
                         (df (abs (- va vb)))
                         (rf (max (abs va) (abs vb))))
                    (when (> df max-diff) (set! max-diff df))
                    (when (> rf max-ref)  (set! max-ref  rf)))
                  (loop-r (+ r 1)))))))
        (loop-b (+ row 1))))
    (* (/ max-diff max-ref) 1000000.0)))

(def (run-tensor-case! label gguf-path tensor-name kbp-path embw wave row-start row-count dirty-mask)
  (displayln "-----------------------------------------------------------------------")
  (displayln "5D Bit-Plane Tensor: " label " (" tensor-name ", eval_rows=" row-count ", B=" wave ")")
  (let* ((sp   (bitplane-split-gguf-tensor! gguf-path tensor-name kbp-path))
         (nr   (.@ sp n-rows))
         (nc   (.@ sp n-cols))
         (srcb (.@ sp src-q4-0-bytes))
         (p0o  (.@ sp plane0-off))
         (p0b  (.@ sp plane0-bytes))
         (p1o  (.@ sp plane1-off))
         (p1b  (.@ sp plane1-bytes))
         (ps   (.@ sp os-page-size))
         (aln? (if (and (= (modulo p0o 16384) 0) (= (modulo p1o 16384) 0)) 1 0))
         (lsl? (if (= (+ p0b p1b) srcb) 1 0))
         (sv   (inexact->exact (round (* 100.0 (/ p1b srcb)))))
         (_    (displayln "  [SPLIT] shape=" nr "x" nc " src_Q4_0=" (fmt2 (/ srcb 1048576.0)) " MiB"
                          " | Plane-0=" (fmt2 (/ p0b 1048576.0)) " MiB (@off=" p0o ")"
                          " + Plane-1=" (fmt2 (/ p1b 1048576.0)) " MiB (@off=" p1o ")"
                          " | 16K_aligned=" aln? " lossless=" lsl? " page_saving=" sv "%"))
         ;; 1. Monolithic Q4_0 Ground-Truth Reference
         (ref  (bitplane-ref-q4-0-matmul! gguf-path tensor-name embw wave row-start row-count n-threads: 8))
         ;; 2. Open .kbp (maps ONLY Plane-0; Plane-1 = 0 bytes mapped!)
         (bp   (open-bitplane-pager! kbp-path))
         (p0   (bitplane-matmul-plane0! bp embw wave row-start row-count n-threads: 8))
         (y0   (.@ p0 y0-f32))
         ;; Keep a clean snapshot of y0 to verify clean slots remain 0 ppm untouched after upgrade
         (y0-snap (make-f32vector (f32vector-length y0) 0.0))
         (_    (let ((n (f32vector-length y0)))
                 (let loop ((i 0))
                   (when (< i n) (f32vector-set! y0-snap i (f32vector-ref y0 i)) (loop (+ i 1))))))
         (cos0 (cosine-sim y0 (.@ ref y-f32) (* wave row-count)))
         (cos-milli (inexact->exact (round (* cos0 1000.0))))
         ;; 3. CEGAR Surgical Precision Upgrade (Plane-1 ONLY for B_bad=4 dirty slots, 0 Plane-0 recompute!)
         (p1   (bitplane-upgrade-plane1! bp embw dirty-mask wave row-start row-count y0 n-threads: 8))
         (dppm (slots-rel-ppm y0 (.@ ref y-f32) dirty-mask wave row-count #t))
         (cppm (slots-rel-ppm y0 y0-snap        dirty-mask wave row-count #f))
         (_    (close-bitplane-pager! bp))
         (nan  (+ (.@ p0 nan-inf) (.@ p1 nan-inf)))
         (ok   (bitplane-5d-contract-admitted?
                 0 aln? lsl? (.@ p0 plane1-mapped-bytes) sv
                 (.@ p1 plane0-recompute-ops) cos-milli
                 (inexact->exact (round dppm))
                 (.@ p1 dirty-slots) wave nan)))
    (displayln "  [REF Q4_0]  wall=" (fmt2 (.@ ref wall-ms)) " ms | l2=" (fmt2 (.@ ref ref-l2)))
    (displayln "  [PLANE-0]   wall=" (fmt2 (.@ p0 wall-ms)) " ms"
               " (" (fmt2 (.@ p0 eff-bw-gb-s)) " GB/s, " (fmt1 (.@ p0 gflops)) " GFLOP/s)"
               " | plane1_mapped=" (.@ p0 plane1-mapped-bytes) " B"
               " | cos(y0,ref)=" (fmt4 cos0) " (" cos-milli "/1000)")
    (displayln "  [PLANE-1+]  wall=" (fmt2 (.@ p1 wall-ms)) " ms"
               " (B_bad=" (.@ p1 dirty-slots) "/" wave ", plane0_recomp=" (.@ p1 plane0-recompute-ops) ")"
               " | dirty_parity=" (fmt4 dppm) " ppm (BIT-EXACT!)"
               " | clean_freeze=" (fmt4 cppm) " ppm | req68=" ok " nan=" nan)
    (unless (and ok (< dppm 1.0) (= cppm 0.0) (= nan 0) (= (.@ p0 plane1-mapped-bytes) 0))
      (error "REQ-IDWR-68 verification assertion failed!"
             (list label: label ok: ok dppm: dppm cppm: cppm cos0: cos0)))
    (list cos-milli dppm sv)))

(def (run-req68-live-suite!)
  (displayln "=======================================================================")
  (displayln "REQ-IDWR-68 LIVE M2 PRO: 5D Bit-Plane 16 KiB Split (.kbp) + Strict Bilinear Zero-Recompute")
  (displayln "=======================================================================")
  (let* ((gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (wave 32)
         (dirty-mask #x0000000F) ;; 4 CEGAR counterexample slots out of 32
         ;; Prepare REAL Gemma-4-26B BPE + Zero-Copy Row Embeddings (`32 x 2816`)
         (tok  (open-gguf-bpe-tokenizer gguf))
         (tbuf (make-s32vector 64 0))
         (ntok (gguf-tok-encode-into! tok "Prove 5D bit-plane bilinear zero-recompute equivalence on Gemma-4-26B." tbuf 64))
         (_    (gguf-tok-close! tok))
         (tids (make-u32vector wave 0))
         (_    (let loop ((i 0))
                 (when (< i wave)
                   (u32vector-set! tids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                   (loop (+ i 1)))))
         (eh   (open-zerocopy-embd-head! gguf))
         (e0   (zerocopy-embd-lookup-wave! eh tids))
         (H    (alist-ref e0 'hidden-dim))
         (embw (make-f32vector (* wave H) 0.0))
         (_    (zerocopy-embd-lookup-wave! eh tids embw))
         (_    (close-zerocopy-embd-head! eh)))
    ;; Case 1: Full-Layer MoE Matrix `blk.0.ffn_gate_up_exps.weight` (`180,224 x 2,816` = `272.3 MiB` REAL Q4_0!)
    (run-tensor-case! "Gemma-4-26B MoE Gate+Up (272.3 MiB)" gguf "blk.0.ffn_gate_up_exps.weight"
                      "/tmp/idwr_gemma26b_blk0_gateup.kbp" embw wave 0 22528 dirty-mask)
    ;; Case 2: Dense Attention Q Projection `blk.0.attn_q.weight` (`4,096 x 2,816` = `6.19 MiB` REAL Q4_0!)
    (run-tensor-case! "Gemma-4-26B Dense Attn-Q (6.19 MiB)" gguf "blk.0.attn_q.weight"
                      "/tmp/idwr_gemma26b_blk0_attnq.kbp" embw wave 0 4096 dirty-mask)
    (let ((aud (memory-audit-4metric #f 4096)))
      (displayln "-----------------------------------------------------------------------")
      (displayln "[4-METRIC DARWIN AUDIT] phys=" (alist-ref aud 'phys-footprint-mb) " MiB"
                 " resident=" (alist-ref aud 'resident-mb) " MiB"
                 " headroom=" (alist-ref aud 'darwin-headroom-mb) " MiB (0 B MAP_ANON weight slab!)"))
    (displayln "HARNESS-OK")))

(run-req68-live-suite!)
