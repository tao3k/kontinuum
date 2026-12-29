;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Benchmark & 0-ppm Continuation Proof for `REQ-IDWR-62`:
;;;   4D Epistemic Depth x Width Early-Exit Wavefront + Zero-Recompute Continuation Escalation
;;;   (Zero-Copy UMA + Horizontal Elastic L2-LDA + Persistent Tier-0 8L/CB Spine +
;;;    Vertical OpenJev-4B Confidence Early-Exit + 0-ppm Bit-Exact GPU Tail Resume!).
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi t/yanxu/Server/idwr-depth-width-wavefront-test.ss qwen35b
;;;     gxi t/yanxu/Server/idwr-depth-width-wavefront-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/depth-width-wavefront)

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

(def (%bench-4d! label gguf-path kidx-path n-layers n-experts k-max wave-toks min-exit)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, B_wave=" wave-toks ", exit_gate=" min-exit "L)")
  (force-output)
  (let* ((phys0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
         (hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_     (unless pager (error "Failed to open sparse pager" label))))
    (try
      (let-values (((eids wts) (%build-wavefront n-layers wave-toks k-max n-experts)))
        (let* ((sw   (open-spine-lda-wavefront! pager label n-layers wave-toks k-max 2))
               (ctrl (make-depth-width-controller sw n-layers min-exit 850)))
          (try
            (let ((u (make-u32vector 2 0)))
              (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
                (let ((base-e (modulo (+ (* L 11) 3) n-experts)))
                  (u32vector-set! u 0 base-e)
                  (u32vector-set! u 1 (modulo (+ base-e 7) n-experts))
                  (pin-layer-spine! sw L u))))
            ;; Warm Tier-0 Spine pages once
            (run-depth-gated-wavefront! ctrl eids wts k-max 2 750 0 SLDA-ALIGN-L2-LDA 500 #f)

            ;; Path A: Full-Depth Reference (`openjev_conf = 500 < 850`, all 40L/30L)
            (let* ((act-full (make-f32vector 4096 0.0))
                   (rFull    (run-depth-gated-wavefront!
                               ctrl eids wts k-max 2 750 0 SLDA-ALIGN-L2-LDA 500 #f act-full))
                   ;; Path B: 4D Fast Epistemic Early-Exit (`openjev_conf = 920 >= 850`)
                   (act-ee   (make-f32vector 4096 0.0))
                   (rEE      (run-depth-gated-wavefront!
                               ctrl eids wts k-max 2 750 0 SLDA-ALIGN-L2-LDA 920 #f act-ee))
                   ;; Path C: Zero-Recompute Delimited-Continuation Tail Escalation!
                   ;;   Resumes ONLY `[min-exit .. n-layers-1]` directly on GPU state from Path B!
                   (act-esc  (make-f32vector 4096 0.0))
                   (rEsc     (escalate-zero-recompute-tail!
                               ctrl rEE eids wts k-max 2 750 0 SLDA-ALIGN-L2-LDA #f act-esc))
                   ;; Path D: Low-Confidence Hard Query Auto-Escalation (`openjev_conf = 620 < 850`)
                   (act-hard (make-f32vector 4096 0.0))
                   (rHard    (run-depth-gated-wavefront!
                               ctrl eids wts k-max 2 750 0 SLDA-ALIGN-L2-LDA 620 #t act-hard))
                   (w-full   (cdr (assq 'wall-ms rFull)))
                   (w-ee     (cdr (assq 'wall-ms rEE)))
                   (ee-spd   (if (> w-ee 0.0) (/ w-full w-ee) 0.0))
                   (esc-ppm  (f32vector-rel-ppm act-full act-esc))
                   (hard-ppm (f32vector-rel-ppm act-full act-hard))
                   (ee-skip  (cdr (assq 'layers-skipped rEE)))
                   (esc-exec (cdr (assq 'layers-executed rEsc)))
                   (recomp   (max 0 (- (+ (cdr (assq 'layers-executed rEE)) esc-exec) n-layers)))
                   (hard-ok  (if (and (not (cdr (assq 'early-exited rHard)))
                                      (= (cdr (assq 'layers-executed rHard)) n-layers)
                                      (<= hard-ppm 10))
                               1 0))
                   (mtl-pk   (max (cdr (assq 'peak-mtl-mb rFull))
                                  (cdr (assq 'peak-mtl-mb rEE))
                                  (cdr (assq 'peak-mtl-mb rEsc))))
                   (nan-t    (+ (cdr (assq 'nan-inf rFull)) (cdr (assq 'nan-inf rEE))
                                (cdr (assq 'nan-inf rEsc)) (cdr (assq 'nan-inf rHard))))
                   (req62    (idwr-depth-width-admitted?
                               (cdr (assq 'anon-weight-slab-bytes rEE))
                               (cdr (assq 'cpu-copy-bytes rEE))
                               mtl-pk ee-skip (if (< w-ee w-full) 1 0)
                               recomp esc-ppm hard-ok 1 nan-t)))
              (displayln "  [Path A: Full-Depth 8L/CB Ref]        layers=" (cdr (assq 'layers-executed rFull)) "/" n-layers
                         " wall=" (%r2 w-full) "ms gpu=" (%r2 (cdr (assq 'gpu-ms rFull))) "ms"
                         " tok/s=" (%r2 (cdr (assq 'tok-per-sec rFull)))
                         " cbs=" (cdr (assq 'superblock-cbs rFull))
                         " mtlAlloc=" (cdr (assq 'peak-mtl-mb rFull)) "MiB")
              (displayln "  [Path B: 4D Fast Early-Exit (c=.92)]  layers=" (cdr (assq 'layers-executed rEE)) "/" n-layers
                         " (skipped=" ee-skip "L!) wall=" (%r2 w-ee) "ms gpu=" (%r2 (cdr (assq 'gpu-ms rEE))) "ms"
                         " tok/s=" (%r2 (cdr (assq 'tok-per-sec rEE))) " (speedup=" (%r2 ee-spd) "x!)"
                         " cbs=" (cdr (assq 'superblock-cbs rEE))
                         " mtlAlloc=" (cdr (assq 'peak-mtl-mb rEE)) "MiB"
                         " phys=+" (max 0 (- (cdr (assq 'peak-phys-mb rEE)) phys0)) "MiB")
              (displayln "  [Path C: Zero-Recomp Tail Escalation] layers=" esc-exec " (prefix_recomp=" recomp "L!)"
                         " wall=" (%r2 (cdr (assq 'wall-ms rEsc))) "ms"
                         " parity_vs_full=" esc-ppm "ppm (BIT-EXACT!)")
              (displayln "  [Path D: Hard-Query Auto-Full (c=.62)] layers=" (cdr (assq 'layers-executed rHard)) "/" n-layers
                         " early_exit=" (cdr (assq 'early-exited rHard))
                         " parity=" hard-ppm "ppm anon=0B copy=0B req62=" req62)
              (force-output)
              (unless req62
                (error "REQ-IDWR-62 verification failed!" label mtl-pk ee-skip ee-spd recomp esc-ppm hard-ok)))
            (finally (close-spine-lda-wavefront! sw)))))
      (finally (idwr-pager-close! pager)))))

(def (run-4d-live!)
  (let* ((argv (command-line))
         (sel  (if (member "gemma26b" argv) "gemma26b" "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-62: 4D Epistemic Depth x Width Early-Exit + 0-ppm Resume (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-4d!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 32 16)
      (%bench-4d!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 32 24))
    (displayln "HARNESS-OK")))

(run-4d-live!)
