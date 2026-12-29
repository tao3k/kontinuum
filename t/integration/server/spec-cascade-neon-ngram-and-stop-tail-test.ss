;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Host Live Decode Cascade Unit & Exact-Parity Suite
;;; (`t/integration/server/spec-cascade-neon-ngram-and-stop-tail-test.ss`):
;;;   1. Live Byte-DFA Forced + Wait-Free Seqlock Memo-Tree + CopySpec Wave Chaining
;;;      (`spec-cascade-propose-drafts-with-slab!` & `spec-cascade-record-committed!`)
;;;      verifying chained drafts respect `max-w` plus cross-request memo hits.
;;;   2. Single-pass 16-wide ARM64 NEON `kont_spec_propose_ngram` exact parity
;;;      against an independent Scheme reference across rightmost ties, early exit
;;;      at `max_n`, cold no-match, and long 4,096-token histories.
;;;   3. Zero-allocation `string-contains?`/`find-earliest-stop-index` and `O(1)`
;;;      `gen-ids-hit-stop-tail?` exact step-by-step parity with full-history
;;;      `(find-earliest-stop-index (decode-token-list tok (reverse gen-ids)) stops)`
;;;      across multi-token split stops, UTF-8/CJK stops, and 512-token outputs.

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects decode-token-list gen-ids-hit-stop-tail?)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export spec-cascade-neon-ngram-and-stop-tail-test)

;; Independent pure-Scheme reference for nested `(n = max_n .. min_n)` rightmost N-gram search.
(def (%ref-propose-ngram (hist : :s32vector) (hlen : :fixnum)
                         (max-w : :fixnum) (min-n : :fixnum) (max-n-pol : :fixnum))
  (let ((max-n (if (fx> hlen (fx+ max-n-pol 1)) max-n-pol (fx- hlen 2))))
    (if (or (fx< hlen 4) (fx< max-n min-n))
      '()
      (let n-lp ((n max-n))
        (if (fx< n min-n)
          '()
          (let ((pat-off (fx- hlen n)))
            (let p-lp ((pos (fx- pat-off 1)))
              (if (fx< pos 0)
                (n-lp (fx- n 1))
                (let ((ok?
                       (let k-lp ((k 0))
                         (cond
                          ((fx>= k n) #t)
                          ((fx= (s32vector-ref hist (fx+ pos k))
                                (s32vector-ref hist (fx+ pat-off k)))
                           (k-lp (fx+ k 1)))
                          (else #f)))))
                  (if ok?
                    (let* ((start (fx+ pos n))
                           (take (fxmin max-w (fx- hlen start))))
                      (let cp ((i 0) (acc '()))
                        (if (fx>= i take) (reverse acc)
                          (cp (fx+ i 1) (cons (s32vector-ref hist (fx+ start i)) acc)))))
                    (p-lp (fx- pos 1))))))))))))

(def spec-cascade-neon-ngram-and-stop-tail-test
  (test-suite "Live Decode Wave Chaining, Single-Pass NEON N-Gram & O(1) Stop-Tail"
    (test-case "single-pass 16-wide NEON kont_spec_propose_ngram matches Scheme oracle bit-for-bit"
      (let* ((hlen 4096)
             (hist (make-s32vector hlen 0))
             (out (make-s32vector 64 0)))
        ;; Fill deterministic pseudo-random tokens with planted matches at multiple lengths/positions.
        (let lp ((i 0) (st 12345))
          (when (fx< i hlen)
            (let ((nx (modulo (+ (* st 1103515245) 12345) 65536)))
              (s32vector-set! hist i (+ 100 (modulo nx 97)))
              (lp (fx+ i 1) nx))))
        ;; Case A: Earlier longer match (len=6 at pos=1200) must beat later shorter match (len=3 at pos=3500)!
        (let ((tail-off (- hlen 6)))
          (let cp1 ((k 0))
            (when (fx< k 6)
              (s32vector-set! hist (+ 1200 k) (s32vector-ref hist (+ tail-off k)))
              (cp1 (fx+ k 1))))
          ;; Plant distinct continuation after pos=1200+6
          (let cp2 ((k 0))
            (when (fx< k 10)
              (s32vector-set! hist (+ 1206 k) (+ 9000 k))
              (cp2 (fx+ k 1))))
          ;; Plant shorter suffix (len=3) closer to end at pos=3500
          (let cp3 ((k 0))
            (when (fx< k 3)
              (s32vector-set! hist (+ 3500 k) (s32vector-ref hist (+ (- hlen 3) k)))
              (cp3 (fx+ k 1))))
          (s32vector-set! hist 3503 77777))
        (let* ((got-n (spec-propose-ngram! hist hlen 16 2 out))
               (ref (%ref-propose-ngram hist hlen 16 2 8))
               (got (let lp ((i 0) (acc '()))
                      (if (fx>= i got-n) (reverse acc)
                        (lp (fx+ i 1) (cons (s32vector-ref out i) acc))))))
          (check got-n => (length ref))
          (check got => ref)
          (check (car got) => 9000))
        ;; Case B: Rightmost tie-break when TWO occurrences have identical max length!
        (let ((tail-off (- hlen 8)))
          (for-each
           (lambda (base mark)
             (let cp ((k 0))
               (when (fx< k 8)
                 (s32vector-set! hist (+ base k) (s32vector-ref hist (+ tail-off k)))
                 (cp (fx+ k 1))))
             (s32vector-set! hist (+ base 8) mark))
           (list 500 2800)
           (list 44444 55555)))
        (let* ((got-n (spec-propose-ngram! hist hlen 8 2 out))
               (ref (%ref-propose-ngram hist hlen 8 2 8)))
          (check got-n => (length ref))
          (check (s32vector-ref out 0) => 55555))
        ;; Case C: Cold history with unique tail -> 0 drafts.
        (s32vector-set! hist (- hlen 1) 999991)
        (check (spec-propose-ngram! hist hlen 16 2 out) => 0)))

    (test-case "live seqlock memo recording + cross-request grafting + DFA-forced wave chaining"
      (reset-spec-memo-index!)
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (V (c-kont-tok-vocab-size tok))
             (mdig 987654321)
             (qmode 1)
             ;; Record a committed 12-token trace into wait-free seqlock memo index:
             ;; anchor [10, 20, 30, 40] -> continuation [50, 60, 70, 80, 90, 100, 110, 120]
             (trace (s32vector 10 20 30 40 50 60 70 80 90 100 110 120))
             (out (make-s32vector 64 0))
             (slab (create-cascade-worker-slab -1))
             (h0 (spec-memo-hits-count)))
        (check (spec-cascade-record-committed! mdig qmode trace 12) => #t)
        ;; Cross-request lookup with NO lineage key (`lkey = 0`) & NO DFA hits memo immediately!
        (let* ((qhist (s32vector 99 10 20 30 40))
               (nw (spec-cascade-propose-drafts-with-slab!
                     slab "req-cross" #f tok V #f -1 40 2 16 0 qhist 5 #f mdig qmode out)))
          (check nw => 8)
          (check (s32vector-ref out 0) => 50)
          (check (s32vector-ref out 7) => 120)
          (check (fx> (spec-memo-hits-count) h0) => #t))
        ;; Byte-DFA Jump-Forward + Memo Wave Chaining:
        ;; Build a deterministic Byte-DFA forcing "{ok:" then branching at state 4 ('a' vs 'b').
        (let* ((dfa (emmu-dfa-create 7 0))
               (fids (make-s32vector 32 0)))
          (byte-dfa-set-trans! dfa 0 (char->integer #\{) 1)
          (byte-dfa-set-trans! dfa 1 (char->integer #\o) 2)
          (byte-dfa-set-trans! dfa 2 (char->integer #\k) 3)
          (byte-dfa-set-trans! dfa 3 (char->integer #\:) 4)
          (byte-dfa-set-trans! dfa 4 (char->integer #\a) 5)
          (byte-dfa-set-trans! dfa 4 (char->integer #\b) 6)
          (byte-dfa-set-accept! dfa 5 1)
          (byte-dfa-set-accept! dfa 6 1)
          (let ((fn (emmu-dfa-jump-forward-s32! dfa tok V 0 16 fids (make-s32vector 3 0))))
            (when (fx>= fn 2)
              (let* ((seed-len (fx+ 2 fn 4))
                     (seed (make-s32vector seed-len 0)))
                (s32vector-set! seed 0 11)
                (s32vector-set! seed 1 22)
                (let cp ((i 0))
                  (when (fx< i fn)
                    (s32vector-set! seed (fx+ 2 i) (s32vector-ref fids i))
                    (cp (fx+ i 1))))
                (s32vector-set! seed (fx+ 2 fn) 301)
                (s32vector-set! seed (fx+ 3 fn) 302)
                (s32vector-set! seed (fx+ 4 fn) 303)
                (s32vector-set! seed (fx+ 5 fn) 304)
                (check (spec-cascade-record-committed! mdig qmode seed seed-len) => #t)
                (let* ((pre-hist (s32vector 7 8 11 22))
                       (c0 (spec-chained-waves-count))
                       (t0 (spec-chained-tokens-count))
                       (nw (spec-cascade-propose-drafts-with-slab!
                             slab "req-chain" #f tok V dfa 0 22 2 16 0 pre-hist 4 #f mdig qmode out)))
                  ;; Chained wave strictly exceeds forced span alone (`nw == fn + 4 <= 16`)!
                  (check nw => (fx+ fn 4))
                  (check (s32vector-ref out fn) => 301)
                  (check (s32vector-ref out (fx+ fn 3)) => 304)
                  (check (fx> (spec-chained-waves-count) c0) => #t)
                  (check (fx>= (spec-chained-tokens-count) (fx+ t0 4)) => #t)))))
          (emmu-dfa-destroy! dfa))
        (c-kont-tok-destroy tok)
        (reset-spec-memo-index!)))

    (test-case "zero-alloc stop-seq & O(1) gen-ids-hit-stop-tail? match full-history scan 100%"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (stops (list "\n```" "<|im_end|>" "DONE_NOW" "结束标记"))
             (text (string-append
                     "Start of a long multi-step reasoning response with code and unicode. "
                     "The quick brown fox jumps over the lazy dog. "
                     "def f(x): return x + 1\n"
                     "Some Chinese text: 深度并发推理引擎单机极致优化。\n"
                     "Almost there... now emit split stop:\n```"))
             (tbuf (make-s32vector 512 0))
             (nt (c-kont-tok-encode-into-s32 tok text tbuf 512)))
        (check (fx> nt 20) => #t)
        ;; Check zero-alloc string helpers directly
        (check (string-contains? "abcdef" "cde") => #t)
        (check (string-contains? "abcdef" "cdf") => #f)
        (check (string-prefix? "hello world" "hello") => #t)
        (check (string-suffix? "hello world" "world") => #t)
        (check (find-earliest-stop-index "abcDONE_NOWxyz\n```" stops) => 3)
        ;; Simulate token-by-token generation and assert step-for-step exact parity!
        (let lp ((i 0) (gen-rev '()) (stopped? #f))
          (when (and (fx< i nt) (not stopped?))
            (let* ((next-rev (cons (s32vector-ref tbuf i) gen-rev))
                   (ref-hit? (and (find-earliest-stop-index
                                    (decode-token-list tok (reverse next-rev))
                                    stops)
                                  #t))
                   (fast-hit? (gen-ids-hit-stop-tail? tok next-rev stops)))
              (check fast-hit? => ref-hit?)
              (lp (fx+ i 1) next-rev ref-hit?))))
        ;; Also verify UTF-8 multi-byte CJK stop sequence parity!
        (let* ((cjk-txt "前置测试内容前置测试内容结束标记")
               (n2 (c-kont-tok-encode-into-s32 tok cjk-txt tbuf 512)))
          (let lp ((i 0) (gen-rev '()) (hit-seen? #f))
            (if (fx>= i n2)
              (check hit-seen? => #t)
              (let* ((next-rev (cons (s32vector-ref tbuf i) gen-rev))
                     (ref-hit? (and (find-earliest-stop-index
                                      (decode-token-list tok (reverse next-rev))
                                      stops)
                                    #t))
                     (fast-hit? (gen-ids-hit-stop-tail? tok next-rev stops)))
                (check fast-hit? => ref-hit?)
                (lp (fx+ i 1) next-rev (or hit-seen? fast-hit?))))))
        (c-kont-tok-destroy tok)))))
