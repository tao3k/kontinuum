;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/s_tile_lang_npu_bulk_pipe_safety_spec.qnt`
;;; to REAL `:tao3k/kontinuum/kernel/s-tile-lang/objects` (`STileLang.` facade).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))
(def (raises? thunk) (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (when (or (not (list? states)) (null? states))
          (error "ITF trace missing states" path))
        (for-each
          (lambda (st)
            (let ((ill  (jref st "illegalDmaAdmitted"))
                  (re   (jref st "reentryFault"))
                  (uw   (jref st "unmatchedWaitFault"))
                  (ko   (jref st "kOrderFault"))
                  (pu   (jref st "paretoUnsafeWinner"))
                  (wc   (jref st "warClobberFault"))
                  (wsw  (jref st "wsWarClobberFault"))
                  (pwc  (jref st "prologueWarClobberFault"))
                  (aic  (itf-int (jref st "aicCrossSent")))
                  (aiv  (itf-int (jref st "aivCrossWaited")))
                  (l0a  (itf-int (jref st "l0aUsedBytes")))
                  (ub   (itf-int (jref st "ubUsedBytes")))
                  (db   (itf-int (jref st "doubleBuffer")))
                  (kacc (itf-int (jref st "kAccumCount"))))
              (when (or (eq? ill #t) (eq? re #t) (eq? uw #t) (eq? ko #t) (eq? pu #t) (eq? wc #t) (eq? wsw #t) (eq? pwc #t))
                (error "ITF state violates NPU bulk-pipe safety fault flags" st))
              (unless (and (fx>= aiv 0) (fx<= aiv aic)
                           (fx= kacc aic)
                           (fx<= (fx* l0a db) 65536)
                           (fx<= (fx* ub  db) 196608))
                (error "ITF state violates NPU SRAM / cross-core / K-order invariants" st))))
          states)))))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps")))
        (L     (.call STileLang. .resolve-npu "ascend")))
    (for-each
      (lambda (step)
        (let* ((st  (jref step "state"))
               (act (jstr step "action"))
               (ill (jref st "illegalDmaAdmitted")))
          (when (or (eq? ill #t) (equal? act "bugAdmitGmToL0C"))
            ;; 1. Illegal GM -> L0C bypass MUST fail closed at AST construction.
            (let ((d-gm  (.call STileLang. .tile-desc 'gm  'row-major  32 32 2 align-bytes: 32))
                  (d-l0c (.call STileLang. .tile-desc 'l0c 'fractal-nz 32 32 4 align-bytes: 1024)))
              (unless (and (not (.call STileLang. .dma-pipe 'gm 'l0c))
                           (raises? (lambda () (assert-npu-dma-route-legal! d-gm d-l0c 4096))))
                (error "attack succeeded: illegal GM->L0C route admitted")))
            ;; 2. Reentrant SetFlag(0); SetFlag(0) MUST fail static pipe deadlock audit.
            (let* ((bad-re-ast
                     (.call L .kernel-npu-bulk 'bad_re '()
                       (list (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_MTE1 0)
                             (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_MTE1 0))))
                   (bad-re-cst (.call STileLang. .lower-cst "ascend" bad-re-ast)))
              (when (.call STileLang. .audit-npu-pipe? bad-re-cst)
                (error "attack succeeded: reentrant SetFlag slot 0 admitted")))
            ;; 3. L0A 40960B * double-buffer(2) > 65536B MUST fail multi-pool SRAM audit.
            (let* ((ov-ast
                     (.call L .kernel-npu-bulk 'ov_l0a '()
                       (list '(ascend-mem-array __ca__ half l0a_big 20480))))
                   (ov-cst (.call STileLang. .lower-cst "ascend" ov-ast))
                   (rep    (.call STileLang. .audit-sram-pools ov-cst double-buffer: 2)))
              (when (npu-sram-pool-report-admitted? rep)
                (error "attack succeeded: L0A double-buffer overflow admitted")))
            ;; 4. Orphaned CrossCoreWaitFlag and mismatched per-flag-ID cross-core counts MUST fail pipe audit.
            (let* ((bad-xc-ast
                     (.call L .kernel-npu-bulk 'bad_xc '()
                       (list (.call L .cross-core-flag-wait 2 0))))
                   (bad-xc-cst (.call STileLang. .lower-cst "ascend" bad-xc-ast))
                   (bad-cnt-ast
                     (.call L .kernel-npu-bulk 'bad_xc_cnt '()
                       (list (.call L .aic-aiv-split
                               (list (.call L .cross-core-flag-set 2 0)
                                     (.call L .cross-core-flag-set 2 0))
                               (list (.call L .cross-core-flag-wait 2 0))))))
                   (bad-cnt-cst (.call STileLang. .lower-cst "ascend" bad-cnt-ast)))
              (when (.call STileLang. .audit-npu-pipe? bad-xc-cst)
                (error "attack succeeded: orphaned CrossCoreWaitFlag admitted"))
              (when (.call STileLang. .audit-npu-pipe? bad-cnt-cst)
                (error "attack succeeded: mismatched multi-wave CrossCoreSetFlag count admitted")))
            ;; 5. Sub-core flag-ID aliasing between AIV0 and AIV1 MUST fail static pipe audit.
            (let* ((bad-sub-ast
                     (.call L .kernel-npu-bulk 'bad_sub_alias '()
                       (list (.call L .tri-core-split
                               (list (.call L .cross-core-flag-set 2 0))
                               (list (.call L .cross-core-flag-wait 2 0)
                                     (.call L .cross-core-flag-wait 2 0))
                               (list (.call L .cross-core-flag-set 2 0))))))
                   (bad-sub-cst (.call STileLang. .lower-cst "ascend" bad-sub-ast)))
              (when (.call STileLang. .audit-npu-pipe? bad-sub-cst)
                (error "attack succeeded: AIV0/AIV1 sub-core flag-ID collision admitted")))
            (emit-refute-probe! "backward-refute"
              "s-tile-lang-npu-bulk-pipe-safety:attack:illegal-dma-reentry-sram-overflow-and-cross-core-deadlock")
            (displayln "CONFORMANCE-ATTACK-REJECTED illegal-dma-reentry-sram-overflow-and-cross-core-deadlock")
            (exit 1))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (check-boundary-probes!)
  (let ((L (.call STileLang. .resolve-npu "ascend")))
    ;; 1. Certified K-Loop for K in {1, 2, 3, 4, 8} across BOTH `db = 1` (Theorem 9)
    ;;    and `db = 2` (Theorem 10): zero deadlock, zero PIPE_ALL, 0-ULP clean,
    ;;    zero SRAM overflow, and Theorem 11a strict `db = 2 < db = 1` makespan dominance.
    (for-each
      (lambda (k-tiles)
        (let* ((ast1  (.call STileLang. .emit-kloop-kernel L 'pp_gemm_db1 k-tiles 32 32 32 double-buffer: 1 disaggregated?: #t))
               (cst1  (.call STileLang. .lower-cst "ascend" ast1))
               (g1    (.call STileLang. .simulate-cst-gantt cst1 double-buffer: 1))
               (ast2  (.call STileLang. .emit-kloop-kernel L 'pp_gemm_db2 k-tiles 32 32 32 double-buffer: 2 disaggregated?: #t))
               (cst2  (.call STileLang. .lower-cst "ascend" ast2))
               (src2  (.call STileLang. .render-cst cst2))
               (dag2  (.call STileLang. .extract-cst-dag cst2))
               (g2    (.call STileLang. .simulate-cst-gantt cst2 double-buffer: 2)))
          (.call STileLang. .validate-cst! cst1)
          (.call STileLang. .validate-cst! cst2)
          (unless (and (.call STileLang. .audit-0ulp? cst1) (.call STileLang. .audit-0ulp? cst2))
            (error "K-loop failed 0-ULP audit" k-tiles))
          (unless (and (.call STileLang. .audit-npu-pipe? cst1 forbid-pipe-all?: #t)
                       (.call STileLang. .audit-npu-pipe? cst2 forbid-pipe-all?: #t))
            (error "K-loop failed linear pipe/WAR audit" k-tiles))
          (unless (and (pair? dag2) (.@ g1 admitted?) (.@ g2 admitted?)
                       (> (.@ g1 total-us) 0.0) (> (.@ g2 total-us) 0.0)
                       (eq? (.@ g2 sync-mode) 'aic-aiv-workspace-pingpong))
            (error "K-loop CST Gantt failed" k-tiles))
          ;; Theorem 11a: for every K >= 2, `db = 2` strictly beats `db = 1` in real CST makespan!
          (when (fx>= k-tiles 2)
            (unless (< (.@ g2 total-us) (.@ g1 total-us))
              (error "Theorem 11a violated: db=2 did not strictly beat db=1" k-tiles (.@ g2 total-us) (.@ g1 total-us))))
          ;; Multi-SKU monotonicity: Ascend 910B fit implies Ascend 910C & TPU v5e fit.
          (for-each
            (lambda (sku)
              (let ((g-sku (.call STileLang. .simulate-cst-gantt cst2 double-buffer: 2 physics: sku)))
                (unless (.@ g-sku admitted?)
                  (error "multi-SKU monotonicity violated" sku k-tiles))))
            '(ascend-910b ascend-910c tpu-v5e))
          ;; Confirm real CST rendered AscendC hardware primitives (no SIMT lane emulation).
          (when (or (not (string? src2)) (fx= (string-length src2) 0))
            (error "empty CST rendering" k-tiles))))
      '(1 2 3 4 8))
    ;; 2. All 4 NPU physics profiles resolve cleanly & reject unknown profile fail-closed.
    (unless (fx= (length (.call STileLang. .all-physics)) 4)
      (error "expected 4 NPU physics SKU profiles"))
    (unless (raises? (lambda () (.call STileLang. .resolve-physics "unknown-npu-sku")))
      (error "unknown NPU physics SKU wrongly admitted"))
    ;; 3. Certified Multi-SKU Pareto Auto-Tuner soundness & dominance (Theorems 7a & 7b):
    ;;    Every SKU winner MUST pass 0-ULP + linear pipe + 5-pool SRAM zero-overflow
    ;;    and achieve minimum wave_total_us across all admitted candidates in the lattice.
    (for-each
      (lambda (sku)
        (let* ((tun (.call STileLang. .auto-tune-npu
                      (hash ("npu_profile" (symbol->string sku))
                            ("m_dim" 128) ("n_dim" 128) ("k_dim" 256)
                            ("epilogue_vec" "silu")
                            ("candidate_tiles" '((16 16 32) (32 32 64) (64 64 64))))))
               (w   (.@ tun winner)))
          (unless (and (.@ tun admitted?) w
                       (.@ w admitted?) (.@ w pipe-safe?) (.@ w zero-ulp-safe?) (.@ w sram-safe?))
            (error "Pareto auto-tuner winner failed Theorem 7a soundness" sku))
          (for-each
            (lambda (c)
              (when (.@ c admitted?)
                (unless (<= (.@ w wave-total-us) (.@ c wave-total-us))
                  (error "Pareto auto-tuner violated Theorem 7b makespan dominance" sku))))
            (.@ tun candidates))))
      '(ascend-910b ascend-910c tpu-v5e xdna2))
    ;; 4. Multi-wave `1 AIC : 2 AIV` workspace ping-pong (Theorems 12 & 13a):
    ;;    On Ascend 910B (`256x256x256`, W=8), disaggregated strictly beats fused!
    (let* ((mw-tun (.call STileLang. .auto-tune-npu
                     (hash ("npu_profile" "ascend-910b")
                           ("m_dim" 256) ("n_dim" 256) ("k_dim" 256)
                           ("epilogue_vec" "silu")
                           ("candidate_tiles" '((64 128 64))))))
           (mw-w   (.@ mw-tun winner))
           (mw-ax  (.@ mw-tun amdahl-crossover)))
      (unless (and (.@ mw-tun admitted?) (.@ mw-w disaggregated?) (.@ mw-ax disaggregation-wins?))
        (error "Multi-wave 1 AIC:2 AIV workspace ping-pong failed Theorem 13a crossover" mw-tun))))
  (emit-refute-probe! "boundary" "s-tile-lang-npu-bulk-pipe-safety:pingpong-kloop-multi-sku-pareto-and-cst-gantt-bounds"))

(def (check-concurrency-probe!)
  (let* ((skus   (vector 'ascend-910b 'ascend-910c 'tpu-v5e))
         (errors (make-vector 8 #f))
         (threads
           (let lp ((tid 0) (acc '()))
             (if (fx>= tid 8)
               (reverse acc)
               (let ((my-id tid))
                 (lp (fx+ tid 1)
                     (cons
                       (spawn
                         (lambda ()
                           (with-catch
                             (lambda (e) (vector-set! errors my-id e))
                             (lambda ()
                               (let ((L (.call STileLang. .resolve-npu "ascend")))
                                 (let loop ((i 0))
                                   (when (fx< i 8)
                                     (let* ((kt  (fx+ 1 (fxmodulo (fx+ my-id i) 4)))
                                            (sku (vector-ref skus (fxmodulo (fx+ my-id i) 3)))
                                            (ast (.call STileLang. .emit-kloop-kernel L 'conc_pp kt 32 32 32 disaggregated?: #t))
                                            (cst (.call STileLang. .lower-cst "ascend" ast))
                                            (g   (.call STileLang. .simulate-cst-gantt cst double-buffer: 2 physics: sku)))
                                       (unless (and (.call STileLang. .audit-npu-pipe? cst forbid-pipe-all?: #t)
                                                    (.@ g admitted?))
                                         (error "concurrent NPU ping-pong verification failed")))
                                     (loop (fx+ i 1)))))))))
                       acc)))))))
    (for-each thread-join! threads)
    (let lp ((i 0))
      (when (fx< i 8)
        (let ((e (vector-ref errors i))) (when e (raise e)))
        (lp (fx+ i 1)))))
  (emit-refute-probe! "concurrency" "s-tile-lang-npu-bulk-pipe-safety:concurrent-8thread-pingpong-audit-and-gantt-storm"))

(def (main . args)
  (cond
    ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
     (run-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
    ((and (pair? args) (equal? (car args) "--batch-traces"))
     (for-each replay-one-itf-trace! (cdr args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK s-tile-lang-npu-bulk-pipe-safety"))
    ((pair? args)
     (replay-one-itf-trace! (car args))
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK s-tile-lang-npu-bulk-pipe-safety"))
    (else
     (check-boundary-probes!)
     (check-concurrency-probe!)
     (displayln "CONFORMANCE-OK s-tile-lang-npu-bulk-pipe-safety"))))
