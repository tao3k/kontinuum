;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 24 Live Apple M2 Pro Test (`REQ-IDWR-21`, Gambit Actor-Fanout `gxi -:p4`):
;;;   End-to-End Zero-Copy `F_NOCACHE` -> `MTLBuffer(bytesNoCopy)` -> REAL Metal 3 AMX
;;;   GPU Sparse MoE Compute (`Q4_0` Gemma-4-26B & mixed `IQ4_XS+Q4_K` Qwen4-35B) +
;;;   Live `OpenJev-4B` Regime-Conditioned `MarkovExpertTrajectoryPredictor.`!
;;;   Strictly enforces Single-Active-Big-MoE (`active_big_models <= 1`) on 32 GB Mac.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/sparse-pager
        :tao3k/kontinuum/server/actor-protocol/idwr-markov-moe-mesh)

(def (must cond msg . args)
  (unless cond
    (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%resolve-path rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) #f
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (mk-layer-eids n-layers base-eids stride mod-e)
  (let loop ((L 0) (acc '()))
    (if (= L n-layers)
      (reverse acc)
      (loop (+ L 1)
            (cons (map (lambda (e) (modulo (+ e (* L stride)) mod-e)) base-eids)
                  acc)))))

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (report-wave tag w)
  (displayln "  [" tag "] wall=" (%r2 (cdr (assq 'wall-ms w))) " ms"
             " gpu=" (%r2 (cdr (assq 'gpu-ms w))) " ms"
             " io_wait=" (%r2 (cdr (assq 'io-wait-ms w))) " ms"
             " l2=" (%r2 (cdr (assq 'y-l2-norm w)))
             " hit=" (%r2 (cdr (assq 'l1-hit-pct w))) "% ("
             (cdr (assq 'l1-hits w)) "/"
             (+ (cdr (assq 'l1-hits w)) (cdr (assq 'l1-misses w))) ")"
             " l1=" (cdr (assq 'l1-used-mb w)) " MiB"
             " evict=" (cdr (assq 'l1-evictions w))
             " nan=" (cdr (assq 'nan-inf w))
             " req21=" (cdr (assq 'req21-ok w))
             " rss=" (cdr (assq 'rss-mb w)) " MiB"))

(def (run-scenario label gguf kidx n-layers l1-cap mod-e expect-h expect-f expect-dt
                   openjev-regime-a openjev-regime-b)
  (displayln "\n=== SCENARIO: OpenJev-4B + " label " (Single-Active-Big-MoE, Real Metal 3 AMX) ===")
  (let* ((act (make-zero-copy-metal-moe-actuator label gguf kidx n-layers l1-cap 8 8))
         (pred (make-markov-expert-predictor 0.85))
         (open-info (metal-moe-actuator-open! act))
         (eids-a (mk-layer-eids n-layers '(1 5 11 19 27 39 53 71) 3 mod-e))
         (eids-b (mk-layer-eids n-layers '(2 8 14 22 33 47 61 77) 5 mod-e))
         (eids-a2 (mk-layer-eids n-layers '(1 5 11 19 27 39 53 95) 3 mod-e)))
    (try
      (displayln "  open: " (%r2 (/ (cdr (assq 'open-us open-info)) 1000.0))
                 " ms kidx_hit=" (cdr (assq 'kidx-hit open-info)))
      ;; 1. Cold Sequential (no overlap, no L1)
      (let ((w-seq (metal-moe-actuator-run-wave! act eids-a #f #f)))
        (report-wave "1-cold-seq" w-seq)
        (must (= (cdr (assq 'hidden-dim w-seq)) expect-h) "hidden_dim mismatch")
        (must (= (cdr (assq 'ffn-dim w-seq)) expect-f) "ffn_dim mismatch")
        (must (= (cdr (assq 'dtype-flags w-seq)) expect-dt) "dtype_flags mismatch")
        (must (= (cdr (assq 'nan-inf w-seq)) 0) "seq NaN/Inf")
        (must (> (cdr (assq 'y-l2-norm w-seq)) 0.0) "seq zero output")
        (must (cdr (assq 'req21-ok w-seq)) "seq req21")
        (must (<= (cdr (assq 'rss-mb w-seq)) 6144) "seq rss > 6GiB")

        ;; 2. Cold Ping-Pong Overlap (E-core F_NOCACHE overlapped with Real Metal 3 AMX)
        (let ((w-ovl (metal-moe-actuator-run-wave! act eids-b #t #t)))
          (report-wave "2-cold-overlap" w-ovl)
          (must (= (cdr (assq 'nan-inf w-ovl)) 0) "ovl NaN/Inf")
          (must (> (cdr (assq 'y-l2-norm w-ovl)) 0.0) "ovl zero output")
          (must (cdr (assq 'req21-ok w-ovl)) "ovl req21")

          ;; 3. Multi-Step OpenJev-4B Regime Trajectory with Online Markov Predictor
          (let* ((traj (metal-moe-actuator-eval-trajectory!
                         act pred
                         (list (list openjev-regime-a eids-a)
                               (list openjev-regime-b eids-b)
                               (list openjev-regime-a eids-a)
                               (list openjev-regime-a eids-a2))))
                 (step3 (cdr (assq 'wave (list-ref traj 2))))
                 (step4 (cdr (assq 'wave (list-ref traj 3)))))
            (report-wave "3-markov-exact" step3)
            (report-wave "4-markov-drift" step4)
            (must (>= (cdr (assq 'l1-hit-pct step3)) 95.0) "markov exact hit < 95%")
            (must (>= (cdr (assq 'l1-hit-pct step4)) 80.0) "markov drift hit < 80%")
            (must (= (cdr (assq 'nan-inf step3)) 0) "step3 NaN/Inf")
            (must (= (cdr (assq 'nan-inf step4)) 0) "step4 NaN/Inf")
            (must (<= (cdr (assq 'l1-used-mb step4)) l1-cap) "l1 exceeded cap")
            (must (<= (cdr (assq 'rss-mb step4)) 6144) "rss > 6GiB")
            (displayln "  speedup(seq->markov-exact): "
                       (%r2 (/ (cdr (assq 'wall-ms w-seq))
                               (max 0.01 (cdr (assq 'wall-ms step3))))) "x"
                       "  gpu_exact=" (%r2 (cdr (assq 'gpu-ms step3))) " ms"
                       "  markov_stats=" (markov-predictor-stats pred)))))
      (finally (.call act close!)))))

(def (run-phase24-tests!)
  ;; Negative REQ-IDWR-21 formal contract checks
  (must (idwr-metal-moe-markov-admitted? 1 0 1 0 1 26763264 33554432 100 0) "req21 valid")
  (must (not (idwr-metal-moe-markov-admitted? 2 0 1 0 1 26763264 33554432 100 0)) "req21 reject 2-big")
  (must (not (idwr-metal-moe-markov-admitted? 1 0 1 1 1 13631488 33554432 95 0)) "req21 reject vpt-same-bank")
  (must (not (idwr-metal-moe-markov-admitted? 1 0 1 0 1 40000000 33554432 90 0)) "req21 reject slot-overflow")
  (must (not (idwr-metal-moe-markov-admitted? 1 0 1 0 1 13631488 33554432 100 1)) "req21 reject nan")
  (displayln "P24_CONTRACT_REQ_IDWR_21_OK")

  (let* ((openjev-gguf (%resolve-path ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
         (openjev-head (%resolve-path ".cache/models/openjev-4b/decision_head.safetensors"))
         (gemma-gguf   (%resolve-path ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (qwen-gguf    (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (gemma-kidx   "/tmp/idwr_p24_gemma26b.kidx")
         (qwen-kidx    "/tmp/idwr_p24_qwen35b_s1.kidx"))
    (must (and openjev-gguf openjev-head gemma-gguf qwen-gguf) "missing local GGUF models")

    (let* ((rt (idwr-emmu-rt-open openjev-gguf openjev-head backend: "metal"
                                  max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh (make-u8vector 16 42)))
      (try
        (must (idwr-emmu-scope-publish!
                sc (string->bytes "p24-metal-moe-root")
                (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                gh)
              "openjev publish failed")
        (let-values (((ok? op om _st)
                      (idwr-emmu-scope-decide!
                        sc 42 (s32vector 77) (s32vector 11 12 13 14) (u32vector 2 2) 2)))
          (must ok? "openjev live decide failed")
          (let* ((slot1 (u32vector-ref om 0))
                 (conf1 (f32vector-ref op 20))
                 (reg-a (if (fx= slot1 0) 'codegen-verify 'formal-spec))
                 (reg-b (if (fx= slot1 0) 'formal-spec 'codegen-verify)))
            (displayln "Live OpenJev-4B Metal GPU router active: chosen_slot=" slot1
                       " conf=" (%r2 conf1)
                       " regimes=(" reg-a " " reg-b ")"
                       " rss=" (quotient (c-kont-idwr-phys-footprint-kb) 1024) " MiB")

            ;; Scenario A: Gemma-4-26B-A4B Q4_0 (hidden=2816, ffn=704, Q4_0=0)
            (run-scenario "Gemma-4-26B-A4B Q4_0" gemma-gguf gemma-kidx 8 256 128 2816 704 0
                          reg-a reg-b)

            ;; Scenario B: Qwen4-35B-A3B IQ4_XS + Q4_K (hidden=2048, ffn=512, pack(2,2,3)=197122)
            (run-scenario "Qwen4-35B-A3B IQ4_XS+Q4_K" qwen-gguf qwen-kidx 8 128 256 2048 512 197122
                          reg-a reg-b)))
        (finally
          (idwr-emmu-scope-close! sc)
          (idwr-emmu-rt-close! rt)))))
  (displayln "\nHARNESS-OK"))

(run-phase24-tests!)
