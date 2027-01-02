;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Real Multi-Layer GQA-MoE Property-Based & Adversarial Test Suite
;;; for Intent- & Reasoning-Driven Demand-Paged MoE Hot-Reload / Causal Unload
;;; and Shannon Rate-Distortion Adaptive-K Routing (`IRM-1..4`):
;;;   `t/yanxu/Runtime/edvm/edvm-intent-reasoning-moe-hot-reload-pbt-test.ss`.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export edvm-intent-reasoning-moe-hot-reload-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

;; Shapes a multi-layer GQA-MoE model's routers so a realistic subset of intent
;; experts dominate probability mass while cold tail experts carry small mass.
(def (%shape-intent-moe-routers! m (hot-eids : :list))
  (let* ((nl   (model-n-layers m))
         (hdim (model-hidden-dim m))
         (nexp (model-n-routed-experts m))
         (lvec (model-prop m 'layers)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let* ((lw  (vector-ref lvec l))
               (wtr (layer-weights-moe-router lw)))
          (let elp ((e 0))
            (when (fx< e nexp)
              (let ((scale (cond ((eqv? e (car hot-eids)) 6.0)
                                 ((memv e hot-eids)       1.5)
                                 (else                    -3.5)))
                    (off   (fx* e hdim)))
                (let dlp ((d 0))
                  (when (fx< d hdim)
                    (f32vector-set! wtr (fx+ off d) (fl* scale (fl+ 0.25 (fl/ (exact->inexact d) (exact->inexact hdim)))))
                    (dlp (fx+ d 1)))))
              (elp (fx+ e 1)))))
        (llp (fx+ l 1))))
    m))

(def (%make-gqa-moe-test-model)
  (let ((m (model-create-gqa-moe 4 16 4 2 1 8 4 16 8 64 8 9901)))
    (%shape-intent-moe-routers! m '(0 2))))

(def (%f32vec-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (if (fx>= i n) #t
             (if (fl= (f32vector-ref a i) (f32vector-ref b i))
               (lp (fx+ i 1))
               #f))))))

(def edvm-intent-reasoning-moe-hot-reload-pbt-test
  (test-suite "Beyond-Transformer EDVM Intent- & Reasoning-Driven MoE Hot-Reload & Shannon Adaptive-K PBT"

    (test-case "POO Contract & EdvmScopeType: IntentMoeResidencyProto inherits ShannonSourceChannelContractMixin"
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (shannon-source-channel-contract-valid? IntentMoeResidencyProto.) => #t)
      (check (engine-contract-admissible? IntentMoeResidencyProto. 'irm-audit) => #t)
      (let ((caps (engine-capabilities IntentMoeResidencyProto.)))
        (check (and (memq 'intent-driven-moe-hot-reload caps) #t) => #t)
        (check (and (memq 'reasoning-clause-causal-unload caps) #t) => #t)
        (check (and (memq 'shannon-adaptive-k-conformal-tail-prune caps) #t) => #t)
        (check (and (memq 'zero-vram-host-simd-cold-fallback caps) #t) => #t)
        (check (and (memq 'shannon-rate-distortion-source-channel-first-law caps) #t) => #t)))

    (test-case "IRM-1: Real 4-layer GQA-MoE strict 0-ULP lossless/grammar parity AND Shannon adaptive-K savings"
      (reset-intent-moe-residency-metrics!)
      (let* ((m        (%make-gqa-moe-test-model))
             (arena    (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (seq-base (emmu-seq-create arena 8))
             (seq-ex   (emmu-seq-create arena 8))
             (seq-gr   (emmu-seq-create arena 8))
             (seq-ad   (emmu-seq-create arena 8))
             (mf-ex    (create-edvm-seq-manifold 64 4))
             (mf-gr    (create-edvm-seq-manifold 64 4))
             (mf-ad    (create-edvm-seq-manifold 64 4))
             (bk-ex    (create-intent-moe-bank 4 8 base-core-cap: 2 cap-per-layer: 4
                                               tau-tail-bps: 1500 exact-lossless?: #t))
             (bk-gr    (create-intent-moe-bank 4 8 base-core-cap: 2 cap-per-layer: 4
                                               tau-tail-bps: 1500 exact-lossless?: #f))
             (bk-ad    (create-intent-moe-bank 4 8 base-core-cap: 2 cap-per-layer: 4
                                               tau-tail-bps: 1500 exact-lossless?: #f)))
        (attach-edvm-manifold! seq-ex mf-ex)
        (attach-edvm-manifold! seq-gr mf-gr)
        (attach-edvm-manifold! seq-ad mf-ad)
        (edvm-manifold-set-moe-residency-bank! mf-ex bk-ex)
        (edvm-manifold-set-moe-residency-bank! mf-gr bk-gr)
        (edvm-manifold-set-moe-residency-bank! mf-ad bk-ad)
        ;; Proactively hot-reload intent experts `(2)` on all three banks
        (check (edvm-manifold-bind-intent! mf-ex 101 'binding-state-update '(2)) => 4)
        (check (edvm-manifold-bind-intent! mf-gr 101 'binding-state-update '(2)) => 4)
        (check (edvm-manifold-bind-intent! mf-ad 101 'binding-state-update '(2)) => 4)
        ;; 1. Strict exact-lossless must match baseline traditional Top-K 0-ULP bitwise!
        (let-values (((w-b l-b _s1) (forward-row-step! m seq-base 0 7 #f #t 0 4 #f))
                     ((w-e l-e _s2) (forward-row-step! m seq-ex   0 7 #f #t 0 4 #f)))
          (check w-e => w-b)
          (check (%f32vec-exact-eq? l-e l-b) => #t)
          (check (cdr (assq 'tail-pruned (intent-moe-bank-stats bk-ex))) => 0)
          (check (cdr (assq 'adaptive-experts (intent-moe-bank-stats bk-ex))) =>
                 (cdr (assq 'fixed-topk-experts (intent-moe-bank-stats bk-ex)))))
        ;; 2. Grammar-constrained decoding MUST fail closed to 0-ULP zero pruning!
        (let* ((gmask #xFFFFFFFF) ;; non-zero grammar bitmask
               (seq-b2 (emmu-seq-create arena 8)))
          (let-values (((w-b2 l-b2 _s3) (forward-row-step! m seq-b2 0 7 gmask #t 0 4 #f))
                       ((w-g  l-g  _s4) (forward-row-step! m seq-gr 0 7 gmask #t 0 4 #f)))
            (check w-g => w-b2)
            (check (%f32vec-exact-eq? l-g l-b2) => #t)
            (check (cdr (assq 'tail-pruned (intent-moe-bank-stats bk-gr))) => 0)))
        ;; 3. Shannon Adaptive-K mode breaks fixed Top-K, saving active experts & DMA bytes!
        (let lp ((p 0))
          (when (fx< p 6)
            (forward-row-step! m seq-ad p (fx+ 5 p) #f #f 0 4 #f)
            (lp (fx+ p 1))))
        (let* ((st    (intent-moe-bank-stats bk-ad))
               (fixed (cdr (assq 'fixed-topk-experts st)))
               (adapt (cdr (assq 'adaptive-experts st)))
               (prun  (cdr (assq 'tail-pruned st)))
               (saved (cdr (assq 'saved-expert-bytes st)))
               (hits  (cdr (assq 'hot-hits st))))
          (check (fx< adapt fixed) => #t)
          (check (fx> prun 0) => #t)
          (check (> saved 0) => #t)
          (check (fx> hits 0) => #t))))

    (test-case "IRM-2 & IRM-3: Real user intent hot-reload, <think> reasoning hot-reload, quiescent pin, DReD & WY-Fold zero-zombie unload"
      (let* ((mf   (create-edvm-seq-manifold 64 4))
             (bank (create-intent-moe-bank 4 8 base-core-cap: 2 cap-per-layer: 4)))
        (edvm-manifold-set-moe-residency-bank! mf bank)
        ;; Initial state: only Base-Core `[0 1]` hot
        (check (intent-moe-layer-hot-experts bank 0) => '(0 1))
        (check (intent-moe-can-evict-or-unload? 2 (intent-moe-slot-ref bank 0 0)) => #f)
        (check (intent-moe-can-evict-or-unload? 2 (intent-moe-slot-ref bank 0 1)) => #f)
        ;; 1. Bind User Intent 1 ('binding-state-update, coding experts '(2 3))
        (check (edvm-manifold-bind-intent! mf 1 'binding-state-update '(2 3)) => 8)
        (check (intent-moe-layer-hot-experts bank 0) => '(0 1 2 3))
        (check (intent-moe-layer-live-count bank 0) => 4)
        ;; 2. Enter <think> Reasoning Clause 3 ('symbolic-proof, specialist expert '(4))
        ;;    Bounded capacity=4 must evict one quiescent victim and mount 4 cleanly.
        (check (edvm-manifold-enter-reasoning-phase! mf 3 1 'symbolic-proof '(4)) => 4)
        (check (intent-moe-layer-live-count bank 0) => 4)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 4)) => 'hot-resident)
        (check (intent-moe-slot-owner-clause (intent-moe-slot-ref bank 0 4)) => 3)
        ;; 3. Pin expert 4 on layer 0 (simulating inflight forward wave), then trigger DReD retraction of clause 3!
        (check (intent-moe-pin-expert! bank 0 4) => #t)
        (with-formal-proof-kernel-capability (make-native-leanpoo-proof-kernel-capability)
          (lambda ()
            (check (edvm-manifold-dred-retract-clause! mf 3) => #t)))
        ;; Layer 0 (pinned) MUST stay hot with deferred-unload? = #t (zero UAF!)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 4)) => 'hot-resident)
        (check (intent-moe-slot-deferred-unload? (intent-moe-slot-ref bank 0 4)) => #t)
        ;; Layers 1..3 (unpinned) MUST be immediately cold-unloaded (0 zombies!)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 1 4)) => 'cold-unloaded)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 2 4)) => 'cold-unloaded)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 3 4)) => 'cold-unloaded)
        ;; Unpin layer 0 -> deferred unload completes immediately!
        (check (intent-moe-unpin-expert! bank 0 4) => #t)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 4)) => 'cold-unloaded)
        ;; Base-Core [0 1] strictly immutable throughout!
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 0)) => 'base-core)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 1)) => 'base-core)
        ;; 4. Enter <think> clause 5 -> WY-Fold closes <think> -> immediate zero-zombie unload!
        (check (edvm-manifold-enter-reasoning-phase! mf 5 1 'verification '(5)) => 4)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 5)) => 'hot-resident)
        (check (edvm-manifold-fold-think-unload! mf 5) => 4)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 5)) => 'cold-unloaded)
        ;; 5. Real User Intent switch (Intent 1 -> Intent 2 'orthogonal-unrelated-turn '(6 7)):
        ;;    superseded Intent 1 dynamic experts causally unloaded, Intent 2 experts hot-reloaded!
        (check (edvm-manifold-bind-intent! mf 2 'orthogonal-unrelated-turn '(6 7)) => 8)
        (check (intent-moe-layer-hot-experts bank 0) => '(0 1 6 7))
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 2)) => 'cold-unloaded)
        (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 3)) => 'cold-unloaded)))

    (test-case "IRM-4: Anti-thrash hysteresis zero-VRAM Host-SIMD fallback & 64-trial randomized stress"
      (let* ((bank (create-intent-moe-bank 2 8 base-core-cap: 2 cap-per-layer: 4
                                           tau-tail-bps: 500 promote-threshold: 2
                                           exact-lossless?: #f)))
        (intent-moe-bind-user-intent! bank 10 'read-only-status-audit '(2 3))
        ;; Single-token unpredicted high-mass spike on cold expert 6 (miss-streak=1 < 2):
        ;; MUST route via Host-SIMD fallback with ZERO VRAM hot-bank eviction!
        (let ((scores (f32vector 0.45 0.05 0.05 0.05 0.01 0.01 0.37 0.01)))
          (let-values (((chosen pinned) (intent-moe-route-adaptive! bank 0 scores 8 2 #f)))
            (check (and (memv 6 chosen) #t) => #t)
            (check (memv 6 pinned) => #f)
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 6)) => 'cold-unloaded)
            (check (cdr (assq 'host-simd-fallbacks (intent-moe-bank-stats bank))) => 1)
            (intent-moe-unpin-experts! bank 0 pinned))
          ;; Second consecutive high-mass hit on expert 6 (miss-streak=2 >= 2) triggers demand hot-reload!
          (let-values (((chosen2 pinned2) (intent-moe-route-adaptive! bank 0 scores 8 2 #f)))
            (check (and (memv 6 chosen2) #t) => #t)
            (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 6)) => 'hot-resident)
            (check (fx<= (intent-moe-layer-live-count bank 0) 4) => #t)
            (intent-moe-unpin-experts! bank 0 pinned2)))
        ;; 64-trial randomized multi-intent / multi-clause fuzz preserving capacity & zero-zombie laws
        (let lp ((t 0) (s 4242))
          (when (fx< t 64)
            (let* ((s1  (%lcg-next s))
                   (s2  (%lcg-next s1))
                   (op  (fxmodulo s1 4))
                   (eid (fx+ 2 (fxmodulo s2 6)))
                   (cid (fx+ 1 (fxmodulo s1 7))))
              (cond
                ((fx= op 0) (intent-moe-bind-user-intent! bank (fx+ 1 (fxmodulo s2 5)) 'binding-state-update (list eid)))
                ((fx= op 1) (intent-moe-enter-reasoning-phase! bank cid 'latent-loop (list eid)))
                ((fx= op 2) (intent-moe-unload-reasoning-clause! bank cid))
                (else       (intent-moe-hot-reload-expert! bank 0 eid)))
              ;; Invariants after EVERY randomized transition:
              (check (fx<= (intent-moe-layer-live-count bank 0) 4) => #t)
              (check (fx<= (intent-moe-layer-live-count bank 1) 4) => #t)
              (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 0)) => 'base-core)
              (check (intent-moe-slot-tier (intent-moe-slot-ref bank 0 1)) => 'base-core)
              (when (fx= op 2)
                ;; Zero zombies for retracted clause `cid` across all dynamic experts!
                (let zlp ((e 2))
                  (when (fx< e 8)
                    (let ((sl (intent-moe-slot-ref bank 0 e)))
                      (check (and (eq? (intent-moe-slot-tier sl) 'hot-resident)
                                  (fx= (intent-moe-slot-owner-clause sl) cid)
                                  (fx= (intent-moe-slot-inflight-pins sl) 0))
                             => #f))
                    (zlp (fx+ e 1)))))
              (lp (fx+ t 1) s2))))))))
