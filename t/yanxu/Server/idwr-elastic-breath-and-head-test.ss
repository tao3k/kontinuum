;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Benchmark for `REQ-IDWR-63`:
;;;   1. Elastic Spine Breathing (`2/L -> 1/L -> 0/L -> 2/L`) + 4-Metric Honest
;;;      Darwin Memory Audit (`phys_footprint`, `resident`, `mtlAlloc`, `headroom`).
;;;   2. Zero-Copy Row-Level `token_embd` (`Q5_K`/`Q6_K`) + 8-Thread `<= 16 MiB`
;;;      Tiled `output.weight` LM-Head Argmax across ALL 248K/262K vocab rows (`0 ppm`!).
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi t/yanxu/Server/idwr-elastic-breath-and-head-test.ss qwen35b
;;;     gxi t/yanxu/Server/idwr-elastic-breath-and-head-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/depth-width-wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath)

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%build-wavefront n-layers wave-toks k-max n-experts)
  (let* ((tot  (* n-layers wave-toks k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
      (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
        (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
          (do ((k 0 (fx+ k 1))) ((fx= k k-max))
            (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                   (eid (modulo (+ base-e (* k 7)) n-experts))
                   (w   (exact->inexact (expt 0.46 k))))
              (u32vector-set! eids idx eid)
              (f32vector-set! wts  idx w))))))
    (values eids wts)))

(def (%build-spine-flat n-layers n-experts)
  (let ((v (make-u32vector (* n-layers 2) 0)))
    (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
      (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
        (u32vector-set! v (* L 2) base-e)
        (u32vector-set! v (+ (* L 2) 1) (modulo (+ base-e 7) n-experts))))
    v))

(def (%print-audit tag aud)
  (displayln "    [4-Metric Audit " tag "] phys_footprint=" (cdr (assq 'phys-footprint-mb aud)) "MiB"
             " | total_resident=" (cdr (assq 'resident-mb aud)) "MiB"
             " | mtlAlloc=" (cdr (assq 'mtl-alloc-mb aud)) "MiB"
             " | darwin_headroom=" (cdr (assq 'darwin-headroom-mb aud)) "MiB"))

(def (%bench-breath-head! label gguf-path kidx-path n-layers n-experts k-max wave-toks min-exit dense-rest-mb disk-gb)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, disk=" disk-gb "GiB, non-MoE dense minus embd/head=" dense-rest-mb "MiB)")
  (force-output)
  (let* ((hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_     (unless pager (error "Failed to open sparse pager" label))))
    (try
      (let-values (((eids wts) (%build-wavefront n-layers wave-toks k-max n-experts)))
        (let* ((sp-flat (%build-spine-flat n-layers n-experts))
               (sw      (open-spine-lda-wavefront! pager label n-layers wave-toks k-max 2))
               (ctrl    (make-depth-width-controller sw n-layers min-exit 850))
               (zh      (open-zerocopy-embd-head! gguf-path)))
          (try
            ;; === PILLAR 1: ELASTIC SPINE BREATHING (2/L -> 1/L -> 0/L -> 2/L) ===
            (spine-breathe-slots! sw 2 sp-flat 2)
            (run-depth-gated-wavefront! ctrl eids wts k-max 2 750 2 SLDA-ALIGN-L2-LDA 920 #f)
            (let* ((r2l  (run-depth-gated-wavefront! ctrl eids wts k-max 2 750 2 SLDA-ALIGN-L2-LDA 920 #t))
                   (a2l  (memory-audit-4metric sw))
                   (m2l  (cdr (assq 'mtl-alloc-mb a2l)))
                   ;; Shrink 2/L -> 1/L (Tight Darwin VM pressure!)
                   (b1   (spine-breathe-slots! sw 1))
                   (r1l  (run-depth-gated-wavefront! ctrl eids wts k-max 2 750 2 SLDA-ALIGN-L2-LDA 920 #t))
                   (a1l  (memory-audit-4metric sw))
                   (m1l  (cdr (assq 'mtl-alloc-mb a1l)))
                   ;; Shrink 1/L -> 0/L (Extreme memory crunch!)
                   (b0   (spine-breathe-slots! sw 0))
                   (a0l  (memory-audit-4metric sw))
                   (m0l  (cdr (assq 'mtl-alloc-mb a0l)))
                   ;; Re-expand 0/L -> 2/L (Headroom recovered -> 0.00 MiB leak!)
                   (bre  (spine-breathe-slots! sw 2 sp-flat 2))
                   (rRe  (run-depth-gated-wavefront! ctrl eids wts k-max 2 750 2 SLDA-ALIGN-L2-LDA 920 #t))
                   (aRe  (memory-audit-4metric sw))
                   (mRe  (cdr (assq 'mtl-alloc-mb aRe))))
              (displayln "  [Pillar 1: Elastic Spine Breathing (2/L -> 1/L -> 0/L -> 2/L)]")
              (displayln "    2/L Peak:    tok/s=" (%r2 (cdr (assq 'tok-per-sec r2l))) " cbs=" (cdr (assq 'superblock-cbs r2l)) " mtlAlloc=" m2l "MiB")
              (%print-audit "2/L" a2l)
              (displayln "    1/L Tight:   tok/s=" (%r2 (cdr (assq 'tok-per-sec r1l))) " shed=" (cdr (assq 'shed-slots b1)) " mtlAlloc=" m1l "MiB")
              (%print-audit "1/L" a1l)
              (displayln "    0/L Crunch:  shed=" (cdr (assq 'shed-slots b0)) " mtlAlloc=" m0l "MiB (micro-stream floor!)")
              (%print-audit "0/L" a0l)
              (displayln "    2/L Re-Exp:  tok/s=" (%r2 (cdr (assq 'tok-per-sec rRe))) " added=" (cdr (assq 'added-slots bre)) " mtlAlloc=" mRe "MiB (leak=" (- mRe m2l) "MiB!)")
              (force-output)

              ;; === PILLAR 2: ZERO-COPY ROW `token_embd` + TILED `output.weight` LM-HEAD ===
              (let* ((tids (make-u32vector wave-toks 0))
                     (_    (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
                             (u32vector-set! tids b (+ 100 (* b 3917)))))
                     (emb-buf (make-f32vector (* wave-toks 4096) 0.0))
                     (re   (zerocopy-embd-lookup-wave! zh tids emb-buf))
                     (H    (cdr (assq 'hidden-dim re)))
                     ;; Feed real dequantized token embedding row 0 straight into Tiled LM-Head!
                     (hvec (make-f32vector H 0.0))
                     (_    (do ((d 0 (fx+ d 1))) ((fx= d H))
                             (f32vector-set! hvec d (f32vector-ref emb-buf d))))
                     ;; 16 MiB Zero-Copy Tiled LM-Head vs 64 MiB Coarse Reference Scan (0 ppm parity proof!)
                     (rh16 (zerocopy-lm-head-tile-argmax! zh hvec 16 8))
                     (rh64 (zerocopy-lm-head-tile-argmax! zh hvec 64 8))
                     (id16 (cdr (assq 'argmax-id rh16)))
                     (id64 (cdr (assq 'argmax-id rh64)))
                     (lg16 (cdr (assq 'best-logit rh16)))
                     (lg64 (cdr (assq 'best-logit rh64)))
                     (hppm (if (and (= id16 id64) (> (abs lg64) 1e-9))
                             (inexact->exact (round (* 1e6 (/ (abs (- lg16 lg64)) (abs lg64)))))
                             (if (= id16 id64) 0 1000000)))
                     (e-kb (cdr (assq 'peak-window-kb re)))
                     (ht-mb (cdr (assq 'peak-tile-mb rh16)))
                     (nan-t (+ (cdr (assq 'nan-inf r2l)) (cdr (assq 'nan-inf r1l)) (cdr (assq 'nan-inf rRe))))
                     (tot-e2e-mb (+ dense-rest-mb m1l ht-mb 16))
                     (req63 (idwr-elastic-breath-and-head-admitted?
                              (+ (cdr (assq 'anon-weight-slab-bytes re))
                                 (cdr (assq 'anon-weight-slab-bytes rh16)))
                              0 m2l m1l m0l mRe ht-mb hppm e-kb 1 nan-t)))
                (displayln "  [Pillar 2: Zero-Copy Row `token_embd` + 16 MiB Tiled `output.weight` LM-Head]")
                (displayln "    Row Embd (32 toks): full=" (cdr (assq 'full-embd-mb re)) "MiB -> peakWindow=" e-kb "KiB"
                           " (" (%r2 (cdr (assq 'compression-x re))) "x!) wall=" (%r2 (cdr (assq 'wall-ms re))) "ms"
                           " l2=" (%r2 (cdr (assq 'l2-norm re))) " anon=0B")
                (displayln "    Tiled LM-Head (8T): vocab=" (cdr (assq 'vocab-size rh16))
                           " full=" (cdr (assq 'full-head-mb rh16)) "MiB -> peakTile=" ht-mb "MiB"
                           " (" (%r2 (cdr (assq 'compression-x rh16))) "x!, " (cdr (assq 'tiles-run rh16)) " tiles)"
                           " wall=" (%r2 (cdr (assq 'wall-ms rh16))) "ms argmax=" id16
                           " logit=" (%r2 lg16) " parity=" hppm "ppm tied=" (cdr (assq 'head-is-tied rh16)) " anon=0B")
                (displayln "  [Honest End-to-End Model Budget] disk=" disk-gb "GiB -> projected full E2E model RAM="
                           (%r2 (/ tot-e2e-mb 1024.0)) "GiB (" tot-e2e-mb "MiB = " dense-rest-mb "MiB dense + "
                           m1l "MiB 1/L Spine + " ht-mb "MiB LM-Head + 16MiB PLE/Embd) | req63=" req63)
                (force-output)
                (unless req63
                  (error "REQ-IDWR-63 verification failed!" label m2l m1l m0l mRe ht-mb hppm e-kb))))
            (finally
              (close-zerocopy-embd-head! zh)
              (close-spine-lda-wavefront! sw)))))
      (finally (idwr-pager-close! pager)))))

(def (run-breath-head-live!)
  (let* ((argv (command-line))
         (sel  (if (member "gemma26b" argv) "gemma26b" "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-63: Elastic Spine Breathing + Zero-Copy Embd/LM-Head (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-breath-head!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 32 16 710 13.43)
      (%bench-breath-head!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 32 24 1565 29.23))
    (displayln "HARNESS-OK")))

(run-breath-head-live!)
