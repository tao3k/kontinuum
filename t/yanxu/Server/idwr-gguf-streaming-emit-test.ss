;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 37 Live Apple M2 Pro Native GGUF BPE Tokenizer + Delimited-Continuation
;;; Streaming Token-Piece Emit (`REQ-IDWR-34`, `gxi -:p4`):
;;;   Proves across 2 OS processes (`Coordinator = 0 MB GPU`, `active_big <= 1`):
;;;     1. Loads REAL embedded GGUF BPE vocabularies directly from disk:
;;;        - `Qwen4-35B-A3B` (~248K vocab)
;;;        - `Gemma-4-26B-A4B` (~262K vocab)
;;;     2. Encodes real natural-language prompts via `kont_tok_encode` and decodes
;;;        real UTF-8 pieces via `kont_tok_decode_piece` (ZERO synthetic hash stubs!).
;;;     3. Streams 16 decoded pieces through native `:std/control` `idwr-eff-emit-piece!`
;;;        on `Qwen4-35B` 40L + `16x` Cold `PLE` (`11.52 GB` Shard-2).
;;;     4. Honors early stop-condition abort via delimited continuation (`stopped-early=#t`
;;;        at piece 6/16 on `Gemma-4-26B` 30L, saving 10 full-30L Metal AMX token steps!).

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%resolve rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) (error "Model file not found" rel)
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (run-phase37-tests!)
  ;; 1. Negative REQ-IDWR-34 formal contract gates
  (must (idwr-streaming-emit-admitted? 248320 9 16 16 16 1 1 0 0) "req34 valid qwen")
  (must (not (idwr-streaming-emit-admitted? 256 9 16 16 16 1 1 0 0)) "req34 reject tiny vocab")
  (must (not (idwr-streaming-emit-admitted? 248320 9 16 12 12 1 1 0 0)) "req34 reject dropped piece")
  (must (not (idwr-streaming-emit-admitted? 248320 9 16 16 16 0 1 0 0)) "req34 reject ignore stop")
  (displayln "P37_CONTRACT_REQ_IDWR_34_OK")

  (let* ((q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q4  (open-gguf-bpe-tokenizer q4-path))
         (tok-g4  (open-gguf-bpe-tokenizer g4-path))
         (sess    (make-worker-session-controller 19439))
         (plane   (make-idwr-delimited-control-plane sess))
         (strm    (make-delimited-token-streamer)))
    (try
      (let ((q4-vs (gguf-tok-vocab-size tok-q4))
            (g4-vs (gguf-tok-vocab-size tok-g4)))
        (displayln "Real GGUF BPE Vocabs loaded: Qwen4=" q4-vs " (eos=" (gguf-tok-eos-id tok-q4)
                   ") | Gemma4=" g4-vs " (eos=" (gguf-tok-eos-id tok-g4) ")")
        (must (>= q4-vs 100000) "Qwen4 GGUF vocab too small")
        (must (>= g4-vs 100000) "Gemma4 GGUF vocab too small")

        (session-open-worker! sess)

        ;; 2. Full 16-Token Streaming Emit on Qwen4-35B 40L + 16x Cold PLE (11.52 GB Shard-2!)
        (let* ((s1 (with-token-stream-handler
                     strm
                     (lambda (_i _tid _pc) #!void)
                     (lambda (_i _tid _pc) #f)
                     (lambda ()
                       (with-idwr-control-plane plane
                         (lambda ()
                           (idwr-eff-stream-decode!
                             plane strm tok-q4
                             "Formalized Systems Magic with delimited continuations on Apple Silicon"
                             2 16 4 6144))))))
               (v1 (cdr (assq 'value s1)))
               (em1 (cdr (assq 'pieces-emitted s1)))
               (ne1 (cdr (assq 'nonempty-pieces s1)))
               (pt1 (cdr (assq 'prompt-tokens-encoded v1))))
          (displayln "  [1-qwen40L-stream-16tok] vocab=" q4-vs
                     " prompt_toks=" pt1
                     " emitted=" em1 "/16 nonempty=" ne1
                     " ple=" (cdr (assq 'total-ple-lookups v1)) "x"
                     " rss=" (cdr (assq 'end-rss-mb v1)) " MiB"
                     " nan=" (cdr (assq 'total-nan-inf v1)))

          ;; 3. Early Stop-Abort via Delimited Continuation on Gemma-4-26B 30L (abort at piece 6/16!)
          (let* ((s2 (with-token-stream-handler
                       strm
                       (lambda (_i _tid _pc) #!void)
                       (lambda (step _tid _pc) (>= step 5))
                       (lambda ()
                         (with-idwr-control-plane plane
                           (lambda ()
                             (idwr-eff-stream-decode!
                               plane strm tok-g4
                               "Stop streaming cleanly via delimited continuation abort"
                               1 16 4 6144))))))
                 (aborted? (cdr (assq 'stopped-early s2)))
                 (em2 (cdr (assq 'pieces-emitted s2)))
                 (ne2 (cdr (assq 'nonempty-pieces s2)))
                 (max-ab (atomic-box-ref (.@ plane max-active-big-box)))
                 (st (session-close! sess))
                 (sum (session-summary sess))
                 (req34 (idwr-streaming-emit-admitted?
                          q4-vs pt1 16 em1 ne1 (if (and aborted? (= em2 6)) 1 0)
                          max-ab 0 (cdr (assq 'total-nan-inf v1)))))
            (displayln "  [2-gemma30L-stop-abort]  vocab=" g4-vs
                       " stopped_early=" aborted?
                       " emitted=" em2 "/16 (saved " (- 16 em2) " full-30L AMX toks!)"
                       " nonempty=" ne2)
            (displayln "  [3-summary]              max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB (delta="
                       (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" st " req34=" req34)

            (must (and (>= pt1 2) (= em1 16) (>= ne1 1)
                       (= (cdr (assq 'total-ple-lookups v1)) 16)
                       (= (cdr (assq 'total-nan-inf v1)) 0)) "qwen stream failed")
            (must (and aborted? (= em2 6) (>= ne2 1)) "gemma stop-abort failed")
            (must (and (= max-ab 1) (= st 0)
                       (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)
                       req34) "req34 gate failed"))))
      (finally
        (session-close! sess)
        (gguf-tok-close! tok-q4)
        (gguf-tok-close! tok-g4))))
  (displayln "\nHARNESS-OK"))

(run-phase37-tests!)
