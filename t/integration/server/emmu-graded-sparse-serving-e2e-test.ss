;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware E2E, Red-Team & 8x Actor-Fanout Stress Test for ADR-0115:
;;;   13-Lever Graded-K & Block-Sparse-DN Mega-Wave Engine x Online Fixed-Point
;;;   Integer EMA Self-Calibrating Multi-Session Serving Plane
;;;   (`t/integration/server/emmu-graded-sparse-serving-e2e-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/tiered-pyramid-ring
        :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave
        :tao3k/kontinuum/runtime/emmu-kv/graded-sparse-serving
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export emmu-graded-sparse-serving-e2e-test)

(def (%mk-test-wave n-reqs seq-len hdim)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs #xBEEF0115))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.08)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t 48) (+ 10 t) (+ 10000 (* r 128) t)))
                   (is-prot (or (< t 2) (= (modulo t 32) 0))))
              (u32vector-set! toks idx tid)
              (when is-prot
                (let ((w (arithmetic-shift idx -5))
                      (b (bitwise-and idx 31)))
                  (u32vector-set! spine w
                    (bitwise-ior (u32vector-ref spine w) (arithmetic-shift 1 b)))))
              (f32vector-set! surp idx (if is-prot 0.95 0.05))
              (let loop-d ((d 0))
                (when (< d hdim)
                  (f32vector-set! x (+ (* idx hdim) d)
                    (* 0.04 (sin (+ (* 0.13 tid) (* 0.07 d)))))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def emmu-graded-sparse-serving-e2e-test
  (test-suite "ADR-0115 13-Lever Graded-K + Block-Sparse-DN & Self-Calibrating EMA Serving Plane"

    (test-case "Live caps, ADR-0124 F7 strict fixnum coercion & 13-Lever Audit-Exact Closure"
      (check (emmu-has-graded-sparse-serving?) => #t)
      (check (graded-sparse-serving-caps) => 31)
      ;; ADR-0124 F7 remediation: tiered-pyramid-ring-caps strictly returns fixnum
      (check (fixnum? (tiered-pyramid-ring-caps)) => #t)
      (check (emmu-has-tiered-pyramid-ring?) => #t)
      ;; Nominal 13-lever plan enables both Graded-K and Block-Sparse DN
      (let* ((pol-nom (make-graded-sparse-serving-policy
                        conv-skip-tau-bps: 2000 graded-k-ceil-bps: 6500 graded-k-floor: 2
                        dn-block-energy-mass-bps: 9000 dn-min-active-blocks: 2))
             (p-nom   (plan-13lever-graded-sparse-wave pol-nom 4 256 use-compact-act?: #t))
             (p-nocmp (plan-13lever-graded-sparse-wave pol-nom 4 256 use-compact-act?: #f))
             (pol-aud (make-graded-sparse-serving-policy audit-exact?: #t))
             (p-aud   (plan-13lever-graded-sparse-wave pol-aud 4 256 use-compact-act?: #t)))
        (check (cdr (assq 'use-graded-k? p-nom)) => #t)
        (check (cdr (assq 'use-blk-sparse-dn? p-nom)) => #t)
        (check (cdr (assq 'eff-graded-ceil-bps p-nom)) => 6500)
        (check (cdr (assq 'eff-dn-mass-bps p-nom)) => 9000)
        ;; Without compact-act, both levers close safely
        (check (cdr (assq 'use-graded-k? p-nocmp)) => #f)
        (check (cdr (assq 'use-blk-sparse-dn? p-nocmp)) => #f)
        (check (cdr (assq 'eff-dn-mass-bps p-nocmp)) => 10000)
        ;; Audit-Exact strictly closes all 13 sparse/quantized levers
        (check (cdr (assq 'audit-closure-locked? p-aud)) => #t)
        (check (cdr (assq 'eff-conv-tau-bps p-aud)) => 0)
        (check (cdr (assq 'eff-graded-ceil-bps p-aud)) => 0)
        (check (cdr (assq 'eff-graded-floor p-aud)) => 0)
        (check (cdr (assq 'eff-dn-mass-bps p-aud)) => 10000)))

    (test-case "Deterministic Fixed-Point Integer EMA Calibration & CEGAR Margin Auto-Tightening"
      ;; Exact fixed point, monotonicity, and crossover adaptation
      (check (ema-update-us 3200 3200 1 10000000) => 3200)
      (check (ema-update-us 150 3550 0 10000000) => 1000)
      (check (<= (ema-update-us 1000 500 0 10000000)
                 (ema-update-us 1000 2000 0 10000000)) => #t)
      (let* ((pol (make-graded-sparse-serving-policy
                    min-margin-milli: 100 max-margin-milli: 1200
                    step-up-milli: 150 step-down-milli: 50
                    target-dirty-bps: 500 relax-streak-min: 2))
             (st  (make-online-ema-telemetry-state
                    init-gpu-us: 3200 init-lmhead-us: 150 init-spawn-us: 1500
                    init-margin-milli: 300)))
        ;; Wave 1: small LM-Head (150 us) -> inline
        (update-online-ema-telemetry! st 3200 150 1500)
        (let ((d1 (select-calibrated-ema-dispatch pol st)))
          (check (cdr (assq 'dispatch-mode d1)) => 'inline))
        ;; Waves 2..6: large LM-Head (4000 us) -> EMA climbs above spawn (1500 us) -> async-overlap!
        (let lp ((i 0))
          (when (< i 6)
            (update-online-ema-telemetry! st 3200 4000 1500)
            (lp (+ i 1))))
        (let ((d2 (select-calibrated-ema-dispatch pol st)))
          (check (cdr (assq 'dispatch-mode d2)) => 'async-overlap)
          (check (<= (cdr (assq 'chosen-cost-us d2)) (cdr (assq 'inline-cost-us d2))) => #t))
        ;; Excess dirty rate (4/32 = 1250 bps > 500 bps) -> tightens margin 300 -> 450
        (let ((m1 (adapt-cegar-margin! pol st 32 4)))
          (check (cdr (assq 'action m1)) => 'tighten)
          (check (cdr (assq 'next-margin-milli m1)) => 450))
        ;; Clean streak 1 -> hold; Clean streak 2 (>= relax-streak-min=2) -> relax 450 -> 400
        (let ((m2 (adapt-cegar-margin! pol st 32 0))
              (m3 (adapt-cegar-margin! pol st 32 0)))
          (check (cdr (assq 'action m2)) => 'hold)
          (check (cdr (assq 'action m3)) => 'relax)
          (check (cdr (assq 'next-margin-milli m3)) => 400))
        ;; Audit-Exact strictly locks margin to max (1200) and dispatch to inline
        (let* ((pol-aud (make-graded-sparse-serving-policy audit-exact?: #t))
               (da      (select-calibrated-ema-dispatch pol-aud st))
               (ma      (adapt-cegar-margin! pol-aud st 32 0)))
          (check (cdr (assq 'dispatch-mode da)) => 'inline)
          (check (cdr (assq 'action ma)) => 'audit-lock)
          (check (cdr (assq 'next-margin-milli ma)) => 1200))))

    (test-case "Live Metal 3 13-Lever Graded-K + K64 Block-Sparse-DN Hardware Execution & Audit Closure"
      ;; Compact engine for 8-worker parallel RAM safety
      (let* ((n-layers 4) (n-experts 32) (hdim 256) (sffn 256) (shffn 128)
             (n-reqs 8) (seq-len 64) (b-log (* n-reqs seq-len))
             (czw-pol (make-convergence-zerospill-wave-policy
                        n-waves: 2 n-banks: 2 shallow-layers: 1 mid-end-layer: 2
                        n-hot-experts: 8 min-hot-floor: 4
                        min-pyramid-b-uniq: 256 conv-skip-tau-bps: 2000 conv-max-skip-streak: 2
                        ram-budget-mib: 256 min-headroom-mib: 256))
             (gss-nom (make-graded-sparse-serving-policy
                        conv-skip-tau-bps: 2000 conv-max-skip-streak: 2
                        graded-k-ceil-bps: 6500 graded-k-floor: 2
                        dn-block-energy-mass-bps: 9000 dn-min-active-blocks: 2))
             (gss-aud (make-graded-sparse-serving-policy audit-exact?: #t))
             (eng (open-convergence-zerospill-wave-engine
                    n-layers n-experts hdim sffn shffn b-log 4 czw-pol)))
        (dynamic-wind
          void
          (lambda ()
            (let-values (((x t d s sp sr) (%mk-test-wave n-reqs seq-len hdim)))
              (let* ((y-nom (make-f32vector (* b-log hdim) 0.0))
                     (r-nom (execute-13lever-graded-sparse-ring!
                              eng gss-nom x t d s sp sr y-nom
                              n-waves: 2 n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                              layer-start: 0 layer-count: n-layers
                              shallow-layers: 1 mid-end-layer: 2
                              tenant-domain: 7 n-hot-experts: 8 base-epoch: 1))
                     (y-aud (make-f32vector (* b-log hdim) 0.0))
                     (r-aud (execute-13lever-graded-sparse-ring!
                              eng gss-aud x t d s sp sr y-aud
                              n-waves: 2 n-banks: 2 n-reqs: n-reqs seq-len: seq-len
                              layer-start: 0 layer-count: n-layers
                              shallow-layers: 1 mid-end-layer: 2
                              tenant-domain: 7 n-hot-experts: 8 base-epoch: 10)))
                ;; Nominal 13-lever live Metal 3 assertions
                (check (> (gss-13lever-exec-result-eff-tok-per-sec r-nom) 0.0) => #t)
                (check (gss-13lever-exec-result-prot-bypasses r-nom) => 0)
                (check (gss-13lever-exec-result-nan-count r-nom) => 0)
                (check (gss-13lever-exec-result-eff-graded-ceil-bps r-nom) => 6500)
                (check (gss-13lever-exec-result-eff-dn-mass-bps r-nom) => 9000)
                ;; Audit-Exact total closure assertions
                (check (gss-13lever-exec-result-prot-bypasses r-aud) => 0)
                (check (gss-13lever-exec-result-nan-count r-aud) => 0)
                (check (gss-13lever-exec-result-eff-conv-tau-bps r-aud) => 0)
                (check (gss-13lever-exec-result-eff-graded-ceil-bps r-aud) => 0)
                (check (gss-13lever-exec-result-eff-dn-mass-bps r-aud) => 10000))))
          (lambda () (close-convergence-zerospill-wave-engine! eng)))))

    (test-case "Live IoC HTTP /v1/emmu/sessions/wave + /telemetry & Red-Team Fail-Closed Gates"
      (reset-emmu-session-telemetry!)
      ;; Nominal wave + telemetry inspection
      (let-values (((st1 ct1 b1)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/wave"
                      "{\"tenant_domain\":42,\"n_reqs\":32,\"seq_len\":128,\"vocab_size\":16384,\"top_k\":4,\"sparse_ffn_dim\":512,\"obs_gpu_us\":3100,\"obs_lmhead_us\":150,\"obs_spawn_us\":1500,\"dirty_count\":4,\"req_cand_lists\":[[1,2,3,4]]}")))
        (check st1 => 200)
        (let ((j1 (tl-parse-json b1)))
          (check (hash-get j1 "ok") => #t)
          (check (hash-get j1 "dispatch_mode") => "inline")
          (check (hash-get j1 "use_graded_k") => #t)
          (check (hash-get j1 "use_blk_sparse_dn") => #t)
          (check (hash-get j1 "cegar_margin_action") => "tighten")
          (check (hash-get j1 "cegar_next_margin_milli") => 450)))
      ;; GET telemetry reflects exact updated state
      (let-values (((st2 ct2 b2)
                    (dispatch-emmu-unified-wave-route
                      "GET" "/v1/emmu/sessions/telemetry?tenant_domain=42" "")))
        (check st2 => 200)
        (let ((j2 (tl-parse-json b2)))
          (check (hash-get j2 "ok") => #t)
          (check (hash-get j2 "initialized") => #t)
          (check (hash-get j2 "waves_observed") => 1)
          (check (hash-get j2 "ema_gpu_us") => 3100)
          (check (hash-get j2 "cur_margin_milli") => 450)))
      ;; Adversarial Red-Team fail-closed rejections
      (let-values (((s403 ct0 b0)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/wave"
                      "{\"tenant_domain\":0,\"req_cand_lists\":[[1]]}")))
        (check s403 => 403))
      (let-values (((s403g ct1 b1)
                    (dispatch-emmu-unified-wave-route
                      "GET" "/v1/emmu/sessions/telemetry?tenant_domain=0" "")))
        (check s403g => 403))
      (let-values (((s422e ct2 b2)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/wave"
                      "{\"tenant_domain\":7,\"req_cand_lists\":[]}")))
        (check s422e => 422))
      (let-values (((s422g ct3 b3)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/wave"
                      "{\"tenant_domain\":7,\"top_k\":4,\"graded_k_floor\":4,\"graded_k_ceil_bps\":6500,\"req_cand_lists\":[[1]]}")))
        (check s422g => 422))
      (let-values (((s429 ct4 b4)
                    (dispatch-emmu-unified-wave-route
                      "POST" "/v1/emmu/sessions/wave"
                      "{\"tenant_domain\":7,\"os_pressure_level\":3,\"req_cand_lists\":[[1]]}")))
        (check s429 => 429)))

    (test-case "8x Actor-Fanout Concurrent Multi-Tenant Session EMA Calibration (1W == 8W Exact)"
      (reset-emmu-session-telemetry!)
      (let* ((threads
              (let loop ((i 1) (acc '()))
                (if (> i 8)
                    (reverse acc)
                    (let ((tid (+ 100 i)))
                      (loop (+ i 1)
                            (cons
                             (thread-start!
                              (make-thread
                               (lambda ()
                                 (let lp ((w 0))
                                   (when (< w 5)
                                     (let-values (((st ct bd)
                                                   (dispatch-emmu-unified-wave-route
                                                     "POST" "/v1/emmu/sessions/wave"
                                                     (string-append
                                                       "{\"tenant_domain\":" (number->string tid)
                                                       ",\"obs_gpu_us\":3200,\"obs_lmhead_us\":200,\"obs_spawn_us\":1500,\"dirty_count\":0,\"req_cand_lists\":[[1,2]]}"))))
                                       (unless (= st 200) (error "concurrent wave failed" st)))
                                     (lp (+ w 1))))
                                 tid)))
                             acc))))))
             (done (map thread-join! threads)))
        (check (length done) => 8)
        ;; Verify every tenant has bit-exact EMA (3200, 200, 1500), 5 waves, and relaxed margin 250!
        (for-each
          (lambda (tid)
            (let-values (((st _ body)
                          (dispatch-emmu-unified-wave-route
                            "GET" (string-append "/v1/emmu/sessions/telemetry?tenant_domain=" (number->string tid)) "")))
              (check st => 200)
              (let ((j (tl-parse-json body)))
                (check (hash-get j "waves_observed") => 5)
                (check (hash-get j "ema_gpu_us") => 3200)
                (check (hash-get j "ema_lmhead_us") => 200)
                (check (hash-get j "cur_margin_milli") => 250))))
          done)))))
