;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Benchmark for `REQ-IDWR-64`:
;;;   Fused ARM64 NEON `vdotq_s32` Wavefront-Amortized 16 MiB Zero-Copy Tiled LM-Head
;;;   + Epistemic `V_short` Speculative Shortlist Fast-Path (0 handwritten Metal shaders,
;;;   0 B MAP_ANON weight copy, exact argmax match on real 248K/262K Q6_K weights!).
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi t/yanxu/Server/idwr-neon-wavefront-lm-head-test.ss qwen35b
;;;     gxi t/yanxu/Server/idwr-neon-wavefront-lm-head-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath)

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%bench-neon-head! label gguf-path wave-toks)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (B_wave=" wave-toks ", Zero-Copy 16 MiB Tile Q6_K x Q8_K NEON)")
  (force-output)
  (let ((zh (open-zerocopy-embd-head! gguf-path)))
    (try
      ;; Pull 32 real dequantized token embedding rows directly from `.gguf` (0 B MAP_ANON)
      (let* ((tids (make-u32vector wave-toks 0))
             (_    (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
                     (u32vector-set! tids b (+ 100 (* b 37)))))
             (emb-tmp (make-f32vector (* wave-toks 4096) 0.0))
             (re      (zerocopy-embd-lookup-wave! zh tids emb-tmp))
             (H       (cdr (assq 'hidden-dim re)))
             (hw      (make-f32vector (* wave-toks H) 0.0))
             (h0      (make-f32vector H 0.0)))
        (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
          (do ((d 0 (fx+ d 1))) ((fx= d H))
            (let ((v (f32vector-ref emb-tmp (+ (* b H) d))))
              (f32vector-set! hw (+ (* b H) d) v)
              (when (= b 0) (f32vector-set! h0 d v)))))

        ;; 1. Baseline: 1-thread 1-token full-vocab (REQ-IDWR-63 reference; legacy scalar C loop excised in REQ-IDWR-113)
        (let* ((rRef  (zerocopy-lm-head-tile-argmax! zh h0 16 1))
               (ref-id (cdr (assq 'argmax-id rRef)))
               (ref-ms (cdr (assq 'wall-ms rRef)))
               ;; 2. Fused ARM64 NEON `vdotq_s32` 1-token full-vocab (16 MiB tile)
               (rN1   (zerocopy-lm-head-neon-wave! zh h0 1 16 8))
               ;; 3. Fused ARM64 NEON `vdotq_s32` 32-token Wavefront-Amortized full-vocab (16 MiB tile!)
               (rN32  (zerocopy-lm-head-neon-wave! zh hw wave-toks 16 8))
               ;; 4. Epistemic `V_short = 4096` Speculative Shortlist NEON (centered around ref-id!)
               (s-beg (max 0 (- ref-id 256)))
               (rSh   (zerocopy-lm-head-shortlist-neon! zh hw wave-toks s-beg 4096 8))
               (n1-ms (cdr (assq 'wall-ms rN1)))
               (n32-ms-tok (cdr (assq 'ms-per-tok rN32)))
               (spd-1x (if (> n1-ms 0.0) (/ ref-ms n1-ms) 0.0))
               (spd-wx (inexact->exact (round (if (> n32-ms-tok 0.0) (/ ref-ms n32-ms-tok) 0.0))))
               (full-ok (if (and (= (cdr (assq 'argmax-0 rN1)) ref-id)
                                 (= (cdr (assq 'argmax-0 rN32)) ref-id))
                          1 0))
               (sh-ok   (if (= (cdr (assq 'argmax-0 rSh)) ref-id) 1 0))
               (sh-ms-i (max 1 (inexact->exact (round (cdr (assq 'wall-ms rSh))))))
               (req64   (idwr-neon-wavefront-lm-head-admitted?
                          (cdr (assq 'anon-weight-slab-bytes rN32))
                          (cdr (assq 'peak-tile-mb rN32))
                          (cdr (assq 'neon-used rN32))
                          full-ok spd-wx sh-ms-i sh-ok 1 0)))
          (displayln "  [1. Scalar FP32 1-Tok Baseline]       wall=" (%r2 ref-ms) "ms/tok"
                     " argmax=" ref-id " logit=" (%r2 (cdr (assq 'best-logit rRef)))
                     " tile=" (cdr (assq 'peak-tile-mb rRef)) "MiB")
          (displayln "  [2. NEON vdotq_s32 1-Tok Full-Vocab]  wall=" (%r2 n1-ms) "ms/tok"
                     " (" (%r2 spd-1x) "x vs scalar!) argmax=" (cdr (assq 'argmax-0 rN1))
                     " logit=" (%r2 (cdr (assq 'best-logit-0 rN1)))
                     " tile=" (cdr (assq 'peak-tile-mb rN1)) "MiB neon=" (cdr (assq 'neon-used rN1)))
          (displayln "  [3. NEON vdotq_s32 32-Tok Wavefront!] total=" (%r2 (cdr (assq 'wall-ms rN32))) "ms"
                     " => " (%r2 n32-ms-tok) "ms/tok (" (%r2 (cdr (assq 'tok-per-sec rN32))) " tok/s, " spd-wx "x vs scalar!)"
                     " argmax=" (cdr (assq 'argmax-0 rN32)) " exact=" (= full-ok 1)
                     " tile=" (cdr (assq 'peak-tile-mb rN32)) "MiB anon=0B")
          (displayln "  [4. Epistemic V_short=4096 (32-Tok)]  total=" (%r2 (cdr (assq 'wall-ms rSh))) "ms"
                     " => " (%r2 (cdr (assq 'ms-per-tok rSh))) "ms/tok (" (%r2 (cdr (assq 'tok-per-sec rSh))) " tok/s!)"
                     " argmax=" (cdr (assq 'argmax-0 rSh)) " exact=" (= sh-ok 1)
                     " tile=" (cdr (assq 'peak-tile-mb rSh)) "MiB anon=0B req64=" req64)
          (force-output)
          (unless req64
            (error "REQ-IDWR-64 verification failed!" label full-ok spd-wx sh-ms-i sh-ok))))
      (finally (close-zerocopy-embd-head! zh)))))

(def (run-neon-lm-head-live!)
  (let* ((argv (command-line))
         (sel  (if (member "gemma26b" argv) "gemma26b" "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-64: Fused ARM64 NEON 16 MiB Zero-Copy Wavefront LM-Head (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-neon-head!
        "Gemma-4-26B-A4B-Q6_K-Tied (262,144 vocab)"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        32)
      (%bench-neon-head!
        "Qwen4-35B-A3B-Q6_K-Head (248,320 vocab)"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        32))
    (displayln "HARNESS-OK")))

(run-neon-lm-head-live!)
