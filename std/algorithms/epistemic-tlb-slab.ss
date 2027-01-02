;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Pure-Gambit Short-Circuit
;;; Epistemic TLB Slab (`std/algorithms/epistemic-tlb-slab.ss`).
;;;
;;; Formal Feature Name:        'epistemic-tlb-slab
;;; Formal Implementation Name: 'pure-gambit-still-slab-five-lane-fwht-seqlock-tlb
;;;
;;; Directly implements the machine-verified contracts of:
;;;   - `GambitZeroFfiEmmuSlabSafety.lean` (60-bit unboxed ceiling, lossless
;;;     five-lane 256-bit FWHT, 128B object-header compensation, modulo-2^60
;;;     SRFI-230 Seqlock, power-of-two sentinel flat dispatch, zero pointers)
;;;   - `EpistemicMmuShortCircuitTranslationSafety.lean` (Dual-Anchor Guard,
;;;     monotonic shrink-only trustRadius <= 16, Probationary Upward Compilation
;;;     at >= 3 clean hits, <= 8 MiB module TLB quota, subsumption GC)
;;;   - `RedBlueCeilingBreakAndAdversarialAuditSafety.lean` (2-hit frequency
;;;     filter, SpecComplete vs IntentOpen firewall, minimal symbol-footprint
;;;     causal-cone invalidation)
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.
;;;   - Singleton immortal non-moving `still` `u64vector` slab (`O(1)` GC sweep,
;;;     0 GC-scanned pointers).
;;;   - Zero Bignum boxing on all hot probe words (`< 2^60` unboxed Gambit fixnum).
;;;   - Strictly `0.00 B/op` on compiled L0 probe & 5-lane FWHT Hamming distance.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(def (%make-seq-cell init) (make-atomic-fxbox init))
(def (%seq-load-acq cell) (atomic-fxbox-ref cell (memory-order acquire)))
(def (%seq-store-rel! cell v) (atomic-fxbox-set! cell v (memory-order release)))
(def (%seq-cas! cell exp des)
  (atomic-fxbox-compare-and-swap! cell exp des (memory-order acquire-release)))

;; Lock-free per-slot seqlock writer exclusion via even-to-odd atomic CAS with
;; unwind-safe release-fenced even commit (at most one active writer per slot).
(def (%with-slot-seqlock-write! seq-cell thunk)
  (let claim ()
    (let ((s0 (%seq-load-acq seq-cell)))
      (if (fx= (##fxand s0 1) 1)
        (begin (host-thread-yield!) (claim))
        (let ((s-odd (mask-sixty-bit (fx+ s0 1))))
          (if (fx= (%seq-cas! seq-cell s0 s-odd) s0)
            (unwind-protect
              (thunk)
              (begin
                (atomic-fence (memory-order release))
                (%seq-store-rel! seq-cell (seqlock-next-even s0))))
            (begin (host-thread-yield!) (claim))))))))

(export
  +gambit-fixnum-limit+
  +gambit-fixnum-mask+
  +fwht-tail-mask+
  +cacheline-bytes+
  +words-per-cell+
  +tlb-default-trust-radius+
  +tlb-probation-hits-required+
  +tlb-two-hit-threshold+
  +tlb-seqlock-retry-cap+
  +tlb-max-module-bytes+
  +tlb-state-empty+
  +tlb-state-probation+
  +tlb-state-graduated+
  +tlb-state-revoked+
  +cell-off-rule-id+
  +cell-off-guard-ir+
  +cell-off-state+
  mask-sixty-bit
  unboxed-fixnum-word?
  pad-words-for-cacheline
  cell-aligned-byte-addr
  seqlock-next-even
  fwht-hamming-distance
  shrink-trust-radius
  tlb-dual-anchor-pass?
  autonomy-commit-allowed?
  two-hit-compile-admitted?
  footprint-disjoint?
  %emmu-deopt-sentinel
  (struct-out epistemic-tlb-slab)
  epistemic-tlb-slab-create
  epistemic-tlb-slot-index
  epistemic-tlb-cell-base
  epistemic-tlb-module-bytes
  epistemic-tlb-within-quota?
  epistemic-tlb-record-observation!
  epistemic-tlb-install!
  epistemic-tlb-probe-slot
  epistemic-tlb-record-hit!
  epistemic-tlb-record-counterexample!
  epistemic-tlb-revoke-slot!
  epistemic-tlb-invalidate-cone!
  epistemic-tlb-subsumption-gc!
  epistemic-tlb-dispatch-handler
  epistemic-tlb-stats
  EpistemicTlbSlab.)

;; Exact empirical Actor-Fanout Gambit 64-bit unboxed fixnum ceiling: `< 2^60`.
(def +gambit-fixnum-limit+ (arithmetic-shift 1 60))
(def +gambit-fixnum-mask+  (- (arithmetic-shift 1 60) 1))
(def +fwht-tail-mask+      #xffff) ;; 16-bit 5th lane: 4*60 + 16 = 256 bits lossless

;; 128-byte Apple Silicon / ARM64 cacheline = 16 u64 words per cognitive cell.
(def +cacheline-bytes+ 128)
(def +words-per-cell+  16)

;; Formal constants from `EpistemicMmuShortCircuitTranslationSafety.lean`
;; and `RedBlueCeilingBreakAndAdversarialAuditSafety.lean`.
(def +tlb-default-trust-radius+    16)
(def +tlb-probation-hits-required+ 3)
(def +tlb-two-hit-threshold+       2)
(def +tlb-seqlock-retry-cap+       8)
(def +tlb-max-module-bytes+        (* 8 1024 1024)) ;; <= 8 MiB active module TLB

;; Cell lifecycle states packed into word-meta (unboxed fixnum).
(def +tlb-state-empty+     0)
(def +tlb-state-probation+ 1)
(def +tlb-state-graduated+ 2)
(def +tlb-state-revoked+   3)

;; Per-cell 16-word (128-byte) layout inside singleton immortal `still` `u64vector`:
;;   word  0: bisim-skeleton-hash (60-bit unboxed)
;;   word  1: invariant-mask      (60-bit unboxed)
;;   word  2: domain-scope        (60-bit unboxed)
;;   word  3: fwht-lane-a         (60-bit unboxed, bits   0..59)
;;   word  4: fwht-lane-b         (60-bit unboxed, bits  60..119)
;;   word  5: fwht-lane-c         (60-bit unboxed, bits 120..179)
;;   word  6: fwht-lane-d         (60-bit unboxed, bits 180..239)
;;   word  7: fwht-lane-e         (16-bit unboxed, bits 240..255)
;;   word  8: rule-id             (60-bit unboxed, canonical IR ID — zero raw pointers!)
;;   word  9: guard-ir-digest     (60-bit unboxed)
;;   word 10: state               (0=empty, 1=probation, 2=graduated, 3=revoked)
;;   word 11: clean-hits          (probationary clean hit counter)
;;   word 12: seen-count          (2-hit frequency filter counter)
;;   word 13: trust-radius        (monotonic shrink-only <= 16)
;;   word 14: read-footprint-mask (60-bit minimal symbol-footprint bitset)
;;   word 15: autonomy-flags      (bit 0: 1=spec-complete, 0=intent-open; bit 1: nvme-evicted)

(def +cell-off-bisim+     0)
(def +cell-off-invmask+   1)
(def +cell-off-domain+    2)
(def +cell-off-fwht-a+    3)
(def +cell-off-fwht-b+    4)
(def +cell-off-fwht-c+    5)
(def +cell-off-fwht-d+    6)
(def +cell-off-fwht-e+    7)
(def +cell-off-rule-id+   8)
(def +cell-off-guard-ir+  9)
(def +cell-off-state+     10)
(def +cell-off-hits+      11)
(def +cell-off-seen+      12)
(def +cell-off-radius+    13)
(def +cell-off-footprint+ 14)
(def +cell-off-flags+     15)

(def +flag-spec-complete+ 1)
(def +flag-nvme-evicted+  2)

;; Mask any integer strictly below `2^60` so every slab word stays an unboxed fixnum.
(def (mask-sixty-bit x)
  (bitwise-and x +gambit-fixnum-mask+))

(def (unboxed-fixnum-word? x)
  (and (fixnum? x) (fx>= x 0) (fx<= x +gambit-fixnum-mask+)))

;; Exact 128B cacheline object-header compensation (`GambitZeroFfiEmmuSlabSafety.lean`).
;; `base-words` is the u64-word offset of the Gambit payload start (`obj_addr / 8`).
(def (pad-words-for-cacheline (base-words : :fixnum)) => :fixnum
  (fxand (fx- 16 (fxand base-words 15)) 15))

(def (cell-aligned-byte-addr (base-words : :fixnum) (cell-idx : :fixnum)) => :fixnum
  (let ((pad (pad-words-for-cacheline base-words)))
    (fx* (fx+ base-words pad (fx* cell-idx +words-per-cell+)) 8)))

;; Modulo-`2^60` even Seqlock advance (`GambitZeroFfiEmmuSlabSafety.lean` Thm 4).
(def (seqlock-next-even (seq : :fixnum)) => :fixnum
  (fxand (fx+ seq 2) +gambit-fixnum-mask+))

;; Lossless 5-lane (4x60 + 1x16 = 256-bit) unboxed FWHT Hamming distance.
;; Uses hardware `##fxbit-count` + `##fxxor` -> 0 Bignums, 0 heap allocation.
(def (fwht-hamming-distance (aa : :fixnum) (ab : :fixnum) (ac : :fixnum)
                            (ad : :fixnum) (ae : :fixnum)
                            (ba : :fixnum) (bb : :fixnum) (bc : :fixnum)
                            (bd : :fixnum) (be : :fixnum)) => :fixnum
  (fx+ (##fxbit-count (##fxxor aa ba))
       (##fxbit-count (##fxxor ab bb))
       (##fxbit-count (##fxxor ac bc))
       (##fxbit-count (##fxxor ad bd))
       (##fxbit-count (##fxxor (##fxand ae +fwht-tail-mask+)
                               (##fxand be +fwht-tail-mask+)))))

;; Monotonic shrink-only trustRadius update on counterexample at Hamming `delta`.
;; Guarantees `new-radius < delta` (when `delta > 0`) and `new-radius <= cur-radius`.
(def (shrink-trust-radius (cur-radius : :fixnum) (delta : :fixnum)) => :fixnum
  (let ((target (if (fx> delta 0) (fx- delta 1) 0)))
    (if (fx< target cur-radius) target (fxmax 0 cur-radius))))

;; Dual-Anchor L0 TLB guard (`EpistemicMmuShortCircuitTranslationSafety.lean` Thm 1).
(def (tlb-dual-anchor-pass? (symbolic-match? : :boolean)
                            (hamming-dist : :fixnum)
                            (trust-radius : :fixnum)) => :boolean
  (and symbolic-match?
       (fx>= hamming-dist 0)
       (fx<= hamming-dist trust-radius)))

;; Red-Blue R2 Autonomy Firewall: silent L0 commit strictly restricted to
;; `spec-complete`; `intent-open` must surface to Structural Decision Panel.
(def (autonomy-commit-allowed? (spec-complete? : :boolean)
                               (verified-pass? : :boolean)) => :boolean
  (and spec-complete? verified-pass?))

;; Red-Blue R4/R5: 2-Hit Frequency Filter + Thermal Calm gate.
(def (two-hit-compile-admitted? (seen-count : :fixnum)
                                (thermal-calm? : :boolean)) => :boolean
  (and thermal-calm? (fx>= seen-count +tlb-two-hit-threshold+)))

;; Minimal Symbol-Footprint Causal-Cone Disjointness (`write-mask & read-mask == 0`).
(def (footprint-disjoint? (read-mask : :fixnum) (write-mask : :fixnum)) => :boolean
  (fx= (##fxand read-mask write-mask) 0))

;; Fail-closed sentinel procedure prefilling every flat dispatch slot (never `#f`!).
(def (%emmu-deopt-sentinel _eva-key)
  'deopt-fallback)

(def (%next-power-of-two (n : :fixnum)) => :fixnum
  (let lp ((p 1))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

;; Pure-Gambit Short-Circuit Epistemic TLB Slab.
;; Zero ASCII digits in struct name or field names.
(defstruct epistemic-tlb-slab
  ((capacity-slots : :fixnum)       ;; strict power of two
   (slot-mask      : :fixnum)       ;; capacity-slots - 1
   (pad-words      : :fixnum)       ;; 128B header-compensation offset in u64 words
   (words          : :u64vector)    ;; singleton immortal `still` u64vector (0 GC pointers!)
   (seqlocks       : :vector)       ;; vector of SRFI-230 atomic fixnum cells (one per slot)
   (dispatch-table : :vector)       ;; power-of-two flat table prefilled with `%emmu-deopt-sentinel`
   (writer-epoch   : :fixnum)       ;; epoch-paced background writer counter
   (writes-in-win  : :fixnum)       ;; <= 1 write per foreground probe window
   (probation-cnt  : :fixnum)
   (graduated-cnt  : :fixnum)
   (nvme-evicted   : :fixnum)
   (deopt-cnt      : :fixnum)
   (subsumed-cnt   : :fixnum)
   (invalidated    : :fixnum)
   (seqlock-retries : :fixnum))
  transparent: #t)

(def (epistemic-tlb-slab-create (requested-slots : :fixnum)
                                (simulated-base-words 1))
  (let* ((cap       (%next-power-of-two (fxmax 4 requested-slots)))
         (mask      (fx- cap 1))
         (pad       (pad-words-for-cacheline simulated-base-words))
         (total-w   (fx+ pad (fx* cap +words-per-cell+)))
         ;; Immortal non-moving `still` u64vector: O(1) GC sweep, zero GC pointers.
         (slab-vec  (##still-copy (make-u64vector total-w 0)))
         (seqlocks  (make-vector cap #f))
         (dispatch  (make-vector cap %emmu-deopt-sentinel)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! seqlocks i (%make-seq-cell 0))
        (lp (fx+ i 1))))
    (make-epistemic-tlb-slab cap mask pad slab-vec seqlocks dispatch
                             0 0 0 0 0 0 0 0 0)))

(def (epistemic-tlb-slot-index (slab : epistemic-tlb-slab)
                               (bisim-hash : :fixnum)) => :fixnum
  (##fxand bisim-hash (epistemic-tlb-slab-slot-mask slab)))

(def (epistemic-tlb-cell-base (slab : epistemic-tlb-slab)
                              (slot-idx : :fixnum)) => :fixnum
  (let ((idx (##fxand slot-idx (epistemic-tlb-slab-slot-mask slab))))
    (fx+ (epistemic-tlb-slab-pad-words slab)
         (fx* idx +words-per-cell+))))

(def (epistemic-tlb-module-bytes (slab : epistemic-tlb-slab)) => :fixnum
  (fx* (epistemic-tlb-slab-capacity-slots slab) +cacheline-bytes+))

(def (epistemic-tlb-within-quota? (slab : epistemic-tlb-slab)) => :boolean
  (fx<= (epistemic-tlb-module-bytes slab) +tlb-max-module-bytes+))

;; Record an observation before upward compilation (2-hit frequency filter, R4/R5).
;; Returns `#t` iff the slot has reached `seen >= 2` and `thermal-calm?` holds.
(def (epistemic-tlb-record-observation! (slab : epistemic-tlb-slab)
                                        (bisim-hash : :fixnum)
                                        (thermal-calm? : :boolean)) => :boolean
  (let* ((slot (epistemic-tlb-slot-index slab bisim-hash))
         (base (epistemic-tlb-cell-base slab slot))
         (w    (epistemic-tlb-slab-words slab))
         (seen (fx+ (##u64vector-ref w (fx+ base +cell-off-seen+)) 1)))
    (##u64vector-set! w (fx+ base +cell-off-seen+) (mask-sixty-bit seen))
    (two-hit-compile-admitted? seen thermal-calm?)))

;; Install a freshly compiled L0 Guarded Morphism in `PROBATION` state via
;; SRFI-230 Seqlock leaf commit (`odd -> write words -> even`).
;; Enforces:
;;   - 60-bit unboxed masking on every word
;;   - shrink-only `trust-radius <= 16`
;;   - canonical `(rule-id, guard-ir-digest)` metadata (zero raw pointers in slab)
;;   - sentinel-safe handler binding (`procedure?` required, else `%emmu-deopt-sentinel`)
(def (epistemic-tlb-install! (slab : epistemic-tlb-slab)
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
                             (init-radius +tlb-default-trust-radius+))
  (let* ((slot     (epistemic-tlb-slot-index slab bisim-hash))
         (base     (epistemic-tlb-cell-base slab slot))
         (w        (epistemic-tlb-slab-words slab))
         (seq-cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot))
         (disp     (epistemic-tlb-slab-dispatch-table slab))
         (radius   (fxmax 0 (fxmin +tlb-default-trust-radius+ init-radius)))
         (flags    (if spec-complete? +flag-spec-complete+ 0))
         (fn       (if (procedure? handler) handler %emmu-deopt-sentinel)))
    (%with-slot-seqlock-write! seq-cell
      (lambda ()
        (let ((prev-st (##u64vector-ref w (fx+ base +cell-off-state+))))
          (##u64vector-set! w (fx+ base +cell-off-bisim+)     (mask-sixty-bit bisim-hash))
          (##u64vector-set! w (fx+ base +cell-off-invmask+)   (mask-sixty-bit inv-mask))
          (##u64vector-set! w (fx+ base +cell-off-domain+)    (mask-sixty-bit domain-scope))
          (##u64vector-set! w (fx+ base +cell-off-fwht-a+)    (mask-sixty-bit fwht-a))
          (##u64vector-set! w (fx+ base +cell-off-fwht-b+)    (mask-sixty-bit fwht-b))
          (##u64vector-set! w (fx+ base +cell-off-fwht-c+)    (mask-sixty-bit fwht-c))
          (##u64vector-set! w (fx+ base +cell-off-fwht-d+)    (mask-sixty-bit fwht-d))
          (##u64vector-set! w (fx+ base +cell-off-fwht-e+)    (##fxand fwht-e +fwht-tail-mask+))
          (##u64vector-set! w (fx+ base +cell-off-rule-id+)   (mask-sixty-bit rule-id))
          (##u64vector-set! w (fx+ base +cell-off-guard-ir+)  (mask-sixty-bit guard-ir-digest))
          (##u64vector-set! w (fx+ base +cell-off-state+)     +tlb-state-probation+)
          (##u64vector-set! w (fx+ base +cell-off-hits+)      0)
          (##u64vector-set! w (fx+ base +cell-off-radius+)    radius)
          (##u64vector-set! w (fx+ base +cell-off-footprint+) (mask-sixty-bit footprint-mask))
          (##u64vector-set! w (fx+ base +cell-off-flags+)     flags)
          (vector-set! disp slot fn)
          (when (fx= prev-st +tlb-state-graduated+)
            (epistemic-tlb-slab-graduated-cnt-set!
              slab (fxmax 0 (fx- (epistemic-tlb-slab-graduated-cnt slab) 1))))
          (when (not (fx= prev-st +tlb-state-probation+))
            (epistemic-tlb-slab-probation-cnt-set!
              slab (fx+ (epistemic-tlb-slab-probation-cnt slab) 1)))
          (epistemic-tlb-slab-writer-epoch-set!
            slab (fx+ (epistemic-tlb-slab-writer-epoch slab) 1)))))
    slot))

;; Zero-allocation IRQ-enabled bounded-retry SRFI-230 Seqlock L0 probe.
;; Returns:
;;   - `slot-index` (`>= 0`) on verified L0 hit (Dual-Anchor + SpecComplete pass)
;;   - `-1` on miss / revoked / Dual-Anchor fail
;;   - `-2` on `intent-open` autonomy firewall hit (must route to Decision Panel!)
;;   - `-3` on Seqlock retry budget exceeded (fail-closed, zero spin-lock deadlock)
(def (epistemic-tlb-probe-slot (slab : epistemic-tlb-slab)
                               (bisim-hash : :fixnum)
                               (inv-mask : :fixnum)
                               (domain-scope : :fixnum)
                               (fwht-a : :fixnum) (fwht-b : :fixnum)
                               (fwht-c : :fixnum) (fwht-d : :fixnum)
                               (fwht-e : :fixnum)) => :fixnum
  (let* ((slot     (epistemic-tlb-slot-index slab bisim-hash))
         (base     (epistemic-tlb-cell-base slab slot))
         (w        (epistemic-tlb-slab-words slab))
         (seq-cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot))
         (bh-m     (mask-sixty-bit bisim-hash))
         (im-m     (mask-sixty-bit inv-mask))
         (ds-m     (mask-sixty-bit domain-scope)))
    (let lp ((attempt 0))
      (if (fx>= attempt +tlb-seqlock-retry-cap+)
        -3
        (let ((s1 (%seq-load-acq seq-cell)))
          (if (fx= (##fxand s1 1) 1)
            (begin
              (epistemic-tlb-slab-seqlock-retries-set!
                slab (fx+ (epistemic-tlb-slab-seqlock-retries slab) 1))
              (lp (fx+ attempt 1)))
            (let* ((st    (##u64vector-ref w (fx+ base +cell-off-state+)))
                   (bh    (##u64vector-ref w (fx+ base +cell-off-bisim+)))
                   (im    (##u64vector-ref w (fx+ base +cell-off-invmask+)))
                   (ds    (##u64vector-ref w (fx+ base +cell-off-domain+)))
                   (fa    (##u64vector-ref w (fx+ base +cell-off-fwht-a+)))
                   (fb    (##u64vector-ref w (fx+ base +cell-off-fwht-b+)))
                   (fc    (##u64vector-ref w (fx+ base +cell-off-fwht-c+)))
                   (fd    (##u64vector-ref w (fx+ base +cell-off-fwht-d+)))
                   (fe    (##u64vector-ref w (fx+ base +cell-off-fwht-e+)))
                   (rad   (##u64vector-ref w (fx+ base +cell-off-radius+)))
                   (flags (##u64vector-ref w (fx+ base +cell-off-flags+)))
                   (_acq  (atomic-fence (memory-order acquire)))
                   (s2    (%seq-load-acq seq-cell)))
              (if (not (fx= s1 s2))
                (begin
                  (epistemic-tlb-slab-seqlock-retries-set!
                    slab (fx+ (epistemic-tlb-slab-seqlock-retries slab) 1))
                  (lp (fx+ attempt 1)))
                (let* ((alive? (or (fx= st +tlb-state-probation+)
                                   (fx= st +tlb-state-graduated+)))
                       (sym-ok? (and alive?
                                     (fx= bh bh-m)
                                     (fx= (##fxand im im-m) im)
                                     (fx= ds ds-m)))
                       (dist (if sym-ok?
                               (fwht-hamming-distance fa fb fc fd fe
                                                      fwht-a fwht-b fwht-c fwht-d fwht-e)
                               257)))
                  (if (not (tlb-dual-anchor-pass? sym-ok? dist rad))
                    -1
                    (if (fx= (##fxand flags +flag-spec-complete+) +flag-spec-complete+)
                      slot
                      -2)))))))))))

;; Record a clean verified L0 hit; promotes `PROBATION -> GRADUATED` and marks
;; warm residual eligible for NVMe eviction ONLY once `clean-hits >= 3`.
;; Returns `'graduated-evict-residual`, `'graduated`, `'probation`, or `'inactive`.
(def (epistemic-tlb-record-hit! (slab : epistemic-tlb-slab)
                                (slot-idx : :fixnum)) => :symbol
  (let* ((slot     (##fxand slot-idx (epistemic-tlb-slab-slot-mask slab)))
         (base     (epistemic-tlb-cell-base slab slot))
         (w        (epistemic-tlb-slab-words slab))
         (seq-cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot)))
    (%with-slot-seqlock-write! seq-cell
      (lambda ()
        (let ((st (##u64vector-ref w (fx+ base +cell-off-state+))))
          (cond
           ((fx= st +tlb-state-probation+)
            (let ((hits (fx+ (##u64vector-ref w (fx+ base +cell-off-hits+)) 1)))
              (##u64vector-set! w (fx+ base +cell-off-hits+) hits)
              (if (fx>= hits +tlb-probation-hits-required+)
                (let ((flags (##u64vector-ref w (fx+ base +cell-off-flags+))))
                  (##u64vector-set! w (fx+ base +cell-off-state+) +tlb-state-graduated+)
                  (##u64vector-set! w (fx+ base +cell-off-flags+)
                                    (##fxior flags +flag-nvme-evicted+))
                  (epistemic-tlb-slab-probation-cnt-set!
                    slab (fxmax 0 (fx- (epistemic-tlb-slab-probation-cnt slab) 1)))
                  (epistemic-tlb-slab-graduated-cnt-set!
                    slab (fx+ (epistemic-tlb-slab-graduated-cnt slab) 1))
                  (epistemic-tlb-slab-nvme-evicted-set!
                    slab (fx+ (epistemic-tlb-slab-nvme-evicted slab) 1))
                  'graduated-evict-residual)
                'probation)))
           ((fx= st +tlb-state-graduated+)
            (let ((hits (fx+ (##u64vector-ref w (fx+ base +cell-off-hits+)) 1)))
              (##u64vector-set! w (fx+ base +cell-off-hits+) (mask-sixty-bit hits))
              'graduated))
           (else 'inactive)))))))

;; Semantic counterexample caught at FWHT distance `delta`:
;; monotonically shrink `trustRadius` to `min(cur, delta - 1)` (never widens!).
(def (epistemic-tlb-record-counterexample! (slab : epistemic-tlb-slab)
                                           (slot-idx : :fixnum)
                                           (delta : :fixnum)) => :fixnum
  (let* ((slot     (##fxand slot-idx (epistemic-tlb-slab-slot-mask slab)))
         (base     (epistemic-tlb-cell-base slab slot))
         (w        (epistemic-tlb-slab-words slab))
         (seq-cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot)))
    (%with-slot-seqlock-write! seq-cell
      (lambda ()
        (let* ((cur-r (##u64vector-ref w (fx+ base +cell-off-radius+)))
               (new-r (shrink-trust-radius cur-r delta)))
          (##u64vector-set! w (fx+ base +cell-off-radius+) new-r)
          (epistemic-tlb-slab-deopt-cnt-set!
            slab (fx+ (epistemic-tlb-slab-deopt-cnt slab) 1))
          new-r)))))

;; Revoke a slot safely: restores `%emmu-deopt-sentinel` (never `#f`!) so
;; concurrent power-of-two masked flat dispatch never dereferences null.
(def (epistemic-tlb-revoke-slot! (slab : epistemic-tlb-slab)
                                 (slot-idx : :fixnum))
  (let* ((slot     (##fxand slot-idx (epistemic-tlb-slab-slot-mask slab)))
         (base     (epistemic-tlb-cell-base slab slot))
         (w        (epistemic-tlb-slab-words slab))
         (seq-cell (vector-ref (epistemic-tlb-slab-seqlocks slab) slot))
         (disp     (epistemic-tlb-slab-dispatch-table slab)))
    (%with-slot-seqlock-write! seq-cell
      (lambda ()
        (let ((prev-st (##u64vector-ref w (fx+ base +cell-off-state+))))
          (##u64vector-set! w (fx+ base +cell-off-state+) +tlb-state-revoked+)
          (vector-set! disp slot %emmu-deopt-sentinel)
          (cond
           ((fx= prev-st +tlb-state-probation+)
            (epistemic-tlb-slab-probation-cnt-set!
              slab (fxmax 0 (fx- (epistemic-tlb-slab-probation-cnt slab) 1))))
           ((fx= prev-st +tlb-state-graduated+)
            (epistemic-tlb-slab-graduated-cnt-set!
              slab (fxmax 0 (fx- (epistemic-tlb-slab-graduated-cnt slab) 1)))))
          (epistemic-tlb-slab-invalidated-set!
            slab (fx+ (epistemic-tlb-slab-invalidated slab) 1)))))))

;; Surgical Bi-Temporal Causal-Cone Invalidation (Red-Blue R3):
;; Revokes ONLY active slots whose minimal `read-footprint-mask` overlaps
;; `dirty-write-mask`, keeping clean-cone entries intact!
;; Returns number of invalidated slots.
(def (epistemic-tlb-invalidate-cone! (slab : epistemic-tlb-slab)
                                     (dirty-write-mask : :fixnum)) => :fixnum
  (let ((cap (epistemic-tlb-slab-capacity-slots slab))
        (w   (epistemic-tlb-slab-words slab))
        (dm  (mask-sixty-bit dirty-write-mask)))
    (let lp ((i 0) (revoked 0))
      (if (fx>= i cap)
        revoked
        (let* ((base (epistemic-tlb-cell-base slab i))
               (st   (##u64vector-ref w (fx+ base +cell-off-state+)))
               (rm   (##u64vector-ref w (fx+ base +cell-off-footprint+))))
          (if (and (or (fx= st +tlb-state-probation+)
                       (fx= st +tlb-state-graduated+))
                   (not (footprint-disjoint? rm dm)))
            (begin
              (epistemic-tlb-revoke-slot! slab i)
              (lp (fx+ i 1) (fx+ revoked 1)))
            (lp (fx+ i 1) revoked)))))))

;; Lattice Subsumption GC (`EpistemicMmuShortCircuitTranslationSafety.lean` Thm 7):
;; Merges a list of narrow slot indices (`>= 2`) into a single general slot,
;; strictly reducing live TLB occupancy by `length(narrow-slots) - 1`.
(def (epistemic-tlb-subsumption-gc! (slab : epistemic-tlb-slab)
                                    (general-slot : :fixnum)
                                    (narrow-slots : :t)) => :fixnum
  (let ((gslot (##fxand general-slot (epistemic-tlb-slab-slot-mask slab))))
    (let lp ((rest narrow-slots) (reclaimed 0))
      (if (null? rest)
        (begin
          (epistemic-tlb-slab-subsumed-cnt-set!
            slab (fx+ (epistemic-tlb-slab-subsumed-cnt slab) reclaimed))
          reclaimed)
        (let ((s (##fxand (car rest) (epistemic-tlb-slab-slot-mask slab))))
          (if (fx= s gslot)
            (lp (cdr rest) reclaimed)
            (begin
              (epistemic-tlb-revoke-slot! slab s)
              (lp (cdr rest) (fx+ reclaimed 1)))))))))

;; Masked flat dispatch lookup: always returns a callable procedure (never `#f`).
(def (epistemic-tlb-dispatch-handler (slab : epistemic-tlb-slab)
                                     (slot-idx : :fixnum))
  (let ((idx (##fxand slot-idx (epistemic-tlb-slab-slot-mask slab))))
    (vector-ref (epistemic-tlb-slab-dispatch-table slab) idx)))

(def (epistemic-tlb-stats (slab : epistemic-tlb-slab))
  (list (cons 'capacity-slots (epistemic-tlb-slab-capacity-slots slab))
        (cons 'module-bytes   (epistemic-tlb-module-bytes slab))
        (cons 'within-quota?  (epistemic-tlb-within-quota? slab))
        (cons 'probation      (epistemic-tlb-slab-probation-cnt slab))
        (cons 'graduated      (epistemic-tlb-slab-graduated-cnt slab))
        (cons 'nvme-evicted   (epistemic-tlb-slab-nvme-evicted slab))
        (cons 'deopts         (epistemic-tlb-slab-deopt-cnt slab))
        (cons 'subsumed       (epistemic-tlb-slab-subsumed-cnt slab))
        (cons 'invalidated    (epistemic-tlb-slab-invalidated slab))
        (cons 'retries        (epistemic-tlb-slab-seqlock-retries slab))))

(.def (EpistemicTlbSlab. self [AlgorithmEngineBase.])
  feature-name: 'epistemic-tlb-slab
  implementation-name: 'pure-gambit-still-slab-five-lane-fwht-seqlock-tlb
  zero-ulp-exact?: #t
  make-slab: epistemic-tlb-slab-create
  pad-words: pad-words-for-cacheline
  cell-byte-addr: cell-aligned-byte-addr
  fwht-distance: fwht-hamming-distance
  dual-anchor-pass?: tlb-dual-anchor-pass?
  shrink-radius: shrink-trust-radius
  record-observation!: epistemic-tlb-record-observation!
  install!: epistemic-tlb-install!
  probe-slot: epistemic-tlb-probe-slot
  record-hit!: epistemic-tlb-record-hit!
  record-counterexample!: epistemic-tlb-record-counterexample!
  revoke-slot!: epistemic-tlb-revoke-slot!
  invalidate-cone!: epistemic-tlb-invalidate-cone!
  subsumption-gc!: epistemic-tlb-subsumption-gc!
  dispatch-handler: epistemic-tlb-dispatch-handler
  stats: epistemic-tlb-stats)
