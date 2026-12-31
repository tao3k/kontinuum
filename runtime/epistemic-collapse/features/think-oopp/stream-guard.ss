;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/stream-guard
;;;
;;; Model-Blind Stream Guard for `EpistemicThinkCollapseController.`
;;; and `EpistemicThinkOoppPolicy.`:
;;;   1. Extracts & caches the model's exact `</think>` close delimiter token IDs
;;;      from `(think-suffix . no-think-suffix)` ONCE per program (zero hardcodes).
;;;   2. Enforces phase-stratified certificate governance (`ect-phase-effective-cert-rank`):
;;;      - Ephemeral `<think>` scratch runs at `BoundedKl` (unlocking 1-CB Mode A /
;;;        Mode B on tight-UMA MoE when `caller-rank <= Argmax`),
;;;      - Natural `</think>` OR bounded-budget `R1` forced `</think>` snaps
;;;        atomically (`0` waves) to `caller-rank` BEFORE Answer token 0.
;;;   3. Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO model/token hardcodes,
;;;      ZERO `server/` or `residency/` imports.

(import :std/sync/concurrent
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
                 ascent-think-post-close-echo-token?)
        (only-in :tao3k/kontinuum/runtime/continuation/features/think-trap/types
                 think-convergence-decision-force-close-think?)
        (only-in :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
                 make-exact-lossless-think-policy
                 make-certified-shortcircuit-think-policy
                 make-initial-think-trap-session
                 think-trap-session-record-step!
                 think-trap-session-record-shortcircuit!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 gpu-prog-sync-forced-span!)
        "policy.ss"
        "controller.ss")

(export
  (struct-out ect-stream-guard)
  ect-stream-allow-think-bkl?
  ect-stream-create-guard
  ect-stream-prepare-phase-cert!
  ect-stream-observe-token!
  ect-stream-classify-token!
  ect-stream-in-think-phase?
  ect-stream-think-tokens
  ect-stream-last-tok
  ect-stream-open-think-tok
  ect-stream-core-close-tok
  ect-stream-post-close-ban-toks
  ect-stream-force-close-ready?
  ect-stream-force-close!
  ect-stream-finalize!)

(declare (block) (standard-bindings) (extended-bindings))

;; Bounded per-program cache of `(cons open-think-tok close-toks)`.
(def +ect-close-delim-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%piece-ws-only? s) => :boolean
  (if (not (string? s))
    #f
    (let sc ((i 0 :- :fixnum) (n (string-length (:- s :string)) :- :fixnum)) => :boolean
      (if (fx>= i n)
        #t
        (let ((c (string-ref (:- s :string) i)))
          (if (or (char=? c #\space) (char=? c #\newline)
                  (char=? c #\return) (char=? c #\tab))
            (sc (fx+ i 1) n)
            #f))))))

(def (%piece-ends-paragraph? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i (fx- n 1)) (nls 0))
      (if (fx< i 0)
        #f
        (let ((c (string-ref s i)))
          (cond
            ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return)) (lp (fx- i 1) nls))
            ((char=? c #\newline)
             (if (fx>= nls 1) #t (lp (fx- i 1) (fx+ nls 1))))
            (else #f)))))))

(def (%piece-ends-newline? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i (fx- n 1)))
      (if (fx< i 0) #f
        (let ((c (string-ref s i)))
          (cond ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return)) (lp (fx- i 1)))
                ((char=? c #\newline) #t)
                (else #f)))))))

(def (%piece-ends-clause? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i (fx- n 1)))
      (if (fx< i 0)
        #f
        (let ((c (string-ref s i)))
          (cond
            ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return)) (lp (fx- i 1)))
            ((char=? c #\.)
             (not (and (fx> i 0) (char=? (string-ref s (fx- i 1)) #\.))))
            ((or (char=? c #\newline) (char=? c #\;)
                 (char=? c #\!) (char=? c #\?)
                 (char=? c #\u3002) (char=? c #\uFF01) (char=? c #\uFF1F) (char=? c #\uFF1B))
             #t)
            (else #f)))))))

;; Streaming code-fence parity updater (` ``` ` across split token pieces):
;; returns `(values next-in-fence? next-backtick-run)`.
(def (%piece-update-code-fence (s : :string) (in-fence? : :boolean) (bt-run : :fixnum))
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (bt bt-run :- :fixnum) (f? in-fence?))
      (if (fx>= i n)
        (values f? bt)
        (let ((c (string-ref s i)))
          (if (char=? c #\`)
            (let ((nb (fx+ bt 1)))
              (if (fx>= nb 3)
                (lp (fx+ i 1) 0 (not f?))
                (lp (fx+ i 1) nb f?)))
            (lp (fx+ i 1) 0 f?)))))))

;; Model-blind extraction of opening think tag from the trailing suffix of `th-ids`
;; (handles both prefix-identical templates like Qwen and system-flagged templates like Gemma-4).
(def (%extract-open-think-tok (th-ids : :list) (_nt-ids : :list) decode-fn) => :fixnum
  (let sc ((xs (reverse th-ids)) (k 4))
    (if (or (null? xs) (fx<= k 0))
      -1
      (let* ((tk (:- (car xs) :fixnum))
             (s  (if (procedure? decode-fn) (decode-fn (list tk)) "")))
        (if (and (string? s) (fx> (string-length s) 0) (char=? (string-ref s 0) #\<))
          tk
          (sc (cdr xs) (fx- k 1)))))))

(def (%tok-is-angle-tag? (tk : :fixnum) decode-fn) => :boolean
  (let ((s (if (procedure? decode-fn) (decode-fn (list tk)) "")))
    (and (string? s) (fx> (string-length s) 0) (char=? (string-ref s 0) #\<))))

;; Model-blind extraction of `(vector open-think-tok close-toks prompt-opened-think?)`:
;;   - Prompt-opened templates (Qwen3/4: `th-ids` ends with `<think>`, diff is `</think>`):
;;     `prompt-opened-think? = #t`, `open = <think>`, `close = diff`.
;;   - Model-opened templates (Gemma-4: `th-ids` ends with `<|turn>model\n`, `nt-ids` appends
;;     `<|channel>thought\n<channel|>` so `diff` contains BOTH opening `<|channel>` and closing `<channel|>`):
;;     `prompt-opened-think? = #f`, `open = <|channel>`, `close = (<channel|>)`.
(def (%resolve-think-delims prog probe-chat-ids-fn decode-fn)
  (let ((hit (concurrent-table-ref +ect-close-delim-cache+ prog #f)))
    (if (vector? hit)
      hit
      (let ((res
              (if (procedure? probe-chat-ids-fn)
                (let ((th-ids (probe-chat-ids-fn #t))
                      (nt-ids (probe-chat-ids-fn #f)))
                  (if (and (list? th-ids) (list? nt-ids))
                    (let* ((raw-diff (ect-extract-close-think-tokens th-ids nt-ids))
                           (tag-pos  (let lp ((xs raw-diff) (i 0) (acc '()))
                                       (if (null? xs) (reverse acc)
                                         (lp (cdr xs) (fx+ i 1)
                                             (if (%tok-is-angle-tag? (:- (car xs) :fixnum) decode-fn)
                                               (cons (cons i (:- (car xs) :fixnum)) acc)
                                               acc))))))
                      (if (fx>= (length tag-pos) 2)
                        (let* ((first-p (car tag-pos))
                               (last-p  (let lp ((ps tag-pos)) (if (null? (cdr ps)) (car ps) (lp (cdr ps)))))
                               (otok    (:- (cdr first-p) :fixnum))
                               (c-idx   (:- (car last-p) :fixnum))
                               (ctoks   (let dr ((xs raw-diff) (k c-idx))
                                          (if (or (null? xs) (fx<= k 0)) xs (dr (cdr xs) (fx- k 1))))))
                          (vector otok ctoks #f))
                        (vector (%extract-open-think-tok th-ids nt-ids decode-fn) raw-diff #t)))
                    (vector -1 '() #t)))
                (vector -1 '() #t))))
        (concurrent-table-set! +ect-close-delim-cache+ prog res)
        res))))

(def (%core-needle (close-toks : :list) decode-fn) => :list
  (if (or (null? close-toks) (not (procedure? decode-fn)))
    close-toks
    (let lp ((xs close-toks) (last-tag #f) (first-nws #f))
      (if (null? xs)
        (cond
          (last-tag  (list last-tag))
          (first-nws (list first-nws))
          (else      close-toks))
        (let* ((tk (:- (car xs) :fixnum))
               (s  (decode-fn (list tk)))
               (tag? (and (string? s) (fx> (string-length s) 0) (char=? (string-ref s 0) #\<)))
               (nws? (not (%piece-ws-only? s))))
          (lp (cdr xs)
              (if tag? tk last-tag)
              (if (and (not first-nws) nws?) tk first-nws)))))))

(def (%rev-starts-with? (rev-toks : :list) (rev-needle : :list)) => :boolean
  (let lp ((a rev-toks) (b rev-needle))
    (cond
      ((null? b) #t)
      ((null? a) #f)
      ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum))
       (lp (cdr a) (cdr b)))
      (else #f))))

;; Map OpenAI `reasoning_effort` (`0/2=medium, 1=low, 3=high`) OR explicit wire budget
;; (`>= 16` = `max_thinking_tokens`) to headroom-conserving ceilings
;; `(values min-floor soft-budget hard-budget min-stable-k)` (`TG-1` + `TG-4`).
(def (%resolve-effort-budgets (effort : :fixnum) max-budget-opt (spec-max : :fixnum)
                              (max-tokens-opt #f) (close-len : :fixnum := 0))
  (let-values (((sym-effort wire-budget) (ect-decode-effort-wire effort)))
    (let* ((eff-max-opt (if (fixnum? max-budget-opt)
                          max-budget-opt
                          (and (fx> wire-budget 0) wire-budget))))
      (let-values (((mflr0 sbud0 hbud0 mk)
                    (cond
                      ((and (fixnum? eff-max-opt) (fx= (:- eff-max-opt :fixnum) 0))
                       (values 32 0 0 4))
                      ((and (fixnum? eff-max-opt) (fx> (:- eff-max-opt :fixnum) 0))
                       (let* ((b     (:- eff-max-opt :fixnum))
                              (grace (cond ((fx>= b 768) (fxmin 128 (fxquotient b 6)))
                                           ((fx>= b 96)  (fxmin 64 (fxquotient b 8)))
                                           (else 0)))
                              (sbud  (fxmax (fxmin 32 b) (fx- b grace))))
                         (values (fxmin 32 sbud) sbud b 3)))
                      ((fx= sym-effort 1) (values 32 192  320  3))
                      ((fx= sym-effort 3) (values 48 1024 1536 5))
                      (else               (values 32 (fxmax 512 spec-max) (fxmax 768 (fx* spec-max 8)) 4)))))
        (if (and (fixnum? max-tokens-opt) (fx> (:- max-tokens-opt :fixnum) 0) (fx> close-len 0))
          (let-values (((mf sf hf)
                        (ect-clamp-think-budgets-for-max-tokens
                          mflr0 sbud0 hbud0 (:- max-tokens-opt :fixnum) close-len)))
            (values mf sf hf mk))
          (values mflr0 sbud0 hbud0 mk))))))

(defstruct ect-stream-guard
  (prog
   (think-enabled?    : :boolean)
   (allow-think-bkl?  : :boolean)
   (caller-rank       : :fixnum)
   (active-rank       : :fixnum)
   (open-think-tok    : :fixnum)
   (close-toks        : :list)
   (rev-core-needle   : :list)
   (min-think-floor   : :fixnum)
   (soft-think-budget : :fixnum)
   (max-think-budget  : :fixnum)
   (think-tokens         : :fixnum)
   (prompt-opened-think? : :boolean)
   (closed?              : :boolean)
   (force-close-req?  : :boolean)
   (trim-post-nl?     : :boolean)
   (last-tok          : :fixnum)
   (rev-recent        : :list)
   (trap-session      : :t)
   (in-code-fence?    : :boolean)
   (backtick-run      : :fixnum))
  transparent: #t
  final: #t)

(def (ect-stream-allow-think-bkl?) => :boolean
  (and (.@ (current-epistemic-collapse-think-oopp-spec) allow-think-bkl) #t))

;; Construct a per-turn phase-stratified think-collapse guard backed by
;; `Runtime.Continuation` `ThinkTrap` Triple-Barrier convergence & `Ascent` `M19` hygiene.
(def (ect-stream-create-guard
       prog
       (think-enabled? : :boolean)
       (caller-rank : :fixnum)
       probe-chat-ids-fn
       decode-fn
       max-think-budget-opt: (max-budget-opt #f)
       reasoning-effort:     (effort : :fixnum := 0)
       max-tokens-opt:       (max-tokens-opt #f)
       exact-lossless?:      (exact-lossless? : :boolean := #f)) => ect-stream-guard
  (let* ((spec   (current-epistemic-collapse-think-oopp-spec))
         (abkl?  (and (.@ spec allow-think-bkl) #t))
         (delims (if think-enabled? (%resolve-think-delims prog probe-chat-ids-fn decode-fn) (vector -1 '() #t)))
         (otok   (:- (vector-ref delims 0) :fixnum))
         (ctoks  (vector-ref delims 1))
         (p-open? (and (vector-ref delims 2) #t))
         (cndl   (if (pair? ctoks) (reverse (%core-needle ctoks decode-fn)) '()))
         (smax   (fxmax 0 (:- (.@ spec think-max-budget-tokens) :fixnum))))
    (let-values (((mflr sbud hbud mk) (%resolve-effort-budgets effort max-budget-opt smax max-tokens-opt (length ctoks))))
      (let ((tsess (make-initial-think-trap-session
                     (if exact-lossless?
                       (make-exact-lossless-think-policy (fxmax 32 (fxmin 4096 mflr)) (fxmax 3 mk))
                       (make-certified-shortcircuit-think-policy (fxmax 32 (fxmin 4096 mflr)) (fxmax 3 mk))))))
        (make-ect-stream-guard
          prog think-enabled? abkl? caller-rank caller-rank
          otok ctoks cndl mflr sbud hbud 0 p-open? (not think-enabled?) #f #f -1 '() tsess #f 0)))))

;; Apply initial phase-stratified certificate to `PreWiredExpertSlabDriver.`.
(def (ect-stream-prepare-phase-cert! (g : ect-stream-guard)) => :fixnum
  (using (s g :- ect-stream-guard)
    (let ((rk (ect-sync-phase-pdrv-cert!
                s.prog s.caller-rank (not s.closed?) s.allow-think-bkl?)))
      (set! s.active-rank rk)
      rk)))

(def (ect-stream-in-think-phase? (g : ect-stream-guard)) => :boolean
  (using (s g :- ect-stream-guard)
    (and s.think-enabled? (not s.closed?))))

(def (ect-stream-think-tokens (g : ect-stream-guard)) => :fixnum
  (ect-stream-guard-think-tokens g))

(def (ect-stream-last-tok (g : ect-stream-guard)) => :fixnum
  (ect-stream-guard-last-tok g))

(def (ect-stream-open-think-tok (g : ect-stream-guard)) => :fixnum
  (ect-stream-guard-open-think-tok g))

;; `SB-55c` (`RED-NEG-SB-66`): Model-blind core `</think>` token ID (skips leading whitespace like `271`).
(def (ect-stream-core-close-tok (g : ect-stream-guard)) => :fixnum
  (using (s g :- ect-stream-guard)
    (if (and (pair? s.rev-core-needle) (fixnum? (car s.rev-core-needle)))
      (:- (car s.rev-core-needle) :fixnum)
      -1)))

;; `SB-56c` (`RED-NEG-SB-70`): Persistent post-close ban tokens (`open-think-tok`, `core-close-tok`).
(def (ect-stream-post-close-ban-toks (g : ect-stream-guard)) => :list
  (let* ((ot (ect-stream-open-think-tok g))
         (ct (ect-stream-core-close-tok g)))
    (cond
      ((and (fx>= ot 0) (fx>= ct 0) (not (fx= ot ct))) (list ot ct))
      ((fx>= ot 0) (list ot))
      ((fx>= ct 0) (list ct))
      (else '()))))

(def (ect-stream-force-close-ready? (g : ect-stream-guard)) => :boolean
  (using (s g :- ect-stream-guard)
    (and s.think-enabled? (not s.closed?) s.force-close-req?)))

;; Observe each emitted token during live streaming (`SB-56c`):
;;   - Natural `</think>` / `<channel|>` snaps `pdrv` atomically to `caller-rank` and returns `#t`.
;;   - Drives `ThinkTrap` Triple-Barrier convergence and clause-aligned closure (`cotShouldClose`)
;;     so CoT never chops mid-sentence at soft-budget while guaranteeing bounded hard-budget exit.
(def (ect-stream-observe-token! (g : ect-stream-guard) (tok-id : :fixnum)
                                (piece : :string := "") (low-entropy? : :boolean := #f)) => :boolean
  (using (s g :- ect-stream-guard)
    (set! s.last-tok tok-id)
    (if (or (not s.think-enabled?) s.closed?)
      #f
      (let* ((nt   (fx+ s.think-tokens 1))
             (rrev (cons tok-id s.rev-recent)))
        (set! s.think-tokens nt)
        (set! s.rev-recent (if (fx> nt 16) (let cp ((xs rrev) (k 8) (a '()))
                                             (if (or (fx<= k 0) (null? xs)) (reverse a)
                                               (cp (cdr xs) (fx- k 1) (cons (car xs) a))))
                               rrev))
        (cond
          ((and (pair? s.rev-core-needle) (%rev-starts-with? rrev s.rev-core-needle))
           (set! s.closed? #t)
           (set! s.force-close-req? #f)
           (set! s.trim-post-nl? #t)
           (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))
           #t)
          (else
           (let-values (((nf? nbt)
                         (if (fx> (string-length piece) 0)
                           (%piece-update-code-fence piece s.in-code-fence? s.backtick-run)
                           (values s.in-code-fence? s.backtick-run))))
             (set! s.in-code-fence? nf?)
             (set! s.backtick-run nbt)
             (let* ((grace    (if (and (fx> s.max-think-budget 0) (fx> s.soft-think-budget 0))
                                (fx- s.max-think-budget s.soft-think-budget) 0))
                    (par-cut  (fxmax 32 (fxquotient grace 2)))
                    (nl-cut   (fxmax 16 (fxquotient grace 4)))
                    (pref-par? (and (fx> grace 32) (fx< nt (fx- s.max-think-budget par-cut))))
                    (pref-nl?  (and (fx> grace 16) (fx< nt (fx- s.max-think-budget nl-cut))))
                    (at-bnd?  (and (not nf?)
                                   (or (fx= (string-length piece) 0)
                                       (cond
                                         (pref-par? (%piece-ends-paragraph? piece))
                                         (pref-nl?  (%piece-ends-newline? piece))
                                         (else      (%piece-ends-clause? piece))))))
                    (tdec    (and s.trap-session
                                  (think-trap-session-record-step!
                                    s.trap-session
                                    (if (or low-entropy? (and (fx> s.soft-think-budget 0) (fx>= nt s.soft-think-budget)))
                                      'converged #f))))
                    (conv?   (and tdec (think-convergence-decision-force-close-think? tdec)))
                    (hard?   (and (fx> s.max-think-budget 0) (fx>= nt s.max-think-budget)))
                    (soft?   (and at-bnd?
                                  (fx>= nt s.min-think-floor)
                                  (or conv? (and (fx> s.soft-think-budget 0) (fx>= nt s.soft-think-budget))))))
               (when (and (pair? s.close-toks) (or hard? soft?))
                 (when s.trap-session
                   (think-trap-session-record-shortcircuit!
                     s.trap-session (if hard? 'hard-budget 'clause-converged) nt 0))
                 (set! s.force-close-req? #t))
               #f))))))))

;; `SB-56c/e` Token-ID Reasoning Phase Classifier (adapted from vLLM `Qwen4Parser`/`Gemma4Parser`
;; + `Ascent` `M19` `ascent-think-post-close-echo-token?`, `0`-char HTTP buffer delay!).
;; Returns `(values phase closed-now? eff-piece)` where `phase` is `'reasoning | 'content | 'drop`.
(def (ect-stream-classify-token! (g : ect-stream-guard) (tok-id : :fixnum)
                                 (piece : :string) (low-entropy? : :boolean := #f))
  (using (s g :- ect-stream-guard)
    (let ((ctok (ect-stream-core-close-tok g))
          (otok s.open-think-tok))
      (if (or (not s.think-enabled?) s.closed?)
        ;; Already in CONTENT phase: absorb duplicate `</think>` / `<think>` (`M19` + vLLM Qwen3/4 rule).
        (if (or (and (fx>= otok 0) (fx= tok-id otok))
                (ascent-think-post-close-echo-token? #t tok-id ctok piece))
          (values 'drop #f "")
          (let ((eff (if (and s.trim-post-nl? (%piece-ws-only? piece))
                       ""
                       (begin (set! s.trim-post-nl? #f) piece))))
            (if (fx= (string-length eff) 0)
              (values 'drop #f "")
              (values 'content #f eff))))
        ;; Currently in REASONING phase: for model-opened templates (e.g. Gemma-4 where
        ;; prompt ends at `<|turn>model\n`), if Token 0 is NOT `open-think-tok`, the model
        ;; chose to answer directly without thinking — transition immediately to CONTENT!
        (if (and (not s.prompt-opened-think?)
                 (fx= s.think-tokens 0)
                 (fx>= otok 0)
                 (not (fx= tok-id otok))
                 (not (%piece-ws-only? piece)))
          (begin
            (set! s.last-tok tok-id)
            (set! s.closed? #t)
            (set! s.force-close-req? #f)
            (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))
            (values 'content #t piece))
          (let ((closed-now? (ect-stream-observe-token! g tok-id piece low-entropy?)))
            (cond
              (closed-now?
               (values 'drop #t ""))
              ((and (fx>= otok 0) (fx= tok-id otok))
               (values 'drop #f ""))
              (else
               (values 'reasoning #f piece)))))))))

;; Execute ONE coalesced `R1` forced `</think>` close span (`gpu-prog-sync-forced-span!`),
;; synchronize `pdrv` only when `skip-pdrv-sync?` is `#f` (preserving single certificate
;; authority when `EntropyCertificateBridge.` owns `pdrv`), and return
;; `(values closed-last-tok n-emitted)`.
(def (ect-stream-force-close!
       (g : ect-stream-guard)
       tenc
       (on-token-fn : :procedure)
       skip-pdrv-sync?: (skip-pdrv-sync? : :boolean := #f))
  (using (s g :- ect-stream-guard)
    (let ((clen (length s.close-toks)))
      (if (or (not s.think-enabled?) s.closed? (fx<= clen 0) (fx< s.last-tok 0))
        (values -1 0)
        (let ((sync-v (make-s32vector clen 0)))
          (s32vector-set! sync-v 0 s.last-tok)
          (let lp ((xs s.close-toks) (j 1))
            (when (and (pair? xs) (fx< j clen))
              (s32vector-set! sync-v j (:- (car xs) :fixnum))
              (lp (cdr xs) (fx+ j 1))))
          (gpu-prog-sync-forced-span! s.prog tenc sync-v clen 0)
          (set! s.closed? #t)
          (set! s.force-close-req? #f)
          (set! s.trim-post-nl? #t)
          (for-each on-token-fn s.close-toks)
          (unless skip-pdrv-sync?
            (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?)))
          (let ((last-cl (:- (list-ref s.close-toks (fx- clen 1)) :fixnum)))
            (set! s.last-tok last-cl)
            (values last-cl clen)))))))

;; Turn-exit cleanup: restores caller certificate rank if exiting mid-thinking
;; (`not s.closed?`), without clobbering `EntropyCertificateBridge.` after `</think>` (`SB-23`).
(def (ect-stream-finalize! (g : ect-stream-guard)) => :void
  (using (s g :- ect-stream-guard)
    (unless s.closed?
      (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))))
  (void))
