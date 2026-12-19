;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/live-stream-adapter
;;;
;;; Model-Blind Live-Streaming Adapter for `EpistemicThinkCollapseController.`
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
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 gpu-prog-sync-forced-span!)
        "policy.ss"
        "controller.ss")

(export
  (struct-out ect-live-stream-guard)
  ect-stream-allow-think-bkl?
  ect-stream-create-guard
  ect-stream-prepare-phase-cert!
  ect-stream-observe-token!
  ect-stream-in-think-phase?
  ect-stream-core-close-tok
  ect-stream-force-close-ready?
  ect-stream-force-close!
  ect-stream-finalize!)

(declare (block) (standard-bindings) (extended-bindings))

;; Bounded per-program cache of extracted close-think delimiter token lists.
(def +ect-close-delim-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%resolve-close-toks prog probe-chat-ids-fn) => :list
  (let ((hit (concurrent-table-ref +ect-close-delim-cache+ prog #f)))
    (if (list? hit)
      hit
      (let ((toks
              (if (procedure? probe-chat-ids-fn)
                (let ((th-ids (probe-chat-ids-fn #t))
                      (nt-ids (probe-chat-ids-fn #f)))
                  (if (and (list? th-ids) (list? nt-ids))
                    (ect-extract-close-think-tokens th-ids nt-ids)
                    '()))
                '())))
        (concurrent-table-set! +ect-close-delim-cache+ prog toks)
        toks))))

(def (%core-needle (close-toks : :list) decode-fn) => :list
  (if (or (null? close-toks) (not (procedure? decode-fn)))
    close-toks
    (let lp ((xs close-toks))
      (if (null? xs)
        close-toks
        (let* ((tk (:- (car xs) :fixnum))
               (s  (decode-fn (list tk)))
               (ws? (and (string? s)
                         (let sc ((i 0) (n (string-length s)))
                           (or (fx>= i n)
                               (let ((c (string-ref s i)))
                                 (and (or (char=? c #\space) (char=? c #\newline)
                                          (char=? c #\return) (char=? c #\tab))
                                      (sc (fx+ i 1) n))))))))
          (if (and ws? (pair? (cdr xs)))
            (lp (cdr xs))
            (list tk)))))))

(def (%rev-starts-with? (rev-toks : :list) (rev-needle : :list)) => :boolean
  (let lp ((a rev-toks) (b rev-needle))
    (cond
      ((null? b) #t)
      ((null? a) #f)
      ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum))
       (lp (cdr a) (cdr b)))
      (else #f))))

(defstruct ect-live-stream-guard
  (prog
   (think-enabled?    : :boolean)
   (allow-think-bkl?  : :boolean)
   (caller-rank       : :fixnum)
   (active-rank       : :fixnum)
   (close-toks        : :list)
   (rev-core-needle   : :list)
   (max-think-budget  : :fixnum)
   (think-tokens      : :fixnum)
   (closed?           : :boolean)
   (force-close-req?  : :boolean)
   (last-tok          : :fixnum)
   (rev-recent        : :list))
  transparent: #t
  final: #t)

(def (ect-stream-allow-think-bkl?) => :boolean
  (and (.@ (current-epistemic-collapse-think-oopp-spec) allow-think-bkl) #t))

;; Construct a per-turn phase-stratified think-collapse guard.
;; `max-think-budget-opt = 0` disables forced closing while still keeping
;; phase-stratified `BoundedKl -> caller-rank` atomic snap-back on natural `</think>`.
(def (ect-stream-create-guard
       prog
       (think-enabled? : :boolean)
       (caller-rank : :fixnum)
       probe-chat-ids-fn
       decode-fn
       max-think-budget-opt: (max-budget-opt #f)) => ect-live-stream-guard
  (let* ((spec   (current-epistemic-collapse-think-oopp-spec))
         (abkl?  (and (.@ spec allow-think-bkl) #t))
         (ctoks  (if think-enabled? (%resolve-close-toks prog probe-chat-ids-fn) '()))
         (cndl   (if (pair? ctoks) (reverse (%core-needle ctoks decode-fn)) '()))
         (mbud   (cond
                   ((fixnum? max-budget-opt) (fxmax 0 (:- max-budget-opt :fixnum)))
                   (else (fxmax 0 (:- (.@ spec think-max-budget-tokens) :fixnum))))))
    (make-ect-live-stream-guard
      prog think-enabled? abkl? caller-rank caller-rank
      ctoks cndl mbud 0 (not think-enabled?) #f -1 '())))

;; Apply initial phase-stratified certificate to `PreWiredExpertSlabDriver.`.
(def (ect-stream-prepare-phase-cert! (g : ect-live-stream-guard)) => :fixnum
  (using (s g :- ect-live-stream-guard)
    (let ((rk (ect-sync-phase-pdrv-cert!
                s.prog s.caller-rank (not s.closed?) s.allow-think-bkl?)))
      (set! s.active-rank rk)
      rk)))

(def (ect-stream-in-think-phase? (g : ect-live-stream-guard)) => :boolean
  (using (s g :- ect-live-stream-guard)
    (and s.think-enabled? (not s.closed?))))

;; `SB-55c` (`RED-NEG-SB-66`): Model-blind core `</think>` token ID (skips leading whitespace like `271`).
(def (ect-stream-core-close-tok (g : ect-live-stream-guard)) => :fixnum
  (using (s g :- ect-live-stream-guard)
    (if (and (pair? s.rev-core-needle) (fixnum? (car s.rev-core-needle)))
      (:- (car s.rev-core-needle) :fixnum)
      -1)))

(def (ect-stream-force-close-ready? (g : ect-live-stream-guard)) => :boolean
  (using (s g :- ect-live-stream-guard)
    (and s.think-enabled? (not s.closed?) s.force-close-req?)))

;; Observe each emitted token during live streaming:
;;   - Detects natural `</think>` and snaps `pdrv` atomically to `caller-rank`.
;;   - Signals `force-close-req?` if `think-max-budget` is reached and a valid
;;     model-blind closing delimiter exists.
(def (ect-stream-observe-token! (g : ect-live-stream-guard) (tok-id : :fixnum)) => :boolean
  (using (s g :- ect-live-stream-guard)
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
           (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))
           #t)
          (else
           (let ((act (ect-think-collapse-action
                        #t #f #f #f nt 0 16 6 s.max-think-budget (length s.close-toks))))
             (when (fx= act +ect-think-action-force-close+)
               (set! s.force-close-req? #t))
             #f)))))))

;; Execute ONE coalesced `R1` forced `</think>` close span (`gpu-prog-sync-forced-span!`),
;; emit the closing tokens via `on-token-fn`, snap `pdrv` atomically to `caller-rank`,
;; and return `(values closed-last-tok n-emitted)` (or `(values -1 0)` if inapplicable).
(def (ect-stream-force-close!
       (g : ect-live-stream-guard)
       tenc
       (on-token-fn : :procedure))
  (using (s g :- ect-live-stream-guard)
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
          (for-each on-token-fn s.close-toks)
          (set! s.closed? #t)
          (set! s.force-close-req? #f)
          (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))
          (let ((last-cl (:- (list-ref s.close-toks (fx- clen 1)) :fixnum)))
            (set! s.last-tok last-cl)
            (values last-cl clen)))))))

;; Turn-exit cleanup: restores caller certificate rank if exiting mid-thinking
;; (`not s.closed?`), without clobbering `EntropyCertificateBridge.` after `</think>` (`SB-23`).
(def (ect-stream-finalize! (g : ect-live-stream-guard)) => :void
  (using (s g :- ect-live-stream-guard)
    (unless s.closed?
      (set! s.active-rank (ect-sync-phase-pdrv-cert! s.prog s.caller-rank #f s.allow-think-bkl?))))
  (void))
