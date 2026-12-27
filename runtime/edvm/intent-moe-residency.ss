;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/intent-moe-residency
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Intent- & Reasoning-Driven Demand-Paged MoE Hot-Reload / Causal Unload
;;; and Shannon Rate-Distortion Adaptive-K Router.
;;;
;;; Breaks traditional stateless token-level fixed Top-K MoE by composing
;;; directly over `Std.Contracts` (`ShannonSourceChannelContractMixin.` +
;;; `ThermodynamicContinuumMixin.`) via `:clan/poo` C4 inheritance:
;;;   - Shannon Adaptive-K: Mass-covering adaptive active-expert
;;;     selection (`1 <= K_eff <= K_max`) with exact conformal tail-risk
;;;     conservation and strict `0-ULP` fail-closed exactness under
;;;     `exact-lossless?` or `grammar-constrained?` decoding.
;;;   - Bounded Quiescent Residency: Base-Core `[0 .. base-core-cap)`
;;;     immutability, strict per-layer capacity conservation (`live <= cap`),
;;;     and wait-free `inflight-pins` protection with automatic deferred unload.
;;;   - Causal Zero-Zombie Unload: Immediate unload of unpinned
;;;     dynamic experts upon `DReD` retraction, `<think>` `WY-Fold` closure,
;;;     or real user intent switching, with bitwise frame invariance for
;;;     Base-Core and surviving active clauses/intents.
;;;   - Intent+Reasoning Hot-Reload Dominance: Proactive hot-reload
;;;     on real user intent binding and `<think>` reasoning clause entry, plus
;;;     anti-thrash hysteresis routing one-off cold spikes to zero-VRAM
;;;     Host-SIMD streaming fallback.
;;;
;;; Pure Gerbil Scheme + POO/MOP: zero C/FFI, strict downward layering, strongly typed.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  IntentMoeResidencyProto.
  (struct-out intent-moe-slot)
  (struct-out intent-moe-bank)
  default-intent-moe-telemetry-sink
  intent-moe-residency-metrics
  reset-intent-moe-residency-metrics!
  intent-moe-admit-tail-prune?
  intent-moe-resident-tier?
  intent-moe-demote-tier-once
  intent-moe-tier-bytes
  intent-moe-can-evict-or-unload?
  intent-moe-admit-demand-hot-reload?
  create-intent-moe-bank
  intent-moe-layer-live-count
  intent-moe-layer-hot-experts
  intent-moe-slot-ref
  intent-moe-slot-demote-step!
  intent-moe-coexist-prewave-sync!
  intent-moe-pin-expert!
  intent-moe-unpin-expert!
  intent-moe-unpin-experts!
  intent-moe-hot-reload-expert!
  intent-moe-bind-user-intent!
  intent-moe-enter-reasoning-phase!
  intent-moe-unload-reasoning-clause!
  intent-moe-route-adaptive!
  intent-moe-bank-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open POO Extension Contract over `Std.Contracts` Shannon First Law ───────

(.def (IntentMoeResidencyProto. self [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'edvm-intent-reasoning-moe-residency
  implementation-name:    'shannon-adaptive-k-intent-reasoning-hot-reload-moe
  zero-ulp-exact?:        #t
  default-tau-tail-bps:   800
  promote-miss-threshold: 2
  default-expert-bytes:   1048576)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype IntentMoeResidencyProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-tau-tail-bps) :fixnum) 0)
           (fx<= (:- (.@ m default-tau-tail-bps) :fixnum) 5000)
           (fx>= (:- (.@ m promote-miss-threshold) :fixnum) 1)))

    (.defmethod (engine-capabilities (m (prototype IntentMoeResidencyProto.)))
      (qualifier (policy-append))
      '(intent-driven-moe-hot-reload
        reasoning-clause-causal-unload
        shannon-adaptive-k-conformal-tail-prune
        zero-vram-host-simd-cold-fallback))))

(force-object IntentMoeResidencyProto.)

;; ── Lock-Free 128B `still` Telemetry Sink ────────────────────────────────────

(def +intent-moe-tel-slots+
  '((hot-hits              . 0)
    (tail-pruned           . 1)
    (intent-hot-reloads    . 2)
    (reasoning-hot-reloads . 3)
    (demand-hot-reloads    . 4)
    (causal-unloads        . 5)
    (deferred-unloads      . 6)
    (host-simd-fallbacks   . 7)
    (adaptive-k-saved      . 8)))

(def default-intent-moe-telemetry-sink
  (make-still-telemetry-sink
    10
    '(irm-hot-hits irm-tail-pruned irm-intent-hot-reloads irm-reasoning-hot-reloads
      irm-demand-hot-reloads irm-causal-unloads irm-deferred-unloads
      irm-host-simd-fallbacks irm-adaptive-k-saved irm-reserved)))

(def (%irm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-intent-moe-telemetry-sink slot delta))
  (void))

(def (%irm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-intent-moe-telemetry-sink slot)))
    s))

(def (intent-moe-residency-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%irm-tel-ref (cdr kv)))) +intent-moe-tel-slots+))

(def (reset-intent-moe-residency-metrics!) => :void
  (telemetry-sink-reset! default-intent-moe-telemetry-sink)
  (void))

;; ── Typed Per-Layer Residency Slot & Bank ────────────────────────────────────

(defstruct intent-moe-slot
  ((layer            : :fixnum)
   (eid              : :fixnum)
   (tier             : :symbol)   ;; 'base-core | 'hot-resident | 'q2-eora | 'q2-warm | 'cold-unloaded
   (owner-intent     : :fixnum)
   (owner-clause     : :fixnum)
   (inflight-pins    : :fixnum)
   (deferred-unload? : :boolean)
   (deferred-demote? : :boolean)
   (miss-streak      : :fixnum)
   (last-epoch       : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#intent-moe-slot)

(defstruct intent-moe-bank
  ((proto                 : :t)
   (n-layers              : :fixnum)
   (n-experts             : :fixnum)
   (base-core-cap         : :fixnum)
   (cap-per-layer         : :fixnum)
   (expert-bytes          : :fixnum)
   (q2-bytes              : :fixnum)
   (eora-bytes            : :fixnum)
   (tau-tail-bps          : :fixnum)
   (promote-threshold     : :fixnum)
   (exact-lossless?       : :boolean)
   (active-intent-id      : :fixnum)
   (active-speech-act     : :symbol)
   (active-clause-id      : :fixnum)
   (active-reasoning-phase : :symbol)
   (coexist-regime        : :symbol)   ;; 'nominal | 'coexist-trim | 'pressure-contract | 'critical-survival
   (lookahead-horizon     : :fixnum)
   (coexist-prewave-fn    : :t)        ;; #f or `(lambda (bank) ...)`
   (coexist-stream-fn     : :t)        ;; #f or `(lambda (chunk-bytes) ...)`
   (physical-slab-store   : :t)        ;; #f or physical-elastic-moe-store
   (slab-transition-fn    : :t)        ;; #f or `(lambda (layer eid old-tier new-tier) ...)`
   (slab-prewave-refine-fn : :t)       ;; #f or `(lambda (regime) ...)`
   (epoch                 : :fixnum)
   (layers                : :vector)   ;; vector(n-layers) of vector(n-experts) of intent-moe-slot
   (predicted-by-layer    : :vector)   ;; vector(n-layers) of list of predicted expert IDs
   (total-tokens          : :fixnum)
   (fixed-topk-experts    : :fixnum)
   (adaptive-experts      : :fixnum)
   (hot-hits              : :fixnum)
   (tail-pruned           : :fixnum)
   (intent-hot-reloads    : :fixnum)
   (reasoning-hot-reloads : :fixnum)
   (demand-hot-reloads    : :fixnum)
   (causal-unloads        : :fixnum)
   (deferred-unloads      : :fixnum)
   (host-simd-fallbacks   : :fixnum)
   (reloaded-bytes        : :integer)
   (unloaded-bytes        : :integer)
   (saved-expert-bytes    : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#intent-moe-bank)

;; ── Formally Verified Guard Predicates (Bit-Exact with Lean 4) ───────────────

(def (intent-moe-admit-tail-prune? (exact-lossless? : :boolean)
                                   (grammar-constrained? : :boolean)
                                   (has-hot? : :boolean)
                                   (mass-bps : :fixnum)
                                   (rem-budget-bps : :fixnum)) => :boolean
  (and (not exact-lossless?)
       (not grammar-constrained?)
       has-hot?
       (fx<= mass-bps rem-budget-bps)))

(def (intent-moe-resident-tier? (tier : :symbol)) => :boolean
  (not (eq? tier 'cold-unloaded)))

(def (intent-moe-demote-tier-once (tier : :symbol)) => :symbol
  (cond
    ((eq? tier 'hot-resident) 'q2-eora)
    ((eq? tier 'q2-eora)      'q2-warm)
    ((eq? tier 'q2-warm)      'cold-unloaded)
    (else tier)))

(def (intent-moe-tier-bytes (bank : intent-moe-bank) (tier : :symbol)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (cond
      ((or (eq? tier 'base-core) (eq? tier 'hot-resident)) b.expert-bytes)
      ((eq? tier 'q2-eora) (fx+ b.q2-bytes b.eora-bytes))
      ((eq? tier 'q2-warm) b.q2-bytes)
      (else 0))))

(def (intent-moe-can-evict-or-unload? (base-core-cap : :fixnum)
                                      (slot : intent-moe-slot)) => :boolean
  (using (s slot :- intent-moe-slot)
    (and (fx>= s.eid base-core-cap)
         (not (eq? s.tier 'base-core))
         (not (eq? s.tier 'cold-unloaded))
         (fx= s.inflight-pins 0))))

(def (intent-moe-admit-demand-hot-reload? (miss-streak : :fixnum)
                                          (promote-threshold : :fixnum)
                                          (reasoning-predicted? : :boolean)) => :boolean
  (or reasoning-predicted?
      (fx>= miss-streak promote-threshold)))

(def (create-intent-moe-bank (n-layers : :fixnum)
                             (n-experts : :fixnum)
                             base-core-cap: (base-cap 1)
                             cap-per-layer: (cap-layer 3)
                             expert-bytes: (exp-bytes #f)
                             q2-bytes: (q2b-opt #f)
                             eora-bytes: (eorab-opt #f)
                             tau-tail-bps: (tau-bps #f)
                             promote-threshold: (prom-thr #f)
                             exact-lossless?: (exact? #f)
                             proto: (proto IntentMoeResidencyProto.))
  => intent-moe-bank
  (let* ((nl   (fxmax 1 n-layers))
         (ne   (fxmax 1 n-experts))
         (bc   (fxmin ne (fxmax 0 base-cap)))
         (cap  (fxmin ne (fxmax bc cap-layer)))
         (eb   (fxmax 18 (or exp-bytes (:- (.@ proto default-expert-bytes) :fixnum))))
         (q2b  (or q2b-opt (fxmax 1 (fxquotient (fx* eb 10) 18))))
         (eorb (or eorab-opt (fxmax 1 (fxmin (fx- (fx- eb q2b) 1) (fxquotient (fx* eb 2) 18)))))
         (tb   (or tau-bps (:- (.@ proto default-tau-tail-bps) :fixnum)))
         (pt   (or prom-thr (:- (.@ proto promote-miss-threshold) :fixnum)))
         (lvec (make-vector nl #f))
         (pvec (make-vector nl '())))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((svec (make-vector ne #f)))
          (let elp ((e 0))
            (when (fx< e ne)
              (vector-set! svec e
                (make-intent-moe-slot
                  l e (if (fx< e bc) 'base-core 'cold-unloaded) 0 0 0 #f #f 0 0))
              (elp (fx+ e 1))))
          (vector-set! lvec l svec))
        (llp (fx+ l 1))))
    (make-intent-moe-bank
      proto nl ne bc cap eb q2b eorb tb pt exact?
      0 'read-only-status-audit 0 'idle 'nominal 3 #f #f #f #f #f 0
      lvec pvec
      0 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (intent-moe-slot-ref (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum))
  (using (b bank :- intent-moe-bank)
    (and (fx>= layer 0) (fx< layer b.n-layers)
         (fx>= eid 0) (fx< eid b.n-experts)
         (vector-ref (vector-ref b.layers layer) eid))))

(def (intent-moe-layer-live-count (bank : intent-moe-bank) (layer : :fixnum)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (if (or (fx< layer 0) (fx>= layer b.n-layers))
      0
      (let ((svec (vector-ref b.layers layer)))
        (let lp ((e 0) (cnt 0))
          (if (fx>= e b.n-experts)
            cnt
            (let ((s (vector-ref svec e)))
              (lp (fx+ e 1) (if (eq? (intent-moe-slot-tier s) 'cold-unloaded) cnt (fx+ cnt 1))))))))))

(def (intent-moe-layer-hot-experts (bank : intent-moe-bank) (layer : :fixnum)) => :list
  (using (b bank :- intent-moe-bank)
    (if (or (fx< layer 0) (fx>= layer b.n-layers))
      '()
      (let ((svec (vector-ref b.layers layer)))
        (let lp ((e (fx- b.n-experts 1)) (acc '()))
          (if (fx< e 0)
            acc
            (let ((s (vector-ref svec e)))
              (lp (fx- e 1)
                  (if (eq? (intent-moe-slot-tier s) 'cold-unloaded) acc (cons e acc))))))))))

(def (%notify-slab-transition! (bank : intent-moe-bank) (sl : intent-moe-slot)
                               (old-tier : :symbol) (new-tier : :symbol)) => :void
  (using (b bank :- intent-moe-bank)
    (when (procedure? b.slab-transition-fn)
      (b.slab-transition-fn (intent-moe-slot-layer sl) (intent-moe-slot-eid sl)
                            old-tier new-tier)))
  (void))

(def (%unload-slot! (bank : intent-moe-bank) (s : intent-moe-slot)) => :void
  (using (b bank :- intent-moe-bank)
    (using (sl s :- intent-moe-slot)
      (let ((old-t sl.tier)
            (freed (intent-moe-tier-bytes bank sl.tier)))
        (set! sl.tier 'cold-unloaded)
        (set! sl.owner-intent 0)
        (set! sl.owner-clause 0)
        (set! sl.deferred-unload? #f)
        (set! sl.deferred-demote? #f)
        (set! sl.miss-streak 0)
        (set! b.causal-unloads (fx+ b.causal-unloads 1))
        (set! b.unloaded-bytes (+ b.unloaded-bytes freed))
        (%notify-slab-transition! bank s old-t 'cold-unloaded)
        (%irm-tel! 5 1))))
  (void))

;; Execute one monotonic in-place precision demotion step, returning
;; bytes freed (`> 0` on immediate demotion/unload, `0` when Base-Core, cold, or deferred).
(def (intent-moe-slot-demote-step! (bank : intent-moe-bank) (s : intent-moe-slot)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (using (sl s :- intent-moe-slot)
      (cond
        ((or (fx< sl.eid b.base-core-cap)
             (eq? sl.tier 'base-core)
             (eq? sl.tier 'cold-unloaded))
         0)
        ((fx> sl.inflight-pins 0)
         (set! sl.deferred-demote? #t)
         0)
        (else
         (let* ((old-t sl.tier)
                (old-b (intent-moe-tier-bytes bank old-t))
                (nxt   (intent-moe-demote-tier-once old-t))
                (new-b (intent-moe-tier-bytes bank nxt))
                (freed (fxmax 0 (fx- old-b new-b))))
           (if (eq? nxt 'cold-unloaded)
             (%unload-slot! bank s)
             (begin
               (set! sl.tier nxt)
               (set! sl.deferred-demote? #f)
               (set! b.unloaded-bytes (+ b.unloaded-bytes freed))
               (%notify-slab-transition! bank s old-t nxt)))
           freed))))))

(def (intent-moe-coexist-prewave-sync! (bank : intent-moe-bank)) => :void
  (using (b bank :- intent-moe-bank)
    (when (procedure? b.coexist-prewave-fn)
      (b.coexist-prewave-fn bank)))
  (void))

;; ── Quiescent Pin / Unpin ────────────────────────────────────────────────────

(def (intent-moe-pin-expert! (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)) => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (and s (not (eq? (intent-moe-slot-tier s) 'cold-unloaded)))
      (begin
        (set! (intent-moe-slot-inflight-pins s) (fx+ (intent-moe-slot-inflight-pins s) 1))
        #t)
      #f)))

(def (intent-moe-unpin-expert! (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)) => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (not s)
      #f
      (using (b bank :- intent-moe-bank)
        (using (sl s :- intent-moe-slot)
          (when (fx> sl.inflight-pins 0)
            (set! sl.inflight-pins (fx- sl.inflight-pins 1)))
          (if (and (fx= sl.inflight-pins 0)
                   (fx>= sl.eid b.base-core-cap)
                   (not (eq? sl.tier 'base-core))
                   (not (eq? sl.tier 'cold-unloaded)))
            (cond
              (sl.deferred-unload?
               (%unload-slot! bank s) #t)
              (sl.deferred-demote?
               (fx> (intent-moe-slot-demote-step! bank s) 0))
              (else #f))
            #f))))))

(def (intent-moe-unpin-experts! (bank : intent-moe-bank) (layer : :fixnum) (eids : :list)) => :void
  (for-each (lambda (e) (intent-moe-unpin-expert! bank layer e)) eids)
  (void))

;; ── Bounded Victim Selection & Hot-Reload ────────────────────────────────────

;; Picks the lowest-priority quiescent non-Base-Core victim:
;; prefers non-active-intent / non-active-clause slots, then oldest `last-epoch`.
(def (%pick-victim (bank : intent-moe-bank) (layer : :fixnum) (protect-eids : :list))
  (using (b bank :- intent-moe-bank)
    (let ((svec (vector-ref b.layers layer)))
      (let lp ((e b.base-core-cap) (best #f) (best-prio 999999999) (best-ep 999999999))
        (if (fx>= e b.n-experts)
          best
          (let ((s (vector-ref svec e)))
            (if (and (intent-moe-can-evict-or-unload? b.base-core-cap s)
                     (not (memv e protect-eids)))
              (let* ((same-intent? (fx= (intent-moe-slot-owner-intent s) b.active-intent-id))
                     (same-clause? (and (fx> b.active-clause-id 0)
                                        (fx= (intent-moe-slot-owner-clause s) b.active-clause-id)))
                     (prio (cond ((and same-intent? same-clause?) 3)
                                 (same-intent? 2)
                                 (same-clause? 1)
                                 (else 0)))
                     (ep   (intent-moe-slot-last-epoch s)))
                (if (or (not best)
                        (fx< prio best-prio)
                        (and (fx= prio best-prio) (fx< ep best-ep)))
                  (lp (fx+ e 1) s prio ep)
                  (lp (fx+ e 1) best best-prio best-ep)))
              (lp (fx+ e 1) best best-prio best-ep))))))))

(def (intent-moe-hot-reload-expert! (bank : intent-moe-bank)
                                    (layer : :fixnum)
                                    (eid : :fixnum)
                                    intent-id: (intent-id #f)
                                    clause-id: (clause-id #f)
                                    source: (source 'demand)
                                    protect-eids: (protect '()))
  => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (not s)
      #f
      (using (b bank :- intent-moe-bank)
        (let ((iid (or intent-id b.active-intent-id))
              (cid (or clause-id b.active-clause-id)))
          (set! b.epoch (fx+ b.epoch 1))
          (using (sl s :- intent-moe-slot)
            (cond
              ((eq? sl.tier 'base-core)
               (set! sl.last-epoch b.epoch)
               #t)
              ((or (eq? sl.tier 'hot-resident) (eq? sl.tier 'q2-eora) (eq? sl.tier 'q2-warm))
               ;; Re-home ownership metadata in place without any DMA!
               (when (fx> iid 0) (set! sl.owner-intent iid))
               (when (fx> cid 0) (set! sl.owner-clause cid))
               (set! sl.deferred-unload? #f)
               (set! sl.deferred-demote? #f)
               (set! sl.last-epoch b.epoch)
               #t)
              (else
               (let ((live (intent-moe-layer-live-count bank layer)))
                 (if (and (fx>= live b.cap-per-layer)
                          (let ((v (%pick-victim bank layer protect)))
                            (if v
                              (begin (%unload-slot! bank v) #f)
                              #t)))
                   #f
                   (begin
                     (set! sl.tier 'hot-resident)
                     (set! sl.owner-intent iid)
                     (set! sl.owner-clause cid)
                     (set! sl.deferred-unload? #f)
                     (set! sl.deferred-demote? #f)
                     (set! sl.miss-streak 0)
                     (set! sl.last-epoch b.epoch)
                     (set! b.reloaded-bytes (+ b.reloaded-bytes b.expert-bytes))
                     (when (procedure? b.coexist-stream-fn)
                       (b.coexist-stream-fn b.expert-bytes))
                     (%notify-slab-transition! bank s 'cold-unloaded 'hot-resident)
                     (cond
                       ((eq? source 'intent)
                        (set! b.intent-hot-reloads (fx+ b.intent-hot-reloads 1))
                        (%irm-tel! 2 1))
                       ((eq? source 'reasoning)
                        (set! b.reasoning-hot-reloads (fx+ b.reasoning-hot-reloads 1))
                        (%irm-tel! 3 1))
                       (else
                        (set! b.demand-hot-reloads (fx+ b.demand-hot-reloads 1))
                        (%irm-tel! 4 1)))
                     #t)))))))))))

(def (%hints-for-layer hints (layer : :fixnum)) => :list
  (cond
    ((vector? hints)
     (if (and (fx>= layer 0) (fx< layer (vector-length hints)))
       (let ((x (vector-ref hints layer))) (if (list? x) x '()))
       '()))
    ((list? hints) hints)
    (else '())))

;; ── Real User Intent Binding: Proactive Hot-Reload + Superseded Unload ───────

(def (intent-moe-bind-user-intent! (bank : intent-moe-bank)
                                   (intent-id : :fixnum)
                                   (speech-act : :symbol)
                                   expert-hints
                                   unload-superseded?: (unload-old? #t))
  => :fixnum
  (using (b bank :- intent-moe-bank)
    (let ((prev-intent b.active-intent-id)
          (reloaded 0))
      (set! b.active-intent-id intent-id)
      (set! b.active-speech-act speech-act)
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let ((hints (%hints-for-layer expert-hints l))
                (svec  (vector-ref b.layers l)))
            (vector-set! b.predicted-by-layer l hints)
            ;; 1. Causally unload unpinned experts exclusive to superseded intent
            (when (and unload-old? (fx> prev-intent 0) (not (fx= prev-intent intent-id)))
              (let elp ((e b.base-core-cap))
                (when (fx< e b.n-experts)
                  (let ((s (vector-ref svec e)))
                    (when (and (not (eq? (intent-moe-slot-tier s) 'base-core))
                               (not (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                               (fx= (intent-moe-slot-owner-intent s) prev-intent)
                               (not (memv e hints)))
                      (if (intent-moe-can-evict-or-unload? b.base-core-cap s)
                        (%unload-slot! bank s)
                        (begin
                          (set! (intent-moe-slot-deferred-unload? s) #t)
                          (set! b.deferred-unloads (fx+ b.deferred-unloads 1))
                          (%irm-tel! 6 1)))))
                  (elp (fx+ e 1)))))
            ;; 2. Proactively hot-reload the user intent's specialist working set
            (for-each
              (lambda (eid)
                (let ((s (intent-moe-slot-ref bank l eid)))
                  (when (and s (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                    (when (intent-moe-hot-reload-expert!
                            bank l eid intent-id: intent-id clause-id: 0
                            source: 'intent protect-eids: hints)
                      (set! reloaded (fx+ reloaded 1))))))
              hints))
          (llp (fx+ l 1))))
      reloaded)))

;; ── Reasoning Phase Hot-Reload & Causal Zero-Zombie Unload ───────────────────

(def (intent-moe-enter-reasoning-phase! (bank : intent-moe-bank)
                                        (clause-id : :fixnum)
                                        (phase-sym : :symbol)
                                        predicted-experts)
  => :fixnum
  (using (b bank :- intent-moe-bank)
    (let ((reloaded 0))
      (set! b.active-clause-id clause-id)
      (set! b.active-reasoning-phase phase-sym)
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let* ((preds (%hints-for-layer predicted-experts l))
                 (cur   (vector-ref b.predicted-by-layer l))
                 (merged (let lp ((xs preds) (acc cur))
                           (if (null? xs) acc
                             (lp (cdr xs) (if (memv (car xs) acc) acc (cons (car xs) acc)))))))
            (vector-set! b.predicted-by-layer l merged)
            (for-each
              (lambda (eid)
                (let ((s (intent-moe-slot-ref bank l eid)))
                  (when (and s (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                    (when (intent-moe-hot-reload-expert!
                            bank l eid intent-id: b.active-intent-id clause-id: clause-id
                            source: 'reasoning protect-eids: preds)
                      (set! reloaded (fx+ reloaded 1))))))
              preds))
          (llp (fx+ l 1))))
      reloaded)))

;; Zero-zombie causal unload upon `DReD` clause retraction or `<think>` `WY-Fold`.
;; Strictly preserves Base-Core `[0 .. base-core-cap)` and surviving active clauses!
(def (intent-moe-unload-reasoning-clause! (bank : intent-moe-bank)
                                          (dead-clause-id : :fixnum))
  => :fixnum
  (using (b bank :- intent-moe-bank)
    (if (fx<= dead-clause-id 0)
      0
      (let ((unloaded 0))
        (let llp ((l 0))
          (when (fx< l b.n-layers)
            (let ((svec (vector-ref b.layers l)))
              (let elp ((e b.base-core-cap))
                (when (fx< e b.n-experts)
                  (let ((s (vector-ref svec e)))
                    (when (and (not (eq? (intent-moe-slot-tier s) 'base-core))
                               (not (eq? (intent-moe-slot-tier s) 'cold-unloaded))
                               (fx= (intent-moe-slot-owner-clause s) dead-clause-id))
                      (if (intent-moe-can-evict-or-unload? b.base-core-cap s)
                        (begin (%unload-slot! bank s)
                               (set! unloaded (fx+ unloaded 1)))
                        (begin
                          (set! (intent-moe-slot-deferred-unload? s) #t)
                          (set! b.deferred-unloads (fx+ b.deferred-unloads 1))
                          (%irm-tel! 6 1)))))
                  (elp (fx+ e 1)))))
            (llp (fx+ l 1))))
        (when (fx= b.active-clause-id dead-clause-id)
          (set! b.active-clause-id 0)
          (set! b.active-reasoning-phase 'folded-or-retracted))
        unloaded))))

;; ── Shannon Adaptive-K + Three-Way Hot/Cold Arbitration ──────────────────────

;; Replaces traditional stateless fixed Top-K inside `%exec-ffn-or-moe!`.
;; Returns `(values chosen-eids pinned-eids)`:
;;   - `chosen-eids`: non-empty list of expert indices to execute for this token
;;   - `pinned-eids`: subset pinned in the hot residency bank (caller unpins after compute)
(def (intent-moe-route-adaptive! (bank : intent-moe-bank)
                                 (layer : :fixnum)
                                 (rscores : :f32vector)
                                 (nexp : :fixnum)
                                 (k-max : :fixnum)
                                 (grammar-constrained? : :boolean := #f))
  (using (b bank :- intent-moe-bank)
    (let* ((kcap   (fxmin nexp (fxmax 1 k-max)))
           ;; Canonical descending Top-K_max candidate order (ties broken by lowest eid -> 0-ULP)
           (cands  (let lp ((k 0) (picked '()))
                     (if (fx>= k kcap)
                       (reverse picked)
                       (let find-best ((e 0) (bi -1) (bv -inf.0))
                         (if (fx>= e nexp)
                           (lp (fx+ k 1) (cons bi picked))
                           (let ((sc (f32vector-ref rscores e)))
                             (if (and (not (memv e picked)) (or (fx< bi 0) (fl> sc bv)))
                               (find-best (fx+ e 1) e sc)
                               (find-best (fx+ e 1) bi bv))))))))
           (csum   (let lp ((es cands) (s 0.0))
                     (if (null? es) (if (fl> s 0.0) s 1.0)
                       (lp (cdr es) (fl+ s (flmax 0.0 (f32vector-ref rscores (car es))))))))
           (strict? (or b.exact-lossless? grammar-constrained?))
           (preds  (if (and (fx>= layer 0) (fx< layer b.n-layers))
                     (vector-ref b.predicted-by-layer layer)
                     '())))
      (set! b.total-tokens (fx+ b.total-tokens 1))
      (set! b.fixed-topk-experts (fx+ b.fixed-topk-experts kcap))
      (set! b.epoch (fx+ b.epoch 1))
      (let lp ((rem cands) (chosen '()) (pinned '()) (has-hot? #f)
               (covered-bps 0) (rem-budget (if strict? 0 b.tau-tail-bps)))
        (if (null? rem)
          (let* ((final-chosen (if (null? chosen) (list (car cands)) (reverse chosen)))
                 (k-eff        (length final-chosen))
                 (k-saved      (fxmax 0 (fx- kcap k-eff))))
            (set! b.adaptive-experts (fx+ b.adaptive-experts k-eff))
            (when (fx> k-saved 0)
              (set! b.saved-expert-bytes (+ b.saved-expert-bytes (* k-saved b.expert-bytes)))
              (%irm-tel! 8 k-saved))
            (values final-chosen pinned))
          (let* ((e        (car rem))
                 (sc       (flmax 0.0 (f32vector-ref rscores e)))
                 (mass-bps (fxmin 10000 (fxmax 0 (inexact->exact (flround (fl* 10000.0 (fl/ sc csum)))))))
                 (slot     (intent-moe-slot-ref bank layer e))
                 (stier    (if slot (intent-moe-slot-tier slot) 'cold-unloaded))
                 (lossy?   (or (eq? stier 'q2-eora) (eq? stier 'q2-warm)))
                 ;; Under `exact-lossless?` or `grammar-constrained?`, lossy low-bit
                 ;; tiers are strictly forbidden (`0-ULP` fail-closed -> stream exact Q4!).
                 (hot?     (and slot
                                (intent-moe-resident-tier? stier)
                                (not (and strict? lossy?)))))
            (cond
              ;; Early Shannon mass-covering cut: once hot/active coverage >= 1 - tau_tail
              ;; and not strict/grammar, remaining low-mass tail experts need 0 compute & 0 DMA!
              ((and (not strict?)
                    has-hot?
                    (not (null? chosen))
                    (fx>= covered-bps (fx- 10000 b.tau-tail-bps))
                    (fx<= mass-bps rem-budget))
               (set! b.tail-pruned (fx+ b.tail-pruned 1))
               (%irm-tel! 1 1)
               (lp (cdr rem) chosen pinned has-hot? covered-bps (fx- rem-budget mass-bps)))

              ;; Hot-Resident or Base-Core hit: 0 DMA, pin across wave compute!
              (hot?
               (set! (intent-moe-slot-last-epoch slot) b.epoch)
               (set! (intent-moe-slot-miss-streak slot) 0)
               (intent-moe-pin-expert! bank layer e)
               (set! b.hot-hits (fx+ b.hot-hits 1))
               (%irm-tel! 0 1)
               (lp (cdr rem) (cons e chosen) (cons e pinned) #t
                   (fx+ covered-bps mass-bps) rem-budget))

              ;; Cold Expert Case A: Certified Shannon tail prune (`0` DMA, `0` stall)
              ((intent-moe-admit-tail-prune? b.exact-lossless? grammar-constrained?
                                             has-hot? mass-bps rem-budget)
               (set! b.tail-pruned (fx+ b.tail-pruned 1))
               (%irm-tel! 1 1)
               (lp (cdr rem) chosen pinned has-hot? covered-bps (fx- rem-budget mass-bps)))

              ;; Cold Expert Case B & C: Anti-thrash hysteresis -> Hot-Reload OR Host-SIMD fallback
              (else
               (let* ((streak (if slot
                                (let ((nx (fx+ (intent-moe-slot-miss-streak slot) 1)))
                                  (set! (intent-moe-slot-miss-streak slot) nx)
                                  nx)
                                1))
                      (pred?  (and (memv e preds) #t)))
                 (if (and (fx> b.lookahead-horizon 0)
                          (intent-moe-admit-demand-hot-reload? streak b.promote-threshold pred?)
                          (intent-moe-hot-reload-expert!
                            bank layer e
                            intent-id: b.active-intent-id
                            clause-id: b.active-clause-id
                            source: 'demand
                            protect-eids: chosen))
                   (begin
                     (intent-moe-pin-expert! bank layer e)
                     (lp (cdr rem) (cons e chosen) (cons e pinned) #t
                         (fx+ covered-bps mass-bps) rem-budget))
                   ;; Zero-VRAM Host-SIMD + Page-Cache-Neutral Direct Stream fallback:
                   ;; `0` hot-bank churn, `0` OS page-cache pollution, `0` accuracy drop!
                   (begin
                     (when (procedure? b.coexist-stream-fn)
                       (b.coexist-stream-fn b.expert-bytes))
                     (set! b.host-simd-fallbacks (fx+ b.host-simd-fallbacks 1))
                     (%irm-tel! 7 1)
                     (lp (cdr rem) (cons e chosen) pinned has-hot?
                         (fx+ covered-bps mass-bps) rem-budget))))))))))))

(def (intent-moe-bank-stats (bank : intent-moe-bank)) => :list
  (using (b bank :- intent-moe-bank)
    (list (cons 'n-layers              b.n-layers)
          (cons 'n-experts             b.n-experts)
          (cons 'base-core-cap         b.base-core-cap)
          (cons 'cap-per-layer         b.cap-per-layer)
          (cons 'active-intent-id      b.active-intent-id)
          (cons 'active-speech-act     b.active-speech-act)
          (cons 'active-clause-id      b.active-clause-id)
          (cons 'active-reasoning-phase b.active-reasoning-phase)
          (cons 'total-tokens          b.total-tokens)
          (cons 'fixed-topk-experts    b.fixed-topk-experts)
          (cons 'adaptive-experts      b.adaptive-experts)
          (cons 'hot-hits              b.hot-hits)
          (cons 'tail-pruned           b.tail-pruned)
          (cons 'intent-hot-reloads    b.intent-hot-reloads)
          (cons 'reasoning-hot-reloads b.reasoning-hot-reloads)
          (cons 'demand-hot-reloads    b.demand-hot-reloads)
          (cons 'causal-unloads        b.causal-unloads)
          (cons 'deferred-unloads      b.deferred-unloads)
          (cons 'host-simd-fallbacks   b.host-simd-fallbacks)
          (cons 'reloaded-bytes        b.reloaded-bytes)
          (cons 'unloaded-bytes        b.unloaded-bytes)
          (cons 'saved-expert-bytes    b.saved-expert-bytes))))
