;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/spacetime-unifier
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature) — Unified Composable POO
;;;            Speculative Spacetime Governor (`M-Cone` x `DFlash` x `Tree-Grammar`
;;;            x `RFC-0007 SC-3` Bounded-Union MoE x Maxwell's Demon Vocab-Quotient
;;;            Margin Verification x On-Chip Latent Depth Loop x OS-Coexistent 35B UMA).
;;;
;;; Inherits `ShannonSourceChannelContractMixin.`, `ConceptManifoldContractMixin.`,
;;; and `ThermodynamicContinuumMixin.` directly from `Std.Contracts`.

(import (only-in :clan/poo/object .def .o .@ object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
                 ConceptManifoldContractMixin.
                 maxwell-demon-hot-certified?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy csp.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-wavefront-governor cwg.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/interface ldl.)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-assemble
                 current-split-ind-sc3-ucap)
        "./types.ss"
        "./func.ss"
        "./objects.ss"
        "./stream.ss")

(export
  UnifiedSpeculativeSpacetimeProto.
  (struct-out unified-spacetime-wave-plan)
  quotient-prefix-accept?
  mcone-verify-winning-subtree-prefix-quotient
  unified-spacetime-plan-wave
  unified-spacetime-step!
  unified-spacetime-contract-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

;; Composable POO Prototype unifying all 3 Std.Contracts pillars on the live GPU layer.
(.def (UnifiedSpeculativeSpacetimeProto. self
        [ShannonSourceChannelContractMixin.
         ConceptManifoldContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:                'mtl-graph-unified-speculative-spacetime
  implementation-name:         'mcone-dflash-tree-grammar-sc3-quotient-unifier
  sc3-root-exact-mandatory?:   #t
  quotient-eps-milli-cap:      500
  macbook-active-cap-mib:      csp.+coexistent-macbook-active-cap-mib+
  vsync-quantum-ms:            csp.+coexistent-vsync-quantum-ms+
  latent-loop-bifurc-to-mcone?: #t
  shannon-subsumes-roofline?:  #t)

(force-object UnifiedSpeculativeSpacetimeProto.)

(def (unified-spacetime-contract-admissible?
       (proto :~ object? := UnifiedSpeculativeSpacetimeProto.)) => :boolean
  (and (object? proto)
       (and (.@ proto sc3-root-exact-mandatory?) #t)
       (and (.@ proto shannon-subsumes-roofline?) #t)
       (fx<= (:- (.@ proto macbook-active-cap-mib) :fixnum) 9728)
       (fx<= (:- (.@ proto vsync-quantum-ms) :fixnum) 8)))

;; ── 1. Fail-Closed Maxwell's Demon Vocab-Quotient Prefix Verifier (`USM-2`) ──
;; Bit-identical to Lean 4 `quotientPrefixAccept` (`DomainEquivalenceOracle` Law 8):
;;   - `draft-tok == want-tok` ALWAYS accepted (`0-ULP`).
;;   - `exact-only? = #t` enforces strict bit-identical Token-ID equality.
;;   - Otherwise requires: positive matching quotient class, Maxwell's Demon
;;     certified hot margin (`cold-upper-milli < best-hot-milli`), and bounded
;;     logit gap `|draft-logit - want-logit| <= eps-milli <= 500`.
(def (quotient-prefix-accept?
       (exact-only? : :boolean)
       (draft-tok : :fixnum) (want-tok : :fixnum)
       (draft-class : :fixnum) (want-class : :fixnum)
       (cold-upper-milli : :fixnum) (best-hot-milli : :fixnum)
       (draft-logit-milli : :fixnum) (want-logit-milli : :fixnum)
       (eps-milli : :fixnum)) => :boolean
  (cond
    ((fx= draft-tok want-tok) #t)
    (exact-only? #f)
    (else
     (let ((diff (if (fx>= draft-logit-milli want-logit-milli)
                   (fx- draft-logit-milli want-logit-milli)
                   (fx- want-logit-milli draft-logit-milli))))
       (and (fx> draft-class 0)
            (fx= draft-class want-class)
            (maxwell-demon-hot-certified? cold-upper-milli best-hot-milli)
            (fx<= eps-milli 500)
            (fx<= diff eps-milli))))))

;; Quotient-aware tree prefix verifier extending `mcone-verify-winning-subtree-prefix`:
;; walks strictly monotonic descendants `c > cur` where `parent[c] == cur` and either
;; `tok[c] == want` (`0-ULP`) OR certified quotient equivalence holds (`quotient-accepts`).
;; Returns `(values acc-path committed-toks final-row next-tok quotient-hits)`.
(def (mcone-verify-winning-subtree-prefix-quotient
       (plan : mcone-adaptive-tree-plan) (win-root-idx : :fixnum) (cout : :s32vector)
       exact-only?:      (exact-only? : :boolean := #t)
       class-of-fn:      (class-of-fn #f)
       cold-upper-milli: (cold-upper-milli : :fixnum := 0)
       best-hot-milli:   (best-hot-milli : :fixnum := 0)
       logit-milli-fn:   (logit-milli-fn #f)
       eps-milli:        (eps-milli : :fixnum := 0))
  (if exact-only?
    (let-values (((acc ptoks frow ntok) (mcone-verify-winning-subtree-prefix plan win-root-idx cout)))
      (values acc ptoks frow ntok 0))
    (let* ((toks-v (mcone-adaptive-tree-plan-node-tokens plan))
           (pars-v (mcone-adaptive-tree-plan-node-parents plan))
           (tot    (mcone-adaptive-tree-plan-total-nodes plan))
           (ridxs  (mcone-adaptive-tree-plan-root-indices plan))
           (wslot  (if (and (list? ridxs) (fx>= win-root-idx 0) (fx< win-root-idx (length ridxs)))
                     (list-ref ridxs win-root-idx)
                     win-root-idx))
           (cls-of (lambda (t) (if (procedure? class-of-fn) (:- (class-of-fn t) :fixnum) 0)))
           (lg-of  (lambda (row t) (if (procedure? logit-milli-fn) (:- (logit-milli-fn row t) :fixnum) 0))))
      (let lp ((cur wslot)
               (acc (list wslot))
               (ptoks (list (s32vector-ref toks-v wslot)))
               (qhits 0))
        (let ((want (s32vector-ref cout cur)))
          ;; Prefer exact `0-ULP` child match first before any quotient class check.
          (let find-exact ((c (fx+ cur 1)))
            (cond
              ((fx< c tot)
               (if (and (fx= (s32vector-ref pars-v c) cur)
                        (fx= (s32vector-ref toks-v c) want))
                 (lp c (cons c acc) (cons want ptoks) qhits)
                 (find-exact (fx+ c 1))))
              (else
               (let find-quot ((c (fx+ cur 1)))
                 (cond
                   ((fx>= c tot)
                    (values (reverse acc) (reverse ptoks) cur want qhits))
                   ((and (fx= (s32vector-ref pars-v c) cur)
                         (let ((dt (s32vector-ref toks-v c)))
                           (quotient-prefix-accept?
                             #f dt want (cls-of dt) (cls-of want)
                             cold-upper-milli best-hot-milli
                             (lg-of cur dt) (lg-of cur want) eps-milli)))
                    (let ((dt (s32vector-ref toks-v c)))
                      (lp c (cons c acc) (cons dt ptoks) (fx+ qhits 1))))
                   (else (find-quot (fx+ c 1)))))))))))))

;; ── 2. Unified Speculative Spacetime Wave Plan & Live Executor ───────────────

(defstruct unified-spacetime-wave-plan
  ((dispatch-regime     : :symbol)   ;; 'r1-forced | 'latent-loop | 'mcone-sc3 | 'dflash-spine
   (sc3-union-cap       : :fixnum)
   (target-uma-mib      : :fixnum)
   (vsync-chunk-layers  : :fixnum)
   (latent-verdict-code : :fixnum)
   (bifurcate-mcone?    : :boolean)
   (quotient-eligible?  : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/models/mtl-graph#unified-spacetime-wave-plan)

;; Pure declarative planner composing `SC-3 U_cap`, OS-Coexistent `<= 9.5 GiB` UMA
;; budget, `<= 8 ms` VSync chunking, `R1` forced grammar span, and `LatentDepthLoop`.
(def (unified-spacetime-plan-wave
       (is-over-ram? : :boolean)
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (entropy-mbits : :fixnum)
       (total-ram-mib : :fixnum) (avail-mib : :fixnum) (model-q4-mib : :fixnum)
       (n-layers : :fixnum) (est-wave-ms : :fixnum)
       (swapouts-per-s : :fixnum) (pressure-level : :fixnum)
       r1-forced-len:    (r1-len : :fixnum := 0)
       latent-verdict:   (lat-v : :fixnum := ldl.+latent-verdict-dflash-exit+)
       cold-upper-milli: (cu-m : :fixnum := 0)
       best-hot-milli:   (bh-m : :fixnum := 0)) => unified-spacetime-wave-plan
  (let* ((ucap   (csp.sc3-speculative-union-cap is-over-ram? B K E entropy-mbits))
         (tgt-m  (csp.coexistent-target-working-set-mib
                   total-ram-mib avail-mib model-q4-mib swapouts-per-s pressure-level))
         (chk-l  (csp.vsync-micro-quantum-chunk-layers
                   n-layers est-wave-ms csp.+coexistent-vsync-quantum-ms+))
         (bif?   (fx= lat-v ldl.+latent-verdict-mcone-bifurc+))
         (q-ok?  (maxwell-demon-hot-certified? cu-m bh-m))
         (regime (cond
                   ((fx> r1-len 0) 'r1-forced)
                   ((fx= lat-v ldl.+latent-verdict-continue+) 'latent-loop)
                   (bif? 'mcone-sc3)
                   ((fx> B 1) 'mcone-sc3)
                   (else 'dflash-spine))))
    (make-unified-spacetime-wave-plan regime ucap tgt-m chk-l lat-v bif? q-ok?)))

;; Unified live step on a `Models.MtlGraph` session:
;;   1. Syncs `coexistent-wavefront-governor` (if attached) to enforce `<= 9.5 GiB` UMA
;;      and compute live `SC-3` `u_cap` (`bit 61` purge if macOS under pressure).
;;   2. Runs optional coordinate-frozen on-chip GPU `latent-depth-loop` step on `x-buf-id`;
;;      if period `p <= 3` cycle triggers `bifurcate-mcone`, forces multi-root M-Cone wave.
;;   3. Binds `current-split-ind-sc3-ucap` dynamically around `mcone-eval-and-promote-adaptive!`
;;      so Over-RAM `mg_moe_split_ind_plan` confines speculative rows strictly to `<= U_cap`
;;      while keeping Root Row `0` bit-exact `0-ULP`!
(def (unified-spacetime-step!
       sess (root-toks : :list) (root-vals : :list) (margin : :flonum) (frontier-w : :fixnum)
       governor:       (gov-opt #f)
       latent-ctx:     (lat-opt #f)
       latent-x-buf:   (lat-x-bid : :fixnum := -1)
       live-entropy:   (entropy-mbits : :fixnum := 1000)
       moe-top-k:      (K : :fixnum := 8)
       moe-n-experts:  (E : :fixnum := 128)
       policy:         (policy :~ object? := MconeAdaptiveTreePolicy.)
       round-idx:      (ri : :fixnum := 0)
       ctx-p2:         (ctx-p2 : :fixnum := -1)
       ctx-p1:         (ctx-p1 : :fixnum := -1)
       recent-hist:    (rhist : :list := '())
       exclude-toks:   (excl : :list := '())
       draft-cache:    (dcache #f)
       child-draft-fn: (child-fn #f)
       spine-draft-fn: (spine-fn #f)
       on-commit-fn:   (commit-fn #f))
  (let* ((lat-rec (and (ldl.latent-depth-loop-gpu-ctx? lat-opt)
                       (fx>= lat-x-bid 0)
                       (ldl.latent-depth-loop-step-gpu! lat-opt lat-x-bid entropy-mbits)))
         (ucap    (if (cwg.coexistent-wavefront-governor? gov-opt)
                    (begin
                      (cwg.coexistent-wavefront-sync-telemetry! gov-opt)
                      (cwg.coexistent-wavefront-active-sc3-ucap
                        gov-opt (fxmax 2 (length root-toks)) K E entropy-mbits))
                    (csp.sc3-speculative-union-cap #t (fxmax 2 (length root-toks)) K E entropy-mbits))))
    (parameterize ((current-split-ind-sc3-ucap ucap))
      (let-values (((ev mtag pdep)
                    (mcone-eval-and-promote-adaptive!
                      sess root-toks root-vals margin frontier-w
                      policy: policy round-idx: ri ctx-p2: ctx-p2 ctx-p1: ctx-p1
                      recent-hist: rhist exclude-toks: excl draft-cache: dcache
                      child-draft-fn: child-fn spine-draft-fn: spine-fn
                      on-commit-fn: commit-fn)))
        (values ev mtag pdep ucap lat-rec)))))
