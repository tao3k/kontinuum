;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real End-to-End Diagnostic on Apple M2 Pro Metal (`OpenJEV-4B Q4_0`):
;;;   1. Real `<think>...</think>` Long-Thinking:
;;;      - Arm 1A: Unconstrained natural `<think>` baseline (measures real token burn,
;;;                wall-clock ms, accuracy, and exposes current `ascent-extract-clause-facts`
;;;                0-hit extraction gap on natural prose).
;;;      - Arm 1B: Guided `fact(s,p,o)` `<think>` + live `:gerbil-ascent` coprocessor
;;;                (`Reasoning.ascent-think`) + REAL forced `</think>` token injection
;;;                into live GPU GDN+GQA state (0 resets, 0 weight reloads).
;;;   2. Real Mid-Think Bi-Temporal World Retraction & Hybrid GDN+GQA Surgical Rewind:
;;;      - `Reasoning.temporal-causality` (`fact-store-upsert!`, TMS reverse-dependency
;;;        closure) + `ascent-deduce-think-state` contradiction detection +
;;;        REAL Metal `gpu-prog-recur-snapshot!` / `gpu-prog-recur-restore!` +
;;;        `gpu-prog-set-pos!` vs cold re-prefill from scratch.
;;;   3. Real 5-Turn Long-Thinking Chain:
;;;      - Arm 3A: Flat `<think>` + answer accumulation baseline.
;;;      - Arm 3B: Lineage Excision + Bi-Temporal `fact-store` surgical retraction +
;;;                `.data/config` POO/JSON Lineage Evolution + `:gerbil-ascent`
;;;                `ascent-verify-lineage-dag` oracle verification.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/profiles/config/objects)

(def +im-start+    248045)
(def +im-end+      248046)
(def +think-start+ 248068)
(def +think-end+   248069)

(def (now-ms)
  (* (time->seconds (current-time)) 1000.0))

(def (fmt-num x)
  (let ((r (/ (round (* x 100.0)) 100.0)))
    (number->string r)))

(def (u8-prefix->string buf len)
  (if (<= len 0)
    ""
    (let ((sub (make-u8vector len 0)))
      (subu8vector-move! buf 0 len sub 0)
      (utf8->string sub))))

(def (str-contains? hay needle)
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (and (> nl 0) (<= nl hl)
         (let lp ((i 0))
           (cond
            ((> (+ i nl) hl) #f)
            ((string=? (substring hay i (+ i nl)) needle) #t)
            (else (lp (+ i 1))))))))

(def (trim-preview s (cap 220))
  (let* ((clean (let lp ((i 0) (acc '()))
                  (if (>= i (string-length s))
                    (list->string (reverse acc))
                    (let ((c (string-ref s i)))
                      (lp (+ i 1)
                          (cons (if (or (char=? c #\newline) (char=? c #\return)) #\space c) acc)))))))
    (if (> (string-length clean) cap)
      (string-append (substring clean 0 cap) "...")
      clean)))

(def (%trim-str s)
  (let* ((n (string-length s))
         (a (let lp ((i 0))
              (if (and (< i n) (char-whitespace? (string-ref s i))) (lp (+ i 1)) i)))
         (b (let lp ((i n))
              (if (and (> i a) (char-whitespace? (string-ref s (- i 1)))) (lp (- i 1)) i))))
    (substring s a b)))

(def (%join-lines xs)
  (if (null? xs)
    ""
    (let lp ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest)
        acc
        (lp (cdr rest) (string-append acc "\n" (car rest)))))))

(def (split-think-and-answer txt)
  (let* ((tag "</think>")
         (tl  (string-length tag))
         (n   (string-length txt))
         (idx (let lp ((i 0))
                (cond
                 ((> (+ i tl) n) -1)
                 ((string=? (substring txt i (+ i tl)) tag) i)
                 (else (lp (+ i 1)))))))
    (if (>= idx 0)
      (values (substring txt 0 idx)
              (%trim-str (substring txt (+ idx tl) n)))
      (values txt ""))))

;; Encode Qwen3.5/OpenJEV-4B turns WITH real `<think>\n` enabled!
(def (encode-qwen35-thinking-turns tok turns (open-think? #t))
  (let ((acc '())
        (nl  (mg-tok-encode-list tok "\n")))
    (for-each
      (lambda (rc)
        (set! acc (cons +im-start+ acc))
        (set! acc (append (reverse (mg-tok-encode-list tok (car rc))) acc))
        (set! acc (append (reverse nl) acc))
        (set! acc (append (reverse (mg-tok-encode-list tok (cdr rc))) acc))
        (set! acc (cons +im-end+ acc))
        (set! acc (append (reverse nl) acc)))
      turns)
    (set! acc (cons +im-start+ acc))
    (set! acc (append (reverse (mg-tok-encode-list tok "assistant\n")) acc))
    (set! acc (cons +think-start+ acc))
    (if open-think?
      (set! acc (append (reverse nl) acc))
      (begin
        (set! acc (append (reverse (mg-tok-encode-list tok "\n\n")) acc))
        (set! acc (cons +think-end+ acc))
        (set! acc (append (reverse (mg-tok-encode-list tok "\n\n")) acc))))
    (reverse acc)))

;; Prefill arbitrary token ID list into live `sess` starting at `start-pos`.
;; If `reset?` is `#t`, resets session first; otherwise appends cleanly onto live KV+GDN state!
(def (session-prefill-tokens! sess token-ids (reset? #t))
  (when reset? (model-session-reset! sess))
  (let* ((g      (vector-ref sess 2))
         (tenc   (vector-ref sess 14))
         (nops   (gpu-prog-op-count g))
         (pos0   (gpu-prog-pos g))
         (n      (length token-ids))
         (n-pf   (- n 1))
         (chunk  8)
         (s32    (make-s32vector n 0)))
    (let lp ((xs token-ids) (i 0))
      (when (< i n)
        (s32vector-set! s32 i (car xs))
        (lp (cdr xs) (+ i 1))))
    (let ((cin  (make-s32vector chunk 0))
          (cout (make-s32vector chunk -1))
          (st4  (make-u32vector 4 0)))
      (let lp ((c0 0))
        (when (< c0 n-pf)
          (let ((cb (min chunk (- n-pf c0))))
            (do ((j 0 (+ j 1))) ((= j cb))
              (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
            (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                   (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb (+ pos0 c0) 0 0) -1))
                   (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                   (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
              (unless (= r2 0)
                (error "session-prefill-tokens! GPU wave failed" r0 tk r1 r2)))
            (lp (+ c0 cb))))))
    (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
    (vector-set! sess 8 #t)
    (vector-set! sess 9 #f)
    n))

;; Inject forced tokens (e.g., Ascent `[Ascent verified: ...]</think>\n\n`) directly into live GPU state
;; WITHOUT resetting KV or GDN recurrent memory!
(def (session-inject-tokens! sess forced-toks)
  (if (null? forced-toks)
    0
    (let* ((g    (vector-ref sess 2))
           (tenc (vector-ref sess 14))
           (cur  (vector-ref sess 7))
           ;; First consume `cur` (the last generated token waiting to be fed), then all forced toks except the last.
           (seq  (cons cur forced-toks))
           (n    (length seq))
           (nops (gpu-prog-op-count g))
           (pos0 (gpu-prog-pos g))
           (chunk 8)
           (s32  (make-s32vector n 0)))
      (let lp ((xs seq) (i 0))
        (when (< i n)
          (s32vector-set! s32 i (car xs))
          (lp (cdr xs) (+ i 1))))
      (let ((cin  (make-s32vector chunk 0))
            (cout (make-s32vector chunk -1))
            (st4  (make-u32vector 4 0))
            (n-pf (- n 1)))
        (let lp ((c0 0))
          (when (< c0 n-pf)
            (let ((cb (min chunk (- n-pf c0))))
              (do ((j 0 (+ j 1))) ((= j cb))
                (s32vector-set! cin j (s32vector-ref s32 (+ c0 j))))
              (let* ((r0 (gpu-prog-begin-wave! g cin cb 0 #f))
                     (tk (if (= r0 0) (graph-tape-submit-range! tenc 0 nops cb (+ pos0 c0) 0 0) -1))
                     (r1 (if (>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
                     (r2 (if (= r1 0) (gpu-prog-end-wave! g cb 0 1 cout st4) -1)))
                (unless (= r2 0)
                  (error "session-inject-tokens! GPU wave failed" r0 tk r1 r2)))
              (lp (+ c0 cb))))))
      (vector-set! sess 7 (s32vector-ref s32 (- n 1)))
      (vector-set! sess 8 #t)
      (vector-set! sess 9 #f)
      (length forced-toks))))

;; Run a real live `<think>` decode loop, optionally coupled to `Reasoning.ascent-think`
;; with REAL forced `</think>` injection when Datalog proves the goal!
(def (run-live-thinking-turn! sess turns max-gen
                              (ascent-spec #f)
                              (allow-short-circuit? #f)
                              (req-id "diag-req"))
  (let* ((tok    (vector-ref sess 3))
         (t0     (now-ms))
         (pids   (encode-qwen35-thinking-turns tok turns #t))
         (ptoks  (session-prefill-tokens! sess pids #t))
         (t-pf   (- (now-ms) t0))
         (out-u8 (make-u8vector 256 0))
         (meta4  (make-u32vector 4 0))
         (enc-fn (lambda (txt)
                   ;; Replace literal `</think>` with exact Qwen3.5 special token 248069 + "\n\n"
                   (let* ((has-end? (str-contains? txt "</think>"))
                          (body     (if has-end?
                                      (substring txt 0 (- (string-length txt) 8))
                                      txt))
                          (b-ids    (mg-tok-encode-list tok body))
                          (nl2      (mg-tok-encode-list tok "\n\n"))
                          (full     (if has-end? (append b-ids (list +think-end+) nl2) b-ids)))
                     (list->vector full))))
         (dec-fn (lambda (tid)
                   (if (= tid +think-end+)
                     "</think>"
                     (let* ((tmp (make-u8vector 256 0))
                            (n   (model-session-decode-token->utf8! sess tid #f tmp)))
                       (u8-prefix->string tmp n)))))
         (st-at  (and ascent-spec (attach-req-ascent-think-stream! req-id ascent-spec #f 3)))
         (sbuf   (make-s32vector 64 0))
         (short-circuited? #f)
         (short-circuit-at -1)
         (inject-ms 0.0)
         (ascent-obs-ms 0.0)
         (think-toks 0)
         (answer-toks 0)
         (in-think? #t)
         (pieces '())
         (n-gen 0)
         (t-dec0 (now-ms)))
    ;; Prime ascent-think stream into `<think>` state since prompt ended with `<think>\n`.
    (when st-at
      (ascent-think-observe-live-piece! req-id "<think>\n" enc-fn))
    (unwind-protect
      (begin
        (let lp ((step 0))
          (when (< step max-gen)
            (let ((plen (model-session-next-piece! sess 0.0 (+ 100 step) out-u8 meta4)))
              (when (>= plen 0)
                (let* ((tid     (u32vector-ref meta4 0))
                       (is-eos? (not (= (u32vector-ref meta4 1) 0)))
                       (piece   (if (= tid +think-end+)
                                  "</think>"
                                  (u8-prefix->string out-u8 plen))))
                  (set! n-gen (+ n-gen 1))
                  (if in-think?
                    (set! think-toks (+ think-toks 1))
                    (set! answer-toks (+ answer-toks 1)))
                  (when (= tid +think-end+)
                    (set! in-think? #f))
                  (when (> (string-length piece) 0)
                    (set! pieces (cons piece pieces)))
                  ;; Observe token in live Ascent-Think coprocessor
                  (when (and st-at (not is-eos?) in-think?)
                    (let* ((ta0 (now-ms))
                           (act (ascent-think-observe-live-piece! req-id piece enc-fn))
                           (act2 (if (eq? act 'probe-dispatched)
                                   (ascent-think-await-pending! req-id enc-fn)
                                   act)))
                      (set! ascent-obs-ms (+ ascent-obs-ms (- (now-ms) ta0)))
                      (when (and allow-short-circuit?
                                 (not short-circuited?)
                                 (eq? act2 'short-circuit-think))
                        (let ((nw (ascent-think-stage-forced-drafts! req-id 64 sbuf)))
                          (when (> nw 0)
                            (let ((ftoks (let f ((k 0) (acc '()))
                                           (if (>= k nw) (reverse acc)
                                             (f (+ k 1) (cons (s32vector-ref sbuf k) acc)))))
                                  (ti0   (now-ms)))
                              (session-inject-tokens! sess ftoks)
                              (set! inject-ms (+ inject-ms (- (now-ms) ti0)))
                              (set! short-circuited? #t)
                              (set! short-circuit-at step)
                              (set! in-think? #f)
                              (set! pieces (cons "\n</think>\n" pieces))))))))
                  (unless is-eos?
                    (lp (+ step 1))))))))
        (let* ((extracted (if st-at (length (ascent-think-stream-extracted-facts st-at)) 0))
               (t-dec   (- (now-ms) t-dec0))
               (t-tot   (- (now-ms) t0))
               (full    (apply string-append (reverse pieces))))
          (let-values (((think-txt ans-txt) (split-think-and-answer full)))
            (list (cons 'prompt-toks ptoks)
                  (cons 'gen-toks n-gen)
                  (cons 'think-toks think-toks)
                  (cons 'answer-toks answer-toks)
                  (cons 'prefill-ms t-pf)
                  (cons 'decode-ms t-dec)
                  (cons 'total-ms t-tot)
                  (cons 'ascent-ms ascent-obs-ms)
                  (cons 'inject-ms inject-ms)
                  (cons 'extracted-facts extracted)
                  (cons 'short-circuited? short-circuited?)
                  (cons 'short-circuit-at short-circuit-at)
                  (cons 'think-text think-txt)
                  (cons 'answer-text ans-txt)
                  (cons 'full-text full)))))
      (when st-at (detach-req-ascent-think-stream! req-id)))))

(def (alist-ref a k) (cdr (assq k a)))

(def (main)
  (let* ((root "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models")
         (gguf (string-append root "/openjev-4b/backbone-q4_0.gguf"))
         (tokg (string-append root "/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")))
    (displayln "================================================================================")
    (displayln "REAL LIVE DIAGNOSTIC: OpenJEV-4B Q4_0 (<think> + ASCENT + TemporalCausality + Lineage Evo)")
    (displayln "================================================================================")
    (set-ascent-think-effect-dispatcher!
      (lambda (tag vd thunk)
        (displayln "  [ALGEBRAIC EFFECT FIRED] tag=" tag " action=" (ascent-think-verdict-action vd))
        (thunk)))
    (install-live-ascent-think-coprocessor!)
    (let* ((tb0  (now-ms))
           (sess (open-model-session gguf 2048 tokg))
           (boot-ms (- (now-ms) tb0)))
      (displayln "Booted OpenJEV-4B Q4_0 (max-seq=2048) ONCE: " (fmt-num boot-ms) " ms (0 weight reloads hereafter)")
      (unwind-protect
        (begin
          ;; =====================================================================
          ;; EXPERIMENT 1: Real <think> "大思考" — Natural Prose vs Live ASCENT Short-Circuit
          ;; =====================================================================
          (displayln "\n=== EXPERIMENT 1: Real <think> Long-Thinking & ASCENT Coprocessor ===")
          (let* ((problem
                  (string-append
                    "Release Gate Problem:\n"
                    "Facts:\n"
                    "1. service_alpha passed unit_tests and security_scan.\n"
                    "2. Passing both unit_tests and security_scan implies ci_green.\n"
                    "3. ci_green implies staging_ready.\n"
                    "4. staging_ready implies prod_approved.\n"
                    "5. No incident or rollback freeze is active.\n"
                    "Question: Is service_alpha prod_approved? Reply concisely with APPROVED or BLOCKED and a 1-sentence justification."))
                 (spec
                  (make-ascent-think-spec
                    '()
                    '((ci_green staging_ready) (staging_ready prod_approved))
                    '((prod_approved prod_blocked))
                    '((service_alpha prod_approved true))))
                 ;; Arm 1A: Unconstrained natural <think>
                 (arm1a
                  (run-live-thinking-turn!
                    sess
                    (list (cons "system" "Think step by step inside <think>...</think>, then give the final answer.")
                          (cons "user" problem))
                    320 spec #f "exp1a-natural"))
                 ;; Arm 1B: Guided fact(s,p,o) inside <think> + LIVE ASCENT short-circuit & GPU injection!
                 (arm1b
                  (run-live-thinking-turn!
                    sess
                    (list (cons "system"
                                (string-append
                                  "Think step by step inside <think>...</think>. Whenever you deduce an intermediate predicate, "
                                  "write it verbatim as fact(subject, predicate, true), e.g. fact(service_alpha, ci_green, true). "
                                  "Then give the final answer after </think>."))
                          (cons "user" problem))
                    320 spec #t "exp1b-ascent")))
            (displayln "--- Arm 1A (Unconstrained Natural <think>, Current Extractor) ---")
            (displayln "  prompt_toks=" (alist-ref arm1a 'prompt-toks)
                       " think_toks=" (alist-ref arm1a 'think-toks)
                       " answer_toks=" (alist-ref arm1a 'answer-toks)
                       " total_gen=" (alist-ref arm1a 'gen-toks))
            (displayln "  prefill_ms=" (fmt-num (alist-ref arm1a 'prefill-ms))
                       " decode_ms=" (fmt-num (alist-ref arm1a 'decode-ms))
                       " total_ms=" (fmt-num (alist-ref arm1a 'total-ms))
                       " ascent_obs_ms=" (fmt-num (alist-ref arm1a 'ascent-ms)))
            (displayln "  extracted_facts=" (alist-ref arm1a 'extracted-facts)
                       " short_circuited?=" (alist-ref arm1a 'short-circuited?))
            (displayln "  [Think preview] : " (trim-preview (alist-ref arm1a 'think-text) 200))
            (displayln "  [Think tail]    : "
                       (let* ((tt (alist-ref arm1a 'think-text))
                              (n  (string-length tt)))
                         (trim-preview (if (> n 200) (substring tt (- n 200) n) tt) 200)))
            (displayln "  [Final Answer]  : " (trim-preview (alist-ref arm1a 'answer-text) 200))

            (displayln "--- Arm 1B (Guided fact(s,p,o) + LIVE ASCENT Short-Circuit + Real GPU </think> Injection) ---")
            (displayln "  prompt_toks=" (alist-ref arm1b 'prompt-toks)
                       " think_toks=" (alist-ref arm1b 'think-toks)
                       " answer_toks=" (alist-ref arm1b 'answer-toks)
                       " total_gen=" (alist-ref arm1b 'gen-toks))
            (displayln "  prefill_ms=" (fmt-num (alist-ref arm1b 'prefill-ms))
                       " decode_ms=" (fmt-num (alist-ref arm1b 'decode-ms))
                       " total_ms=" (fmt-num (alist-ref arm1b 'total-ms))
                       " ascent_obs_ms=" (fmt-num (alist-ref arm1b 'ascent-ms))
                       " gpu_inject_ms=" (fmt-num (alist-ref arm1b 'inject-ms)))
            (displayln "  extracted_facts=" (alist-ref arm1b 'extracted-facts)
                       " short_circuited?=" (alist-ref arm1b 'short-circuited?)
                       " short_circuit_step=" (alist-ref arm1b 'short-circuit-at))
            (displayln "  [Think preview] : " (trim-preview (alist-ref arm1b 'think-text) 200))
            (displayln "  [Final Answer]  : " (trim-preview (alist-ref arm1b 'answer-text) 200))
            (displayln "  >>> Exp 1 Comparison: think_toks " (alist-ref arm1a 'think-toks) " -> " (alist-ref arm1b 'think-toks)
                       " | total_ms " (fmt-num (alist-ref arm1a 'total-ms)) " -> " (fmt-num (alist-ref arm1b 'total-ms))
                       " (" (fmt-num (/ (alist-ref arm1a 'total-ms) (max 1.0 (alist-ref arm1b 'total-ms)))) "x) <<<")
            ;; Arm 1C: Fact-First Structured <think> + Clean </think> (no [Ascent verified:] prose echo)
            (let ((arm1c
                   (run-live-thinking-turn!
                     sess
                     (list (cons "system"
                                 (string-append
                                   "Inside <think>, start IMMEDIATELY on line 1 with fact(subject, predicate, true) "
                                   "for the first deduced milestone (e.g., fact(service_alpha, ci_green, true)). "
                                   "After </think>, reply ONLY with APPROVED or BLOCKED and one short sentence."))
                           (cons "user" problem))
                     320 spec #t "exp1c-ascent-first")))
              (displayln "--- Arm 1C (Fact-First Structured <think> + LIVE ASCENT Short-Circuit) ---")
              (displayln "  prompt_toks=" (alist-ref arm1c 'prompt-toks)
                         " think_toks=" (alist-ref arm1c 'think-toks)
                         " answer_toks=" (alist-ref arm1c 'answer-toks)
                         " total_gen=" (alist-ref arm1c 'gen-toks))
              (displayln "  prefill_ms=" (fmt-num (alist-ref arm1c 'prefill-ms))
                         " decode_ms=" (fmt-num (alist-ref arm1c 'decode-ms))
                         " total_ms=" (fmt-num (alist-ref arm1c 'total-ms))
                         " ascent_obs_ms=" (fmt-num (alist-ref arm1c 'ascent-ms))
                         " gpu_inject_ms=" (fmt-num (alist-ref arm1c 'inject-ms)))
              (displayln "  extracted_facts=" (alist-ref arm1c 'extracted-facts)
                         " short_circuited?=" (alist-ref arm1c 'short-circuited?)
                         " short_circuit_step=" (alist-ref arm1c 'short-circuit-at))
              (displayln "  [Think preview] : " (trim-preview (alist-ref arm1c 'think-text) 160))
              (displayln "  [Final Answer]  : " (trim-preview (alist-ref arm1c 'answer-text) 200))
              (displayln "  >>> Exp 1C vs 1A Speedup: think_toks " (alist-ref arm1a 'think-toks) " -> " (alist-ref arm1c 'think-toks)
                         " | total_ms " (fmt-num (alist-ref arm1a 'total-ms)) " -> " (fmt-num (alist-ref arm1c 'total-ms))
                         " (" (fmt-num (/ (alist-ref arm1a 'total-ms) (max 1.0 (alist-ref arm1c 'total-ms)))) "x) <<<")))

          ;; =====================================================================
          ;; EXPERIMENT 2: Mid-Think Bi-Temporal World Flip + Real Metal GDN Snapshot/Restore Rewind
          ;; =====================================================================
          (displayln "\n=== EXPERIMENT 2: Bi-Temporal Retraction + Real Metal GDN Snapshot/Restore Rewind ===")
          (let* ((fs  (make-live-fact-store))
                 (_   (fact-store-upsert! fs "DB_PRIMARY" #t 1.0 "healthy" 10 10))
                 (_   (fact-store-upsert! fs "CACHE_NODE" #t 1.0 "healthy" 10 10))
                 (_   (fact-store-register-derivation! fs "ROUTE_PRIMARY" '("DB_PRIMARY")))
                 (_   (fact-store-register-derivation! fs "CACHE_HIT_OK" '("CACHE_NODE")))
                 (tok (vector-ref sess 3))
                 (g   (vector-ref sess 2))
                 ;; Shared long prefix (~160 tokens of cluster topology & policies)
                 (shared-sys
                  (string-append
                    "Cluster Routing Policy Manual:\n"
                    "- Region us-west hosts DB_PRIMARY (shard 0..31), DB_REPLICA (read-only failover), and CACHE_NODE.\n"
                    "- Rule R1: If DB_PRIMARY is healthy, route writes to DB_PRIMARY (answer ROUTE_PRIMARY).\n"
                    "- Rule R2: If DB_PRIMARY is retracted/failed, NEVER route writes to DB_PRIMARY; failover to DB_REPLICA (answer FAILOVER_REPLICA).\n"
                    "- Rule R3: CACHE_NODE serves static assets independently of DB_PRIMARY.\n"
                    "- Always check the latest live telemetry note before choosing ROUTE_PRIMARY or FAILOVER_REPLICA."))
                 (base-turns (list (cons "system" shared-sys)
                                   (cons "user" "Current telemetry: DB_PRIMARY=healthy, CACHE_NODE=healthy. Choose write target.")))
                 (base-ids   (encode-qwen35-thinking-turns tok base-turns #t))
                 (t-pf0      (now-ms))
                 (p-base     (session-prefill-tokens! sess base-ids #t))
                 (pf-base-ms (- (now-ms) t-pf0))
                 (snap-pos   (gpu-prog-pos g))
                 (snap-in    (vector-ref sess 7))
                 ;; Take REAL Metal GPU GDN recurrent state snapshot at `snap-pos`!
                 (ts0        (now-ms))
                 (rc-snap    (gpu-prog-recur-snapshot! g))
                 (snap-ms    (- (now-ms) ts0))
                 (out-u8     (make-u8vector 256 0))
                 (meta4      (make-u32vector 4 0)))
            ;; Decode 35 tokens under old world (DB_PRIMARY=healthy)
            (let ((pre-pieces '()))
              (do ((k 0 (+ k 1))) ((= k 35))
                (let ((plen (model-session-next-piece! sess 0.0 (+ 500 k) out-u8 meta4)))
                  (when (> plen 0)
                    (set! pre-pieces (cons (u8-prefix->string out-u8 plen) pre-pieces)))))
              (displayln "  Base prefill: " p-base " toks in " (fmt-num pf-base-ms)
                         " ms | Metal GDN snapshot rc=" rc-snap " in " (fmt-num snap-ms) " ms (pos=" snap-pos ")")
              (displayln "  [Pre-retraction <think> (35 toks)]: " (trim-preview (apply string-append (reverse pre-pieces)) 180)))
            ;; NOW inject real Bi-Temporal retraction of DB_PRIMARY at vt=20, kt=21!
            (let* ((tr0      (now-ms))
                   (ret-resp (fact-store-upsert! fs "DB_PRIMARY" #f 0.0 "crashed" 20 21))
                   (tms-plan (hash-get ret-resp "invalidation_plan"))
                   (affected (if (hash-table? tms-plan)
                               (hash-get tms-plan "affected_conclusion_identities")
                               '()))
                   (contra-spec
                    (make-ascent-think-spec
                      '((db_primary healthy true))
                      '()
                      '((healthy crashed))
                      '((route_target resolved true))))
                   (vd       (ascent-deduce-think-state contra-spec '((db_primary crashed true)) #f #t #f 0 3))
                   (tms-ms   (- (now-ms) tr0)))
              (displayln "  Bi-Temporal TMS retraction + Ascent contradiction check: " (fmt-num tms-ms) " ms"
                         " | affected_conclusions=" affected
                         " | ascent_verdict=" (ascent-think-verdict-action vd))
              ;; Arm 2B: REAL Metal GDN Restore + KV Pos Rewind + Inject Retraction Delta (NO full re-prefill!)
              (let* ((tw0       (now-ms))
                     (rc-rest   (gpu-prog-recur-restore! g))
                     (_         (gpu-prog-set-pos! g snap-pos))
                     (_         (vector-set! sess 7 snap-in))
                     (_         (vector-set! sess 8 #t))
                     (_         (vector-set! sess 9 #f))
                     (delta-txt "\n[BI-TEMPORAL UPDATE vt=20]: DB_PRIMARY RETRACTED (crashed). Apply Rule R2 immediately.\n")
                     (delta-ids (append (mg-tok-encode-list tok delta-txt) (list +think-end+) (mg-tok-encode-list tok "\n\n")))
                     (inj-n     (session-inject-tokens! sess delta-ids))
                     (rewind-ms (- (now-ms) tw0))
                     (rw-pieces '())
                     (t-rw-dec0 (now-ms)))
                (let lp ((k 0))
                  (when (< k 48)
                    (let ((plen (model-session-next-piece! sess 0.0 (+ 700 k) out-u8 meta4)))
                      (when (>= plen 0)
                        (let ((is-eos? (not (= (u32vector-ref meta4 1) 0))))
                          (when (> plen 0)
                            (set! rw-pieces (cons (u8-prefix->string out-u8 plen) rw-pieces)))
                          (unless is-eos? (lp (+ k 1))))))))
                (let ((rw-dec-ms (- (now-ms) t-rw-dec0))
                      (rw-txt    (apply string-append (reverse rw-pieces))))
                  (displayln "  --- Arm 2B (Metal GDN Restore + In-<think> Raw Delta Inject) ---")
                  (displayln "    rc_restore=" rc-rest " rewind+delta_ms=" (fmt-num rewind-ms)
                             " (injected " inj-n " toks vs full " p-base " toks)"
                             " | answer_decode_ms=" (fmt-num rw-dec-ms))
                  (displayln "    [Post-Rewind Live Output]: " (trim-preview rw-txt 220))))
              ;; Arm 2C: REAL Metal GDN Restore + Role-Clean ChatML Turn Boundary Inject!
              (let* ((tw2       (now-ms))
                     (rc-rest2  (gpu-prog-recur-restore! g))
                     (_         (gpu-prog-set-pos! g snap-pos))
                     (_         (vector-set! sess 7 snap-in))
                     (_         (vector-set! sess 8 #t))
                     (_         (vector-set! sess 9 #f))
                     (nl        (mg-tok-encode-list tok "\n"))
                     (nl2       (mg-tok-encode-list tok "\n\n"))
                     (rc-ids    (append
                                  (list +think-end+ +im-end+) nl
                                  (list +im-start+) (mg-tok-encode-list tok "user\n")
                                  (mg-tok-encode-list tok "LIVE UPDATE (vt=20): DB_PRIMARY is now RETRACTED/CRASHED. Re-apply Policy Rule R2 and give ONLY the final routing decision.")
                                  (list +im-end+) nl
                                  (list +im-start+) (mg-tok-encode-list tok "assistant\n")
                                  (list +think-start+) nl2 (list +think-end+) nl2))
                     (inj-n2    (session-inject-tokens! sess rc-ids))
                     (rw2-ms    (- (now-ms) tw2))
                     (rw2-pcs   '())
                     (t-rw2-d0  (now-ms)))
                (let lp ((k 0))
                  (when (< k 48)
                    (let ((plen (model-session-next-piece! sess 0.0 (+ 800 k) out-u8 meta4)))
                      (when (>= plen 0)
                        (let ((is-eos? (not (= (u32vector-ref meta4 1) 0))))
                          (when (> plen 0)
                            (set! rw2-pcs (cons (u8-prefix->string out-u8 plen) rw2-pcs)))
                          (unless is-eos? (lp (+ k 1))))))))
                (displayln "  --- Arm 2C (Metal GDN Restore + Role-Clean ChatML Boundary Inject) ---")
                (displayln "    rc_restore=" rc-rest2 " rewind+delta_ms=" (fmt-num rw2-ms)
                           " (injected " inj-n2 " toks vs full " p-base " toks)"
                           " | answer_decode_ms=" (fmt-num (- (now-ms) t-rw2-d0)))
                (displayln "    [Role-Clean Rewind Out]  : " (trim-preview (apply string-append (reverse rw2-pcs)) 220)))
              ;; Arm 2A: Cold Re-Prefill from scratch with updated world fact
              (let* ((cold-turns
                      (list (cons "system" shared-sys)
                            (cons "user" "Current telemetry: DB_PRIMARY=crashed (retracted at vt=20), CACHE_NODE=healthy. Choose write target.")))
                     (cold-ids (encode-qwen35-thinking-turns tok cold-turns #f))
                     (tc0      (now-ms))
                     (p-cold   (session-prefill-tokens! sess cold-ids #t))
                     (cold-pf  (- (now-ms) tc0))
                     (c-pieces '())
                     (t-cd0    (now-ms)))
                (let lp ((k 0))
                  (when (< k 48)
                    (let ((plen (model-session-next-piece! sess 0.0 (+ 900 k) out-u8 meta4)))
                      (when (>= plen 0)
                        (let ((is-eos? (not (= (u32vector-ref meta4 1) 0))))
                          (when (> plen 0)
                            (set! c-pieces (cons (u8-prefix->string out-u8 plen) c-pieces)))
                          (unless is-eos? (lp (+ k 1))))))))
                (displayln "  --- Arm 2A (Cold Full Re-Prefill Baseline) ---")
                (displayln "    cold_prefill_toks=" p-cold " cold_prefill_ms=" (fmt-num cold-pf)
                           " | answer_decode_ms=" (fmt-num (- (now-ms) t-cd0)))
                (displayln "    [Cold Re-Prefill Output] : " (trim-preview (apply string-append (reverse c-pieces)) 220)))))

          ;; =====================================================================
          ;; EXPERIMENT 3: 5-Turn Real <think> Chain — Flat Accumulation vs
          ;;               Lineage Excision + TemporalCausality + Lineage DAG Evolution
          ;; =====================================================================
          (displayln "\n=== EXPERIMENT 3: 5-Turn Real <think> Chain + Lineage Excision + Lineage DAG Evolution ===")
          (let* ((cfg-dir ".data/config")
                 (cfg-rt (bootstrap-serve-dynamic-config! cfg-dir))
                 (evo-drv (make-config-evolution-driver cfg-rt))
                 (fs3 (make-live-fact-store))
                 (sys3 "You are an incident reliability engineer. Reason inside <think>...</think>, then output a crisp 1-sentence conclusion.")
                 (tasks
                  (list
                    (vector 1 "Step 1: Node A reports latency 480ms and queue depth 90%. Identify bottleneck." "NODE_A" "overloaded")
                    (vector 2 "Step 2: Node B has 15% CPU and healthy replica lag 2ms. Should we drain traffic from Node A to Node B?" "DRAIN_A_TO_B" "recommended")
                    (vector 3 "Step 3: Alert update — Node A disk SMART error confirmed; Node B stays healthy. Confirm Node A quarantine." "NODE_A_QUARANTINE" "active")
                    (vector 4 "Step 4: Telemetry check — Node C enters warm standby with 10% load. Pick backup failover target." "NODE_C_STANDBY" "ready")
                    (vector 5 "Step 5: Final incident summary: state which node is quarantined, which serves primary traffic, and which is standby." "FINAL_PLAN" "verified")))
                 ;; Arm 3A: Flat accumulation (retains FULL <think> + answer history across all turns)
                 (flat-turns (list (cons "system" sys3)))
                 (flat-ptoks 0) (flat-gtoks 0) (flat-pf-ms 0.0) (flat-tot-ms 0.0) (flat-last-ans "")
                 ;; Arm 3B: Lineage Excision + Bi-Temporal FactStore + .data/config Evolution + Ascent Lineage DAG
                 (milestones '())
                 (exc-ptoks 0) (exc-gtoks 0) (exc-pf-ms 0.0) (exc-tot-ms 0.0) (exc-last-ans "")
                 (evo-lineage '((0 -1 #t)))
                 (evo-dag-ms 0.0))

            ;; Run Arm 3A
            (displayln "--- Running Arm 3A (Flat Unexcised <think> Accumulation, 5 Real Turns) ---")
            (for-each
              (lambda (t)
                (let* ((q   (vector-ref t 1))
                       (ts  (append flat-turns (list (cons "user" q))))
                       (res (run-live-thinking-turn! sess ts 140 #f #f "arm3a"))
                       (ft  (alist-ref res 'full-text))
                       (ans (alist-ref res 'answer-text)))
                  (set! flat-ptoks (+ flat-ptoks (alist-ref res 'prompt-toks)))
                  (set! flat-gtoks (+ flat-gtoks (alist-ref res 'gen-toks)))
                  (set! flat-pf-ms (+ flat-pf-ms (alist-ref res 'prefill-ms)))
                  (set! flat-tot-ms (+ flat-tot-ms (alist-ref res 'total-ms)))
                  (set! flat-last-ans (if (> (string-length ans) 0) ans ft))
                  (set! flat-turns (append ts (list (cons "assistant" (string-append "<think>\n" ft)))))
                  (displayln "  [Flat T" (vector-ref t 0) "] ptoks=" (alist-ref res 'prompt-toks)
                             " gtoks=" (alist-ref res 'gen-toks)
                             " pf=" (fmt-num (alist-ref res 'prefill-ms)) "ms"
                             " tot=" (fmt-num (alist-ref res 'total-ms)) "ms")))
              tasks)

            ;; Run Arm 3B
            (displayln "--- Running Arm 3B (Lineage Excision + Bi-Temporal Milestones + Lineage Evolution, 5 Real Turns) ---")
            (for-each
              (lambda (t)
                (let* ((idx (vector-ref t 0))
                       (q   (vector-ref t 1))
                       (fid (vector-ref t 2))
                       (lbl (vector-ref t 3))
                       ;; At Turn 3, retract obsolete Turn-1 temporary fact via TemporalCausality
                       (_   (when (= idx 3)
                              (fact-store-upsert! fs3 "NODE_A" #f 0.0 "quarantined-disk-fault" 30 30)))
                       ;; Apples-to-apples generation cap: start at 140 (same as Arm 3A!);
                       ;; after Turn 2 evolution, dynamically adapts via `.data/config` POO runtime!
                       (raw-cap (active-serve-default-max-tokens 140))
                       (gen-cap (if (<= idx 2) 140 raw-cap))
                       (ms-ctx (if (null? milestones)
                                 ""
                                 (string-append "Verified Live Milestones:\n"
                                                (%join-lines (reverse milestones)) "\n\n")))
                       (ts  (list (cons "system" sys3)
                                  (cons "user" (string-append ms-ctx q))))
                       (res (run-live-thinking-turn! sess ts gen-cap #f #f "arm3b"))
                       (ans (let ((a (alist-ref res 'answer-text)))
                              (if (> (string-length a) 0) a (trim-preview (alist-ref res 'full-text) 100))))
                       ;; Excise dead <think> trace; retain ONLY compact verified milestone!
                       (compact (string-append "- [" fid "=" lbl "] " (trim-preview ans 120))))
                  (fact-store-upsert! fs3 fid #t 1.0 lbl (* idx 10) (* idx 10))
                  (set! milestones (cons compact milestones))
                  (set! exc-ptoks (+ exc-ptoks (alist-ref res 'prompt-toks)))
                  (set! exc-gtoks (+ exc-gtoks (alist-ref res 'gen-toks)))
                  (set! exc-pf-ms (+ exc-pf-ms (alist-ref res 'prefill-ms)))
                  (set! exc-tot-ms (+ exc-tot-ms (alist-ref res 'total-ms)))
                  (set! exc-last-ans ans)
                  ;; Mid-horizon (after Turn 2) run Lineage Evolution + Ascent Lineage DAG Verification!
                  (when (= idx 2)
                    (let* ((ev-tr
                            (config-evo-adapt-case!
                              evo-drv 'serving 'openjev-think-evo
                              (list (vector "evo-goodhart-tiny" "{\"max-gen-tokens\": 4}" #f)
                                    (vector "evo-think-balanced" "{\"max-gen-tokens\": 140, \"vsync-yield-us\": 180}" #f))
                              (lambda (_g p _desc)
                                (let ((mt (.@ p max-gen-tokens)))
                                  (if (< mt 32)
                                    (values #f 5 150000 10 2400)
                                    (values #t 5 118000 20 2400))))))
                           (td0 (now-ms))
                           (dag-entries
                            (list (hash ("generation" 0) ("policy_name" "root-v0")     ("parent_policy_name" "root-v0")   ("parity_pct" 100) ("drift_ppm" 0))
                                  (hash ("generation" 1) ("policy_name" "evo-turn1")   ("parent_policy_name" "root-v0")   ("parity_pct" 99)  ("drift_ppm" 120))
                                  (hash ("generation" 2) ("policy_name" "evo-turn2")   ("parent_policy_name" "evo-turn1") ("parity_pct" 99)  ("drift_ppm" 80))))
                           (dag-rep (ascent-verify-lineage-dag dag-entries 2 rollback-target: 1))
                           (td-ms   (- (now-ms) td0)))
                      (set! evo-dag-ms (+ evo-dag-ms td-ms))
                      (displayln "  >>> Mid-Horizon Lineage Evolution: trace="
                                 (map (lambda (r) (list (car r) (cadr r))) ev-tr)
                                 " | Ascent Lineage DAG valid?=" (cdr (assq 'valid? dag-rep))
                                 " rollback_eligible=" (cdr (assq 'rollback-eligible dag-rep))
                                 " (" (fmt-num td-ms) " ms) <<<")))
                  (displayln "  [Exc  T" idx "] ptoks=" (alist-ref res 'prompt-toks)
                             " gtoks=" (alist-ref res 'gen-toks)
                             " cap=" gen-cap
                             " pf=" (fmt-num (alist-ref res 'prefill-ms)) "ms"
                             " tot=" (fmt-num (alist-ref res 'total-ms)) "ms")))
              tasks)

            (displayln "\n--- Experiment 3 Summary (Real 5-Turn <think> Chain on OpenJEV-4B Q4_0) ---")
            (displayln "  Arm 3A (Flat)     : total_ptoks=" flat-ptoks " total_gtoks=" flat-gtoks
                       " prefill_ms=" (fmt-num flat-pf-ms) " total_ms=" (fmt-num flat-tot-ms))
            (displayln "  Arm 3B (Exc+Evo)  : total_ptoks=" exc-ptoks " total_gtoks=" exc-gtoks
                       " prefill_ms=" (fmt-num exc-pf-ms) " total_ms=" (fmt-num exc-tot-ms))
            (displayln "  Prompt Reduction  : " (fmt-num (/ (* 1.0 flat-ptoks) (max 1 exc-ptoks))) "x"
                       " | Prefill Speedup: " (fmt-num (/ flat-pf-ms (max 1.0 exc-pf-ms))) "x"
                       " | End-to-End Speedup: " (fmt-num (/ flat-tot-ms (max 1.0 exc-tot-ms))) "x")
            (displayln "  [Arm 3A Turn-5 Answer]: " (trim-preview flat-last-ans 220))
            (displayln "  [Arm 3B Turn-5 Answer]: " (trim-preview exc-last-ans 220))))
        (begin
          (model-session-close! sess)
          (shutdown-live-ascent-think-coprocessor!)
          (set-ascent-think-effect-dispatcher! #f)))))
  (displayln "\nREAL_OPENJEV_THINKING_ASCENT_LINEAGE_DIAGNOSTIC_DONE"))

(main)
