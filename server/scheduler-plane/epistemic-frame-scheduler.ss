;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Post-Bandwidth Epistemic Request Scheduler & 120Hz FrameQuantumBank Spine
;;; (`server/scheduler-plane/epistemic-frame-scheduler.ss`, ADR-0192 Wave-10C).
;;;
;;; Live server wiring of `Std.Algorithms` Post-Bandwidth engines:
;;;   - `+epistemic-tlb-slab`  (L0 60-bit SRFI-230 Seqlock short-circuit, ~250 ns)
;;;   - `+epistemic-governor`  (VCV/NSR, Symbolic-First P-core routing,
;;;                             120Hz FrameQuantumBank, 3-Trigger Fault Elevator,
;;;                             Cold-Novelty Fast-Bypass, Sealed Policy Evolution)
;;;   - `+smooth-roofline`     (Two-sided `[800, 1500] us` Pareto slice clamp,
;;;                             VSync tree-width clamp, `No-Allocate` SLC bypass)
;;;   - `+residency-vm`        (`<= 24 MiB` SLC 3-partition quota guard)
;;;
;;; Strictly ZERO C/FFI imports, ZERO spin-wait loops, ZERO legacy dead symbols.

(import :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/std/algorithms/residency-vm)

(export
  (struct-out epistemic-request-desc)
  (struct-out epistemic-dispatch-verdict)
  (struct-out epistemic-frame-scheduler)
  epistemic-frame-scheduler-create
  epistemic-scheduler-close!
  epistemic-scheduler-closed?
  epistemic-scheduler-begin-vsync-frame!
  epistemic-scheduler-install-morphism!
  epistemic-scheduler-invalidate-cone!
  epistemic-scheduler-record-counterexample!
  epistemic-scheduler-admit-request!
  epistemic-scheduler-admit-bg-work!
  epistemic-scheduler-elevator-tick!
  epistemic-scheduler-evolve-policy!
  epistemic-scheduler-slc-admitted?
  epistemic-scheduler-telemetry
  epistemic-scheduler-reset-metrics!)

;; Epistemic request descriptor entering `Server.scheduler-plane`.
(defstruct epistemic-request-desc
  ((bisim-hash              : :fixnum)
   (inv-mask                : :fixnum)
   (domain-scope            : :fixnum)
   (fwht-a                  : :fixnum)
   (fwht-b                  : :fixnum)
   (fwht-c                  : :fixnum)
   (fwht-d                  : :fixnum)
   (fwht-e                  : :fixnum)
   (unresolved-bifurcations : :fixnum)
   (legal-choices           : :fixnum)
   (fingerprint-known?      : :boolean)
   (grammar-constrained?    : :boolean)
   (est-gpu-us              : :fixnum)
   (est-weight-bytes        : :fixnum)
   (delta-entropy-bits      : :flonum))
  transparent: #t
  final: #t)

;; Structured scheduling verdict for a single epistemic request.
;; `route`:
;;   'pcore-zero-dram         -> Stage 0 Symbolic-First closure (`0` GPU, `0 B` DRAM)
;;   'l0-tlb-short-circuit    -> Stage 1 Pure-Gambit L0 TLB hit (`~250 ns`, `0 B` DRAM)
;;   'intent-open-panel       -> Autonomy firewall: must surface via Decision Panel
;;   'closed-set-narrow-panel -> Stage 2 AST/DFA narrowed closed-set ranker (`2..16`)
;;   'l3-cold-fast-bypass     -> R1 Cold-novelty fast-bypass straight to L3 (`0` L1/L2 tax)
;;   'l3-decision-panel       -> Stage 3 120Hz FrameQuantumBank admitted L3 GPU micro-quantum
;;   'l3-deferred-vsync       -> FrameQuantumBank saturated; deferred cleanly to next 8.33ms tick
(defstruct epistemic-dispatch-verdict
  ((route            : :symbol)
   (granted-us       : :fixnum)
   (no-allocate-slc? : :boolean)
   (tlb-slot         : :fixnum)
   (ui-headroom-us   : :fixnum)
   (silent-dram?     : :boolean))
  transparent: #t
  final: #t)

;; Live multi-Actor Post-Bandwidth Epistemic Frame Scheduler.
;; Hot counters use lock-free `:std/sync/atomic` fxboxes; `FrameQuantumBank` &
;; `sealed-epistemic-policy` updates synchronize cleanly under `mu`.
(defstruct epistemic-frame-scheduler
  ((mu                   : :t)
   (closed-b             : :t)       ;; RT-39d: exact-once atomic shutdown freeze
   (ui-headroom-b        : :t)       ;; RT-39d: wait-free mirror of bank UI headroom (us)
   (tlb-slab             : epistemic-tlb-slab)
   (frame-bank           : frame-quantum-bank)
   (policy               : sealed-epistemic-policy)
   (total-requests       : :t)
   (silent-pcore-hits    : :t)
   (silent-l0-hits       : :t)
   (intent-open-halts    : :t)
   (closed-set-hits      : :t)
   (cold-fast-bypasses   : :t)
   (l3-admitted          : :t)
   (l3-deferred          : :t)
   (bg-admitted-us       : :t)
   (bg-denied            : :t)
   (elevator-dispatches  : :t)
   (verified-commits     : :t)
   (entropy-milli-total  : :t)
   (dram-bytes-avoided   : :t)
   (ranker-hits          : :t)
   (ranker-tries         : :t))
  final: #t)

(def (epistemic-frame-scheduler-create (tlb-slots : :fixnum := 1024))
  (let ((bk (frame-quantum-bank-create)))
    (make-epistemic-frame-scheduler
     (make-mutex 'epistemic-frame-scheduler)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox (frame-bank-ui-headroom-us bk))
     (epistemic-tlb-slab-create tlb-slots)
     bk
     (make-default-sealed-policy)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0)
     (make-atomic-fxbox 0))))

(def (epistemic-scheduler-closed? (sched : epistemic-frame-scheduler)) => :boolean
  (fx= (atomic-fxbox-ref (epistemic-frame-scheduler-closed-b sched) (memory-order acquire)) 1))

(def (epistemic-scheduler-close! (sched : epistemic-frame-scheduler)) => :boolean
  (fx= (atomic-fxbox-swap! (epistemic-frame-scheduler-closed-b sched) 1 (memory-order acquire-release)) 0))

(def (%sched-ui-headroom-us (sched : epistemic-frame-scheduler)) => :fixnum
  (atomic-fxbox-ref (epistemic-frame-scheduler-ui-headroom-b sched) (memory-order acquire)))

(def (epistemic-scheduler-begin-vsync-frame! (sched : epistemic-frame-scheduler)
                                             (fg-waiting : :fixnum := 0)
                                             (host-pressure : :fixnum := 0))
  (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
    (let ((bk (epistemic-frame-scheduler-frame-bank sched)))
      (if (epistemic-scheduler-closed? sched)
        (frame-quantum-bank-frame-epoch bk)
        (begin
          (frame-bank-reset-tick! bk (fxmax 0 fg-waiting) (fxmax 0 host-pressure))
          (atomic-fxbox-set! (epistemic-frame-scheduler-ui-headroom-b sched)
                             (frame-bank-ui-headroom-us bk)
                             (memory-order release))
          (frame-quantum-bank-frame-epoch bk))))))

;; Install a verified L0 morphism behind the 2-hit frequency filter (`seen >= 2`,
;; zero one-shot compile waste) and `<= 8 MiB` TLB module quota.
;; RT-39a/c/d: Quota & close checks run INSIDE `with-owned-mutex-wait mu`!
(def (epistemic-scheduler-install-morphism! (sched : epistemic-frame-scheduler)
                                            (bisim-hash : :fixnum)
                                            (inv-mask : :fixnum)
                                            (domain-scope : :fixnum)
                                            (fwht-a : :fixnum) (fwht-b : :fixnum)
                                            (fwht-c : :fixnum) (fwht-d : :fixnum)
                                            (fwht-e : :fixnum)
                                            (rule-id : :fixnum)
                                            (guard-ir-digest : :fixnum)
                                            (footprint-mask : :fixnum)
                                            (spec-complete? : :boolean)
                                            (handler : :t)
                                            (seen-count : :fixnum := 2)
                                            (thermal-calm? : :boolean := #t)) => :fixnum
  (if (or (epistemic-scheduler-closed? sched)
          (not (two-hit-compile-admitted? seen-count thermal-calm?)))
    -1
    (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
      (let ((slab (epistemic-frame-scheduler-tlb-slab sched)))
        (if (or (epistemic-scheduler-closed? sched)
                (not (epistemic-tlb-within-quota? slab)))
          -1
          (epistemic-tlb-install!
           slab bisim-hash inv-mask domain-scope
           fwht-a fwht-b fwht-c fwht-d fwht-e
           rule-id guard-ir-digest footprint-mask
           spec-complete? handler
           (sealed-epistemic-policy-trust-radius
            (epistemic-frame-scheduler-policy sched))))))))

;; Bi-temporal surgical causal-cone invalidation (preserves clean-cone entries).
(def (epistemic-scheduler-invalidate-cone! (sched : epistemic-frame-scheduler)
                                           (dirty-write-mask : :fixnum)) => :fixnum
  (if (epistemic-scheduler-closed? sched)
    0
    (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
      (if (epistemic-scheduler-closed? sched)
        0
        (epistemic-tlb-invalidate-cone!
         (epistemic-frame-scheduler-tlb-slab sched)
         dirty-write-mask)))))

;; Dual-Anchor counterexample feedback: shrinks `trustRadius` monotonically.
(def (epistemic-scheduler-record-counterexample! (sched : epistemic-frame-scheduler)
                                                 (slot : :fixnum)
                                                 (observed-delta : :fixnum))
  (if (epistemic-scheduler-closed? sched)
    0
    (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
      (if (epistemic-scheduler-closed? sched)
        0
        (epistemic-tlb-record-counterexample!
         (epistemic-frame-scheduler-tlb-slab sched)
         slot observed-delta)))))

;; RT-39b: Guard non-finite (`+nan.0`/`+inf.0`) `delta-entropy-bits` before `inexact->exact`.
(def (%record-silent-commit! (sched : epistemic-frame-scheduler)
                             (req : epistemic-request-desc))
  (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-verified-commits sched) 1)
  (let ((db (epistemic-request-desc-delta-entropy-bits req)))
    (when (and (flonum? db) (flfinite? db) (fl> db 0.0))
      (let* ((clamped (flmin db 1000000.0))
             (em      (inexact->exact (flround (fl* clamped 1000.0)))))
        (when (fx> em 0)
          (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-entropy-milli-total sched) em)))))
  (let ((wb (epistemic-request-desc-est-weight-bytes req)))
    (when (fx> wb 0)
      (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-dram-bytes-avoided sched) wb))))

(def (%current-nsr-pct (sched : epistemic-frame-scheduler)) => :fixnum
  (let ((tot (atomic-fxbox-ref (epistemic-frame-scheduler-total-requests sched))))
    (if (fx<= tot 0)
      100
      (let ((sil (fx+ (atomic-fxbox-ref (epistemic-frame-scheduler-silent-pcore-hits sched))
                      (atomic-fxbox-ref (epistemic-frame-scheduler-silent-l0-hits sched))
                      (atomic-fxbox-ref (epistemic-frame-scheduler-closed-set-hits sched)))))
        (fxquotient (fx* sil 100) tot)))))

;; Primary Post-Bandwidth Request Admission & Routing Pipeline:
;;   Stage 0: Symbolic-First P-core (`unresolved == 0`, 0 GPU, 0 B DRAM)
;;   Stage 1: Pure-Gambit L0 Epistemic TLB (`~250 ns`, Dual-Anchor + SpecComplete)
;;   Stage 2: Cold-Novelty Fast-Bypass (R1) vs. AST-Narrowed Closed-Set Ranker
;;   Stage 3: 120Hz FrameQuantumBank (`[800, 1500] us`, `fg + bg <= 4000 us`,
;;            `No-Allocate` SLC bypass, `>= 4333 us` WindowServer headroom)
(def (epistemic-scheduler-admit-request! (sched : epistemic-frame-scheduler)
                                         (req : epistemic-request-desc)
                                         (c-ranker-us : :fixnum := 120)
                                         (c-l3-us : :fixnum := 1200))
  (if (epistemic-scheduler-closed? sched)
    (make-epistemic-dispatch-verdict
     'scheduler-closed 0 #f -1 (%sched-ui-headroom-us sched) #t)
    (begin
      (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-total-requests sched) 1)
      (let* ((slab (epistemic-frame-scheduler-tlb-slab sched))
             (unres (epistemic-request-desc-unresolved-bifurcations req))
             (choices (epistemic-request-desc-legal-choices req))
             (sym-route (symbolic-route-decision unres choices)))
        (cond
         ;; Stage 0: Symbolic-First Zero-DRAM P-core closure (`|O(C)| <= 1`)
         ((eq? sym-route 'pcore-zero-dram)
          (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-silent-pcore-hits sched) 1)
          (%record-silent-commit! sched req)
          (make-epistemic-dispatch-verdict
           'pcore-zero-dram 0 #f -1 (%sched-ui-headroom-us sched) #t))

         ;; Stage 1: L0 Pure-Gambit SRFI-230 Seqlock Epistemic TLB probe
         (else
          (let ((slot (epistemic-tlb-probe-slot
                       slab
                       (epistemic-request-desc-bisim-hash req)
                       (epistemic-request-desc-inv-mask req)
                       (epistemic-request-desc-domain-scope req)
                       (epistemic-request-desc-fwht-a req)
                       (epistemic-request-desc-fwht-b req)
                       (epistemic-request-desc-fwht-c req)
                       (epistemic-request-desc-fwht-d req)
                       (epistemic-request-desc-fwht-e req))))
            (cond
             ((fx>= slot 0)
              (epistemic-tlb-record-hit! slab slot)
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-silent-l0-hits sched) 1)
              (%record-silent-commit! sched req)
              (make-epistemic-dispatch-verdict
               'l0-tlb-short-circuit 0 #f slot (%sched-ui-headroom-us sched) #t))

             ;; Red-Blue R2 Autonomy Firewall: IntentOpen MUST surface via Decision Panel
             ((fx= slot -2)
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-intent-open-halts sched) 1)
              (make-epistemic-dispatch-verdict
               'intent-open-panel 0 #f -2 (%sched-ui-headroom-us sched) #t))

             ;; Stage 2a: Red-Blue R1 Cold-Novelty Fast-Bypass (skip L1/L2 serial tax)
             ((cold-novelty-fast-bypass?
               (epistemic-request-desc-fingerprint-known? req)
               (epistemic-request-desc-grammar-constrained? req)
               (%current-nsr-pct sched))
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-cold-fast-bypasses sched) 1)
              (%admit-l3-frame-quantum! sched req 'l3-cold-fast-bypass))

             ;; Stage 2b: AST-Narrowed Closed-Set Ranker behind online break-even gate
             ((and (eq? sym-route 'closed-set-narrow-panel)
                   (let ((hits  (atomic-fxbox-ref (epistemic-frame-scheduler-ranker-hits sched)))
                         (tries (atomic-fxbox-ref (epistemic-frame-scheduler-ranker-tries sched))))
                     (or (fx< tries 4)
                         (closed-set-ranker-admitted? hits tries c-ranker-us c-l3-us))))
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-ranker-tries sched) 1)
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-ranker-hits sched) 1)
              (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-closed-set-hits sched) 1)
              (%record-silent-commit! sched req)
              (make-epistemic-dispatch-verdict
               'closed-set-narrow-panel 0 #f -1 (%sched-ui-headroom-us sched) #t))

             ;; Stage 3: Genuine L3 Epistemic Cache Miss behind 120Hz FrameQuantumBank
             (else
              (%admit-l3-frame-quantum! sched req 'l3-decision-panel))))))))))

(def (%admit-l3-frame-quantum! (sched : epistemic-frame-scheduler)
                               (req : epistemic-request-desc)
                               (admitted-route : :symbol))
  (let* ((bank (epistemic-frame-scheduler-frame-bank sched))
         (req-us (clamp-vsync-slice-us (epistemic-request-desc-est-gpu-us req)))
         (no-alloc? (l3-dispatch-no-allocate? (epistemic-request-desc-est-weight-bytes req))))
    (let-values (((grant headroom)
                  (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
                    (if (epistemic-scheduler-closed? sched)
                      (values 0 (%sched-ui-headroom-us sched))
                      (let* ((g (frame-bank-admit-fg! bank req-us))
                             (h (frame-bank-ui-headroom-us bank)))
                        (atomic-fxbox-set! (epistemic-frame-scheduler-ui-headroom-b sched)
                                           h (memory-order release))
                        (values g h))))))
      (if (fx> grant 0)
        (begin
          (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-l3-admitted sched) 1)
          (make-epistemic-dispatch-verdict
           admitted-route grant no-alloc? -1 headroom #f))
        (begin
          (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-l3-deferred sched) 1)
          (make-epistemic-dispatch-verdict
           (if (epistemic-scheduler-closed? sched) 'scheduler-closed 'l3-deferred-vsync)
           0 no-alloc? -1 headroom #f))))))

;; Admit background condensation / speculative E-core work strictly under
;; `FrameQuantumBank` foreground & host-pressure isolation (`0 us` if fg waiting!).
(def (epistemic-scheduler-admit-bg-work! (sched : epistemic-frame-scheduler)
                                         (req-us : :fixnum)) => :fixnum
  (if (epistemic-scheduler-closed? sched)
    (begin
      (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-bg-denied sched) 1)
      0)
    (let ((grant
            (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
              (if (epistemic-scheduler-closed? sched)
                0
                (let* ((bk (epistemic-frame-scheduler-frame-bank sched))
                       (g  (frame-bank-admit-bg! bk req-us)))
                  (atomic-fxbox-set! (epistemic-frame-scheduler-ui-headroom-b sched)
                                     (frame-bank-ui-headroom-us bk)
                                     (memory-order release))
                  g)))))
      (if (fx> grant 0)
        (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-bg-admitted-us sched) grant)
        (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-bg-denied sched) 1))
      grant)))

;; 3-Trigger Work-Conserving Starvation-Free Fault Elevator tick.
(def (epistemic-scheduler-elevator-tick! (sched : epistemic-frame-scheduler)
                                         (runnable-symbolic : :fixnum)
                                         (elevator-depth : :fixnum)
                                         (oldest-fg-age-us : :fixnum)) => :boolean
  (if (epistemic-scheduler-closed? sched)
    #f
    (let ((fire? (fault-elevator-should-dispatch? runnable-symbolic elevator-depth oldest-fg-age-us)))
      (when fire?
        (atomic-fxbox-fetch-add! (epistemic-frame-scheduler-elevator-dispatches sched) 1))
      fire?)))

;; Sealed local policy evolution strictly inside `policy-within-envelope?`.
(def (epistemic-scheduler-evolve-policy! (sched : epistemic-frame-scheduler)
                                         (cand : sealed-epistemic-policy))
  (with-owned-mutex-wait (epistemic-frame-scheduler-mu sched)
    (if (epistemic-scheduler-closed? sched)
      (epistemic-frame-scheduler-policy sched)
      (let ((next (evolve-policy-safe (epistemic-frame-scheduler-policy sched) cand)))
        (epistemic-frame-scheduler-policy-set! sched next)
        next))))

;; SLC 3-partition residency budget guard (`<= 24 MiB` total, preserving `>= 8 MiB` UI).
(def (epistemic-scheduler-slc-admitted? (tlb-mib : :fixnum)
                                        (lattice-mib : :fixnum)
                                        (microcore-mib : :fixnum)
                                        (host-slc-mib : :fixnum := 32)) => :boolean
  (slc-partition-within-quota? tlb-mib lattice-mib microcore-mib host-slc-mib))

;; Live Post-Bandwidth VCV / NSR / FrameQuantumBank telemetry snapshot.
(def (epistemic-scheduler-telemetry (sched : epistemic-frame-scheduler)
                                    (elapsed-sec : :flonum := 1.0))
  (let* ((tot   (atomic-fxbox-ref (epistemic-frame-scheduler-total-requests sched)))
         (pcore (atomic-fxbox-ref (epistemic-frame-scheduler-silent-pcore-hits sched)))
         (l0    (atomic-fxbox-ref (epistemic-frame-scheduler-silent-l0-hits sched)))
         (cset  (atomic-fxbox-ref (epistemic-frame-scheduler-closed-set-hits sched)))
         (sil   (fx+ pcore l0 cset))
         (vcomm (atomic-fxbox-ref (epistemic-frame-scheduler-verified-commits sched)))
         (ebits (fl* (exact->inexact (atomic-fxbox-ref (epistemic-frame-scheduler-entropy-milli-total sched))) 0.001)))
    (list
     (cons 'total-requests       tot)
     (cons 'silent-steps         sil)
     (cons 'silent-pcore-hits    pcore)
     (cons 'silent-l0-hits       l0)
     (cons 'closed-set-hits      cset)
     (cons 'intent-open-halts    (atomic-fxbox-ref (epistemic-frame-scheduler-intent-open-halts sched)))
     (cons 'cold-fast-bypasses   (atomic-fxbox-ref (epistemic-frame-scheduler-cold-fast-bypasses sched)))
     (cons 'l3-admitted          (atomic-fxbox-ref (epistemic-frame-scheduler-l3-admitted sched)))
     (cons 'l3-deferred          (atomic-fxbox-ref (epistemic-frame-scheduler-l3-deferred sched)))
     (cons 'bg-admitted-us       (atomic-fxbox-ref (epistemic-frame-scheduler-bg-admitted-us sched)))
     (cons 'bg-denied            (atomic-fxbox-ref (epistemic-frame-scheduler-bg-denied sched)))
     (cons 'elevator-dispatches  (atomic-fxbox-ref (epistemic-frame-scheduler-elevator-dispatches sched)))
     (cons 'dram-bytes-avoided   (atomic-fxbox-ref (epistemic-frame-scheduler-dram-bytes-avoided sched)))
     (cons 'nsr                  (epistemic-nsr sil tot))
     (cons 'vcv-bits-per-sec     (epistemic-vcv ebits vcomm elapsed-sec))
     (cons 'ui-headroom-us       (%sched-ui-headroom-us sched))
     (cons 'closed?              (epistemic-scheduler-closed? sched))
     (cons 'tlb-within-quota?    (epistemic-tlb-within-quota? (epistemic-frame-scheduler-tlb-slab sched))))))

(def (epistemic-scheduler-reset-metrics! (sched : epistemic-frame-scheduler)) => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0))
            (list (epistemic-frame-scheduler-total-requests sched)
                  (epistemic-frame-scheduler-silent-pcore-hits sched)
                  (epistemic-frame-scheduler-silent-l0-hits sched)
                  (epistemic-frame-scheduler-intent-open-halts sched)
                  (epistemic-frame-scheduler-closed-set-hits sched)
                  (epistemic-frame-scheduler-cold-fast-bypasses sched)
                  (epistemic-frame-scheduler-l3-admitted sched)
                  (epistemic-frame-scheduler-l3-deferred sched)
                  (epistemic-frame-scheduler-bg-admitted-us sched)
                  (epistemic-frame-scheduler-bg-denied sched)
                  (epistemic-frame-scheduler-elevator-dispatches sched)
                  (epistemic-frame-scheduler-verified-commits sched)
                  (epistemic-frame-scheduler-entropy-milli-total sched)
                  (epistemic-frame-scheduler-dram-bytes-avoided sched)
                  (epistemic-frame-scheduler-ranker-hits sched)
                  (epistemic-frame-scheduler-ranker-tries sched)))
  (void))
