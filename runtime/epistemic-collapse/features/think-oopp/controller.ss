;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/controller
;;;
;;; Model-Blind Unified `Think` -> `Answer` Epistemic Collapse Controller:
;;;   1. Extracts exact model-specific `</think>` close delimiter tokens from the
;;;      probed chat template pair `(think-suffix . no-think-suffix)` (zero hardcodes).
;;;   2. Runs ephemeral `<think>` scratch under phase-stratified certificate
;;;      governance (`BoundedKl` 1-CB Mode A on tight-UMA MoE when `caller <= Argmax`),
;;;      snapping back atomically (`0` waves) to `caller-cert` at `</think>` BEFORE
;;;      answer token `0` (`ZeroUlpExact` never relaxes!).
;;;   3. Detects either natural `</think>` emission OR grounded-fact convergence /
;;;      think-budget completion, emitting ONE coalesced `R1` forced `</think>`
;;;      span (`gpu-prog-sync-forced-span!`) and immediately lifting defeat-fenced
;;;      grounded drafters for accelerated answer collapse.
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO model/token hardcodes,
;;; ZERO raw mutexes, ZERO `server/` imports.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        "policy.ss"
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 coerce-information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 gpu-prog-sync-forced-span!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-certificate!
                 pre-wired-expert-slab-driver-be-env-cap
                 pre-wired-expert-slab-driver-layers
                 pre-wired-slab-layer-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
                 super32-layer-bank
                 super32-layer-bank?
                 super32-layer-bank-has-admissible-layer?
                 super32-layer-bank-prepare-wave!)
        "../jacobi-lookahead/device-driver.ss"
        "../jacobi-lookahead/tree-grammar-driver.ss")

(export
  (struct-out ect-think-collapse-stats)
  ect-cert->rank
  ect-rank->cert
  ect-extract-close-think-tokens
  ect-sync-phase-pdrv-cert!
  ect-run-think-collapse-decode!
  EpistemicThinkCollapseController.)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(defstruct ect-think-collapse-stats
  ((think-tokens      : :fixnum)
   (answer-tokens     : :fixnum)
   (force-closed?     : :boolean)
   (natural-closed?   : :boolean)
   (grounded-hit?     : :boolean)
   (think-cert-rank   : :fixnum)
   (answer-cert-rank  : :fixnum)
   (think-ms          : :flonum)
   (answer-ms         : :flonum))
  transparent: #t
  final: #t)

(def (ect-cert->rank cert) => :fixnum
  (let* ((c  (coerce-information-certificate cert))
         (ck (.@ c kind)))
    (cond
      ((eq? ck 'zero-ulp-exact)   +ect-cert-rank-zero-ulp+)
      ((eq? ck 'argmax-invariant) +ect-cert-rank-argmax+)
      (else                       +ect-cert-rank-bounded-kl+))))

(def (ect-rank->cert (rk : :fixnum))
  (cond
    ((fx>= rk +ect-cert-rank-zero-ulp+) ZeroUlpExactCert.)
    ((fx= rk +ect-cert-rank-argmax+)    ArgmaxInvariantCert.)
    (else                               BoundedKlCert.)))

;; Model-blind extraction of exact `</think>` closing tokens from the template
;; probe pair `(think-suffix . no-think-suffix)`. Returns `'()` if no distinct
;; closing delimiter exists (fail-closed -> `RED-NEG-ECT-3`).
;; Model-blind extraction of close-think delimiter tokens from `(think-suffix, no-think-suffix)`.
;; Handles BOTH prefix-identical templates (Qwen/DeepSeek: `no-think = think ++ close`) AND
;; system-header-flagged templates (Gemma-4: `<|think|>` inserted in system turn, while both
;; prompts still end with `<|channel>thought\n` vs `<|channel>thought\n<channel|>`).
(def (%list-prefix-match? (needle : :list) (hay : :list)) => :boolean
  (let lp ((n needle) (h hay))
    (cond
      ((null? n) #t)
      ((null? h) #f)
      ((fx= (:- (car n) :fixnum) (:- (car h) :fixnum)) (lp (cdr n) (cdr h)))
      (else #f))))

(def (%drop-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n))
    (if (or (null? cur) (fx<= k 0)) cur (lp (cdr cur) (fx- k 1)))))

(def (%take-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n) (acc '()))
    (if (or (null? cur) (fx<= k 0))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%tail-after-rightmost-anchor (anchor : :list) (seq : :list)) => :list
  (let ((alen (length anchor)))
    (if (fx<= alen 0)
      '()
      (let lp ((cur seq) (best #f))
        (if (null? cur)
          (if best best '())
          (lp (cdr cur)
              (if (%list-prefix-match? anchor cur)
                (%drop-n cur alen)
                best)))))))

(def (ect-extract-close-think-tokens (think-suffix : :list) (no-think-suffix : :list)) => :list
  (let lp ((a think-suffix) (b no-think-suffix) (plen 0))
    (cond
      ((null? a) b)
      ((and (pair? b) (fx= (:- (car a) :fixnum) (:- (car b) :fixnum)))
       (lp (cdr a) (cdr b) (fx+ plen 1)))
      ;; Trailing BPE whitespace merge (e.g. `<think>\n` vs `<think>\n\n</think>\n\n`):
      ;; shared prefix already aligned through the open delimiter; `b` is the exact close tail.
      ((and (fx> plen 0) (fx<= (length a) 2) (pair? b) (fx<= (length b) 8))
       b)
      (else
       ;; System-header divergence fallback: align on the rightmost suffix anchor
       ;; (ending at `tlen` or `tlen - 1` for trailing newline merges) inside `no-think-suffix`.
       (let ((tlen (length think-suffix)))
         (let try-end ((end-off 0))
           (if (or (fx> end-off 1) (fx<= (fx- tlen end-off) 0))
             '()
             (let ((eff-len (fx- tlen end-off)))
               (let try-k ((k (fxmin 3 eff-len)))
                 (if (fx<= k 0)
                   (try-end (fx+ end-off 1))
                   (let* ((anchor (%drop-n (%take-n think-suffix eff-len) (fx- eff-len k)))
                          (tail   (%tail-after-rightmost-anchor anchor no-think-suffix)))
                     (if (and (pair? tail) (fx<= (length tail) 8))
                       tail
                       (try-k (fx- k 1))))))))))))))

;; Synchronize `PreWiredExpertSlabDriver.` to the formally proven phase-stratified
;; certificate rank (`ECT-1`), returning the applied rank (`0 | 1 | 2`).
(def (ect-sync-phase-pdrv-cert!
       prog
       (caller-rank : :fixnum)
       (in-think-phase? : :boolean)
       (allow-think-bkl-opt #f)) => :fixnum
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      caller-rank
      (let* ((spec (current-epistemic-collapse-think-oopp-spec))
             (abkl (if (boolean? allow-think-bkl-opt)
                     allow-think-bkl-opt
                     (and (.@ spec allow-think-bkl) #t)))
             (bklp (:- (.@ spec think-bkl-min-cap-pct) :fixnum))
             (exp  (:- (.@ spec think-exact-min-cap-pct) :fixnum))
             (cap  (pre-wired-expert-slab-driver-be-env-cap pdrv))
             (lays (pre-wired-expert-slab-driver-layers pdrv))
             (ne   (if (and (vector? lays) (fx> (vector-length lays) 0))
                     (pre-wired-slab-layer-n-experts (vector-ref lays 0))
                     0))
             (rk   (ect-phase-effective-cert-rank
                     caller-rank in-think-phase? abkl cap ne bklp exp)))
        (pre-wired-expert-slab-driver-set-certificate! pdrv (ect-rank->cert rk))
        rk))))

(def (%tokens-contain-subseq? (rev-toks : :list) (needle : :list)) => :boolean
  (if (null? needle)
    #f
    (let* ((nlen (length needle))
           (rndl (reverse needle)))
      (let lp ((xs rev-toks))
        (cond
          ((null? xs) #f)
          ((let eq-lp ((a xs) (b rndl))
             (cond
               ((null? b) #t)
               ((null? a) #f)
               ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum))
                (eq-lp (cdr a) (cdr b)))
               (else #f)))
           #t)
          (else (lp (cdr xs))))))))

(def (%core-close-needle (close-toks : :list) decode-fn) => :list
  ;; Strip leading whitespace-only tokens (e.g. `\n` before `</think>`) so natural
  ;; close detection triggers on `</think>` or `<|thought|>` regardless of leading spaces.
  (let lp ((xs close-toks))
    (if (null? xs)
      close-toks
      (let* ((tk (:- (car xs) :fixnum))
             (s  (decode-fn (list tk)))
             (ws? (let sc ((i 0) (n (string-length s)))
                    (or (fx>= i n)
                        (let ((c (string-ref s i)))
                          (and (or (char=? c #\space) (char=? c #\newline)
                                   (char=? c #\return) (char=? c #\tab))
                               (sc (fx+ i 1) n)))))))
        (if (and ws? (pair? (cdr xs)))
          (lp (cdr xs))
          (list tk))))))

(def (%str-has-substr? (hay : :string) (ndl : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let ((lim (fx- hn nn)))
        (let outer ((i 0))
          (if (fx> i lim)
            #f
            (let inner ((j 0))
              (cond
                ((fx>= j nn) #t)
                ((char=? (string-ref hay (fx+ i j)) (string-ref ndl j))
                 (inner (fx+ j 1)))
                (else (outer (fx+ i 1)))))))))))

(def (%text-contains-any-target? (text : :string) (targets : :list)) => :boolean
  (if (or (fx= (string-length text) 0) (null? targets))
    #f
    (let ((dl (string-downcase text)))
      (let lp ((xs targets))
        (cond
          ((null? xs) #f)
          ((let ((t (:- (car xs) :string)))
             (and (fx>= (string-length t) 3)
                  (%str-has-substr? dl (string-downcase t))))
           #t)
          (else (lp (cdr xs))))))))

(def (%chunk-ends-clause? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i (fx- n 1)))
      (if (fx< i 0)
        #f
        (let ((c (string-ref s i)))
          (cond
            ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return))
             (lp (fx- i 1)))
            ((or (char=? c #\.) (char=? c #\newline) (char=? c #\;)
                 (char=? c #\!) (char=? c #\?))
             #t)
            (else #f)))))))

;; Execute unified `Think` -> `Answer` Epistemic Collapse decode loop over an
;; existing `epistemic-wave-session` (`pb-session-step!`) with:
;;   - Phase-stratified certificate governance (1-CB Mode A during `<think>`,
;;     atomic 0-wave snap-back to `caller-rank` at `</think>` before answer tok 0);
;;   - Natural `</think>` OR grounded-fact / max-budget 1-wave `R1` close-think;
;;   - Post-think grounded-drafter lifting via `on-answer-enter!` callback.
;; Returns `(values emitted-ids last-cur-tok total-ms nan-count ect-think-collapse-stats)`.
(def (ect-run-think-collapse-decode!
       prog
       (ws : epistemic-wave-session)
       (jdrv : jacobi-device-driver)
       (init-cur-tok : :fixnum)
       (max-tokens : :fixnum)
       (eos-ids : :list)
       (decode-fn : :procedure)
       (caller-rank : :fixnum)
       (close-toks : :list)
       (ground-targets : :list)
       (on-commit-span! : :procedure)
       (on-answer-enter! : :procedure)
       init-emitted:     (init-emitted : :list := '())
       super32-bank-opt: (super32-bank-opt #f)
       allow-think-bkl?: (allow-think-bkl-opt #f)
       min-think-floor:  (min-think-floor-opt #f)
       min-post-ground:  (min-post-ground-opt #f)
       max-think-budget: (max-think-budget-opt #f))
  (let* ((spec       (current-epistemic-collapse-think-oopp-spec))
         (allow-think-bkl? (if (boolean? allow-think-bkl-opt)
                             allow-think-bkl-opt
                             (and (.@ spec allow-think-bkl) #t)))
         (min-think-floor  (if (fixnum? min-think-floor-opt)
                             (:- min-think-floor-opt :fixnum)
                             (:- (.@ spec think-min-floor-tokens) :fixnum)))
         (min-post-ground  (if (fixnum? min-post-ground-opt)
                             (:- min-post-ground-opt :fixnum)
                             (:- (.@ spec think-min-post-ground-tokens) :fixnum)))
         (max-think-budget (if (fixnum? max-think-budget-opt)
                             (:- max-think-budget-opt :fixnum)
                             (:- (.@ spec think-max-budget-tokens) :fixnum)))
         (tenc       (jacobi-device-driver-tenc jdrv))
         (acc        (make-s32vector 64 0))
         (ctmp       (make-s32vector 65 0))
         (close-len  (length close-toks))
         (core-ndl   (if (pair? close-toks) (%core-close-needle close-toks decode-fn) '()))
         (init-closed? (and (pair? init-emitted) (pair? core-ndl)
                            (%tokens-contain-subseq? (reverse init-emitted) core-ndl)))
         (think-rk   (ect-sync-phase-pdrv-cert! prog caller-rank (not init-closed?) allow-think-bkl?))
         (t0         (%now-ms))
         (t-ans0     t0)
         (ans-rk     caller-rank)
         (closed?    #f)
         (force-cl?  #f)
         (nat-cl?    #f)
         (gr-hit?    #f)
         (th-toks    (if (and (not init-closed?) (pair? init-emitted)) (length init-emitted) 0))
         (ans-toks   0)
         (pg-toks    0)
         (th-text    (if (and (not init-closed?) (pair? init-emitted)) (decode-fn init-emitted) ""))
         (th-ms      0.0)
         (cur-tok    init-cur-tok)
         (enter-answer!
           (lambda (last-tk forced?)
             (unless closed?
               (set! closed? #t)
               (if forced? (set! force-cl? #t) (set! nat-cl? #t))
               (set! th-ms (flmax 0.001 (fl- (%now-ms) t0)))
               (set! t-ans0 (%now-ms))
               ;; Atomic 0-wave certificate snap-back to caller cert BEFORE answer token 0!
               (set! ans-rk (ect-sync-phase-pdrv-cert! prog caller-rank #f allow-think-bkl?))
               (on-answer-enter! last-tk)))))
    (when init-closed?
      (enter-answer! init-cur-tok #f))
    (when (and (not closed?) (fx> (string-length th-text) 0) (%text-contains-any-target? th-text ground-targets))
      (set! gr-hit? #t))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((emitted '()) (n-em 0) (nan-c 0))
          (if (fx>= n-em max-tokens)
            (let* ((now (flmax 0.001 (%now-ms)))
                   (tot-ms (flmax 0.001 (fl- now t0)))
                   (a-ms (if closed? (flmax 0.001 (fl- now t-ans0)) 0.0)))
              (values (reverse emitted) cur-tok tot-ms nan-c
                      (make-ect-think-collapse-stats
                        th-toks ans-toks force-cl? nat-cl? gr-hit?
                        think-rk ans-rk (if closed? th-ms tot-ms) a-ms)))
            (let ((rem (fx- max-tokens n-em)))
              (when (super32-layer-bank? super32-bank-opt)
                (let ((pos (gpu-prog-pos prog))
                      (sb  (:- super32-bank-opt super32-layer-bank)))
                  (when (and (fx>= pos 1024) (super32-layer-bank-has-admissible-layer? sb pos))
                    (super32-layer-bank-prepare-wave! sb pos 1 tenc: tenc))))
              (let-values (((n-acc nanf reg) (pb-session-step! ws cur-tok acc rem)))
                (if (or (fx<= n-acc 0) (fx> nanf 0))
                  (let* ((now (%now-ms))
                         (tot-ms (flmax 0.001 (fl- now t0)))
                         (a-ms (if closed? (flmax 0.001 (fl- now t-ans0)) 0.0)))
                    (values (reverse emitted) cur-tok tot-ms (fx+ nan-c (fxmax 1 nanf))
                            (make-ect-think-collapse-stats
                              th-toks ans-toks force-cl? nat-cl? gr-hit?
                              think-rk ans-rk (if closed? th-ms tot-ms) a-ms)))
                  (begin
                    (unless (eq? reg 'r1-forced-lazy)
                      (s32vector-set! ctmp 0 cur-tok)
                      (do ((i 0 (fx+ i 1))) ((fx>= i (fx- n-acc 1)))
                        (s32vector-set! ctmp (fx+ i 1) (s32vector-ref acc i)))
                      (on-commit-span! ctmp n-acc))
                    (set! cur-tok (s32vector-ref acc (fx- n-acc 1)))
                    ;; Scan emitted wave tokens for EOS while building wave chunk
                    (let scan ((i 0) (em emitted) (cnt n-em) (chunk '()))
                      (if (fx>= i n-acc)
                        (let ((c-ids (reverse chunk)))
                          (if closed?
                            (begin
                              (set! ans-toks (fx+ ans-toks (length c-ids)))
                              (lp em cnt nan-c))
                            (let* ((c-len (length c-ids))
                                   (c-txt (if (pair? c-ids) (decode-fn c-ids) "")))
                              (set! th-toks (fx+ th-toks c-len))
                              (set! th-text (string-append th-text c-txt))
                              (when (and (not gr-hit?) (%text-contains-any-target? th-text ground-targets))
                                (set! gr-hit? #t))
                              (when gr-hit?
                                (set! pg-toks (fx+ pg-toks c-len)))
                              (cond
                                ;; Natural model `</think>` detection -> immediate snap-back + drafter lift!
                                ((and (pair? core-ndl) (%tokens-contain-subseq? em core-ndl))
                                 (enter-answer! cur-tok #f)
                                 (lp em cnt nan-c))
                                (else
                                 (let ((act (ect-think-collapse-action
                                              #t closed? gr-hit? (%chunk-ends-clause? c-txt)
                                              th-toks pg-toks min-think-floor min-post-ground
                                              max-think-budget close-len)))
                                   (if (and (fx= act +ect-think-action-force-close+)
                                            (fx< (fx+ cnt close-len) max-tokens))
                                     ;; Emit 1-wave coalesced `R1` forced `</think>` close!
                                     (let ((sync-v (make-s32vector close-len 0)))
                                       (s32vector-set! sync-v 0 cur-tok)
                                       (let flp ((xs close-toks) (j 1))
                                         (when (and (pair? xs) (fx< j close-len))
                                           (s32vector-set! sync-v j (:- (car xs) :fixnum))
                                           (flp (cdr xs) (fx+ j 1))))
                                       (pb-session-flush! ws)
                                       (gpu-prog-sync-forced-span! prog tenc sync-v close-len 0)
                                       (on-commit-span! sync-v close-len)
                                       (let ((last-cl (:- (list-ref close-toks (fx- close-len 1)) :fixnum)))
                                         (set! cur-tok last-cl)
                                         (enter-answer! last-cl #t)
                                         (lp (append (reverse close-toks) em)
                                             (fx+ cnt close-len) nan-c)))
                                     (lp em cnt nan-c))))))))
                        (let ((tk (s32vector-ref acc i)))
                          (if (memv tk eos-ids)
                            (let* ((now (%now-ms))
                                   (tot-ms (flmax 0.001 (fl- now t0)))
                                   (a-ms (if closed? (flmax 0.001 (fl- now t-ans0)) 0.0)))
                              (values (reverse em) cur-tok tot-ms nan-c
                                      (make-ect-think-collapse-stats
                                        th-toks ans-toks force-cl? nat-cl? gr-hit?
                                        think-rk ans-rk (if closed? th-ms tot-ms) a-ms)))
                            (scan (fx+ i 1) (cons tk em) (fx+ cnt 1) (cons tk chunk)))))))))))))
      ;; Unconditional cleanup: ALWAYS restore caller certificate on exit!
      (lambda ()
        (ect-sync-phase-pdrv-cert! prog caller-rank #f allow-think-bkl?)))))

(.def EpistemicThinkCollapseController.
  feature-name:             'epistemic-think-collapse-controller
  implementation-name:      'model-blind-phase-stratified-r1-think-collapse-and-answer-lift
  extract-close-tokens:     ect-extract-close-think-tokens
  sync-phase-pdrv-cert!:    ect-sync-phase-pdrv-cert!
  run-think-collapse!:      ect-run-think-collapse-decode!)
