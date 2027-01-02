;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 22 Live Apple M2 Pro Black-Magic Verification (`t/yanxu/Server/idwr-sparse-pager-test.ss`):
;;;   Strictly enforces Single-Active-Big-MoE (`OpenJev-4B` + EITHER `Gemma-4-26B` OR `Qwen4-35B`,
;;;   NEVER BOTH simultaneously -> protects macOS desktop smoothness on 32 GB!).
;;;   Benchmarks LIVE on real GGUFs:
;;;     1. `REQ-IDWR-19`: admits single-active under `<= 6 GiB` cap, rejects `active_big = 2`.
;;;     2. Binary `.kidx` sidecar: cold GGUF parse vs instant `< 1 ms` warm `.kidx` open.
;;;     3. Darwin `fcntl(F_RDADVISE)` async NVMe DMA submit + `F_NOCACHE` 16 MiB scratch-ring
;;;        zero-cache-pollution cold expert streaming (exact checksum parity vs `mmap`).
;;;     4. `F_NOCACHE` single-row `256 B` Cold `PLE` lookup out of `11.52 GB` `Qwen4-35B` Shard 2.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/sparse-pager)

(def (check! name cond-val)
  (unless cond-val
    (error "Phase 22 assertion failed" name)))

(def (%resolve-path rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) #f
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (run-phase22-tests!)
  ;; 1. REQ-IDWR-19 Single-Active-Big-MoE Contract Gate
  (check! 'req19-gemma-single-ok  (idwr-sparse-pager-budget-admitted? 1 16020 3754 1024 0 4500 6144 1))
  (check! 'req19-qwen35-single-ok (idwr-sparse-pager-budget-admitted? 1 32802 4637 1024 128 5500 6144 1))
  (check! 'req19-reject-2-big-moe (not (idwr-sparse-pager-budget-admitted? 2 46572 6141 1024 128 6800 8192 1)))
  (check! 'req19-reject-16gb-pin  (not (idwr-sparse-pager-budget-admitted? 1 32802 4637 1024 128 16384 6144 1)))
  (check! 'req19-reject-no-reclm  (not (idwr-sparse-pager-budget-admitted? 1 32802 4637 1024 128 5500 6144 0)))
  (displayln "P22_CONTRACT_REQ_IDWR_19_SINGLE_MOE_OK")

  (let ((oj-gguf (%resolve-path ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
        (oj-head (%resolve-path ".cache/models/openjev-4b/decision_head.safetensors"))
        (g4-gguf (%resolve-path ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
        (q4-s1   (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
        (q4-s2   (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf"))
        (kidx-g4 "/tmp/kont_p22_gemma4.kidx")
        (kidx-q1 "/tmp/kont_p22_qwen4_s1.kidx")
        (kidx-q2 "/tmp/kont_p22_qwen4_s2.kidx"))
    (unless (and oj-gguf oj-head g4-gguf q4-s1 q4-s2)
      (error "Required local GGUF model files not found"))
    (for-each (lambda (p) (when (file-exists? p) (delete-file p))) (list kidx-g4 kidx-q1 kidx-q2))

    ;; Boot LIVE Metal GPU OpenJev-4B evaluator ONCE (stays resident; pairs with 1 big MoE at a time!)
    (let* ((rt (idwr-emmu-rt-open oj-gguf oj-head backend: "metal"
                                  max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh (make-u8vector 16 42))
           (_ (check! 'oj-publish
                      (idwr-emmu-scope-publish!
                        sc (string->bytes "p22-single-moe-root")
                        (s32vector 100 200 300 400 500 600 700 800 900 1000 1100 1200 1300 1400 1500 1600)
                        gh)))
           (regime-map `((cbmc-overflow  . ,(u32vector 0 3 7 15 31 63 95 127))
                         (sysml-contract . ,(u32vector 1 2 4 8 16 32 64 96)))))
      (try
        (let-values (((ok? _op om _st)
                      (idwr-emmu-scope-decide!
                        sc 42 (s32vector 77) (s32vector 11 12 13 14) (u32vector 2 2) 2)))
          (check! 'live-idwr-ok ok?)
          (let ((regime (if (fx= (u32vector-ref om 0) 0) 'cbmc-overflow 'sysml-contract)))

            ;; === SCENARIO A: OpenJev-4B + ONLY Gemma-4-26B-A4B (CLOSED BEFORE SCENARIO B!) ===
            (let* ((g4-cold (make-sparse-mmap-pager-engine
                              'gemma4-cold 'gemma4-26b-a4b (list g4-gguf)
                              kidx-paths: (list kidx-g4) hot-expert-cap-mb: 1024 ple-cap-mb: 0
                              regime-expert-map: regime-map))
                   (cold-us (cdr (assq 'open-us-total (.call g4-cold stats))))
                   (_ (.call g4-cold close!))
                   (g4 (make-sparse-mmap-pager-engine
                         'gemma4-warm 'gemma4-26b-a4b (list g4-gguf)
                         kidx-paths: (list kidx-g4) hot-expert-cap-mb: 1024 ple-cap-mb: 0
                         regime-expert-map: regime-map)))
              (try
                (let* ((st (.call g4 stats))
                       (warm-us (cdr (assq 'open-us-total st)))
                       (w (sparse-pager-blackmagic-wave! g4 regime 0 '(0 3 7 15 31 63 95 127)))
                       (nc (cdr (assq 'nocache-stream w)))
                       (rv (cdr (assq 'radvise w)))
                       (bg (sparse-pager-single-model-budget-check g4 active-big-models: 1 target-rss-cap-mb: 6144)))
                  (check! 'g4-kidx-hit (fx= (cdr (assq 'kidx-hits st)) 1))
                  (check! 'g4-parity (cdr (assq 'checksum-exact-parity? w)))
                  (check! 'g4-req19-ok (cdr (assq 'admitted-req19? bg)))
                  (displayln "P22_A_OPENJEV_PLUS_GEMMA4_26B_OK:"
                             " kidx_open_us=" (inexact->exact (round cold-us)) "->" (inexact->exact (round warm-us))
                             " radvise_us=" (inexact->exact (round (cdr (assq 'submit-us rv))))
                             " nocache_top8_kb=" (quotient (cdr (assq 'bytes-streamed nc)) 1024)
                             " bw_mbs=" (inexact->exact (round (cdr (assq 'bw-mbs nc))))
                             " rss_mb=" (cdr (assq 'measured-rss-mb bg)) "/6144MiB"))
                (finally (.call g4 close!))))

            ;; === SCENARIO B: OpenJev-4B + ONLY Qwen4-35B-A3B (Gemma-4 already unmapped!) ===
            (let* ((q4-cold (make-sparse-mmap-pager-engine
                              'qwen4-cold 'qwen4-35b-a3b (list q4-s1 q4-s2)
                              kidx-paths: (list kidx-q1 kidx-q2) hot-expert-cap-mb: 1024 ple-cap-mb: 128
                              regime-expert-map: regime-map))
                   (cold-us (cdr (assq 'open-us-total (.call q4-cold stats))))
                   (_ (.call q4-cold close!))
                   (q4 (make-sparse-mmap-pager-engine
                         'qwen4-warm 'qwen4-35b-a3b (list q4-s1 q4-s2)
                         kidx-paths: (list kidx-q1 kidx-q2) hot-expert-cap-mb: 1024 ple-cap-mb: 128
                         regime-expert-map: regime-map)))
              (try
                (let* ((st (.call q4 stats))
                       (warm-us (cdr (assq 'open-us-total st)))
                       (w (sparse-pager-blackmagic-wave! q4 regime 0 '(0 3 7 15 31 63 95 127)))
                       (nc (cdr (assq 'nocache-stream w)))
                       (rv (cdr (assq 'radvise w)))
                       (ple (let ((r (.call q4 lookup-ple! 12345 256))) r))
                       (bg (sparse-pager-single-model-budget-check q4 active-big-models: 1 target-rss-cap-mb: 6144))
                       (bg2 (sparse-pager-single-model-budget-check q4 active-big-models: 2 target-rss-cap-mb: 6144)))
                  (check! 'q4-kidx-hit (fx= (cdr (assq 'kidx-hits st)) 2))
                  (check! 'q4-parity (cdr (assq 'checksum-exact-parity? w)))
                  (check! 'q4-ple-ok (and (pair? ple) (> (cdr (assq 'checksum ple)) 0)))
                  (check! 'q4-req19-ok (cdr (assq 'admitted-req19? bg)))
                  (check! 'q4-reject-2big (not (cdr (assq 'admitted-req19? bg2))))
                  (displayln "P22_B_OPENJEV_PLUS_QWEN4_35B_OK:"
                             " kidx_open_us=" (inexact->exact (round cold-us)) "->" (inexact->exact (round warm-us))
                             " radvise_us=" (inexact->exact (round (cdr (assq 'submit-us rv))))
                             " nocache_top8_kb=" (quotient (cdr (assq 'bytes-streamed nc)) 1024)
                             " bw_mbs=" (inexact->exact (round (cdr (assq 'bw-mbs nc))))
                             " ple_256b_us=" (inexact->exact (round (cdr (assq 'us ple))))
                             " rss_mb=" (cdr (assq 'measured-rss-mb bg)) "/6144MiB"))
                (finally (.call q4 close!))))))
        (finally
          (for-each (lambda (p) (when (file-exists? p) (delete-file p))) (list kidx-g4 kidx-q1 kidx-q2))
          (idwr-emmu-scope-close! sc)
          (idwr-emmu-rt-close! rt)))))
  (displayln "HARNESS-OK"))

(run-phase22-tests!)
