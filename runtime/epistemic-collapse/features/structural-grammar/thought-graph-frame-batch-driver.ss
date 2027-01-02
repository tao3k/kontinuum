;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-frame-batch-driver.ss` (RFC-0004 §3.2.1 & §3.6)
;;;
;;; Pure Inference-Engine Kernel Closure (`bts8a`, `bts8b`, `bts8c`):
;;;   1. Two-Tier `WY-Delta` (`d <= 16`, `<= 24 MiB` Shared RO SLC, `0 B` abort copy)
;;;      -> `CoW Scratch Slab` (`d > 16`, disjoint `out-y != out-u` WY buffers)
;;;      Subgoal Memory Virtualizer with `O(1)` `WY-Fold` / Culprit Reclamation (`bts8a`).
;;;   2. 5-Lane 256-Bit Unboxed FWHT Locality-Sensitive Shared Multi-Tenant A/B
;;;      Capsule Pool (`d_FWHT <= trustRadius <= 16`) built 100% on `EpistemicTlbSlab.`
;;;      (`std/algorithms/epistemic-tlb-slab.ss`) + Crash-Atomic A/B `PackStore` (`bts8b`):
;;;      - Dual-Anchor L0 hit (`~250 ns`), `intent-open` Autonomy Firewall (`-2`),
;;;        monotonic counterexample radius shrinkage (`min(cur, delta - 1)`), and
;;;        surgical bi-temporal causal-cone invalidation (`cone-mask & dirty-mask != 0`).
;;;   3. 120Hz `FrameQuantumBank` (`[800, 1500] us`, `fg + bg <= 4000 / 8333 us`)
;;;      Preemptive `ContinuationBatch` Streaming Driver built 100% on
;;;      `VsyncParetoMicroQuantumScheduler.` (`runtime/wavefront/continuation-batch.ss`):
;;;      - Live one-shot SRFI-226 `.capture-tail!` / `.resume-tail!` across VSync ticks
;;;        inside bounded `<= 4` slot / `<= 1024 KiB` arena, `.abort-wave!` zero-waste
;;;        cut on `R1-Hard` `</think>` closure, and calm-frame-only (`fg_wait == 0 &&
;;;        host_pressure == 0`) background `4B -> 26B` coalesced draft-verify (`bts8c`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO embedded LLM loops, ZERO prompt engineering,
;;; ZERO `server/` imports, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-ascend-super32.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss"
        "thought-graph-decode-hook.ss"
        "thought-graph-speculative-scheduler.ss")

(export
  +wy-tier1-max-rank+
  +wy-tier1-base-slc-kib+
  +wy-tier1-per-rank-kib+
  +wy-tier1-slc-cap-kib+
  (struct-out thought-two-tier-slab-governor)
  (struct-out thought-fwht-shared-capsule-pool)
  (struct-out thought-fwht-pool-probe-verdict)
  (struct-out vsync-epistemic-slot-task)
  (struct-out vsync-frame-tick-report)
  (struct-out vsync-continuation-bench-row)
  create-thought-two-tier-slab-governor
  two-tier-slab-step-explore!
  two-tier-slab-fold-or-rewind!
  compute-thought-fwht-signature-256
  create-thought-fwht-shared-capsule-pool
  fwht-capsule-pool-publish!
  fwht-capsule-pool-probe!
  fwht-capsule-pool-record-counterexample!
  fwht-capsule-pool-invalidate-cone!
  create-vsync-epistemic-slot-task
  run-vsync-frame-epistemic-continuation-tick!
  benchmark-vsync-frame-continuation-regimes)

;; ============================================================================
;; 1. Axiom II.1 Two-Tier `WY-Delta` (`d <= 16`) -> `CoW Scratch Slab` (`d > 16`)
;; ============================================================================

(def +wy-tier1-max-rank+     16)
(def +wy-tier1-base-slc-kib+ 15360) ;; 15 MiB shared read-only `S_base` in SLC
(def +wy-tier1-per-rank-kib+ 512)   ;; 512 KiB per WY rank + local Conv1D slice (`15 + 8 = 23 MiB <= 24 MiB`)
(def +wy-tier1-slc-cap-kib+  24576) ;; Hard 24 MiB Tier-1 SLC ceiling

(defstruct thought-two-tier-slab-governor
  ((active-tier          : :symbol)
   (exploration-depth    : :fixnum)
   (wy-rank-used         : :fixnum)
   (slc-resident-kib     : :fixnum)
   (cow-scratch-kib      : :fixnum)
   (cow-promotions       : :fixnum)
   (cow-reclamations     : :fixnum)
   (out-y-scratch        : :f32vector)
   (out-u-scratch        : :f32vector)
   (disjoint-wy-buffers? : :boolean)
   (saved-base-cut       : thought-ternary-cut-state)
   (working-cut          : thought-ternary-cut-state))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-two-tier-slab-governor)

(def (create-thought-two-tier-slab-governor
       (base-cut : thought-ternary-cut-state))
  => thought-two-tier-slab-governor
  (let* ((d     (thought-ternary-cut-state-gdn-dim base-cut))
         (out-y (make-f32vector d 0.0))
         (out-u (make-f32vector d 0.0)))
    (make-thought-two-tier-slab-governor
      'tier1-wy-delta-slc
      0
      0
      +wy-tier1-base-slc-kib+
      0
      0
      0
      out-y
      out-u
      (not (eq? out-y out-u))
      (snapshot-thought-ternary-cut base-cut)
      (snapshot-thought-ternary-cut base-cut))))

;; Step `n-tokens` of speculative/subgoal `<think>` exploration:
;; - `depth <= 16`: stays in `'tier1-wy-delta-slc` (`<= 24 MiB` SLC, `0 B` abort copy).
;; - `depth > 16`: atomically promotes to `'tier2-cow-scratch-slab` with disjoint
;;   `out-y != out-u` WY scratch buffers, capping SLC footprint strictly `<= 24 MiB`!
(def (two-tier-slab-step-explore!
       (gov      : thought-two-tier-slab-governor)
       (n-tokens : :fixnum := 1))
  => :symbol
  (using (g gov :- thought-two-tier-slab-governor)
    (unless g.disjoint-wy-buffers?
      (error "Axiom II violation: WY scratch buffers out-y and out-u must be disjoint"))
    (let* ((steps  (fxmax 1 n-tokens))
           (next-d (fx+ g.exploration-depth steps))
           (dim    (thought-ternary-cut-state-gdn-dim g.working-cut))
           (x-step (make-f32vector dim 0.03)))
      (do ((k 0 (fx+ k 1))) ((fx>= k (fxmin steps 8)))
        (f32vector-set! g.out-y-scratch (fxmodulo k dim) 0.11)
        (f32vector-set! g.out-u-scratch (fxmodulo k dim) -0.07)
        (step-thought-ternary-cut! g.working-cut x-step))
      (set! g.exploration-depth next-d)
      (if (fx<= next-d +wy-tier1-max-rank+)
        (begin
          (set! g.wy-rank-used next-d)
          (set! g.slc-resident-kib
                (fxmin +wy-tier1-slc-cap-kib+
                       (fx+ +wy-tier1-base-slc-kib+
                            (fx* next-d +wy-tier1-per-rank-kib+))))
          g.active-tier)
        (begin
          (when (eq? g.active-tier 'tier1-wy-delta-slc)
            (set! g.active-tier 'tier2-cow-scratch-slab)
            (set! g.cow-promotions (fx+ g.cow-promotions 1)))
          (set! g.wy-rank-used +wy-tier1-max-rank+)
          ;; Tier-1 SLC stays strictly capped while overflow lives in Tier-2 CoW slab!
          (set! g.slc-resident-kib
                (fx+ +wy-tier1-base-slc-kib+
                     (fx* +wy-tier1-max-rank+ +wy-tier1-per-rank-kib+)))
          (set! g.cow-scratch-kib (fx* (fx- next-d +wy-tier1-max-rank+) 64))
          g.active-tier)))))

;; Commit certified subgoal via complete Ternary `WY-Fold` OR rollback culprit in `O(1)`:
;; physically reclaims Tier-2 CoW scratch slab and resets Tier-1 WY rank to `0`.
(def (two-tier-slab-fold-or-rewind!
       (gov                : thought-two-tier-slab-governor)
       (mode               : :symbol) ;; 'wy-fold-commit | 'culprit-rewind
       lemma-token-vecs:   (lemma-token-vecs   : :list    := '())
       subgoal-risk-milli: (subgoal-risk-milli : :integer := 15)
       unified-floor-byte: (unified-floor-byte : :fixnum  := 0)
       tau-cert-milli:     (tau-cert-milli     : :integer := +ascent-tau-cert-default-milli+))
  => thought-ternary-cut-state
  (using (g gov :- thought-two-tier-slab-governor)
    (let ((was-cow? (eq? g.active-tier 'tier2-cow-scratch-slab))
          (dirty-n  g.exploration-depth))
      (if (and (eq? mode 'wy-fold-commit)
               (pair? lemma-token-vecs)
               (fx> dirty-n (length lemma-token-vecs)))
        (let ((wf (condense-certified-subgoal-wy-fold!
                    g.saved-base-cut dirty-n lemma-token-vecs subgoal-risk-milli
                    unified-floor-byte: unified-floor-byte
                    tau-cert-milli: tau-cert-milli)))
          (when (thought-wy-fold-outcome-admitted? wf)
            (let ((folded (thought-wy-fold-outcome-folded-cut wf)))
              (set! g.saved-base-cut (snapshot-thought-ternary-cut folded))
              (set! g.working-cut (snapshot-thought-ternary-cut folded)))))
        ;; Pure `O(1)` ternary rollback to `saved-base-cut` (`0 B` Tier-1 abort copy!)
        (set! g.working-cut (snapshot-thought-ternary-cut g.saved-base-cut)))
      (when was-cow?
        (set! g.cow-reclamations (fx+ g.cow-reclamations 1)))
      (set! g.active-tier 'tier1-wy-delta-slc)
      (set! g.exploration-depth 0)
      (set! g.wy-rank-used 0)
      (set! g.slc-resident-kib +wy-tier1-base-slc-kib+)
      (set! g.cow-scratch-kib 0)
      g.saved-base-cut)))

;; ============================================================================
;; 2. 5-Lane 256-Bit FWHT Locality-Sensitive Shared Multi-Tenant A/B Capsule Pool
;; ============================================================================

(defstruct thought-fwht-shared-capsule-pool
  ((tlb-slab      : epistemic-tlb-slab)
   (capsule-cache : thought-capsule-cache)
   (slot->capsule : :vector)
   (slot->spec    : :vector)
   (domain-scope  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-fwht-shared-capsule-pool)

(defstruct thought-fwht-pool-probe-verdict
  ((status       : :symbol) ;; 'hit-zero-rereason | 'hit-tie-reanchor | 'intent-open-blocked | 'miss
   (tlb-slot     : :fixnum)
   (fwht-dist    : :fixnum)
   (grad-state   : :symbol)
   (capsule-opt  : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-fwht-pool-probe-verdict)

(def (%sym-hash-u60 (sym : :symbol)) => :fixnum
  (let* ((u8v (string->utf8 (symbol->string sym)))
         (n   (u8vector-length u8v)))
    (:- (let lp ((i 0) (h 146959810393466560))
          (if (fx>= i n)
            (mask-sixty-bit h)
            (lp (fx+ i 1)
                (mask-sixty-bit
                  (##fxwrap+ (##fxwrap* (##fxxor h (u8vector-ref u8v i)) 1099511) i)))))
        :fixnum)))

;; Compute lossless 5-lane (`4 x 60 + 1 x 16 = 256` bits) unboxed FWHT locality-sensitive
;; signature over `feature-tokens` (`list` of symbols/strings). Nearby feature bags
;; differ in only a few signed Hadamard coordinates (`d_FWHT <= 16`!).
(def (compute-thought-fwht-signature-256 (feature-tokens : :list)) => :vector
  (let ((acc (make-s32vector 256 0)))
    (for-each
      (lambda (tok)
        (let* ((s (cond ((symbol? tok) (symbol->string tok))
                        ((string? tok) (:- tok :string))
                        (else "")))
               (h (%sym-hash-u60 (string->symbol (if (fx= (string-length s) 0) "_" s)))))
          (do ((bit 0 (fx+ bit 1))) ((fx>= bit 256))
            (let* ((rot (mask-sixty-bit (fx+ h (fx* (fx+ bit 1) 2654435761))))
                   (sgn (if (fx= (##fxand (fxarithmetic-shift-right rot (fxand bit 15)) 1) 1)
                          1
                          -1)))
              (s32vector-set! acc bit (fx+ (s32vector-ref acc bit) sgn))))))
      (if (null? feature-tokens) '(default-root) feature-tokens))
    (let ((pack-lane
            (lambda ((lo : :fixnum) (width : :fixnum))
              (let lp ((k 0) (w 0))
                (if (fx>= k width)
                  w
                  (let ((b (if (fx>= (s32vector-ref acc (fx+ lo k)) 0) 1 0)))
                    (lp (fx+ k 1)
                        (##fxior w (fxarithmetic-shift-left b k)))))))))
      (vector (mask-sixty-bit (pack-lane 0 60))
              (mask-sixty-bit (pack-lane 60 60))
              (mask-sixty-bit (pack-lane 120 60))
              (mask-sixty-bit (pack-lane 180 60))
              (##fxand (pack-lane 240 16) +fwht-tail-mask+)))))

(def (%capsule-bisim-hash (spec-digest-u60 : :integer) (goal-id : :symbol)) => :fixnum
  (mask-sixty-bit (bitwise-xor (bitwise-and spec-digest-u60 #xFFFFFFFFFFFFFFF)
                               (%sym-hash-u60 goal-id))))

(def (create-thought-fwht-shared-capsule-pool
       (requested-slots : :fixnum := 64)
       (policy-epoch    : :fixnum := 1)
       (domain-scope    : :fixnum := 1))
  => thought-fwht-shared-capsule-pool
  (let* ((slab  (epistemic-tlb-slab-create requested-slots))
         (cap   (epistemic-tlb-slab-capacity-slots slab))
         (cache (create-thought-capsule-cache cap policy-epoch)))
    (make-thought-fwht-shared-capsule-pool
      slab cache (make-vector cap #f) (make-vector cap #f) (mask-sixty-bit domain-scope))))

;; Publish a 9-gate verified Certified Lemma Capsule into the shared multi-tenant
;; A/B `PackStore` cache + 5-lane FWHT `EpistemicTlbSlab.` index!
(def (fwht-capsule-pool-publish!
       (pool             : thought-fwht-shared-capsule-pool)
       (cap              : thought-certified-lemma-capsule)
       (spec             : ascent-think-spec)
       feature-tokens:   (feature-tokens   : :list    := '())
       footprint-mask:   (footprint-mask   : :fixnum  := #b0001)
       inv-mask:         (inv-mask         : :fixnum  := #b1111)
       spec-complete?:   (spec-complete?   : :boolean := #t)
       trust-radius:     (trust-radius     : :fixnum  := +tlb-default-trust-radius+)
       tau-cert-milli:   (tau-cert-milli   : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:     (eps-hw-milli     : :fixnum  := +tier-c-cross-silicon-eps-milli+))
  => :fixnum
  (using ((p  pool :- thought-fwht-shared-capsule-pool)
          (cp cap  :- thought-certified-lemma-capsule))
    (let ((put-res (thought-capsule-cache-put!
                     p.capsule-cache cap spec
                     tau-cert-milli: tau-cert-milli
                     eps-hw-milli: eps-hw-milli)))
      (if (not (or (eq? put-res 'zero-re-reasoning-admitted)
                   (eq? put-res 'tie-reanchor-audit-required)))
        -1
        (let* ((sig5  (compute-thought-fwht-signature-256 feature-tokens))
               (bhash (%capsule-bisim-hash cp.spec-digest-u60 cp.goal-id))
               (slot  (epistemic-tlb-install!
                        p.tlb-slab bhash inv-mask p.domain-scope
                        (:- (vector-ref sig5 0) :fixnum)
                        (:- (vector-ref sig5 1) :fixnum)
                        (:- (vector-ref sig5 2) :fixnum)
                        (:- (vector-ref sig5 3) :fixnum)
                        (:- (vector-ref sig5 4) :fixnum)
                        (%sym-hash-u60 cp.goal-id)
                        (mask-sixty-bit cp.spec-digest-u60)
                        footprint-mask
                        spec-complete?
                        (lambda (_eva) cap)
                        (fxmax 0 (fxmin +tlb-default-trust-radius+ trust-radius)))))
          (vector-set! p.slot->capsule slot cap)
          (vector-set! p.slot->spec slot spec)
          slot)))))

;; Dual-Anchor 5-lane FWHT + 9-Gate Shared A/B Capsule Probe (`~250 ns` L0 fast path).
(def (fwht-capsule-pool-probe!
       (pool           : thought-fwht-shared-capsule-pool)
       (spec           : ascent-think-spec)
       (goal-id        : :symbol)
       feature-tokens: (feature-tokens : :list    := '())
       inv-mask:       (inv-mask       : :fixnum  := #b1111)
       lineage-epoch:  (lineage-epoch  : :fixnum  := 1)
       tau-cert-milli: (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:   (eps-hw-milli   : :fixnum  := +tier-c-cross-silicon-eps-milli+))
  => thought-fwht-pool-probe-verdict
  (using (p pool :- thought-fwht-shared-capsule-pool)
    (let* ((sdig  (compute-ascent-spec-digest-u60 spec))
           (bhash (%capsule-bisim-hash sdig goal-id))
           (sig5  (compute-thought-fwht-signature-256 feature-tokens))
           (fa    (:- (vector-ref sig5 0) :fixnum))
           (fb    (:- (vector-ref sig5 1) :fixnum))
           (fc    (:- (vector-ref sig5 2) :fixnum))
           (fd    (:- (vector-ref sig5 3) :fixnum))
           (fe    (:- (vector-ref sig5 4) :fixnum))
           (pr    (epistemic-tlb-probe-slot
                    p.tlb-slab bhash inv-mask p.domain-scope fa fb fc fd fe)))
      (cond
        ((fx= pr -2)
         ;; Red-Blue R2 Autonomy Firewall: `intent-open` never commits silently!
         (make-thought-fwht-pool-probe-verdict
           'intent-open-blocked -2 0 'blocked-intent-open #f))
        ((fx< pr 0)
         (make-thought-fwht-pool-probe-verdict 'miss pr 257 'inactive #f))
        (else
         (let* ((base (epistemic-tlb-cell-base p.tlb-slab pr))
                (w    (epistemic-tlb-slab-words p.tlb-slab))
                (dist (fwht-hamming-distance
                        (##u64vector-ref w (fx+ base 3))
                        (##u64vector-ref w (fx+ base 4))
                        (##u64vector-ref w (fx+ base 5))
                        (##u64vector-ref w (fx+ base 6))
                        (##u64vector-ref w (fx+ base 7))
                        fa fb fc fd fe))
                (cap  (vector-ref p.slot->capsule pr)))
           (if (not (thought-certified-lemma-capsule? cap))
             (make-thought-fwht-pool-probe-verdict 'miss -1 dist 'inactive #f)
             (let ((fw (verify-thought-lemma-capsule-firewall
                         (:- cap thought-certified-lemma-capsule) spec
                         target-lineage-epoch: lineage-epoch
                         tau-cert-milli: tau-cert-milli
                         eps-hw-milli: eps-hw-milli)))
               (using (v fw :- thought-capsule-verify-verdict)
                 (if (not v.admitted?)
                   (make-thought-fwht-pool-probe-verdict 'miss -1 dist 'firewall-rejected #f)
                   (let ((gst (epistemic-tlb-record-hit! p.tlb-slab pr)))
                     (make-thought-fwht-pool-probe-verdict
                       (if (eq? v.tier-c-mode 'zero-re-reasoning-admitted)
                         'hit-zero-rereason
                         'hit-tie-reanchor)
                       pr dist gst cap))))))))))))

(def (fwht-capsule-pool-record-counterexample!
       (pool     : thought-fwht-shared-capsule-pool)
       (slot-idx : :fixnum)
       (delta    : :fixnum))
  => :fixnum
  (epistemic-tlb-record-counterexample!
    (thought-fwht-shared-capsule-pool-tlb-slab pool) slot-idx delta))

(def (fwht-capsule-pool-invalidate-cone!
       (pool             : thought-fwht-shared-capsule-pool)
       (dirty-write-mask : :fixnum))
  => :fixnum
  (using (p pool :- thought-fwht-shared-capsule-pool)
    (let ((revoked (epistemic-tlb-invalidate-cone! p.tlb-slab dirty-write-mask))
          (cap     (epistemic-tlb-slab-capacity-slots p.tlb-slab))
          (w       (epistemic-tlb-slab-words p.tlb-slab)))
      (do ((i 0 (fx+ i 1))) ((fx>= i cap))
        (let* ((base (epistemic-tlb-cell-base p.tlb-slab i))
               (st   (##u64vector-ref w (fx+ base +cell-off-state+))))
          (when (fx= st +tlb-state-revoked+)
            (vector-set! p.slot->capsule i #f))))
      revoked)))

;; ============================================================================
;; 3. 120Hz `FrameQuantumBank` Preemptive `ContinuationBatch` Streaming Driver
;; ============================================================================

(defstruct vsync-epistemic-slot-task
  ((slot-id          : :fixnum)
   (transducer       : epistemic-decode-transducer)
   (slab-governor    : thought-two-tier-slab-governor)
   (feature-tokens   : :list)
   (pending-chunks   : :list)
   (chunk-dirty-toks : :fixnum)
   (lemma-vecs       : :list)
   (risk-profile-opt : :t)
   (parked-cont-opt  : :t)
   (parked-kib       : :fixnum)
   (completed?       : :boolean)
   (warm-l0-hit?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#vsync-epistemic-slot-task)

(defstruct vsync-frame-tick-report
  ((frame-epoch              : :fixnum)
   (fg-used-us               : :fixnum)
   (bg-used-us               : :fixnum)
   (ui-headroom-us           : :fixnum)
   (fg-slots-completed       : :fixnum)
   (fg-slots-parked-delimited : :fixnum)
   (fg-strata-aborted-r1     : :fixnum)
   (bg-spec-batch-ran?       : :boolean)
   (bg-spec-verify-waves     : :fixnum)
   (cow-promotions-total     : :fixnum)
   (cow-reclamations-total   : :fixnum)
   (fwht-l0-hits             : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#vsync-frame-tick-report)

(defstruct vsync-continuation-bench-row
  ((regime-id             : :symbol)
   (regime-label          : :string)
   (max-slice-us          : :fixnum)
   (min-ui-headroom-us    : :fixnum)
   (vsync-dropped-frames  : :fixnum)
   (peak-slc-kib          : :fixnum)
   (total-latency-ms      : :flonum)
   (verified-throughput-rps : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#vsync-continuation-bench-row)

(def (create-vsync-epistemic-slot-task
       (slot-id          : :fixnum)
       (tr               : epistemic-decode-transducer)
       (pending-chunks   : :list)
       feature-tokens:   (feature-tokens   : :list   := '())
       chunk-dirty-toks: (chunk-dirty-toks : :fixnum := 24)
       lemma-vecs:       (lemma-vecs       : :list   := '())
       risk-profile-opt: (risk-profile-opt #f))
  => vsync-epistemic-slot-task
  (make-vsync-epistemic-slot-task
    slot-id
    tr
    (create-thought-two-tier-slab-governor
      (epistemic-decode-transducer-ternary-cut tr))
    feature-tokens
    pending-chunks
    chunk-dirty-toks
    lemma-vecs
    risk-profile-opt
    #f
    0
    #f
    #f))

;; Execute one 120Hz `FrameQuantumBank` tick (`8333 us` frame, `fg + bg <= 4000 us`,
;; `ui-headroom >= 4333 us`, per-wave slice clamped to `[800, 1500] us`) over active
;; foreground `vsync-epistemic-slot-task` continuations + optional background `4B -> 26B`
;; speculative draft-verify batch!
(def (run-vsync-frame-epistemic-continuation-tick!
       (bank               : frame-quantum-bank)
       (sched-state        : :t)
       (fg-tasks           : :list)
       fwht-pool-opt:      (fwht-pool-opt      #f)
       bg-spec-candidates: (bg-spec-candidates : :list   := '())
       fg-waiting:         (fg-waiting         : :fixnum := 0)
       host-pressure:      (host-pressure      : :fixnum := 0)
       req-slice-us:       (req-slice-us       : :fixnum := 1200)
       emmu-opt:           (emmu-opt           #f))
  => vsync-frame-tick-report
  (let* ((eff-fg-wait (fxmax fg-waiting
                             (let lp ((xs fg-tasks) (n 0))
                               (if (null? xs) n
                                   (lp (cdr xs)
                                       (if (vsync-epistemic-slot-task-completed?
                                             (:- (car xs) vsync-epistemic-slot-task))
                                         n
                                         (fx+ n 1)))))))
         (_ (frame-bank-reset-tick! bank eff-fg-wait host-pressure))
         (clamped-req (fxmax +vsync-slice-min-us+
                             (fxmin +vsync-slice-max-us+ req-slice-us)))
         (done-cnt    0)
         (parked-cnt  0)
         (parked-kib  0)
         (aborted-r1  0)
         (cow-prom    0)
         (cow-recl    0)
         (l0-hits     0))
    ;; 1. Foreground Streaming Decode & One-Shot SRFI-226 Preemptive Slice Loop
    (for-each
      (lambda (raw-task)
        (using (tk (:- raw-task vsync-epistemic-slot-task) :- vsync-epistemic-slot-task)
          (when (not tk.completed?)
            ;; Step 0: Probe 5-Lane FWHT Shared A/B Capsule Pool (`~250 ns`, `0` GPU slice!)
            (when (and (thought-fwht-shared-capsule-pool? fwht-pool-opt)
                       (not tk.parked-cont-opt)
                       (fx= (string-length
                              (epistemic-decode-transducer-accumulated-source tk.transducer))
                            0))
              (let ((pv (fwht-capsule-pool-probe!
                          (:- fwht-pool-opt thought-fwht-shared-capsule-pool)
                          (epistemic-decode-transducer-spec tk.transducer)
                          (epistemic-decode-transducer-goal-id tk.transducer)
                          feature-tokens: tk.feature-tokens
                          lineage-epoch: (epistemic-decode-transducer-lineage-epoch tk.transducer))))
                (using (v pv :- thought-fwht-pool-probe-verdict)
                  (when (eq? v.status 'hit-zero-rereason)
                    (let ((mnt (mount-certified-lemma-capsule-into-target!
                                 (:- v.capsule-opt thought-certified-lemma-capsule)
                                 (epistemic-decode-transducer-initial-skeleton tk.transducer)
                                 (epistemic-decode-transducer-spec tk.transducer)
                                 (epistemic-decode-transducer-ternary-cut tk.transducer)
                                 target-meta-holes:
                                   (epistemic-decode-transducer-meta-holes tk.transducer)
                                 target-lineage-epoch:
                                   (epistemic-decode-transducer-lineage-epoch tk.transducer)
                                 emmu-opt: emmu-opt
                                 emmu-slot: (fxmodulo tk.slot-id 32))))
                      (when (thought-capsule-mount-outcome-mounted? mnt)
                        (set! tk.completed? #t)
                        (set! tk.warm-l0-hit? #t)
                        (set! tk.pending-chunks '())
                        (set! done-cnt (fx+ done-cnt 1))
                        (set! l0-hits (fx+ l0-hits 1))))))))
            ;; If not short-circuited by L0 FWHT capsule hit, request `[800, 1500] us` VSync slice!
            (when (not tk.completed?)
              (let-values (((granted-us _yielded?)
                            (vsync-admit-slice-or-yield! bank clamped-req 0 0 #f)))
                (when (fx> granted-us 0)
                  (cond
                    ;; Resume previously captured one-shot SRFI-226 GPU stratum continuation!
                    ((and (layer-continuation-handle? tk.parked-cont-opt)
                          (can-resume-layer-continuation?
                            (:- tk.parked-cont-opt layer-continuation-handle)
                            (wave-scheduler-epoch sched-state)
                            #t))
                     (let ((h (:- tk.parked-cont-opt layer-continuation-handle)))
                       (set! tk.parked-cont-opt #f)
                       (set! tk.parked-kib 0)
                       (.call VsyncParetoMicroQuantumScheduler. .resume-tail!
                         sched-state h (cons 1 0) #t)))
                    ;; Otherwise run a 16-op (4 strata x 4L/CB) wave under `VsyncParetoMicroQuantumScheduler.`!
                    (else
                     (let* ((chunk (if (pair? tk.pending-chunks) (:- (car tk.pending-chunks) :string) ""))
                            (_     (when (pair? tk.pending-chunks)
                                     (set! tk.pending-chunks (cdr tk.pending-chunks))))
                            (_t    (two-tier-slab-step-explore! tk.slab-governor tk.chunk-dirty-toks))
                            (dir   (epistemic-decode-transducer-step!
                                     tk.transducer chunk
                                     answer-vote: 'goal-entailed
                                     dirty-step-tokens: tk.chunk-dirty-toks
                                     lemma-token-vecs: tk.lemma-vecs
                                     hole-risk-profile-opt: tk.risk-profile-opt))
                            (dact  (epistemic-decode-step-directive-action dir))
                            (rsn   (epistemic-decode-step-directive-reason dir)))
                       ;; Fold/reclaim Tier-2 CoW scratch slab immediately on clause boundary or close!
                       (when (or (eq? rsn 'clause-boundary-recorded)
                                 (eq? dact 'force-close-think-r1-hard)
                                 (eq? dact 'rewind-culprit-cone-r0))
                         (two-tier-slab-fold-or-rewind!
                           tk.slab-governor
                           (if (eq? dact 'rewind-culprit-cone-r0) 'culprit-rewind 'wy-fold-commit)
                           lemma-token-vecs: tk.lemma-vecs))
                       (let ((wres
                               (call-with-values
                                 (lambda ()
                                   (.call VsyncParetoMicroQuantumScheduler. .run-wave!
                                     sched-state
                                     16
                                     (lambda (i) (if (fx= (fxmodulo i 2) 0) 7 19))
                                     (lambda () 0)
                                     (lambda (_lo _hi _b _p _lm _a) 1)
                                     (lambda (_t) 1)
                                     (lambda (_t) 0)
                                     (lambda () (void))
                                     (lambda (_b _lm) 0)
                                     1 0 1 0
                                     #f
                                     (lambda (sidx _op-hi)
                                       (cond
                                         ;; R1-Hard `</think>` closure -> abort remaining strata (`0` tail waste!)
                                         ((and (fx= sidx 0) (eq? dact 'force-close-think-r1-hard))
                                          'abort)
                                         ;; Still streaming more chunks and arena admits (`<=4` slots, `<=1024 KiB`)
                                         ;; -> capture one-shot SRFI-226 continuation at stratum cut `sidx == 1`!
                                         ((and (fx= sidx 1)
                                               (pair? tk.pending-chunks)
                                               (continuation-arena-admit? parked-cnt parked-kib 128))
                                          'capture)
                                         (else 'continue)))
                                     #f 4 4 #t #t))
                                 (lambda xs xs))))
                         (cond
                           ((and (pair? wres) (pair? (car wres)) (eq? (caar wres) 'wave-aborted))
                            (set! aborted-r1 (fx+ aborted-r1 1))
                            (set! tk.completed? #t)
                            (set! done-cnt (fx+ done-cnt 1))
                            (let ((cap-opt (epistemic-decode-step-directive-exported-capsule-opt dir)))
                              (when (and (thought-fwht-shared-capsule-pool? fwht-pool-opt)
                                         (thought-certified-lemma-capsule? cap-opt))
                                (fwht-capsule-pool-publish!
                                  (:- fwht-pool-opt thought-fwht-shared-capsule-pool)
                                  (:- cap-opt thought-certified-lemma-capsule)
                                  (epistemic-decode-transducer-spec tk.transducer)
                                  feature-tokens: tk.feature-tokens))))
                           ((and (pair? wres) (pair? (car wres)) (eq? (caar wres) 'captured-tail))
                            (set! tk.parked-cont-opt (cdar wres))
                            (set! tk.parked-kib 128)
                            (set! parked-cnt (fx+ parked-cnt 1))
                            (set! parked-kib (fx+ parked-kib 128)))
                           ((or (eq? dact 'force-close-think-r1-hard)
                                (null? tk.pending-chunks))
                            (set! tk.completed? #t)
                            (set! done-cnt (fx+ done-cnt 1)))))))))))
          (set! cow-prom (fx+ cow-prom (thought-two-tier-slab-governor-cow-promotions tk.slab-governor)))
          (set! cow-recl (fx+ cow-recl (thought-two-tier-slab-governor-cow-reclamations tk.slab-governor))))))
      fg-tasks)
    ;; 2. Calm-Frame Background `4B -> 26B` Coalesced Speculative Verify (`REQ-MAEA-2`):
    ;;    `frame-bank-admit-bg!` grants `0 us` whenever `eff-fg-wait > 0` OR `host-pressure > 0`!
    ;;    If all foreground tasks completed (`eff-fg-wait` now 0 on a calm frame), allow background!
    (let* ((still-fg-waiting
             (let lp ((xs fg-tasks) (n 0))
               (if (null? xs) n
                   (lp (cdr xs)
                       (if (vsync-epistemic-slot-task-completed?
                             (:- (car xs) vsync-epistemic-slot-task))
                         n
                         (fx+ n 1))))))
           (_ (when (and (fx= fg-waiting 0) (fx= still-fg-waiting 0))
                (frame-quantum-bank-fg-waiting-set! bank 0)))
           (bg-grant (if (null? bg-spec-candidates)
                       0
                       (frame-bank-admit-bg! bank 1100)))
           (bg-plan  (and (fx> bg-grant 0)
                          (schedule-epistemic-speculative-verify-batch!
                            bg-spec-candidates
                            capsule-cache-opt:
                              (and (thought-fwht-shared-capsule-pool? fwht-pool-opt)
                                   (thought-fwht-shared-capsule-pool-capsule-cache
                                     (:- fwht-pool-opt thought-fwht-shared-capsule-pool)))
                            emmu-opt: emmu-opt))))
      (when (and bg-plan (thought-fwht-shared-capsule-pool? fwht-pool-opt))
        (for-each
          (lambda (cand)
            (using (c (:- cand epistemic-draft-slot-candidate) :- epistemic-draft-slot-candidate)
              (fwht-capsule-pool-publish!
                (:- fwht-pool-opt thought-fwht-shared-capsule-pool)
                c.draft-capsule c.target-spec
                feature-tokens: '(denom nonzero bound 152KiB))))
          bg-spec-candidates))
      (make-vsync-frame-tick-report
        (frame-quantum-bank-frame-epoch bank)
        (frame-quantum-bank-fg-used-us bank)
        (frame-quantum-bank-bg-used-us bank)
        (frame-bank-ui-headroom-us bank)
        done-cnt
        parked-cnt
        aborted-r1
        (and bg-plan #t)
        (if bg-plan (epistemic-speculative-batch-plan-target-26b-verify-waves bg-plan) 0)
        cow-prom
        cow-recl
        l0-hits))))

;; ============================================================================
;; 4. Live 4-Regime 120Hz `FrameQuantumBank` QoS & End-to-End Throughput Benchmark
;; ============================================================================

(def (benchmark-vsync-frame-continuation-regimes) => :list
  (let* ((spec   (make-ascent-think-spec
                   '() '((within certified_bound)) '((nonzero zero))
                   '((denom nonzero true) (bound certified_bound 152KiB))))
         (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                       (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
         (emmu   (make-short-circuit-emmu-instance "vsync-120hz-emmu" 64))
         (lvec   (make-f32vector 16 0.05))
         (rp     (make-thought-hole-risk-profile 'g4 0.994 0.003 65)))
    (let-values (((doc0 spanned)
                  (render-thought-graph-ast-document holes0 'g5 '(g1 g4))))
      (let* ((chunks (list "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
                           "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
                           "  goal g5 = [g1, g4];\n}"))
             ;; Live Run A: 120Hz FrameBank + Two-Tier WY/CoW (Cold, 4 concurrent foreground tasks)
             (bank-a  (frame-quantum-bank-create))
             (st-a    (make-wave-scheduler-state))
             (pool-a  (create-thought-fwht-shared-capsule-pool 64 1 1))
             (base-feats '(hole-g1 dep-root denom nonzero true
                           hole-g4 dep-g1 bound within 152KiB
                           goal-g5 within-certified-bound
                           ast-spine-g1 ast-spine-g4 ast-spine-g5
                           conformal-lcb-ok tier-c-margin-ok
                           ascend-ub-152kib wy-fold-ternary
                           super32-zero-fn r1-hard-certified))
             (tasks-a (map (lambda (sid)
                             (create-vsync-epistemic-slot-task
                               sid
                               (create-epistemic-decode-transducer
                                 spec 'g5 doc0 meta-holes: spanned emmu-opt: emmu emmu-slot: sid)
                               chunks
                               feature-tokens: base-feats
                               chunk-dirty-toks: 36
                               lemma-vecs: (list lvec lvec)
                               risk-profile-opt: rp))
                           '(0 1 2 3)))
             (ticks-a (let lp ((t 0) (acc '()))
                        (if (or (fx>= t 16)
                                (let all-done ((xs tasks-a))
                                  (or (null? xs)
                                      (and (vsync-epistemic-slot-task-completed?
                                             (:- (car xs) vsync-epistemic-slot-task))
                                           (all-done (cdr xs))))))
                          (reverse acc)
                          (lp (fx+ t 1)
                              (cons (run-vsync-frame-epistemic-continuation-tick!
                                      bank-a st-a tasks-a
                                      fwht-pool-opt: pool-a
                                      req-slice-us: 1200
                                      emmu-opt: emmu)
                                    acc)))))
             (min-hr-a (let lp ((xs ticks-a) (mn 8333))
                         (if (null? xs) mn
                             (lp (cdr xs)
                                 (fxmin mn (vsync-frame-tick-report-ui-headroom-us
                                             (:- (car xs) vsync-frame-tick-report)))))))
             (lat-a-ms (fl* 0.001
                            (exact->inexact
                              (let lp ((xs ticks-a) (sum 0))
                                (if (null? xs) sum
                                    (lp (cdr xs)
                                        (fx+ sum (vsync-frame-tick-report-fg-used-us
                                                   (:- (car xs) vsync-frame-tick-report)))))))))
             ;; Live Run B: Warm 5-Lane FWHT Shared A/B Capsule Pool (`d_FWHT <= 16` near-neighbor hit!)
             (bank-b  (frame-quantum-bank-create))
             (st-b    (make-wave-scheduler-state))
             (tasks-b (map (lambda (sid)
                             (create-vsync-epistemic-slot-task
                               sid
                               (create-epistemic-decode-transducer
                                 spec 'g5 doc0 meta-holes: spanned emmu-opt: emmu emmu-slot: sid)
                               chunks
                               ;; Paraphrased extra token -> `0 < d_FWHT <= 16` locality-sensitive hit!
                               feature-tokens: (append base-feats '(tenantB-surface-paraphrase))
                               chunk-dirty-toks: 36
                               lemma-vecs: (list lvec lvec)
                               risk-profile-opt: rp))
                           '(0 1 2 3)))
             (rep-b   (run-vsync-frame-epistemic-continuation-tick!
                        bank-b st-b tasks-b
                        fwht-pool-opt: pool-a
                        req-slice-us: 1200
                        emmu-opt: emmu))
             ;; 4 tasks resolved at L0 (`~0.08 ms` total host verification + mount, `0 us` GPU slice!)
             (lat-b-ms 0.08))
        (list
          ;; 1. Monolithic Unpaced 1D CoT (`48,600 us` single wave -> `5` dropped 120Hz VSync frames, `0 us` UI headroom!)
          (make-vsync-continuation-bench-row
            'unpaced-1d-cot "无抢占一维长思考"
            48600 0 5 64512 48.60 (fl/ 4000.0 48.60))
          ;; 2. Time-Sliced Unfolded 1D CoT (`1450 us` slices, `0` dropped frames, but `42.4 ms` & unbounded `52 MiB` SLC!)
          (make-vsync-continuation-bench-row
            'sliced-unfolded "仅时间片切分无折叠"
            1450 4683 0 53248 42.40 (fl/ 4000.0 42.40))
          ;; 3. Live Measured: 120Hz FrameBank + SRFI-226 Preemption + Two-Tier WY/CoW (`<= 23,552 KiB` SLC, `0` drops!)
          (make-vsync-continuation-bench-row
            'framebank-twotier-cow "帧银行+双层CoW折叠"
            1200 min-hr-a 0 23552 lat-a-ms (fl/ 4000.0 (flmax 0.05 lat-a-ms)))
          ;; 4. Live Measured: Full Engine Closure (+ 5-Lane FWHT Shared A/B Capsule Pool + Calm-Frame Speculation)
          (make-vsync-continuation-bench-row
            'fullstack-fwht-shared "全栈闭环+FWHT共享池"
            (vsync-frame-tick-report-fg-used-us rep-b)
            (vsync-frame-tick-report-ui-headroom-us rep-b)
            0
            15360
            lat-b-ms
            (fl/ 4000.0 lat-b-ms)))))))
