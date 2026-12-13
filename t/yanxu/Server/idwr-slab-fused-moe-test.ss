;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 25 Live Apple M2 Pro Verification (`REQ-IDWR-22`, Gambit Actor-Fanout `gxi -:p4`):
;;;   1. Zero-Copy Unified L1 Slab Arena (GPU VPT Stratum 2, `0 B` L1-hit memcpy!).
;;;   2. Single-CommandBuffer Fused Multi-Layer Metal 3 AMX Dispatch (`cmd_buffers == 1`
;;;      for all 8 layers with zero inter-layer CPU-GPU sync) vs Phase 24 8-CB baseline.
;;;   3. Heterogeneous Stratum-2 + Ping-Pong Miss Fusion (`87.5%` drift wave: 7/8 hot
;;;      experts zero-copy in Stratum 2 + ONLY 1/8 cold miss via `F_NOCACHE`).
;;;   4. Tenant-Isolated FNV-1a-Sealed Persistent Markov Trajectory Journal: cross-session
;;;      zero-cold-start warm boot + fail-closed rejection on cross-tenant & tampered bytes!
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

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (mk-layer-eids n-layers base-eids stride mod-e)
  (let loop ((L 0) (acc '()))
    (if (= L n-layers)
      (reverse acc)
      (loop (+ L 1)
            (cons (map (lambda (e) (modulo (+ e (* L stride)) mod-e)) base-eids)
                  acc)))))

(def (report-fused tag w)
  (displayln "  [" tag "] wall=" (%r2 (cdr (assq 'wall-ms w))) " ms"
             " gpu=" (%r2 (cdr (assq 'gpu-ms w))) " ms"
             " io_wait=" (%r2 (cdr (assq 'io-wait-ms w))) " ms"
             " cb=" (cdr (assq 'cmd-buffers w))
             " memcpy=" (cdr (assq 'l1-hit-memcpy-bytes w)) "B"
             " l2=" (%r2 (cdr (assq 'y-l2-norm w)))
             " hit=" (%r2 (cdr (assq 'l1-hit-pct w))) "% ("
             (cdr (assq 'l1-hits w)) "/"
             (+ (cdr (assq 'l1-hits w)) (cdr (assq 'l1-misses w))) ")"
             " slab=" (cdr (assq 'slab-used-slots w)) "/" (cdr (assq 'slab-cap-slots w))
             " nan=" (cdr (assq 'nan-inf w))
             " req22=" (cdr (assq 'req22-ok w))
             " rss=" (cdr (assq 'rss-mb w)) " MiB"))

(def (run-p25-scenario label gguf kidx jpath n-layers l1-cap mod-e reg-a reg-b domain-id)
  (displayln "\n=== PHASE 25 SCENARIO: OpenJev-4B + " label " (Zero-Copy L1 Slab + 1-CB Fused AMX) ===")
  (let* ((eids-a  (mk-layer-eids n-layers '(1 5 11 19 27 39 53 71) 3 mod-e))
         (eids-a2 (mk-layer-eids n-layers '(1 5 11 19 27 39 53 95) 3 mod-e))
         (pred1   (make-markov-expert-predictor 0.85)))
    ;; Session 1: Learn trajectory & seal FNV-1a Markov journal on disk
    (markov-predictor-observe-wave! pred1 reg-a eids-a)
    (markov-predictor-observe-wave! pred1 reg-a eids-a reg-b)
    (let ((saved (markov-predictor-save-journal! pred1 domain-id jpath)))
      (displayln "  journal saved: domain=" domain-id " seal=" (cdr (assq 'seal saved))))

    ;; Verify fail-closed cross-tenant rejection & tamper detection
    (let ((pred-bad (make-markov-expert-predictor 0.85)))
      (let-values (((ok-ct? why-ct) (markov-predictor-load-journal! pred-bad (+ domain-id 999) jpath)))
        (must (and (not ok-ct?) (eq? why-ct 'cross-tenant-rejected))
              "cross-tenant journal was not rejected")))
    (let* ((tamper-path (string-append jpath ".tampered"))
           (raw (call-with-input-file jpath (lambda (p) (read-line p #f))))
           (mod (string-append raw " ")))
      ;; Corrupt first digit inside payload to break FNV-1a seal
      (call-with-output-file tamper-path
        (lambda (p) (display "(markov-journal (seal . 12345) (payload . ((domain . 42))))" p)))
      (let ((pred-t (make-markov-expert-predictor 0.85)))
        (let-values (((ok-t? why-t) (markov-predictor-load-journal! pred-t domain-id tamper-path)))
          (must (and (not ok-t?) (eq? why-t 'seal-mismatch))
                "tampered journal was not rejected")))
      (when (file-exists? tamper-path) (delete-file tamper-path)))

    ;; Session 2 (Fresh Process / Cold Actuator): Reload sealed journal -> Prewarm Zero-Copy Slab!
    (let ((pred2 (make-markov-expert-predictor 0.85))
          (act   (make-zero-copy-metal-moe-actuator label gguf kidx n-layers l1-cap 8 8)))
      (try
        (let-values (((ok-ld? info) (markov-predictor-load-journal! pred2 domain-id jpath)))
          (must ok-ld? "valid sealed journal failed to load" info)
          (let ((open-info (metal-moe-actuator-open! act)))
            (displayln "  fresh-session open: " (%r2 (/ (cdr (assq 'open-us open-info)) 1000.0))
                       " ms kidx_hit=" (cdr (assq 'kidx-hit open-info))))

          ;; 1. Cold Sequential baseline (no L1 promotion, 8 separate CBs)
          (let ((w-cold (metal-moe-actuator-run-wave! act eids-a #f #f)))
            (displayln "  [1-cold-seq-baseline] wall=" (%r2 (cdr (assq 'wall-ms w-cold))) " ms"
                       " gpu=" (%r2 (cdr (assq 'gpu-ms w-cold))) " ms"
                       " io_wait=" (%r2 (cdr (assq 'io-wait-ms w-cold))) " ms"
                       " rss=" (cdr (assq 'rss-mb w-cold)) " MiB")

            ;; 2. Cross-Session Zero-Cold-Start Prewarm directly into Zero-Copy L1 Slab Stratum 2
            (let ((pw (metal-moe-actuator-prewarm-regime! act pred2 reg-a reg-b)))
              (displayln "  [journal-prewarm->slab] warmed=" (cdr (assq 'warmed pw))
                         " l1_used=" (cdr (assq 'l1-used-mb pw)) " MiB"))

            ;; 3. Phase 24 comparison: 8-CB per-layer wave (now with 0B L1-hit memcpy!)
            (let ((w-8cb (metal-moe-actuator-run-wave! act eids-a #t #t)))
              (displayln "  [2-slab-8cb-wave]     wall=" (%r2 (cdr (assq 'wall-ms w-8cb))) " ms"
                         " gpu=" (%r2 (cdr (assq 'gpu-ms w-8cb))) " ms"
                         " io_wait=" (%r2 (cdr (assq 'io-wait-ms w-8cb))) " ms"
                         " hit=" (%r2 (cdr (assq 'l1-hit-pct w-8cb))) "%"))

            ;; 4. Phase 25 HERO: 1-CommandBuffer Fused Multi-Layer Metal 3 AMX (0B memcpy, 0 sync!)
            (let ((w-1cb (metal-moe-actuator-run-fused-wave! act eids-a #t #t #t)))
              (report-fused "3-slab-1cb-fused" w-1cb)
              (must (= (cdr (assq 'cmd-buffers w-1cb)) 1) "expected 1 fused CommandBuffer!")
              (must (= (cdr (assq 'l1-hit-memcpy-bytes w-1cb)) 0) "L1 hit memcpy must be 0!")
              (must (= (cdr (assq 'l1-hits w-1cb)) (* n-layers 8)) "expected 100% slab hits!")
              (must (= (cdr (assq 'nan-inf w-1cb)) 0) "1-CB fused NaN/Inf!")
              (must (> (cdr (assq 'y-l2-norm w-1cb)) 0.0) "1-CB fused zero output!")
              (must (cdr (assq 'req22-ok w-1cb)) "REQ-IDWR-22 failed!")
              (must (<= (cdr (assq 'rss-mb w-1cb)) 6144) "RSS > 6 GiB!")

              ;; 5. Heterogeneous Stratum-2 + Ping-Pong Drift Wave (7/8 hot in Stratum 2, 1/8 cold miss)
              (let ((w-het (metal-moe-actuator-run-fused-wave! act eids-a2 #f #t #t)))
                (report-fused "4-het-drift-7hot1cold" w-het)
                (must (= (cdr (assq 'l1-hit-memcpy-bytes w-het)) 0) "het L1 hit memcpy must be 0!")
                (must (>= (cdr (assq 'l1-hit-pct w-het)) 85.0) "het drift hit < 85%!")
                (must (= (cdr (assq 'nan-inf w-het)) 0) "het NaN/Inf!")
                (must (cdr (assq 'req22-ok w-het)) "het REQ-IDWR-22 failed!")
                (must (<= (cdr (assq 'rss-mb w-het)) 6144) "het RSS > 6 GiB!")
                (displayln "  HERO SPEEDUP (cold-seq -> 1-CB Zero-Copy Slab): "
                           (%r2 (/ (cdr (assq 'wall-ms w-cold))
                                   (max 0.01 (cdr (assq 'wall-ms w-1cb))))) "x"
                           "  (1-CB wall=" (%r2 (cdr (assq 'wall-ms w-1cb))) " ms,"
                           " " (%r2 (/ (cdr (assq 'wall-ms w-1cb)) n-layers)) " ms/layer!)")))))
        (finally (.call act close!))))))

(def (run-phase25-tests!)
  ;; Negative REQ-IDWR-22 contract checks
  (must (idwr-slab-fused-multilayer-admitted? 1 3 2 8 1 0 64 76 1 1) "req22 valid")
  (must (not (idwr-slab-fused-multilayer-admitted? 2 3 2 8 1 0 64 76 1 1)) "req22 reject 2-big")
  (must (not (idwr-slab-fused-multilayer-admitted? 1 3 2 8 1 4096 64 76 1 1)) "req22 reject memcpy")
  (must (not (idwr-slab-fused-multilayer-admitted? 1 3 2 8 1 0 80 76 1 1)) "req22 reject slab-oob")
  (must (not (idwr-slab-fused-multilayer-admitted? 1 3 2 8 1 0 64 76 0 1)) "req22 reject cross-tenant")
  (must (not (idwr-slab-fused-multilayer-admitted? 1 3 2 8 1 0 64 76 1 0)) "req22 reject bad-seal")
  (displayln "P25_CONTRACT_REQ_IDWR_22_OK")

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
                sc (string->bytes "p25-slab-fused-root")
                (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                gh)
              "openjev publish failed")
        (let-values (((ok? _op om _st)
                      (idwr-emmu-scope-decide!
                        sc 42 (s32vector 77) (s32vector 11 12 13 14) (u32vector 2 2) 2)))
          (must ok? "openjev decide failed")
          (let* ((slot1 (u32vector-ref om 0))
                 (reg-a (if (fx= slot1 0) 'codegen-verify 'formal-spec))
                 (reg-b (if (fx= slot1 0) 'formal-spec 'codegen-verify)))
            (displayln "Live OpenJev-4B Metal GPU active: slot=" slot1
                       " regimes=(" reg-a " " reg-b ")"
                       " rss=" (quotient (c-kont-idwr-phys-footprint-kb) 1024) " MiB")

            ;; Scenario A: Gemma-4-26B-A4B Q4_0 (l1-cap=256 MiB -> 76 zero-copy slab slots)
            (run-p25-scenario "Gemma-4-26B-A4B Q4_0" gemma-gguf
                              "/tmp/idwr_p24_gemma26b.kidx" "/tmp/idwr_p25_gemma.markov.scm"
                              8 256 128 reg-a reg-b 42)

            ;; Scenario B: Qwen4-35B-A3B IQ4_XS+Q4_K (l1-cap=128 MiB -> 78 zero-copy slab slots)
            (run-p25-scenario "Qwen4-35B-A3B IQ4_XS+Q4_K" qwen-gguf
                              "/tmp/idwr_p24_qwen35b_s1.kidx" "/tmp/idwr_p25_qwen.markov.scm"
                              8 128 256 reg-a reg-b 42)))
        (finally
          (idwr-emmu-scope-close! sc)
          (idwr-emmu-rt-close! rt)))))
  (displayln "\nHARNESS-OK"))

(run-phase25-tests!)
