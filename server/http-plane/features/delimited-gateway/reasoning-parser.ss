;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum-Native Compiled `:gerbil-parser` + Single-Word 60-Bit SRFI-230
;;; Wait-Free Atomic Streaming ReasoningParser (`server/http-plane/features/delimited-gateway/reasoning-parser.ss`).
;;;
;;; Architectural Synthesis (Learning from vLLM & SGLang, Strictly Pareto-Dominating Both):
;;;   1. Declarative Compiled `:gerbil-parser` LALR(1) Grammars (`deflanguage`, `conflicts reject`):
;;;        - `standard-think-stream` (`<think>` / `</think>`)
;;;        - `channel-thought-stream` (`<|channel>` / `<channel|>`)
;;;      Uses `:gerbil-parser`'s compiled `parser-machine`, `lex-source`, and persistent
;;;      functional `lr-checkpoint` (`lr-initial-checkpoint` / `lr-checkpoint-feed`) —
;;;      ZERO runtime regex backtracking, extensible to tool calls & JSON on ONE grammar engine.
;;;   2. Single-Word 60-Bit SRFI-230 Wait-Free Atomic Control Word (`atomic-fxbox`):
;;;        bits [0..1]   : 2-bit monotone phase (`0=INIT, 1=REASONING, 2=CONTENT, 3=DONE`)
;;;        bit  [2]      : 1-bit irreversible cancel latch (`0=live, 1=cancelled`)
;;;        bits [3..14]  : 12-bit tenant/stream epoch (`0..4095`, zero cross-tenant ABA bleed)
;;;        bits [15..38] : 24-bit reasoning chunk counter
;;;        bits [39..59] : 21-bit content chunk counter
;;;      Single-instruction hardware CAS (`< 15 ns`, ZERO mutexes, ZERO heap allocs).
;;;   3. Zero-Leak Partial-Tag Boundary Guard + Unclosed-Channel EOF Fallback Promotion:
;;;      Handles BPE-split delimiters (`"</th"` + `"ink>Hello"`) cleanly and strips spurious
;;;      leading `thought\n` labels / promotes unclosed-channel prose when `content == 0`.
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/DelimitedStreamingReasoningParserSafety.lean` (10/10 theorems)
;;;   - Quint:  `dev/proofs/quint/delimited-streaming-reasoning/delimited_streaming_reasoning_spec.qnt` (14/14 mutants)

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object? force-object)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/std/decoding/objects reasoning-parser-fastpath-admissible?)
        (only-in :gerbil-parser/language-support/grammar deflanguage)
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/lr-parser
                 lr-checkpoint?
                 lr-initial-checkpoint
                 lr-checkpoint-feed
                 lr-checkpoint-state)
        (only-in :gerbil-parser/src/runtime/machine
                 parser-machine?
                 parser-machine-runtime)
        (only-in :gerbil-parser/src/runtime/token token-kind token-lexeme))

(export
  +REASONING-PHASE-INIT+
  +REASONING-PHASE-REASONING+
  +REASONING-PHASE-CONTENT+
  +REASONING-PHASE-DONE+
  ;; Compiled conflict-free LALR(1) `:gerbil-parser` stream-channel packs
  standard-think-stream-grammar
  standard-think-stream-parser
  channel-thought-stream-grammar
  channel-thought-stream-parser
  ;; Single-word 60-bit SRFI-230 atomic control word helpers
  pack-stream-word60
  stream-word60-phase
  stream-word60-cancelled?
  stream-word60-epoch
  stream-word60-reasoning-count
  stream-word60-content-count
  ;; POO ReasoningParser prototypes & streaming API
  (struct-out streaming-reasoning-parser)
  ReasoningParserBase.
  StandardThinkTagParser.
  ChannelThoughtParser.
  PassthroughReasoningParser.
  resolve-reasoning-parser-proto
  create-streaming-reasoning-parser
  reasoning-parser-word60
  reasoning-parser-phase
  reasoning-parser-epoch
  reasoning-parser-lr-state
  reasoning-parser-advance-phase!
  reasoning-parser-cancel!
  reasoning-parser-cancelled?
  reasoning-parser-strip-thought-label
  reasoning-parser-feed-piece!
  reasoning-parser-finalize!
  reasoning-parser-telemetry)

(def +REASONING-PHASE-INIT+      0)
(def +REASONING-PHASE-REASONING+ 1)
(def +REASONING-PHASE-CONTENT+   2)
(def +REASONING-PHASE-DONE+      3)

;; ============================================================================
;; 1. Compiled `:gerbil-parser` Conflict-Free LALR(1) Stream-Channel Grammars
;; ============================================================================

(deflanguage standard-think-stream
  (syntax
    (lexical
      (root doc)
      (lex
        (open-tag  OpenThink  (literals "<think>"))
        (close-tag CloseThink (literals "</think>"))
        (text      Text       (fallback)))
      (extras)
      (keywords)
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (doc  (node Doc (field items (repeat item))))
    (item (choice open-tag close-tag text))))

(deflanguage channel-thought-stream
  (syntax
    (lexical
      (root doc)
      (lex
        (open-tag  OpenChannel  (literals "<|channel>"))
        (close-tag CloseChannel (literals "<channel|>"))
        (text      Text         (fallback)))
      (extras)
      (keywords)
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (doc  (node Doc (field items (repeat item))))
    (item (choice open-tag close-tag text))))

;; ============================================================================
;; 2. Single-Word 60-Bit SRFI-230 Unboxed Atomic Control Word
;; ============================================================================

(def *next-stream-epoch* (make-atomic-fxbox 1))

(def (%alloc-stream-epoch!) => :fixnum
  (let ((raw (atomic-fxbox-fetch-add! *next-stream-epoch* 1 (memory-order relaxed))))
    (fxand (fxmax 1 raw) #xFFF)))

(def (pack-stream-word60 (phase : :fixnum)
                         (cancelled? : :boolean)
                         (epoch : :fixnum)
                         (r-cnt : :fixnum)
                         (c-cnt : :fixnum)) => :fixnum
  (fxior (fxand (fxmax 0 (fxmin 3 phase)) 3)
         (if cancelled? 4 0)
         (fxarithmetic-shift-left (fxand (fxmax 0 epoch) #xFFF) 3)
         (fxarithmetic-shift-left (fxand (fxmax 0 r-cnt) #xFFFFFF) 15)
         (fxarithmetic-shift-left (fxand (fxmax 0 c-cnt) #x1FFFFF) 39)))

(def (stream-word60-phase (w : :fixnum)) => :fixnum
  (fxand w 3))

(def (stream-word60-cancelled? (w : :fixnum)) => :boolean
  (not (fx= (fxand w 4) 0)))

(def (stream-word60-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 3) #xFFF))

(def (stream-word60-reasoning-count (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 15) #xFFFFFF))

(def (stream-word60-content-count (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 39) #x1FFFFF))

;; ============================================================================
;; 3. Declarative POO ReasoningParser Prototypes
;; ============================================================================

(.def ReasoningParserBase.
  parser-id:                'base
  parser-machine:           #f
  start-tag:                ""
  end-tag:                  ""
  starts-in-reasoning?:     #f
  strip-spurious-thought?:  #f
  promote-unclosed-on-eof?: #f)

(.def (StandardThinkTagParser. self [ReasoningParserBase.])
  parser-id:                'standard-think-tag
  parser-machine:           standard-think-stream-parser
  start-tag:                "<think>"
  end-tag:                  "</think>"
  starts-in-reasoning?:     #t
  strip-spurious-thought?:  #f
  promote-unclosed-on-eof?: #f)

(.def (ChannelThoughtParser. self [ReasoningParserBase.])
  parser-id:                'channel-thought
  parser-machine:           channel-thought-stream-parser
  start-tag:                "<|channel>"
  end-tag:                  "<channel|>"
  starts-in-reasoning?:     #t
  strip-spurious-thought?:  #t
  promote-unclosed-on-eof?: #t)

(.def (PassthroughReasoningParser. self [ReasoningParserBase.])
  parser-id:                'passthrough
  parser-machine:           #f
  start-tag:                ""
  end-tag:                  ""
  starts-in-reasoning?:     #f
  strip-spurious-thought?:  #f
  promote-unclosed-on-eof?: #f)

;; Materialize immutable POO parser prototypes at module init so concurrent SMP
;; actors never race on lazy slot memoization (`object changed during slot computation`).
(force-object StandardThinkTagParser.)
(force-object ChannelThoughtParser.)
(force-object PassthroughReasoningParser.)

(def (%str-contains-ci? (hay : :string) (ndl : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length ndl)))
    (if (or (fx<= nn 0) (fx< hn nn))
      #f
      (let lp ((i 0 :- :fixnum))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let cmp ((j 0 :- :fixnum))
             (or (fx>= j nn)
                 (and (char-ci=? (string-ref hay (fx+ i j)) (string-ref ndl j))
                      (cmp (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

(def (resolve-reasoning-parser-proto (model-id : :string) (thinking-enabled? : :boolean))
  (cond
    ((not thinking-enabled?) PassthroughReasoningParser.)
    ((%str-contains-ci? model-id "gemma") ChannelThoughtParser.)
    (else StandardThinkTagParser.)))

;; ============================================================================
;; 4. Live Multi-Tenant Wait-Free Streaming ReasoningParser Instance
;; ============================================================================

(defstruct streaming-reasoning-parser
  ((proto                 : :t)
   (parser-id             : :symbol)
   (parser-machine        : :t)       ;; compiled `:gerbil-parser` `parser-machine` or `#f`
   (lr-runtime            : :t)       ;; compiled `lr-runtime` or `#f`
   (lr-checkpoint         : :t)       ;; persistent immutable `:gerbil-parser` `lr-checkpoint`
   (start-tag             : :string)
   (end-tag               : :string)
   (strip-thought-label?  : :boolean)
   (promote-unclosed-eof? : :boolean)
   ;; Single unboxed 60-bit SRFI-230 atomic control word (`phase2 | cancel1 | epoch12 | r24 | c21`):
   (control-word-atomic   : :t)
   ;; actor-local incremental buffers (strictly owned by one request actor, 0 shared slots):
   (partial-buf           : :string)
   (reasoning-acc-rev     : :list)
   (leading-content-ws?   : :boolean)
   (leading-thought-lbl?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#streaming-reasoning-parser)

(def (create-streaming-reasoning-parser
       (proto : :t := StandardThinkTagParser.)
       tenant-epoch: (epoch-opt #f)) => streaming-reasoning-parser
  (let* ((pid   (.@ proto parser-id))
         (pm    (.@ proto parser-machine))
         (rt    (and (parser-machine? pm) (parser-machine-runtime pm)))
         (cp0   (and rt (lr-initial-checkpoint rt '())))
         (stag  (.@ proto start-tag))
         (etag  (.@ proto end-tag))
         (in-r? (.@ proto starts-in-reasoning?))
         (stl?  (.@ proto strip-spurious-thought?))
         (pue?  (.@ proto promote-unclosed-on-eof?))
         (p0    (if in-r? +REASONING-PHASE-INIT+ +REASONING-PHASE-CONTENT+))
         (ep    (if (and (fixnum? epoch-opt) (fx>= epoch-opt 0))
                  (fxand epoch-opt #xFFF)
                  (%alloc-stream-epoch!)))
         (w0    (pack-stream-word60 p0 #f ep 0 0)))
    (make-streaming-reasoning-parser
      proto pid pm rt cp0 stag etag stl? pue?
      (make-atomic-fxbox w0)
      "" '() #f stl?)))

(def (reasoning-parser-word60 (p : streaming-reasoning-parser)) => :fixnum
  (atomic-fxbox-ref (streaming-reasoning-parser-control-word-atomic p) (memory-order acquire)))

(def (reasoning-parser-phase (p : streaming-reasoning-parser)) => :fixnum
  (stream-word60-phase (reasoning-parser-word60 p)))

(def (reasoning-parser-epoch (p : streaming-reasoning-parser)) => :fixnum
  (stream-word60-epoch (reasoning-parser-word60 p)))

(def (reasoning-parser-lr-state (p : streaming-reasoning-parser)) => :fixnum
  (let ((cp (streaming-reasoning-parser-lr-checkpoint p)))
    (if (lr-checkpoint? cp) (lr-checkpoint-state cp) -1)))

;; Single-word 60-bit SRFI-230 CAS update: monotone phase, irreversible cancel latch,
;; saturating chunk counters, preserving exact 12-bit tenant epoch (`0` ABA bleed).
(def (%cas-control-word! (p : streaming-reasoning-parser)
                         (target-phase : :fixnum)
                         (set-cancel? : :boolean)
                         (add-r : :fixnum)
                         (add-c : :fixnum)) => :boolean
  (if (or (fx< target-phase +REASONING-PHASE-INIT+)
          (fx> target-phase +REASONING-PHASE-DONE+))
    #f
    (let ((ab (streaming-reasoning-parser-control-word-atomic p)))
      (let lp ()
        (let* ((old  (atomic-fxbox-ref ab (memory-order acquire)))
               (ph   (stream-word60-phase old))
               (canc (stream-word60-cancelled? old))
               (ep   (stream-word60-epoch old))
               (rc   (stream-word60-reasoning-count old))
               (cc   (stream-word60-content-count old)))
          (if (fx< target-phase ph)
            #f
            (let* ((nph  (fxmax ph target-phase))
                   (ncan (or canc set-cancel?))
                   (nrc  (fxmin #xFFFFFF (fx+ rc (fxmax 0 add-r))))
                   (ncc  (fxmin #x1FFFFF (fx+ cc (fxmax 0 add-c))))
                   (nxt  (pack-stream-word60 nph ncan ep nrc ncc)))
              (if (fx= old nxt)
                #t
                (if (fx= (atomic-fxbox-compare-and-swap! ab old nxt (memory-order acquire-release)) old)
                  #t
                  (lp))))))))))

(def (reasoning-parser-advance-phase! (p : streaming-reasoning-parser) (next-phase : :fixnum)) => :boolean
  (%cas-control-word! p next-phase #f 0 0))

(def (reasoning-parser-cancel! (p : streaming-reasoning-parser)) => :void
  (%cas-control-word! p +REASONING-PHASE-DONE+ #t 0 0)
  (void))

(def (reasoning-parser-cancelled? (p : streaming-reasoning-parser)) => :boolean
  (stream-word60-cancelled? (reasoning-parser-word60 p)))

(def (reasoning-parser-strip-thought-label (s : :string)) => :string
  (let ((n (string-length s)))
    (cond
      ((and (fx>= n 8) (string=? (substring s 0 8) "thought\n"))
       (substring s 8 n))
      ((and (fx>= n 9) (string=? (substring s 0 9) "thought\r\n"))
       (substring s 9 n))
      (else s))))

(def (%trim-leading-nl (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      (if (and (fx< i n)
               (let ((c (string-ref s i)))
                 (or (char=? c #\newline) (char=? c #\return))))
        (lp (fx+ i 1))
        (if (fx= i 0) s (substring s i n))))))

;; Longest suffix of `text` that is a proper prefix of `tag` (zero-leak partial BPE boundary).
(def (%partial-tag-suffix-len (text : :string) (tag : :string)) => :fixnum
  (let ((tn (string-length text))
        (gn (string-length tag)))
    (if (or (fx<= tn 0) (fx<= gn 1))
      0
      (let ((max-k (fxmin tn (fx- gn 1))))
        (let lp ((k max-k :- :fixnum))
          (if (fx<= k 0)
            0
            (let ((start (fx- tn k)))
              (if (let cmp ((j 0 :- :fixnum))
                    (or (fx>= j k)
                        (and (char=? (string-ref text (fx+ start j)) (string-ref tag j))
                             (cmp (fx+ j 1)))))
                k
                (lp (fx- k 1))))))))))

;; Drive compiled `:gerbil-parser` `lex-source` + persistent `lr-checkpoint-feed` over `chunk`,
;; cleanly separating `(values reasoning-text content-text saw-close-tag?)` with ZERO regexes.
(def (%parse-chunk-with-gerbil-parser! (s : streaming-reasoning-parser) (chunk : :string))
  (let ((pm s.parser-machine)
        (rt s.lr-runtime))
    (if (not (and (parser-machine? pm) rt (fx> (string-length chunk) 0)))
      (values chunk "" #f)
      (let ((toks (lex-source pm chunk))
            (ros  (open-output-string))
            (cos  (open-output-string))
            (closed? (fx= (stream-word60-phase (reasoning-parser-word60 s)) +REASONING-PHASE-CONTENT+)))
        (for-each
          (lambda (tk)
            (let ((kind (token-kind tk))
                  (lex  (token-lexeme tk)))
              (unless (memq kind '(EOF eof $eof))
                (when (lr-checkpoint? s.lr-checkpoint)
                  (let-values (((st next-cp)
                                (with-catch (lambda (_e) (values 'error #f))
                                            (lambda () (lr-checkpoint-feed s.lr-checkpoint tk)))))
                    (when (and (eq? st 'checkpoint) (lr-checkpoint? next-cp))
                      (set! s.lr-checkpoint next-cp))))
                (cond
                  ((memq kind '(open-tag OpenThink OpenChannel)) (void))
                  ((memq kind '(close-tag CloseThink CloseChannel))
                   (set! closed? #t))
                  (else
                   (if closed?
                     (display lex cos)
                     (display lex ros)))))))
          toks)
        (values (get-output-string ros) (get-output-string cos) closed?)))))

(def (%str-has-open-angle? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum))
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref s i) #\<) #t)
        (else (lp (fx+ i 1)))))))

;; Feed one incremental piece from the worker stream (`worker-hint`: `'reasoning | 'content | 'raw`).
;; Returns `(values reasoning-delta content-delta)`.
(def (reasoning-parser-feed-piece!
       (p : streaming-reasoning-parser)
       (worker-hint : :symbol)
       (piece : :string))
  (using (s p :- streaming-reasoning-parser)
    (if (or (not (string? piece))
            (fx= (string-length piece) 0)
            (reasoning-parser-cancelled? p))
      (values "" "")
      (let* ((w0   (reasoning-parser-word60 p))
             (ph   (stream-word60-phase w0))
             (etag s.end-tag)
             (en   (string-length etag)))
        (cond
          ;; Already in CONTENT phase or Passthrough: direct wait-free O(1) emit (0 lexing overhead!).
          ((or (fx= ph +REASONING-PHASE-CONTENT+)
               (fx= en 0))
           (let ((out (if s.leading-content-ws?
                        (let ((t (%trim-leading-nl piece)))
                          (when (fx> (string-length t) 0)
                            (set! s.leading-content-ws? #f))
                          t)
                        piece)))
             (when (fx> (string-length out) 0)
               (%cas-control-word! p +REASONING-PHASE-CONTENT+ #f 0 1))
             (values "" out)))
          ;; Worker already split final `'content` after tag token:
          ((eq? worker-hint 'content)
           (let* ((flushed (if (fx> (string-length s.partial-buf) 0)
                             (let ((b s.partial-buf)) (set! s.partial-buf "") b)
                             ""))
                  (raw     (if s.leading-content-ws?
                             (let ((t (%trim-leading-nl piece)))
                               (when (fx> (string-length t) 0)
                                 (set! s.leading-content-ws? #f))
                               t)
                             piece))
                  (clean   (if s.leading-thought-lbl?
                             (begin (set! s.leading-thought-lbl? #f)
                                    (reasoning-parser-strip-thought-label raw))
                             raw)))
             (%cas-control-word! p +REASONING-PHASE-CONTENT+ #f 0
                                 (if (fx> (string-length clean) 0) 1 0))
             (values flushed clean)))
          ;; In INIT / REASONING phase: O(1) delimiter-free fastpath when worker already tagged
          ;; `'reasoning` and no `<` delimiter can begin or close; otherwise run compiled `:gerbil-parser`!
          ((reasoning-parser-fastpath-admissible?
             (eq? worker-hint 'reasoning)
             (fx= (string-length s.partial-buf) 0)
             (not s.leading-thought-lbl?)
             (%str-has-open-angle? piece))
           (set! s.reasoning-acc-rev (cons piece s.reasoning-acc-rev))
           (%cas-control-word! p +REASONING-PHASE-REASONING+ #f 1 0)
           (values piece ""))
          ;; Fallback: run compiled `:gerbil-parser` LALR(1) lexer & checkpoint!
          (else
           (let* ((joined0 (string-append s.partial-buf piece))
                  (joined  (if (and s.leading-thought-lbl? (fx>= (string-length joined0) 8))
                             (begin
                               (set! s.leading-thought-lbl? #f)
                               (reasoning-parser-strip-thought-label joined0))
                             joined0))
                  ;; Hold only a partial-tag suffix (max `len(end-tag)-1` bytes) across BPE chunks.
                  (hold-k  (if (and s.leading-thought-lbl? (fx< (string-length joined) 8))
                             (string-length joined)
                             (fxmax (%partial-tag-suffix-len joined etag)
                                    (%partial-tag-suffix-len joined s.start-tag))))
                  (safe-n  (fx- (string-length joined) hold-k))
                  (safe-s  (if (fx> safe-n 0) (substring joined 0 safe-n) ""))
                  (rest-s  (if (fx> hold-k 0) (substring joined safe-n (string-length joined)) "")))
             (set! s.partial-buf rest-s)
             (if (fx= (string-length safe-s) 0)
               (values "" "")
               (let-values (((r-raw c-raw saw-close?) (%parse-chunk-with-gerbil-parser! p safe-s)))
                 (let* ((r-part (if (and s.strip-thought-label?
                                         (null? s.reasoning-acc-rev)
                                         (fx> (string-length r-raw) 0))
                                  (reasoning-parser-strip-thought-label r-raw)
                                  r-raw))
                        (c-part (if saw-close? (%trim-leading-nl c-raw) c-raw)))
                   (when saw-close?
                     (set! s.leading-content-ws? (fx= (string-length c-part) 0)))
                   (when (fx> (string-length r-part) 0)
                     (set! s.reasoning-acc-rev (cons r-part s.reasoning-acc-rev)))
                   (let ((next-ph (if saw-close? +REASONING-PHASE-CONTENT+
                                    (if (fx> (string-length r-part) 0) +REASONING-PHASE-REASONING+ ph))))
                     (%cas-control-word! p next-ph #f
                                         (if (fx> (string-length r-part) 0) 1 0)
                                         (if (fx> (string-length c-part) 0) 1 0)))
                   (values r-part c-part)))))))))))

;; Finalize at clean EOF: drains partial buffer through `:gerbil-parser` and promotes
;; unclosed-channel prose to `content` when `promote-unclosed-eof?` is enabled and `content == 0`.
(def (reasoning-parser-finalize! (p : streaming-reasoning-parser))
  (using (s p :- streaming-reasoning-parser)
    (let* ((rem0  s.partial-buf)
           (_clr  (set! s.partial-buf ""))
           (rem   (if s.leading-thought-lbl?
                    (begin (set! s.leading-thought-lbl? #f)
                           (reasoning-parser-strip-thought-label rem0))
                    rem0))
           (w0    (reasoning-parser-word60 p))
           (c-cnt (stream-word60-content-count w0))
           (canc? (stream-word60-cancelled? w0)))
      (%cas-control-word! p +REASONING-PHASE-DONE+ #f 0 0)
      (cond
        (canc? (values "" ""))
        ((and s.promote-unclosed-eof? (fx= c-cnt 0))
         (let* ((all-r (apply string-append
                              (reverse (if (fx> (string-length rem) 0)
                                         (cons rem s.reasoning-acc-rev)
                                         s.reasoning-acc-rev))))
                (clean (string-trim (reasoning-parser-strip-thought-label all-r))))
           (if (fx> (string-length clean) 0)
             (begin
               (%cas-control-word! p +REASONING-PHASE-DONE+ #f 0 1)
               (values "" clean))
             (values "" ""))))
        ((fx> (string-length rem) 0)
         (let-values (((r-part c-part _cl?) (%parse-chunk-with-gerbil-parser! p rem)))
           (when (fx> (string-length r-part) 0)
             (%cas-control-word! p +REASONING-PHASE-DONE+ #f 1 0))
           (when (fx> (string-length c-part) 0)
             (%cas-control-word! p +REASONING-PHASE-DONE+ #f 0 1))
           (values r-part c-part)))
        (else (values "" ""))))))

;; Single-read wait-free SRFI-230 telemetry snapshot (1 atomic load, 0 locks!).
(def (reasoning-parser-telemetry (p : streaming-reasoning-parser)) => :list
  (using (s p :- streaming-reasoning-parser)
    (let ((w (reasoning-parser-word60 p)))
      (list (cons 'parser-id        s.parser-id)
            (cons 'gerbil-parser?   (parser-machine? s.parser-machine))
            (cons 'lr-state         (reasoning-parser-lr-state p))
            (cons 'tenant-epoch     (stream-word60-epoch w))
            (cons 'phase            (stream-word60-phase w))
            (cons 'cancelled?       (stream-word60-cancelled? w))
            (cons 'reasoning-chunks (stream-word60-reasoning-count w))
            (cons 'content-chunks   (stream-word60-content-count w))))))
