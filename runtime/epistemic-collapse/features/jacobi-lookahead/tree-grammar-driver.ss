;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
;;; Feature:   Unified Epistemic Tree-First `V ∪ J`, `R1` Structural Grammar
;;;            Zero-DRAM Forced Strides, CEGAR, & Sparse MoE Driver.
;;;
;;; Architecture (pure next-generation epistemic backbone):
;;;   1. `jacobi-build-multibranch-tree-v!`: builds branching DAG trees `V` (`is_tree=1`)
;;;      fusing trigram/bigram spines, sibling forks, grammar closed-sets, and `SubMsDraftSlotIface`.
;;;   2. `EpistemicWaveDriver.` (`epistemic-wave-session`): unifies `R1` coalesced forced strides
;;;      + GPU shortlist, 16K Prefix-Trie multi-branch tree verify (`B<=8` Tree-WY / `B<=16` linear),
;;;      and pure-prose `B=1` fast-path (1-CB `ExactBitplaneLmHeadPruner.`, `MoECertifiedSparseDriver.`,
;;;      `cegar-exit-session`) with Gap `G5` canonical flush ordering.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import :std/interface
        (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec)
        :tao3k/kontinuum/std/contracts/objects
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (only-in :tao3k/kontinuum/std/decoding/funcs
                 apply-feature-law
                 project-feature-graph-overrides)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-split-ind-batch-ready?
                 pre-wired-expert-slab-driver-split-ind-batch-1cb-hits
                 pre-wired-expert-slab-driver-split-ind-batch-sb-compiles
                 pre-wired-expert-slab-driver-handoff-ops
                 pre-wired-expert-slab-driver-maybe-midturn-promote!
                 pre-wired-expert-slab-driver-pool
                 pre-wired-expert-slab-driver-staging
                 pre-wired-expert-slab-driver-live-entropy-mbits
                 pre-wired-expert-slab-driver-res-mass-floor-q16)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state
                 pre-wired-pool-state?
                 pre-wired-pool-state-cap-per-layer
                 pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging?
                 pre-wired-transient-layer-live-hot)
        (only-in :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra ect-moe-cold-probe-batch-cap)
        "../../cegar-early-exit-driver.ss"
        :tao3k/kontinuum/runtime/wavefront/moe-certified-sparse-driver
        (only-in "../../eagle-keg3-codec.ss" eagle-hidden-taps-vocab-size)
        "../../eagle-tree-draft-engine.ss"
        (only-in "../../dflash-config-and-taps.ss" dflash-aligned-verify-cap)
        (only-in "../../dflash-governance-policy.ss"
                 lmhead-shortlist-cert-admissible?
                 dflash-shortlist-prewarm-admissible?
                 dflash-b1-t1-calibration-mode)
        "../../dflash-block-drafter.ss"
        "../../speculative-roi-gate.ss"
        "../../trace-jit-wave-bridge.ss"
        "../../epistemic-context-wave-bridge.ss"
        "../structural-grammar/types.ss"
        "../structural-grammar/engine.ss"
        "../structural-grammar/streaming-ast-drafter.ss"
        (only-in "../structural-grammar/core-ir.ss" soft-shadow-bypass-dflash-admissible?)
        "types.ss"
        "engine.ss"
        "device-driver.ss"
        "draft-federation-arbiter.ss"
        "collapse-frontier-cache.ss"
        "suffix-tree-drafter.ss"
        (only-in "shannon-bpat-optimality-policy.ss" shannon-bpat-cjk-trace-jit-preempts-dflash?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  +mb-pool-max-branches+ +mb-pool-max-chain+ +mb-pool-default-cap+
  (struct-out multi-branch-draft-pool)
  create-multi-branch-draft-pool mb-pool-reset! mb-pool-seed-tokens!
  mb-pool-observe-token! mb-pool-observe-pair!
  mb-pool-query-trigram mb-pool-query-bigram-branches mb-pool-stats
  jacobi-build-multibranch-tree-v!
  mtp-effective-verify-cap
  mtp-overram-verify-cap
  mtp-overram-b2-turn-admissible?
  overram-wave-roi-cold?
  mtp-effective-roi-cold?
  (struct-out epistemic-wave-session)
  create-epistemic-wave-session pb-session-reset! pb-session-begin-turn!
  pb-session-seed-tokens! pb-session-seed-tokens-async!
  pb-session-await-seed! pb-session-seed-sig-matches?
  pb-session-seed-delta-tokens!
  pb-session-attach-grammar! pb-session-attach-streaming-ast! pb-session-attach-eagle! pb-session-attach-dflash! pb-session-attach-trace-jit! pb-session-attach-epistemic-context! pb-session-attach-entropy-sync! pb-session-attach-b1-prepare! pb-session-flush! pb-session-discard-pending-r1!
  pb-session-try-r0-cst-reuse! pb-session-step! pb-session-stats
  b1-isolated-wave-us
  EpistemicWaveDriver.)

(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

;; Hygienic `defrules` macro for `SMH-2a` single-shot mid-turn residency crossing canary wake
;; (`<= 1` wake per turn; replaces 22 lines of nested `direct-b1` residency probing boilerplate).
(defrules maybe-wake-overram-midturn-canary! ()
  ((_ prog s d slot)
   (when prog
     (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
       (when (pre-wired-expert-slab-driver? pdrv)
         (pre-wired-expert-slab-driver-maybe-midturn-promote! pdrv)
         (when (and slot (SubMsDraftSlotIface? slot) (not (epistemic-wave-session-mtp-midturn-wake-used? s)))
           (let* ((pl (pre-wired-expert-slab-driver-pool pdrv))
                  (st (pre-wired-expert-slab-driver-staging pdrv))
                  (cap (if (pre-wired-pool-state? pl) (pre-wired-pool-state-cap-per-layer (:- pl pre-wired-pool-state)) 0))
                  (ne  (if (pre-wired-pool-state? pl) (pre-wired-pool-state-n-experts (:- pl pre-wired-pool-state)) 0))
                  (h0  (if (pre-wired-transient-staging? st) (pre-wired-transient-layer-live-hot st 0) 0)))
             (when (overram-midturn-residency-canary-wake?
                     (not (pre-wired-expert-slab-driver-inram-strided? pdrv))
                     (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv)
                     (jacobi-device-mtp-in-cooldown? d)
                     (epistemic-wave-session-mtp-midturn-wake-used? s)
                     (epistemic-wave-session-turn-start-hot0 s) h0 cap ne)
               (set! (epistemic-wave-session-mtp-midturn-wake-used? s) #t)
               (speculative-roi-gate-arm-canary! (jacobi-device-driver-mtp-roi-gate d))))))))))

;; Pure Lean-bound Over-RAM Recurrent MoE MTP Verify Cap
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 20):
;; bounds Over-RAM recurrent MoE (`has-moe? && has-rec?`) MTP waves to `min(3, room)`
;; (`B in {2, 3}`), preventing 40-expert miss storms while preserving `B <= 8/16` elsewhere.
(def (mtp-effective-verify-cap (has-moe? : :boolean) (has-rec? : :boolean) (room : :fixnum)) => :fixnum
  (let ((hw (cond ((and has-moe? has-rec?) 3)
                  (has-rec? 8)
                  (else 16))))
    (fxmax 1 (fxmin hw room))))

;; Pure Lean-bound Over-RAM Optimal `B = 2` Native MTP Verify Cap
;; (`Q6kZeroBarrierMultiRowAndBatchedMtpPrefillSafety.lean` Section 4):
;; On Over-RAM recurrent MoE (`over-ram? = #t`), bounds native MTP verification strictly
;; to `B = 2` (1-token draft, `tau(2) = 1.67x < 1 + d1_acc`) while excluding `B = 3` (`2.66x`).
(def (mtp-overram-verify-cap (has-moe? : :boolean) (has-rec? : :boolean)
                             (over-ram? : :boolean) (room : :fixnum)) => :fixnum
  (let ((hw (cond ((and has-moe? has-rec? over-ram?) 2)
                  ((and has-moe? has-rec?) 3)
                  (has-rec? 8)
                  (else 16))))
    (fxmax 1 (fxmin hw room))))

;; Pure Lean-bound Over-RAM Silence-Warm Native MTP `B = 2` Turn Admission
;; (`mtpOverRamB2TurnAdmissible` in Lean 4):
;; Cold-boot Over-RAM (`hot0 < 30%` or unwarmed `blk.N` PSOs) stays strictly locked out;
;; warm Split-Ind Over-RAM (`hot0 >= 30%` + `mtp-warm?`) admits `B = 2` native MTP cleanly.
(def (mtp-overram-b2-turn-admissible? (over-ram? : :boolean)
                                      (split-ind-ready? : :boolean)
                                      (mtp-warm? : :boolean)
                                      (mtp-kv-synced? : :boolean)
                                      (hot0 : :fixnum)
                                      (n-exp : :fixnum)) => :boolean
  (if (not over-ram?)
    #t
    (and split-ind-ready? mtp-warm? mtp-kv-synced?
         (fx> n-exp 0)
         (fx>= (fx* (fxmax 0 hot0) 100) (fx* n-exp 30)))))

;; Pure Lean-bound Over-RAM 1-CB cold-compile & one-time prefill-handoff ROI filter
;; (`overram_split_ind_1cb_cold_compile_zero_roi_poison`, `SMH-3c`):
;; A one-time cold PSO/tape compile on a `split-ind-batch-1cb` hit (0 fallback!) OR a
;; one-time synchronous `prefill-handoff` SSD I/O wave (`handoff-io? = #t`) is exempt
;; from poisoning the ROI gate; recurring Over-RAM multi-chunk fallbacks
;; (`handoff-io? = #f ∧ split-ind-batch-1cb-hit? = #f`) remain strictly charged.
(def (overram-wave-roi-cold?
       (cold-tape? : :boolean)
       (has-moe? : :boolean)
       (has-rec? : :boolean)
       (split-ind-batch-1cb-hit? : :boolean)
       (handoff-io? : :boolean := #f)) => :boolean
  (or handoff-io?
      (and cold-tape?
           (or (not (and has-moe? has-rec?))
               split-ind-batch-1cb-hit?))))

;; ============================================================================
;; 2. True Multi-Branch Tree-First `V` Builder (`is_tree = 1`)
;; ============================================================================

;; Construct a strictly valid topological branching tree `V` (`[0 .. v-n)`)
;; anchored at `root-tok` (`parent[0] = -1`, `0 <= parent[i] < i`, zero duplicate
;; `(parent, tok)` sibling pairs) bounded by hardware Zero-Blit capacity
;; (`<= 8` on recurrent GDN Tree-WY, `<= 16` on pure-attention).
;; Returns `(values v-n branch-count grammar-nodes-added)`.
(def (jacobi-build-multibranch-tree-v! (pool : multi-branch-draft-pool) (p2 : :fixnum) (p1 : :fixnum)
                                       (root-tok : :fixnum) (out-toks : :s32vector) (out-pars : :s32vector)
                                       (cap : :fixnum) (has-rec? : :boolean) (grammar-opt #f)
                                       (sub-ms-slot-opt #f) (roi-budget : :fixnum := 0))
  (let* ((hw-lim (if has-rec? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
         (lim    (fxmax 1 (fxmin (fxmin cap hw-lim)
                                 (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
         (n 1) (branches 0) (gram-n 0))
    (s32vector-set! out-toks 0 root-tok)
    (s32vector-set! out-pars 0 -1)
    (letrec ((has-child?
               (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                 (let lp ((i (fx+ par 1))) => :boolean
                   (cond ((fx>= i n) #f)
                         ((and (fx= (s32vector-ref out-pars i) par) (fx= (s32vector-ref out-toks i) tok)) #t)
                         (else (lp (fx+ i 1)))))))
             (child-count
               (lambda ((par : :fixnum)) => :fixnum
                 (let lp ((i (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                   (if (fx>= i n) c
                     (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) par) (fx+ c 1) c))))))
             (add-node!
               (lambda ((par : :fixnum) (tok : :fixnum))
                 (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                   #f
                   (let ((idx n) (prev-c (child-count par)))
                     (s32vector-set! out-toks idx tok) (s32vector-set! out-pars idx par)
                     (set! n (fx+ n 1))
                     (when (fx> prev-c 0) (set! branches (fx+ branches 1)))
                     idx))))
             (append-chain!
               (lambda ((start-par : :fixnum) (vec : :s32vector) (max-k : :fixnum)) => :fixnum
                 (let ((vlen (fxmin max-k (s32vector-length vec))))
                   (let lp ((i 0) (par start-par :- :fixnum)) => :fixnum
                     (if (or (fx>= i vlen) (fx>= n lim)) par
                       (let ((idx (add-node! par (s32vector-ref vec i))))
                         (if idx (lp (fx+ i 1) (:- idx :fixnum)) par))))))))
      (if (fx<= lim 1)
        (values 1 0 0)
        (let* ((root-bg   (mb-pool-query-bigram-branches pool p1 root-tok))
               (root-tg   (mb-pool-query-trigram pool p2 p1 root-tok))
               (g-buf     (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) (make-s32vector 8 0)))
               (g-forced  (if g-buf (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-forced-span! grammar-opt root-tok g-buf 8) :fixnum))) 0))
               (g-closed-buf (and g-buf (make-s32vector 8 0)))
               (g-closed  (if g-closed-buf (fxmax 0 (fxmin 8 (:- (StructuralGrammarOracleIface-probe-closed-set! grammar-opt root-tok g-closed-buf 8) :fixnum))) 0))
               (strong-bg? (and (pair? root-bg) (s32vector? (car root-bg)) (fx>= (s32vector-length (car root-bg)) 2)))
               (skip-weak-prose? (and (fx= roi-budget 0) (not root-tg) (not strong-bg?) (fx= g-forced 0) (fx= g-closed 0))))
          (if skip-weak-prose?
            (values 1 0 0)
            (let* ((has-alt?  (or (fx> (length root-bg) 1) (fx> g-closed 1)))
                   ;; Reserve branching slots when competing continuations exist so the
                   ;; primary spine never starves sibling alternatives!
                   (fork-res  (cond
                                ((not has-alt?) 0)
                                ((fx<= lim 4)   1)
                                ((fx<= lim 8)   2)
                                (else           4)))
                   (spine-lim (fxmax 2 (fx- lim fork-res)))
                   (spine-nodes (make-s32vector lim 0))
                   (spine-len 1))
          (s32vector-set! spine-nodes 0 0)
          ;; 1. Primary spine priority (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 20):
          ;;    (a) soft forced grammar chain (exact structural constraint), else
          ;;    (b) active neural `SubMsDraftSlotIface` (MTP) FIRST when `roi-budget > 0`
          ;;        (never starved behind uncalibrated stale `mb-pool` bigrams!), else
          ;;    (c) multi-hop exact trigram -> top-1 bigram spine (up to 8 hops).
          (let ((neural-spine? #f))
            (cond
              ((fx> g-forced 0)
               (let lp ((i 0) (par 0))
                 (when (and (fx< i g-forced) (fx< n spine-lim))
                   (let ((idx (add-node! par (s32vector-ref g-buf i))))
                     (when idx
                       (set! gram-n (fx+ gram-n 1))
                       (s32vector-set! spine-nodes spine-len idx)
                       (set! spine-len (fx+ spine-len 1))
                       (lp (fx+ i 1) idx))))))
              ((and (fx> roi-budget 0) sub-ms-slot-opt (SubMsDraftSlotIface? sub-ms-slot-opt))
               (let* ((want  (fxmin 4 (fx- lim 1)))
                      (s-tmp (make-s32vector want 0))
                      (sn    (fxmax 0 (fxmin want
                                             (:- (SubMsDraftSlotIface-propose-lookahead!
                                                   sub-ms-slot-opt root-tok s-tmp want)
                                                 :fixnum)))))
                 (let lp ((i 0) (par 0))
                   (when (and (fx< i sn) (fx< n lim))
                     (let ((idx (add-node! par (s32vector-ref s-tmp i))))
                       (when idx
                         (set! neural-spine? #t)
                         (s32vector-set! spine-nodes spine-len idx)
                         (set! spine-len (fx+ spine-len 1))
                         (lp (fx+ i 1) idx)))))))
              (else (void)))
            (when (fx= n 1)
              ;; Multi-hop exact trigram -> top-1 bigram spine (up to 8 hops!)
              (let hop ((q2 p2) (q1 p1) (q0 root-tok) (par 0) (hops 0))
                (when (and (fx< n spine-lim) (fx< hops 8))
                  (let* ((tg (mb-pool-query-trigram pool q2 q1 q0))
                         (ch (cond
                               (tg tg)
                               (else
                                (let ((bgs (mb-pool-query-bigram-branches pool q1 q0)))
                                  (and (pair? bgs) (car bgs)))))))
                    (when (and (s32vector? ch) (fx> (s32vector-length ch) 0))
                      (let ((clen (s32vector-length ch)))
                        (let lp ((i 0) (cp par) (c2 q2) (c1 q1) (c0 q0))
                          (if (or (fx>= i clen) (fx>= n spine-lim))
                            (when (not (fx= cp par))
                              (hop c2 c1 c0 cp (fx+ hops 1)))
                            (let* ((tk  (s32vector-ref ch i))
                                   (idx (add-node! cp tk)))
                              (if idx
                                (begin
                                  (s32vector-set! spine-nodes spine-len idx)
                                  (set! spine-len (fx+ spine-len 1))
                                  (lp (fx+ i 1) idx c1 c0 tk))
                                (when (not (fx= cp par))
                                  (hop c2 c1 c0 cp (fx+ hops 1)))))))))))))
            ;; 2. Root sibling forks from multi-continuation bigram pool (skip when neural MTP
            ;;    already built a tight recurrent chain to avoid Over-RAM expert-union bloat!).
            (when (and (not (and neural-spine? has-rec?)) (pair? root-bg) (fx< n lim))
              (for-each
                (lambda (ch)
                  (when (and (s32vector? ch) (fx> (s32vector-length ch) 0) (fx< n lim))
                    (let ((idx (add-node! 0 (s32vector-ref ch 0))))
                      (when (and idx (fx> (s32vector-length ch) 1) (fx< n lim))
                        (add-node! idx (s32vector-ref ch 1))))))
                root-bg))
            ;; 3. Root structural grammar closed-set branches (`StructuralGrammarOracleIface`)!
            (when (and (fx> g-closed 0) (fx< n lim))
              (let ((g-take (fxmin g-closed (if (fx<= lim 8) 3 5))))
                (do ((i 0 (fx+ i 1))) ((or (fx>= i g-take) (fx>= n lim)))
                  (when (add-node! 0 (s32vector-ref g-closed-buf i))
                    (set! gram-n (fx+ gram-n 1))))))
            ;; 4. Internal spine bifurcation forks (depth >= 1) when slots remain!
            (when (and (not (and neural-spine? has-rec?)) (fx>= spine-len 2) (fx< n lim))
              (do ((si 1 (fx+ si 1))) ((or (fx>= si spine-len) (fx>= n lim)))
                (let* ((s-idx (s32vector-ref spine-nodes si))
                       (p-idx (s32vector-ref out-pars s-idx))
                       (bgs   (mb-pool-query-bigram-branches
                                pool (s32vector-ref out-toks p-idx) (s32vector-ref out-toks s-idx))))
                  (when (and (pair? bgs) (pair? (cdr bgs)))
                    (let ((alt (cadr bgs)))
                      (when (and (s32vector? alt) (fx> (s32vector-length alt) 0))
                        (add-node! s-idx (s32vector-ref alt 0))))))))
            (values n branches gram-n)))))))))

;; ============================================================================
;; 3. Unified Epistemic Wave Session (`R1` + Tree `V ∪ J` + CEGAR + Sparse MoE)
;; ============================================================================

(defstruct epistemic-wave-session
  ((jdrv : jacobi-device-driver) (mb-pool : multi-branch-draft-pool) (suffix-drv : suffix-window-drafter)
   (grammar-opt : :t) (grammar-raw-opt : :t) (grammar-hard-r1? : :boolean)
   (streaming-ast-opt : :t)
   (moe-sparse-opt : :t) (cegar-opt : :t) (eagle-opt : :t) (dflash-opt : :t) (trace-jit-opt : :t) (epistemic-ctx-opt : :t) (entropy-gov : entropy-tree-governor)
   (v-toks-buf : :s32vector) (v-pars-buf : :s32vector) (r1-probe-buf : :s32vector) (r1-sync-buf : :s32vector)
   (pending-r1-len : :fixnum) (r1-closed-s32 : :s32vector) (r1-mask-u32 : :u32vector) (r1-mask-buf-id : :fixnum)
   (meta4 : :u32vector) (prev2-tok : :fixnum) (prev1-tok : :fixnum) (step-seed : :fixnum)
   (turn-tokens-emitted : :fixnum) (accept-streak : :fixnum) (df-block-streak : :fixnum) (df-skip-rem : :fixnum)
   (last-eagle-obs : :flonum) (last-eagle-el : :flonum)
   ;; Unified POO-parameterized zero-regret online MoE suffix/context ms/tok ROI gate
   (sx-roi-gate : speculative-roi-gate)
   ;; Three-Pillar POO Lazy Hash-Memoized Collapse Frontier Cache (`CP-1`..`CP-5`)
   (frontier-cache : collapse-frontier-cache)
   ;; Persistent Metal PSO compile latch (`FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean` Thms 11-12):
   ;; isolates ONLY the first-ever `B >= 2` cold Metal PSO compile from `SpeculativeRoiGate`.
   (mtp-b2-compiled? : :boolean)
   ;; `SMH-2a`: Turn-start Layer-0 residency & single-shot mid-turn canary wake latch (`<= 1` per turn).
   (turn-start-hot0 : :fixnum)
   (mtp-midturn-wake-used? : :boolean)
   ;; Telemetry
   (total-waves : :fixnum) (total-tokens : :fixnum) (r1-hard-waves : :fixnum) (r1-forced-tokens : :fixnum)
   (r1-fused-waves : :fixnum) (r1-fused-spec-bonus : :fixnum) (r1-closed-masked-steps : :fixnum)
   (r0-cst-waves : :fixnum) (r0-cst-tokens : :fixnum) (tree-branch-waves : :fixnum) (tree-branch-wins : :fixnum)
   (grammar-tree-nodes : :fixnum) (trace-jit-waves : :fixnum) (moe-sparse-b1-steps : :fixnum) (cegar-b1-steps : :fixnum) (g5-tail-flushes : :fixnum)
   ;; Shortlist `B=1` calibration latch (`MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
   ;; snaps `t1-ms-ewma` cleanly on the first warm shortlist `B=1` observation and guards
   ;; against subsequent transient full-vocab `ZeroUlpExact` `B=1` inflation.
   (sl-t1-calibrated? : :boolean)
   ;; Zero-Lag Pre-Commit Silicon Entropy Sync callback (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`)
   ;; plus pre-allocated zero-alloc `B=1` scratch buffers for `gpu-prog-run-step!`.
   (entropy-sync-fn : :t)
   ;; Demand-driven `B == 1` pre-step hook (e.g., Super32 sync strictly on actual `B == 1` waves).
   (b1-prepare-fn : :t)
   (b1-tok1-buf : :s32vector)
   (b1-out1-buf : :s32vector)
   (b1-st4-buf : :u32vector))
  transparent: #t final: #t)

(def (create-epistemic-wave-session (jdrv : jacobi-device-driver)
                                    grammar-opt:      (grammar-opt #f)
                                    grammar-raw-opt:  (grammar-raw-opt #f)
                                    grammar-hard-r1?: (grammar-hard-r1? #f)
                                    moe-sparse-opt:   (moe-sparse-opt #f)
                                    cegar-opt:        (cegar-opt #f)
                                    eagle-opt:        (eagle-opt #f)
                                    dflash-opt:       (dflash-opt #f)
                                    trace-jit-opt:    (trace-jit-opt #f)
                                    epistemic-ctx-opt: (epistemic-ctx-opt #f)
                                    pool-cap:         (pool-cap : :fixnum := +mb-pool-default-cap+))
  => epistemic-wave-session
  (let* ((prog (jacobi-device-driver-prog jdrv))
         (mbuf (with-catch (lambda (e) (display-exception e (host-console-error-port)) -1)
                 (lambda () (gpu-prog-alloc-raw-buf! prog 256 0)))))
    (make-epistemic-wave-session
      jdrv (create-multi-branch-draft-pool pool-cap) (create-suffix-window-drafter)
      (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) grammar-opt)
      (and (lr-structural-oracle? grammar-raw-opt) grammar-raw-opt)
      (and grammar-hard-r1? #t)
      #f
      (and (moe-certified-sparse-driver? moe-sparse-opt) moe-sparse-opt)
      (and (cegar-exit-session? cegar-opt) cegar-opt)
      (and (eagle-tree-draft-engine? eagle-opt) eagle-opt)
      (and (dflash-block-engine? dflash-opt) dflash-opt)
      (and (trace-jit-wave-bridge? trace-jit-opt) trace-jit-opt)
      (and (epistemic-context-wave-bridge? epistemic-ctx-opt) epistemic-ctx-opt)
      (create-entropy-tree-governor 2380000000.0
                                    (jacobi-device-driver-has-moe? jdrv)
                                    (jacobi-device-driver-has-rec? jdrv))
      (make-s32vector 32 0) (make-s32vector 32 -1) (make-s32vector 64 0) (make-s32vector 65 0) 0
      (make-s32vector 64 0) (make-u32vector 64 0) (if (fixnum? mbuf) mbuf -1) (make-u32vector 4 0)
      -1 -1 1 0 0 0 0 0.0 0.0
      (make-speculative-roi-gate-from-policy
        (if (and (jacobi-device-driver-has-moe? jdrv) (jacobi-device-driver-has-rec? jdrv))
          OverramSuffixSpeculativeRoiPolicy.
          SuffixSpeculativeRoiPolicy.))
      (create-collapse-frontier-cache 'epistemic-wave-frontier)
      #f
      0 #f
      0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
      #f
      #f #f (make-s32vector 1 0) (make-s32vector 1 -1) (make-u32vector 4 0))))

(def (pb-session-attach-grammar! (sess : epistemic-wave-session) grammar-opt (hard-r1? : :boolean := #f) (raw-opt #f)) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.grammar-opt (and grammar-opt (StructuralGrammarOracleIface? grammar-opt) grammar-opt))
    (set! s.grammar-raw-opt (and (lr-structural-oracle? raw-opt) raw-opt))
    (set! s.grammar-hard-r1? hard-r1?)) (void))

(def (pb-session-attach-streaming-ast! (sess : epistemic-wave-session) ast-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.streaming-ast-opt (and (streaming-ast-drafter? ast-opt) ast-opt))) (void))

(def (pb-session-attach-eagle! (sess : epistemic-wave-session) eagle-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.eagle-opt (and (eagle-tree-draft-engine? eagle-opt) eagle-opt))) (void))

(def (pb-session-attach-dflash! (sess : epistemic-wave-session) dflash-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.dflash-opt (and (dflash-block-engine? dflash-opt) dflash-opt))) (void))

(def (pb-session-attach-trace-jit! (sess : epistemic-wave-session) tj-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.trace-jit-opt (and (trace-jit-wave-bridge? tj-opt) tj-opt))) (void))
(def (pb-session-attach-epistemic-context! (sess : epistemic-wave-session) ec-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.epistemic-ctx-opt (and (epistemic-context-wave-bridge? ec-opt) ec-opt))) (void))

(def (pb-session-attach-entropy-sync! (sess : epistemic-wave-session) fn-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.entropy-sync-fn (and (procedure? fn-opt) fn-opt))) (void))

(def (pb-session-attach-b1-prepare! (sess : epistemic-wave-session) fn-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.b1-prepare-fn (and (procedure? fn-opt) fn-opt))) (void))

(def (pb-session-discard-pending-r1! (sess : epistemic-wave-session)) => :fixnum
  (using (s sess :- epistemic-wave-session)
    (let ((n s.pending-r1-len)) (set! s.pending-r1-len 0) n)))

(def (pb-session-flush! (sess : epistemic-wave-session) (force-moe-kv? : :boolean := #f)) => :fixnum
  (using (s sess :- epistemic-wave-session)
    (let ((fl (if (and s.cegar-opt (cegar-exit-has-pending-tail? s.cegar-opt))
                (let ((n (cegar-canonical-flush-before-r1-or-wave! s.cegar-opt)))
                  (when (fx> n 0) (set! s.g5-tail-flushes (fx+ s.g5-tail-flushes 1)))
                  n)
                0)))
      (when (fx> s.pending-r1-len 0)
        (let ((n s.pending-r1-len))
          (set! s.pending-r1-len 0)
          (gpu-prog-sync-forced-span!
            (jacobi-device-driver-prog s.jdrv) (jacobi-device-driver-tenc s.jdrv) s.r1-sync-buf n 0)
          (when s.dflash-opt (dflash-engine-sync-prefill-context! s.dflash-opt))))
      ;; ADR-0246 RB-8E/BT-8E: never pay eager short-burst MoE KV flush (< 12 dirty tokens) mid-turn!
      (when (and s.moe-sparse-opt
                 (fx> (moe-certified-sparse-driver-dirty-sparse-hits s.moe-sparse-opt) 0)
                 (or force-moe-kv?
                     (fx>= (moe-certified-sparse-driver-dirty-count s.moe-sparse-opt) 12)))
        (moe-sparse-flush-dirty-kv! s.moe-sparse-opt))
      fl)))

(def (pb-session-reset! (sess : epistemic-wave-session) (init-budget : :fixnum := 1)) => :void
  (using (s sess :- epistemic-wave-session)
    (pb-session-flush! s)
    (jacobi-device-driver-reset! s.jdrv init-budget)
    (mb-pool-reset! s.mb-pool)
    (suffix-drafter-reset! s.suffix-drv)
    (when s.grammar-opt (StructuralGrammarOracleIface-reset-oracle! s.grammar-opt))
    (when s.moe-sparse-opt (moe-sparse-driver-reset-stats! s.moe-sparse-opt))
    (when s.cegar-opt (cegar-exit-reset! s.cegar-opt))
    (when s.eagle-opt (eagle-engine-reset-draft-kv! s.eagle-opt))
    (when s.dflash-opt (dflash-engine-reset! s.dflash-opt))
    (when s.trace-jit-opt (trace-jit-bridge-reset-context! s.trace-jit-opt))
    (when s.epistemic-ctx-opt (epistemic-context-bridge-clear-corpus! s.epistemic-ctx-opt))
    (entropy-governor-reset! s.entropy-gov)
    (collapse-frontier-await-corpus-seed! s.frontier-cache)
    (collapse-frontier-clear-corpus-seed-sig! s.frontier-cache)
    (collapse-frontier-cache-patch-corpus! s.frontier-cache reason: 'session-reset)
    (collapse-frontier-cache-patch-regime! s.frontier-cache reason: 'session-reset)
    (set! s.pending-r1-len 0) (set! s.prev2-tok -1) (set! s.prev1-tok -1) (set! s.step-seed 1)
    (set! s.turn-start-hot0 0) (set! s.mtp-midturn-wake-used? #f)
    (set! s.turn-tokens-emitted 0) (set! s.accept-streak 0) (set! s.df-block-streak 0) (set! s.df-skip-rem 0) (speculative-roi-gate-reset! s.sx-roi-gate) (set! s.total-waves 0) (set! s.total-tokens 0)
    (set! s.r1-hard-waves 0) (set! s.r1-forced-tokens 0) (set! s.r1-fused-waves 0) (set! s.r1-fused-spec-bonus 0)
    (set! s.r1-closed-masked-steps 0) (set! s.r0-cst-waves 0) (set! s.r0-cst-tokens 0)
    (set! s.tree-branch-waves 0) (set! s.tree-branch-wins 0) (set! s.grammar-tree-nodes 0)
    (set! s.trace-jit-waves 0) (set! s.moe-sparse-b1-steps 0) (set! s.cegar-b1-steps 0) (set! s.g5-tail-flushes 0)
    (set! s.sl-t1-calibrated? #f))
  (void))

(def (pb-session-begin-turn! (sess : epistemic-wave-session)) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.turn-tokens-emitted 0) (set! s.accept-streak 0) (set! s.df-block-streak 0) (set! s.df-skip-rem 0)
    (let* ((d     s.jdrv)
           (prog  (jacobi-device-driver-prog d))
           (pdrv  (and prog (pre-wired-expert-slab-driver-for-prog prog)))
           (over? (if (pre-wired-expert-slab-driver? pdrv)
                    (not (pre-wired-expert-slab-driver-inram-strided? pdrv))
                    (and (jacobi-device-driver-has-moe? d) (jacobi-device-driver-has-rec? d))))
           (pool  (and (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-pool pdrv)))
           (n-exp (if (pre-wired-pool-state? pool)
                    (pre-wired-pool-state-n-experts (:- pool pre-wired-pool-state))
                    0))
           (stg   (and (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-staging pdrv)))
           (hot0  (if (pre-wired-transient-staging? stg)
                    (pre-wired-transient-layer-live-hot stg 0)
                    0))
           (imp?  (speculative-roi-overram-residency-improved? hot0 n-exp 75))
           (spl?  (and (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv)))
           (mwrm? (gpu-prog-mtp-warm? prog))
           (mimp? (or imp?
                      (and (SubMsDraftSlotIface? (jacobi-lookahead-planner-sub-ms-slot-opt (jacobi-device-driver-planner d)))
                           (mtp-overram-b2-turn-admissible? over? spl? mwrm? #t hot0 n-exp))))
           (sx-sk (speculative-roi-gate-skip-rem s.sx-roi-gate))
           (mt-sk (speculative-roi-gate-skip-rem (jacobi-device-driver-mtp-roi-gate d))))
      (set! s.turn-start-hot0 hot0)
      (set! s.mtp-midturn-wake-used? #f)
      (speculative-roi-gate-begin-turn-with-peer! s.sx-roi-gate over? imp? mt-sk)
      (jacobi-device-begin-turn-mtp-roi-gate!
        d over? mimp? (if mimp? 0 sx-sk)
        (if prog (:- (gpu-prog-pos prog) :fixnum) -1))
      (when (jacobi-device-driver-b1-recal-pending? d)
        (entropy-governor-invalidate-t1! s.entropy-gov)
        (set! s.sl-t1-calibrated? #f)))
    (when s.dflash-opt (dflash-engine-reset-roi-gate! s.dflash-opt))
    (when s.eagle-opt (eagle-engine-invalidate-taps! s.eagle-opt))
    (collapse-frontier-cache-patch-corpus! s.frontier-cache reason: 'begin-turn)) (void))

(def (pb-session-seed-tokens! (sess : epistemic-wave-session) toks) => :fixnum
  (using (s sess :- epistemic-wave-session)
    (collapse-frontier-await-corpus-seed! s.frontier-cache)
    (collapse-frontier-clear-corpus-seed-sig! s.frontier-cache)
    (let* ((vec (any-seq->s32 toks)) (n (s32vector-length vec)))
      (set! s.turn-tokens-emitted 0) (set! s.accept-streak 0) (set! s.df-block-streak 0) (set! s.df-skip-rem 0)
      (when s.eagle-opt (eagle-engine-invalidate-taps! s.eagle-opt))
      (jacobi-device-seed-tokens! s.jdrv vec)
      (suffix-drafter-seed-tokens! s.suffix-drv vec)
      (when s.trace-jit-opt (trace-jit-bridge-seed-tokens! s.trace-jit-opt vec #t))
      (when s.epistemic-ctx-opt (epistemic-context-bridge-seed-prompt! s.epistemic-ctx-opt vec clear-prev?: #f))
      (let ((ins (mb-pool-seed-tokens! s.mb-pool vec)))
        (when (fx>= n 3) (set! s.prev2-tok (s32vector-ref vec (fx- n 3))))
        (when (fx>= n 2) (set! s.prev1-tok (s32vector-ref vec (fx- n 2))))
        (collapse-frontier-cache-patch-corpus! s.frontier-cache reason: 'seed-tokens)
        ins))))

;; `PO-1`: GPU-prefill-overlapped Chase-Lev `WSDeque` disjoint corpus seeding.
;; Materializes ONE shared immutable `s32vector`, sets `prev2-tok`/`prev1-tok`
;; immediately on the caller thread, and dispatches the 4 strictly disjoint CPU
;; corpus indexers (`jacobi` ⊥ `suffix` ⊥ `mb-pool` ⊥ `trace-jit+ec`) across
;; native Scheme Actors (failing closed synchronously inside any commit barrier!).
(def (pb-session-seed-tokens-async! (sess : epistemic-wave-session) toks (prefix-len : :fixnum := -1)) => :boolean
  (using (s sess :- epistemic-wave-session)
    (let* ((raw (any-seq->s32 toks))
           (rn  (s32vector-length raw))
           (n   (if (and (fx>= prefix-len 0) (fx< prefix-len rn)) prefix-len rn))
           (vec (if (fx= n rn)
                  raw
                  (let ((sub (make-s32vector n 0)))
                    (do ((i 0 (fx+ i 1))) ((fx>= i n) sub)
                      (s32vector-set! sub i (s32vector-ref raw i))))))
           (sig (collapse-corpus-seed-signature vec)))
      (set! s.turn-tokens-emitted 0) (set! s.accept-streak 0) (set! s.df-block-streak 0) (set! s.df-skip-rem 0)
      (when s.eagle-opt (eagle-engine-invalidate-taps! s.eagle-opt))
      (when (fx>= n 3) (set! s.prev2-tok (s32vector-ref vec (fx- n 3))))
      (when (fx>= n 2) (set! s.prev1-tok (s32vector-ref vec (fx- n 2))))
      (collapse-frontier-cache-patch-corpus! s.frontier-cache reason: 'seed-tokens-async)
      (if (fx<= n 0)
        #f
        (let ((jdrv s.jdrv)
              (sdrv s.suffix-drv)
              (mp   s.mb-pool)
              (tj   s.trace-jit-opt)
              (ecb  s.epistemic-ctx-opt))
          (collapse-frontier-seed-corpus-async!
            s.frontier-cache n sig
            (vector
              (lambda () (jacobi-device-seed-tokens! jdrv vec))
              (lambda () (suffix-drafter-seed-tokens! sdrv vec))
              (lambda () (mb-pool-seed-tokens! mp vec))
              (lambda ()
                (when tj (trace-jit-bridge-seed-tokens! tj vec #t))
                (when ecb (epistemic-context-bridge-seed-prompt! ecb vec clear-prev?: #f))))))))))

(def (pb-session-await-seed! (sess : epistemic-wave-session)) => :void
  (using (s sess :- epistemic-wave-session)
    (collapse-frontier-await-corpus-seed! s.frontier-cache))
  (void))

(def (pb-session-seed-sig-matches? (sess : epistemic-wave-session) toks) => :boolean
  (using (s sess :- epistemic-wave-session)
    (let* ((vec (any-seq->s32 toks))
           (sig (collapse-corpus-seed-signature vec)))
      (collapse-frontier-corpus-seed-sig-matches? s.frontier-cache sig))))

(def (pb-session-seed-delta-tokens! (sess : epistemic-wave-session) full-toks (start-idx : :fixnum)) => :fixnum
  (using (s sess :- epistemic-wave-session)
    (collapse-frontier-await-corpus-seed! s.frontier-cache)
    (collapse-frontier-clear-corpus-seed-sig! s.frontier-cache)
    (let* ((vec (any-seq->s32 full-toks)) (n (s32vector-length vec)) (lo (fxmax 0 (fxmin n start-idx))))
      (set! s.turn-tokens-emitted 0) (set! s.accept-streak 0)
      (when s.eagle-opt (eagle-engine-invalidate-taps! s.eagle-opt))
      (do ((i lo (fx+ i 1))) ((fx>= i n))
        (suffix-drafter-observe-token! s.suffix-drv (s32vector-ref vec i)))
      (when s.trace-jit-opt (trace-jit-bridge-seed-tokens! s.trace-jit-opt vec #t))
      (when s.epistemic-ctx-opt (epistemic-context-bridge-seed-prompt! s.epistemic-ctx-opt vec clear-prev?: #f))
      (let ((ins (mb-pool-seed-delta-tokens! s.mb-pool vec lo)))
        (when (fx>= n 3) (set! s.prev2-tok (s32vector-ref vec (fx- n 3))))
        (when (fx>= n 2) (set! s.prev1-tok (s32vector-ref vec (fx- n 2))))
        (collapse-frontier-cache-patch-corpus! s.frontier-cache reason: 'seed-delta-tokens)
        ins))))

(def (%pb-snapshot-aux-branch (src : :symbol) (toks : :s32vector) (pars : :s32vector)
                              (n : :fixnum) (br : :fixnum) (ml : :fixnum) (tj? : :boolean))
  (if (fx<= n 1)
    #f
    (let ((tv (make-s32vector n 0))
          (pv (make-s32vector n -1)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n) (make-collapse-aux-branch src tv pv n br ml tj?))
        (s32vector-set! tv i (s32vector-ref toks i))
        (s32vector-set! pv i (s32vector-ref pars i))))))

;; `PO-4`: Extract true Shannon next-wave bonus anchors `F_next(V) = {top1(eff-vc)} U {top2(1..3)}`
;; from immutable `dflash.host-toks` (falling back to speculative tree nodes when DFlash is inactive)
;; and pre-hydrate them on Chase-Lev `WSDeque` Actors while the exclusive Metal verify ticket runs!
(def (%pb-launch-gpu-inflight-frontier! (s : epistemic-wave-session) (eff-vc : :fixnum) (wave-cap : :fixnum)) => :void
  (let* ((lim   (fxmin eff-vc (fxmin (s32vector-length s.v-toks-buf) (s32vector-length s.v-pars-buf))))
         (df-raw (if s.dflash-opt
                   (dflash-engine-peek-frontier-anchors
                     s.dflash-opt s.v-toks-buf s.v-pars-buf eff-vc s.prev1-tok s.prev2-tok)
                   '()))
         (specs (if (and (pair? df-raw) (pair? (cdr df-raw)))
                  (map (lambda (v)
                         (let ((anc (:- (vector-ref v 0) :fixnum))
                               (p1  (:- (vector-ref v 1) :fixnum))
                               (p2  (:- (vector-ref v 2) :fixnum)))
                           (vector anc (collapse-frontier-ctx-hash p2 p1 anc 0) p1 p2)))
                       df-raw)
                  (let lp ((k 1 :- :fixnum) (acc '()) (seen '()) (cnt 0 :- :fixnum))
                    (if (or (fx>= k lim) (fx>= cnt 4))
                      (reverse acc)
                      (let ((anc (s32vector-ref s.v-toks-buf k)))
                        (if (or (fx< anc 0) (memv anc seen))
                          (lp (fx+ k 1) acc seen cnt)
                          (let* ((par (s32vector-ref s.v-pars-buf k))
                                 (p1  (if (and (fx>= par 0) (fx< par lim)) (s32vector-ref s.v-toks-buf par) s.prev1-tok))
                                 (pp  (if (and (fx> par 0) (fx< par lim)) (s32vector-ref s.v-pars-buf par) -1))
                                 (p2  (if (and (fx>= pp 0) (fx< pp lim)) (s32vector-ref s.v-toks-buf pp) s.prev1-tok))
                                 (ch  (collapse-frontier-ctx-hash p2 p1 anc 0)))
                            (lp (fx+ k 1) (cons (vector anc ch p1 p2) acc) (cons anc seen) (fx+ cnt 1))))))))))
    (when (and (pair? specs) (pair? (cdr specs)))
      (let ((sdrv s.suffix-drv)
            (mp   s.mb-pool)
            (cap  (fxmax 2 (fxmin 8 wave-cap))))
        (collapse-frontier-prefetch-async!
          s.frontier-cache specs
          (lambda ((anc : :fixnum) (ch : :fixnum) (p1 : :fixnum) (p2 : :fixnum))
            (let* ((st (make-s32vector cap 0))
                   (sp (make-s32vector cap -1))
                   (sx-b (let-values (((sn sml) (suffix-drafter-peek-readonly! sdrv p2 p1 anc st sp cap)))
                           (if (fx> sn 1)
                             (make-collapse-aux-branch 'suffix st sp sn 0 sml #f)
                             #f)))
                   (mb-ch (mb-pool-peek-chain-readonly mp p2 p1 anc))
                   (mb-b  (if (and (s32vector? mb-ch) (fx> (s32vector-length mb-ch) 0))
                            (let* ((take (fxmin (fx- cap 1) (s32vector-length mb-ch)))
                                   (mt   (make-s32vector (fx+ 1 take) 0))
                                   (mpv  (make-s32vector (fx+ 1 take) -1)))
                              (s32vector-set! mt 0 anc)
                              (s32vector-set! mpv 0 -1)
                              (do ((j 0 (fx+ j 1))) ((fx>= j take) (make-collapse-aux-branch 'mb-pool mt mpv (fx+ 1 take) 0 2 #f))
                                (s32vector-set! mt (fx+ 1 j) (s32vector-ref mb-ch j))
                                (s32vector-set! mpv (fx+ 1 j) j)))
                            #f))
                   (prim  (or sx-b mb-b))
                   (xtra  (if (and sx-b mb-b) (list mb-b) '())))
              (make-collapse-frontier-entry anc ch prim xtra)))))))
  (void))

(def (%pb-record-emitted! (s : epistemic-wave-session) (cur-tok : :fixnum) (out-accepted : :s32vector) (n-acc : :fixnum)
                          (grammar-adv-from : :fixnum := 0) (tj-hit? : :boolean := #f)) => :void
  (collapse-frontier-await-prefetch! s.frontier-cache)
  (collapse-frontier-await-corpus-seed! s.frontier-cache)
  (collapse-frontier-clear-corpus-seed-sig! s.frontier-cache)
  (when (fx> n-acc 0)
    (set! s.turn-tokens-emitted (fx+ s.turn-tokens-emitted n-acc))
    (when s.trace-jit-opt
      (trace-jit-bridge-observe-committed! s.trace-jit-opt cur-tok out-accepted n-acc tj-hit? (and (jacobi-device-driver-quotient-opt s.jdrv) #t)))
    (when (fx= (multi-branch-draft-pool-ring-len s.mb-pool) 0) (mb-pool-observe-token! s.mb-pool cur-tok))
    (when (fx= (suffix-window-drafter-len s.suffix-drv) 0) (suffix-drafter-observe-token! s.suffix-drv cur-tok))
    (let ((old-p1 s.prev1-tok))
      (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
        (let ((tk (s32vector-ref out-accepted i)))
          (mb-pool-observe-token! s.mb-pool tk) (suffix-drafter-observe-token! s.suffix-drv tk)
          (when (and s.grammar-opt (fx>= i grammar-adv-from)) (StructuralGrammarOracleIface-advance-token! s.grammar-opt tk))))
      (cond
        ((fx= n-acc 1) (set! s.prev2-tok old-p1) (set! s.prev1-tok cur-tok))
        ((fx= n-acc 2) (set! s.prev2-tok cur-tok) (set! s.prev1-tok (s32vector-ref out-accepted 0)))
        (else (set! s.prev2-tok (s32vector-ref out-accepted (fx- n-acc 3))) (set! s.prev1-tok (s32vector-ref out-accepted (fx- n-acc 2)))))))
  (void))

(def (%pb-upload-r1-shortlist! (s : epistemic-wave-session) prog (n-cl : :fixnum)) => :void
  (do ((i 0 (fx+ i 1))) ((fx>= i n-cl))
    (u32vector-set! s.r1-mask-u32 i (s32vector-ref s.r1-closed-s32 i)))
  (gpu-prog-write-u32! prog s.r1-mask-buf-id 0 s.r1-mask-u32 n-cl)
  (void))

(def (%pb-sx-roi-admit? (s : epistemic-wave-session)) => :boolean
  (speculative-roi-gate-admit? s.sx-roi-gate #t))

(def (%pb-sx-roi-observe! (s : epistemic-wave-session) (n-acc : :fixnum) (w-ms : :flonum)
                          (cold-tape? : :boolean) (proposed-width : :fixnum := 4)) => :void
  (let ((t1-ms (entropy-tree-governor-t1-ms-ewma s.entropy-gov)))
    (when (fl> t1-ms 1.0)
      (speculative-roi-gate-observe!
        s.sx-roi-gate #t n-acc 0.0 w-ms 0.0 t1-ms cold-tape? #t proposed-width)))
  (void))

;; Pure Lean-bound isolated `B=1` GPU step duration in microseconds (`>= 1000.0` us = 1 ms),
;; invariant to pre-step DFlash `eblk` draft, FIFO drain, or `pb-session-flush!` latency
;; (`LiveGovernanceSunkCostTriParityAndTauStepSafety.lean` Theorems 1-3).
(def (b1-isolated-wave-us (t-b1-0-us : :flonum) (t-b1-1-us : :flonum)) => :flonum
  (flmax 1000.0 (fl- t-b1-1-us t-b1-0-us)))

(def (%pb-finish-b1-step! (s : epistemic-wave-session) (cur-tok : :fixnum)
                          (out-accepted : :s32vector) (nt : :fixnum) (t0 : :flonum)
                          (cold-tape? : :boolean := #f)
                          (isolated-b1-us : :flonum := -1.0)
                          (t1-cal-mode : :symbol := 'auto)) => :void
  (let* ((w-us   (if (fl> isolated-b1-us 0.0)
                   (flmax 1000.0 isolated-b1-us)
                   (flmax 1.0 (fl- (%now-us) t0))))
         (b1-ms  (if (fl> isolated-b1-us 0.0)
                   (fl/ w-us 1000.0)
                   (flmax 1.0 (fl- (fl/ w-us 1000.0) s.last-eagle-obs)))))
    (s32vector-set! out-accepted 0 nt)
    (when s.eagle-opt (eagle-engine-commit-wave! s.eagle-opt #f out-accepted 1))
    (when s.dflash-opt (dflash-engine-commit-wave! s.dflash-opt 1 #f nt))
    (when s.epistemic-ctx-opt (epistemic-context-bridge-observe-committed! s.epistemic-ctx-opt 1 out-accepted 1))
    (%pb-record-emitted! s cur-tok out-accepted 1)
    (jacobi-device-observe-external-tokens! s.jdrv cur-tok out-accepted 1 w-us cold-tape?)
    (cond
      ((eq? t1-cal-mode 'seed)
       (entropy-governor-seed-t1! s.entropy-gov b1-ms)
       (entropy-governor-observe-wave! s.entropy-gov 1 1 b1-ms s.last-eagle-obs 0.0))
      ((eq? t1-cal-mode 'ewma)
       (entropy-governor-observe-wave! s.entropy-gov 1 1 b1-ms s.last-eagle-obs))
      ((eq? t1-cal-mode 'skip)
       (unless cold-tape?
         (entropy-governor-observe-wave! s.entropy-gov 1 1 b1-ms s.last-eagle-obs 0.0)))
      (else
       (unless cold-tape?
         (entropy-governor-observe-wave!
           s.entropy-gov 1 1 b1-ms s.last-eagle-obs))))
    (set! s.last-eagle-obs 0.0) (set! s.last-eagle-el 0.0)
    (set! s.accept-streak 0)
    (set! s.total-waves (fx+ s.total-waves 1))
    (set! s.total-tokens (fx+ s.total-tokens 1)))
  (void))

;; Pure Lean-bound First-Ever `B >= 2` Cold Metal PSO Compile Isolation
;; (`FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean` Theorems 11-12):
;; Isolates the first cold PSO compilation wave (`b2-compiled-yet? = #f`) as `roi-cold? = #t`
;; so it never trips 128-wave Over-RAM ROI cooldown, while keeping subsequent recurring
;; Over-RAM MoE+GDN slab-miss cold waves visible (`roi-cold? = #f`).
(def (mtp-effective-roi-cold?
       (cold-tape? : :boolean)
       (has-m? : :boolean)
       (has-r? : :boolean)
       (b2-compiled-yet? : :boolean)) => :boolean
  (and cold-tape?
       (or (not b2-compiled-yet?)
           (not (and has-m? has-r?)))))

;; Live Six-Guard `R0` Incremental CST Reuse Fast-Path (`0` DRAM per reused token!).
;; Enforces Gap `G5` canonical flush and commits verified span in ONE AMX wave.
(def (pb-session-try-r0-cst-reuse! (sess : epistemic-wave-session)
                                   receipt pinned-snapshot asp-overlay
                                   (cur-tok : :fixnum)
                                   (out-accepted : :s32vector)
                                   (max-emit : :fixnum := 32))
  (using (s sess :- epistemic-wave-session)
    (let* ((d       s.jdrv)
           (prog    (jacobi-device-driver-prog d))
           (tenc    (jacobi-device-driver-tenc d))
           (room    (fxmax 1 (fxmin max-emit (fxmin (s32vector-length out-accepted)
                                                    (fx- (gpu-prog-max-seq prog) (gpu-prog-pos prog))))))
           (t0      (%now-us)))
      (pb-session-flush! s)
      (let-values (((n-em nanf why reused-m)
                    (execute-r0-six-guard-cst-span!
                      prog tenc receipt pinned-snapshot asp-overlay
                      cur-tok out-accepted s.r1-sync-buf room)))
        (if (or (fx<= n-em 0) (fx> nanf 0))
          (values 0 nanf why)
          (let ((w-us (flmax 1.0 (fl- (%now-us) t0))))
            (when s.dflash-opt (dflash-engine-sync-prefill-context! s.dflash-opt))
            (%pb-record-emitted! s cur-tok out-accepted n-em)
            (jacobi-device-observe-external-tokens! d cur-tok out-accepted n-em w-us)
            (set! s.r0-cst-waves (fx+ s.r0-cst-waves 1))
            (set! s.r0-cst-tokens (fx+ s.r0-cst-tokens reused-m))
            (set! s.total-waves (fx+ s.total-waves 1))
            (set! s.total-tokens (fx+ s.total-tokens n-em))
            (values n-em 0 'r0-cst-reuse)))))))

;; Execute ONE unified epistemic decode step (`R1` forced stride -> Multi-Branch
;; Tree `V ∪ J` -> Pure-Prose Certified MoE Sparse / CEGAR Early-Exit).
;; Writes committed tokens into `out-accepted[0 .. n-acc-1]` and returns
;; `(values n-acc nan-inf regime-sym)`.
(def (pb-session-step! (sess : epistemic-wave-session)
                       (cur-tok : :fixnum)
                       (out-accepted : :s32vector)
                       (max-emit : :fixnum := 32))
  (using (s sess :- epistemic-wave-session)
    (let* ((d       s.jdrv)
           (prog    (jacobi-device-driver-prog d))
           (tenc    (jacobi-device-driver-tenc d))
           (has-r?  (jacobi-device-driver-has-rec? d))
           (has-m?  (jacobi-device-driver-has-moe? d))
           (pos0    (gpu-prog-pos prog))
           (max-seq (gpu-prog-max-seq prog))
           (room    (fxmax 1 (fxmin max-emit (fxmin (s32vector-length out-accepted) (fx- max-seq pos0)))))
           ;; Silicon Pareto-optimal tree verification ceiling (`P3-10`):
           ;; - Over-RAM MoE (`has-m? && over-m?`): BPAT-optimal narrow batch `<= 3` (`4` on streak >= 2)
           ;;   avoiding `5x` GEMV / multi-expert miss blowup at `B = 7..8`
           ;; - In-RAM GDN (`has-r?`) / MoE (`has-m?`): `8 -> 16` at `streak >= 2`
           ;; - Dense pure-attention AMX: `<= 32`
           (pdrv-w      (and prog (pre-wired-expert-slab-driver-for-prog prog)))
           (over-m?     (and (pre-wired-expert-slab-driver? pdrv-w)
                             (not (pre-wired-expert-slab-driver-inram-strided? pdrv-w))))
           (hw-wave-cap (cond
                          ((and has-m? over-m?) (if (fx>= s.accept-streak 2) 4 3))
                          (has-r? (if (fx>= s.accept-streak 2) 16 8))
                          (has-m? (if (fx>= s.accept-streak 2) 16 8))
                          (else 32)))
           (wave-cap    (fxmin hw-wave-cap room))
           (ring    (multi-branch-draft-pool-ring s.mb-pool))
           (rlen    (multi-branch-draft-pool-ring-len s.mb-pool))
           (tlen    (if (and (fx> rlen 0) (fx= (s32vector-ref ring (fx- rlen 1)) cur-tok))
                      (fx- rlen 1) rlen))
           (t0      (%now-us)))
      ;; Regime 1: `R1` Hard-Certified Zero-DRAM Forced Stride (optionally fused
      ;; with a speculative suffix-tree tail in ONE single GPU wave!).
      (let ((r1-k (if (and s.grammar-opt s.grammar-hard-r1? (fx> room 1))
                    (fxmax 0 (fxmin (fxmin 63 (fx- room 1))
                                    (:- (StructuralGrammarOracleIface-probe-forced-span!
                                          s.grammar-opt cur-tok s.r1-probe-buf 63)
                                        :fixnum)))
                    0)))
        (if (fx> r1-k 0)
          (begin
            ;; Gap G5 Canonical Flush Order: `Tail -> R1-Lazy-Sync -> Wave`!
            (pb-session-flush! s)
            (let-values (((fn spec-n br-n)
                          (if (and (fx< r1-k room) (fx< (fx+ 1 r1-k) wave-cap))
                            (build-fused-r1-suffix-tree!
                              s.suffix-drv ring tlen cur-tok s.r1-probe-buf r1-k
                              s.v-toks-buf s.v-pars-buf wave-cap has-r?)
                            (values 0 0 0))))
              (if (fx> spec-n 0)
                ;; Fused single-wave `R1` forced prefix + speculative suffix tree!
                (let-values (((n-acc nanf _jn _drops)
                              (jacobi-device-exec-wave! d s.v-toks-buf s.v-pars-buf fn out-accepted 0 wave-cap r1-k)))
                  (if (or (fx<= n-acc 0) (fx> nanf 0))
                    (values 0 1 'r1-fused-error)
                    (begin
                      (when s.dflash-opt
                        (let ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d)))
                              (nxt-anc (if (fx> n-acc 0) (s32vector-ref out-accepted (fx- n-acc 1)) -1)))
                          (dflash-engine-commit-wave! s.dflash-opt n-acc acc nxt-anc)))
                      (%pb-record-emitted! s cur-tok out-accepted n-acc)
                      (set! s.r1-hard-waves (fx+ s.r1-hard-waves 1))
                      (set! s.r1-forced-tokens (fx+ s.r1-forced-tokens r1-k))
                      (set! s.r1-fused-waves (fx+ s.r1-fused-waves 1))
                      (set! s.r1-fused-spec-bonus (fx+ s.r1-fused-spec-bonus (fxmax 0 (fx- n-acc (fx+ r1-k 1)))))
                      (when (fx> br-n 0) (set! s.tree-branch-waves (fx+ s.tree-branch-waves 1)))
                      (when (jacobi-device-driver-last-wave-ncmp? d) (set! s.tree-branch-wins (fx+ s.tree-branch-wins 1)))
                      (set! s.total-waves (fx+ s.total-waves 1))
                      (set! s.total-tokens (fx+ s.total-tokens n-acc))
                      (values n-acc 0 'r1-fused-tree))))
                ;; Coalesce ALL consecutive R1 forced segments (e.g. `":` + `"` LCP, or
                ;; pending enum remainder + trailing schema keys `,"backend":...}`) in pure
                ;; CPU (`< 0.01 ms`) before ONE `gpu-prog-sync-forced-span!` + GPU shortlist!
                (begin
                  (s32vector-set! s.r1-sync-buf 0 cur-tok)
                  (let* ((tot-k
                           (let lp-r1 ((acc-k 0) (seg-k r1-k))
                             (do ((i 0 (fx+ i 1))) ((fx>= i seg-k))
                               (let ((ft (s32vector-ref s.r1-probe-buf i)))
                                 (s32vector-set! s.r1-sync-buf (fx+ acc-k (fx+ i 1)) ft)
                                 (s32vector-set! out-accepted (fx+ acc-k i) ft)
                                 (when s.grammar-opt (StructuralGrammarOracleIface-advance-token! s.grammar-opt ft))))
                             (let* ((nk   (fx+ acc-k seg-k))
                                    (remk (fxmin (fx- 63 nk) (fx- room nk)))
                                    (last-ft (s32vector-ref s.r1-probe-buf (fx- seg-k 1)))
                                    (k2   (if (and s.grammar-opt (fx> remk 0))
                                            (fxmax 0 (fxmin remk
                                                            (:- (StructuralGrammarOracleIface-probe-forced-span!
                                                                  s.grammar-opt last-ft s.r1-probe-buf remk)
                                                                :fixnum)))
                                            0)))
                               (if (fx> k2 0) (lp-r1 nk k2) nk))))
                         (acc-done? (and s.grammar-raw-opt (lr-structural-oracle-accepted? s.grammar-raw-opt)))
                         (want-lm?  (and (fx< tot-k room) (not acc-done?)))
                         (sync-n    (if want-lm? (fx+ tot-k 1) tot-k))
                         (lazy-done? (and (not want-lm?) acc-done?))
                         (n-cl      (if (and want-lm? s.grammar-raw-opt (fx>= s.r1-mask-buf-id 0))
                                      (lr-structural-oracle-probe-strict-closed-set! s.grammar-raw-opt s.r1-closed-s32 64)
                                      0))
                         (nt        (cond
                                      (lazy-done?
                                       (set! s.pending-r1-len sync-n)
                                       0)
                                      ((fx> n-cl 0)
                                       (%pb-upload-r1-shortlist! s prog n-cl)
                                       (set! s.r1-closed-masked-steps (fx+ s.r1-closed-masked-steps 1))
                                       (dynamic-wind
                                         (lambda () (graph-tape-set-shortlist! tenc s.r1-mask-buf-id n-cl))
                                         (lambda () (gpu-prog-sync-forced-span! prog tenc s.r1-sync-buf sync-n 1))
                                         (lambda () (graph-tape-clear-shortlist! tenc))))
                                      (else
                                       (gpu-prog-sync-forced-span! prog tenc s.r1-sync-buf sync-n (if want-lm? 1 0))))))
                    (if (fx< nt 0)
                      (values 0 1 'r1-error)
                      (let* ((n-em (if want-lm? (fx+ tot-k 1) tot-k))
                             (w-us (flmax 1.0 (fl- (%now-us) t0))))
                        (when want-lm? (s32vector-set! out-accepted tot-k nt))
                        (when s.eagle-opt
                          (if lazy-done? (eagle-engine-invalidate-taps! s.eagle-opt)
                            (eagle-engine-set-win-slot! s.eagle-opt (if (fx<= sync-n +eagle-max-tap-rows+) (fx- sync-n 1) 0))))
                        (when (and s.dflash-opt (not lazy-done?))
                          (dflash-engine-sync-prefill-context! s.dflash-opt))
                        (%pb-record-emitted! s cur-tok out-accepted n-em tot-k)
                        (jacobi-device-observe-external-tokens! d cur-tok out-accepted n-em w-us)
                        (entropy-governor-observe-wave!
                          s.entropy-gov sync-n n-em (fl/ w-us 1000.0) 0.0 (if lazy-done? 0.0 -1.0))
                        (set! s.r1-hard-waves (fx+ s.r1-hard-waves 1))
                        (set! s.r1-forced-tokens (fx+ s.r1-forced-tokens tot-k))
                        (set! s.total-waves (fx+ s.total-waves 1))
                        (set! s.total-tokens (fx+ s.total-tokens n-em))
                        (values n-em 0 (cond (lazy-done? 'r1-forced-lazy)
                                             ((fx> n-cl 0) 'r1-forced-shortlist)
                                             (else 'r1-forced))))))))))
          ;; Regime 1b: GPU-Native Hard Closed-Set `R1` Shortlist (`|O(C)| > 1`, `< 0.05 ms` LM-Head)!
          (let ((n-cl-direct (if (and s.grammar-hard-r1? s.grammar-raw-opt (fx>= s.r1-mask-buf-id 0))
                               (lr-structural-oracle-probe-strict-closed-set!
                                 s.grammar-raw-opt s.r1-closed-s32 64)
                               0)))
            (if (fx> n-cl-direct 0)
              (begin
                (pb-session-flush! s)
                (%pb-upload-r1-shortlist! s prog n-cl-direct)
                (let ((p-r1 (jacobi-device-driver-planner d)))
                  (when (jacobi-lookahead-planner-sub-ms-slot-opt p-r1)
                    (jacobi-planner-sync-b1-pre! p-r1 cur-tok)))
                (let* ((seed s.step-seed)
                       (rc   (dynamic-wind
                               (lambda () (graph-tape-set-shortlist! tenc s.r1-mask-buf-id n-cl-direct))
                               (lambda () (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 #f))
                               (lambda () (graph-tape-clear-shortlist! tenc)))))
                  (set! s.step-seed (fx+ seed 1))
                  (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                    (values 0 1 'r1-shortlist-error)
                    (let ((nt (u32vector-ref s.meta4 0))
                          (w-us (flmax 1.0 (fl- (%now-us) t0))))
                      (s32vector-set! out-accepted 0 nt)
                      (when s.eagle-opt (eagle-engine-set-win-slot! s.eagle-opt 0))
                      (when s.dflash-opt (dflash-engine-commit-wave! s.dflash-opt 1 '#s32(0) nt))
                      (%pb-record-emitted! s cur-tok out-accepted 1)
                      (jacobi-device-observe-external-tokens! d cur-tok out-accepted 1 w-us)
                      (set! s.r1-closed-masked-steps (fx+ s.r1-closed-masked-steps 1))
                      (set! s.total-waves (fx+ s.total-waves 1))
                      (set! s.total-tokens (fx+ s.total-tokens 1))
                      (values 1 0 'r1-closed-shortlist)))))
              ;; Draft 16K Prefix-Trie Tree `V` (`turn-0?` fast-path; confidence-tiered ramp).
              (let* ((planner (jacobi-device-driver-planner d))
                 (budget  (jacobi-lookahead-planner-lookahead-budget planner))
                 (slot    (jacobi-lookahead-planner-sub-ms-slot-opt planner))
                 (turn-0? (fx= s.turn-tokens-emitted 0))
                 (hot?    (fx> s.accept-streak 0))
                 (cold-cap (ect-moe-cold-probe-batch-cap has-m?)))
            ;; `PO-1` Read-After-Write fence: Wave 0 (`turn-0? = #t`) skips corpus reads
            ;; cleanly (zero TTFT wait!), while Wave >= 1 awaits any overlapped corpus seeding.
            (unless turn-0?
              (collapse-frontier-await-corpus-seed! s.frontier-cache))
            (s32vector-set! s.v-toks-buf 0 cur-tok)
            (s32vector-set! s.v-pars-buf 0 -1)
            ;; `PO-4`: Probe wait-free O(1) POO lazy frontier cache FIRST (~1.4 us)!
            ;; On a fresh suffix frontier hit, bypass serial `suffix-drafter-propose-from-root!`.
            (let* ((pf-branches (if turn-0?
                                  '()
                                  (let-values (((fh? fent) (collapse-frontier-try-ref
                                                             s.frontier-cache cur-tok
                                                             (collapse-frontier-ctx-hash s.prev2-tok s.prev1-tok cur-tok 0))))
                                    (if (and fh? (collapse-frontier-entry? fent))
                                      (let ((p0 (collapse-frontier-entry-primary-opt fent))
                                            (xs (collapse-frontier-entry-extra-list fent)))
                                        (if p0 (cons p0 xs) xs))
                                      '()))))
                   (pf-sx-hit (let lp-sx ((xs pf-branches))
                                (cond ((null? xs) #f)
                                      ((and (collapse-aux-branch? (car xs))
                                            (eq? (collapse-aux-branch-src (car xs)) 'suffix)
                                            (fx> (collapse-aux-branch-len (car xs)) 1))
                                       (car xs))
                                      (else (lp-sx (cdr xs)))))))
            (let-values (((sx-n sx-br sx-ml)
                          (cond
                            (turn-0? (values 1 0 0))
                            (pf-sx-hit
                             (let* ((br (:- pf-sx-hit collapse-aux-branch))
                                    (bn (fxmin wave-cap (collapse-aux-branch-len br)))
                                    (bt (collapse-aux-branch-toks br))
                                    (bp (collapse-aux-branch-pars br)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i bn))
                                 (s32vector-set! s.v-toks-buf i (s32vector-ref bt i))
                                 (s32vector-set! s.v-pars-buf i (s32vector-ref bp i)))
                               (values bn (collapse-aux-branch-branches br) (collapse-aux-branch-match-len br))))
                            (else
                             (suffix-drafter-propose-from-root!
                               s.suffix-drv ring tlen cur-tok 0
                               s.v-toks-buf s.v-pars-buf 1 wave-cap 2 #t cold-cap hot?
                               s.turn-tokens-emitted)))))
              ;; ADR-0246 RB-8A/BT-8A: Entropy-gated cold-probe guard blocks negative-ROI
              ;; high-surprisal probes when calibrated E[L] does not beat live tau(B)!
              (let* ((sx-admit? (and (fx> sx-n 1)
                                     (entropy-governor-admit-cold-probe?
                                       s.entropy-gov sx-ml sx-n hot? #f)))
                     (sx-n-eff  (if sx-admit? sx-n 1))
                     (sx-br-eff (if sx-admit? sx-br 0)))
              (let-values (((fed-win fed-n fed-br tj-hit?)
                            (draft-federation-select-wave!
                              DraftFederationArbiter. s.suffix-drv ring tlen cur-tok
                              sx-n-eff sx-br-eff wave-cap cold-cap hot?
                              s.turn-tokens-emitted s.trace-jit-opt
                              s.v-toks-buf s.v-pars-buf room has-r? has-m?
                              sx-ml-eff: (if sx-admit? sx-ml 0))))
              ;; `CP-4`: Snapshot `fed-aux` BEFORE `epistemic-context` can overwrite `v-toks-buf`
              ;; so BOTH independent branches survive for multi-drafter disjoint grafting!
              (let ((fed-aux (if (and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit)) (fx> fed-n 1))
                               (%pb-snapshot-aux-branch fed-win s.v-toks-buf s.v-pars-buf fed-n fed-br (if sx-admit? sx-ml 0) tj-hit?)
                               #f)))
              (let-values (((ec-n0 ec-br0 ec-ml0 _ec-src)
                            (cond
                              ((and (not turn-0?) (not (eq? fed-win 'suffix)) (not (eq? fed-win 'trace-jit)) s.epistemic-ctx-opt (fx> wave-cap 1))
                               (epistemic-context-bridge-propose-wave! s.epistemic-ctx-opt cur-tok s.v-toks-buf s.v-pars-buf wave-cap))
                              ((and (not turn-0?) (eq? fed-win 'suffix) (fx<= fed-n 3) (fx<= sx-ml 2) s.epistemic-ctx-opt (fx> wave-cap fed-n))
                               (epistemic-context-bridge-propose-if-longer! s.epistemic-ctx-opt cur-tok s.v-toks-buf s.v-pars-buf wave-cap fed-n))
                              (else (values 1 0 0 'none)))))
              (let* ((ec-admit? (and (fx> ec-n0 1)
                                     (entropy-governor-admit-cold-probe?
                                       s.entropy-gov ec-ml0 ec-n0 hot? #f)))
                     (ec-n  (if ec-admit? ec-n0 1))
                     (ec-br (if ec-admit? ec-br0 0))
                     (ec-aux (if (fx> ec-n 1)
                               (%pb-snapshot-aux-branch 'epistemic-ctx s.v-toks-buf s.v-pars-buf ec-n ec-br ec-ml0 #f)
                               #f))
                     (hard-esc? (jacobi-device-hard-escape-active? d))
                     ;; `CP-3`: Wait-free O(1) POO lazy governance snapshot (framed across token commits!).
                     (gov-snap (collapse-frontier-cache-governance-snap
                                 s.frontier-cache
                                 (lambda ()
                                   (let ((df-sp (current-epistemic-collapse-think-oopp-spec)))
                                     (make-collapse-governance-snap
                                       (:- (.@ df-sp dflash-suffix-override-min-len) :fixnum)
                                       (:- (.@ df-sp dflash-verify-cap) :fixnum)
                                       (if has-m? (:- (.@ df-sp dflash-allow-moe-branch) :boolean) #t)
                                       (if has-r? 8 16) has-r? has-m?)))))
                     ;; Grounded Turn-0 Admissible + Pre-Draft Hard-Escape Gate
                     ;; (`hard_escape_preempts_draft_zero_waste_and_zero_poisoning`):
                     ;; NEVER run DFlash/MTP/Suffix proposal on a hard-escape wave (`v-clamped = 1`),
                     ;; eliminating wasted diffusion latency and `emp-p-ewma` poisoning!
                     (df-on?  (and (not hard-esc?)
                                   s.dflash-opt
                                   (dflash-block-engine-has-weights? s.dflash-opt)
                                   (dflash-block-engine-tap-valid? s.dflash-opt)
                                   (or (not turn-0?)
                                       (fx> (dflash-block-engine-ctx-len s.dflash-opt) 0))))
                     (dec-cfg  (collapse-frontier-cache-decoding-cfg
                                 s.frontier-cache
                                 (lambda ()
                                   (project-feature-graph-overrides
                                     (dec.canonical-std-decoding-specs)
                                     (current-epistemic-collapse-think-oopp-spec)))))
                     (df-smin (collapse-governance-snap-df-smin gov-snap))
                     (df-vcap (collapse-governance-snap-df-vcap gov-snap))
                     (df-br?  (collapse-governance-snap-df-br? gov-snap))
                     (df-hw   (collapse-governance-snap-df-hw gov-snap))
                     (df-cd?  (and df-on?
                                   (or (fx> (dflash-block-engine-cooldown-rem s.dflash-opt) 0)
                                       (speculative-roi-gate-in-cooldown? (dflash-block-engine-roi-gate s.dflash-opt)))))
                     (df-pf-hit? (and df-on? (not df-cd?) (dflash-engine-prefetch-hit? s.dflash-opt cur-tok)))
                     (df-cap0 (fxmin (fxmin df-vcap df-hw) room))
                     (df-em   (if df-on? (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (dflash-block-engine-emp-p-ewma s.dflash-opt))) 1000.0))) 0))
                     (tj-pre? (shannon-bpat-cjk-trace-jit-preempts-dflash? (eq? fed-win 'trace-jit) fed-n df-on? df-cd? df-em))
                     (mtp-elig? (and (not hard-esc?) slot (SubMsDraftSlotIface? slot)))
                     ;; Pillar 8B (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 2):
                     ;; Universal M-tile cliff verify-cap + prefetch-preserving aux preemption across
                     ;; `ec` and `suffix`/`trace-jit`, preventing `B=16` (`98-102 ms`) cliff spikes
                     ;; and wasted ready DFlash GPU prefetch discards (`0-ULP` GPU verified).
                     (aux-tau8-m  (if df-on? (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 8) 1000.0))) 2600))
                     (aux-tau16-m (if df-on? (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 16) 1000.0))) 2600))
                     (ec-eff-n    (if (fx> ec-n 1)
                                    (dec.aux-verify-width-cliff-cap ec-n df-cap0 4500 aux-tau8-m aux-tau16-m)
                                    ec-n))
                     (fed-eff-n   (if (fx> fed-n 1)
                                    (dec.aux-verify-width-cliff-cap fed-n df-cap0 (if tj-pre? 9000 4500) aux-tau8-m aux-tau16-m)
                                    fed-n))
                     (sx-cand-ec?
                       (and (dec.aux-preempt-dflash-admissible?
                              ec-eff-n df-cap0 df-on? df-pf-hit? (not df-cd?)
                              (and (fx> ec-eff-n 1)
                                   (or (and (not df-on?) (not mtp-elig?))
                                       (fx>= ec-eff-n df-smin))))
                            (dec.aux-preempt-prefetch-aware?
                              ec-eff-n df-smin df-on? (not df-cd?) df-pf-hit? #f
                              (and (fx> ec-eff-n 1)
                                   (or (and (not df-on?) (not mtp-elig?))
                                       (fx>= ec-eff-n df-smin))))))
                     (sx-cand-fed?
                       (and (dec.aux-preempt-dflash-admissible?
                              fed-eff-n df-cap0 df-on? df-pf-hit? (not df-cd?)
                              (and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit))
                                   (or (and (not df-on?) (not mtp-elig?))
                                       (fx>= fed-eff-n df-smin) tj-pre?)))
                            (dec.aux-preempt-prefetch-aware?
                              fed-eff-n df-smin df-on? (not df-cd?) df-pf-hit? tj-pre?
                              (and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit))
                                   (or (and (not df-on?) (not mtp-elig?))
                                       (fx>= fed-eff-n df-smin) tj-pre?)))))
                     (mtp-draft-us 0.0)
                     (mtp-admitted? #f))
              ;; Demand-driven ROI admission (`UnifiedSpeculativeRoiGateSafety`):
              ;; each drafter's gate is queried ONLY in the branch where it is selected,
              ;; guaranteeing zero cooldown burn on unselected waves and full draft+verify accounting.
              (let-values (((v-n br-cnt g-nodes draft-src)
                            (cond (hard-esc? (values 1 0 0 'none))
                                  ((and sx-cand-ec? (or (not has-m?) (%pb-sx-roi-admit? s)))
                                   (values ec-eff-n (if (fx< ec-eff-n ec-n) 0 ec-br) 0 'other))
                                  ((and sx-cand-fed? (or (not has-m?) (%pb-sx-roi-admit? s)))
                                   (when fed-aux
                                     (do ((i 0 (fx+ i 1))) ((fx>= i fed-eff-n))
                                       (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks fed-aux) i))
                                       (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars fed-aux) i))))
                                   (values fed-eff-n (if (fx< fed-eff-n fed-n) 0 fed-br) 0 'other))
                                  ((and s.eagle-opt (eagle-tree-draft-engine-has-weights? s.eagle-opt) (eagle-tree-draft-engine-tap-valid? s.eagle-opt))
                                   (let-values (((en el _hb) (eagle-engine-propose-tree! s.eagle-opt cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-m? 8 16) room))))
                                     (set! s.last-eagle-el el) (set! s.last-eagle-obs (eagle-tree-draft-engine-last-roll-ms s.eagle-opt)) (values en (if (fx> en 2) 1 0) 0 'other)))
                                  ((and df-on? (dflash-engine-roi-admit? s.dflash-opt))
                                   ;; `CP-4`: Multi-drafter disjoint grafting without shared-buffer clobbering!
                                   ;; Preserves ALL independent auxiliary branches (`ec`, `suffix`/`trace-jit`,
                                   ;; and POO-memoized `frontier-cache` branches) and grafts every disjoint
                                   ;; sibling into spare verification slots `< df-cap` (`0-ULP` GPU verified).
                                   (let* ((aux-ok?    (or (not has-m?) (%pb-sx-roi-admit? s)))
                                          (raw-df-cap (fxmin (fxmin df-vcap df-hw) room))
                                          ;; Pillar 6B: Shannon Hardware-Tile-Cliff Verify-Cap Law (`M_tile = 8` quantum):
                                          ;; keeps speculative tree forks & grafts strictly inside the 1-pass `M=8` tile
                                          ;; quantum (`~53 ms`) instead of crossing `B=8->9` (`~76.5 ms`, `+43.5%` tax),
                                          ;; while still admitting `raw-df-cap` when high-yield exact spans dominate the cliff!
                                          (tau8-m     (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 8) 1000.0))))
                                          (tau16-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 16) 1000.0))))
                                          (base-el-m  (fxmax 1500 (inexact->exact (round (fl* (flmax 1.5 (dflash-block-engine-last-el s.dflash-opt)) 1000.0)))))
                                          (df-cap     (if dec-cfg
                                                        (:- (apply-feature-law dec.DflashDecodingProto.
                                                                               'tile-cliff-verify-cap
                                                                               dec-cfg raw-df-cap base-el-m 350 tau8-m tau16-m)
                                                            :fixnum)
                                                        (dec.tile-cliff-verify-cap raw-df-cap base-el-m 350 tau8-m tau16-m)))
                                          ;; `SG-5` + `SG-8d/e`: Zero-GPU soft-shadow KV-synthesized `:gerbil-parser` forced-skeleton
                                          ;; branch (`hard-r1? = #f`, verified `0-ULP` by target GPU!).
                                          (soft-gram-aux
                                            (if (and s.grammar-opt (not s.grammar-hard-r1?) (fx> df-cap 2))
                                              (let* ((lim (fxmin 15 (fx- df-cap 1)))
                                                     (gk  (fxmax 0 (fxmin lim
                                                                          (:- (if (lr-structural-oracle? s.grammar-raw-opt)
                                                                                (lr-structural-oracle-probe-soft-forced-span!
                                                                                  (:- s.grammar-raw-opt lr-structural-oracle)
                                                                                  s.r1-probe-buf lim)
                                                                                (StructuralGrammarOracleIface-probe-forced-span!
                                                                                  s.grammar-opt cur-tok s.r1-probe-buf lim))
                                                                              :fixnum)))))
                                                (if (fx> gk 0)
                                                  (let* ((bn  (fx+ gk 1))
                                                         (gtv (make-s32vector bn 0))
                                                         (gpv (make-s32vector bn -1)))
                                                    (s32vector-set! gtv 0 cur-tok)
                                                    (s32vector-set! gpv 0 -1)
                                                    (do ((i 0 (fx+ i 1))) ((fx>= i gk))
                                                      (s32vector-set! gtv (fx+ i 1) (s32vector-ref s.r1-probe-buf i))
                                                      (s32vector-set! gpv (fx+ i 1) i))
                                                    (make-collapse-aux-branch 'soft-grammar gtv gpv bn 0 8 #f))
                                                  #f))
                                              #f)))
                                     ;; `SG-3` + Pillar 5: Zero-GPU multi-scope streaming code-AST / symbol-tree
                                          ;; auxiliary branch governed directly by pure Tier-1 `Std.Decoding` laws!
                                          (let-values (((ast-tv ast-pv ast-n ast-ml ast-code? ast-sym? ast-dd)
                                                        (if s.streaming-ast-opt
                                                          (streaming-ast-drafter-propose-rich! s.streaming-ast-opt cur-tok df-cap)
                                                          (values #f #f 0 0 #f #f 0))))
                                            (let* ((ast-aux
                                                     (and (dec.ast-cross-drafter-graft-admissible?
                                                            ast-code? ast-n ast-ml df-cap has-m? ast-sym?)
                                                          (make-collapse-aux-branch 'streaming-ast ast-tv ast-pv ast-n 0 ast-ml #f)))
                                                   (aux-branches
                                                     (append (if soft-gram-aux (list soft-gram-aux) '())
                                                             (if ast-aux (list ast-aux) '())
                                                             (if aux-ok?
                                                               (append (if ec-aux (list ec-aux) '())
                                                                       (if fed-aux (list fed-aux) '())
                                                                       pf-branches)
                                                               '())))
                                                   (raw-gram-n (if soft-gram-aux (collapse-aux-branch-len soft-gram-aux) 0))
                                                   (eff-gram-n (if (and soft-gram-aux
                                                                        (soft-shadow-bypass-dflash-admissible?
                                                                          #t s.grammar-hard-r1? raw-gram-n 6))
                                                                 raw-gram-n
                                                                 (fxmin 5 raw-gram-n)))
                                                   (eff-ast-n  (if ast-aux (collapse-aux-branch-len ast-aux) 0))
                                                   (ast-min    (if dec-cfg
                                                                 (:- (apply-feature-law dec.StreamingAstDecodingProto.
                                                                                        'ast-symbol-preempt-min-len
                                                                                        dec-cfg ast-code? ast-sym? ast-dd df-smin)
                                                                     :fixnum)
                                                                 (dec.ast-symbol-preempt-min-len ast-code? ast-sym? ast-dd df-smin)))
                                                   (copy-aux!
                                                     (lambda (br n)
                                                       (do ((i 0 (fx+ i 1))) ((fx>= i n))
                                                         (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks br) i))
                                                         (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars br) i))))))
                                              ;; Pillar 5A: Pure Tier-1 `Std.Decoding` `multi-drafter-ast-wave-arbitrate`
                                              ;; replaces handwritten preemption & fallback branches (`0-ULP` GPU verified).
                                              (let-values (((pre-win pre-w)
                                                            (dec.multi-drafter-ast-wave-arbitrate
                                                              #f df-cap df-on? df-pf-hit? (not df-cd?) #t
                                                              eff-gram-n eff-ast-n ast-min df-cap)))
                                                (case pre-win
                                                  ((soft-grammar)
                                                   (copy-aux! soft-gram-aux pre-w)
                                                   (values pre-w 0 pre-w 'other))
                                                  ((streaming-ast)
                                                   (copy-aux! ast-aux pre-w)
                                                   (values pre-w 0 pre-w 'other))
                                                  (else
                                                   (let-values (((dn dbr del) (dflash-engine-propose-tree! s.dflash-opt cur-tok s.v-toks-buf s.v-pars-buf df-cap df-br? #f)))
                                                     (set! s.last-eagle-el del)
                                                     (set! s.last-eagle-obs (dflash-block-engine-last-obs-ms s.dflash-opt))
                                                     (if (fx<= dn 1)
                                                       (let-values (((fb-win fb-w)
                                                                     (dec.multi-drafter-ast-wave-arbitrate
                                                                       #f df-cap df-on? df-pf-hit? (not df-cd?) #f
                                                                       raw-gram-n eff-ast-n ast-min 1)))
                                                         (case fb-win
                                                           ((soft-grammar)
                                                            (copy-aux! soft-gram-aux fb-w)
                                                            (values fb-w 0 fb-w 'other))
                                                           ((streaming-ast)
                                                            (copy-aux! ast-aux fb-w)
                                                            (values fb-w 0 fb-w 'other))
                                                           (else
                                                            (cond
                                                              ((and (fx> ec-n 1) aux-ok?)
                                                               (when ec-aux (copy-aux! ec-aux ec-n))
                                                               (values ec-n ec-br 0 'other))
                                                              ((and (or (eq? fed-win 'suffix) (eq? fed-win 'trace-jit)) aux-ok?)
                                                               (when fed-aux (copy-aux! fed-aux fed-n))
                                                               (values fed-n fed-br 0 'other))
                                                              ;; Pillar 7C: Zero-GPU Streaming-AST rescue on DFlash `eblk`
                                                              ;; (`Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 3).
                                                              ((and (s32vector? ast-tv) (s32vector? ast-pv)
                                                                    (dec.ast-dflash-unavailable-rescue-admissible?
                                                                      #f ast-code? ast-sym? ast-n df-cap))
                                                               (let ((rw (dec.ast-rescue-effective-width
                                                                           #f ast-code? ast-sym? ast-n df-cap)))
                                                                 (do ((i 0 (fx+ i 1))) ((fx>= i rw))
                                                                   (s32vector-set! s.v-toks-buf i (s32vector-ref (:- ast-tv :s32vector) i))
                                                                   (s32vector-set! s.v-pars-buf i (s32vector-ref (:- ast-pv :s32vector) i)))
                                                                 (values rw 0 rw 'other)))
                                                              (else (values 1 0 0 'none))))))
                                                       ;; Pillar 5B + 6B: Cross-Drafter Structured Streaming-AST / Symbol-Tree
                                                       ;; Spine-Tip Extension governed by `ast-cross-drafter-extension-budget`
                                                       ;; and `tile-cliff-verify-cap` (only crosses `M=8` cliff if exact gain dominates!).
                                                       (let-values (((en0 _ext-add)
                                                                     (let* ((ext-code? (and s.streaming-ast-opt
                                                                                            (streaming-ast-drafter-in-code? s.streaming-ast-opt)))
                                                                            (ext-dd    (if s.streaming-ast-opt
                                                                                         (streaming-ast-drafter-delim-depth s.streaming-ast-opt)
                                                                                         0))
                                                                            (ext-bud   (if dec-cfg
                                                                                         (:- (apply-feature-law dec.StreamingAstDecodingProto.
                                                                                                                'ast-cross-drafter-extension-budget
                                                                                                                dec-cfg dn raw-df-cap ext-code? ast-sym? ext-dd)
                                                                                             :fixnum)
                                                                                         (dec.ast-cross-drafter-extension-budget
                                                                                           dn raw-df-cap ext-code? ast-sym? ext-dd))))
                                                                       (if (and s.streaming-ast-opt (fx>= dn 4) (fx>= ext-bud 2))
                                                                         (let-values (((tip-i tip-prev tip-tok)
                                                                                       (dflash-find-primary-spine-tip s.v-toks-buf s.v-pars-buf dn)))
                                                                           (if (fx>= tip-i 1)
                                                                             (let-values (((etv elen eml inc?)
                                                                                           (streaming-ast-drafter-propose-from-pair!
                                                                                             s.streaming-ast-opt tip-prev tip-tok ext-bud)))
                                                                               (if (and (s32vector? etv) (fx>= elen 2))
                                                                                 (let* ((ext-cap (if dec-cfg
                                                                                                   (:- (apply-feature-law dec.DflashDecodingProto.
                                                                                                                          'tile-cliff-verify-cap
                                                                                                                          dec-cfg raw-df-cap base-el-m (fx* elen 900) tau8-m tau16-m)
                                                                                                       :fixnum)
                                                                                                   (dec.tile-cliff-verify-cap raw-df-cap base-el-m (fx* elen 900) tau8-m tau16-m)))
                                                                                        (cand-n  (dec.spine-tip-extended-nodes dn elen ext-cap))
                                                                                        (tb-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt dn) 1000.0))))
                                                                                        (te-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt cand-n) 1000.0)))))
                                                                                   (if (fx> cand-n dn)
                                                                                     (dflash-extend-spine-with-aux!
                                                                                       s.v-toks-buf s.v-pars-buf dn tip-i etv elen eml ext-cap tb-m te-m inc?)
                                                                                     (values dn 0)))
                                                                                 (values dn 0)))
                                                                             (values dn 0)))
                                                                         (values dn 0)))))
                                                         (if (and (pair? aux-branches) (fx< en0 df-cap))
                                                           (let-values (((hn hbr _gn)
                                                                         (collapse-frontier-graft-multi-aux!
                                                                           s.frontier-cache s.v-toks-buf s.v-pars-buf
                                                                           en0 dbr aux-branches df-cap)))
                                                             (values hn hbr 0 'dflash))
                                                           (values en0 dbr 0 'dflash))))))))))))
                                  ((and mtp-elig? (jacobi-device-mtp-roi-admit? d #t))
                                   ;; Stage C (`MultiSourceWavefrontCollapseLaw.lean` `C1`..`C3`):
                                   ;; Unify Neural MTP with Zero-GPU `StreamingAstDrafter`, `Episode-Cache`,
                                   ;; `Suffix/Trace-JIT`, and `Frontier-Cache` inside ONE `B <= 8` `Split-Ind` 1-CB wave!
                                   (let* ((pdrv-m     (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                                          (over-m?    (and (pre-wired-expert-slab-driver? pdrv-m)
                                                           (not (pre-wired-expert-slab-driver-inram-strided? pdrv-m))))
                                          (spl-m?     (and (pre-wired-expert-slab-driver? pdrv-m)
                                                           (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv-m)))
                                          (hw-zb-cap  (if has-r? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
                                          (verify-cap (.call RateDistortionContractMixin. wavefront-verify-width-cap
                                                             has-r? spl-m? (not over-m?) room hw-zb-cap))
                                          ;; `SG-5`/`SG-8` -> `MTP` unification: zero-GPU deterministic soft-shadow
                                          ;; grammar forced span (`bn >= 4`, linear chain `<= 8`) bypasses `blk.40` completely!
                                          (soft-gk (if (and s.grammar-opt (not s.grammar-hard-r1?) (fx> verify-cap 3))
                                                     (let ((glim (fxmin 7 (fx- verify-cap 1))))
                                                       (fxmax 0 (fxmin glim
                                                                       (:- (if (lr-structural-oracle? s.grammar-raw-opt)
                                                                             (lr-structural-oracle-probe-soft-forced-span!
                                                                               (:- s.grammar-raw-opt lr-structural-oracle)
                                                                               s.r1-probe-buf glim)
                                                                             (StructuralGrammarOracleIface-probe-forced-span!
                                                                               s.grammar-opt cur-tok s.r1-probe-buf glim))
                                                                           :fixnum))))
                                                     0))
                                          (ast-aux (if (and s.streaming-ast-opt (fx> verify-cap 2))
                                                     (let-values (((atv apv an aml)
                                                                   (streaming-ast-drafter-propose! s.streaming-ast-opt cur-tok verify-cap)))
                                                       (and (fx> an 1)
                                                            (fx>= aml 3)
                                                            (make-collapse-aux-branch 'streaming-ast atv apv an 0 aml #f)))
                                                     #f))
                                          (mtp-aux-branches
                                            (append (if ast-aux (list ast-aux) '())
                                                    (if ec-aux (list ec-aux) '())
                                                    (if fed-aux (list fed-aux) '())
                                                    pf-branches)))
                                     (cond
                                       ((fx>= soft-gk 3)
                                        (let ((gn (fx+ soft-gk 1)))
                                          (s32vector-set! s.v-toks-buf 0 cur-tok)
                                          (s32vector-set! s.v-pars-buf 0 -1)
                                          (do ((i 0 (fx+ i 1))) ((fx>= i soft-gk))
                                            (s32vector-set! s.v-toks-buf (fx+ i 1) (s32vector-ref s.r1-probe-buf i))
                                            (s32vector-set! s.v-pars-buf (fx+ i 1) i))
                                          (values gn 0 gn 'other)))
                                       ;; Zero-GPU high-confidence Streaming-AST preemption (`>= 5` tokens, 0 `blk.40` draft cost!)
                                       ((and ast-aux (fx>= (collapse-aux-branch-len ast-aux) 5))
                                        (let ((an (fxmin verify-cap (collapse-aux-branch-len ast-aux))))
                                          (do ((i 0 (fx+ i 1))) ((fx>= i an))
                                            (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks ast-aux) i))
                                            (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars ast-aux) i)))
                                          (values an 0 an 'other)))
                                       (else
                                        (set! mtp-admitted? #t)
                                        (let* ((tm-d0    (%now-us))
                                               (draft-hw (if (and has-m? has-r? over-m? spl-m?)
                                                           (fxmin 4 verify-cap)
                                                           (mtp-overram-verify-cap has-m? has-r? over-m? verify-cap)))
                                               (h-live   (if (pre-wired-expert-slab-driver? pdrv-m)
                                                           (pre-wired-expert-slab-driver-live-entropy-mbits pdrv-m)
                                                           -1))
                                               (raw-fl-m (if (pre-wired-expert-slab-driver? pdrv-m)
                                                           (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv-m)
                                                           39322))
                                               (ent-roll (if (and has-m? over-m?)
                                                           (:- (.call RateDistortionContractMixin. mtp-rollout-cap
                                                                      raw-fl-m (fx>= h-live 0) h-live 2) :fixnum)
                                                           3))
                                               (mcap     (jacobi-device-mtp-adaptive-width d draft-hw ent-roll)))
                                          (let-values (((vn br gn) (jacobi-build-multibranch-tree-v! s.mb-pool s.prev2-tok s.prev1-tok cur-tok s.v-toks-buf s.v-pars-buf mcap has-r? (and s.grammar-opt (not s.grammar-hard-r1?) s.grammar-opt) slot (fxmax 1 budget))))
                                            (set! mtp-draft-us (flmax 0.0 (fl- (%now-us) tm-d0)))
                                            ;; `C2`: Zero-GPU Streaming-AST Spine-Tip Tail-Extension (`0` extra MTP draft calls!)
                                            (let ((en0
                                                    (if (and s.streaming-ast-opt (fx>= vn 2) (fx< vn verify-cap))
                                                      (let-values (((tip-i tip-prev tip-tok)
                                                                    (dflash-find-primary-spine-tip s.v-toks-buf s.v-pars-buf vn)))
                                                        (if (fx>= tip-i 1)
                                                          (let-values (((etv elen _eml _inc?)
                                                                        (streaming-ast-drafter-propose-from-pair!
                                                                          s.streaming-ast-opt tip-prev tip-tok (fx- verify-cap vn))))
                                                            (let ((add-n (if (s32vector? etv)
                                                                           (.call RateDistortionContractMixin. wavefront-spine-tail-extend-count
                                                                                  vn elen verify-cap)
                                                                           0)))
                                                              (when (fx> add-n 0)
                                                                (let lp-ext ((i 0) (par tip-i))
                                                                  (when (fx< i add-n)
                                                                    (let ((dst (fx+ vn i)))
                                                                      (s32vector-set! s.v-toks-buf dst (s32vector-ref etv i))
                                                                      (s32vector-set! s.v-pars-buf dst par)
                                                                      (lp-ext (fx+ i 1) dst)))))
                                                              (fx+ vn add-n)))
                                                          vn))
                                                      vn)))
                                              ;; `C3`: Zero-GPU Disjoint Multi-Source Aux Grafting into spare slots `< verify-cap`!
                                              (if (and (pair? mtp-aux-branches)
                                                       (fx> (.call RateDistortionContractMixin. wavefront-aux-graft-budget en0 verify-cap) 0))
                                                (let-values (((hn hbr _gn)
                                                              (collapse-frontier-graft-multi-aux!
                                                                s.frontier-cache s.v-toks-buf s.v-pars-buf
                                                                en0 br mtp-aux-branches verify-cap)))
                                                  (values hn hbr gn 'mtp))
                                                (values en0 br gn 'mtp)))))))))
                                  (turn-0? (values 1 0 0 'none))
                                  ((and s.grammar-opt (not s.grammar-hard-r1?))
                                   (let-values (((vn br gn) (jacobi-build-multibranch-tree-v! s.mb-pool s.prev2-tok s.prev1-tok cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-r? 8 16) room) has-r? s.grammar-opt #f budget)))
                                     (values vn br gn 'other)))
                                  ((and (not has-m?) (entropy-governor-admit-cold-probe? s.entropy-gov 3 2 hot? #f))
                                   (let-values (((vn br gn) (jacobi-build-multibranch-tree-v! s.mb-pool s.prev2-tok s.prev1-tok cur-tok s.v-toks-buf s.v-pars-buf (fxmin (if has-r? 4 6) room) has-r? #f #f 0)))
                                     (values vn br gn 'other)))
                                  ;; Pillar 7C: Zero-GPU Streaming-AST rescue when DFlash is in cooldown / unavailable
                                  ;; (`Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 3).
                                  ((and s.streaming-ast-opt (fx>= room 2))
                                   (let ((rcap (fxmin 8 room)))
                                     (let-values (((ast-tv ast-pv ast-n _ast-ml ast-code? ast-sym? _ast-dd)
                                                   (streaming-ast-drafter-propose-rich! s.streaming-ast-opt cur-tok rcap)))
                                       (if (and (s32vector? ast-tv) (s32vector? ast-pv)
                                                (dec.ast-dflash-unavailable-rescue-admissible?
                                                  #f ast-code? ast-sym? ast-n rcap))
                                         (let ((rw (dec.ast-rescue-effective-width
                                                     #f ast-code? ast-sym? ast-n rcap)))
                                           (do ((i 0 (fx+ i 1))) ((fx>= i rw))
                                             (s32vector-set! s.v-toks-buf i (s32vector-ref (:- ast-tv :s32vector) i))
                                             (s32vector-set! s.v-pars-buf i (s32vector-ref (:- ast-pv :s32vector) i)))
                                           (values rw 0 rw 'other))
                                         (values 1 0 0 'none)))))
                                  (else (values 1 0 0 'none)))))
                (set! s.grammar-tree-nodes (fx+ s.grammar-tree-nodes g-nodes))
                (let* ((c-int      (jacobi-lookahead-planner-canary-interval planner))
                       (c-cnt      (jacobi-lookahead-planner-waves-since-shrink planner))
                       (canary-due? (and (not has-m?) (fx> (jacobi-lookahead-planner-max-lookahead-slots planner) 0)
                                         (fx= budget 0) (fx>= (fx+ c-cnt 1) c-int)))
                       (pure-b1?   (dflash-moe-pure-b1-admissible?
                                     v-n (jacobi-device-escape-active? d) budget
                                     (and slot #t) mtp-admitted? has-m? df-on? canary-due?)))
                  (cond
                    ;; Regime 3a: Campaign 2B `MoECertifiedSparseDriver.` on MoE pure prose!
                    ((and pure-b1? s.moe-sparse-opt
                          (moe-certified-sparse-driver-supported? s.moe-sparse-opt))
                     (when (and s.cegar-opt (cegar-exit-has-pending-tail? s.cegar-opt))
                       (pb-session-flush! s))
                     (when slot
                       (jacobi-planner-sync-b1-pre! planner cur-tok))
                     (let* ((seed s.step-seed)
                            (rc   (moe-sparse-exec-step! s.moe-sparse-opt cur-tok 0.0 seed s.meta4)))
                       (set! s.step-seed (fx+ seed 1))
                       (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                         (values 0 1 'moe-sparse-error)
                         (begin
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d (u32vector-ref s.meta4 0)) t0)
                           (set! s.moe-sparse-b1-steps (fx+ s.moe-sparse-b1-steps 1))
                           (values 1 0 'moe-sparse-b1)))))
                    ;; Regime 3b: Campaign 2A `cegar-exit-session` on dense pure prose!
                    ((and pure-b1? s.cegar-opt (cegar-exit-session-supported? s.cegar-opt))
                     (let-values (((nt nanf _ex? _mrg) (cegar-exit-exec-step! s.cegar-opt cur-tok #t #t)))
                       (if (or (fx< nt 0) (fx> nanf 0))
                         (values 0 1 'cegar-error)
                         (begin
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d nt) t0)
                           (set! s.cegar-b1-steps (fx+ s.cegar-b1-steps 1))
                           (values 1 0 'cegar-b1)))))
                    ;; Regime 3c: Direct zero-overhead `B=1` fast-path with unified warm-probe pruner ROI gate
                    ;; (`pruner_roi_gate_rejects_slower_pruner_on_pure_b1`) and Above-Shannon certificate-gated
                    ;; `FR-Spec` Shortlist LM-Head (`Q6kTwoHalfZeroSpillAndAdaptiveDflashHorizonSafety.lean`).
                    (pure-b1?
                     (pb-session-flush! s)
                     (when slot
                       (jacobi-planner-sync-b1-pre! planner cur-tok))
                     ;; `SQ-4`: Drain any in-flight DFlash FIFO CB before `t-b1-0` so `t1-ms-ewma`
                     ;; measures pure isolated `B=1` GPU latency without stale prefetch pollution.
                     (when s.dflash-opt
                       (dflash-engine-drain-inflight-fifo! s.dflash-opt))
                     (let* ((seed   s.step-seed)
                            (tm0    (graph-tape-encoder-cache-misses tenc))
                            (pdrv-s (pre-wired-expert-slab-driver-for-prog prog))
                            (ir-s?  (and (pre-wired-expert-slab-driver? pdrv-s)
                                         (pre-wired-expert-slab-driver-inram-strided? pdrv-s)
                                         #t))
                            (ho0-b1 (if (pre-wired-expert-slab-driver? pdrv-s)
                                      (pre-wired-expert-slab-driver-handoff-ops pdrv-s)
                                      0))
                            (crk    (if (pre-wired-expert-slab-driver? pdrv-s)
                                      (case (pre-wired-expert-slab-driver-cert-kind pdrv-s)
                                        ((bounded-kl) 0) ((argmax-invariant) 1) (else 2))
                                      2))
                            (sl-cap? (and s.dflash-opt
                                          (let* ((df  (:- s.dflash-opt dflash-block-engine))
                                                 (bid (dflash-block-engine-frspec-ids-bid df))
                                                 (kfr (dflash-block-engine-K-fr df))
                                                 (vsz (eagle-hidden-taps-vocab-size (dflash-block-engine-taps df))))
                                            (and ir-s? (fx>= bid 0) (>= (* kfr 3) vsz) (fx< kfr vsz)))))
                            (df-sl? (and s.dflash-opt
                                         (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                         (let* ((df  (:- s.dflash-opt dflash-block-engine))
                                                (bid (dflash-block-engine-frspec-ids-bid df))
                                                (kfr (dflash-block-engine-K-fr df))
                                                (vsz (eagle-hidden-taps-vocab-size (dflash-block-engine-taps df))))
                                           (dec.target-lmhead-shortlist-coverage-admissible? crk hard-esc? #f (fx>= bid 0) #f kfr vsz))))
                            (b1-prn (if df-sl? #f (jacobi-device-pruner-for-b1 d tenc)))
                            (_b1p   (when (procedure? s.b1-prepare-fn)
                                      (s.b1-prepare-fn (gpu-prog-pos prog))))
                            (t-b1-0 (%now-us))
                            (rc     (if df-sl?
                                      (let ((df (:- s.dflash-opt dflash-block-engine)))
                                        (dynamic-wind
                                          (lambda () (graph-tape-set-shortlist! tenc (dflash-block-engine-frspec-ids-bid df) (dflash-block-engine-K-fr df)))
                                          (lambda () (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 #f s.b1-tok1-buf s.b1-out1-buf s.b1-st4-buf))
                                          (lambda () (graph-tape-clear-shortlist! tenc))))
                                      (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 b1-prn s.b1-tok1-buf s.b1-out1-buf s.b1-st4-buf)))
                            (t-b1-1 (%now-us)))
                       (set! s.step-seed (fx+ seed 1))
                       (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
                         (values 0 1 'direct-b1-error)
                         (let* ((ho-io? (and (pre-wired-expert-slab-driver? pdrv-s)
                                             (fx> (pre-wired-expert-slab-driver-handoff-ops pdrv-s) ho0-b1)))
                                (cold?  (or ho-io? (fx> (graph-tape-encoder-cache-misses tenc) tm0)))
                                (w-us   (b1-isolated-wave-us t-b1-0 t-b1-1))
                                (cal-m  (dflash-b1-t1-calibration-mode
                                          cold? sl-cap? df-sl? s.sl-t1-calibrated?
                                          (entropy-tree-governor-t1-obs-count s.entropy-gov))))
                           (when (and df-sl? (not (eq? cal-m 'skip)))
                             (set! s.sl-t1-calibrated? #t))
                           (unless df-sl?
                             (jacobi-device-observe-b1-pruner-us! d (and b1-prn #t) w-us cold?))
                           ;; Zero-Lag Pre-Commit Silicon Entropy Sync (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`):
                           ;; strictly AFTER `[t-b1-0 .. t-b1-1]` (uncontaminated `t1`) and strictly BEFORE
                           ;; `%pb-finish-b1-step!` -> `dflash-engine-commit-wave!` so calm `B=1` recovery
                           ;; launches overlapped prefetch on the exact same wave.
                           (when (dec.precommit-entropy-sync-dispatch (procedure? s.entropy-sync-fn) #t)
                             (s.entropy-sync-fn 1))
                           (%pb-finish-b1-step! s cur-tok out-accepted
                                                (jacobi-device-apply-b1-post-guard! d (u32vector-ref s.meta4 0)) t0 cold? w-us cal-m)
                           (maybe-wake-overram-midturn-canary! prog s d slot)
                           (values 1 0 'direct-b1)))))
                    ;; Regime 2: Coalesced Multi-Branch Tree `V ∪ J` + Gap `G4` MoE Confinement!
                    (else
                     (pb-session-flush! s)
                     (let* ((pdrv-c  (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                            (spl-c?  (and (pre-wired-expert-slab-driver? pdrv-c)
                                          (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv-c)))
                            (eff-cap (let ((raw-cap
                                             (cond
                                               (tj-hit? (trace-jit-bridge-effective-wave-cap s.trace-jit-opt has-r? has-m? hot? room))
                                               ((eq? draft-src 'dflash) (dflash-aligned-verify-cap wave-cap v-n df-hw room))
                                               ((and has-m? (not hot?) (not spl-c?) (eq? draft-src 'other)) (fxmin 4 wave-cap))
                                               (else wave-cap))))
                                       (if (and has-m? over-m?) (fxmin wave-cap raw-cap) raw-cap)))
                            (eff-vn  (fxmin v-n eff-cap))
                            (pos0-v  (if prog (gpu-prog-pos prog) 0))
                            (_b1p    (when (and slot (not (eq? draft-src 'mtp)))
                                       (jacobi-planner-sync-b1-pre! planner cur-tok)))
                            (pdrv-r  (and prog (pre-wired-expert-slab-driver-for-prog prog)))
                            (b1cb0   (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pdrv-r)
                                       0))
                            (bsbc0   (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pdrv-r)
                                       0))
                            (ho0-sp  (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (pre-wired-expert-slab-driver-handoff-ops pdrv-r)
                                       0))
                            (crk     (if (pre-wired-expert-slab-driver? pdrv-r)
                                       (case (pre-wired-expert-slab-driver-cert-kind pdrv-r)
                                         ((bounded-kl) 0) ((argmax-invariant) 1) (else 2))
                                       2))
                            (df-sl?  (and s.dflash-opt
                                          (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                                          (let* ((df  (:- s.dflash-opt dflash-block-engine))
                                                 (bid (dflash-block-engine-frspec-ids-bid df))
                                                 (kfr (dflash-block-engine-K-fr df))
                                                 (vsz (eagle-hidden-taps-vocab-size (dflash-block-engine-taps df))))
                                            (dec.target-lmhead-shortlist-coverage-admissible? crk hard-esc? #f (fx>= bid 0) #f kfr vsz))))
                            (tm0     (graph-tape-encoder-cache-misses tenc))
                            (t-ver0  (%now-us)))
                     (let-values (((n-acc nanf jn _drops)
                                   (if df-sl?
                                     (let ((df (:- s.dflash-opt dflash-block-engine)))
                                       (dynamic-wind
                                         (lambda () (graph-tape-set-shortlist! tenc (dflash-block-engine-frspec-ids-bid df) (dflash-block-engine-K-fr df)))
                                         (lambda ()
                                           (jacobi-device-exec-wave!
                                             d s.v-toks-buf s.v-pars-buf v-n out-accepted 0 eff-cap 0
                                             on-gpu-inflight-fn:
                                             (and (fx> eff-vn 1)
                                                  (lambda () (%pb-launch-gpu-inflight-frontier! s eff-vn wave-cap)))))
                                         (lambda () (graph-tape-clear-shortlist! tenc))))
                                     (jacobi-device-exec-wave!
                                       d s.v-toks-buf s.v-pars-buf v-n out-accepted 0 eff-cap 0
                                       on-gpu-inflight-fn:
                                       (and (fx> eff-vn 1)
                                            (lambda () (%pb-launch-gpu-inflight-frontier! s eff-vn wave-cap)))))))
                       (collapse-frontier-await-prefetch! s.frontier-cache)
                       (if (or (fx<= n-acc 0) (fx> nanf 0))
                         (values 0 1 'wave-error)
                         (begin
                           ;; Pure isolated target verification timing (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
                           ;; sampled strictly `[t-ver0 .. t-ver1]` around `jacobi-device-exec-wave!` so `tau(B)`
                           ;; is provably invariant to DFlash draft, stash-flush, and post-wave grounding latency!
                           (let* ((t-ver1     (%now-us))
                                  (t-ver-us   (flmax 1.0 (fl- t-ver1 t-ver0)))
                                  (w-ms       (dflash-pure-verify-wave-ms t-ver0 t-ver1))
                                  (flush-ms   (if s.dflash-opt (dflash-block-engine-last-flush-ms s.dflash-opt) 0.0))
                                  (cold-tape? (fx> (graph-tape-encoder-cache-misses tenc) tm0))
                                  (b1cb-hit?  (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-split-ind-batch-1cb-hits pdrv-r) b1cb0)))
                                  (bsb-comp?  (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-split-ind-batch-sb-compiles pdrv-r) bsbc0)))
                                  (ho-io?     (and (pre-wired-expert-slab-driver? pdrv-r)
                                                   (fx> (pre-wired-expert-slab-driver-handoff-ops pdrv-r) ho0-sp)))
                                  ;; On Over-RAM MoE+GDN (`has-m? && has-r?`), exempt genuine one-time
                                  ;; `B >= 2` Split-Ind 1-CB / Mode-B compiles (`Law OMR-1`) AND one-time
                                  ;; synchronous `prefill-handoff` SSD I/O (`SMH-3c`); recurring multi-chunk
                                  ;; fallbacks (`ho-io? = #f ∧ b1cb-hit? = #f ∧ bsb-comp? = #f`) stay charged!
                                  (roi-cold?  (overram-wave-roi-cold? cold-tape? has-m? has-r? (or b1cb-hit? bsb-comp?) ho-io?)))
                              (when (and slot (not (eq? draft-src 'mtp)) (fx>= n-acc 2)
                                         (not (jacobi-device-driver-last-wave-ncmp? d)))
                                (jacobi-planner-sync-non-mtp-post! planner out-accepted n-acc pos0-v))
                              (when (and (eq? draft-src 'mtp) (fx>= eff-vn 2) (not s.mtp-b2-compiled?))
                                (set! s.mtp-b2-compiled? #t))
                              (when (and (eq? draft-src 'mtp) (fx> eff-vn 1))
                                (let ((was-cd? (jacobi-device-mtp-in-cooldown? d)))
                                  (jacobi-device-mtp-observe! d n-acc t-ver-us roi-cold? mtp-draft-us eff-vn)
                                  (when (and has-m? (not was-cd?) (jacobi-device-mtp-in-cooldown? d))
                                    (speculative-roi-gate-sync-overram-infeasible!
                                      s.sx-roi-gate (speculative-roi-gate-skip-rem (jacobi-device-driver-mtp-roi-gate d))))))
                              (when (and has-m? (eq? draft-src 'other) (fx> eff-vn 1))
                                (let ((was-cd? (speculative-roi-gate-in-cooldown? s.sx-roi-gate)))
                                  (%pb-sx-roi-observe! s n-acc w-ms roi-cold? eff-vn)
                                  (when (and (not was-cd?) (speculative-roi-gate-in-cooldown? s.sx-roi-gate))
                                    (jacobi-device-mtp-sync-overram-infeasible!
                                      d (speculative-roi-gate-skip-rem s.sx-roi-gate)))))
                              ;; Zero-Lag Pre-Commit Silicon Entropy Sync (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`):
                              ;; runs immediately after GPU verify wait (`2 us` UMA read) and strictly BEFORE
                              ;; `dflash-engine-commit-wave!` so high-surprisal spikes suppress stale-entropy
                              ;; prefetch launches with zero lag while preserving `PO-3a` GPU-first commit order.
                              (when (dec.precommit-entropy-sync-dispatch (procedure? s.entropy-sync-fn) (fx> n-acc 0))
                                (s.entropy-sync-fn n-acc))
                              ;; `PO-3a` (`gpuFirstCommitOrderValid`):
                              ;; Strictly enforce `roi-observe < dflash-commit < host-record-emitted`!
                              ;; Launches the GPU fused ground+prefetch CB BEFORE CPU `%pb-record-emitted!`
                              ;; so Metal GPU executes concurrently with host corpus updates, `stab`, `emit`, and `poll`.
                              (when s.dflash-opt
                                (dflash-engine-observe-cert-tau!
                                  s.dflash-opt eff-vn w-ms
                                  (entropy-tree-governor-t1-ms-ewma s.entropy-gov)
                                  cold-tape?)
                                (when (eq? draft-src 'dflash)
                                  (dflash-engine-roi-observe!
                                    s.dflash-opt #t n-acc s.last-eagle-obs w-ms flush-ms cold-tape? eff-vn)))
                              (let ((t-gr0 (%now-us)))
                                (when s.dflash-opt
                                  (let* ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d)))
                                         (nxt-anc (if (fx> n-acc 0) (s32vector-ref out-accepted (fx- n-acc 1)) -1))
                                         (df-vlim (dec.tile-cliff-verify-cap
                                                    df-cap0
                                                    (fxmax 1500 (inexact->exact (round (fl* (flmax 1.5 (dflash-block-engine-last-el s.dflash-opt)) 1000.0))))
                                                    350 aux-tau8-m aux-tau16-m)))
                                    (dflash-engine-commit-wave! s.dflash-opt n-acc acc nxt-anc (eq? draft-src 'other) df-vlim)
                                    (dflash-engine-observe-emitted-oov! s.dflash-opt out-accepted n-acc)))
                                (let ((gr-ms (if s.dflash-opt (fl/ (flmax 0.0 (fl- (%now-us) t-gr0)) 1000.0) 0.0)))
                                  (%pb-record-emitted! s cur-tok out-accepted n-acc 0 tj-hit?)
                                  (when tj-hit? (set! s.trace-jit-waves (fx+ s.trace-jit-waves 1)))
                                  (when s.eagle-opt
                                    (let ((acc (emmu-kv-tree-state-acc-nodes (jacobi-device-driver-kv-tree d))))
                                      (eagle-engine-commit-wave! s.eagle-opt acc out-accepted n-acc)))
                                  (when s.epistemic-ctx-opt (epistemic-context-bridge-observe-committed! s.epistemic-ctx-opt eff-vn out-accepted n-acc))
                                  (entropy-governor-observe-wave!
                                    s.entropy-gov eff-vn n-acc w-ms
                                    (fl+ s.last-eagle-obs (fl+ flush-ms gr-ms))
                                    (cond (cold-tape? 0.0)
                                          (has-m? -1.0)
                                          (else (entropy-tree-governor-b1-bytes s.entropy-gov)))
                                    0.0 s.last-eagle-el))))
                            (set! s.last-eagle-obs 0.0) (set! s.last-eagle-el 0.0)
                            (when (fx> jn 0)
                              (let* ((st (jacobi-device-driver-kv-tree d))
                                     (eff-n (emmu-kv-tree-state-eff-n st)) (eff-vc (fxmax 1 (fx- eff-n jn)))
                                     (etoks (emmu-kv-tree-state-eff-tokens st))
                                     (epars (emmu-kv-tree-state-eff-parents st))
                                     (preds (emmu-kv-tree-state-pred-tokens st)))
                                (do ((j 0 (fx+ j 1))) ((fx>= j jn))
                                  (let* ((si (fx+ eff-vc j)) (pi (s32vector-ref epars si)))
                                    (when (fx>= pi 0)
                                      (mb-pool-observe-pair! s.mb-pool (s32vector-ref etoks pi)
                                                             (s32vector-ref etoks si) (s32vector-ref preds si)))))))
                            (when (fx> br-cnt 0) (set! s.tree-branch-waves (fx+ s.tree-branch-waves 1)))
                            (when (jacobi-device-driver-last-wave-ncmp? d) (set! s.tree-branch-wins (fx+ s.tree-branch-wins 1)))
                            (set! s.accept-streak (if (or (fx>= n-acc 3) (and (fx= v-n 2) (fx= n-acc 2))) (fx+ s.accept-streak 1) 0))
                            (set! s.total-waves (fx+ s.total-waves 1)) (set! s.total-tokens (fx+ s.total-tokens n-acc))
                            (when pdrv-r (pre-wired-expert-slab-driver-maybe-midturn-promote! pdrv-r))
                            (values n-acc 0 (cond (tj-hit? 'trace-jit-wave) ((fx> ec-n 1) 'epistemic-ctx-wave) ((fx> br-cnt 0) 'tree-branch) (else 'linear-wave))))))))))))))))))))))))))

(def (pb-session-stats (sess : epistemic-wave-session)) => :list
  (using (s sess :- epistemic-wave-session)
    `((total-waves . ,s.total-waves) (total-tokens . ,s.total-tokens)
      (tok-per-wave . ,(fl/ (exact->inexact s.total-tokens) (exact->inexact (fxmax 1 s.total-waves))))
      (r1-hard-waves . ,s.r1-hard-waves) (r1-forced-tokens . ,s.r1-forced-tokens) (r1-fused-waves . ,s.r1-fused-waves)
      (r1-fused-spec-bonus . ,s.r1-fused-spec-bonus) (r1-closed-masked-steps . ,s.r1-closed-masked-steps)
      (r0-cst-waves . ,s.r0-cst-waves) (r0-cst-tokens . ,s.r0-cst-tokens) (tree-branch-waves . ,s.tree-branch-waves)
      (tree-branch-wins . ,s.tree-branch-wins) (grammar-tree-nodes . ,s.grammar-tree-nodes) (trace-jit-waves . ,s.trace-jit-waves)
      (moe-sparse-b1-steps . ,s.moe-sparse-b1-steps) (cegar-b1-steps . ,s.cegar-b1-steps) (g5-tail-flushes . ,s.g5-tail-flushes)
      (suffix . ,(suffix-drafter-stats s.suffix-drv)) (pool . ,(mb-pool-stats s.mb-pool)) (jacobi . ,(jacobi-device-driver-stats s.jdrv))
      (trace-jit . ,(and s.trace-jit-opt (trace-jit-bridge-stats s.trace-jit-opt)))
      (epistemic-ctx . ,(and s.epistemic-ctx-opt (epistemic-context-bridge-stats s.epistemic-ctx-opt)))
      (moe-sparse . ,(and s.moe-sparse-opt (moe-sparse-driver-stats s.moe-sparse-opt))) (cegar . ,(and s.cegar-opt (cegar-exit-stats s.cegar-opt)))
      (eagle . ,(and s.eagle-opt (eagle-engine-stats s.eagle-opt))) (dflash . ,(and s.dflash-opt (dflash-engine-stats s.dflash-opt)))
      (streaming-ast . ,(and s.streaming-ast-opt (streaming-ast-drafter-stats s.streaming-ast-opt)))
      (frontier-cache . ,(collapse-frontier-cache-stats s.frontier-cache))
      (entropy . ,(entropy-governor-stats s.entropy-gov)))))

(.def (EpistemicWaveDriver. self [AlgorithmEngineBase.])
  feature-name: 'decode-epistemic-tree-grammar-cegar-moe-driver implementation-name: 'unified-r1-forced-multibranch-tree-cegar-sparse-moe-engine zero-ulp-exact?: #t
  create-pool: create-multi-branch-draft-pool build-tree-v!: jacobi-build-multibranch-tree-v! create-session: create-epistemic-wave-session
  seed-tokens!: pb-session-seed-tokens! attach-grammar!: pb-session-attach-grammar! try-r0-cst-reuse!: pb-session-try-r0-cst-reuse!
  step!: pb-session-step! flush!: pb-session-flush! stats: pb-session-stats)
