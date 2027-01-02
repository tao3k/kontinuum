;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT: Multi-Turn Quiescent Thought-KV Excision, Non-Recurrent Overshoot
;;; Rewind, Delimiter-Free Reasoning-Parser Fastpath, and Zero-Alloc
;;; Staged Reasoning SSE Delta Wire Codec.

(import :std/test
        :std/encoding/json
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/reasoning-parser
        :tao3k/kontinuum/server/wire/epistemic-wire-codec)

(export multiturn-quiescent-kv-excision-and-async-lifecycle-pbt-test)

(def (%str-prefix? s pre) => :boolean
  (let ((sl (string-length s))
        (pl (string-length pre)))
    (and (fx>= sl pl) (string=? (substring s 0 pl) pre))))

(def (%str-suffix? s suf) => :boolean
  (let ((sl (string-length s))
        (fl (string-length suf)))
    (and (fx>= sl fl) (string=? (substring s (fx- sl fl) sl) suf))))

(def multiturn-quiescent-kv-excision-and-async-lifecycle-pbt-test
  (test-suite "Multiturn Quiescent KV Excision & Async Lifecycle PBT"

    (test-case "kv-sync-aligned-pos rewinds non-recurrent overshoot and fails closed on recurrent"
      ;; Signature: (kv-sync-aligned-pos has-rec? pos-before pos-after fed-len)
      ;; Exact match on both recurrent and non-recurrent
      (check (dec.kv-sync-aligned-pos #f 100 120 20) => 120)
      (check (dec.kv-sync-aligned-pos #t 100 120 20) => 120)
      ;; Non-recurrent pipeline EOS overshoot rewinds to exact expected position
      (check (dec.kv-sync-aligned-pos #f 100 124 20) => 120)
      (check (dec.kv-sync-aligned-pos #f 512 567 48) => 560)
      ;; Recurrent overshoot fails closed (returns 0)
      (check (dec.kv-sync-aligned-pos #t 100 124 20) => 0)
      ;; Partial delta <= fed-len preserves pos-after cleanly
      (check (dec.kv-sync-aligned-pos #f 100 119 20) => 119)
      (check (dec.kv-sync-aligned-pos #t 100 119 20) => 119)
      ;; Reversed pos-after < pos-before: non-recurrent keeps pos-after, recurrent fails closed (0)
      (check (dec.kv-sync-aligned-pos #f 100 80 20) => 80)
      (check (dec.kv-sync-aligned-pos #t 100 80 20) => 0))

    (test-case "quiescent-think-excision-admissible? enforces idle, non-recurrent, generation & max_seq bounds"
      ;; Valid idle non-recurrent excision
      (check (dec.quiescent-think-excision-admissible? #f 64 128 0 256 8192 #t #t) => #t)
      ;; Recurrent rejected
      (check (dec.quiescent-think-excision-admissible? #t 64 128 0 256 8192 #t #t) => #f)
      ;; Zero thought tokens or zero answer tokens rejected
      (check (dec.quiescent-think-excision-admissible? #f 0 128 0 256 8192 #t #t) => #f)
      (check (dec.quiescent-think-excision-admissible? #f 64 0 0 256 8192 #t #t) => #f)
      ;; Active turn preempts immediately
      (check (dec.quiescent-think-excision-admissible? #f 64 128 1 256 8192 #t #t) => #f)
      ;; Slot mismatch or stale generation rejected
      (check (dec.quiescent-think-excision-admissible? #f 64 128 0 256 8192 #f #t) => #f)
      (check (dec.quiescent-think-excision-admissible? #f 64 128 0 256 8192 #t #f) => #f)
      ;; Exceeding max_seq - 64 rejected
      (check (dec.quiescent-think-excision-admissible? #f 64 200 0 8000 8192 #t #t) => #f)
      (check (dec.quiescent-think-excision-admissible? #f 64 128 0 8000 8192 #t #t) => #t)
      ;; Circular SWA ring anti-aliasing guard: rollback >= swa-slack rejected, < swa-slack admitted
      (check (dec.quiescent-think-excision-admissible? #f 1200 128 0 4428 16384 #t #t swa-slack: 1408 rollback-len: 1407) => #t)
      (check (dec.quiescent-think-excision-admissible? #f 1200 208 0 4428 16384 #t #t swa-slack: 1408 rollback-len: 1408) => #f)
      (check (dec.quiescent-think-excision-admissible? #f 1383 1303 0 4428 16384 #t #t swa-slack: 1408 rollback-len: 2686) => #f)
      ;; Non-SWA models (swa-slack = 0) remain unrestricted
      (check (dec.quiescent-think-excision-admissible? #f 1383 1303 0 4428 16384 #t #t swa-slack: 0 rollback-len: 2686) => #t))

    (test-case "quiescent-excision-next-done makes bounded monotone progress and freezes on preemption"
      (let lp ((done 0) (ans 150) (steps 0))
        (if (fx>= done ans)
          (begin
            (check done => 150)
            (check steps => 3))
          (let ((nxt (dec.quiescent-excision-next-done done ans 64 0)))
            (check (fx> nxt done) => #t)
            (check (fx<= nxt ans) => #t)
            (check (fx<= (fx- nxt done) 64) => #t)
            ;; Active turn freezes progress immediately
            (check (dec.quiescent-excision-next-done done ans 64 1) => done)
            (lp nxt ans (fx+ steps 1))))))

    (test-case "reasoning-parser-fastpath-admissible? and live parser preserve exact delimiter semantics"
      ;; Pure policy gate checks: (worker-hint-reasoning? partial-buf-empty? leading-label-done? has-angle-bracket?)
      (check (dec.reasoning-parser-fastpath-admissible? #t #t #t #f) => #t)
      (check (dec.reasoning-parser-fastpath-admissible? #f #t #t #f) => #f)
      (check (dec.reasoning-parser-fastpath-admissible? #t #f #t #f) => #f)
      (check (dec.reasoning-parser-fastpath-admissible? #t #t #f #f) => #f)
      (check (dec.reasoning-parser-fastpath-admissible? #t #t #t #t) => #f)
      ;; Live ChannelThoughtParser: fastpath on normal reasoning chunks + exact BPE split boundary
      (let ((p (create-streaming-reasoning-parser ChannelThoughtParser.)))
        (let-values (((r0 c0) (reasoning-parser-feed-piece! p 'reasoning "thought\n")))
          (check r0 => "")
          (check c0 => ""))
        (let-values (((r1 c1) (reasoning-parser-feed-piece! p 'reasoning "Step 1: analyze KV prefix.")))
          (check r1 => "Step 1: analyze KV prefix.")
          (check c1 => ""))
        (let-values (((r2 c2) (reasoning-parser-feed-piece! p 'reasoning " Step 2: excise thought.")))
          (check r2 => " Step 2: excise thought.")
          (check c2 => ""))
        (let-values (((r3 c3) (reasoning-parser-feed-piece! p 'content "Final answer: 42.")))
          (check r3 => "")
          (check c3 => "Final answer: 42.")
          (check (reasoning-parser-phase p) => +REASONING-PHASE-CONTENT+)))
      ;; Live StandardThinkTagParser: delimiter-free chunks fastpath, BPE-split `</th` + `ink>` uses LALR(1)
      (let ((p (create-streaming-reasoning-parser StandardThinkTagParser.)))
        (let-values (((r0 c0) (reasoning-parser-feed-piece! p 'raw "<think>")))
          (check r0 => "")
          (check c0 => ""))
        (let-values (((r1 c1) (reasoning-parser-feed-piece! p 'raw "Plain reasoning without angle brackets.")))
          (check r1 => "Plain reasoning without angle brackets.")
          (check c1 => ""))
        (let-values (((r2 c2) (reasoning-parser-feed-piece! p 'raw " Tail</th")))
          (check r2 => " Tail")
          (check c2 => ""))
        (let-values (((r3 c3) (reasoning-parser-feed-piece! p 'raw "ink>Done!")))
          (check r3 => "")
          (check c3 => "Done!"))))

    (test-case "zero-alloc staged SSE reasoning_content delta codec produces valid OpenAI SSE JSON"
      (let* ((buf (make-u8vector 2048 0))
             (n   (encode-sse-reasoning-delta-into!
                    buf 0 "chatcmpl-test-1" 1700000000 "local-model" 0
                    "Line 1\n\"quoted\" & 中文"))
             (s   (utf8->string (subu8vector buf 0 n))))
        (check (fx> n 0) => #t)
        (check (%str-prefix? s "data: ") => #t)
        (check (%str-suffix? s "\n\n") => #t)
        (let* ((json-s (substring s 6 (fx- (string-length s) 2)))
               (jopts  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
               (obj    (string->json json-s jopts))
               (chs    (hash-ref obj "choices"))
               (delta  (hash-ref (car chs) "delta")))
          (check (hash-ref obj "id") => "chatcmpl-test-1")
          (check (hash-ref obj "created") => 1700000000)
          (check (hash-ref obj "model") => "local-model")
          (check (hash-ref delta "reasoning_content") => "Line 1\n\"quoted\" & 中文")))
      ;; Convenience allocating helper matches byte-for-byte
      (let* ((u8  (encode-sse-reasoning-delta-u8 "cid-2" 1234 "m2" 0 "abc"))
             (buf (make-u8vector 512 0))
             (n   (encode-sse-reasoning-delta-into! buf 0 "cid-2" 1234 "m2" 0 "abc")))
        (check (u8vector-length u8) => n)
        (check (utf8->string u8) => (utf8->string (subu8vector buf 0 n)))))))
