;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/intent-moe-bank-core
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Core POO Contract, Lock-Free 128B `still` Telemetry, Typed Per-Layer Residency
;;; Slot/Bank Records, Formally Verified Guards, and Quiescent Slot Primitives
;;; (< 400 LOC, zero C/FFI, zero mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  IntentMoeResidencyProto.
  (struct-out intent-moe-slot)
  (struct-out intent-moe-bank)
  default-intent-moe-telemetry-sink
  irm-record-telemetry!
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
  intent-moe-unload-slot!
  intent-moe-slot-demote-step!
  intent-moe-coexist-prewave-sync!
  intent-moe-pin-expert!
  intent-moe-unpin-expert!
  intent-moe-unpin-experts!
  intent-moe-hot-reload-expert!)

(declare (block) (standard-bindings) (extended-bindings))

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

(def +intent-moe-tel-slots+
  '((hot-hits . 0) (tail-pruned . 1) (intent-hot-reloads . 2) (reasoning-hot-reloads . 3)
    (demand-hot-reloads . 4) (causal-unloads . 5) (deferred-unloads . 6)
    (host-simd-fallbacks . 7) (adaptive-k-saved . 8)))

(def default-intent-moe-telemetry-sink
  (make-still-telemetry-sink
    10
    '(irm-hot-hits irm-tail-pruned irm-intent-hot-reloads irm-reasoning-hot-reloads
      irm-demand-hot-reloads irm-causal-unloads irm-deferred-unloads
      irm-host-simd-fallbacks irm-adaptive-k-saved irm-reserved)))

(def (irm-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-intent-moe-telemetry-sink slot delta))
  (void))

(def (%irm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-intent-moe-telemetry-sink slot))) s))

(def (intent-moe-residency-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%irm-tel-ref (cdr kv)))) +intent-moe-tel-slots+))

(def (reset-intent-moe-residency-metrics!) => :void
  (telemetry-sink-reset! default-intent-moe-telemetry-sink) (void))

(defstruct intent-moe-slot
  ((layer : :fixnum) (eid : :fixnum) (tier : :symbol)
   (owner-intent : :fixnum) (owner-clause : :fixnum) (inflight-pins : :fixnum)
   (deferred-unload? : :boolean) (deferred-demote? : :boolean)
   (miss-streak : :fixnum) (last-epoch : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#intent-moe-slot)

(defstruct intent-moe-bank
  ((proto : :t) (n-layers : :fixnum) (n-experts : :fixnum) (base-core-cap : :fixnum)
   (cap-per-layer : :fixnum) (expert-bytes : :fixnum) (q2-bytes : :fixnum) (eora-bytes : :fixnum)
   (tau-tail-bps : :fixnum) (promote-threshold : :fixnum) (exact-lossless? : :boolean)
   (active-intent-id : :fixnum) (active-speech-act : :symbol)
   (active-clause-id : :fixnum) (active-reasoning-phase : :symbol)
   (coexist-regime : :symbol) (lookahead-horizon : :fixnum)
   (coexist-prewave-fn : :t) (coexist-stream-fn : :t)
   (physical-slab-store : :t) (slab-transition-fn : :t) (slab-prewave-refine-fn : :t) (epoch : :fixnum)
   (layers : :vector) (predicted-by-layer : :vector)
   (coact-eids : :s32vector) (coact-counts : :s32vector) (coact-scores : :s32vector)
   (last-layer-eids : :list)
   (auto-coact-lookahead? : :boolean)
   (coact-observations : :fixnum) (coact-predictions : :fixnum)
   (total-tokens : :fixnum) (fixed-topk-experts : :fixnum) (adaptive-experts : :fixnum)
   (hot-hits : :fixnum) (tail-pruned : :fixnum)
   (intent-hot-reloads : :fixnum) (reasoning-hot-reloads : :fixnum) (demand-hot-reloads : :fixnum)
   (causal-unloads : :fixnum) (deferred-unloads : :fixnum) (host-simd-fallbacks : :fixnum)
   (reloaded-bytes : :integer) (unloaded-bytes : :integer) (saved-expert-bytes : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#intent-moe-bank)

(def (intent-moe-admit-tail-prune? (exact-lossless? : :boolean) (grammar-constrained? : :boolean)
                                   (has-hot? : :boolean) (mass-bps : :fixnum) (rem-budget-bps : :fixnum)) => :boolean
  (and (not exact-lossless?) (not grammar-constrained?) has-hot? (fx<= mass-bps rem-budget-bps)))

(def (intent-moe-resident-tier? (tier : :symbol)) => :boolean
  (not (eq? tier 'cold-unloaded)))

(def (intent-moe-demote-tier-once (tier : :symbol)) => :symbol
  (cond ((eq? tier 'hot-resident) 'q2-eora)
        ((eq? tier 'q2-eora)      'q2-warm)
        ((eq? tier 'q2-warm)      'cold-unloaded)
        (else tier)))

(def (intent-moe-tier-bytes (bank : intent-moe-bank) (tier : :symbol)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (cond ((or (eq? tier 'base-core) (eq? tier 'hot-resident)) b.expert-bytes)
          ((eq? tier 'q2-eora) (fx+ b.q2-bytes b.eora-bytes))
          ((eq? tier 'q2-warm) b.q2-bytes)
          (else 0))))

(def (intent-moe-can-evict-or-unload? (base-core-cap : :fixnum) (slot : intent-moe-slot)) => :boolean
  (using (s slot :- intent-moe-slot)
    (and (fx>= s.eid base-core-cap) (not (eq? s.tier 'base-core))
         (not (eq? s.tier 'cold-unloaded)) (fx= s.inflight-pins 0))))

(def (intent-moe-admit-demand-hot-reload? (miss-streak : :fixnum) (promote-threshold : :fixnum)
                                          (reasoning-predicted? : :boolean)) => :boolean
  (or reasoning-predicted? (fx>= miss-streak promote-threshold)))

(def (create-intent-moe-bank (n-layers : :fixnum) (n-experts : :fixnum)
                             base-core-cap: (base-cap 1) cap-per-layer: (cap-layer 3)
                             expert-bytes: (exp-bytes #f) q2-bytes: (q2b-opt #f) eora-bytes: (eorab-opt #f)
                             tau-tail-bps: (tau-bps #f) promote-threshold: (prom-thr #f)
                             exact-lossless?: (exact? #f)
                             auto-coact-lookahead?: (auto-coact? #t)
                             proto: (proto IntentMoeResidencyProto.))
  => intent-moe-bank
  (let* ((nl   (fxmax 1 n-layers)) (ne (fxmax 1 n-experts))
         (bc   (fxmin ne (fxmax 0 base-cap))) (cap (fxmin ne (fxmax bc cap-layer)))
         (eb   (fxmax 18 (or exp-bytes (:- (.@ proto default-expert-bytes) :fixnum))))
         (q2b  (or q2b-opt (fxmax 1 (fxquotient (fx* eb 10) 18))))
         (eorb (or eorab-opt (fxmax 1 (fxmin (fx- (fx- eb q2b) 1) (fxquotient (fx* eb 2) 18)))))
         (tb   (or tau-bps (:- (.@ proto default-tau-tail-bps) :fixnum)))
         (pt   (or prom-thr (:- (.@ proto promote-miss-threshold) :fixnum)))
         (lvec (make-vector nl #f)) (pvec (make-vector nl '()))
         (cn   (fxmax 4 (fx* nl (fx* ne 4))))
         (ceid (make-s32vector cn -1))
         (ccnt (make-s32vector cn 0))
         (cscr (make-s32vector ne 0)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((svec (make-vector ne #f)))
          (let elp ((e 0))
            (when (fx< e ne)
              (vector-set! svec e (make-intent-moe-slot l e (if (fx< e bc) 'base-core 'cold-unloaded) 0 0 0 #f #f 0 0))
              (elp (fx+ e 1))))
          (vector-set! lvec l svec))
        (llp (fx+ l 1))))
    (make-intent-moe-bank
      proto nl ne bc cap eb q2b eorb tb pt exact?
      0 'read-only-status-audit 0 'idle 'nominal 3 #f #f #f #f #f 0 lvec pvec
      ceid ccnt cscr '() (and auto-coact? #t) 0 0
      0 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (intent-moe-slot-ref (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum))
  (using (b bank :- intent-moe-bank)
    (and (fx>= layer 0) (fx< layer b.n-layers) (fx>= eid 0) (fx< eid b.n-experts)
         (vector-ref (vector-ref b.layers layer) eid))))

(def (intent-moe-layer-live-count (bank : intent-moe-bank) (layer : :fixnum)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (if (or (fx< layer 0) (fx>= layer b.n-layers)) 0
      (let ((svec (vector-ref b.layers layer)))
        (let lp ((e 0) (cnt 0))
          (if (fx>= e b.n-experts) cnt
            (lp (fx+ e 1) (if (eq? (intent-moe-slot-tier (vector-ref svec e)) 'cold-unloaded) cnt (fx+ cnt 1)))))))))

(def (intent-moe-layer-hot-experts (bank : intent-moe-bank) (layer : :fixnum)) => :list
  (using (b bank :- intent-moe-bank)
    (if (or (fx< layer 0) (fx>= layer b.n-layers)) '()
      (let ((svec (vector-ref b.layers layer)))
        (let lp ((e (fx- b.n-experts 1)) (acc '()))
          (if (fx< e 0) acc
            (lp (fx- e 1) (if (eq? (intent-moe-slot-tier (vector-ref svec e)) 'cold-unloaded) acc (cons e acc)))))))))

(def (%notify-slab-transition! (bank : intent-moe-bank) (sl : intent-moe-slot)
                               (old-tier : :symbol) (new-tier : :symbol)) => :void
  (using (b bank :- intent-moe-bank)
    (when (procedure? b.slab-transition-fn)
      (b.slab-transition-fn (intent-moe-slot-layer sl) (intent-moe-slot-eid sl) old-tier new-tier)))
  (void))

(def (intent-moe-unload-slot! (bank : intent-moe-bank) (s : intent-moe-slot)) => :void
  (using (b bank :- intent-moe-bank)
    (using (sl s :- intent-moe-slot)
      (let ((old-t sl.tier) (freed (intent-moe-tier-bytes bank sl.tier)))
        (set! sl.tier 'cold-unloaded)
        (set! sl.owner-intent 0) (set! sl.owner-clause 0)
        (set! sl.deferred-unload? #f) (set! sl.deferred-demote? #f) (set! sl.miss-streak 0)
        (set! b.causal-unloads (fx+ b.causal-unloads 1))
        (set! b.unloaded-bytes (+ b.unloaded-bytes freed))
        (%notify-slab-transition! bank s old-t 'cold-unloaded)
        (irm-record-telemetry! 5 1))))
  (void))

(def (intent-moe-slot-demote-step! (bank : intent-moe-bank) (s : intent-moe-slot)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (using (sl s :- intent-moe-slot)
      (cond
        ((or (fx< sl.eid b.base-core-cap) (eq? sl.tier 'base-core) (eq? sl.tier 'cold-unloaded)) 0)
        ((fx> sl.inflight-pins 0) (set! sl.deferred-demote? #t) 0)
        (else
         (let* ((old-t sl.tier) (old-b (intent-moe-tier-bytes bank old-t))
                (nxt (intent-moe-demote-tier-once old-t)) (new-b (intent-moe-tier-bytes bank nxt))
                (freed (fxmax 0 (fx- old-b new-b))))
           (if (eq? nxt 'cold-unloaded)
             (intent-moe-unload-slot! bank s)
             (begin
               (set! sl.tier nxt) (set! sl.deferred-demote? #f)
               (set! b.unloaded-bytes (+ b.unloaded-bytes freed))
               (%notify-slab-transition! bank s old-t nxt)))
           freed))))))

(def (intent-moe-coexist-prewave-sync! (bank : intent-moe-bank)) => :void
  (using (b bank :- intent-moe-bank)
    (when (procedure? b.coexist-prewave-fn) (b.coexist-prewave-fn bank)))
  (void))

(def (intent-moe-pin-expert! (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)) => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (and s (not (eq? (intent-moe-slot-tier s) 'cold-unloaded)))
      (begin (set! (intent-moe-slot-inflight-pins s) (fx+ (intent-moe-slot-inflight-pins s) 1)) #t)
      #f)))

(def (intent-moe-unpin-expert! (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)) => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (not s) #f
      (using (b bank :- intent-moe-bank)
        (using (sl s :- intent-moe-slot)
          (when (fx> sl.inflight-pins 0) (set! sl.inflight-pins (fx- sl.inflight-pins 1)))
          (if (and (fx= sl.inflight-pins 0) (fx>= sl.eid b.base-core-cap)
                   (not (eq? sl.tier 'base-core)) (not (eq? sl.tier 'cold-unloaded)))
            (cond (sl.deferred-unload? (intent-moe-unload-slot! bank s) #t)
                  (sl.deferred-demote? (fx> (intent-moe-slot-demote-step! bank s) 0))
                  (else #f))
            #f))))))

(def (intent-moe-unpin-experts! (bank : intent-moe-bank) (layer : :fixnum) (eids : :list)) => :void
  (for-each (lambda (e) (intent-moe-unpin-expert! bank layer e)) eids) (void))

(def (%pick-victim (bank : intent-moe-bank) (layer : :fixnum) (protect-eids : :list))
  (using (b bank :- intent-moe-bank)
    (let ((svec (vector-ref b.layers layer)))
      (let lp ((e b.base-core-cap) (best #f) (best-prio 999999999) (best-ep 999999999))
        (if (fx>= e b.n-experts) best
          (let ((s (vector-ref svec e)))
            (if (and (intent-moe-can-evict-or-unload? b.base-core-cap s) (not (memv e protect-eids)))
              (let* ((same-intent? (fx= (intent-moe-slot-owner-intent s) b.active-intent-id))
                     (same-clause? (and (fx> b.active-clause-id 0) (fx= (intent-moe-slot-owner-clause s) b.active-clause-id)))
                     (prio (cond ((and same-intent? same-clause?) 3) (same-intent? 2) (same-clause? 1) (else 0)))
                     (ep   (intent-moe-slot-last-epoch s)))
                (if (or (not best) (fx< prio best-prio) (and (fx= prio best-prio) (fx< ep best-ep)))
                  (lp (fx+ e 1) s prio ep) (lp (fx+ e 1) best best-prio best-ep)))
              (lp (fx+ e 1) best best-prio best-ep))))))))

(def (intent-moe-hot-reload-expert! (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)
                                    intent-id: (intent-id #f) clause-id: (clause-id #f)
                                    source: (source 'demand) protect-eids: (protect '())) => :boolean
  (let ((s (intent-moe-slot-ref bank layer eid)))
    (if (not s) #f
      (using (b bank :- intent-moe-bank)
        (let ((iid (or intent-id b.active-intent-id)) (cid (or clause-id b.active-clause-id)))
          (set! b.epoch (fx+ b.epoch 1))
          (using (sl s :- intent-moe-slot)
            (cond
              ((eq? sl.tier 'base-core) (set! sl.last-epoch b.epoch) #t)
              ((or (eq? sl.tier 'hot-resident) (eq? sl.tier 'q2-eora) (eq? sl.tier 'q2-warm))
               (when (fx> iid 0) (set! sl.owner-intent iid))
               (when (fx> cid 0) (set! sl.owner-clause cid))
               (set! sl.deferred-unload? #f) (set! sl.deferred-demote? #f) (set! sl.last-epoch b.epoch) #t)
              (else
               (let ((live (intent-moe-layer-live-count bank layer)))
                 (if (and (fx>= live b.cap-per-layer)
                          (let ((v (%pick-victim bank layer protect)))
                            (if v (begin (intent-moe-unload-slot! bank v) #f) #t)))
                   #f
                   (begin
                     (set! sl.tier 'hot-resident) (set! sl.owner-intent iid) (set! sl.owner-clause cid)
                     (set! sl.deferred-unload? #f) (set! sl.deferred-demote? #f)
                     (set! sl.miss-streak 0) (set! sl.last-epoch b.epoch)
                     (set! b.reloaded-bytes (+ b.reloaded-bytes b.expert-bytes))
                     (when (procedure? b.coexist-stream-fn) (b.coexist-stream-fn b.expert-bytes))
                     (%notify-slab-transition! bank s 'cold-unloaded 'hot-resident)
                     (cond
                       ((eq? source 'intent)
                        (set! b.intent-hot-reloads (fx+ b.intent-hot-reloads 1)) (irm-record-telemetry! 2 1))
                       ((eq? source 'reasoning)
                        (set! b.reasoning-hot-reloads (fx+ b.reasoning-hot-reloads 1)) (irm-record-telemetry! 3 1))
                       (else
                        (set! b.demand-hot-reloads (fx+ b.demand-hot-reloads 1)) (irm-record-telemetry! 4 1)))
                     #t)))))))))))
