;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Entropy-Law Epistemic
;;; Convergence Governor, 120Hz Global FrameQuantumBank, 3-Trigger Fault
;;; Elevator & Sealed Local Policy Evolution (`std/algorithms/epistemic-governor.ss`).
;;;
;;; Formal Feature Name:        'epistemic-governor
;;; Formal Implementation Name: 'epistemic-vcv-nsr-framebank-elevator-governor
;;;
;;; Directly implements the machine-verified contracts of:
;;;   - `PostBandwidthEpistemicConvergenceSafety.lean` (VCV / NSR / EAS,
;;;     Guarded-JIT amortization, batched Decision Panel savings, 120Hz VSync)
;;;   - `EpistemicGainCalibrationAndRegimeOptimality.lean` (k >= 3 hotness gate,
;;;     35% deopt circuit-breaker, closed-set SLC break-even bypass, residual
;;;     conservation & break-even, two-sided [800, 1500] us Pareto window,
;;;     adaptive non-regression min(direct, alt))
;;;   - `MultiActorEpistemicAdmissionQosSafety.lean` (Global FrameQuantumBank
;;;     fg + bg <= 4000 us / 8333 us, foreground & host-pressure isolation,
;;;     bounded <= 4 slot / <= 1024 KiB continuation arena, <= 1502 us preemption)
;;;   - `SymbolicRoutingAndBoundedPolicyEvolutionSafety.lean` (zero-GPU P-core
;;;     routing on unresolved == 0, sealed policy envelope, distributed standby)
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.
;;;   - Pure O(1) arithmetic & state-machine transitions (`0.00 B/op` compiled).

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +vsync-frame-us+
  +vsync-slice-min-us+
  +vsync-slice-max-us+
  +vsync-max-in-flight+
  +vsync-frame-bank-cap-us+
  +vsync-ui-reserve-us+
  +vsync-slc-guard-us+
  +vsync-calm-bg-cap-us+
  +vsync-jitter-pct-cap+
  +elevator-batch-trigger+
  +elevator-fg-deadline-us+
  +jit-min-hotness+
  +jit-deopt-pct-breaker+
  +policy-max-trust-radius+
  +policy-max-tree-width+
  +arena-max-parked-slots+
  +arena-max-parked-kib+
  +panel-max-dependent-depth+
  epistemic-vcv
  epistemic-nsr
  jit-positive-roi?
  jit-circuit-breaker-tripped?
  closed-set-ranker-admitted?
  residual-partition-admitted?
  cold-novelty-fast-bypass?
  adaptive-regime-cost
  vsync-jitter-yield?
  disjoint-panel-foldable?
  symbolic-route-decision
  fault-elevator-should-dispatch?
  continuation-arena-admit?
  (struct-out frame-quantum-bank)
  frame-quantum-bank-create
  frame-bank-reset-tick!
  frame-bank-admit-fg!
  frame-bank-admit-bg!
  frame-bank-remaining-us
  frame-bank-ui-headroom-us
  (struct-out sealed-epistemic-policy)
  make-default-sealed-policy
  policy-within-envelope?
  evolve-policy-safe
  EpistemicGovernor.)

;; ── Sealed Entropy-Law Hardware & Protocol Constants ─────────────────────
(def +vsync-frame-us+            8333)
(def +vsync-slice-min-us+        800)
(def +vsync-slice-max-us+        1500)
(def +vsync-max-in-flight+       2)
(def +vsync-frame-bank-cap-us+   4000)
(def +vsync-ui-reserve-us+       2500)
(def +vsync-slc-guard-us+        1833)
(def +vsync-calm-bg-cap-us+      1500)
(def +vsync-jitter-pct-cap+      15)
(def +elevator-batch-trigger+    4)
(def +elevator-fg-deadline-us+   2000)
(def +jit-min-hotness+           3)
(def +jit-deopt-pct-breaker+     35)
(def +policy-max-trust-radius+   16)
(def +policy-max-tree-width+     16)
(def +arena-max-parked-slots+    4)
(def +arena-max-parked-kib+      1024)
(def +panel-max-dependent-depth+ 1)

;; ── 1. Metric Inversion Core (VCV / NSR / EAS) ──────────────────────────────

;; Verified Convergence Velocity (`delta-entropy-bits / elapsed-sec`).
;; Strictly `0.0` whenever `delta-entropy-bits <= 0` or `verified-commits <= 0`,
;; regardless of raw token exhaust rate (`REQ-PBEC-1`).
(def (epistemic-vcv (delta-entropy-bits : :flonum)
                    (verified-commits : :fixnum)
                    (elapsed-sec : :flonum)) => :flonum
  (if (or (fl<= delta-entropy-bits 0.0)
          (fx<= verified-commits 0)
          (fl<= elapsed-sec 0.0))
    0.0
    (fl/ delta-entropy-bits elapsed-sec)))

;; DRAM Neural Silence Ratio (`silent-steps / total-steps` in `[0.0, 1.0]`).
(def (epistemic-nsr (silent-steps : :fixnum) (total-steps : :fixnum)) => :flonum
  (if (fx<= total-steps 0)
    1.0
    (let ((clamped (fxmax 0 (fxmin silent-steps total-steps))))
      (fl/ (exact->inexact clamped) (exact->inexact total-steps)))))

;; ── 2. Quantitative Gain Calibration & Non-Regression Gates ─────────────────

;; V8-Style Tiered Hotness-Gated Guarded-JIT positive-ROI condition:
;; `k >= k-min` AND `c-compile + k * c-sym < (k - d) * c-direct`.
(def (jit-positive-roi? (k-files : :fixnum) (d-deopts : :fixnum)
                        (c-compile : :fixnum) (c-sym : :fixnum)
                        (c-direct : :fixnum)
                        (k-min +jit-min-hotness+)) => :boolean
  (and (fx>= k-files (fxmax +jit-min-hotness+ k-min))
       (fx>= k-files d-deopts)
       (fx< (fx+ c-compile (fx* k-files c-sym))
            (fx* (fx- k-files d-deopts) c-direct))))

;; Guarded-JIT 35% deopt circuit-breaker (`deopts * 100 > execs * 35`).
(def (jit-circuit-breaker-tripped? (deopts : :fixnum) (execs : :fixnum)) => :boolean
  (and (fx> execs 0)
       (fx> (fx* deopts 100) (fx* execs +jit-deopt-pct-breaker+))))

;; Online Break-Even Bypass for Closed-Set SLC Ranker (`hits * c-l3 > tries * c-slc-ver`).
;; Automatically bypasses on unaligned cold prose (`0` Double-Tax!).
(def (closed-set-ranker-admitted? (hits : :fixnum) (tries : :fixnum)
                                  (c-slc-ver : :fixnum) (c-l3 : :fixnum)) => :boolean
  (and (fx> tries 0)
       (fx> (fx* hits c-l3) (fx* tries c-slc-ver))))

;; Lossless Orthogonal Residual Partition conservation & break-even check:
;; `sym + res == raw` (0 dropped tokens) AND `c-extract < sym * c-attn`.
(def (residual-partition-admitted? (sym-tokens : :fixnum)
                                   (res-tokens : :fixnum)
                                   (raw-tokens : :fixnum)
                                   (c-extract : :fixnum)
                                   (c-attn : :fixnum)) => :boolean
  (and (fx>= sym-tokens 0)
       (fx>= res-tokens 0)
       (fx= (fx+ sym-tokens res-tokens) raw-tokens)
       (fx< c-extract (fx* sym-tokens c-attn))))

;; Red-Blue R1 `<= 1 us` Structural Fingerprint Fast-Bypass Gate:
;; Skips L1/L2 directly to L3 under cold-novelty regime (`0` serial cascade tax).
(def (cold-novelty-fast-bypass? (fingerprint-known? : :boolean)
                                (grammar-constrained? : :boolean)
                                (recent-nsr-pct : :fixnum)) => :boolean
  (and (not fingerprint-known?)
       (not grammar-constrained?)
       (fx< recent-nsr-pct 15)))

;; Adaptive Regime Non-Regression Law (`EpistemicGainCalibrationAndRegimeOptimality.lean` Thm 8).
(def (adaptive-regime-cost (direct-cost : :fixnum) (alt-cost : :fixnum)) => :fixnum
  (fxmin direct-cost alt-cost))

;; Host Co-Existence Jitter Breath Yield (`> 15%` slice jitter over baseline).
(def (vsync-jitter-yield? (actual-us : :fixnum) (baseline-us : :fixnum)) => :boolean
  (and (fx> baseline-us 0)
       (fx> (fx* actual-us 100)
            (fx* baseline-us (fx+ 100 +vsync-jitter-pct-cap+)))))

;; ── 3. Symbolic-First Routing & Disjoint Decision Panel Folding ─────────────

;; Disjoint-Footprint Structural Decision Panel admission (`D <= 1`, zero RAW/WAR/WAW).
(def (disjoint-panel-foldable? (read-a : :fixnum) (write-a : :fixnum)
                               (read-b : :fixnum) (write-b : :fixnum)
                               (dep-depth : :fixnum)) => :boolean
  (and (fx<= dep-depth +panel-max-dependent-depth+)
       (fx= (##fxand write-a read-b) 0)
       (fx= (##fxand write-b read-a) 0)
       (fx= (##fxand write-a write-b) 0)))

;; Symbolic-First Request Routing (`REQ-SRPE-1`):
;; `unresolved == 0` routes strictly to P-core (`0` GPU submits, `0 B` DRAM).
(def (symbolic-route-decision (unresolved-bifurcations : :fixnum)
                              (legal-choices : :fixnum)) => :symbol
  (cond
   ((fx<= unresolved-bifurcations 0) 'pcore-zero-dram)
   ((and (fx>= legal-choices 2) (fx<= legal-choices +policy-max-tree-width+))
    'closed-set-narrow-panel)
   (else 'l3-decision-panel)))

;; ── 4. Three-Trigger Work-Conserving Starvation-Free Fault Elevator ─────────

;; Dispatches immediately on ANY of:
;;   (1) `runnable-symbolic == 0` (0 ns single-Actor wait!)
;;   (2) `elevator-depth >= 4` (concurrent coalescing)
;;   (3) `oldest-fg-age-us >= 2000` (foreground anti-starvation deadline)
(def (fault-elevator-should-dispatch? (runnable-symbolic : :fixnum)
                                      (elevator-depth : :fixnum)
                                      (oldest-fg-age-us : :fixnum)) => :boolean
  (and (fx> elevator-depth 0)
       (or (fx<= runnable-symbolic 0)
           (fx>= elevator-depth +elevator-batch-trigger+)
           (fx>= oldest-fg-age-us +elevator-fg-deadline-us+))))

;; Bounded SRFI-226 Parked Continuation Arena (`<= 4` slots, `<= 1024 KiB`).
(def (continuation-arena-admit? (parked-slots : :fixnum)
                                (parked-kib : :fixnum)
                                (new-kib : :fixnum)) => :boolean
  (and (fx< parked-slots +arena-max-parked-slots+)
       (fx>= new-kib 0)
       (fx<= (fx+ parked-kib new-kib) +arena-max-parked-kib+)))

;; ── 5. Global 120Hz FrameQuantumBank (REQ-MAEA-1..2) ────────────────────────

(defstruct frame-quantum-bank
  ((frame-epoch    : :fixnum)
   (fg-used-us     : :fixnum)
   (bg-used-us     : :fixnum)
   (fg-waiting     : :fixnum)
   (host-pressure  : :fixnum)
   (bg-denied-cnt  : :fixnum)
   (fg-deferred    : :fixnum))
  transparent: #t)

(def (frame-quantum-bank-create)
  (make-frame-quantum-bank 0 0 0 0 0 0 0))

(def (frame-bank-reset-tick! (bank : frame-quantum-bank)
                             (fg-waiting 0)
                             (host-pressure 0))
  (frame-quantum-bank-frame-epoch-set!
    bank (fx+ (frame-quantum-bank-frame-epoch bank) 1))
  (frame-quantum-bank-fg-used-us-set! bank 0)
  (frame-quantum-bank-bg-used-us-set! bank 0)
  (frame-quantum-bank-fg-waiting-set! bank (fxmax 0 fg-waiting))
  (frame-quantum-bank-host-pressure-set! bank (fxmax 0 host-pressure)))

(def (frame-bank-remaining-us (bank : frame-quantum-bank)) => :fixnum
  (fxmax 0 (fx- +vsync-frame-bank-cap-us+
                (fx+ (frame-quantum-bank-fg-used-us bank)
                     (frame-quantum-bank-bg-used-us bank)))))

;; Guaranteed residual margin for WindowServer UI + SLC guard inside `8333 us`.
(def (frame-bank-ui-headroom-us (bank : frame-quantum-bank)) => :fixnum
  (fx- +vsync-frame-us+
       (fx+ (frame-quantum-bank-fg-used-us bank)
            (frame-quantum-bank-bg-used-us bank))))

;; Admit a foreground GPU micro-quantum (`<= 1500 us`, total `fg + bg <= 4000 us`).
;; Returns granted microseconds (`0` if deferred to next VSync tick).
(def (frame-bank-admit-fg! (bank : frame-quantum-bank)
                           (req-us : :fixnum)) => :fixnum
  (let* ((clamped (fxmax 0 (fxmin req-us +vsync-slice-max-us+)))
         (rem     (frame-bank-remaining-us bank)))
    (if (and (fx> clamped 0) (fx<= clamped rem))
      (begin
        (frame-quantum-bank-fg-used-us-set!
          bank (fx+ (frame-quantum-bank-fg-used-us bank) clamped))
        clamped)
      (begin
        (frame-quantum-bank-fg-deferred-set!
          bank (fx+ (frame-quantum-bank-fg-deferred bank) 1))
        0))))

;; Admit a background speculative/condensation micro-quantum (`REQ-MAEA-2`):
;; Strictly `0 us` whenever `fg-waiting > 0` OR `host-pressure > 0`,
;; and bounded to `<= 1500 us` calm surplus per frame.
(def (frame-bank-admit-bg! (bank : frame-quantum-bank)
                           (req-us : :fixnum)) => :fixnum
  (if (or (fx> (frame-quantum-bank-fg-waiting bank) 0)
          (fx> (frame-quantum-bank-host-pressure bank) 0))
    (begin
      (frame-quantum-bank-bg-denied-cnt-set!
        bank (fx+ (frame-quantum-bank-bg-denied-cnt bank) 1))
      0)
    (let* ((bg-now  (frame-quantum-bank-bg-used-us bank))
           (bg-left (fxmax 0 (fx- +vsync-calm-bg-cap-us+ bg-now)))
           (rem     (frame-bank-remaining-us bank))
           (cap     (fxmin bg-left rem))
           (grant   (fxmax 0 (fxmin req-us cap))))
      (if (fx> grant 0)
        (begin
          (frame-quantum-bank-bg-used-us-set! bank (fx+ bg-now grant))
          grant)
        (begin
          (frame-quantum-bank-bg-denied-cnt-set!
            bank (fx+ (frame-quantum-bank-bg-denied-cnt bank) 1))
          0)))))

;; ── 6. Sealed Local Policy Evolution Envelope (REQ-SRPE-3..4) ───────────────

(defstruct sealed-epistemic-policy
  ((k-min              : :fixnum)
   (trust-radius       : :fixnum)
   (tree-width         : :fixnum)
   (slice-us           : :fixnum)
   (distributed-active : :boolean))
  transparent: #t)

(def (make-default-sealed-policy)
  (make-sealed-epistemic-policy +jit-min-hotness+
                                +policy-max-trust-radius+
                                8
                                1200
                                #f))

(def (policy-within-envelope? (pol : sealed-epistemic-policy)) => :boolean
  (and (fx>= (sealed-epistemic-policy-k-min pol) +jit-min-hotness+)
       (fx>= (sealed-epistemic-policy-trust-radius pol) 0)
       (fx<= (sealed-epistemic-policy-trust-radius pol) +policy-max-trust-radius+)
       (fx>= (sealed-epistemic-policy-tree-width pol) 1)
       (fx<= (sealed-epistemic-policy-tree-width pol) +policy-max-tree-width+)
       (fx>= (sealed-epistemic-policy-slice-us pol) +vsync-slice-min-us+)
       (fx<= (sealed-epistemic-policy-slice-us pol) +vsync-slice-max-us+)
       (not (sealed-epistemic-policy-distributed-active pol))))

;; Atomic sealed local policy transition (`SymbolicRoutingAndBoundedPolicyEvolutionSafety.lean`):
;; Rejects out-of-envelope mutations, trust-radius widening, or unsolicited
;; distributed ` activation, retaining `cur` unchanged.
(def (evolve-policy-safe (cur : sealed-epistemic-policy)
                         (cand : sealed-epistemic-policy)) => sealed-epistemic-policy
  (if (and (policy-within-envelope? cand)
           (fx<= (sealed-epistemic-policy-trust-radius cand)
                 (sealed-epistemic-policy-trust-radius cur)))
    cand
    cur))

(.def (EpistemicGovernor. self [AlgorithmEngineBase.])
  feature-name: 'epistemic-governor
  implementation-name: 'epistemic-vcv-nsr-framebank-elevator-governor
  zero-ulp-exact?: #t
  vcv: epistemic-vcv
  nsr: epistemic-nsr
  (jit-positive-roi? := jit-positive-roi?)
  jit-breaker-tripped?: jit-circuit-breaker-tripped?
  ranker-admitted?: closed-set-ranker-admitted?
  residual-admitted?: residual-partition-admitted?
  cold-novelty-bypass?: cold-novelty-fast-bypass?
  adaptive-cost: adaptive-regime-cost
  jitter-yield?: vsync-jitter-yield?
  disjoint-foldable?: disjoint-panel-foldable?
  route-decision: symbolic-route-decision
  elevator-dispatch?: fault-elevator-should-dispatch?
  arena-admit?: continuation-arena-admit?
  make-frame-bank: frame-quantum-bank-create
  admit-fg!: frame-bank-admit-fg!
  admit-bg!: frame-bank-admit-bg!
  make-policy: make-default-sealed-policy
  evolve-policy: evolve-policy-safe)

(force-object EpistemicGovernor.)
