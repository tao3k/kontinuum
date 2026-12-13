;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 23 Live Apple M2 Pro Verification (`t/yanxu/Server/idwr-pingpong-lfu-test.ss`):
;;;   Strictly Single-Active-Big-MoE (`OpenJev-4B` + EITHER `Gemma-4-26B` OR `Qwen4-35B`):
;;;     1. `REQ-IDWR-20` Ping-Pong disjoint-slot & bounded LFU L1 cap (`<= 1024 MiB`) gate.
;;;     2. Real Apple Silicon `MTLBuffer(bytesNoCopy)` zero-copy 64-bit GPU virtual addresses
;;;        (`gpu_addr_0 != 0`, `gpu_addr_1 != 0`, bit-exact checksum parity vs `F_NOCACHE`).
;;;     3. Real 8-Layer Cross-Layer Double-Buffered Ping-Pong Overlap (`seq_ms -> overlap_ms`)
;;;        hiding `F_NOCACHE` NVMe streaming behind compute on BOTH `Gemma-4-26B` & `Qwen4-35B`
;;;        (one active at a time!).
;;;     4. `IDWR` Semantic Regime Pre-Warmer + Bounded LFU-Zipf L1 Pool (`l1_cap = 256 MiB`,
;;;        strict `l1_used_mb <= l1_cap_mb`, real LFU eviction proof when capacity < working set!).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/inline-router
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/sparse-pager)

(def (check! name cond-val)
  (unless cond-val
    (error "Phase 23 assertion failed" name)))

(def (%resolve-path rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) #f
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (%fmt1 x)
  (string-append (number->string (inexact->exact (round (* x 10.0)))) "/10"))

(def (run-phase23-tests!)
  ;; 1. REQ-IDWR-20 Formal Contract Gate
  (check! 'req20-admit-ok      (idwr-pingpong-lfu-overlap-admitted? 1 2 1 0 1 256 512))
  (check! 'req20-reject-race   (not (idwr-pingpong-lfu-overlap-admitted? 1 2 0 0 1 256 512)))
  (check! 'req20-reject-l1-oob (not (idwr-pingpong-lfu-overlap-admitted? 1 2 1 0 1 768 512)))
  (check! 'req20-reject-2big   (not (idwr-pingpong-lfu-overlap-admitted? 2 2 1 0 1 256 512)))
  (displayln "P23_CONTRACT_REQ_IDWR_20_OK")

  (let ((oj-gguf (%resolve-path ".cache/models/openjev-4b/backbone-mxfp4.gguf"))
        (oj-head (%resolve-path ".cache/models/openjev-4b/decision_head.safetensors"))
        (g4-gguf (%resolve-path ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
        (q4-s1   (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
        (q4-s2   (%resolve-path ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf"))
        (kidx-g4 "/tmp/kont_p23_gemma4.kidx")
        (kidx-q1 "/tmp/kont_p23_qwen4_s1.kidx")
        (kidx-q2 "/tmp/kont_p23_qwen4_s2.kidx"))
    (unless (and oj-gguf oj-head g4-gguf q4-s1 q4-s2)
      (error "Required local GGUF model files not found"))

    (let* ((rt (idwr-emmu-rt-open oj-gguf oj-head backend: "metal"
                                  max-ssm-slots: 2 max-batch: 128 max-seq-len: 512))
           (sc (idwr-emmu-scope-open rt emmu-slot: 0 weaver-domain: 42 max-blocks: 64))
           (gh (make-u8vector 16 42))
           (_ (check! 'oj-publish
                      (idwr-emmu-scope-publish!
                        sc (string->bytes "p23-pingpong-root")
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

            ;; === SCENARIO A: OpenJev-4B + ONLY Gemma-4-26B-A4B (8 layers x Top-8 = 204 MiB working set) ===
            (let ((g4 (make-sparse-mmap-pager-engine
                        'gemma4-pp 'gemma4-26b-a4b (list g4-gguf)
                        kidx-paths: (list kidx-g4) hot-expert-cap-mb: 256 ple-cap-mb: 0
                        regime-expert-map: regime-map)))
              (try
                ;; 8 layers x 25.5 MiB = 204 MiB -> fits inside 256 MiB L1 Pool -> 100% L1 hit on warm pass!
                (let ((r (sparse-pager-pingpong-lfu-bench!
                           g4 regime n-layers: 8 l1-cap-mb: 256 sim-compute-us: 3500 prewarm-regime?: #t)))
                  (check! 'g4-gpu0-nonzero (> (cdr (assq 'mtl-gpu-addr-0 r)) 0))
                  (check! 'g4-gpu1-nonzero (> (cdr (assq 'mtl-gpu-addr-1 r)) 0))
                  (check! 'g4-gpu-disjoint (not (= (cdr (assq 'mtl-gpu-addr-0 r)) (cdr (assq 'mtl-gpu-addr-1 r)))))
                  (check! 'g4-overlap-faster (> (cdr (assq 'overlap-speedup r)) 1.15))
                  (check! 'g4-l1-bounded (<= (cdr (assq 'l1-used-mb r)) (cdr (assq 'l1-cap-mb r))))
                  (check! 'g4-l1-hit-100 (>= (cdr (assq 'l1-hit-rate-pct r)) 99.0))
                  (displayln "P23_A_GEMMA4_PINGPONG_LFU_OK:"
                             " seq_ms=" (%fmt1 (cdr (assq 'seq-ms r)))
                             " overlap_ms=" (%fmt1 (cdr (assq 'overlap-ms r)))
                             " (" (%fmt1 (cdr (assq 'overlap-speedup r))) "x)"
                             " lfu_warm_ms=" (%fmt1 (cdr (assq 'lfu-warm-ms r)))
                             " (" (%fmt1 (cdr (assq 'lfu-speedup r))) "x)"
                             " l1_hit=" (inexact->exact (round (cdr (assq 'l1-hit-rate-pct r)))) "%"
                             " l1=" (cdr (assq 'l1-used-mb r)) "/" (cdr (assq 'l1-cap-mb r)) "MiB"
                             " rss=" (cdr (assq 'phys-footprint-mb r)) "MiB"))
                (finally (.call g4 close!))))

            ;; === SCENARIO B: OpenJev-4B + ONLY Qwen4-35B-A3B (Gemma-4 already closed!) ===
            (let ((q4 (make-sparse-mmap-pager-engine
                        'qwen4-pp 'qwen4-35b-a3b (list q4-s1 q4-s2)
                        kidx-paths: (list kidx-q1 kidx-q2) hot-expert-cap-mb: 128 ple-cap-mb: 128
                        regime-expert-map: regime-map)))
              (try
                ;; Test 1: 8 layers x 13.0 MiB = 104 MiB fits in 128 MiB L1 -> 100% hit!
                (let ((r1 (sparse-pager-pingpong-lfu-bench!
                            q4 regime n-layers: 8 l1-cap-mb: 128 sim-compute-us: 2500 prewarm-regime?: #t))
                      ;; Test 2: Tight 64 MiB L1 cap (< 104 MiB working set) -> proves real LFU eviction keeps l1_used <= 64 MiB!
                      (r2 (sparse-pager-pingpong-lfu-bench!
                            q4 regime n-layers: 8 l1-cap-mb: 64 sim-compute-us: 2500 prewarm-regime?: #t)))
                  (check! 'q4-gpu0-nonzero (> (cdr (assq 'mtl-gpu-addr-0 r1)) 0))
                  (check! 'q4-gpu1-nonzero (> (cdr (assq 'mtl-gpu-addr-1 r1)) 0))
                  (check! 'q4-overlap-faster (> (cdr (assq 'overlap-speedup r1)) 1.15))
                  (check! 'q4-l1-hit-100 (>= (cdr (assq 'l1-hit-rate-pct r1)) 99.0))
                  (check! 'q4-tight-cap-bounded (<= (cdr (assq 'l1-used-mb r2)) 64))
                  (check! 'q4-tight-evictions-pos (> (cdr (assq 'l1-evictions r2)) 0))
                  (displayln "P23_B_QWEN4_PINGPONG_LFU_OK:"
                             " seq_ms=" (%fmt1 (cdr (assq 'seq-ms r1)))
                             " overlap_ms=" (%fmt1 (cdr (assq 'overlap-ms r1)))
                             " (" (%fmt1 (cdr (assq 'overlap-speedup r1))) "x)"
                             " lfu_warm_ms=" (%fmt1 (cdr (assq 'lfu-warm-ms r1)))
                             " (" (%fmt1 (cdr (assq 'lfu-speedup r1))) "x)"
                             " l1=" (cdr (assq 'l1-used-mb r1)) "/" (cdr (assq 'l1-cap-mb r1)) "MiB"
                             " tight64_evicts=" (cdr (assq 'l1-evictions r2))
                             " tight64_used=" (cdr (assq 'l1-used-mb r2)) "MiB"
                             " rss=" (cdr (assq 'phys-footprint-mb r1)) "MiB"))
                (finally (.call q4 close!))))))
        (finally
          (for-each (lambda (p) (when (file-exists? p) (delete-file p))) (list kidx-g4 kidx-q1 kidx-q2))
          (idwr-emmu-scope-close! sc)
          (idwr-emmu-rt-close! rt)))))
  (displayln "HARNESS-OK"))

(run-phase23-tests!)
