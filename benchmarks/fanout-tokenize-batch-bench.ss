;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real Apple Silicon AOT Actor-Fanout ABBA Benchmark (ADR-0047):
;;; Measures lock-free stateless Byte-Level BPE batch tokenization over 64
;;; concurrent ~4 KB prompts across 2 regimes on the real 151,665-vocab
;;; Qwen2.5-3B-Instruct tokenizer (with automatic fallback to the built-in
;;; synthetic BPE tokenizer when no local cache is present):
;;;   1. `c11-serial-w1`: stateless C11 `kont_tok_encode_into` (`W=1`)
;;;   2. `fanout-pool-w4`  : persistent zero-alloc Gambit-Multicore
;;;                       `fanout-tokenize-batch!` (`W=4`)
;;; Verifies 100% bit-exact token-ID & length parity (`W=1 == W=4`).

(import :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime)
(export main)

(def (make-prompt-text (seed : :fixnum) (repeats : :fixnum))
  (let ((base
         (string-append
           "Request #" (number->string seed)
           ": Kontinuum executes deterministic continuous-batching transformer inference "
           "with PagedAttention KV-cache blocks, radix prefix caching, and byte-level BPE "
           "tokenization (stride=2048, workers=4, rank_id=" (number->string (fx* seed 17)) "). "
           "In Scheme: (def (kv-step x) (+ (* x 31) " (number->string (fxmodulo seed 97)) ")) "
           "and in C11: uint32_t probe = (idx + 1u) & mask; /* zero locks, fail-closed */ "
           "Special marker test: <|im_end|> next turn summary.\n")))
    (let lp ((k 0) (parts '()))
      (if (fx>= k repeats)
        (apply string-append (reverse parts))
        (lp (fx+ k 1) (cons base parts))))))

(def (batch-token-checksum (ids :~ s32vector?) (lens :~ s32vector?)
                           (n-reqs : :fixnum) (stride : :fixnum))
  (let rlp ((r 0) (h 216613626) (tot 0))
    (if (fx>= r n-reqs)
      (values h tot)
      (let* ((len (s32vector-ref lens r))
             (base (fx* r stride))
             (h1 (fxand (fx* (fxxor h len) 16777619) #x3fffffff)))
        (let ilp ((i 0) (acc h1))
          (if (fx>= i len)
            (rlp (fx+ r 1) acc (fx+ tot len))
            (let ((tid (s32vector-ref ids (fx+ base i))))
              (ilp (fx+ i 1)
                   (fxand (fx* (fxxor acc (fxand tid #x3fffffff)) 16777619)
                          #x3fffffff)))))))))

(def (median-ms xs)
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let olp ((i 0))
      (when (fx< i n)
        (let ilp ((j (fx+ i 1)))
          (when (fx< j n)
            (when (< (vector-ref v j) (vector-ref v i))
              (let ((tmp (vector-ref v i)))
                (vector-set! v i (vector-ref v j))
                (vector-set! v j tmp)))
            (ilp (fx+ j 1))))
        (olp (fx+ i 1))))
    (vector-ref v (fxquotient n 2))))

(def (main . _args)
  (let* ((qwen-path ".cache/models/Qwen2.5-3B-Instruct/tokenizer.json")
         (real-tok? (file-exists? qwen-path))
         (tok (if real-tok?
                (c-kont-tok-load qwen-path)
                (c-kont-tok-create-synthetic-bpe)))
         (vocab-sz (c-kont-tok-vocab-size tok))
         (n-reqs 64)
         (repeats 12)
         (stride 2048)
         (waves 4)
         (trials 7)
         (texts (make-vector n-reqs ""))
         (out-w1 (make-s32vector (fx* n-reqs stride) 0))
         (out-w4 (make-s32vector (fx* n-reqs stride) 0))
         (lens-w1 (make-s32vector n-reqs 0))
         (lens-w4 (make-s32vector n-reqs 0))
         (total-bytes 0))
    (let lp ((r 0))
      (when (fx< r n-reqs)
        (let ((s (make-prompt-text (fx+ r 1) repeats)))
          (vector-set! texts r s)
          (set! total-bytes (fx+ total-bytes (string-length s))))
        (lp (fx+ r 1))))
    ;; Warm up persistent pool and verify 100% bit-exact parity
    (fanout-tokenize-batch! tok texts out-w4 lens-w4 stride 4)
    (fanout-tokenize-batch! tok texts out-w1 lens-w1 stride 1)
    (let-values (((ck1 tot1) (batch-token-checksum out-w1 lens-w1 n-reqs stride))
                 ((ck4 tot4) (batch-token-checksum out-w4 lens-w4 n-reqs stride)))
      (let ((exact? (and (= ck1 ck4) (= tot1 tot4)))
            (w1-ms '())
            (w4-ms '()))
        (let tlp ((tr 0))
          (when (fx< tr trials)
            (let ((run-w1
                   (lambda ()
                     (let ((ts (real-time)))
                       (let wlp ((w 0))
                         (when (fx< w waves)
                           (fanout-tokenize-batch! tok texts out-w1 lens-w1 stride 1)
                           (wlp (fx+ w 1))))
                       (* 1000.0 (- (real-time) ts)))))
                  (run-w4
                   (lambda ()
                     (let ((ts (real-time)))
                       (let wlp ((w 0))
                         (when (fx< w waves)
                           (fanout-tokenize-batch! tok texts out-w4 lens-w4 stride 4)
                           (wlp (fx+ w 1))))
                       (* 1000.0 (- (real-time) ts))))))
              (if (fx= (fxmodulo tr 2) 0)
                (let* ((m1 (run-w1)) (m4 (run-w4)))
                  (set! w1-ms (cons m1 w1-ms))
                  (set! w4-ms (cons m4 w4-ms)))
                (let* ((m4 (run-w4)) (m1 (run-w1)))
                  (set! w1-ms (cons m1 w1-ms))
                  (set! w4-ms (cons m4 w4-ms)))))
            (tlp (fx+ tr 1))))
        (let* ((med1 (median-ms w1-ms))
               (med4 (median-ms w4-ms))
               (best4 (apply min w4-ms))
               (sp (/ med1 med4))
               (wave-bytes (* total-bytes waves))
               (wave-toks (* tot4 waves))
               (mbps-w4 (/ (/ (exact->inexact wave-bytes) 1048576.0) (/ med4 1000.0)))
               (ktps-w4 (/ (/ (exact->inexact wave-toks) 1000.0) (/ med4 1000.0))))
          (displayln "ADR-0047 fan-out BPE TOKENIZE BATCH BENCH (tokenizer="
                     (if real-tok? "Qwen2.5-3B-Instruct" "synthetic-bpe")
                     " vocab=" vocab-sz
                     " reqs=" n-reqs " waves=" waves
                     " bytes_per_trial=" wave-bytes " toks_per_trial=" wave-toks "):")
          (displayln "  c11_serial_w1_med_ms=" med1)
          (displayln "  fanout_pool_w4_med_ms=" med4 " best_ms=" best4)
          (displayln "  speedup_w4_vs_w1=" sp "x  w4_mb_per_s=" mbps-w4 "  w4_ktok_per_s=" ktps-w4)
          (displayln "  bit_exact=" exact? " ck=" ck4 " fanout_waves=" (fanout-parallel-tokenize-waves-count)))
        (c-kont-tok-destroy tok)
        (shutdown-default-actor-pool!)
        (unless exact? (error "ADR-0047 fan-out tokenize benchmark parity mismatch!"))))))
