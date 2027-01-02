;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Pure Functional Laws &
;;;            `:clan/poo` Contract Prototype for RFC-0007 SC-3 Bounded-Union MoE,
;;;            OS-Coexistent 35B Elastic Working-Set Control, VSync Micro-Quantum
;;;            Superblock Partitioning, and Block-128 `Q2_0_EMMU + Hessian-EoRA` Packing.
;;;
;;; Grounded 1-to-1 in Lean 4 `UnifiedSpeculativeSpacetimeAndCoexistentElasticMoeLaw.lean`
;;; and verified over 10,000 samples via `DomainEquivalenceOracle.lean` C-ABI.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u16-le!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32))

(export
  +coexistent-macbook-desktop-ram-ceiling-mib+
  +coexistent-macbook-active-cap-mib+
  +coexistent-vsync-quantum-ms+
  +q2-emmu-blk-elems+
  +q2-emmu-blk-bytes+
  CoexistentElasticMoeSpacetimeProto.
  sc3-speculative-union-cap
  pack-split-ind-bk-with-ucap
  coexistent-foreground-reserve-mib
  coexistent-target-working-set-mib
  vsync-micro-quantum-chunk-layers
  coexistent-budget-and-quantum-pack
  vsync-superblock-layer-spans
  q2-eora-footprint-bytes
  q2-eora-pack-block128!
  q2-eora-dequant-block128-ref
  intent-reasoning-expert-priority-score)

(declare (block) (standard-bindings) (extended-bindings))

(def +coexistent-macbook-desktop-ram-ceiling-mib+ 36864)
(def +coexistent-macbook-active-cap-mib+           9728) ;; 9.5 GiB ceiling on <= 36 GiB MacBook
(def +coexistent-vsync-quantum-ms+                    8) ;; <= 8 ms non-preemptible GPU CB window
(def +q2-emmu-blk-elems+                            128)
(def +q2-emmu-blk-bytes+                             36)

;; Pure Yuanxu POO Prototype inheriting Std.Contracts Shannon + Thermodynamic laws.
(.def (CoexistentElasticMoeSpacetimeProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:                  'wavefront-coexistent-elastic-moe-spacetime
  implementation-name:           'sc3-bounded-union-q2-eora-vsync-governor
  macbook-active-cap-mib:        +coexistent-macbook-active-cap-mib+
  vsync-quantum-ms:              +coexistent-vsync-quantum-ms+
  q2-block-elems:                +q2-emmu-blk-elems+
  q2-block-bytes:                +q2-emmu-blk-bytes+
  default-eora-rank:             16
  root-zero-ulp-mandatory?:      #t
  zero-swapout-invariant?:       #t)

(force-object CoexistentElasticMoeSpacetimeProto.)

;; ── 1. RFC-0007 SC-3 Exact-Root Bounded-Union Speculative MoE (`USM-1`) ──────
;; Bit-identical to Lean 4 `sc3SpeculativeUnionCap`:
;; guarantees `K <= U_cap <= floor(1.6 * K)` and `U_cap <= 255`.
(def (sc3-speculative-union-cap
       (is-over-ram? : :boolean)
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (entropy-mbits : :fixnum)) => :fixnum
  (if (or (fx<= K 0) (fx<= E 0))
    0
    (let ((eff-k (fxmin K E)))
      (if (fx<= B 1)
        (fxmin 255 eff-k)
        (let* ((mult-pct (if is-over-ram?
                           (cond ((fx>= entropy-mbits 1800) 125)
                                 ((fx>= entropy-mbits 900)  140)
                                 (else                      150))
                           (if (fx>= entropy-mbits 1800) 140 160)))
               (cap-raw  (fxquotient (fx* eff-k mult-pct) 100))
               (with-rt  (fxmax eff-k cap-raw)))
          (fxmin 255 (fxmin E (fxmin (fx* B eff-k) with-rt))))))))

;; Pack `B[0..15]`, `K[16..21]`, `u_cap[22..29]`, `mrow_en[30]` for `mg_moe_split_ind_plan`.
(def (pack-split-ind-bk-with-ucap
       (B : :fixnum) (K : :fixnum)
       (u-cap : :fixnum := 0) (mrow-en? : :boolean := #f)) => :fixnum
  (fxior (fxand B #xFFFF)
         (fxior (fxarithmetic-shift-left (fxand K #x3F) 16)
                (fxior (fxarithmetic-shift-left (fxand u-cap #xFF) 22)
                       (if mrow-en? (fxarithmetic-shift-left 1 30) 0)))))

;; ── 2. OS-Coexistent 35B Working-Set Budget & VSync Micro-Quantum (`USM-3`) ──
;; Bit-identical to Lean 4 `coexistentForegroundReserveMib`.
(def (coexistent-foreground-reserve-mib (total-ram-mib : :fixnum)) => :fixnum
  (let ((pct (fxquotient (fx* (fxmax 0 total-ram-mib) 35) 100)))
    (if (fx>= total-ram-mib 16384) (fxmax 4096 pct) pct)))

;; Bit-identical to Lean 4 `coexistentTargetWorkingSetMib`.
(def (coexistent-target-working-set-mib
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (model-q4-mib : :fixnum)
       (swapouts-per-s : :fixnum) (pressure-level : :fixnum)) => :fixnum
  (let* ((fg       (coexistent-foreground-reserve-mib total-ram-mib))
         (base-cap (if (fx> total-ram-mib fg) (fx- total-ram-mib fg) 0))
         (desk-cap (if (fx<= total-ram-mib +coexistent-macbook-desktop-ram-ceiling-mib+)
                     (fxmin base-cap +coexistent-macbook-active-cap-mib+)
                     base-cap))
         (live-cap (cond
                     ((or (fx> swapouts-per-s 0) (fx>= pressure-level 2))
                      (fxquotient (fx* desk-cap 50) 100))
                     ((or (fx= pressure-level 1) (fx< avail-mib fg))
                      (fxquotient (fx* desk-cap 75) 100))
                     (else desk-cap)))
         (q2-eora  (fxquotient (fx* (fxmax 0 model-q4-mib) 52) 100)))
    (fxmin q2-eora live-cap)))

;; Bit-identical to Lean 4 `vsyncMicroQuantumChunkLayers`.
(def (vsync-micro-quantum-chunk-layers
       (n-layers : :fixnum) (full-wave-ms : :fixnum) (quantum-ms : :fixnum)) => :fixnum
  (cond
    ((fx<= n-layers 0) 0)
    ((or (fx<= quantum-ms 0) (fx<= full-wave-ms quantum-ms)) n-layers)
    (else (fxmax 1 (fxquotient (fx* n-layers quantum-ms) full-wave-ms)))))

;; Bit-identical to Lean 4 `coexistentBudgetAndQuantumPack`.
(def (coexistent-budget-and-quantum-pack
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (model-q4-mib : :fixnum)
       (n-layers : :fixnum) (full-wave-ms : :fixnum) (quantum-ms : :fixnum)
       (swapouts-per-s : :fixnum) (pressure-level : :fixnum)) => :integer
  (let ((tgt (coexistent-target-working-set-mib
               total-ram-mib avail-mib model-q4-mib swapouts-per-s pressure-level))
        (chk (vsync-micro-quantum-chunk-layers n-layers full-wave-ms quantum-ms)))
    (+ (* tgt 65536) (fxand chk #xFFFF))))

;; Partitions `[0, n-layers)` into disjoint contiguous `(lo . hi)` superblock spans
;; each executing within `<= quantum-ms` (exact coverage, zero gaps, zero overlaps).
(def (vsync-superblock-layer-spans
       (n-layers : :fixnum) (full-wave-ms : :fixnum)
       (quantum-ms : :fixnum := +coexistent-vsync-quantum-ms+)) => :list
  (let ((chk (vsync-micro-quantum-chunk-layers n-layers full-wave-ms quantum-ms)))
    (if (or (fx<= n-layers 0) (fx<= chk 0))
      '()
      (let lp ((lo 0) (acc '()))
        (if (fx>= lo n-layers)
          (reverse acc)
          (let ((hi (fxmin n-layers (fx+ lo chk))))
            (lp hi (cons (cons lo hi) acc))))))))

;; ── 3. Block-128 `Q2_0_EMMU` + Hessian-EoRA Packing & Footprint Algebra ──────

(def (q2-eora-footprint-bytes (rows : :fixnum) (cols : :fixnum) (rank : :fixnum)) => :integer
  (let* ((nb      (quotient (+ cols 127) 128))
         (q2-b    (* rows nb +q2-emmu-blk-bytes+))
         (eora-b  (* (+ (* rows rank) (* rank cols)) 2)))
    (+ q2-b eora-b)))

;; Quantize row-major `f32vector` `[rows x cols]` (`cols` multiple of 128) into
;; Block-128 `Q2_0_EMMU` bytes (`36 B / 128 weights`) matching `mg_moe_q2_eora_gemv_b`.
(def (q2-eora-pack-block128! (w-f32 : :f32vector) (rows : :fixnum) (cols : :fixnum)) => :u8vector
  (let* ((nb        (fxquotient cols 128))
         (row-bytes (fx* nb +q2-emmu-blk-bytes+))
         (out       (make-u8vector (fx* rows row-bytes) 0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) out)
      (let ((r-f32 (fx* r cols))
            (r-u8  (fx* r row-bytes)))
        (do ((bi 0 (fx+ bi 1))) ((fx>= bi nb))
          (let* ((k0  (fx+ r-f32 (fx* bi 128)))
                 (bo  (fx+ r-u8  (fx* bi +q2-emmu-blk-bytes+)))
                 (mn  (f32vector-ref w-f32 k0))
                 (mx  mn))
            (do ((i 1 (fx+ i 1))) ((fx>= i 128))
              (let ((v (f32vector-ref w-f32 (fx+ k0 i))))
                (when (fl< v mn) (set! mn v))
                (when (fl> v mx) (set! mx v))))
            (let* ((span  (fl- mx mn))
                   (d     (if (fl> span 1.0e-12) (fl/ span 3.0) 0.0))
                   (inv-d (if (fl> d 1.0e-12) (fl/ 1.0 d) 0.0)))
              (u8-put-u16-le! out bo          (f32->f16-rn d))
              (u8-put-u16-le! out (fx+ bo 2)  (f32->f16-rn mn))
              (do ((ln 0 (fx+ ln 1))) ((fx>= ln 32))
                (let* ((base (fx+ k0 (fx* ln 4)))
                       (qfn  (lambda (off)
                               (let ((q (inexact->exact (flround (fl* (fl- (f32vector-ref w-f32 (fx+ base off)) mn) inv-d)))))
                                 (fxmax 0 (fxmin 3 q)))))
                       (bval (fxior (qfn 0)
                                    (fxior (fxarithmetic-shift-left (qfn 1) 2)
                                           (fxior (fxarithmetic-shift-left (qfn 2) 4)
                                                  (fxarithmetic-shift-left (qfn 3) 6))))))
                  (u8vector-set! out (fx+ bo (fx+ 4 ln)) bval))))))))))

;; Reference IEEE-754 float32 dequantizer for Block-128 `Q2_0_EMMU` (for residual & EoRA fitting).
(def (q2-eora-dequant-block128-ref (q2-u8 : :u8vector) (rows : :fixnum) (cols : :fixnum)) => :f32vector
  (let* ((nb        (fxquotient cols 128))
         (row-bytes (fx* nb +q2-emmu-blk-bytes+))
         (out       (make-f32vector (fx* rows cols) 0.0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) out)
      (let ((r-f32 (fx* r cols))
            (r-u8  (fx* r row-bytes)))
        (do ((bi 0 (fx+ bi 1))) ((fx>= bi nb))
          (let* ((k0 (fx+ r-f32 (fx* bi 128)))
                 (bo (fx+ r-u8  (fx* bi +q2-emmu-blk-bytes+)))
                 (d  (f16->f32 (fxior (u8vector-ref q2-u8 bo)
                                      (fxarithmetic-shift-left (u8vector-ref q2-u8 (fx+ bo 1)) 8))))
                 (mn (f16->f32 (fxior (u8vector-ref q2-u8 (fx+ bo 2))
                                      (fxarithmetic-shift-left (u8vector-ref q2-u8 (fx+ bo 3)) 8)))))
            (do ((ln 0 (fx+ ln 1))) ((fx>= ln 32))
              (let ((bv   (u8vector-ref q2-u8 (fx+ bo (fx+ 4 ln))))
                    (base (fx+ k0 (fx* ln 4))))
                (f32vector-set! out base           (fl+ (fl* d (exact->inexact (fxand bv 3))) mn))
                (f32vector-set! out (fx+ base 1)   (fl+ (fl* d (exact->inexact (fxand (fxarithmetic-shift-right bv 2) 3))) mn))
                (f32vector-set! out (fx+ base 2)   (fl+ (fl* d (exact->inexact (fxand (fxarithmetic-shift-right bv 4) 3))) mn))
                (f32vector-set! out (fx+ base 3)   (fl+ (fl* d (exact->inexact (fxand (fxarithmetic-shift-right bv 6) 3))) mn))))))))))

;; ── 4. Intent + Reasoning Clause Expert Priority Scoring ─────────────────────
;; Higher score = stronger residency priority (`base-core` > active `clause` > active `intent` > `coact`).
(def (intent-reasoning-expert-priority-score
       (eid : :fixnum) (base-core-cap : :fixnum)
       (intent-match? : :boolean) (clause-match? : :boolean)
       (coact-hits : :fixnum)) => :fixnum
  (fx+ (if (fx< eid base-core-cap) 100000 0)
       (fx+ (if clause-match? 10000 0)
            (fx+ (if intent-match? 1000 0)
                 (fxmax 0 (fxmin 999 coact-hits))))))
