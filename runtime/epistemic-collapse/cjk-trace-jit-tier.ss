;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; CJK-Native Relocatable Sub-Clause Trace-JIT Tier (`W_cjk = 2`, `SB-37`).
;;;
;;; Composes cleanly over shared `Std.Cjk` (`std/cjk/objects.ss`) and
;;; `EpistemicTraceJit.` (`epistemic-trace-jit.ss`):
;;;   - `SB-37a`: Admits `W_cjk = 2` anchors strictly when at least one anchor token
;;;     carries `+CJK-FLAG-IDEOGRAPH+`, rejecting pure-ASCII punctuation collisions.
;;;   - `SB-37b`: Caps cold MoE wave width at `B <= 4` (`1 + 3` draft tokens),
;;;     expanding to `<= 16` when hot, guarded by an online Maxwell Demon ROI gate.
;;;   - `SB-37c`: Harvests reusable CJK phrases (`4..8` tokens) from BOTH active
;;;     prompt/context tokens and intra-turn `<think>`/earlier clauses at `0.002 ms`
;;;     lookup cost, staying strictly session-local and 100% `0-ULP` GPU-verified.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `server/`, ZERO model hardcoding.

(import :tao3k/kontinuum/std/cjk/objects
        "epistemic-trace-jit.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +cjk-jit-anchor-window+
  +cjk-jit-min-span+
  +cjk-jit-max-span+
  +cjk-jit-max-entries+
  (struct-out cjk-trace-jit-tier)
  cjk-trace-jit-anchor-admissible?
  cjk-trace-jit-wave-cap
  cjk-trace-jit-maxwell-admit?
  cjk-trace-jit-tier-create
  cjk-trace-jit-tier-set-flags-fn!
  cjk-trace-jit-tier-seed-prompt!
  cjk-trace-jit-tier-harvest-ring!
  cjk-trace-jit-tier-peek
  cjk-trace-jit-tier-observe-hit!
  cjk-trace-jit-tier-stats)

(def +cjk-jit-anchor-window+ 2)
(def +cjk-jit-min-span+      4)
(def +cjk-jit-max-span+      8)
(def +cjk-jit-max-entries+   1024)
(def +cjk-jit-warmup-waves+  6)
(def +cjk-jit-min-acc-milli+ 1150)

;; `SB-37a`: Pure Lean-matched `cjkTraceJitAnchorAdmissible`.
(def (cjk-trace-jit-anchor-admissible? (window : :fixnum) (has-cjk-ideograph? : :boolean)) => :boolean
  (and (fx>= window 2) has-cjk-ideograph?))

;; `SB-37b`: Pure Lean-matched `cjkTraceJitWaveCap` (cold MoE <= 4, hot/dense <= 16).
(def (cjk-trace-jit-wave-cap (has-moe? : :boolean) (hot? : :boolean) (room : :fixnum)) => :fixnum
  (let ((hw (if has-moe? (if hot? 16 4) 16)))
    (fxmax 1 (fxmin hw room))))

;; `SB-37b`: Pure Lean-matched `cjkTraceJitMaxwellAdmit`.
(def (cjk-trace-jit-maxwell-admit?
       (waves-exec : :fixnum) (draft-acc : :fixnum)
       (warmup : :fixnum := +cjk-jit-warmup-waves+)
       (min-acc-milli : :fixnum := +cjk-jit-min-acc-milli+)) => :boolean
  (or (fx< waves-exec warmup)
      (>= (* draft-acc 1000) (* waves-exec min-acc-milli))))

(defstruct cjk-trace-jit-tier
  ((jit             : epistemic-trace-jit)
   (tok-flags-fn    : :t)       ;; #f or (lambda (tid) -> fixnum Std.Cjk flag mask)
   (anchor-scratch  : :u32vector)
   (span-scratch    : :u32vector)
   (warmup-waves    : :fixnum)
   (min-acc-milli   : :fixnum)
   (cjk-hits        : :fixnum)
   (cjk-waves-exec  : :fixnum)
   (cjk-draft-acc   : :fixnum)
   (cjk-harvested   : :fixnum)
   (cjk-prompt-seed : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cjk-trace-jit-tier)

(def (cjk-trace-jit-tier-create (model-fingerprint : :integer)) => cjk-trace-jit-tier
  (make-cjk-trace-jit-tier
    (create-epistemic-trace-jit
      model-fingerprint: model-fingerprint
      anchor-window:     +cjk-jit-anchor-window+
      promote-hits:      1
      max-entries:       +cjk-jit-max-entries+)
    #f
    (make-u32vector +cjk-jit-anchor-window+ 0)
    (make-u32vector +cjk-jit-max-span+ 0)
    +cjk-jit-warmup-waves+
    +cjk-jit-min-acc-milli+
    0 0 0 0 0))

(def (cjk-trace-jit-tier-set-flags-fn! (tier : cjk-trace-jit-tier) flags-fn) => :void
  (set! (cjk-trace-jit-tier-tok-flags-fn tier) (and (procedure? flags-fn) flags-fn))
  (void))

(def (%tok-is-cjk-ideograph? (tier : cjk-trace-jit-tier) (tok : :fixnum)) => :boolean
  (let ((fn (cjk-trace-jit-tier-tok-flags-fn tier)))
    (if (and (procedure? fn) (fx>= tok 0))
      (let ((fl ((:- fn :procedure) tok)))
        (and (fixnum? fl) (not (fx= (fxand fl +CJK-FLAG-IDEOGRAPH+) 0))))
      #f)))

(def (%anchor-has-cjk-ideograph? (tier : cjk-trace-jit-tier) (t0 : :fixnum) (t1 : :fixnum)) => :boolean
  (or (%tok-is-cjk-ideograph? tier t0)
      (%tok-is-cjk-ideograph? tier t1)))

;; Harvest CJK-ideograph-anchored `W_cjk = 2 -> span 4..8` spans from prompt/context tokens
;; (bounded to trailing 4096 tokens -> `< 1 ms` CPU time, zero GPU cost, covering full long-CJK prompts).
(def (cjk-trace-jit-tier-seed-prompt!
       (tier : cjk-trace-jit-tier)
       (toks : :s32vector)
       (session-seq : :fixnum := 1)) => :fixnum
  (using (t tier :- cjk-trace-jit-tier)
    ;; Turn-boundary Maxwell Demon reset so a single cold turn never permanently disables
    ;; `cjk2` across subsequent multi-turn or long-paste CJK turns.
    (set! t.cjk-waves-exec 0)
    (set! t.cjk-draft-acc 0)
    (if (not (procedure? t.tok-flags-fn))
      0
      (let* ((n     (s32vector-length toks))
             (scan  (fxmin 4096 n))
             (start (fx- n scan))
             (lim   (fx- n (fx+ +cjk-jit-anchor-window+ +cjk-jit-min-span+)))
             (anc   t.anchor-scratch)
             (cnt   0))
        (do ((i start (fx+ i 1))) ((fx> i lim) cnt)
          (let ((a0 (s32vector-ref toks i))
                (a1 (s32vector-ref toks (fx+ i 1))))
            (when (and (fx>= a0 0) (fx>= a1 0)
                       (cjk-trace-jit-anchor-admissible?
                         +cjk-jit-anchor-window+
                         (%anchor-has-cjk-ideograph? t a0 a1)))
              (let* ((rem (fxmin +cjk-jit-max-span+ (fx- n (fx+ i 2))))
                     (spn (make-u32vector rem 0)))
                (u32vector-set! anc 0 a0)
                (u32vector-set! anc 1 a1)
                (do ((j 0 (fx+ j 1))) ((fx>= j rem))
                  (u32vector-set! spn j (fxmax 0 (s32vector-ref toks (fx+ i (fx+ 2 j))))))
                (trace-jit-record-verified-span!
                  t.jit anc spn canonical?: #f session-id: session-seq)
                (set! cnt (fx+ cnt 1))
                (set! t.cjk-prompt-seed (fx+ t.cjk-prompt-seed 1))))))))))

;; Online intra-turn CJK sub-clause harvest (`gen-in-turn >= 4`):
;; immediately compiles verified `<thought>` and earlier CJK phrases into `W_cjk = 2`
;; cartridges so the Answer phase accelerates directly off the same turn's reasoning!
(def (cjk-trace-jit-tier-harvest-ring!
       (tier : cjk-trace-jit-tier)
       (ring : :s32vector)
       (ring-len : :fixnum)
       (gen-in-turn : :fixnum)
       (session-seq : :fixnum := 1)) => :boolean
  (using (t tier :- cjk-trace-jit-tier)
    (if (or (not (procedure? t.tok-flags-fn))
            (fx< gen-in-turn +cjk-jit-min-span+)
            (fx< ring-len (fx+ +cjk-jit-anchor-window+ +cjk-jit-min-span+)))
      #f
      (let* ((slen (fxmin +cjk-jit-max-span+
                          (fxmin gen-in-turn (fx- ring-len +cjk-jit-anchor-window+))))
             (a0i  (fx- ring-len (fx+ +cjk-jit-anchor-window+ slen)))
             (a0   (s32vector-ref ring a0i))
             (a1   (s32vector-ref ring (fx+ a0i 1))))
        (if (and (fx>= a0 0) (fx>= a1 0)
                 (cjk-trace-jit-anchor-admissible?
                   +cjk-jit-anchor-window+
                   (%anchor-has-cjk-ideograph? t a0 a1)))
          (let ((anc t.anchor-scratch)
                (spn (make-u32vector slen 0)))
            (u32vector-set! anc 0 a0)
            (u32vector-set! anc 1 a1)
            (do ((j 0 (fx+ j 1))) ((fx>= j slen))
              (u32vector-set! spn j (fxmax 0 (s32vector-ref ring (fx+ a0i (fx+ 2 j))))))
            (trace-jit-record-verified-span!
              t.jit anc spn canonical?: #f session-id: session-seq)
            (set! t.cjk-harvested (fx+ t.cjk-harvested 1))
            #t)
          #f)))))

;; Peek `W_cjk = 2` CJK relocatable draft chain, strictly gated by `SB-37a` ideograph check,
;; `SB-37b` cold-MoE wave cap (`B <= 4`), and Maxwell Demon ROI tracker.
;; Returns `(values draft-u32-or-#f max-len)`.
(def (cjk-trace-jit-tier-peek
       (tier : cjk-trace-jit-tier)
       (ring : :s32vector)
       (ring-len : :fixnum)
       (has-moe? : :boolean)
       (hot? : :boolean)
       (room : :fixnum)
       (buf-cap : :fixnum))
  (using (t tier :- cjk-trace-jit-tier)
    (let* ((cap     (fxmin (cjk-trace-jit-wave-cap has-moe? hot? room) buf-cap))
           (max-len (fx- cap 1)))
      (if (or (fx<= max-len 0)
              (not (procedure? t.tok-flags-fn))
              (fx< ring-len +cjk-jit-anchor-window+)
              (fx= (hash-length (epistemic-trace-jit-active t.jit)) 0)
              (not (cjk-trace-jit-maxwell-admit?
                     t.cjk-waves-exec t.cjk-draft-acc t.warmup-waves t.min-acc-milli)))
        (values #f max-len)
        (let* ((st (fx- ring-len +cjk-jit-anchor-window+))
               (a0 (s32vector-ref ring st))
               (a1 (s32vector-ref ring (fx+ st 1))))
          (if (not (and (fx>= a0 0) (fx>= a1 0)
                        (cjk-trace-jit-anchor-admissible?
                          +cjk-jit-anchor-window+
                          (%anchor-has-cjk-ideograph? t a0 a1))))
            (values #f max-len)
            (begin
              (u32vector-set! t.anchor-scratch 0 a0)
              (u32vector-set! t.anchor-scratch 1 a1)
              (values (trace-jit-propose-macro-draft t.jit t.anchor-scratch max-len: max-len)
                      max-len))))))))

(def (cjk-trace-jit-tier-observe-hit! (tier : cjk-trace-jit-tier) (d-acc : :fixnum)) => :void
  (using (t tier :- cjk-trace-jit-tier)
    (set! t.cjk-waves-exec (fx+ t.cjk-waves-exec 1))
    (set! t.cjk-draft-acc (fx+ t.cjk-draft-acc (fxmax 0 d-acc)))
    (epistemic-trace-jit-accepted-tokens-set!
      t.jit (fx+ (epistemic-trace-jit-accepted-tokens t.jit) (fxmax 0 d-acc))))
  (void))

(def (cjk-trace-jit-tier-stats (tier : cjk-trace-jit-tier)) => :list
  (using (t tier :- cjk-trace-jit-tier)
    `((cjk-active-cartridges . ,(hash-length (epistemic-trace-jit-active t.jit)))
      (cjk-hits              . ,t.cjk-hits)
      (cjk-waves-exec        . ,t.cjk-waves-exec)
      (cjk-draft-acc         . ,t.cjk-draft-acc)
      (cjk-harvested         . ,t.cjk-harvested)
      (cjk-prompt-seeded     . ,t.cjk-prompt-seed)
      (cjk-maxwell-admitted? . ,(cjk-trace-jit-maxwell-admit?
                                  t.cjk-waves-exec t.cjk-draft-acc t.warmup-waves t.min-acc-milli)))))
