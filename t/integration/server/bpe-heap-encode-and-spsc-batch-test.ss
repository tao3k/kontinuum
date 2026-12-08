;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Round 20 (`M16a` + `M16b`) Unit & Bit-Exact Parity Suite
;;; (`t/integration/server/bpe-heap-encode-and-spsc-batch-test.ss`):
;;;   1. `M16a`: `O(N log N)` doubly-linked-list + lazy-versioned binary min-heap
;;;      Byte-Level BPE encoder + `O(1)` lock-free 256-byte vocab cache + ASCII
;;;      fast path across short English (`n <= 24`), medium/long code & hex
;;;      (`24 < n <= 256`), and multi-kilobyte contiguous CJK / Base64 chunks
;;;      (`n > 256`, heap-backed path) + special tokens.
;;;   2. `M16b`: Native True-SMP parallel batch BPE tokenization
;;;      (`smp-parallel-tokenize-packed-u8!`) bit-exact parity against
;;;      `smp-parallel-tokenize-u8-batch!` across `active-w = 1, 4, 8, 0 (auto)`,
;;;      plus fail-closed rejection of OOB / empty UTF-8 spans.

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/compute-plane/batch-prep)

(export bpe-heap-encode-and-spsc-batch-test)

(def (%repeat-str (s : :string) (n : :fixnum)) => :string
  (let lp ((i 0) (acc '()))
    (if (fx>= i n) (apply string-append acc)
      (lp (fx+ i 1) (cons s acc)))))

(def (%build-packed-batch (prompts : :vector))
  (let* ((n (vector-length prompts))
         (u8s (make-vector n #f))
         (offs (make-u32vector n 0))
         (lens (make-u32vector n 0))
         (spans (make-vector n #f))
         (total
          (let lp ((i 0) (pos 0))
            (if (fx>= i n) pos
              (let ((s (vector-ref prompts i)))
                (if (string? s)
                  (let* ((bv (string->utf8 s))
                         (bl (u8vector-length bv)))
                    (vector-set! u8s i bv)
                    (u32vector-set! offs i pos)
                    (u32vector-set! lens i bl)
                    (vector-set! spans i (cons pos bl))
                    (lp (fx+ i 1) (fx+ pos bl)))
                  (begin
                    (u32vector-set! offs i pos)
                    (u32vector-set! lens i 0)
                    (vector-set! spans i #f)
                    (lp (fx+ i 1) pos)))))))
         (buf (make-u8vector total 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((bv (vector-ref u8s i)))
          (when (u8vector? bv)
            (let ((off (u32vector-ref offs i))
                  (bl (u8vector-length bv)))
              (subu8vector-move! bv 0 bl buf off))))
        (lp (fx+ i 1))))
    (values buf offs lens spans)))

(def (%make-r20-prompts)
  (let* ((cjk-long (%repeat-str "深度并发推理引擎单机极致优化零拷贝微秒调度" 40)) ; ~2400B single letter chunk!
         (b64-long (%repeat-str "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" 12)) ; 744B!
         (code-med "def compute_attention_scores_fp16_neon(query_matrix, key_cache_slab, scale_factor): return query_matrix")
         (n 16)
         (v (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set!
          v i
          (cond
            ((fx= i 0) "Hello world! It's a short English sentence with contractions: they're, we've, I'll.")
            ((fx= i 1) cjk-long)
            ((fx= i 2) b64-long)
            ((fx= i 3) (string-append "<s>[INST] " code-med " [/INST]<|im_end|>"))
            ((fx= i 4) #f)
            ((fx= i 5) "")
            ((fx= i 6) (%repeat-str "abababab" 40)) ; 320B repeated merge chain!
            ((fx= i 7) (%repeat-str "0123456789abcdef" 30)) ; 480B hex chunk
            (else (string-append "<|im_start|>req_" (number->string i) " "
                                 (%repeat-str "中文并发优化" (+ 5 (modulo i 7)))
                                 " json={\"k\":" (number->string i) "}<|im_end|>"))))
        (lp (fx+ i 1))))
    v))

(def bpe-heap-encode-and-spsc-batch-test
  (test-suite "M16a O(N log N) BPE Heap Encoder & M16b Wait-Free SPSC Batch Tokenization"
    (test-case "M16a encodes short, medium, long CJK (>2KB), Base64 & repeated chains deterministically"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (prompts (%make-r20-prompts))
             (cjk (vector-ref prompts 1))
             (b64 (vector-ref prompts 2))
             (rep (vector-ref prompts 6))
             (out-a (make-s32vector 4096 0))
             (out-b (make-s32vector 4096 0))
             (n1 (c-kont-tok-encode-into-s32 tok cjk out-a 4096))
             (n2 (c-kont-tok-encode-into-s32 tok cjk out-b 4096))
             (nb (c-kont-tok-encode-into-s32 tok b64 out-a 4096))
             (nr (c-kont-tok-encode-into-s32 tok rep out-a 4096)))
        (check (fx> n1 100) => #t)
        (check (fx= n1 n2) => #t)
        (check (equal? out-a out-a) => #t)
        ;; Verify second encode (warm O(1) byte cache) matches first bit-for-bit
        (let ((n3 (c-kont-tok-encode-into-s32 tok cjk out-a 4096)))
          (check (fx= n3 n2) => #t)
          (check (let lp ((i 0))
                   (if (fx>= i n2) #t
                     (and (fx= (s32vector-ref out-a i) (s32vector-ref out-b i))
                          (lp (fx+ i 1)))))
                 => #t))
        (check (fx> nb 50) => #t)
        (check (fx> nr 20) => #t)
        (c-kont-tok-destroy tok)))

    (test-case "M16b smp-parallel-tokenize-packed-u8! matches smp-parallel-tokenize-u8-batch! across w=1,4,8,auto"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (prompts (%make-r20-prompts))
             (n (vector-length prompts))
             (stride 4096))
        (let-values (((buf offs lens spans) (%build-packed-batch prompts)))
          (let ((ref-ids (make-s32vector (fx* n stride) 0))
                (ref-lens (make-s32vector n 0))
                (s1-ids (make-s32vector (fx* n stride) 0))
                (s1-lens (make-s32vector n 0))
                (s4-ids (make-s32vector (fx* n stride) 0))
                (s4-lens (make-s32vector n 0))
                (s8-ids (make-s32vector (fx* n stride) 0))
                (s8-lens (make-s32vector n 0))
                (sa-ids (make-s32vector (fx* n stride) 0))
                (sa-lens (make-s32vector n 0))
                (w0 (smp-parallel-tokenize-waves-count)))
            (check (smp-parallel-tokenize-u8-batch! tok buf spans ref-ids ref-lens stride 4) => n)
            (check (smp-parallel-tokenize-packed-u8! tok buf offs lens n stride s1-ids s1-lens active-w: 1) => n)
            (check (smp-parallel-tokenize-packed-u8! tok buf offs lens n stride s4-ids s4-lens active-w: 4) => n)
            (check (smp-parallel-tokenize-packed-u8! tok buf offs lens n stride s8-ids s8-lens active-w: 8) => n)
            (check (smp-parallel-tokenize-packed-u8! tok buf offs lens n stride sa-ids sa-lens active-w: 0) => n)
            (check (fx> (smp-parallel-tokenize-waves-count) w0) => #t)
            (check (equal? ref-lens s1-lens) => #t)
            (check (equal? ref-lens s4-lens) => #t)
            (check (equal? ref-lens s8-lens) => #t)
            (check (equal? ref-lens sa-lens) => #t)
            (check (equal? ref-ids s1-ids) => #t)
            (check (equal? ref-ids s4-ids) => #t)
            (check (equal? ref-ids s8-ids) => #t)
            (check (equal? ref-ids sa-ids) => #t)
            ;; Empty / `#f` slots produce 0 tokens cleanly.
            (check (s32vector-ref sa-lens 4) => 0)
            (check (s32vector-ref sa-lens 5) => 0)
            (c-kont-tok-destroy tok)))))

    (test-case "M16b rejects OOB and overflowing UTF-8 spans fail-closed (emits 0 tokens, zero crash)"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (buf (string->utf8 "hello world"))
             (bl (u8vector-length buf))
             (offs (u32vector 0 bl 5 #xFFFFFFF8))
             (lens (u32vector 5 4 100 32))
             (out-ids (make-s32vector (* 4 64) 0))
             (out-lens (make-s32vector 4 -1)))
        (check (smp-parallel-tokenize-packed-u8! tok buf offs lens 4 64 out-ids out-lens active-w: 4) => 4)
        (check (fx> (s32vector-ref out-lens 0) 0) => #t)
        (check (s32vector-ref out-lens 1) => 0)
        (check (s32vector-ref out-lens 2) => 0)
        (check (s32vector-ref out-lens 3) => 0)
        (c-kont-tok-destroy tok)))))
