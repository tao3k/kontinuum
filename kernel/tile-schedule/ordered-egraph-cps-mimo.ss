;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production Zero-ULP Kernel Schedule, Hardware Envelope & Superoptimizer
;;; (`kernel/tile-schedule/ordered-egraph-cps-mimo.ss`).
;;;
;;; Namespace: `:tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo`
;;; Feature:   `pareto-tile-engine` (Tier-3 `Kernel.tile-schedule` DAG owner)
;;;
;;; Provides:
;;;   1. Directed-Affine Super-Block IEEE-754 `0-ULP` Attention Annihilation Oracle
;;;      (outward interval bound, anti-cancellation floor, cumulative quarter-ULP & tie guard)
;;;   2. Ordered-Spine `0-ULP` POO E-Graph Superoptimizer
;;;      (rejects non-associative FP32 / unguarded FMA rewrites fail-closed)
;;;   3. Occupancy-Locked CPS Persistent Megakernel VM Lowering
;;;      (resident TG cap, MSL 3.1 coherent device fences, ticketed monotonic epoch ring)
;;;   4. Phase-Split Masked MIMO `8x8` Dark-Slot Multiplexing Scheduler
;;;      (zero extra weight, alien-KV, or off-spine MoE DRAM across dense/attn/MoE phases)
;;;   5. Non-Prefix `< 256 B` Byzantine Epistemic Trace-JIT Admission Gate
;;;
;;; Pure Gerbil Scheme + `:clan/poo/object`, real `f32vector` IEEE-754 verification,
;;; ZERO `Any`, ZERO C/FFI, ZERO `eval`, ZERO raw mutexes, `< 800` lines.

(import (only-in :clan/poo/object .def .o .@ .cc object? force-object)
        (only-in :clan/poo/type define-type Record Symbol Bool Or Exactly List)
        (only-in :clan/poo/number Real)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 QuotientSyscallModeSymbol
                 fnv1a-token-chain-digest
                 verify-idempotent-quotient-wave))

(export
  QuotientSyscallModeSymbol
  MimoOperatorPhaseSymbol
  EGraphRewriteRuleSymbol
  KernelHardwareEnvelope.
  f32-round
  witness-ieee-f32-non-associativity
  compute-directed-affine-vs-isotropic-upper
  evaluate-super-affine-ieee-annihilation
  execute-super-affine-attention-step
  fnv1a-token-chain-digest
  verify-idempotent-quotient-wave
  make-ordered-tile-egraph
  egraph-find!
  egraph-add-expr!
  egraph-merge!
  egraph-propose-rewrite!
  egraph-saturate-ordered-zero-ulp!
  egraph-extract-best
  compile-egraph-to-cps-megakernel
  verify-agx-ticketed-ring-handoff
  schedule-phase-split-mimo-wave
  admit-epistemic-trace-cartridge)

;; ---------------------------------------------------------------------------
;; 1. Closed-Alphabet Symbols & Hardware Envelope Constants (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type MimoOperatorPhaseSymbol
  (Or (Exactly 'dense-projection)
      (Exactly 'attention-or-gdn)
      (Exactly 'routed-moe)))

(define-type EGraphRewriteRuleSymbol
  (Or (Exactly 'soa-coalesced-load)
      (Exactly 'fuse-rmsnorm-into-ordered-mma)
      (Exactly 'fp-reassociate-reduction)
      (Exactly 'unguarded-fma-contraction)))

(.def (KernelHardwareEnvelope. self [])
  max-metal-regs-per-thread: 56
  max-stage-sram-bytes:      32768
  simdgroup-mma-rows:        8
  super-block-tokens:        32
  o-running-floor:           0.5
  quarter-ulp-scale:         1.4901161193847656e-8 ; 2^-26
  affine-outward-eps:        9.5367431640625e-7    ; 2^-20 outward interval safety factor
  max-trace-cartridge-bytes: 256
  min-k-anonymity:           8
  max-vsync-slice-us:        1500
  min-ui-headroom-us:        4333)

(force-object MimoOperatorPhaseSymbol)
(force-object EGraphRewriteRuleSymbol)
(force-object KernelHardwareEnvelope.)

(def (%finite-real? x)
  (and (real? x) (finite? x)))

(def (%nonneg-exact-int? x)
  (and (exact-integer? x) (>= x 0)))

(def (%pos-exact-int? x)
  (and (exact-integer? x) (> x 0)))

;; Exact IEEE-754 binary32 rounding via Gambit unboxed `f32vector` storage
(def (f32-round x)
  (unless (%finite-real? x)
    (error "f32-round: expected finite real" x))
  (let ((buf (make-f32vector 1 0.0)))
    (f32vector-set! buf 0 (exact->inexact x))
    (f32vector-ref buf 0)))

(def (witness-ieee-f32-non-associativity)
  (let* ((a (f32-round 1.0))
         (b (f32-round -1.0))
         (c (f32-round 1.0e-7))
         (left-sum  (f32-round (+ (f32-round (+ a b)) c)))
         (right-sum (f32-round (+ a (f32-round (+ b c))))))
    (.o left-associated:   left-sum
        right-associated:  right-sum
        strictly-unequal?: (not (= left-sum right-sum)))))

;; ---------------------------------------------------------------------------
;; 2. Directed-Affine Super-Block IEEE-754 `0-ULP` Attention Annihilation
;; ---------------------------------------------------------------------------

(def (compute-directed-affine-vs-isotropic-upper q-vec k-min-vec k-max-vec)
  (unless (and (f32vector? q-vec) (f32vector? k-min-vec) (f32vector? k-max-vec))
    (error "compute-directed-affine-vs-isotropic-upper: expected f32vectors"))
  (let ((dim (f32vector-length q-vec))
        (eps (.@ KernelHardwareEnvelope. affine-outward-eps)))
    (unless (and (> dim 0)
                 (= dim (f32vector-length k-min-vec))
                 (= dim (f32vector-length k-max-vec)))
      (error "compute-directed-affine-vs-isotropic-upper: non-empty matching dims required"
             dim (f32vector-length k-min-vec) (f32vector-length k-max-vec)))
    (let lp ((d 0) (aff-acc 0.0) (q-norm-sq 0.0) (k-norm-sq 0.0))
      (if (= d dim)
        (let* ((aff-safe (if (>= aff-acc 0.0)
                           (* aff-acc (+ 1.0 eps))
                           (* aff-acc (- 1.0 eps))))
               (iso-bound (* (sqrt q-norm-sq) (sqrt k-norm-sq))))
          (.o directed-affine-upper: aff-safe
              isotropic-cs-upper:    iso-bound
              tightness-ratio:       (if (> (abs aff-safe) 1.0e-12)
                                       (/ iso-bound (max 1.0e-9 (abs aff-safe)))
                                       iso-bound)))
        (let* ((qd   (f32vector-ref q-vec d))
               (kmin (f32vector-ref k-min-vec d))
               (kmax (f32vector-ref k-max-vec d)))
          (unless (and (%finite-real? qd) (%finite-real? kmin) (%finite-real? kmax))
            (error "compute-directed-affine-vs-isotropic-upper: non-finite vector entry" d))
          (when (> kmin kmax)
            (error "compute-directed-affine-vs-isotropic-upper: inverted interval kmin > kmax" d kmin kmax))
          (let* ((kabs (max (abs kmin) (abs kmax)))
                 (term (if (>= qd 0.0) (* qd kmax) (* qd kmin))))
            (lp (+ d 1)
                (+ aff-acc term)
                (+ q-norm-sq (* qd qd))
                (+ k-norm-sq (* kabs kabs)))))))))

(def (evaluate-super-affine-ieee-annihilation
      q-vec k-min-vec k-max-vec v-abs-max m-running o-running-vec
      rem-blocks fp-tie-margin-ok?
      (naive-fixed-threshold? #f))
  (unless (and (%finite-real? v-abs-max) (>= v-abs-max 0.0))
    (error "evaluate-super-affine-ieee-annihilation: v-abs-max must be finite non-negative" v-abs-max))
  (unless (%finite-real? m-running)
    (error "evaluate-super-affine-ieee-annihilation: m-running must be finite" m-running))
  (unless (%pos-exact-int? rem-blocks)
    (error "evaluate-super-affine-ieee-annihilation: rem-blocks must be positive integer" rem-blocks))
  (unless (boolean? fp-tie-margin-ok?)
    (error "evaluate-super-affine-ieee-annihilation: fp-tie-margin-ok? must be boolean" fp-tie-margin-ok?))
  (unless (and (f32vector? o-running-vec) (> (f32vector-length o-running-vec) 0))
    (error "evaluate-super-affine-ieee-annihilation: non-empty f32vector o-running-vec required"))
  (let* ((bounds (compute-directed-affine-vs-isotropic-upper q-vec k-min-vec k-max-vec))
         (s-max  (.@ bounds directed-affine-upper))
         (gap    (- s-max m-running))
         (egap   (if (< gap -80.0) 0.0 (exp gap)))
         (blk-n  (.@ KernelHardwareEnvelope. super-block-tokens))
         (o-flr  (.@ KernelHardwareEnvelope. o-running-floor))
         (q-ulp  (.@ KernelHardwareEnvelope. quarter-ulp-scale))
         (cum-up (* blk-n (max 1 rem-blocks) egap v-abs-max))
         (dim    (f32vector-length o-running-vec)))
    (if naive-fixed-threshold?
      ;; Red-Team Naive Conjecture: skips strictly on s_max <= m_running - 18.0
      (.o skip-v-block?:          (<= gap -18.0)
          reason:                 (if (<= gap -18.0) 'naive-fixed-threshold-skip 'active-block)
          directed-affine-upper:  s-max
          isotropic-cs-upper:     (.@ bounds isotropic-cs-upper)
          cumulative-upper-bound: cum-up)
      ;; Blue-Team Floor + Cumulative Quarter-ULP + Tie-Margin Guard
      (let lp ((d 0) (all-coords-annihilated? #t))
        (if (or (= d dim) (not all-coords-annihilated?))
          (let ((admit-skip? (and all-coords-annihilated? fp-tie-margin-ok?)))
            (.o skip-v-block?:          admit-skip?
                reason:                 (cond
                                         (admit-skip? 'annihilated-strict-zero-ulp)
                                         ((not all-coords-annihilated?) 'blocked-by-floor-or-quarter-ulp)
                                         (else 'blocked-by-fp-midpoint-tie-guard))
                directed-affine-upper:  s-max
                isotropic-cs-upper:     (.@ bounds isotropic-cs-upper)
                cumulative-upper-bound: cum-up))
          (let ((od (f32vector-ref o-running-vec d)))
            (unless (%finite-real? od)
              (error "evaluate-super-affine-ieee-annihilation: non-finite o-running entry" d))
            (let* ((od-abs (abs od))
                   (coord-ok? (and (>= od-abs o-flr)
                                   (<= cum-up (* od-abs q-ulp)))))
              (lp (+ d 1) (and all-coords-annihilated? coord-ok?)))))))))

(def (execute-super-affine-attention-step
      q-vec k-block-rows v-block-rows k-min-vec k-max-vec v-abs-max
      m-running o-running-vec rem-blocks fp-tie-margin-ok?
      (naive-fixed-threshold? #f))
  (let* ((dim  (f32vector-length q-vec))
         (gate (evaluate-super-affine-ieee-annihilation
                q-vec k-min-vec k-max-vec v-abs-max m-running o-running-vec
                rem-blocks fp-tie-margin-ok? naive-fixed-threshold?))
         (exact-out (make-f32vector dim 0.0))
         (fast-out  (make-f32vector dim 0.0)))
    (let init-lp ((d 0))
      (when (< d dim)
        (let ((v0 (f32vector-ref o-running-vec d)))
          (f32vector-set! exact-out d v0)
          (f32vector-set! fast-out  d v0))
        (init-lp (+ d 1))))
    ;; Reference full 32-token IEEE-754 binary32 accumulation
    (for-each
     (lambda (kr vr)
       (let* ((dot (let dlp ((d 0) (acc 0.0))
                     (if (= d dim)
                       acc
                       (dlp (+ d 1)
                            (f32-round (+ acc (f32-round (* (f32vector-ref q-vec d)
                                                            (f32vector-ref kr d)))))))))
              (w (f32-round (if (< (- dot m-running) -80.0) 0.0 (exp (- dot m-running))))))
         (let vlp ((d 0))
           (when (< d dim)
             (let ((cur (f32vector-ref exact-out d))
                   (inc (f32-round (* w (f32vector-ref vr d)))))
               (f32vector-set! exact-out d (f32-round (+ cur inc))))
             (vlp (+ d 1))))))
     k-block-rows v-block-rows)
    ;; Fast path: physically skips V-block DRAM read iff gate authorizes skip
    (unless (.@ gate skip-v-block?)
      (let clp ((d 0))
        (when (< d dim)
          (f32vector-set! fast-out d (f32vector-ref exact-out d))
          (clp (+ d 1)))))
    (let ((bit-identical?
           (let eq-lp ((d 0))
             (if (= d dim)
               #t
               (and (= (f32vector-ref exact-out d) (f32vector-ref fast-out d))
                    (eq-lp (+ d 1)))))))
      (.o bind-these: #f
          skipped-v-dram?: (.@ gate skip-v-block?)
          gate-reason:     (.@ gate reason)
          bit-exact-f32?:  bit-identical?
          exact-out:       exact-out
          fast-out:        fast-out
          affine-upper:    (.@ gate directed-affine-upper)
          isotropic-upper: (.@ gate isotropic-cs-upper)))))

;; ---------------------------------------------------------------------------
;; 3. Ordered-Spine `0-ULP` POO E-Graph -> CPS Persistent Megakernel VM
;; ---------------------------------------------------------------------------

(def (make-ordered-tile-egraph)
  (.o next-id:        0
      uf-parent:      (make-hash-table-eqv)
      eclass-nodes:   (make-hash-table-eqv)
      hashcons-memo:  (make-hash-table)
      rejected-rules: '()))

(def (egraph-find! eg id)
  (let* ((uf (.@ eg uf-parent))
         (p  (hash-ref uf id id)))
    (if (= p id)
      id
      (let ((root (egraph-find! eg p)))
        (hash-put! uf id root)
        root))))

(def (canonicalize-enode eg enode)
  (case (car enode)
    ((tile-load) enode)
    ((prologue-rmsnorm)
     (list 'prologue-rmsnorm
           (egraph-find! eg (cadr enode))
           (list-ref enode 2)
           (list-ref enode 3)))
    ((tile-mma-ordered)
     (list 'tile-mma-ordered
           (list-ref enode 1) ; frozen ordered K-reduction spine tag
           (list-ref enode 2) ; memory layout
           (egraph-find! eg (list-ref enode 3))
           (egraph-find! eg (list-ref enode 4))
           (list-ref enode 5)
           (list-ref enode 6)))
    ((fused-rmsnorm-mma-ordered)
     (list 'fused-rmsnorm-mma-ordered
           (list-ref enode 1)
           (list-ref enode 2)
           (egraph-find! eg (list-ref enode 3))
           (egraph-find! eg (list-ref enode 4))
           (list-ref enode 5)
           (list-ref enode 6)))
    ((epilogue-swiglu)
     (list 'epilogue-swiglu
           (egraph-find! eg (list-ref enode 1))
           (egraph-find! eg (list-ref enode 2))
           (list-ref enode 3)
           (list-ref enode 4)))
    ((gdn-wy-recurrence gqa-super-attn moe-routed-ffn)
     (list (car enode)
           (list-ref enode 1) ; frozen spine tag
           (egraph-find! eg (list-ref enode 2))
           (list-ref enode 3)
           (list-ref enode 4)))
    (else (error "Unknown Tile-IR e-node tag" enode))))

(def (egraph-insert-enode! eg raw-enode)
  (let* ((canon (canonicalize-enode eg raw-enode))
         (memo  (.@ eg hashcons-memo))
         (hit   (hash-get memo canon)))
    (if hit
      (egraph-find! eg hit)
      (let ((cid (hash-length (.@ eg uf-parent))))
        (hash-put! (.@ eg uf-parent) cid cid)
        (hash-put! (.@ eg eclass-nodes) cid (list canon))
        (hash-put! memo canon cid)
        cid))))

(def (egraph-add-expr! eg expr)
  (case (car expr)
    ((tile-load)
     (egraph-insert-enode! eg expr))
    ((prologue-rmsnorm)
     (let ((c (egraph-add-expr! eg (cadr expr))))
       (egraph-insert-enode! eg (list 'prologue-rmsnorm c (list-ref expr 2) (list-ref expr 3)))))
    ((tile-mma-ordered)
     (let ((a (egraph-add-expr! eg (list-ref expr 3)))
           (b (egraph-add-expr! eg (list-ref expr 4))))
       (egraph-insert-enode!
        eg (list 'tile-mma-ordered (list-ref expr 1) (list-ref expr 2)
                 a b (list-ref expr 5) (list-ref expr 6)))))
    ((epilogue-swiglu)
     (let ((g (egraph-add-expr! eg (list-ref expr 1)))
           (u (egraph-add-expr! eg (list-ref expr 2))))
       (egraph-insert-enode!
        eg (list 'epilogue-swiglu g u (list-ref expr 3) (list-ref expr 4)))))
    ((gdn-wy-recurrence gqa-super-attn moe-routed-ffn)
     (let ((inp (egraph-add-expr! eg (list-ref expr 2))))
       (egraph-insert-enode!
        eg (list (car expr) (list-ref expr 1) inp (list-ref expr 3) (list-ref expr 4)))))
    (else (error "Unsupported Tile-IR AST expression" expr))))

(def (egraph-merge! eg id1 id2)
  (let ((r1 (egraph-find! eg id1))
        (r2 (egraph-find! eg id2)))
    (if (= r1 r2)
      r1
      (let* ((nodes (.@ eg eclass-nodes))
             (n1    (hash-ref nodes r1 '()))
             (n2    (hash-ref nodes r2 '())))
        (hash-put! (.@ eg uf-parent) r2 r1)
        (hash-put! nodes r1 (append n1 n2))
        r1))))

(def (egraph-propose-rewrite! eg rule-sym)
  (case rule-sym
    ((fp-reassociate-reduction)
     (.o admitted?: #f
         rule:      rule-sym
         reason:    'egraph-fp-reassociation-violates-zero-ulp))
    ((unguarded-fma-contraction)
     (.o admitted?: #f
         rule:      rule-sym
         reason:    'egraph-fma-contraction-violates-zero-ulp))
    ((soa-coalesced-load fuse-rmsnorm-into-ordered-mma)
     (.o admitted?: #t
         rule:      rule-sym
         reason:    'admitted-ordered-spine-zero-ulp-congruence))
    (else
     (.o admitted?: #f
         rule:      rule-sym
         reason:    'unknown-egraph-rewrite-rule))))

(def (egraph-saturate-ordered-zero-ulp! eg
                                        (max-sram-override : :fixnum := -1)
                                        (max-regs-override : :fixnum := -1))
  (let ((nodes-tbl (.@ eg eclass-nodes))
        (max-regs  (if (> max-regs-override 0)
                     max-regs-override
                     (.@ KernelHardwareEnvelope. max-metal-regs-per-thread)))
        (max-sram  (if (> max-sram-override 0)
                     max-sram-override
                     (.@ KernelHardwareEnvelope. max-stage-sram-bytes)))
        (merges    0))
    (for-each
     (lambda (kv)
       (let ((cid   (egraph-find! eg (car kv)))
             (elist (cdr kv)))
         (for-each
          (lambda (en)
            (case (car en)
              ;; Rule 1: Row-major load -> SoA coalesced vectorized load (0-ULP, -4 regs)
              ((tile-load)
               (when (eq? (list-ref en 2) 'row-major)
                 (let* ((r-old (list-ref en 3))
                        (s-old (list-ref en 4))
                        (nid   (egraph-insert-enode!
                                eg (list 'tile-load (list-ref en 1) 'soa-coalesced
                                         (max 8 (- r-old 4)) s-old))))
                   (unless (= (egraph-find! eg cid) (egraph-find! eg nid))
                     (egraph-merge! eg cid nid)
                     (set! merges (+ merges 1))))))
              ;; Rule 2: Fuse Prologue RMSNorm into Ordered-Spine MMA iff regs <= max & SRAM <= max
              ((tile-mma-ordered)
               (let* ((spine  (list-ref en 1))
                      (act-c  (egraph-find! eg (list-ref en 3)))
                      (wgt-c  (egraph-find! eg (list-ref en 4)))
                      (m-regs (list-ref en 5))
                      (m-sram (list-ref en 6))
                      (act-ns (hash-ref nodes-tbl act-c '())))
                 (for-each
                  (lambda (an)
                    (when (eq? (car an) 'prologue-rmsnorm)
                      (let ((fused-regs (+ m-regs 4))
                            (fused-sram (+ m-sram (quotient (list-ref an 3) 2))))
                        (when (and (<= fused-regs max-regs) (<= fused-sram max-sram))
                          (let ((fid (egraph-insert-enode!
                                      eg (list 'fused-rmsnorm-mma-ordered
                                               spine 'soa-coalesced
                                               (list-ref an 1) wgt-c
                                               fused-regs fused-sram))))
                            (unless (= (egraph-find! eg cid) (egraph-find! eg fid))
                              (egraph-merge! eg cid fid)
                              (set! merges (+ merges 1))))))))
                  act-ns)))))
          elist)))
     (hash->list nodes-tbl))
    merges))

(def (enode-local-cost en)
  (case (car en)
    ((tile-load)
     (if (eq? (list-ref en 2) 'soa-coalesced) 6 14))
    ((prologue-rmsnorm) 18)
    ((tile-mma-ordered)
     (if (eq? (list-ref en 2) 'soa-coalesced) 28 36))
    ((fused-rmsnorm-mma-ordered) 30) ; Beats 18 + 28 = 46 by eliminating SLC barrier
    ((epilogue-swiglu) 16)
    ((gdn-wy-recurrence) 34)
    ((gqa-super-attn) 38)
    ((moe-routed-ffn) 40)
    (else 100)))

(def (egraph-extract-best eg root-id)
  (let ((memo (make-hash-table-eqv))
        (nodes-tbl (.@ eg eclass-nodes)))
    (let extract ((cid0 root-id))
      (let* ((cid (egraph-find! eg cid0))
             (hit (hash-get memo cid)))
        (or hit
            (let ((cands (hash-ref nodes-tbl cid '())))
              (let lp ((xs cands) (best-cost 1000000000) (best-ast #f) (best-regs 0) (best-sram 0))
                (if (null? xs)
                  (let ((res (.o cost: best-cost ast: best-ast peak-regs: best-regs peak-sram: best-sram)))
                    (hash-put! memo cid res)
                    res)
                  (let* ((en (car xs))
                         (tag (car en)))
                    (case tag
                      ((tile-load)
                       (let ((c (enode-local-cost en))
                             (r (list-ref en 3))
                             (s (list-ref en 4)))
                         (if (< c best-cost)
                           (lp (cdr xs) c en r s)
                           (lp (cdr xs) best-cost best-ast best-regs best-sram))))
                      ((prologue-rmsnorm gdn-wy-recurrence gqa-super-attn moe-routed-ffn)
                       (let* ((ch-idx (if (eq? tag 'prologue-rmsnorm) 1 2))
                              (r-idx  (if (eq? tag 'prologue-rmsnorm) 2 3))
                              (s-idx  (if (eq? tag 'prologue-rmsnorm) 3 4))
                              (sub    (extract (list-ref en ch-idx)))
                              (c      (+ (enode-local-cost en) (.@ sub cost)))
                              (r      (max (list-ref en r-idx) (.@ sub peak-regs)))
                              (s      (max (list-ref en s-idx) (.@ sub peak-sram)))
                              (ast    (if (eq? tag 'prologue-rmsnorm)
                                        (list tag (.@ sub ast) (list-ref en 2) (list-ref en 3))
                                        (list tag (list-ref en 1) (.@ sub ast)
                                              (list-ref en 3) (list-ref en 4)))))
                         (if (< c best-cost)
                           (lp (cdr xs) c ast r s)
                           (lp (cdr xs) best-cost best-ast best-regs best-sram))))
                      ((tile-mma-ordered fused-rmsnorm-mma-ordered)
                       (let* ((s1  (extract (list-ref en 3)))
                              (s2  (extract (list-ref en 4)))
                              (c   (+ (enode-local-cost en) (.@ s1 cost) (.@ s2 cost)))
                              (r   (max (list-ref en 5) (.@ s1 peak-regs) (.@ s2 peak-regs)))
                              (s   (max (list-ref en 6) (.@ s1 peak-sram) (.@ s2 peak-sram)))
                              (ast (list tag (list-ref en 1) (list-ref en 2)
                                         (.@ s1 ast) (.@ s2 ast)
                                         (list-ref en 5) (list-ref en 6))))
                         (if (< c best-cost)
                           (lp (cdr xs) c ast r s)
                           (lp (cdr xs) best-cost best-ast best-regs best-sram))))
                      ((epilogue-swiglu)
                       (let* ((s1  (extract (list-ref en 1)))
                              (s2  (extract (list-ref en 2)))
                              (c   (+ (enode-local-cost en) (.@ s1 cost) (.@ s2 cost)))
                              (r   (max (list-ref en 3) (.@ s1 peak-regs) (.@ s2 peak-regs)))
                              (s   (max (list-ref en 4) (.@ s1 peak-sram) (.@ s2 peak-sram)))
                              (ast (list 'epilogue-swiglu (.@ s1 ast) (.@ s2 ast)
                                         (list-ref en 3) (list-ref en 4))))
                         (if (< c best-cost)
                           (lp (cdr xs) c ast r s)
                           (lp (cdr xs) best-cost best-ast best-regs best-sram))))
                      (else (lp (cdr xs) best-cost best-ast best-regs best-sram))))))))))))

;; Flatten extracted Tile-IR AST in post-order into CPS continuation stages
(def (flatten-ast-to-cps-stages ast)
  (let ((acc '()))
    (let walk ((node ast))
      (case (car node)
        ((tile-load)
         (set! acc (cons (.o op: (car node)
                             spine: 'load
                             regs: (list-ref node 3)
                             sram: (list-ref node 4))
                         acc)))
        ((prologue-rmsnorm)
         (walk (cadr node))
         (set! acc (cons (.o op: 'prologue-rmsnorm
                             spine: 'norm
                             regs: (list-ref node 2)
                             sram: (list-ref node 3))
                         acc)))
        ((gdn-wy-recurrence gqa-super-attn moe-routed-ffn)
         (walk (list-ref node 2))
         (set! acc (cons (.o op: (car node)
                             spine: (list-ref node 1)
                             regs: (list-ref node 3)
                             sram: (list-ref node 4))
                         acc)))
        ((tile-mma-ordered fused-rmsnorm-mma-ordered)
         (walk (list-ref node 3))
         (walk (list-ref node 4))
         (set! acc (cons (.o op: (car node)
                             spine: (list-ref node 1)
                             regs: (list-ref node 5)
                             sram: (list-ref node 6))
                         acc)))
        ((epilogue-swiglu)
         (walk (list-ref node 1))
         (walk (list-ref node 2))
         (set! acc (cons (.o op: 'epilogue-swiglu
                             spine: 'pointwise
                             regs: (list-ref node 3)
                             sram: (list-ref node 4))
                         acc)))))
    (reverse acc)))

(def (compile-egraph-to-cps-megakernel
      eg root-id
      gpu-cores k-resident launched-threadgroups
      supports-setmaxnreg? coherent-device-fence?
      step-epoch deps-per-stage estimated-slice-us
      (max-sram-override : :fixnum := -1))
  (cond
   ((or (not (%pos-exact-int? gpu-cores))
        (not (%pos-exact-int? k-resident))
        (not (%nonneg-exact-int? step-epoch))
        (not (%pos-exact-int? deps-per-stage))
        (not (%nonneg-exact-int? estimated-slice-us))
        (not (boolean? supports-setmaxnreg?))
        (not (boolean? coherent-device-fence?)))
    (.o admitted?: #f
        reason:    'invalid-cps-megakernel-parameters-rejected))
   (else
    (let ((max-resident (* gpu-cores k-resident))
          (max-regs     (.@ KernelHardwareEnvelope. max-metal-regs-per-thread))
          (max-sram     (if (> max-sram-override 0)
                          max-sram-override
                          (.@ KernelHardwareEnvelope. max-stage-sram-bytes)))
          (max-slice    (.@ KernelHardwareEnvelope. max-vsync-slice-us)))
      (cond
       ((or (not (%pos-exact-int? launched-threadgroups)) (> launched-threadgroups max-resident))
        (.o admitted?: #f
            reason:    'metal-watchdog-oversubscribed-spin-rejected))
       ((not coherent-device-fence?)
        (.o admitted?: #f
            reason:    'agx-missing-coherent-device-fence-rejected))
       ((> estimated-slice-us max-slice)
        (.o admitted?: #f
            reason:    'vsync-microquantum-budget-exceeded))
       (else
        (let* ((best   (egraph-extract-best eg root-id))
               (stages (flatten-ast-to-cps-stages (.@ best ast))))
          (if (and (not supports-setmaxnreg?)
                   (let over-lp ((xs stages))
                     (if (null? xs)
                       #f
                       (or (> (.@ (car xs) regs) max-regs)
                           (> (.@ (car xs) sram) max-sram)
                           (over-lp (cdr xs))))))
            (.o admitted?: #f
                reason:    'metal-register-or-sram-envelope-exceeded)
            ;; Partition into zero-spill persistent CPS super-stages on Metal
            ;; (<= 56 regs union & <= max-sram per super-stage), or 1 unified
            ;; PTX `setmaxnreg` megakernel on Hopper/Blackwell
            (let ((super-stages
                   (if supports-setmaxnreg?
                     (list stages)
                     (let part-lp ((xs stages) (cur '()) (cur-sram 0) (cur-kind #f) (groups '()))
                       (if (null? xs)
                         (reverse (if (null? cur) groups (cons (reverse cur) groups)))
                         (let* ((st (car xs))
                                (op (.@ st op))
                                (kind (cond
                                       ((memq op '(gdn-wy-recurrence)) 'recurrent-envelope)
                                       ((memq op '(gqa-super-attn)) 'attention-envelope)
                                       ((memq op '(moe-routed-ffn)) 'moe-envelope)
                                       (else (or cur-kind 'dense-envelope))))
                                (next-sram (+ cur-sram (quotient (.@ st sram) 2))))
                           (if (and (pair? cur)
                                    (or (not (eq? kind cur-kind))
                                        (> next-sram max-sram)))
                             (part-lp xs '() 0 #f (cons (reverse cur) groups))
                             (part-lp (cdr xs) (cons st cur) next-sram kind groups))))))))
              (.o bind-these: #f
                  admitted?:             #t
                  reason:                'admitted-cps-persistent-megakernel
                  extracted-cost:        (.@ best cost)
                  extracted-ast:         (.@ best ast)
                  cps-continuation-ops:  (length stages)
                  super-stage-count:     (length super-stages)
                  launched-threadgroups: launched-threadgroups
                  max-resident-slots:    max-resident
                  fence-protocol:        'msl-coherent-device-release-acquire
                  stage-ticket-start:    (* step-epoch deps-per-stage)
                  stage-ticket-complete: (+ (* step-epoch deps-per-stage) deps-per-stage)
                  estimated-slice-us:    estimated-slice-us))))))))))

(def (verify-agx-ticketed-ring-handoff
      consumer-epoch deps-per-stage producer-epoch producer-done coherent-fence?)
  (and (eq? coherent-fence? #t)
       (%nonneg-exact-int? consumer-epoch)
       (%pos-exact-int? deps-per-stage)
       (%nonneg-exact-int? producer-epoch)
       (%nonneg-exact-int? producer-done)
       (= producer-epoch consumer-epoch)
       (= (+ (* producer-epoch deps-per-stage) producer-done)
          (+ (* consumer-epoch deps-per-stage) deps-per-stage))))

;; ---------------------------------------------------------------------------
;; 4. Phase-Split Masked MIMO `8x8` Dark-Slot Multiplexing Scheduler
;; ---------------------------------------------------------------------------

(def (schedule-phase-split-mimo-wave
      phase primary-rows same-parent-tree-wy-rows dirty-kv-scrub-blocks
      alien-session-dense-rows alien-session-kv-rows
      row-expert-mask primary-spine-expert-mask)
  (cond
   ((not (memq phase '(dense-projection attention-or-gdn routed-moe)))
    (.o admitted?: #f
        reason:    'mimo-unknown-operator-phase-rejected))
   ((or (not (%nonneg-exact-int? primary-rows))
        (not (%nonneg-exact-int? same-parent-tree-wy-rows))
        (not (%nonneg-exact-int? dirty-kv-scrub-blocks))
        (not (%nonneg-exact-int? alien-session-dense-rows))
        (not (%nonneg-exact-int? alien-session-kv-rows))
        (not (%nonneg-exact-int? row-expert-mask))
        (not (%nonneg-exact-int? primary-spine-expert-mask)))
    (.o admitted?: #f
        reason:    'mimo-negative-or-invalid-row-count-rejected))
   (else
    (let ((total-rows (+ primary-rows same-parent-tree-wy-rows dirty-kv-scrub-blocks
                         alien-session-dense-rows alien-session-kv-rows))
          (mma-rows   (.@ KernelHardwareEnvelope. simdgroup-mma-rows))
          (off-spine  (bitwise-and row-expert-mask (bitwise-not primary-spine-expert-mask))))
      (cond
       ((or (< primary-rows 1) (> total-rows mma-rows) (> dirty-kv-scrub-blocks 1))
        (.o admitted?: #f
            reason:    'mimo-tile-row-or-scrub-budget-exceeded))
       ((> alien-session-kv-rows 0)
        (.o admitted?: #f
            reason:    'mimo-alien-session-kv-thrash-rejected))
       ((and (eq? phase 'attention-or-gdn) (> alien-session-dense-rows 0))
        (.o admitted?: #f
            reason:    'mimo-attention-phase-masks-alien-rows))
       ((and (eq? phase 'routed-moe) (not (= off-spine 0)))
        (.o admitted?: #f
            reason:    'mimo-off-spine-moe-expert-rejected))
       (else
        (.o bind-these: #f
            admitted?:                 #t
            reason:                    'admitted-zero-extra-dram-mimo-wave
            phase:                     phase
            active-mma-rows:           total-rows
            baseline-siso-rows:        primary-rows
            matrix-utilization-pct:    (* 100.0 (/ total-rows mma-rows))
            extra-weight-dram-bytes:   0
            extra-alien-kv-dram-bytes: 0
            extra-off-spine-moe-bytes: 0)))))))

;; ---------------------------------------------------------------------------
;; 5. Non-Prefix `< 256 B` Byzantine Epistemic Trace-JIT Admission Gate
;; ---------------------------------------------------------------------------

(def (admit-epistemic-trace-cartridge
      payload-bytes raw-prompt-tokens-leaked k-anonymity-support local-target-zero-ulp-verified?)
  (let ((max-bytes (.@ KernelHardwareEnvelope. max-trace-cartridge-bytes))
        (min-k     (.@ KernelHardwareEnvelope. min-k-anonymity)))
    (cond
     ((or (not (%pos-exact-int? payload-bytes)) (> payload-bytes max-bytes))
      (.o admitted?: #f reason: 'trace-cartridge-size-exceeded))
     ((or (not (%nonneg-exact-int? raw-prompt-tokens-leaked)) (> raw-prompt-tokens-leaked 0))
      (.o admitted?: #f reason: 'trace-cartridge-raw-prompt-leak-rejected))
     ((or (not (%nonneg-exact-int? k-anonymity-support)) (< k-anonymity-support min-k))
      (.o admitted?: #f reason: 'trace-cartridge-k-anonymity-insufficient))
     ((not (eq? local-target-zero-ulp-verified? #t))
      (.o admitted?: #f reason: 'trace-cartridge-unverified-splice-rejected))
     (else
      (.o bind-these: #f
          admitted?:     #t
          reason:        'admitted-verified-epistemic-trace-cartridge
          payload-bytes: payload-bytes
          k-anonymity:   k-anonymity-support)))))
