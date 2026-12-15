;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Zero-FFI External Tool-Effect Compensation Ledger &
;;; Multi-Agent Causal-Contract Handoff Firewall (`Std.Algorithms` Engine):
;;;   - External Tool-Effect Compensation (Dry-Run Branch Staging + Idempotent
;;;     Outbox + Exact Inverse Compensation + Irreversible Tool Rewind Floor)
;;;   - Multi-Agent Causal-Contract Handoff Firewall (Constant-Size Typed
;;;     Envelopes + World-Epoch Equality + Zero Dirty-Cone Overlap + Closed-Think
;;;     Gate + Zero Ghost/Compensated Tool Leak)
;;;   - Pillar-One Flat Immortal `still` `u64vector` Slabs with Compile-Time Macro
;;;     Offset Addressing (zero GC pointer scan, zero heap allocation on hot path).

(declare (not safe) (block))

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+
  ;; Immortal still-slab Tool-Effect Compensation Ledger
  tool-effect-ledger-create
  tool-effect-ledger?
  tool-effect-ledger-epoch
  tool-effect-ledger-staged-mask
  tool-effect-ledger-staged-irrev-mask
  tool-effect-ledger-committed-mask
  tool-effect-ledger-irreversible-mask
  tool-effect-ledger-compensated-mask
  tool-effect-ledger-irreversible-floor
  tool-effect-ledger-current-watermark
  tool-effect-ledger-double-executions
  tool-effect-ledger-orphaned-effects
  tool-effect-ledger-uncompensated-breaches
  tool-effect-ledger-blocked-replays
  tool-effect-ledger-blocked-floor-breaches
  tool-effect-ledger-commits-count
  tool-effect-ledger-compensations-count
  tool-effect-ledger-crashes-recovered
  tool-effect-ledger-safe?
  tool-effect-ledger-stage!
  tool-effect-ledger-abort-staging!
  tool-effect-ledger-commit-winner!
  tool-effect-ledger-retry-idempotent!
  tool-effect-ledger-guarded-rewind-compensate!
  tool-effect-ledger-crash-resume!
  ;; Immortal still-slab Multi-Agent Causal-Contract Handoff Firewall
  causal-handoff-create
  causal-handoff?
  causal-handoff-max-slots
  causal-handoff-world-epoch
  causal-handoff-sealed-mask
  causal-handoff-dirty-mask
  causal-handoff-accepted-count
  causal-handoff-rejected-count
  causal-handoff-stale-handoffs
  causal-handoff-cross-agent-phantoms
  causal-handoff-ghost-tool-blocked
  causal-handoff-unclosed-think-blocked
  causal-handoff-peak-payload-slots
  causal-handoff-safe?
  causal-handoff-make-envelope
  causal-handoff-envelope?
  causal-handoff-envelope-world-epoch
  causal-handoff-envelope-fact-mask
  causal-handoff-envelope-tool-mask
  causal-handoff-envelope-payload-slots
  causal-handoff-envelope-verified?
  causal-handoff-envelope-think-closed?
  causal-handoff-emit-envelope
  causal-handoff-admit-envelope!
  causal-handoff-admit-fields!
  causal-handoff-world-shift!
  causal-handoff-surgical-reverify!
  ;; Pure POO prototypes (zero ASCII digits)
  ToolEffectLedger.
  CausalHandoffFirewall.
  ToolEffectAndHandoffEngine.)

(def +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+ 8)

;; Compile-time offset macros over immortal 16-word (128B single cache line)
;; flat `still` `u64vector` slabs: zero runtime slot arithmetic, zero GC scan.
(defrule (tech-mask-diff a b)
  (##fxxor a (##fxand a b)))

(defrule (ledger-ref slab idx)
  (##u64vector-ref slab idx))

(defrule (ledger-set! slab idx val)
  (##u64vector-set! slab idx val))

(defrule (handoff-ref slab idx)
  (##u64vector-ref slab idx))

(defrule (handoff-set! slab idx val)
  (##u64vector-set! slab idx val))

;; ---------------------------------------------------------------------------
;; Part A: ToolEffectLedger (16-word immortal still u64vector = 128B)
;;   0: epoch
;;   1: staged-mask
;;   2: staged-irrev-mask
;;   3: committed-mask
;;   4: irreversible-mask
;;   5: compensated-mask
;;   6: double-executions
;;   7: orphaned-effects
;;   8: uncompensated-breaches
;;   9: blocked-replays
;;  10: irreversible-floor-pos
;;  11: live-watermark-pos
;;  12: commits-count
;;  13: compensations-count
;;  14: crashes-recovered
;;  15: blocked-floor-breaches
;; ---------------------------------------------------------------------------

(def (tool-effect-ledger-create)
  (let ((slab (##still-copy (make-u64vector 16 0))))
    (ledger-set! slab 0 1)
    slab))

(def (tool-effect-ledger? x)
  (and (u64vector? x) (##fx= (##u64vector-length x) 16)))

(def (tool-effect-ledger-epoch slab)                (ledger-ref slab 0))
(def (tool-effect-ledger-staged-mask slab)          (ledger-ref slab 1))
(def (tool-effect-ledger-staged-irrev-mask slab)    (ledger-ref slab 2))
(def (tool-effect-ledger-committed-mask slab)       (ledger-ref slab 3))
(def (tool-effect-ledger-irreversible-mask slab)    (ledger-ref slab 4))
(def (tool-effect-ledger-compensated-mask slab)     (ledger-ref slab 5))
(def (tool-effect-ledger-double-executions slab)    (ledger-ref slab 6))
(def (tool-effect-ledger-orphaned-effects slab)     (ledger-ref slab 7))
(def (tool-effect-ledger-uncompensated-breaches slab) (ledger-ref slab 8))
(def (tool-effect-ledger-blocked-replays slab)      (ledger-ref slab 9))
(def (tool-effect-ledger-irreversible-floor slab)   (ledger-ref slab 10))
(def (tool-effect-ledger-current-watermark slab)       (ledger-ref slab 11))
(def (tool-effect-ledger-commits-count slab)        (ledger-ref slab 12))
(def (tool-effect-ledger-compensations-count slab)  (ledger-ref slab 13))
(def (tool-effect-ledger-crashes-recovered slab)    (ledger-ref slab 14))
(def (tool-effect-ledger-blocked-floor-breaches slab) (ledger-ref slab 15))

(def (tool-effect-ledger-safe? slab)
  (and (tool-effect-ledger? slab)
       (##fx>= (ledger-ref slab 0) 1)
       (##fx= (ledger-ref slab 6) 0)
       (##fx= (ledger-ref slab 7) 0)
       (##fx= (ledger-ref slab 8) 0)
       (##fx= (##fxand (ledger-ref slab 3) (ledger-ref slab 5)) 0)
       (##fx= (tech-mask-diff (ledger-ref slab 4) (ledger-ref slab 3)) 0)))

;; Dry-run stage a tool mutation inside an uncommitted speculative branch.
;; External world (`committed-mask`) is strictly untouched until verified commit.
(def (tool-effect-ledger-stage! slab eff-bit (irreversible? #f))
  (let ((cur-s (ledger-ref slab 1))
        (cur-i (ledger-ref slab 2)))
    (ledger-set! slab 1 (##fxior cur-s eff-bit))
    (when irreversible?
      (ledger-set! slab 2 (##fxior cur-i eff-bit)))
    #t))

;; Abort speculative branch staging cleanly with zero orphaned external effects.
(def (tool-effect-ledger-abort-staging! slab)
  (ledger-set! slab 1 0)
  (ledger-set! slab 2 0)
  #t)

;; Atomically promote staged tools upon verified winner commit matching `epoch`.
;; Returns #t if promoted, #f if rejected (stale epoch or unverified).
(def (tool-effect-ledger-commit-winner! slab branch-epoch verified? (tool-pos 0))
  (let ((cur-ep (ledger-ref slab 0)))
    (if (and verified? (##fx= branch-epoch cur-ep))
      (let* ((comm        (ledger-ref slab 3))
             (irrev       (ledger-ref slab 4))
             (comp        (ledger-ref slab 5))
             (staged      (ledger-ref slab 1))
             (staged-ir   (ledger-ref slab 2))
             (already     (##fxior comm comp))
             (fresh       (tech-mask-diff staged already))
             (fresh-irrev (##fxand fresh staged-ir))
             (cur-floor   (ledger-ref slab 10))
             (cur-wm      (ledger-ref slab 11)))
        (ledger-set! slab 0 (##fx+ cur-ep 1))
        (ledger-set! slab 1 0)
        (ledger-set! slab 2 0)
        (ledger-set! slab 3 (##fxior comm fresh))
        (ledger-set! slab 4 (##fxior irrev fresh-irrev))
        (when (and (##fx> fresh-irrev 0) (##fx> tool-pos cur-floor))
          (ledger-set! slab 10 tool-pos))
        (when (and (##fx> fresh 0) (##fx> tool-pos cur-wm))
          (ledger-set! slab 11 tool-pos))
        (ledger-set! slab 12 (##fx+ (ledger-ref slab 12) 1))
        #t)
      (begin
        (ledger-set! slab 1 0)
        (ledger-set! slab 2 0)
        (ledger-set! slab 9 (##fx+ (ledger-ref slab 9) 1))
        #f))))

;; Crash-resume idempotent dispatch probe:
;; Blocks any bit already present in `committed-mask | compensated-mask` (`double-executions == 0`).
;; Returns #t if freshly executed, #f if deduplicated (blocked replay).
(def (tool-effect-ledger-retry-idempotent! slab eff-bit (irreversible? #f) (tool-pos 0))
  (let* ((comm    (ledger-ref slab 3))
         (comp    (ledger-ref slab 5))
         (already (##fxior comm comp)))
    (if (not (##fx= (##fxand eff-bit already) 0))
      (begin
        (ledger-set! slab 9 (##fx+ (ledger-ref slab 9) 1))
        #f)
      (begin
        (ledger-set! slab 3 (##fxior comm eff-bit))
        (when irreversible?
          (ledger-set! slab 4 (##fxior (ledger-ref slab 4) eff-bit))
          (when (and (##fx> eff-bit 0) (##fx> tool-pos (ledger-ref slab 10)))
            (ledger-set! slab 10 tool-pos)))
        (when (and (##fx> eff-bit 0) (##fx> tool-pos (ledger-ref slab 11)))
          (ledger-set! slab 11 tool-pos))
        #t))))

;; Joint guarded GDN rewind + atomic inverse compensation:
;; Fails closed if `target-pos < max(sse-flushed-pos, irreversible-floor)` OR
;; if `rewind-mask` overlaps `irreversible-mask`.
;; Otherwise atomically moves targeted compensable live bits into `compensated-mask`,
;; clears volatile staging, and bumps `epoch`.
;; Returns #t if rewind+compensation admitted, #f if fail-closed blocked.
(def (tool-effect-ledger-guarded-rewind-compensate! slab target-pos sse-flushed-pos rewind-mask)
  (let* ((irrev-floor (ledger-ref slab 10))
         (unified-fl  (if (##fx> sse-flushed-pos irrev-floor) sse-flushed-pos irrev-floor))
         (irrev       (ledger-ref slab 4))
         (hits-irrev? (not (##fx= (##fxand rewind-mask irrev) 0))))
    (if (or (##fx< target-pos unified-fl) hits-irrev?)
      (begin
        (ledger-set! slab 15 (##fx+ (ledger-ref slab 15) 1))
        #f)
      (let* ((comm            (ledger-ref slab 3))
             (comp            (ledger-ref slab 5))
             (compensable     (tech-mask-diff comm irrev))
             (to-compensate   (##fxand compensable rewind-mask)))
        (ledger-set! slab 0 (##fx+ (ledger-ref slab 0) 1))
        (ledger-set! slab 1 0)
        (ledger-set! slab 2 0)
        (ledger-set! slab 3 (tech-mask-diff comm to-compensate))
        (ledger-set! slab 5 (##fxior comp to-compensate))
        (when (##fx> to-compensate 0)
          (ledger-set! slab 13 (##fx+ (ledger-ref slab 13) 1)))
        #t))))

;; Power/process crash recovery: drops volatile staging journal while preserving
;; durable committed/compensated/irreversible outbox state intact.
(def (tool-effect-ledger-crash-resume! slab)
  (ledger-set! slab 1 0)
  (ledger-set! slab 2 0)
  (ledger-set! slab 14 (##fx+ (ledger-ref slab 14) 1))
  #t)

;; ---------------------------------------------------------------------------
;; Part B: CausalHandoffFirewall (16-word immortal still u64vector = 128B)
;;   0: max-envelope-slots
;;   1: world-epoch
;;   2: sealed-mask
;;   3: dirty-mask
;;   4: accepted-handoffs
;;   5: rejected-handoffs
;;   6: stale-handoffs
;;   7: cross-agent-phantoms
;;   8: peak-payload-slots
;;   9: ghost-tool-blocked
;;  10: unclosed-think-blocked
;;  11: world-shifts
;;  12: reverifies
;;  13: admitted-tool-mask
;;  14: reserved-a
;;  15: reserved-b
;; ---------------------------------------------------------------------------

(def (causal-handoff-create (max-slots +TECH-DEFAULT-MAX-ENVELOPE-SLOTS+) (init-sealed 0))
  (let ((slab (##still-copy (make-u64vector 16 0)))
        (cap  (if (##fx>= max-slots 1) max-slots 1)))
    (handoff-set! slab 0 cap)
    (handoff-set! slab 1 1)
    (handoff-set! slab 2 init-sealed)
    slab))

(def (causal-handoff? x)
  (and (u64vector? x) (##fx= (##u64vector-length x) 16)))

(def (causal-handoff-max-slots slab)              (handoff-ref slab 0))
(def (causal-handoff-world-epoch slab)            (handoff-ref slab 1))
(def (causal-handoff-sealed-mask slab)            (handoff-ref slab 2))
(def (causal-handoff-dirty-mask slab)             (handoff-ref slab 3))
(def (causal-handoff-accepted-count slab)         (handoff-ref slab 4))
(def (causal-handoff-rejected-count slab)         (handoff-ref slab 5))
(def (causal-handoff-stale-handoffs slab)         (handoff-ref slab 6))
(def (causal-handoff-cross-agent-phantoms slab)   (handoff-ref slab 7))
(def (causal-handoff-peak-payload-slots slab)     (handoff-ref slab 8))
(def (causal-handoff-ghost-tool-blocked slab)     (handoff-ref slab 9))
(def (causal-handoff-unclosed-think-blocked slab) (handoff-ref slab 10))

(def (causal-handoff-safe? slab)
  (and (causal-handoff? slab)
       (##fx>= (handoff-ref slab 0) 1)
       (##fx>= (handoff-ref slab 1) 1)
       (##fx= (handoff-ref slab 6) 0)
       (##fx= (handoff-ref slab 7) 0)
       (##fx<= (handoff-ref slab 8) (handoff-ref slab 0))
       (##fx= (##fxand (handoff-ref slab 2) (handoff-ref slab 3)) 0)))

;; Compact 6-word flat typed Causal-Contract Handoff Envelope (`u64vector` of len 6):
;;   0: world-epoch
;;   1: fact-mask
;;   2: tool-effect-mask
;;   3: payload-slots
;;   4: verified-flag (0 or 1)
;;   5: think-closed-flag (0 or 1)
(def (causal-handoff-make-envelope world-epoch fact-mask tool-mask payload-slots verified? think-closed?)
  (let ((env (make-u64vector 6 0)))
    (##u64vector-set! env 0 world-epoch)
    (##u64vector-set! env 1 fact-mask)
    (##u64vector-set! env 2 tool-mask)
    (##u64vector-set! env 3 payload-slots)
    (##u64vector-set! env 4 (if verified? 1 0))
    (##u64vector-set! env 5 (if think-closed? 1 0))
    env))

(def (causal-handoff-envelope? x)
  (and (u64vector? x) (##fx= (##u64vector-length x) 6)))

(def (causal-handoff-envelope-world-epoch env)   (##u64vector-ref env 0))
(def (causal-handoff-envelope-fact-mask env)     (##u64vector-ref env 1))
(def (causal-handoff-envelope-tool-mask env)     (##u64vector-ref env 2))
(def (causal-handoff-envelope-payload-slots env) (##u64vector-ref env 3))
(def (causal-handoff-envelope-verified? env)     (##fx= (##u64vector-ref env 4) 1))
(def (causal-handoff-envelope-think-closed? env) (##fx= (##u64vector-ref env 5) 1))

;; Emit a canonical constant-size handoff envelope from the sender firewall + optional tool ledger.
(def (causal-handoff-emit-envelope firewall (ledger #f) (fact-subset #f) (payload-slots 1) (verified? #t) (think-closed? #t))
  (let* ((wep       (handoff-ref firewall 1))
         (sealed    (handoff-ref firewall 2))
         (fmask     (if (fixnum? fact-subset) (##fxand sealed fact-subset) sealed))
         (tmask     (if (tool-effect-ledger? ledger) (ledger-ref ledger 3) 0))
         (cap       (handoff-ref firewall 0))
         (bounded   (if (##fx> payload-slots cap) cap (if (##fx< payload-slots 1) 1 payload-slots))))
    (causal-handoff-make-envelope wep fmask tmask bounded verified? think-closed?)))

;; Zero-allocation field-level admission firewall enforcing:
;;   - verified? && think-closed?
;;   - world-epoch == receiver.world-epoch
;;   - (fact-mask & dirty-mask) == 0
;;   - payload-slots <= max-envelope-slots
;;   - if ledger provided: tool-mask subseteq committed-mask,
;;     (tool-mask & compensated-mask) == 0,
;;     (tool-mask & (staged-mask \ committed-mask)) == 0.
(def (causal-handoff-admit-fields! firewall world-epoch fact-mask tool-mask payload-slots verified? think-closed? (ledger #f))
  (let* ((cap       (handoff-ref firewall 0))
         (cur-wep   (handoff-ref firewall 1))
         (dirty     (handoff-ref firewall 3))
         (tool-ok?
           (if (tool-effect-ledger? ledger)
             (let* ((comm        (ledger-ref ledger 3))
                    (comp        (ledger-ref ledger 5))
                    (staged-only (tech-mask-diff (ledger-ref ledger 1) comm)))
               (and (##fx= (tech-mask-diff tool-mask comm) 0)
                    (##fx= (##fxand tool-mask comp) 0)
                    (##fx= (##fxand tool-mask staged-only) 0)))
             #t)))
    (cond
      ((not think-closed?)
       (handoff-set! firewall 5 (##fx+ (handoff-ref firewall 5) 1))
       (handoff-set! firewall 10 (##fx+ (handoff-ref firewall 10) 1))
       #f)
      ((not tool-ok?)
       (handoff-set! firewall 5 (##fx+ (handoff-ref firewall 5) 1))
       (handoff-set! firewall 9 (##fx+ (handoff-ref firewall 9) 1))
       #f)
      ((and verified?
            (##fx= world-epoch cur-wep)
            (##fx= (##fxand fact-mask dirty) 0)
            (##fx<= payload-slots cap))
       (handoff-set! firewall 2 (##fxior (handoff-ref firewall 2) fact-mask))
       (handoff-set! firewall 4 (##fx+ (handoff-ref firewall 4) 1))
       (when (##fx> payload-slots (handoff-ref firewall 8))
         (handoff-set! firewall 8 payload-slots))
       (handoff-set! firewall 13 (##fxior (handoff-ref firewall 13) tool-mask))
       #t)
      (else
       (handoff-set! firewall 5 (##fx+ (handoff-ref firewall 5) 1))
       #f))))

;; Envelope-level admission wrapper.
(def (causal-handoff-admit-envelope! firewall env (ledger #f))
  (if (not (causal-handoff-envelope? env))
    (begin
      (handoff-set! firewall 5 (##fx+ (handoff-ref firewall 5) 1))
      #f)
    (causal-handoff-admit-fields!
      firewall
      (##u64vector-ref env 0)
      (##u64vector-ref env 1)
      (##u64vector-ref env 2)
      (##u64vector-ref env 3)
      (##fx= (##u64vector-ref env 4) 1)
      (##fx= (##u64vector-ref env 5) 1)
      ledger)))

;; External open-world shift: bumps world-epoch and moves ONLY impacted sealed bits
;; to dirty-mask, preserving all disjoint clean-cone facts intact.
(def (causal-handoff-world-shift! firewall impacted-mask)
  (let* ((sealed      (handoff-ref firewall 2))
         (dirty       (handoff-ref firewall 3))
         (newly-dirty (##fxand sealed impacted-mask)))
    (handoff-set! firewall 1 (##fx+ (handoff-ref firewall 1) 1))
    (handoff-set! firewall 2 (tech-mask-diff sealed newly-dirty))
    (handoff-set! firewall 3 (##fxior dirty newly-dirty))
    (handoff-set! firewall 11 (##fx+ (handoff-ref firewall 11) 1))
    newly-dirty))

;; Surgically re-verify ONLY targeted dirty bits back into sealed-mask.
(def (causal-handoff-surgical-reverify! firewall reverify-mask)
  (let* ((sealed  (handoff-ref firewall 2))
         (dirty   (handoff-ref firewall 3))
         (cleaned (##fxand dirty reverify-mask)))
    (handoff-set! firewall 2 (##fxior sealed cleaned))
    (handoff-set! firewall 3 (tech-mask-diff dirty cleaned))
    (handoff-set! firewall 12 (##fx+ (handoff-ref firewall 12) 1))
    cleaned))

;; ---------------------------------------------------------------------------
;; Pure POO Prototypes (zero ASCII digits in names/slots)
;; ---------------------------------------------------------------------------

(.def (ToolEffectLedger. self)
  create: tool-effect-ledger-create
  stage!: tool-effect-ledger-stage!
  abort-staging!: tool-effect-ledger-abort-staging!
  commit-winner!: tool-effect-ledger-commit-winner!
  retry-idempotent!: tool-effect-ledger-retry-idempotent!
  guarded-rewind-compensate!: tool-effect-ledger-guarded-rewind-compensate!
  crash-resume!: tool-effect-ledger-crash-resume!
  safe?: tool-effect-ledger-safe?)

(.def (CausalHandoffFirewall. self)
  create: causal-handoff-create
  make-envelope: causal-handoff-make-envelope
  emit-envelope: causal-handoff-emit-envelope
  admit-envelope!: causal-handoff-admit-envelope!
  admit-fields!: causal-handoff-admit-fields!
  world-shift!: causal-handoff-world-shift!
  surgical-reverify!: causal-handoff-surgical-reverify!
  safe?: causal-handoff-safe?)

(.def (ToolEffectAndHandoffEngine. @ AlgorithmEngineBase.)
  feature-name: 'tool-effect-and-causal-handoff
  implementation-name: 'immortal-still-tool-effect-ledger-and-causal-handoff-firewall
  zero-ulp-exact?: #t
  ledger: ToolEffectLedger.
  handoff: CausalHandoffFirewall.)
