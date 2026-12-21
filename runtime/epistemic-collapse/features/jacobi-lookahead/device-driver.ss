;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
;;; Feature:   Live GPU Actuator Driver for `(decode +jacobi-lookahead)` (ADR-0243 C4)
;;;
;;; Bridges `(decode +jacobi-lookahead)` onto live `gpu-program` + `graph-tape-encoder`
;;; + `EmmuKvBranchingTree.` with:
;;;   1. Zero-Contamination `V ∪ J` Tree Wave Execution (`emmu-kv-commit-greedy-path!`
;;;      strictly bounded by `commit-limit = verify-count`, Zero-Blit Tree-WY GDN
;;;      `<= 8` on recurrent models, `<= 16` on pure-attention);
;;;   2. Hardware Gap `G4` MoE Zero-Extra-Expert-DRAM Confinement (`mg_moe_confine_lookahead_b`
;;;      via `graph-tape-set-moe-verify-count!`, guaranteeing `|V_exp ∪ J_exp| == |V_exp|`);
;;;   3. Pluggable Campaign 7 `ShadowDraftMtpDriver.` -> `SubMsDraftSlotIface` adapter;
;;;   4. Optional Campaign 1 `ExactBitplaneLmHeadPruner.` integration for `B <= 8`;
;;;   5. Online Break-Even ROI Gate & Jacobi N-Gram pool harvesting of `J` predictions.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import :std/interface
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 current-fused-prefill-spine-row)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 lmhead-pruner-fused-batch-admissible?)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-split-ind-batch-ready?)
        "../../canonical-quotient-verifier.ss"
        "../../speculative-roi-gate.ss"
        "types.ss"
        "shannon-bpat-optimality-policy.ss"
        "engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  ;; Portable GPU `V ∪ J` Disjoint Jacobi Lookahead Device Driver
  (struct-out jacobi-device-driver)
  create-jacobi-device-driver
  jacobi-device-driver-reset!
  jacobi-device-seed-tokens!
  jacobi-device-observe-external-tokens!
  jacobi-device-draft-v!
  jacobi-device-exec-wave!
  jacobi-device-read-moe-row-stats!
  moe-causal-cone-zero-drop-mask
  jacobi-device-set-quotient!
  jacobi-device-set-escape-directive!
  jacobi-device-set-soft-ban-toks!
  jacobi-device-set-post-close-ban-toks!
  jacobi-device-set-eos-exclude-toks!
  jacobi-device-set-in-think-eos-redirect!
  jacobi-device-escape-ood-exhausted?
  jacobi-device-hard-escape-active?
  jacobi-device-escape-active?
  jacobi-device-apply-b1-post-guard!
  jacobi-device-pruner-for-b1
  jacobi-device-observe-b1-pruner-us!
  jacobi-device-b1-pruner-cert-admissible?
  jacobi-dual-sensor-poll-outcome
  jacobi-device-pruner-wave-nonce
  jacobi-device-poll-pruner-margin!
  jacobi-mtp-roi-admit-policy?
  jacobi-device-mtp-roi-admit?
  jacobi-device-mtp-observe!
  jacobi-device-mtp-adaptive-width
  jacobi-device-mtp-in-cooldown?
  jacobi-device-mtp-sync-overram-infeasible!
  jacobi-device-direct-b1-pruner-admitted?
  pruner-full-vocab-overflow-fast-reject?
  jacobi-device-reset-mtp-roi-gate!
  jacobi-device-begin-turn-mtp-roi-gate!
  jacobi-device-set-b1-presync-fn!
  jacobi-device-set-non-mtp-postsync-fn!
  jacobi-ro-gdn-linear-ple-admissible?
  jacobi-device-driver-stats
  JacobiDeviceDriver.)

;; ============================================================================
;; 1. Live GPU `V ∪ J` Disjoint Jacobi Lookahead + Gap `G4` MoE Reuse Driver
;; ============================================================================

(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

;; Disjoint 30-bit positive bigram key (`[#x40000000 .. #x7FFFFFFF]`) fitting in
;; `jacobi-ngram-pool`'s `s32vector` ring without ever colliding with raw token IDs.
(def (%bigram-key (prev-tok : :fixnum) (cur-tok : :fixnum)) => :fixnum
  (let ((h (fxand (fxxor (fx* (fxand prev-tok #x3FFFF) 1000003)
                         (fxand cur-tok #x3FFFF))
                  #x3FFFFFFF)))
    (fxior #x40000000 h)))

(def (%insert-bigram-seq! (pool : jacobi-ngram-pool) (prev-tok : :fixnum)
                          (cur-tok : :fixnum) (seq : :s32vector) (n : :fixnum)) => :void
  (when (and (fx>= prev-tok 0) (fx>= cur-tok 0) (fx> n 0))
    (jacobi-ngram-pool-insert! pool (%bigram-key prev-tok cur-tok) seq n))
  (void))

(def (%prog-has-moe? prog) => :boolean
  (let ((nops (gpu-prog-op-count prog))
        (meta (make-u32vector 40 0)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond
        ((fx>= i nops) #f)
        (else
         (gpu-prog-read-op prog i meta)
         (if (fx= (u32vector-ref meta 0) +mg-op-router-topk+)
           #t
           (lp (fx+ i 1))))))))

(defstruct jacobi-device-driver
  (prog
   tenc
   (planner          : jacobi-lookahead-planner)
   (kv-tree          : emmu-kv-tree-state)
   (pruner-opt       : :t)       ;; optional `exact-lmhead-pruner`
   (has-moe?         : :boolean)
   (has-rec?         : :boolean)
   (has-ple?         : :boolean)
   (confine-buf-id   : :fixnum)  ;; 4B persistent GPU buffer (`storage-kind = 0`)
   (drops-u32        : :u32vector)
   (st4              : :u32vector)
   (toks-scratch     : :s32vector)
   (pars-scratch     : :s32vector)
   (j-preds-scratch  : :s32vector)
   (hist-ring        : :s32vector) ;; rolling tail of last 8 committed/prompt tokens
   (hist-len         : :fixnum)
   (prev-tok         : :fixnum)
   (base-b1-us       : :flonum)    ;; online EWMA baseline `B=1` latency (us)
   (waves-run        : :fixnum)
   (tokens-committed : :fixnum)
   (j-slots-total    : :fixnum)
   (confined-drops   : :fixnum)
   (causal-exact-rows : :fixnum)
   (causal-blocked-rows : :fixnum)
   (last-wave-ncmp?  : :boolean)
   (quotient-opt     : :t)
   ;; `SB-3` Maxwell's Demon empirical LM-Head pruner ROI calibration:
   ;; `0` = probe native B=1, `1` = probe pruner B=1, `2` = settled (`pruner-roi-ok?`).
   (pruner-roi-state : :fixnum)
   (pruner-native-us : :fixnum)
   (pruner-roi-ok?   : :boolean)
   ;; Continuous bounded logit-space causal damping & non-EOS escape support:
   (escape-ban-toks       : :t)
   (soft-ban-toks         : :t)
   (post-close-ban-toks   : :t)
   (escape-eos-exclude-toks : :t)
   (in-think-eos-redirect-tok : :fixnum)
   (escape-damping-delta  : :flonum)
   (soft-damping-delta    : :flonum)
   (escape-ban-ttl        : :fixnum)
   (escape-force-tok      : :fixnum)
   (escape-count          : :fixnum)
   (escape-ood-exhausted? : :boolean)
   ;; Unified POO-parameterized zero-regret online MTP Break-Even ROI Gate
   ;; + SMH-1a unbiased right-censored geometric survival & marginal-cost estimators:
   (b1-cal?            : :boolean)
   (mtp-roi-gate       : speculative-roi-gate)
   (mtp-passed-ewma    : :flonum)
   (mtp-tested-ewma    : :flonum)
   (mtp-delta-num-ewma : :flonum)
   (mtp-delta-den-ewma : :flonum))
  transparent: #t
  final: #t)

(def (create-jacobi-device-driver prog tenc
                                 max-j:        (max-j : :fixnum := 2)
                                 init-budget:  (init-budget : :fixnum := 1)
                                 pruner-opt:   (pruner-opt #f)
                                 sub-ms-slot:  (sub-ms-slot #f)
                                 baseline-us:  (baseline-us : :flonum := 18000.0)
                                 quotient-opt: (quotient-opt #f))
  => jacobi-device-driver
  (let* ((has-moe? (and prog (%prog-has-moe? prog)))
         (has-rec? (and prog (gpu-prog-has-recurrent? prog) #t))
         (has-ple? (and prog (gpu-prog-has-ple? prog) #t))
         (pdrv     (and prog (pre-wired-expert-slab-driver-for-prog prog)))
         (over-m?  (and (pre-wired-expert-slab-driver? pdrv)
                        (not (pre-wired-expert-slab-driver-inram-strided? pdrv))))
         (spl-b?   (and (pre-wired-expert-slab-driver? pdrv)
                        (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv)))
         (cbuf     (if (and prog has-moe?) (gpu-prog-alloc-raw-buf! prog 516 0) -1))
         (planner  (create-jacobi-lookahead-planner
                     init-budget max-j
                     +jacobi-default-max-neg-roi-streak+
                     +jacobi-default-canary-interval+
                     +jacobi-default-pool-capacity+
                     sub-ms-slot))
         (kv-tree  (make-emmu-kv-tree (if prog (gpu-prog-max-seq prog) 2048))))
    (make-jacobi-device-driver
      prog tenc planner kv-tree pruner-opt has-moe? has-rec? has-ple?
      cbuf (make-u32vector 129 0) (make-u32vector 4 0)
      (make-s32vector +emmu-kv-max-nodes+ 0) (make-s32vector +emmu-kv-max-nodes+ -1) (make-s32vector +emmu-kv-max-nodes+ 0)
      (make-s32vector 8 -1) 0 -1
      baseline-us 0 0 0 0 0 0 #f quotient-opt 0 0 #f '() '() '() '() -1 14.0 3.0 0 -1 0 #f
      #f (make-speculative-roi-gate-from-policy
           (overram-mtp-roi-policy-for has-moe? has-rec? over-m? spl-b?))
      0.0 0.0 0.0 0.0)))

;; Pure Causal-Cone Zero-Drop MoE Certification predicate (Lean Theorem 40 + `[RED-NEG 41]`):
;; Given tree `parents` (`s32vector`, root `-1`, `parent[b] < b`) and per-row expert drop counts
;; `drops` (`u32vector`), returns a boolean vector of length `n` where `exact[b] = #t` iff
;; EVERY ancestor `a` in row `b`'s causal cone (including `b` itself) has `drops[a] == 0`.
;; Guarantees BOTH `KV_confined(b) == KV_full(b)` AND `logits_confined(b) == logits_full(b)`!
(def (moe-causal-cone-zero-drop-mask (parents : :s32vector) (drops : :u32vector) (n : :fixnum)) => :vector
  (let* ((eff  (fxmax 0 (fxmin n (fxmin (s32vector-length parents) (u32vector-length drops)))))
         (mask (make-vector eff #f)))
    (do ((b 0 (fx+ b 1))) ((fx>= b eff) mask)
      (let* ((d0 (fx= (u32vector-ref drops b) 0))
             (p  (s32vector-ref parents b))
             (ok (and d0 (or (fx< p 0) (and (fx< p b) (vector-ref mask p))))))
        (vector-set! mask b ok)))))

(def (jacobi-device-read-moe-row-stats! (drv : jacobi-device-driver) (B : :fixnum))
  (using (d drv :- jacobi-device-driver)
    (let ((n (fxmax 0 (fxmin 64 B))))
      (if (or (not d.has-moe?) (fx< d.confine-buf-id 0) (fx<= n 0))
        (values (make-u32vector n 0) (make-f32vector n 0.0))
        (let ((dr (make-u32vector n 0))
              (rh (make-f32vector n 0.0)))
          (gpu-prog-read-u32! d.prog d.confine-buf-id 0 d.drops-u32 129)
          (do ((b 0 (fx+ b 1))) ((fx>= b n) (values dr rh))
            (u32vector-set! dr b (u32vector-ref d.drops-u32 (fx+ 1 b)))
            (f32vector-set! rh b (fl/ (exact->inexact (u32vector-ref d.drops-u32 (fx+ 65 b))) 1000000.0))))))))

(def (jacobi-device-set-quotient! (drv : jacobi-device-driver) quotient-opt) => :void
  (set! (jacobi-device-driver-quotient-opt drv) quotient-opt)
  (void))

(def (%merge-ban-toks (new-toks : :list) (old-toks : :list) (cap : :fixnum := 16)) => :list
  (let lp ((xs (append new-toks old-toks)) (acc '()) (n 0))
    (if (or (null? xs) (fx>= n cap))
      (reverse acc)
      (let ((tk (car xs)))
        (if (memv tk acc)
          (lp (cdr xs) acc n)
          (lp (cdr xs) (cons tk acc) (fx+ n 1)))))))

;; Arm minimal-perturbation continuous repulsion (capped at <= 2 tokens, bounded delta in [0, 14.0]).
(def (jacobi-device-set-escape-directive! (drv : jacobi-device-driver)
                                          (ban-toks : :list)
                                          (ttl : :fixnum := 1)
                                          (force-tok : :fixnum := -1)
                                          (delta : :flonum := 14.0)) => :void
  (using (d drv :- jacobi-device-driver)
    (let ((merged (if (pair? ban-toks)
                    (%merge-ban-toks ban-toks (if (fx> d.escape-ban-ttl 0) d.escape-ban-toks '()) 2)
                    '())))
      (set! d.escape-ban-toks merged)
      (set! d.escape-damping-delta (flmax 0.0 (flmin 14.0 (exact->inexact delta))))
      (set! d.escape-ban-ttl (if (or (pair? merged) (fx>= force-tok 0)) (fxmax 1 (fxmin 2 ttl)) 0))
      (set! d.escape-force-tok force-tok)
      (set! d.escape-ood-exhausted? #f)))
  (void))

;; Single-wave soft induction-head / decaying causal repulsion with configurable bounded delta.
(def (jacobi-device-set-soft-ban-toks! (drv : jacobi-device-driver)
                                       (ban-toks : :list)
                                       (delta : :flonum := 3.0)) => :void
  (using (d drv :- jacobi-device-driver)
    (set! d.soft-ban-toks (if (pair? ban-toks) ban-toks '()))
    (set! d.soft-damping-delta (flmax 0.0 (flmin 14.0 (exact->inexact delta)))))
  (void))

;; Persistent post-close `<think>`/`</think>` structural barrier for the rest of the turn.
(def (jacobi-device-set-post-close-ban-toks! (drv : jacobi-device-driver)
                                             (ban-toks : :list)) => :void
  (set! (jacobi-device-driver-post-close-ban-toks drv) (if (pair? ban-toks) ban-toks '()))
  (void))

;; Register model stop/EOS token IDs excluded from winning an escape substitution when
;; the original greedy token is not itself an EOS token (prevents premature 1-line truncation).
(def (jacobi-device-set-eos-exclude-toks! (drv : jacobi-device-driver)
                                          (eos-toks : :list)) => :void
  (set! (jacobi-device-driver-escape-eos-exclude-toks drv) (if (pair? eos-toks) eos-toks '()))
  (void))

;; While inside `<think>`, redirect premature `<eos>` to `close-think-tok` (`-1` in Answer phase).
(def (jacobi-device-set-in-think-eos-redirect! (drv : jacobi-device-driver)
                                               (close-tok : :fixnum)) => :void
  (set! (jacobi-device-driver-in-think-eos-redirect-tok drv) close-tok)
  (void))

(def (jacobi-device-escape-ood-exhausted? (drv : jacobi-device-driver)) => :boolean
  (jacobi-device-driver-escape-ood-exhausted? drv))

(def (%eos-barrier-active? (d : jacobi-device-driver)) => :boolean
  (and (pair? d.post-close-ban-toks)
       (pair? d.escape-eos-exclude-toks)
       (let lp-eb ((xs d.escape-eos-exclude-toks))
         (and (pair? xs)
              (or (and (memv (car xs) d.post-close-ban-toks) #t)
                  (lp-eb (cdr xs)))))))

;; Orthogonal hard-escape predicate (`DecoupledGuardSpeculationAndHttpParitySafety.lean`):
;; Only genuine single-token escape directives (`force-tok >= 0`, `ban-ttl > 0`, or temporary
;; empty-answer `eos-barrier`) clamp speculative width to `B = 1` and suppress draft proposals.
;; Passive post-prediction structural guards (`post-close-ban-toks`, `soft-ban-toks`) NEVER
;; disable `pure-b1?`, `ExactBitplaneLmHeadPruner`, or multi-token speculative verification.
(def (jacobi-device-hard-escape-active? (drv : jacobi-device-driver)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (or (fx>= d.escape-force-tok 0) (fx> d.escape-ban-ttl 0) (%eos-barrier-active? d))))

(def (jacobi-device-escape-active? (drv : jacobi-device-driver)) => :boolean
  (jacobi-device-hard-escape-active? drv))

;; Zero-overhead post-prediction guard for `pure-b1?` fast paths (`< 10 ns` on healthy tokens):
;; invokes `%damp-lm-block-tok` strictly when `orig-tok` hits a passive post-close or soft ban,
;; and clears single-wave `soft-ban-toks` cleanly.
(def (jacobi-device-apply-b1-post-guard! (drv : jacobi-device-driver) (orig-tok : :fixnum)) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (let* ((pc-hit? (and (pair? d.post-close-ban-toks) (memv orig-tok d.post-close-ban-toks)))
           (sb-hit? (and (not pc-hit?) (pair? d.soft-ban-toks) (memv orig-tok d.soft-ban-toks)))
           (res     (cond
                      (pc-hit?
                       (let* ((eos-hit? (and (pair? d.escape-eos-exclude-toks)
                                             (memv orig-tok d.escape-eos-exclude-toks)))
                              (pc-ban   (if eos-hit?
                                          (append d.post-close-ban-toks d.escape-eos-exclude-toks)
                                          d.post-close-ban-toks))
                              (pc-del   (if eos-hit? 24.0 12.0))
                              (rep      (%damp-lm-block-tok d.prog d.tenc (gpu-prog-op-count d.prog)
                                                            pc-ban orig-tok pc-del
                                                            (if eos-hit? '() d.escape-eos-exclude-toks))))
                         (if (and (fx>= rep 0) (not (fx= rep orig-tok))) rep orig-tok)))
                      (sb-hit?
                       (let ((rep (%damp-lm-block-tok d.prog d.tenc (gpu-prog-op-count d.prog)
                                                      d.soft-ban-toks orig-tok d.soft-damping-delta
                                                      d.escape-eos-exclude-toks)))
                         (if (and (fx>= rep 0) (not (fx= rep orig-tok)))
                           (begin
                             (set! d.escape-count (fx+ d.escape-count 1))
                             rep)
                           orig-tok)))
                      (else orig-tok))))
      (when (pair? d.soft-ban-toks)
        (set! d.soft-ban-toks '()))
      res)))

;; Pure Lean-bound certificate guard against stale-cert `ExactBitplaneLmHeadPruner`
;; probe poisoning: when a `PreWiredExpertSlabDriver` is attached, pruner probing and
;; dispatch are admitted strictly under `BoundedKl` (`bounded-kl`), never latching
;; `pruner-roi-ok? = #f` on skipped `ZeroUlpExact` / `ArgmaxInvariant` waves.
(def (jacobi-device-b1-pruner-cert-admissible?
       (has-slab-driver? : :boolean)
       (cert-kind : :symbol)) => :boolean
  (or (not has-slab-driver?)
      (eq? cert-kind 'bounded-kl)))

;; Pure Lean-bound Zero-Blind-Spot Dual-Sensor Silicon Entropy Selector:
;; Prefers fresh `LogitEntropySensor.` (`'logit-sensor`), falls back to monotonic
;; `ExactBitplaneLmHeadPruner.` wave nonce (`'pruner-margin`, 4B exact margin read,
;; 0 extra weight DRAM / 0 GPU dispatches on pruned `B=1` waves where op 20 is skipped),
;; and fails closed (`'stale`) strictly when neither monotonic wave nonce advanced.
(def (jacobi-dual-sensor-poll-outcome
       (sens-fresh? : :boolean)
       (pruner-present? : :boolean)
       (pruner-nonce : :fixnum)
       (last-pruner-nonce : :fixnum)) => :symbol
  (cond
    (sens-fresh? 'logit-sensor)
    ((and pruner-present? (fx> pruner-nonce last-pruner-nonce)) 'pruner-margin)
    (else 'stale)))

(def (jacobi-device-pruner-wave-nonce (drv : jacobi-device-driver)) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (if (exact-lmhead-pruner? d.pruner-opt)
      (exact-lmhead-pruner-wave-nonce (:- d.pruner-opt exact-lmhead-pruner))
      0)))

;; Poll fresh 4B exact `out_margin[0]` from attached `ExactBitplaneLmHeadPruner.`
;; iff its monotonic wave nonce advanced past `last-nonce`.
;; Returns `(values fresh? conservative-h-bits margin-f32 new-nonce)`.
(def (jacobi-device-poll-pruner-margin! (drv : jacobi-device-driver)
                                        (last-nonce : :fixnum := 0))
  (using (d drv :- jacobi-device-driver)
    (let* ((has-p? (exact-lmhead-pruner? d.pruner-opt))
           (cur    (if has-p? (exact-lmhead-pruner-wave-nonce (:- d.pruner-opt exact-lmhead-pruner)) 0))
           (kind   (jacobi-dual-sensor-poll-outcome #f has-p? cur last-nonce)))
      (if (eq? kind 'pruner-margin)
        (let* ((mrg (exact-lmhead-pruner-last-margin (:- d.pruner-opt exact-lmhead-pruner) 0))
               (h   (exact-margin->conservative-entropy-bits mrg)))
          (values #t h mrg cur))
        (values #f 0.0 0.0 last-nonce)))))

(def (%prog-b1-pruner-cert-admissible? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (jacobi-device-b1-pruner-cert-admissible?
      (and pdrv #t)
      (if pdrv (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl))))

;; Pure 4-state `direct-b1` ExactBitplaneLmHeadPruner ROI gate (`directB1PrunerAdmitted`):
;; single source of truth shared by `jacobi-device-pruner-for-b1` and `jacobi-device-exec-wave!`.
(def (jacobi-device-direct-b1-pruner-admitted? (eligible? : :boolean)
                                               (state : :fixnum)
                                               (roi-ok? : :boolean)) => :boolean
  (and eligible?
       (or (fx= state 1)
           (fx= state 2)
           (and (fx>= state 3) roi-ok?))))

;; Unified 4-state warm-probe ROI gate for `ExactBitplaneLmHeadPruner.` shared by BOTH
;; `jacobi-device-exec-wave!` and `tree-grammar-driver` `pure-b1?` fast paths
;; (`pruner_roi_gate_rejects_slower_pruner_on_pure_b1`).
;; Returns the pruner object iff admitted on this `B = 1` wave, or `#f` otherwise.
(def (jacobi-device-pruner-for-b1 (drv : jacobi-device-driver) (tenc : graph-tape-encoder))
  (using (d drv :- jacobi-device-driver)
    (let ((elig? (and (not (jacobi-device-hard-escape-active? d))
                      d.pruner-opt
                      (exact-lmhead-pruner-q6k? d.pruner-opt)
                      (%prog-b1-pruner-cert-admissible? d.prog)
                      (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0)
                      (exact-lmhead-pruner-should-use? d.pruner-opt))))
      (and (jacobi-device-direct-b1-pruner-admitted? elig? d.pruner-roi-state d.pruner-roi-ok?)
           d.pruner-opt))))

;; Pure Lean-bound 1-wave full-vocab overflow fast-reject predicate
;; (`LiveGovernanceSunkCostTriParityAndTauStepSafety.lean` Theorems 16-18):
;; locks out `ExactBitplaneLmHeadPruner.` immediately on Probe Wave 1 whenever
;; hardware overflow occurred (`ovf? = #t`) OR `survivors >= vocab-size`.
(def (pruner-full-vocab-overflow-fast-reject?
       (ovf? : :boolean)
       (survivors : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (or ovf? (and (fx> vocab-size 0) (fx>= survivors vocab-size))))

(def (jacobi-device-observe-b1-pruner-us!
       (drv : jacobi-device-driver)
       (used-prn? : :boolean)
       (w-us : :flonum)
       (cold-tape? : :boolean := #f)) => :void
  (using (d drv :- jacobi-device-driver)
    (when (and d.pruner-opt (exact-lmhead-pruner-q6k? d.pruner-opt)
               (not cold-tape?))
      (let* ((prn (:- d.pruner-opt exact-lmhead-pruner))
             (st  (exact-lmhead-pruner-stats-u32 prn))
             (ovf? (fx= (u32vector-ref st 4) 1))
             (surv (u32vector-ref st 3))
             (vsz  (exact-lmhead-pruner-vocab-size prn))
             (full-ovf? (and used-prn? (pruner-full-vocab-overflow-fast-reject? ovf? surv vsz)))
             (w-i (fxmax 1 (inexact->exact (round w-us)))))
        ;; NOTE: `gpu-prog-run-step!` ALREADY calls `exact-lmhead-pruner-record-outcome!`
        ;; once whenever `use-p? = #t`; never double-read `indir-buf` or double-count here!
        (cond
          ((and (fx= d.pruner-roi-state 0) (not used-prn?))
           (set! d.pruner-native-us w-i)
           (set! d.pruner-roi-state 1))
          ((and (or (fx= d.pruner-roi-state 1) (fx= d.pruner-roi-state 2)) full-ovf?)
           (set! d.pruner-roi-ok? #f)
           (set! d.pruner-roi-state 3))
          ((and (fx= d.pruner-roi-state 1) used-prn?)
           (set! d.pruner-roi-state 2))
          ((and (fx= d.pruner-roi-state 2) used-prn?)
           (set! d.pruner-roi-ok?
             (shannon-bpat-pruner-roi-admissible? d.pruner-native-us w-i))
           (set! d.pruner-roi-state 3))))))
  (void))

(def (%observe-b1-us! (d : jacobi-device-driver) (w-us : :flonum) (cold-tape? : :boolean := #f)) => :void
  (when (not cold-tape?)
    (let ((wu (flmax 1.0 w-us)))
      (if d.b1-cal?
        (set! d.base-b1-us (fl+ (fl* 0.75 d.base-b1-us) (fl* 0.25 wu)))
        (begin
          (set! d.base-b1-us wu)
          (set! d.b1-cal? #t)))))
  (void))

;; Unified POO-parameterized zero-regret online MTP Break-Even ROI Gate
;; (`UnifiedSpeculativeRoiGateSafety`): demand-driven admission, full
;; `draft-us + verify-us` latency accounting, 1-wave probation fluke rejection,
;; and exponential canary backoff (`16 -> 32 -> 64`, up to `128` on Over-RAM).
(def (jacobi-device-reset-mtp-roi-gate! (drv : jacobi-device-driver)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-reset! d.mtp-roi-gate))
  (void))

(def (jacobi-device-begin-turn-mtp-roi-gate!
       (drv : jacobi-device-driver)
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (peer-skip-rem : :fixnum)) => :void
  (using (d drv :- jacobi-device-driver)
    ;; `SMH-1e`: Reset per-turn right-censored survival & marginal-cost estimators so
    ;; a low-entropy code turn (`B = 4`) NEVER leaks wide speculation into a subsequent
    ;; long-context high-entropy prose turn (`4K+80`); each turn starts safely at `B = 2`.
    (set! d.mtp-passed-ewma 0.0)
    (set! d.mtp-tested-ewma 0.0)
    (set! d.mtp-delta-num-ewma 0.0)
    (set! d.mtp-delta-den-ewma 0.0)
    (speculative-roi-gate-begin-turn-with-peer! d.mtp-roi-gate over-ram? residency-improved? peer-skip-rem))
  (void))

(def (jacobi-device-set-b1-presync-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-b1-presync-fn! (jacobi-device-driver-planner drv) fn-opt))

(def (jacobi-device-set-non-mtp-postsync-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-non-mtp-postsync-fn! (jacobi-device-driver-planner drv) fn-opt))

;; Pure Lean-bound Linear-Chain PLE Read-Only GDN Admission (`ro_gdn_linear_ple_split_ind_sound`):
;; Admits zero-mutation read-only GDN (`save-rec = 2`, `gdn-ro = 1`) on `2 <= B <= 8` linear
;; speculative chains (`not is-tree?`) even when `has-ple? = #t` (unlocking 1-CB Split-Indirect
;; on Qwen4-35B-A3B while strictly forbidding branching trees on dilated-conv PLE models!).
(def (jacobi-ro-gdn-linear-ple-admissible?
       (has-rec? : :boolean) (eff-n : :fixnum)
       (has-ple? : :boolean) (is-tree? : :boolean)) => :boolean
  (and has-rec?
       (fx> eff-n 1)
       (fx<= eff-n 8)
       (or (not has-ple?) (not is-tree?))))

;; Pure Lean-bound aligned Wave-0 MTP admission law
;; (`FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean` Theorems 8-10):
;; Admits an aligned Turn-1 Wave-0 native MTP slot (`mtp-aligned? = #t`, `skip-rem = 0`)
;; even before the first `B=1` wave calibrates `b1-cal?`, preventing permanent Turn-1
;; `mtp-base-pos + 1 != main-pos` desynchronization while strictly enforcing cooldowns.
(def (jacobi-mtp-roi-admit-policy? (b1-cal? : :boolean) (mtp-aligned? : :boolean) (skip-rem : :fixnum)) => :boolean
  (and (or b1-cal? mtp-aligned?) (fx= skip-rem 0)))

(def (jacobi-device-mtp-roi-admit? (drv : jacobi-device-driver) (mtp-aligned? : :boolean := #f)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-admit? d.mtp-roi-gate (or d.b1-cal? mtp-aligned?))))

(def (jacobi-device-mtp-observe! (drv : jacobi-device-driver) (n-acc : :fixnum)
                                 (verify-us : :flonum) (cold-tape? : :boolean)
                                 (draft-us : :flonum := 0.0)
                                 (proposed-width : :fixnum := 4)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-observe!
      d.mtp-roi-gate #t n-acc draft-us verify-us 0.0 d.base-b1-us cold-tape? d.b1-cal? proposed-width)
    ;; `SMH-1a`: Unbiased right-censored geometric survival & marginal-cost EWMA update.
    (when (and (fx> proposed-width 1) (fx> n-acc 0))
      (let* ((dr     (fx- proposed-width 1))
             (passed (exact->inexact (mtp-censored-passed dr n-acc)))
             (tested (exact->inexact (mtp-censored-tested dr n-acc))))
        (if (fl<= d.mtp-tested-ewma 0.0)
          (begin
            (set! d.mtp-passed-ewma passed)
            (set! d.mtp-tested-ewma tested))
          (begin
            (set! d.mtp-passed-ewma (fl+ (fl* 0.75 d.mtp-passed-ewma) (fl* 0.25 passed)))
            (set! d.mtp-tested-ewma (fl+ (fl* 0.75 d.mtp-tested-ewma) (fl* 0.25 tested)))))
        (when (and (not cold-tape?) d.b1-cal? (fl> d.base-b1-us 1.0))
          (let* ((wave-us (fl+ (flmax 0.0 draft-us) (flmax 0.0 verify-us)))
                 (marg-us (flmax 0.0 (fl/ (fl- wave-us d.base-b1-us) (exact->inexact dr))))
                 (clamped (flmin marg-us (fl* 2.0 d.base-b1-us))))
            (if (fl<= d.mtp-delta-den-ewma 0.0)
              (begin
                (set! d.mtp-delta-num-ewma clamped)
                (set! d.mtp-delta-den-ewma d.base-b1-us))
              (begin
                (set! d.mtp-delta-num-ewma (fl+ (fl* 0.75 d.mtp-delta-num-ewma) (fl* 0.25 clamped)))
                (set! d.mtp-delta-den-ewma (fl+ (fl* 0.75 d.mtp-delta-den-ewma) (fl* 0.25 d.base-b1-us))))))))))
  (void))

;; `SMH-1a`: Online Shannon Renewal-Reward adaptive MTP verification width (`2 .. min(hw-cap, 1 + max-rollout)`).
;; SpeculativeRoiGate governs `B = 1` cooldown/canary; this scales `B = 2 -> 3 -> 4` strictly when
;; live empirical survival `p-bp` beats live marginal verification cost `delta-bp`.
(def (jacobi-device-mtp-adaptive-width
       (drv : jacobi-device-driver)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum := 3)) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (let* ((p-bp     (if (fl> d.mtp-tested-ewma 0.5)
                       (fxmax 0 (fxmin 10000 (inexact->exact (round (fl* 10000.0 (fl/ d.mtp-passed-ewma d.mtp-tested-ewma))))))
                       5000))
           (delta-bp (if (fl> d.mtp-delta-den-ewma 1.0)
                       (fxmax 500 (fxmin 10000 (inexact->exact (round (fl* 10000.0 (fl/ d.mtp-delta-num-ewma d.mtp-delta-den-ewma))))))
                       4000))
           (w-opt    (shannon-mtp-adaptive-verify-width p-bp delta-bp hw-cap max-rollout)))
      (fxmin (fxmax 1 hw-cap) (fxmax (fxmin 2 hw-cap) w-opt)))))

(def (jacobi-device-mtp-in-cooldown? (drv : jacobi-device-driver)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-in-cooldown? d.mtp-roi-gate)))

(def (jacobi-device-mtp-sync-overram-infeasible! (drv : jacobi-device-driver) (backoff-waves : :fixnum)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-sync-overram-infeasible! d.mtp-roi-gate backoff-waves))
  (void))

;; Continuous Bounded Logit-Space Repetition Damping:
;;   l_tilde(t) = l(t) - delta  if t in damp-toks, else l(t)
;;   t_hat      = argmax_t l_tilde(t)
;; Unconditionally guarantees BOTH zero OOD injection (any alternate beating a damped token
;; satisfies max_logit - l(alt) < delta) AND grammatical preservation (a strong syntax token
;; with margin >= delta still wins cleanly without mid-sentence truncation).
(def (%damp-lm-block-tok prog (tenc : graph-tape-encoder) (nops : :fixnum)
                         (damp-toks : :list) (fallback-tok : :fixnum)
                         (delta : :flonum := 14.0)
                         (eos-exclude-toks : :list := '())) => :fixnum
  (if (or (fx<= nops 0) (null? damp-toks) (fl<= delta 0.0))
    fallback-tok
    (let ((meta (make-u32vector 40 0)))
      (gpu-prog-read-op prog (fx- nops 1) meta)
      (let* ((opk (u32vector-ref meta 0))
             (b2  (u32vector-ref meta 3))
             (b3  (u32vector-ref meta 4))
             (V   (gpu-prog-vocab-size prog)))
        (if (or (not (fx= opk +mg-op-lm-head-argmax+)) (fx< b2 0) (fx< b3 0) (fx<= V 0))
          fallback-tok
          (let* ((cap-nb  (fxquotient (fxmin (gpu-prog-buf-byte-size prog b2)
                                             (gpu-prog-buf-byte-size prog b3)) 4))
                 (last-nb (graph-tape-encoder-last-lm-nb tenc))
                 (nb      (fxmin cap-nb (fxmax 1 (if (fx> last-nb 0) last-nb (fxquotient (fx+ V 15) 16)))))
                 (vals    (make-f32vector nb 0.0))
                 (idxs    (make-u32vector nb 0))
                 ;; Exclude stop/EOS tokens from hijacking escape substitution whenever
                 ;; the original greedy token is not itself an EOS token.
                 (excl?   (and (pair? eos-exclude-toks)
                               (not (memv fallback-tok eos-exclude-toks)))))
            (gpu-prog-read-f32! prog b2 0 vals nb)
            (gpu-prog-read-u32! prog b3 0 idxs nb)
            (let lp ((i 0 :- :fixnum) (best-t fallback-tok :- :fixnum) (best-s -1.0e30 :- :flonum))
              (if (fx>= i nb)
                best-t
                (let* ((tk   (u32vector-ref idxs i))
                       (vv   (f32vector-ref vals i))
                       (ok?  (and (fx>= tk 0) (fx< tk V) (flfinite? vv)
                                  (not (and excl? (memv tk eos-exclude-toks)))))
                       (sc   (if ok?
                               (if (memv tk damp-toks) (fl- vv delta) vv)
                               -1.0e30)))
                  (if (and ok? (fl> sc best-s))
                    (lp (fx+ i 1) tk sc)
                    (lp (fx+ i 1) best-t best-s)))))))))))

(def (jacobi-device-driver-reset! (drv : jacobi-device-driver)
                                 (init-budget : :fixnum := 3)) => :void
  (using (d drv :- jacobi-device-driver)
    (jacobi-planner-reset! d.planner init-budget)
    (emmu-kv-tree-reset! d.kv-tree)
    (do ((i 0 (fx+ i 1))) ((fx>= i 8)) (s32vector-set! d.hist-ring i -1))
    (set! d.hist-len 0)
    (set! d.prev-tok -1)
    (set! d.waves-run 0)
    (set! d.tokens-committed 0)
    (set! d.j-slots-total 0)
    (set! d.confined-drops 0)
    (set! d.causal-exact-rows 0)
    (set! d.causal-blocked-rows 0)
    (set! d.last-wave-ncmp? #f)
    (set! d.escape-ban-toks '())
    (set! d.soft-ban-toks '())
    (set! d.post-close-ban-toks '())
    (set! d.escape-eos-exclude-toks '())
    (set! d.in-think-eos-redirect-tok -1)
    (set! d.escape-damping-delta 14.0)
    (set! d.soft-damping-delta 3.0)
    (set! d.escape-ban-ttl 0)
    (set! d.escape-force-tok -1)
    (set! d.escape-count 0)
    (set! d.escape-ood-exhausted? #f)
    (set! d.b1-cal? #f)
    (set! d.mtp-passed-ewma 0.0)
    (set! d.mtp-tested-ewma 0.0)
    (set! d.mtp-delta-num-ewma 0.0)
    (set! d.mtp-delta-den-ewma 0.0)
    (speculative-roi-gate-reset! d.mtp-roi-gate))
  (void))

;; Index exact 2-token context bigrams -> up-to-4-token continuations from a
;; prompt or prior-turn token sequence into the bounded Jacobi n-gram pool.
(def (jacobi-device-seed-tokens! (drv : jacobi-device-driver) toks) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (let* ((vec (cond
                  ((s32vector? toks) toks)
                  ((vector? toks)
                   (let* ((n (vector-length toks)) (sv (make-s32vector n 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i n) sv)
                       (s32vector-set! sv i (:- (vector-ref toks i) :fixnum)))))
                  ((list? toks)
                   (let* ((n (length toks)) (sv (make-s32vector n 0)))
                     (let lp ((xs toks) (i 0))
                       (if (null? xs) sv
                         (begin (s32vector-set! sv i (:- (car xs) :fixnum))
                                (lp (cdr xs) (fx+ i 1)))))))
                  (else '#s32())))
           (n   (s32vector-length vec))
           (pool (jacobi-lookahead-planner-pool d.planner))
           (tmp (make-s32vector 4 0))
           (ins 0))
      (do ((i 1 (fx+ i 1))) ((fx>= i (fx- n 1)))
        (let* ((prev (s32vector-ref vec (fx- i 1)))
               (cur  (s32vector-ref vec i))
               (len  (fxmin 4 (fx- (fx- n i) 1))))
          (do ((k 0 (fx+ k 1))) ((fx>= k len))
            (s32vector-set! tmp k (s32vector-ref vec (fx+ i (fx+ k 1)))))
          (%insert-bigram-seq! pool prev cur tmp len)
          (set! ins (fx+ ins 1))))
      ;; Prime rolling history tail so the very first decode token has `prev-tok`.
      (when (fx>= n 2)
        (set! d.prev-tok (s32vector-ref vec (fx- n 2))))
      (let* ((keep (fxmin 8 n))
             (off  (fx- n keep)))
        (do ((k 0 (fx+ k 1))) ((fx>= k keep))
          (s32vector-set! d.hist-ring k (s32vector-ref vec (fx+ off k))))
        (set! d.hist-len keep))
      ins)))

;; Synchronize driver history, bigram pool, ROI canary state, and LM-head seeds
;; after an external step (`R1` forced stride, `MoECertifiedSparseDriver`, or `CEGAR`).
(def (jacobi-device-observe-external-tokens! (drv : jacobi-device-driver)
                                            (root-tok : :fixnum)
                                            (emitted : :s32vector)
                                            (n-emit : :fixnum)
                                            (wave-us : :flonum)
                                            (cold-tape? : :boolean := #f)) => :void
  (using (d drv :- jacobi-device-driver)
    (when (fx> n-emit 0)
      (when (fx= d.hist-len 0) (%push-hist-and-harvest! d root-tok))
      (set! d.prev-tok (if (fx>= n-emit 2)
                         (s32vector-ref emitted (fx- n-emit 2))
                         root-tok))
      (do ((i 0 (fx+ i 1))) ((fx>= i n-emit))
        (%push-hist-and-harvest! d (s32vector-ref emitted i)))
      (when (fx= n-emit 1)
        (%observe-b1-us! d wave-us cold-tape?))
      (jacobi-observe-wave-outcome! d.planner n-emit (flmax 1.0 wave-us) d.base-b1-us '#s32() 0 -1)
      (let ((slot (jacobi-lookahead-planner-sub-ms-slot-opt d.planner)))
        (when (and slot (SubMsDraftSlotIface? slot))
          (SubMsDraftSlotIface-observe-commit! slot emitted n-emit)))
      (when d.pruner-opt
        (exact-lmhead-pruner-update-seeds!
          d.pruner-opt
          (let lp ((i 0) (acc '()))
            (if (fx>= i n-emit) (reverse acc)
              (lp (fx+ i 1) (cons (s32vector-ref emitted i) acc))))))
      (set! d.last-wave-ncmp? #f)
      (set! d.waves-run (fx+ d.waves-run 1))
      (set! d.tokens-committed (fx+ d.tokens-committed n-emit))))
  (void))

(def (%push-hist-and-harvest! (d : jacobi-device-driver) (tok : :fixnum)) => :void
  (let* ((pool (jacobi-lookahead-planner-pool d.planner))
         (ring d.hist-ring)
         (len  d.hist-len))
    (if (fx< len 8)
      (begin
        (s32vector-set! ring len tok)
        (set! d.hist-len (fx+ len 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i 7))
          (s32vector-set! ring i (s32vector-ref ring (fx+ i 1))))
        (s32vector-set! ring 7 tok)))
    ;; Insert exact `(prev, cur) -> [next1..nextK]` for suffixes ending at `tok`.
    (let ((cur-len d.hist-len)
          (tmp d.j-preds-scratch))
      (do ((start 0 (fx+ start 1))) ((fx>= start (fx- cur-len 2)))
        (let* ((p   (s32vector-ref ring start))
               (c   (s32vector-ref ring (fx+ start 1)))
               (rem (fxmin 4 (fx- cur-len (fx+ start 2)))))
          (when (fx> rem 0)
            (do ((k 0 (fx+ k 1))) ((fx>= k rem))
              (s32vector-set! tmp k (s32vector-ref ring (fx+ start (fx+ 2 k)))))
            (%insert-bigram-seq! pool p c tmp rem))))))
  (void))

;; Build a committable verification chain `V` (`[0 .. v-n)`) anchored at `root-tok`.
;; Priority:
;;   1. High-precision 2-token bigram `(prev-tok, root-tok)` match from the
;;      Jacobi N-gram pool (exact prompt/history/Jacobi fixed-point reuse;
;;      fires EVEN when `lookahead-budget == 0` because precision is near 100%!).
;;   2. Unigram pool or `SubMsDraftSlotIface` (`ShadowDraftMtpDriver.`) ONLY when
;;      the online Break-Even ROI Gate has `lookahead-budget > 0`, ensuring
;;      strict 0-regret `B=1` throughput on incompressible novel prose!
(def (jacobi-device-draft-v! (drv : jacobi-device-driver)
                            (root-tok : :fixnum)
                            (out-toks : :s32vector)
                            (out-pars : :s32vector)
                            (cap : :fixnum := 8)) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (let* ((hw-lim (if d.has-rec? 8 16))
           (lim (fxmin (fxmin cap hw-lim)
                       (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
      (s32vector-set! out-toks 0 root-tok)
      (s32vector-set! out-pars 0 -1)
      (if (fx<= lim 1)
        1
        (let* ((max-d  (fx- lim 1))
               (tmp    (make-s32vector 4 0))
               (pool   (jacobi-lookahead-planner-pool d.planner))
               (budget (jacobi-lookahead-planner-lookahead-budget d.planner))
               ;; Multi-hop exact bigram chaining: follow `(prev, cur) -> [t1..t4]`
               ;; across consecutive hops up to `max-d` (Zero-Blit GDN <= 8, pure-attn <= 16).
               (bg-tot
                 (let hop ((prev d.prev-tok) (cur root-tok) (written 0 :- :fixnum)) => :fixnum
                   (if (or (fx< prev 0) (fx>= written max-d))
                     written
                     (let* ((want (fxmin 4 (fx- max-d written)))
                            (got  (jacobi-ngram-pool-probe! pool (%bigram-key prev cur) tmp want)))
                       (if (fx<= got 0)
                         written
                         (begin
                           (do ((i 0 (fx+ i 1))) ((fx>= i got))
                             (let ((idx (fx+ written (fx+ i 1))))
                               (s32vector-set! out-toks idx (s32vector-ref tmp i))
                               (s32vector-set! out-pars idx (fx- idx 1))))
                           (let* ((new-w (fx+ written got))
                                  (n-cur (s32vector-ref out-toks new-w))
                                  (n-prv (s32vector-ref out-toks (fx- new-w 1))))
                             (hop n-prv n-cur new-w))))))))
               (slot   (jacobi-lookahead-planner-sub-ms-slot-opt d.planner)))
          (cond
            ((fx> bg-tot 0) (fx+ 1 bg-tot))
            ((and (fx> budget 0) slot (SubMsDraftSlotIface? slot))
             (let* ((s-tmp (make-s32vector (fxmin 3 max-d) 0))
                    (sn    (fxmax 0 (fxmin (fxmin 3 max-d)
                                           (:- (SubMsDraftSlotIface-propose-lookahead! slot root-tok s-tmp (fxmin 3 max-d))
                                               :fixnum)))))
               (do ((i 0 (fx+ i 1))) ((fx>= i sn))
                 (s32vector-set! out-toks (fx+ i 1) (s32vector-ref s-tmp i))
                 (s32vector-set! out-pars (fx+ i 1) i))
               (fx+ 1 sn)))
            (else 1)))))))

;; Execute ONE coalesced Zero-Contamination `V ∪ J` tree wave on live Metal silicon:
;;   - `v-toks[0..v-n-1]` / `v-pars[0..v-n-1]`: committable verification sub-tree `V`
;;   - Appends strictly `non_committable` parallel Jacobi slots `J = [v-n .. tot - 1]`
;;   - On MoE models, arms `mg_moe_confine_lookahead_b` (`0 B` extra MoE expert DRAM!)
;;   - Commits ONLY `V` via `emmu-kv-commit-greedy-path! ... v-n` (`0` KV/GDN contamination!)
;;   - Harvests `J` predictions `[v-n .. tot - 1]` into Jacobi N-gram pool & ROI gate!
;; Returns `(values n-acc nan-inf j-n wave-drops)`.
(def (jacobi-device-exec-wave! (drv : jacobi-device-driver)
                              (v-toks : :s32vector)
                              (v-pars : :s32vector)
                              (v-n : :fixnum)
                              (out-accepted : :s32vector)
                              (akb : :fixnum := 0)
                              (max-cap-override : :fixnum := 0)
                              (forced-prefix-len : :fixnum := 0)
                              on-gpu-inflight-fn: (on-gpu-inflight-fn #f))
  (using (d drv :- jacobi-device-driver)
    (let* ((prog     d.prog)
           (tenc     d.tenc)
           (nops     (gpu-prog-op-count prog))
           ;; Zero-Blit GDN Tree-WY stays strictly `<= 8` on branching trees, while
           ;; linear GDN chains (`save-rec = 1`, zero-replay on full accept) scale
           ;; cleanly to `16`; pure-attention AMX trees scale up to `32` slots!
           (v-chain? (let lp ((i 1 :- :fixnum)) => :boolean
                       (or (fx>= i v-n)
                           (and (fx= (s32vector-ref v-pars i) (fx- i 1))
                                (lp (fx+ i 1))))))
           (hw-lim   (cond
                       ;; `FP-1a`/`FP-1b`/`ND-1a` & `GG-4b`: 64-node fused linear (GDN+PLE+Attn) OR multi-branch tree (pure-Attn/MoE)!
                       ((and (fx> forced-prefix-len 0) (or v-chain? (and (not d.has-rec?) (not d.has-ple?)))) +emmu-kv-max-nodes+)
                       ((not d.has-rec?) 32)
                       (v-chain? 16)
                       (else 8)))
           (hw-cap   (if (fx> max-cap-override 0)
                       (fxmax 1 (fxmin hw-lim max-cap-override))
                       hw-lim))
           (pos0     (gpu-prog-pos prog))
           (max-seq  (gpu-prog-max-seq prog))
           (seq-cap  (fxmax 1 (fxmin hw-cap (fx- max-seq pos0))))
           (hard-esc? (jacobi-device-hard-escape-active? d))
           (post-grd? (or (pair? d.soft-ban-toks) (pair? d.post-close-ban-toks)))
           (v-clamped (if hard-esc? 1 (fxmax 1 (fxmin v-n seq-cap))))
           (fpl       (if hard-esc? 0 (fxmax 0 (fxmin forced-prefix-len (fx- v-clamped 1)))))
           (t-s32    d.toks-scratch)
           (p-s32    d.pars-scratch))
      ;; Clear stale OOD exhaustion at every wave start.
      (set! d.escape-ood-exhausted? #f)
      (do ((i 0 (fx+ i 1))) ((fx>= i v-clamped))
        (s32vector-set! t-s32 i (s32vector-ref v-toks i))
        (s32vector-set! p-s32 i (s32vector-ref v-pars i)))
      ;; Opt-in RFC-0005 Dim I-B: project non-root draft tokens into `V_N = {v : N(v)=v}` before GPU staging!
      (when (and (canonical-quotient-session? d.quotient-opt)
                 (quotient-session-active? (:- d.quotient-opt canonical-quotient-session))
                 (fx= fpl 0))
        (quotient-project-draft-tree! (:- d.quotient-opt canonical-quotient-session) t-s32 p-s32 v-clamped))
      ;; Pure-attention wide verification trees (`v-clamped > 16`) or fused
      ;; `R1`+Tree waves (`fpl > 0`) bypass `J` lookahead bloat (`jn = 0`) and
      ;; stage directly onto `emmu-kv-stage-tree!` (`max-nodes = 64`).
      (let* ((direct-v? (or hard-esc? (fx> v-clamped 16) (fx> fpl 0)
                            (and d.has-rec? v-chain? (fx> v-clamped 8))))
             (plan      (if direct-v?
                          #f
                          (let ((plan-cap (if (or (fx>= v-clamped 4) (and d.has-moe? (fx>= v-clamped 2))) v-clamped (fxmin 16 seq-cap))))
                            (jacobi-plan-disjoint-wave! d.planner t-s32 p-s32 v-clamped plan-cap d.has-rec?))))
             (vc        (if direct-v? v-clamped (jacobi-wave-plan-verify-count plan)))
             (jn        (if direct-v? 0 (jacobi-wave-plan-lookahead-count plan)))
             (tot       (if direct-v? v-clamped (jacobi-wave-plan-total-slots plan)))
             (stage-t   (if direct-v? t-s32 (jacobi-wave-plan-slot-tokens plan)))
             (stage-p   (if direct-v? p-s32 (jacobi-wave-plan-slot-parents plan)))
             (st        d.kv-tree)
             (t0        (%now-us))
             (tm0       (if tenc (graph-tape-encoder-cache-misses tenc) 0))
             (use-conf? (and d.has-moe? (fx> jn 0) (fx>= d.confine-buf-id 0)))
             ;; Warm-Probe ROI-gated `ExactBitplaneLmHeadPruner.` admission (`OS-3`):
             ;; `B = 1` calibrates & runs via `jacobi-device-direct-b1-pruner-admitted?`;
             ;; `2 <= B <= 4` fuses `m4` 1-CB strictly under `BoundedKl` once ROI-verified (`state >= 3, ok = #t`).
             ;; `B >= 5` is unconditionally rejected (`m8` spill/overflow guard).
             (prn-q6k?  (and d.pruner-opt (exact-lmhead-pruner-q6k? d.pruner-opt)
                             (exact-lmhead-pruner-should-use? d.pruner-opt)))
             (sl-act?   (fx>= (graph-tape-encoder-shortlist-buf-id tenc) 0))
             (b1-cert?  (%prog-b1-pruner-cert-admissible? prog))
             (pdrv-cur  (pre-wired-expert-slab-driver-for-prog prog))
             (bkl-cur?  (and pdrv-cur (eq? (pre-wired-expert-slab-driver-cert-kind pdrv-cur) 'bounded-kl)))
             (prn-elig? (and (not hard-esc?) prn-q6k? (fx= tot 1) b1-cert? (not sl-act?)))
             (use-prn?  (if (fx= tot 1)
                          (jacobi-device-direct-b1-pruner-admitted?
                            prn-elig? d.pruner-roi-state d.pruner-roi-ok?)
                          (lmhead-pruner-fused-batch-admissible?
                            (and prn-q6k? #t) (and bkl-cur? #t) b1-cert?
                            (and hard-esc? #t) sl-act?
                            (and (fx>= d.pruner-roi-state 3) d.pruner-roi-ok?)
                            tot))))
        (gpu-prog-ensure-batch-capacity! prog tot)
        (if (not (emmu-kv-stage-tree! st pos0 stage-t stage-p
                                      tot #f (and d.has-rec? d.has-ple?)
                                      (if d.has-rec? 8 #f)))
          (values 0 1 0 0)
          (let* ((eff-n    (emmu-kv-tree-state-eff-n st))
                 (eff-vc   (fxmin vc eff-n))
                 (eff-jn   (fxmax 0 (fx- eff-n eff-vc)))
                 (preds    (emmu-kv-tree-state-pred-tokens st))
                 (plan-u8  (emmu-kv-tree-state-plan-u8 st))
                 (is-tree? (fx= (u8vector-ref plan-u8 1024) 1))
                 ;; Linear chains (`not is-tree?`) run in inline-snapshot write mode (`save-rec=1`)
                 ;; so 100% full-accept waves commit in `0.00 ms` with ZERO replay CB!
                 ;; Both branching trees (`gdn-ro=2`, non-PLE) and linear speculative chains
                 ;; (`gdn-ro=1`, including PLE models via `has-ple-snap?` + 1-CB commit replay!)
                 ;; use zero-mutation read-only GDN (`save-rec=2`), unlocking Over-RAM 1-CB
                 ;; Split-Indirect (`ro_gdn_linear_ple_split_ind_sound`).
                 (ro-gdn?  (jacobi-ro-gdn-linear-ple-admissible? d.has-rec? eff-n d.has-ple? is-tree?))
                 (save-rec (cond ((not (and d.has-rec? (fx> eff-n 1))) 0)
                                 (ro-gdn? 2)
                                 (else 1))))
            (let ((rc
                   (dynamic-wind
                     (lambda ()
                       (when (and use-conf? (fx> eff-jn 0))
                         (graph-tape-set-moe-verify-count! tenc eff-vc d.confine-buf-id)))
                     (lambda ()
                       (let ((r0 (gpu-prog-begin-wave! prog (emmu-kv-tree-state-eff-tokens st)
                                                       eff-n save-rec plan-u8)))
                         (if (not (fx= r0 0))
                           r0
                           (let* ((tkt  (if use-prn?
                                          (let* ((pdrv (pre-wired-expert-slab-driver-for-prog prog))
                                                 (ex-only? (not (and pdrv (eq? (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl)))))
                                            (exact-lmhead-pruner-submit-fused! d.pruner-opt tenc eff-n pos0 akb 0.0 0 #f 1.0 ex-only?))
                                          (let ((cur-sp (current-fused-prefill-spine-row)))
                                            (parameterize ((current-fused-prefill-spine-row
                                                             (if (fx>= cur-sp 0) cur-sp (if (fx> fpl 0) fpl -1))))
                                              (graph-tape-submit-range! tenc 0 nops eff-n pos0 1 akb)))))
                                  ;; `CP-1`/`CP-2`: GPU ticket `tkt` is now in-flight (`max_concurrent_device == 1`);
                                  ;; invoke caller's pure-CPU overlap hook BEFORE waiting on Metal silicon!
                                  (_ov  (when (and (procedure? on-gpu-inflight-fn) (fx>= tkt 0))
                                          (on-gpu-inflight-fn)))
                                  (r1   (if (fx>= tkt 0) (gpu-prog-wait-ticket! prog tkt) -1)))
                             (gpu-prog-release-tickets! prog)
                             (if (fx= r1 0)
                               (gpu-prog-end-wave! prog eff-n 1 0 preds d.st4)
                               -1)))))
                     (lambda ()
                       (when (and use-conf? (fx> eff-jn 0))
                         (graph-tape-clear-moe-verify-count! tenc))))))
              (let ((nanf (u32vector-ref d.st4 0)))
                (if (or (not (fx= rc 0)) (fx> nanf 0))
                  (begin
                    (gpu-prog-set-pos! prog pos0)
                    (when (and d.has-rec? (fx> eff-n 1) (not ro-gdn?)) (gpu-prog-recur-restore! prog))
                    (values 0 1 0 0))
                  (begin
                    ;; Redirect premature `<eos>` inside `<think>` cleanly to `</think>` across ALL
                    ;; speculative rows `0..eff-vc-1` (preserves multi-token speed & guarantees zero empty answers).
                    (when (and (fx>= d.in-think-eos-redirect-tok 0)
                               (pair? d.escape-eos-exclude-toks))
                      (let lp-eos ((k 0 :- :fixnum))
                        (when (and (fx< k eff-vc) (fx>= d.in-think-eos-redirect-tok 0))
                          (if (memv (s32vector-ref preds k) d.escape-eos-exclude-toks)
                            (begin
                              (s32vector-set! preds k d.in-think-eos-redirect-tok)
                              (set! d.in-think-eos-redirect-tok -1)
                              (set! d.escape-count (fx+ d.escape-count 1)))
                            (lp-eos (fx+ k 1))))))
                    ;; Decoupled post-prediction guard & hard escape (`DecoupledGuardSpeculationAndHttpParitySafety.lean`):
                    ;; - Row 0 damping runs ONLY if `hard-esc?` OR `preds[0]` actually hits a passive ban.
                    ;; - Multi-token speculative rows `1..n-acc-1` are checked post-commit and truncated
                    ;;   strictly before any banned speculative row, preserving 100% of clean multi-token waves!
                    (let ((row0-clamped? #f)
                          (snap-pc-bans  d.post-close-ban-toks)
                          (snap-sb-bans  d.soft-ban-toks))
                      (when (or hard-esc? post-grd?)
                        (let* ((orig    (s32vector-ref preds 0))
                               (pc-hit? (and (pair? snap-pc-bans) (memv orig snap-pc-bans)))
                               (eff-ban (append snap-pc-bans d.escape-ban-toks snap-sb-bans))
                               (hard-e? (fx> d.escape-ban-ttl 0)))
                          (cond
                            ((fx>= d.escape-force-tok 0)
                             (s32vector-set! preds 0 d.escape-force-tok)
                             (set! d.escape-force-tok -1)
                             (set! d.escape-count (fx+ d.escape-count 1))
                             (set! row0-clamped? #t))
                            (pc-hit?
                             ;; Structural barrier for post-close reasoning tags and empty-answer post-close EOS.
                             (let* ((eos-hit? (and (pair? d.escape-eos-exclude-toks)
                                                   (memv orig d.escape-eos-exclude-toks)))
                                    (pc-ban   (if eos-hit? (append eff-ban d.escape-eos-exclude-toks) eff-ban))
                                    (pc-del   (if eos-hit? 24.0 12.0))
                                    (rep      (%damp-lm-block-tok prog tenc nops pc-ban orig pc-del
                                                                  (if eos-hit? '() d.escape-eos-exclude-toks))))
                               (when (and (fx>= rep 0) (not (fx= rep orig)))
                                 (s32vector-set! preds 0 rep)
                                 (set! row0-clamped? #t))))
                            ((and (pair? eff-ban) (memv orig eff-ban))
                             (let* ((delta (if hard-e? d.escape-damping-delta d.soft-damping-delta))
                                    (rep   (%damp-lm-block-tok prog tenc nops eff-ban orig delta
                                                               d.escape-eos-exclude-toks)))
                               (if (and (fx>= rep 0) (not (fx= rep orig)))
                                 (begin
                                   (s32vector-set! preds 0 rep)
                                   (set! d.escape-count (fx+ d.escape-count 1))
                                   (set! row0-clamped? #t))
                                 (when hard-e?
                                   (set! d.escape-ood-exhausted? #t)))))))
                        (set! d.soft-ban-toks '())
                        (when (fx> d.escape-ban-ttl 0)
                          (set! d.escape-ban-ttl (fx- d.escape-ban-ttl 1))
                          (when (fx<= d.escape-ban-ttl 0)
                            (set! d.escape-ban-toks '()))))
                      ;; Strict Zero-Contamination Commit: walk ONLY `V = [0, commit-vc)`,
                      ;; unconditionally committing `R1` forced prefix `[1 .. fpl]`!
                      (let* ((commit-vc (if row0-clamped? 1 eff-vc))
                             (q-fn  (and (canonical-quotient-session? d.quotient-opt)
                                         (quotient-session-active? (:- d.quotient-opt canonical-quotient-session))
                                         (let ((qs (:- d.quotient-opt canonical-quotient-session)))
                                           (lambda (dt tt) (quotient-admit-token-match! qs dt tt)))))
                             (cres  (emmu-kv-commit-greedy-path! st preds out-accepted commit-vc fpl q-fn))
                             (raw-acc (emmu-kv-commit-result-n-acc cres))
                             ;; Multi-token passive guard truncation (`post_guard_never_emits_banned_speculative_row`):
                             ;; if any speculative row `k in 1..raw-acc-1` hits `post-close-ban-toks` or `soft-ban-toks`,
                             ;; truncate acceptance cleanly to `k` without clamping healthy waves to `B=1`!
                             (n-acc (if (and (not hard-esc?) post-grd? (fx> raw-acc 1))
                                      (let lp-pg ((k 1 :- :fixnum))
                                        (if (fx>= k raw-acc)
                                          raw-acc
                                          (let ((tk (s32vector-ref out-accepted k)))
                                            (if (or (and (pair? snap-pc-bans) (memv tk snap-pc-bans))
                                                    (and (pair? snap-sb-bans) (memv tk snap-sb-bans)))
                                              k
                                              (lp-pg (fx+ k 1))))))
                                      raw-acc))
                             (trunc? (fx< n-acc raw-acc))
                             (_qob  (when (canonical-quotient-session? d.quotient-opt)
                                      (quotient-session-observe-tokens!
                                        (:- d.quotient-opt canonical-quotient-session) out-accepted n-acc)))
                             (ncmp? (or (emmu-kv-commit-result-needs-compact? cres) (and trunc? (fx> n-acc 1))))
                             (new-p (if trunc? (fx+ pos0 n-acc) (emmu-kv-commit-result-new-spine-len cres)))
                             (need-rep? (and d.has-rec? (fx> eff-n 1) (or ro-gdn? (fx< n-acc eff-n)))))
                    ;; Single-CB fused commit (`0 CBs` on full linear accept, `1 CB` on partial/tree!)
                    (if (or ncmp? need-rep?)
                      (begin
                        (gpu-prog-set-pos! prog pos0)
                        (gpu-prog-commit-wave-1cb!
                          prog n-acc need-rep?
                          (emmu-kv-tree-state-plan-u8 st) ncmp? need-rep?))
                      (gpu-prog-advance-ple-host! prog))
                    (gpu-prog-set-pos! prog new-p)
                    (let* ((w-us    (flmax 1.0 (fl- (%now-us) t0)))
                           (w-drops (if (and use-conf? (fx> eff-jn 0))
                                      (let-values (((r-dr _r-rh) (jacobi-device-read-moe-row-stats! d eff-n)))
                                        (let ((cmask (moe-causal-cone-zero-drop-mask
                                                       (emmu-kv-tree-state-eff-parents st) r-dr eff-n)))
                                          (do ((b 0 (fx+ b 1))) ((fx>= b eff-n))
                                            (if (vector-ref cmask b)
                                              (set! d.causal-exact-rows (fx+ d.causal-exact-rows 1))
                                              (set! d.causal-blocked-rows (fx+ d.causal-blocked-rows 1)))))
                                        (u32vector-ref d.drops-u32 0))
                                      0))
                           (anchor  (s32vector-ref out-accepted (fx- n-acc 1))))
                      (when (fx= eff-n 1)
                        (%observe-b1-us! d w-us (and tenc (fx> (graph-tape-encoder-cache-misses tenc) tm0)))
                        (when prn-elig?
                          (let ((w-i (fxmax 1 (inexact->exact (round w-us)))))
                            (cond
                              ((fx= d.pruner-roi-state 0)
                               (set! d.pruner-native-us w-i)
                               (set! d.pruner-roi-state 1))
                              ((and (fx= d.pruner-roi-state 1) use-prn?)
                               ;; `SB-42a`: Discard cold Wave #1 pruner PSO/tape warmup latency!
                               (exact-lmhead-pruner-record-outcome! d.pruner-opt)
                               (set! d.pruner-roi-state 2))
                              ((and (fx= d.pruner-roi-state 2) use-prn?)
                               (exact-lmhead-pruner-record-outcome! d.pruner-opt)
                               (set! d.pruner-roi-ok?
                                 (shannon-bpat-pruner-roi-admissible? d.pruner-native-us w-i))
                               (set! d.pruner-roi-state 3))
                              (use-prn?
                               (exact-lmhead-pruner-record-outcome! d.pruner-opt))))))
                      (when (and (fx> eff-n 1) use-prn?)
                        (exact-lmhead-pruner-record-outcome! d.pruner-opt))
                      ;; 1. Harvest exact committed token trajectory into rolling bigram pool!
                      (let ((root-t (s32vector-ref (emmu-kv-tree-state-eff-tokens st) 0)))
                        (when (fx= d.hist-len 0) (%push-hist-and-harvest! d root-t))
                        (set! d.prev-tok (if (fx>= n-acc 2)
                                           (s32vector-ref out-accepted (fx- n-acc 2))
                                           root-t))
                        (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
                          (%push-hist-and-harvest! d (s32vector-ref out-accepted i))))
                      ;; 2. Harvest true `(par-tok, in-j) -> [out-j, ...]` Jacobi lookahead transitions!
                      (let ((pool  (jacobi-lookahead-planner-pool d.planner))
                            (etoks (emmu-kv-tree-state-eff-tokens st))
                            (epars (emmu-kv-tree-state-eff-parents st))
                            (tmp1  d.j-preds-scratch))
                        (do ((j 0 (fx+ j 1))) ((fx>= j eff-jn))
                          (let* ((slot-i (fx+ eff-vc j))
                                 (par-i  (s32vector-ref epars slot-i))
                                 (in-j   (s32vector-ref etoks slot-i))
                                 (out-j  (s32vector-ref preds slot-i)))
                            (when (fx>= par-i 0)
                              (let ((par-t (s32vector-ref etoks par-i)))
                                (s32vector-set! tmp1 0 out-j)
                                (%insert-bigram-seq! pool par-t in-j tmp1 1))))))
                      ;; 3. Update online Break-Even ROI state machine (pass `lookahead-n = 0`
                      ;;    so raw unaligned `j-preds` never pollute unigram pool keys!).
                      (jacobi-observe-wave-outcome!
                        d.planner n-acc w-us d.base-b1-us '#s32() 0 -1)
                      (let ((slot (jacobi-lookahead-planner-sub-ms-slot-opt d.planner)))
                        (when (and slot (SubMsDraftSlotIface? slot))
                          (SubMsDraftSlotIface-observe-commit! slot out-accepted n-acc)))
                      (when d.pruner-opt
                        (exact-lmhead-pruner-update-seeds!
                          d.pruner-opt
                          (let lp ((i 0) (acc '()))
                            (if (fx>= i n-acc) (reverse acc)
                              (lp (fx+ i 1) (cons (s32vector-ref out-accepted i) acc))))))
                      (set! d.last-wave-ncmp? (and ncmp? #t))
                      (set! d.waves-run (fx+ d.waves-run 1))
                      (set! d.tokens-committed (fx+ d.tokens-committed n-acc))
                      (set! d.j-slots-total (fx+ d.j-slots-total eff-jn))
                      (set! d.confined-drops (fx+ d.confined-drops w-drops))
                      (values n-acc 0 eff-jn w-drops))))))))))))))

(def (jacobi-device-driver-stats (drv : jacobi-device-driver)) => :list
  (using (d drv :- jacobi-device-driver)
    (let ((roi (jacobi-planner-roi-snapshot d.planner)))
      `((has-moe?         . ,d.has-moe?)
        (has-rec?         . ,d.has-rec?)
        (waves-run        . ,d.waves-run)
        (tokens-committed . ,d.tokens-committed)
        (j-slots-total       . ,d.j-slots-total)
        (confined-drops      . ,d.confined-drops)
        (causal-exact-rows   . ,d.causal-exact-rows)
        (causal-blocked-rows . ,d.causal-blocked-rows)
        (extra-moe-experts   . 0)
        (base-b1-us       . ,d.base-b1-us)
        (lookahead-budget . ,(jacobi-roi-snapshot-lookahead-budget roi))
        (roi-shrinks      . ,(jacobi-roi-snapshot-roi-shrink-count roi))
        (roi-canaries     . ,(jacobi-roi-snapshot-roi-canary-count roi))
        (pool-hits        . ,(jacobi-roi-snapshot-pool-hits roi))
        (pool-inserts     . ,(jacobi-roi-snapshot-pool-inserts roi))
        (attractor-escapes . ,d.escape-count)
        (mtp-roi-skips     . ,(speculative-roi-gate-roi-skips d.mtp-roi-gate))
        (quotient         . ,(and (canonical-quotient-session? d.quotient-opt)
                                  (quotient-session-stats (:- d.quotient-opt canonical-quotient-session))))))))

(.def (JacobiDeviceDriver. self [AlgorithmEngineBase.])
  feature-name:        'decode-disjoint-parallel-jacobi-lookahead-device
  implementation-name: 'zero-extra-expert-dram-v-union-j-device-driver
  zero-ulp-exact?:     #t
  create:              create-jacobi-device-driver
  seed-tokens!:        jacobi-device-seed-tokens!
  draft-v!:            jacobi-device-draft-v!
  exec-wave!:          jacobi-device-exec-wave!
  set-quotient!:       jacobi-device-set-quotient!
  stats:               jacobi-device-driver-stats)
