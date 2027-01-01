;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/moe-strata-policy`
;;; File: `runtime/emmu-kv/moe-strata-policy.ss`
;;;
;;; 60-Bit Packed Atomic Residency Word Codec, Dual/Tri-Domain QSBR
;;; Reclamation Predicates, Continuation-Registry/Actor Epoch Probes,
;;; Speculative Expert Window Break-Even Gate, and Atomic CAS Helpers
;;; (extracted from `moe-strata-engine.ss` per Vyzo 26.02 modularity).

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/strata-qsbr-hooks-capability
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-registry)

(export
  +strata-cold+ +strata-warm+ +strata-hot+
  +strata-max-pins+ +strata-epoch-mask+
  strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
  moe-strata-dual-epoch-reclaim-ok?
  moe-strata-tri-domain-reclaim-ok?
  moe-strata-attach-continuation-registry!
  moe-strata-attached-continuation-registry
  moe-strata-attach-current-registry-probe!
  moe-strata-attach-actor-min-epoch-probe!
  %combine-min-epoch
  %resolve-min-parked-epoch
  moe-spec-window-admissible?
  %strata-cas-ok?
  %atomic-advance-max!)

(def +strata-cold+       0)
(def +strata-warm+       1)
(def +strata-hot+        2)
(def +strata-max-pins+   #x3FFF)       ;; 14-bit pin width (0..16383)
(def +strata-epoch-mask+ #xFFFFFFFFFFF) ;; 44-bit unboxed fixnum epoch (60-bit word)

;; Packed 60-bit unboxed atomic residency word:
;;   bits [0..1]   : tier  (0..2)
;;   bits [2..15]  : pins  (0..16383)
;;   bits [16..59] : epoch (44-bit monotonic epoch)
(def (strata-pack-word (tier : :fixnum) (pins : :fixnum) (epoch : :fixnum)) => :fixnum
  (fxior (fxand tier 3)
         (fxarithmetic-shift-left (fxand pins +strata-max-pins+) 2)
         (fxarithmetic-shift-left (fxand epoch +strata-epoch-mask+) 16)))

(def (strata-word-tier (w : :fixnum)) => :fixnum
  (fxand w 3))

(def (strata-word-pins (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 2) +strata-max-pins+))

(def (strata-word-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 16) +strata-epoch-mask+))

;; Dual-quiescent reclamation predicate requiring strict advance past both
;; CPU safepoint and GPU fence epochs.
(def (moe-strata-dual-epoch-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum))
  => :boolean
  (and (fx> cpu-safe-ep retire-ep)
       (fx> gpu-fence-ep retire-ep)))

;; Tri-Domain QSBR reclamation predicate extending dual-quiescent fences with
;; strict dominance over any live parked continuation or actor epoch.
(def (moe-strata-tri-domain-reclaim-ok? (cpu-safe-ep : :fixnum)
                                        (gpu-fence-ep : :fixnum)
                                        (retire-ep : :fixnum)
                                        (min-parked-ep :? :fixnum := #f))
  => :boolean
  (qsbr-tri-domain-reclaimable? retire-ep cpu-safe-ep gpu-fence-ep min-parked-ep))

(def (moe-strata-attach-continuation-registry! reg) => :void
  (update-strata-qsbr-hooks-slot!
    'continuation-registry (if (continuation-registry? reg) reg #f))
  (void))

(def (moe-strata-attached-continuation-registry)
  (let-values (((reg _cur _fib) (active-strata-qsbr-hooks-values)))
    reg))

(def (moe-strata-attach-current-registry-probe! probe) => :void
  (update-strata-qsbr-hooks-slot!
    'current-registry-probe (if (procedure? probe) probe #f))
  (void))

(def (moe-strata-attach-actor-min-epoch-probe! probe) => :void
  (update-strata-qsbr-hooks-slot!
    'actor-min-epoch-probe (if (procedure? probe) probe #f))
  (void))

(def (%combine-min-epoch a b)
  (cond
    ((and (fixnum? a) (fixnum? b)) (fxmin (:- a :fixnum) (:- b :fixnum)))
    ((fixnum? a) a)
    ((fixnum? b) b)
    (else #f)))

(def (%resolve-min-parked-epoch reg-override)
  (let-values (((attached-reg cur-probe fib-probe)
                (if reg-override
                  (values #f #f #f)
                  (active-strata-qsbr-hooks-values))))
    (let* ((dyn-reg (and (procedure? cur-probe) ((:- cur-probe :procedure))))
           (r       (or reg-override dyn-reg attached-reg))
           (reg-min (and (continuation-registry? r) (registry-min-parked-epoch r)))
           (fib-min (and (procedure? fib-probe) ((:- fib-probe :procedure)))))
      (%combine-min-epoch reg-min fib-min))))

;; Speculative expert window traffic break-even gate:
;; strictly requires non-negative traffic terms, `accepted > 0`, and
;; `b_shared + u_uniq * b_expert + b_draft < accepted * (b_shared + k_active * b_expert)`.
(def (moe-spec-window-admissible? (u-uniq : :integer) (accepted : :integer)
                                  (k-active : :integer) (b-shared : :integer)
                                  (b-expert : :integer) (b-draft : :integer))
  => :boolean
  (and (>= u-uniq 0)
       (> accepted 0)
       (>= k-active 0)
       (>= b-shared 0)
       (>= b-expert 0)
       (>= b-draft 0)
       (< (+ b-shared (* u-uniq b-expert) b-draft)
          (* accepted (+ b-shared (* k-active b-expert))))))

(def (%strata-cas-ok? box (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (atomic-fxbox-compare-and-swap! box exp des (memory-order acquire-release)) exp))

(def (%atomic-advance-max! box (val : :fixnum)) => :fixnum
  (if (fx< val 0)
    (atomic-fxbox-ref box (memory-order acquire))
    (let lp ()
      (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
        (if (fx>= cur val)
          cur
          (if (%strata-cas-ok? box cur val)
            val
            (lp)))))))
