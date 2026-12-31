;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; EpistemicWaveSession state, multi-branch draft pool, and corpus seeding.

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
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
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
                 pre-wired-pool-state-n-experts
                 pre-wired-pool-state-top-k)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging?
                 pre-wired-transient-layer-live-hot
                 pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab
                 lumi-nocache-slab?
                 lumi-nocache-slab-surge-cap
                 lumi-nocache-slab-surge-live-at
                 lumi-nocache-slab-q2-surge-cap
                 lumi-nocache-slab-q2-surge-live-at)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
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
        "../../trace-jit-wave-coupling.ss"
        "../../epistemic-context-wave-coupling.ss"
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
        (only-in "decode-optimality-policy.ss" shannon-bpat-cjk-trace-jit-preempts-dflash?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export #t)


(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

;; Hygienic `defrules` macros for `SMH-4a` zero-CB cooldown hidden-state stashing:
;; preserves `0` `blk.N` GPU CBs during cooldown while capturing contiguous `(h, tok)`
;; states in UMA so canary wake restores exact `base-pos + 1 == main-pos` in 1 batched CB.
(defrules sync-or-stash-mtp-b1-pre! ()
  ((_ planner d has-slot? cur-tok)
   (sync-or-stash-mtp-b1-pre! planner d has-slot? cur-tok #f))
  ((_ planner d has-slot? cur-tok was-cd?)
   (let ((hs? has-slot?)
         (cd? (or was-cd? (jacobi-device-mtp-in-cooldown? d))))
     (cond
       ((.call RateDistortionContractMixin. mtp-b1-presync-admissible? hs? cd?)
        (jacobi-planner-sync-b1-pre! planner cur-tok))
       ((and hs? cd?)
        (jacobi-planner-stash-b1-cooldown! planner cur-tok))))))

(defrules sync-or-stash-mtp-non-mtp-post! ()
  ((_ planner d has-slot? out-accepted n-acc pos0 non-compact?)
   (sync-or-stash-mtp-non-mtp-post! planner d has-slot? out-accepted n-acc pos0 non-compact? #f))
  ((_ planner d has-slot? out-accepted n-acc pos0 non-compact? was-cd?)
   (let ((hs? has-slot?)
         (cd? (or was-cd? (jacobi-device-mtp-in-cooldown? d)))
         (na  n-acc)
         (nc? non-compact?))
     (cond
       ((.call RateDistortionContractMixin. mtp-non-mtp-postsync-admissible? hs? cd? na nc?)
        (jacobi-planner-sync-non-mtp-post! planner out-accepted na pos0))
       ((and hs? cd? (fx>= na 2) (not nc?))
        (jacobi-planner-stash-non-mtp-post-cooldown! planner out-accepted na pos0))))))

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
                  (ls (and (pre-wired-transient-staging? st) (pre-wired-transient-staging-lumi-slab st)))
                  (cap0 (if (pre-wired-pool-state? pl) (pre-wired-pool-state-cap-per-layer (:- pl pre-wired-pool-state)) 0))
                  (ne  (if (pre-wired-pool-state? pl) (pre-wired-pool-state-n-experts (:- pl pre-wired-pool-state)) 0))
                  (bh0 (if (pre-wired-transient-staging? st) (pre-wired-transient-layer-live-hot st 0) 0))
                  (q2ok? (not (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'zero-ulp-exact)))
                  (sgc (if (lumi-nocache-slab? ls)
                         (fx+ (lumi-nocache-slab-surge-cap (:- ls lumi-nocache-slab))
                              (if q2ok? (lumi-nocache-slab-q2-surge-cap (:- ls lumi-nocache-slab)) 0))
                         0))
                  (sgl (fx+ (lumi-nocache-slab-surge-live-at ls 0)
                            (if q2ok? (lumi-nocache-slab-q2-surge-live-at ls 0) 0)))
                  (cap (ewm.srm-effective-residency cap0 sgc ne))
                  (h0  (ewm.srm-effective-residency bh0 sgl ne)))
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
   (pre-multi-token-hook-opt : :t)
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
      #f #f #f (make-s32vector 1 0) (make-s32vector 1 -1) (make-u32vector 4 0))))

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

(def (pb-session-set-pre-multi-token-hook! (sess : epistemic-wave-session) fn-opt) => :void
  (using (s sess :- epistemic-wave-session)
    (set! s.pre-multi-token-hook-opt (and (procedure? fn-opt) fn-opt))) (void))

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
           (top-k (if (pre-wired-pool-state? pool)
                    (pre-wired-pool-state-top-k (:- pool pre-wired-pool-state))
                    8))
           (cap0  (if (pre-wired-pool-state? pool)
                    (pre-wired-pool-state-cap-per-layer (:- pool pre-wired-pool-state))
                    0))
           (stg   (and (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-staging pdrv)))
           (lslab (and (pre-wired-transient-staging? stg)
                       (pre-wired-transient-staging-lumi-slab stg)))
           (hot0  (if (pre-wired-transient-staging? stg)
                    (pre-wired-transient-layer-live-hot stg 0)
                    0))
           (q2ok?  (and (pre-wired-expert-slab-driver? pdrv)
                        (not (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'zero-ulp-exact))))
           (sg-cap (if (lumi-nocache-slab? lslab)
                     (fx+ (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab))
                          (if q2ok? (lumi-nocache-slab-q2-surge-cap (:- lslab lumi-nocache-slab)) 0))
                     0))
           (sg-liv (fx+ (lumi-nocache-slab-surge-live-at lslab 0)
                        (if q2ok? (lumi-nocache-slab-q2-surge-live-at lslab 0) 0)))
           (eff-h0 (ewm.srm-effective-residency hot0 sg-liv n-exp))
           (tel   (host-os-detailed-memory-telemetry))
           (prs   (host-memory-telemetry-kernel-pressure-level tel))
           (swp   (host-memory-telemetry-swapout-pages-per-s tel))
           (imp?  (or (speculative-roi-overram-residency-improved? eff-h0 n-exp 75)
                      (and (pre-wired-expert-slab-driver? pdrv)
                           (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv))))
           (spl?  (and (pre-wired-expert-slab-driver? pdrv)
                       (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv)))
           (mwrm? (gpu-prog-mtp-warm? prog))
           (mimp? (or imp?
                      (and (SubMsDraftSlotIface? (jacobi-lookahead-planner-sub-ms-slot-opt (jacobi-device-driver-planner d)))
                           (ewm.srm-surge-mtp-turn-admissible?
                             over? spl? mwrm? #t prs swp hot0 sg-liv cap0 sg-cap n-exp top-k))))
           (sx-sk (speculative-roi-gate-skip-rem s.sx-roi-gate))
           (mt-sk (speculative-roi-gate-skip-rem (jacobi-device-driver-mtp-roi-gate d))))
      (set! s.turn-start-hot0 eff-h0)
      (set! s.mtp-midturn-wake-used? #f)
      (speculative-roi-gate-begin-turn-with-peer! s.sx-roi-gate over? imp? mt-sk)
      (jacobi-device-begin-turn-mtp-roi-gate!
        d over? mimp? (if mimp? 0 sx-sk)
        (if prog (:- (gpu-prog-pos prog) :fixnum) -1)
        prs swp)
      (when (jacobi-device-driver-b1-recal-pending? d)
        (entropy-governor-invalidate-t1! s.entropy-gov)
        (set! s.sl-t1-calibrated? #f))
      (entropy-governor-clear-live-h! s.entropy-gov))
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

;; Live Six-Guard `R0` Incremental CST Reuse direct path (`0` DRAM per reused token!).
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
