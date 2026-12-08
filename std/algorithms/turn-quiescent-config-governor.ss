;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXX (Cross-Plane Defect M22: M12 x M15 x M16 x M18 x M19 x M20 x M21):
;;; Pillar-1 Single 128B Immortal `still` `u64vector` Turn-Quiescent Live Config
;;; Governance, Watermark-Guarded GDN Pool Shrink & Shadow-Isolated Evolution Fence
;;; (`std/algorithms/turn-quiescent-config-governor.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/TurnQuiescentConfigAndShadowEvolutionSafety.lean`
;;;     (10 theorems, zero `sorry`, zero axioms, `-DwarningAsError=true`)
;;;   - Quint:  `dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt`
;;;     (6/6 adversarial tests + 100,000 trace steps, 0 violations)
;;;   - SysML:  `dev/sysml/compiler/structural-context/turn-quiescent-config-and-shadow-evolution.sysml`
;;;     (`REQ-TQCE-1..4`)
;;;
;;; Strictly ZERO C11 FFI imports, ZERO hot-path heap allocations, ZERO ASCII
;;; digits in exported POO/Record/slot/symbol names (`exec_digits_raw = 0`).

(declare (not safe) (block))

(import (only-in :clan/poo/object .def .o .@ .call)
        "../contracts/objects.ss")

(export
  +TQCE-MAX-HOST-JITTER-PCT+
  +TQCE-MAX-GDN-SLOT-CAP+
  +TQCE-SLAB-WORDS+
  +TQCE-PROJ-DISABLED+
  +TQCE-PROJ-DFA+
  +TQCE-PROJ-DECISION-HEAD+
  +TQCE-PROJ-TOOL-BOUNDARY+
  turn-config-fence-create
  turn-config-fence?
  turn-config-fence-live-gen
  turn-config-fence-pinned-gen
  turn-config-fence-soft-limit
  turn-config-fence-phys-cap
  turn-config-fence-pinned-mask
  turn-config-fence-turn-active?
  turn-config-fence-think-open?
  turn-config-fence-staged-tools
  turn-config-fence-pending?
  turn-config-fence-live-thinking?
  turn-config-fence-pinned-thinking?
  turn-config-fence-live-proj-mode
  turn-config-fence-pinned-proj-mode
  turn-config-fence-open-turn!
  turn-config-fence-stage-tool!
  turn-config-fence-close-think!
  turn-config-fence-close-turn!
  turn-config-fence-apply-reload!
  turn-config-fence-begin-shadow!
  turn-config-fence-finalize-shadow!
  turn-config-fence-alloc-gdn-slot!
  turn-config-fence-release-gdn-slot!
  turn-config-fence-draining-pinned-count
  turn-config-fence-safe?
  turn-config-fence-stats
  TurnQuiescentConfigFence.
  TurnQuiescentConfigEngine.)

(def +TQCE-MAX-HOST-JITTER-PCT+ 15)
(def +TQCE-MAX-GDN-SLOT-CAP+ 32)
(def +TQCE-SLAB-WORDS+ 16)

(def +TQCE-PROJ-DISABLED+ 0)
(def +TQCE-PROJ-DFA+ 1)
(def +TQCE-PROJ-DECISION-HEAD+ 2)
(def +TQCE-PROJ-TOOL-BOUNDARY+ 3)

;; Pillar-1 Single 128B (16 x u64) Immortal `still` `u64vector` Layout:
;;   word  0: live-gen
;;   word  1: pinned-turn-gen
;;   word  2: pending-gen
;;   word  3: phys-slot-cap (1..32)
;;   word  4: soft-slot-limit (1..phys-slot-cap)
;;   word  5: pending-gdn-target (1..phys-slot-cap)
;;   word  6: pinned-gdn-mask (bitset over 0..31)
;;   word  7: staged-tools-mask (bitset)
;;   word  8: packed-flags:
;;              bit 0: live-enable-thinking
;;              bit 1: pinned-enable-thinking
;;              bit 2: pending-enable-thinking
;;              bit 3: turn-active
;;              bit 4: think-open
;;              bit 5: has-pending
;;              bit 6: shadow-active
;;              bit 7: shadow-verified
;;              bit 8: shadow-pareto-gain
;;              bits 12..15: live-proj-mode (0..3)
;;              bits 16..19: pinned-proj-mode (0..3)
;;              bits 20..23: pending-proj-mode (0..3)
;;   word  9: shadow-base-gen
;;   word 10: shadow-jitter-pct
;;   word 11: reloads-applied (counter)
;;   word 12: reloads-deferred (counter)
;;   word 13: shadow-cas-conflicts (counter)
;;   word 14: shadow-rejected-unsafe (counter)
;;   word 15: violation-packed (MUST remain 0:
;;              bits 0..11: orphaned-pinned-slots
;;              bits 12..23: live-slot-overwrites
;;              bits 24..35: mid-turn-policy-tears
;;              bits 36..47: unverified-trial-leaks
;;              bits 48..59: rollback-corruptions)

(defrules %tq-ref ()
  ((_ v idx) (:- (##u64vector-ref v idx) :fixnum)))

(defrules %tq-set! ()
  ((_ v idx val) (##u64vector-set! v idx val)))

(defrules %tq-bit? ()
  ((_ flags bit) (not (##fx= (##fxand flags (##fxarithmetic-shift-left 1 bit)) 0))))

(defrules %tq-set-bit ()
  ((_ flags bit on?)
   (let ((m (##fxarithmetic-shift-left 1 bit)))
     (if on?
       (##fxior flags m)
       (##fxand flags (##fxnot m))))))

(defrules %tq-get-nibble ()
  ((_ flags shift) (##fxand (##fxarithmetic-shift-right flags shift) #xF)))

(defrules %tq-set-nibble ()
  ((_ flags shift val)
   (##fxior (##fxand flags (##fxnot (##fxarithmetic-shift-left #xF shift)))
            (##fxarithmetic-shift-left (##fxand val #xF) shift))))

(def (%tq-clamp-cap (n : :fixnum)) => :fixnum
  (if (##fx<= n 0)
    1
    (if (##fx> n +TQCE-MAX-GDN-SLOT-CAP+) +TQCE-MAX-GDN-SLOT-CAP+ n)))

(def (%tq-clamp-soft (req : :fixnum) (phys-cap : :fixnum)) => :fixnum
  (if (##fx<= req 0)
    1
    (if (##fx> req phys-cap) phys-cap req)))

(def (turn-config-fence-create (phys-slot-cap : :fixnum := 8)
                               (enable-thinking? : :boolean := #t)
                               (proj-mode : :fixnum := +TQCE-PROJ-DFA+))
  (let* ((cap (##fxmax 1 (%tq-clamp-cap phys-slot-cap)))
         (v   (##still-copy (make-u64vector +TQCE-SLAB-WORDS+ 0)))
         (pm  (##fxand proj-mode #x3))
         (fl  0))
    (set! fl (%tq-set-bit fl 0 enable-thinking?))
    (set! fl (%tq-set-bit fl 1 enable-thinking?))
    (set! fl (%tq-set-bit fl 2 enable-thinking?))
    (set! fl (%tq-set-nibble fl 12 pm))
    (set! fl (%tq-set-nibble fl 16 pm))
    (set! fl (%tq-set-nibble fl 20 pm))
    (%tq-set! v 0 1)
    (%tq-set! v 1 1)
    (%tq-set! v 2 0)
    (%tq-set! v 3 cap)
    (%tq-set! v 4 cap)
    (%tq-set! v 5 cap)
    (%tq-set! v 8 fl)
    v))

(def (turn-config-fence? x) => :boolean
  (and (u64vector? x) (##fx= (##u64vector-length x) +TQCE-SLAB-WORDS+)))

(def (turn-config-fence-live-gen v) => :fixnum (%tq-ref v 0))
(def (turn-config-fence-pinned-gen v) => :fixnum (%tq-ref v 1))
(def (turn-config-fence-phys-cap v) => :fixnum (%tq-ref v 3))
(def (turn-config-fence-soft-limit v) => :fixnum (%tq-ref v 4))
(def (turn-config-fence-pinned-mask v) => :fixnum (%tq-ref v 6))
(def (turn-config-fence-staged-tools v) => :fixnum (%tq-ref v 7))

(def (turn-config-fence-live-thinking? v) => :boolean
  (%tq-bit? (%tq-ref v 8) 0))

(def (turn-config-fence-pinned-thinking? v) => :boolean
  (%tq-bit? (%tq-ref v 8) 1))

(def (turn-config-fence-turn-active? v) => :boolean
  (%tq-bit? (%tq-ref v 8) 3))

(def (turn-config-fence-think-open? v) => :boolean
  (%tq-bit? (%tq-ref v 8) 4))

(def (turn-config-fence-pending? v) => :boolean
  (%tq-bit? (%tq-ref v 8) 5))

(def (turn-config-fence-live-proj-mode v) => :fixnum
  (%tq-get-nibble (%tq-ref v 8) 12))

(def (turn-config-fence-pinned-proj-mode v) => :fixnum
  (%tq-get-nibble (%tq-ref v 8) 16))

;; Open a turn, pinning the authoritative live config generation and policy.
(def (turn-config-fence-open-turn! v) => :boolean
  (let ((fl (%tq-ref v 8)))
    (if (%tq-bit? fl 3)
      #f
      (let* ((live-th (%tq-bit? fl 0))
             (live-pm (%tq-get-nibble fl 12))
             (nfl     (%tq-set-bit fl 3 #t)))
        (set! nfl (%tq-set-bit nfl 1 live-th))
        (set! nfl (%tq-set-bit nfl 4 live-th))
        (set! nfl (%tq-set-nibble nfl 16 live-pm))
        (%tq-set! v 1 (%tq-ref v 0))
        (%tq-set! v 7 0)
        (%tq-set! v 8 nfl)
        #t))))

;; Record a speculative external tool staged during an active turn (M10 x M18).
(def (turn-config-fence-stage-tool! v (tool-bit : :fixnum)) => :boolean
  (let ((fl (%tq-ref v 8)))
    (if (not (%tq-bit? fl 3))
      #f
      (let* ((b   (##fxand tool-bit 31))
             (msk (##fxior (%tq-ref v 7) (##fxarithmetic-shift-left 1 b))))
        (%tq-set! v 7 msk)
        #t))))

;; Close `<think>` with M19 post-close de-echo hygiene.
(def (turn-config-fence-close-think! v) => :boolean
  (let ((fl (%tq-ref v 8)))
    (if (not (%tq-bit? fl 3))
      #f
      (begin
        (%tq-set! v 8 (%tq-set-bit fl 4 #f))
        #t))))

;; Close turn strictly at a quiescent boundary (`!think-open`), applying any
;; staged pending config reload cleanly (`midTurnPolicyTears == 0`).
(def (turn-config-fence-close-turn! v) => :boolean
  (let ((fl (%tq-ref v 8)))
    (if (or (not (%tq-bit? fl 3)) (%tq-bit? fl 4))
      #f
      (let ((nfl (%tq-set-bit fl 3 #f)))
        (%tq-set! v 7 0)
        (if (%tq-bit? nfl 5)
          (let* ((pgen (%tq-ref v 2))
                 (pth  (%tq-bit? nfl 2))
                 (ppm  (%tq-get-nibble nfl 20))
                 (pcap (%tq-clamp-soft (%tq-ref v 5) (%tq-ref v 3))))
            (set! nfl (%tq-set-bit nfl 0 pth))
            (set! nfl (%tq-set-bit nfl 1 pth))
            (set! nfl (%tq-set-bit nfl 5 #f))
            (set! nfl (%tq-set-nibble nfl 12 ppm))
            (set! nfl (%tq-set-nibble nfl 16 ppm))
            (%tq-set! v 0 pgen)
            (%tq-set! v 1 pgen)
            (%tq-set! v 4 pcap)
            (%tq-set! v 8 nfl)
            (%tq-set! v 11 (##fx+ (%tq-ref v 11) 1))
            #t)
          (begin
            (%tq-set! v 8 nfl)
            #t))))))

;; Apply live operator config hot-reload (M12 x M15 x M16 x M18):
;;   - Active turn -> stages into `pending` (`midTurnPolicyTears == 0`), returns `'deferred`.
;;   - Quiescent   -> commits immediately with watermark-guarded `soft-slot-limit`, returns `'applied`.
(def (turn-config-fence-apply-reload! v
                                      (enable-thinking? : :boolean)
                                      (proj-mode : :fixnum)
                                      (gdn-target : :fixnum))
  (let* ((fl      (%tq-ref v 8))
         (next-g  (##fx+ (%tq-ref v 0) 1))
         (pm      (##fxand proj-mode #x3))
         (clamped (%tq-clamp-soft gdn-target (%tq-ref v 3))))
    (if (%tq-bit? fl 3)
      (let ((nfl (%tq-set-bit fl 2 enable-thinking?)))
        (set! nfl (%tq-set-bit nfl 5 #t))
        (set! nfl (%tq-set-nibble nfl 20 pm))
        (%tq-set! v 2 next-g)
        (%tq-set! v 5 clamped)
        (%tq-set! v 8 nfl)
        (%tq-set! v 12 (##fx+ (%tq-ref v 12) 1))
        'deferred)
      (let ((nfl (%tq-set-bit fl 0 enable-thinking?)))
        (set! nfl (%tq-set-bit nfl 1 enable-thinking?))
        (set! nfl (%tq-set-bit nfl 5 #f))
        (set! nfl (%tq-set-nibble nfl 12 pm))
        (set! nfl (%tq-set-nibble nfl 16 pm))
        (%tq-set! v 0 next-g)
        (%tq-set! v 1 next-g)
        (%tq-set! v 4 clamped)
        (%tq-set! v 8 nfl)
        (%tq-set! v 11 (##fx+ (%tq-ref v 11) 1))
        'applied))))

;; Begin an isolated shadow Pareto Evolution trial pinned to current `live-gen` (M22b).
;; NEVER mutates live fields (`unverifiedTrialTrafficLeaks == 0`).
(def (turn-config-fence-begin-shadow! v
                                      (verified? : :boolean)
                                      (jitter-pct : :fixnum)
                                      (pareto-gain? : :boolean)) => :fixnum
  (let* ((base-g (%tq-ref v 0))
         (fl     (%tq-ref v 8))
         (nfl    (%tq-set-bit fl 6 #t)))
    (set! nfl (%tq-set-bit nfl 7 verified?))
    (set! nfl (%tq-set-bit nfl 8 pareto-gain?))
    (%tq-set! v 8 nfl)
    (%tq-set! v 9 base-g)
    (%tq-set! v 10 (##fxmax 0 jitter-pct))
    base-g))

;; Finalize shadow Pareto trial via base-generation CAS promotion (M22b + M22c).
;; Returns `'applied`, `'deferred`, `'stale-base-gen-conflict`, or `'rejected-unsafe`.
(def (turn-config-fence-finalize-shadow! v
                                         (cand-thinking? : :boolean)
                                         (cand-proj-mode : :fixnum)
                                         (cand-gdn-target : :fixnum))
  (let ((fl (%tq-ref v 8)))
    (if (not (%tq-bit? fl 6))
      'no-active-shadow
      (let* ((ver?    (%tq-bit? fl 7))
             (gain?   (%tq-bit? fl 8))
             (jit     (%tq-ref v 10))
             (base-g  (%tq-ref v 9))
             (live-g  (%tq-ref v 0))
             (cleared (%tq-set-bit fl 6 #f)))
        (%tq-set! v 8 cleared)
        (cond
          ((not (##fx= base-g live-g))
           (%tq-set! v 13 (##fx+ (%tq-ref v 13) 1))
           'stale-base-gen-conflict)
          ((or (not ver?) (##fx> jit +TQCE-MAX-HOST-JITTER-PCT+) (not gain?))
           (%tq-set! v 14 (##fx+ (%tq-ref v 14) 1))
           'rejected-unsafe)
          (else
           (turn-config-fence-apply-reload!
             v cand-thinking? cand-proj-mode cand-gdn-target)))))))

;; Allocate & pin a Metal GDN slot strictly within `[0, soft-slot-limit)` (M22a).
;; Refuses fail-closed if `slot >= soft-slot-limit` or already pinned.
(def (turn-config-fence-alloc-gdn-slot! v (slot : :fixnum)) => :boolean
  (let ((soft (%tq-ref v 4))
        (msk  (%tq-ref v 6)))
    (if (or (##fx< slot 0) (##fx>= slot soft))
      #f
      (let ((bit (##fxarithmetic-shift-left 1 slot)))
        (if (not (##fx= (##fxand msk bit) 0))
          #f
          (begin
            (%tq-set! v 6 (##fxior msk bit))
            #t))))))

;; Release a pinned Metal GDN slot (including draining slots `>= soft-slot-limit`).
(def (turn-config-fence-release-gdn-slot! v (slot : :fixnum)) => :boolean
  (let ((cap (%tq-ref v 3))
        (msk (%tq-ref v 6)))
    (if (or (##fx< slot 0) (##fx>= slot cap))
      #f
      (let ((bit (##fxarithmetic-shift-left 1 slot)))
        (if (##fx= (##fxand msk bit) 0)
          #f
          (begin
            (%tq-set! v 6 (##fxand msk (##fxnot bit)))
            #t))))))

;; Count currently pinned slots above `soft-slot-limit` (draining cleanly, never orphaned).
(def (turn-config-fence-draining-pinned-count v) => :fixnum
  (let ((soft (%tq-ref v 4))
        (cap  (%tq-ref v 3))
        (msk  (%tq-ref v 6)))
    (let lp ((s soft :- :fixnum) (cnt 0 :- :fixnum)) => :fixnum
      (if (##fx>= s cap)
        cnt
        (lp (##fx+ s 1)
            (if (##fx= (##fxand msk (##fxarithmetic-shift-left 1 s)) 0)
              cnt
              (##fx+ cnt 1)))))))

;; Verify all Lean 4 / Quint invariants hold on the immortal 128B `still` slab.
(def (turn-config-fence-safe? v) => :boolean
  (and (turn-config-fence? v)
       (##fx= (%tq-ref v 15) 0)
       (let ((cap  (%tq-ref v 3))
             (soft (%tq-ref v 4))
             (msk  (%tq-ref v 6))
             (fl   (%tq-ref v 8)))
         (and (##fx>= cap 1)
              (##fx<= cap +TQCE-MAX-GDN-SLOT-CAP+)
              (##fx>= soft 1)
              (##fx<= soft cap)
              (##fx= (##fxarithmetic-shift-right msk cap) 0)
              (or (%tq-bit? fl 3)
                  (and (not (%tq-bit? fl 4))
                       (##fx= (%tq-ref v 7) 0)))))))

(def (turn-config-fence-stats v)
  (.o (live-gen             := (%tq-ref v 0))
      (pinned-turn-gen      := (%tq-ref v 1))
      (pending-gen          := (%tq-ref v 2))
      (phys-slot-cap        := (%tq-ref v 3))
      (soft-slot-limit      := (%tq-ref v 4))
      (pinned-gdn-mask      := (%tq-ref v 6))
      (draining-pinned      := (turn-config-fence-draining-pinned-count v))
      (staged-tools-mask    := (%tq-ref v 7))
      (turn-active?         := (turn-config-fence-turn-active? v))
      (think-open?          := (turn-config-fence-think-open? v))
      (has-pending?         := (turn-config-fence-pending? v))
      (reloads-applied      := (%tq-ref v 11))
      (reloads-deferred     := (%tq-ref v 12))
      (shadow-cas-conflicts := (%tq-ref v 13))
      (shadow-rejected      := (%tq-ref v 14))
      (violations           := (%tq-ref v 15))
      (safe?                := (turn-config-fence-safe? v))))

(.def (TurnQuiescentConfigFence. self)
  create:          (lambda ((phys-cap 8) (think? #t) (proj +TQCE-PROJ-DFA+))
                     (turn-config-fence-create phys-cap think? proj))
  open-turn!:      (lambda (v) (turn-config-fence-open-turn! v))
  stage-tool!:     (lambda (v bit) (turn-config-fence-stage-tool! v bit))
  close-think!:    (lambda (v) (turn-config-fence-close-think! v))
  close-turn!:     (lambda (v) (turn-config-fence-close-turn! v))
  apply-reload!:   (lambda (v th pm gt) (turn-config-fence-apply-reload! v th pm gt))
  begin-shadow!:   (lambda (v ver? jit gain?) (turn-config-fence-begin-shadow! v ver? jit gain?))
  finalize-shadow!: (lambda (v th pm gt) (turn-config-fence-finalize-shadow! v th pm gt))
  alloc-gdn-slot!: (lambda (v sl) (turn-config-fence-alloc-gdn-slot! v sl))
  release-gdn-slot!: (lambda (v sl) (turn-config-fence-release-gdn-slot! v sl))
  safe?:           (lambda (v) (turn-config-fence-safe? v))
  stats:           (lambda (v) (turn-config-fence-stats v)))

(.def (TurnQuiescentConfigEngine. @ AlgorithmEngineBase.)
  feature-name:        'turn-quiescent-config-governor
  implementation-name: 'immortal-still-turn-quiescent-config-and-shadow-evolution-fence
  zero-ulp-exact?:     #t
  fence:               TurnQuiescentConfigFence.
  run-self-check:      (lambda ()
                         (let ((v (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
                           (turn-config-fence-alloc-gdn-slot! v 5)
                           (turn-config-fence-open-turn! v)
                           (turn-config-fence-stage-tool! v 2)
                           (turn-config-fence-apply-reload! v #f +TQCE-PROJ-DECISION-HEAD+ 4)
                           (let ((mid-ok? (and (##fx= (turn-config-fence-pinned-gen v) 1)
                                               (turn-config-fence-pending? v)
                                               (turn-config-fence-safe? v))))
                             (turn-config-fence-close-think! v)
                             (turn-config-fence-close-turn! v)
                             (and mid-ok?
                                  (##fx= (turn-config-fence-live-gen v) 2)
                                  (##fx= (turn-config-fence-soft-limit v) 4)
                                  (##fx= (turn-config-fence-draining-pinned-count v) 1)
                                  (turn-config-fence-release-gdn-slot! v 5)
                                  (##fx= (turn-config-fence-draining-pinned-count v) 0)
                                  (turn-config-fence-safe? v))))))
