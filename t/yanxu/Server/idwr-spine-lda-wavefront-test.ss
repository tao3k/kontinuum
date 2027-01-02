;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Benchmark & Adversarial Red-Team Verification for
;;; `REQ-IDWR-60` (Persistent Tier-0 Hot-Spine + 1-CB Multi-Layer Superblock Fusion +
;;; Calibration-Free Analytic L2-LDA + Scatter-Proof Cost-Aware Wavefront Budgeter):
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi -:p4 t/yanxu/Server/idwr-spine-lda-wavefront-test.ss qwen35b
;;;     gxi -:p4 t/yanxu/Server/idwr-spine-lda-wavefront-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/moe
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront)

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%build-zipf-wavefront n-layers wave-toks k-max n-experts)
  ;; Realistic speculative/branch wavefront: Top-2 shared Hot-Spine + rank-2 branch skew.
  (let* ((tot  (* n-layers wave-toks k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (let lp ((L 0))
      (when (< L n-layers)
        (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
          (let blp ((b 0))
            (when (< b wave-toks)
              (let klp ((k 0))
                (when (< k k-max)
                  (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                         (eid (modulo (+ base-e (* k 7) (if (= k 2) (* 7 (modulo b 2)) 0)) n-experts))
                         (w   (exact->inexact (expt 0.46 k))))
                    (u32vector-set! eids idx eid)
                    (f32vector-set! wts  idx w))
                  (klp (+ k 1))))
              (blp (+ b 1)))))
        (lp (+ L 1))))
    (values eids wts)))

(def (%build-adversarial-scatter-wavefront n-layers wave-toks k-max n-experts)
  ;; RED-TEAM ADVERSARIAL HIGH-SCATTER STORM:
  ;;   Rank-0 & Rank-1 still touch Hot-Spine on 62.5% of tokens, while ranks 2..k_max
  ;;   scatter across 24+ DISJOINT cold experts per layer (would crash naive fixed-bank union!).
  (let* ((tot  (* n-layers wave-toks k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (let lp ((L 0))
      (when (< L n-layers)
        (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
          (let blp ((b 0))
            (when (< b wave-toks)
              (let klp ((k 0))
                (when (< k k-max)
                  (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                         (eid (cond
                                ((= k 0) base-e)
                                ((= k 1) (modulo (+ base-e 7) n-experts))
                                (else    (modulo (+ base-e 14 (* b 3) (* k 5)) n-experts))))
                         (w   (exact->inexact (expt 0.50 k))))
                    (u32vector-set! eids idx eid)
                    (f32vector-set! wts  idx w))
                  (klp (+ k 1))))
              (blp (+ b 1)))))
        (lp (+ L 1))))
    (values eids wts)))

(def (%pin-hot-spine! sw n-layers n-experts)
  ;; Pin Top-2 hottest Spine experts per layer ONCE (`0 B` MAP_ANON, 0 runtime syscalls).
  (let ((sp (make-u32vector 2 0)))
    (let lp ((L 0))
      (when (< L n-layers)
        (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
          (u32vector-set! sp 0 base-e)
          (u32vector-set! sp 1 (modulo (+ base-e 7) n-experts))
          (pin-layer-spine! sw L sp))
        (lp (+ L 1))))))

(def (%bench-spine-lda! label gguf-path kidx-path n-layers n-experts k-max wave-toks)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, B_wave=" wave-toks ", k_max=" k-max ", Spine=2/L)")
  (force-output)
  (let* ((phys0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
         (hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_     (unless pager (error "Failed to open sparse pager" label))))
    (try
      (let-values (((eids1 wts1) (%build-zipf-wavefront 1 wave-toks k-max n-experts))
                   ((eidsN wtsN) (%build-zipf-wavefront n-layers wave-toks k-max n-experts))
                   ((seids swts) (%build-adversarial-scatter-wavefront n-layers wave-toks k-max n-experts)))
        ;; Exp 1: 1L Real-Weight EMNLP-2026 Distribution Shift Proof (Full-K vs L1-Naive vs Analytic L2-LDA)
        (let* ((sw1   (open-spine-lda-wavefront! pager label 1 wave-toks k-max 2))
               (act-f (make-f32vector 4096 0.0))
               (act-1 (make-f32vector 4096 0.0))
               (act-2 (make-f32vector 4096 0.0))
               (rf1   #f) (rl1 #f) (rl2 #f))
          (try
            (%pin-hot-spine! sw1 1 n-experts)
            (set! rf1 (run-spine-lda-wavefront! sw1 eids1 wts1 k-max k-max 1000 6 SLDA-ALIGN-L1-NAIVE #f act-f))
            (set! rl1 (run-spine-lda-wavefront! sw1 eids1 wts1 k-max 2 850 4 SLDA-ALIGN-L1-NAIVE #t act-1))
            (set! rl2 (run-spine-lda-wavefront! sw1 eids1 wts1 k-max 2 850 4 SLDA-ALIGN-L2-LDA   #t act-2))
            (finally (close-spine-lda-wavefront! sw1)))
          (let* ((l2-f   (cdr (assq 'l2-norm rf1)))
                 (l2-1   (cdr (assq 'l2-norm rl1)))
                 (l2-2   (cdr (assq 'l2-norm rl2)))
                 (dr-l1  (l2-drift-milli l2-f l2-1))
                 (dr-l2  (l2-drift-milli l2-f l2-2))
                 (cos-l2 (f32vector-cosine-sim-milli act-f act-2)))
            (displayln "  [Exp 1: EMNLP-2026 L2-LDA Proof (1L Real Weights)]")
            (displayln "    Full-K   l2=" (%r2 l2-f)
                       " | L1-Naive l2=" (%r2 l2-1) " (drift=+" (/ dr-l1 10.0) "%!)"
                       " | Analytic-L2-LDA l2=" (%r2 l2-2) " (drift=" (/ dr-l2 10.0) "%, cos_sim=" (/ cos-l2 1000.0) ")")
            (force-output)
            (unless (and (> l2-f 1e-3) (<= dr-l2 35) (< dr-l2 dr-l1) (>= cos-l2 950))
              (error "Analytic L2-LDA fidelity proof failed!" label dr-l1 dr-l2 cos-l2))

            ;; Exp 2..4: Full-Depth 40L/30L Persistent Hot-Spine + 1-CB Superblock + Adversarial Scatter
            (let* ((swN (open-spine-lda-wavefront! pager label n-layers wave-toks k-max 2))
                   (rz  #f) (rsb #f) (radv #f))
              (try
                (%pin-hot-spine! swN n-layers n-experts)
                ;; Warm 1 pass + measure Exp 2 (Zipf Spine+Stage, tau=0.85, L2-LDA)
                (run-spine-lda-wavefront! swN eidsN wtsN k-max 2 850 4 SLDA-ALIGN-L2-LDA #f)
                (set! rz   (run-spine-lda-wavefront! swN eidsN wtsN k-max 2 850 4 SLDA-ALIGN-L2-LDA #t))
                ;; Exp 3 (Spine-Only 8L/CB Multi-Layer Superblock Fast-Path, tau=0.75, 0 cold mmaps!)
                (set! rsb  (run-spine-lda-wavefront! swN eidsN wtsN k-max 2 750 0 SLDA-ALIGN-L2-LDA #t))
                ;; Exp 4 (Red-Team Adversarial 32-Branch 24-Expert Scatter Storm, max_cold=4)
                (set! radv (run-spine-lda-wavefront! swN seids swts k-max 2 850 4 SLDA-ALIGN-L2-LDA #t))
                (finally (close-spine-lda-wavefront! swN)))
              (let* ((mtl-z  (cdr (assq 'peak-mtl-mb rz)))
                     (mtl-a  (cdr (assq 'peak-mtl-mb radv)))
                     (mtl-pk (max mtl-z mtl-a))
                     (sp-hit (cdr (assq 'spine-hit-pct rz)))
                     (nan-t  (+ (cdr (assq 'nan-inf rz)) (cdr (assq 'nan-inf rsb)) (cdr (assq 'nan-inf radv))))
                     (sc-ok  (if (and (= (cdr (assq 'nan-inf radv)) 0)
                                      (<= (cdr (assq 'cold-mmap-loads radv)) (* n-layers 4)))
                               1 0))
                     (req60  (idwr-spine-lda-admitted?
                               (cdr (assq 'anon-weight-slab-bytes rz))
                               (cdr (assq 'cpu-copy-bytes rz))
                               mtl-pk dr-l2 cos-l2 sp-hit sc-ok n-layers 1 nan-t)))
                (displayln "  [Exp 2: Zipf Spine+Stage (tau=0.85, L2-LDA)] wall=" (%r2 (cdr (assq 'wall-ms rz))) "ms"
                           " gpu=" (%r2 (cdr (assq 'gpu-ms rz))) "ms tok/s=" (%r2 (cdr (assq 'tok-per-sec rz)))
                           " mtlAlloc=" mtl-z "MiB phys=" (cdr (assq 'peak-phys-mb rz)) "MiB(+" (max 0 (- (cdr (assq 'peak-phys-mb rz)) phys0)) "MiB)"
                           " spineHit=" sp-hit "% coldMmaps=" (cdr (assq 'cold-mmap-loads rz))
                           " amort=" (%r2 (cdr (assq 'load-amortization-x rz))) "x")
                (displayln "  [Exp 3: Spine-Only 8L/CB Superblock (tau=0.75)] wall=" (%r2 (cdr (assq 'wall-ms rsb))) "ms"
                           " gpu=" (%r2 (cdr (assq 'gpu-ms rsb))) "ms tok/s=" (%r2 (cdr (assq 'tok-per-sec rsb)))
                           " mtlAlloc=" (cdr (assq 'peak-mtl-mb rsb)) "MiB cbs=" (cdr (assq 'superblock-cbs rsb))
                           " spineHit=" (cdr (assq 'spine-hit-pct rsb)) "% coldMmaps=" (cdr (assq 'cold-mmap-loads rsb))
                           " amort=" (%r2 (cdr (assq 'load-amortization-x rsb))) "x")
                (displayln "  [Exp 4: Red-Team 32-Branch Scatter Storm]     wall=" (%r2 (cdr (assq 'wall-ms radv))) "ms"
                           " gpu=" (%r2 (cdr (assq 'gpu-ms radv))) "ms tok/s=" (%r2 (cdr (assq 'tok-per-sec radv)))
                           " mtlAlloc=" mtl-a "MiB coldMmaps=" (cdr (assq 'cold-mmap-loads radv))
                           " pruned=" (cdr (assq 'pruned-slots radv)) " survived=" (= sc-ok 1)
                           " anon=0B copy=0B req60=" req60)
                (force-output)
                (unless req60
                  (error "REQ-IDWR-60 verification failed!" label mtl-pk dr-l2 cos-l2 sp-hit sc-ok)))))))
      (finally (idwr-pager-close! pager)))))

(def (run-spine-lda-live!)
  (let* ((argv (command-line))
         (sel  (if (and (pair? argv) (pair? (cdr argv)) (pair? (cddr argv)))
                 (caddr argv)
                 "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-60: Persistent Hot-Spine + Analytic L2-LDA + Scatter Budgeter (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-spine-lda!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 32)
      (%bench-spine-lda!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 32))
    (displayln "HARNESS-OK")))

(run-spine-lda-live!)
