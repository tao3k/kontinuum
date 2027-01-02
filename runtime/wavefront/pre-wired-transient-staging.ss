;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Eviction Two-Tier Hot-Core × Pre-Wired Shared Transient Staging Ring &
;;; Bounded `L -> L+1` `MADV_WILLNEED` Co-Router Pre-Advisor
;;; (`runtime/wavefront/pre-wired-transient-staging.ss`).
;;;
;;; Core struct, lifecycle, indirect dispatch, packing, and envelope helpers live
;;; in `pre-wired-transient-staging-core.ss`; Tier-2 DMA, async lookahead, and
;;; affinity prewarm live in `pre-wired-transient-staging-io.ss` (both re-exported
;;; identically below).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/expert-grouped-decode-convergence
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-mid-decode-free-fill-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-b1-promotion-admissible?)
        (only-in :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
                 empirical-bayes-beta-lcb-bp schmitt-core-admitted?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        "wavefront-residency-algebra.ss"
        "expert-slab-hot-reload.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging-core.ss"
        "pre-wired-transient-staging-io.ss")

(export
  (import: "./pre-wired-transient-staging-core.ss")
  (import: "./pre-wired-transient-staging-io.ss")
  expert-slab-b1-safe-floor-q16
  pre-wired-transient-plan-layer-wave!)

(declare (block) (standard-bindings) (extended-bindings))

;; Find the coldest unpinned, GPU-quiesced Tier-1 slot in `slots` (or `-1`).
;; During prefill, skips all decode-touched slots so prompt traffic never evicts
;; decode-warm Hot-Core experts.
(def (%find-coldest-quiesced-slot
       (li : :fixnum) (n-layers : :fixnum) (slots : :vector)
       (dtv-l : :s32vector) (phv-l : :s32vector) (cur-tick : :fixnum)
       (is-prefill? : :boolean) (base-cap : :fixnum) (cap : :fixnum)
       (wave-ep : :fixnum) (comp-ep : :fixnum) (reserved : :list) vfn)
  (def tick-div (fxmax 1 (fx* cap (fxmax 1 n-layers))))
  (def (slot-priority s e f t)
    (cond
      (vfn (:- (vfn li s e is-prefill?) :fixnum))
      (is-prefill? 0)
      (else
       (let ()
         (def ph      (s32vector-ref phv-l e))
         (def dt      (s32vector-ref dtv-l e))
         (def a0      (fxmin 4 (fxmax 1 ph)))
         (def misses  (fxmin 256 (fxquotient (fxmax 0 (fx- cur-tick t)) tick-div)))
         (def lcb     (empirical-bayes-beta-lcb-bp a0 1 f misses 256))
         (def core?   (schmitt-core-admitted? #t lcb 5000 3500))
         (def cons?   (and core? (fx> ph 0) (fx> dt 0)))
         (def stratum (cond (cons? 2) (core? 1) (else 0)))
         (fx+ (fx* stratum 10001) lcb)))))
  (let lp ((s (fxmax 0 (fxmin base-cap cap))) (best -1) (bp 999999) (bf 999999) (bt 0))
    (if (fx>= s cap)
      (values best bf)
      (if (memv s reserved)
        (lp (fx+ s 1) best bp bf bt)
        (let ()
          (def sl (:- (vector-ref slots s) pre-wired-pool-slot))
          (def e  (pre-wired-pool-slot-expert-id sl))
          (cond
            ((or (fx< e 0)
                 (and is-prefill? (not (fx= (s32vector-ref dtv-l e) 0)))
                 (fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
                 (fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep))
             (lp (fx+ s 1) best bp bf bt))
            (else
             (let ()
               (def f  (pre-wired-pool-slot-freq sl))
               (def t  (pre-wired-pool-slot-last-used-tick sl))
               (def vp (slot-priority s e f t))
               (if (and (fx>= vp 0)
                        (or (fx< best 0)
                            (fx< vp bp)
                            (and (fx= vp bp) (or (fx< f bf) (and (fx= f bf) (fx< t bt))))))
                 (lp (fx+ s 1) s vp f t)
                 (lp (fx+ s 1) best bp bf bt))))))))))

(def (%age-layer-slots! (stg : pre-wired-transient-staging) (slots : :vector) (cap : :fixnum)) => :void
  (do ((s 0 (fx+ s 1))) ((fx>= s cap))
    (let (sl (:- (vector-ref slots s) pre-wired-pool-slot))
      (when (fx>= (pre-wired-pool-slot-expert-id sl) 0)
        (set! (pre-wired-pool-slot-freq sl) (eg-age-slot-freq (pre-wired-pool-slot-freq sl))))))
  (set! (pre-wired-transient-staging-aging-sweeps stg)
    (fx+ (pre-wired-transient-staging-aging-sweeps stg) 1))
  (void))

;; Prefer empty dynamic `[start-s .. cap-1]` first; fallback to unoccupied `[0 .. start-s-1]`.
(def (%find-free-slot (slots : :vector) (start-s : :fixnum) (cap : :fixnum) (reserved : :list)) => :fixnum
  (def st (fxmax 0 (fxmin start-s cap)))
  (def (free? s)
    (and (not (memv s reserved))
         (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0)))
  (let lp ((s st))
    (cond ((fx< s cap) (if (free? s) s (lp (fx+ s 1))))
          (else (let lp0 ((s0 0))
                  (cond ((fx>= s0 st) -1) ((free? s0) s0) (else (lp0 (fx+ s0 1)))))))))

(def (%decide-victim-action
       (stg : pre-wired-transient-staging) (li : :fixnum) (e : :fixnum)
       (pf? : :boolean) (boost? : :boolean) (defer-evict? : :boolean)
       (batch : :fixnum) (vic : :fixnum) vic-sl (vic-dt? : :boolean)
       (bcap : :fixnum) (cap : :fixnum) (layer-prom : :fixnum) (max-wp : :fixnum)
       (dwaves : :fixnum) (gf : :fixnum) (vf : :fixnum) (hyst : :fixnum)
       (comp : :fixnum) (wave-ep : :fixnum))
  (def b1-max (:- (.@ WaveExecutionGovernorSpec. b1-max-promotes-per-wave) :fixnum))
  (def b1-min (:- (.@ WaveExecutionGovernorSpec. b1-promote-min-dwaves) :fixnum))
  (def wprom  (pre-wired-transient-staging-wave-promotes stg))
  (def lslab? (lumi-nocache-slab? (pre-wired-transient-staging-lumi-slab stg)))
  (def opv    (pre-wired-transient-staging-ontology-pred-vec stg))
  (def ont-p? (and (fx>= li 0) (fx< li (vector-length opv))
                   (let (pl (vector-ref opv li)) (and (pair? pl) (memv e pl) #t))))
  (def rl2-v  (pre-wired-transient-staging-ring-le2s stg))
  (def in-t2? (and (fx>= li 0) (fx< li (vector-length rl2-v))
                   (let (rv (:- (vector-ref rl2-v li) :s32vector))
                     (and (fx>= e 0) (fx< e (s32vector-length rv))
                          (fx>= (s32vector-ref rv e) 0)))))
  (cond
    ((or defer-evict? (not vic-sl)) 'stage-transient-bypass)
    ((and lslab? (not pf?)
          (fx< layer-prom 2)
          (fx< wprom 8)
          (fx> (ewm.oeh-continuous-hotreload-decision
                 #f pf? vic-dt? ont-p? in-t2?
                 vic bcap (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp
                 (fxmax dwaves gf) vf (fxmin 2 hyst))
               0))
     'promote-replace)
    ((and boost? (wave-gov-b1-promotion-admissible? pf? batch wprom dwaves b1-max b1-min))
     (if (online-shift-promote-admissible?
           pf? vic bcap cap layer-prom 1 wprom max-wp dwaves +hc-min-persist-decode-waves+
           gf vf hyst (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp
           (pre-wired-pool-slot-pinned-wave-epoch vic-sl) wave-ep)
       'promote-replace 'stage-transient-bypass))
    ((and (not boost?)
          (wave-gov-b1-promotion-admissible? pf? batch wprom dwaves b1-max b1-min)
          (eg-decode-priority-can-promote?
            pf? batch vic-dt? gf vf hyst (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp #f))
     (hc-decide-cold-expert-action
       pf? batch #f layer-prom wprom dwaves gf vf hyst
       (pre-wired-pool-slot-last-gpu-epoch vic-sl) comp))
    (else 'stage-transient-bypass)))

;; Plan a layer's active experts across Tier-1 Pinned Hot-Core & Tier-2 Shared Staging.
(def (pre-wired-transient-plan-layer-wave!
       (stg : pre-wired-transient-staging)
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (ordered-eids : :list)
       (wave-ep : :fixnum)
       (freq-alist : :t := #f)
       batch:       (batch : :fixnum := 1)
       is-prefill?: (is-prefill? : :boolean := #f)
       fused-spine?: (fused-spine? : :boolean := #f)
       defer-evict-to-quiescent?: (defer-evict-to-quiescent? : :boolean := #f))
  (def slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
  (def e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
  (def hcnts  (pre-wired-pool-state-hot-counts pool))
  (def cap    (vector-length slots))
  (def comp   (pre-wired-pool-state-completed-epoch pool))
  (def live-v (pre-wired-transient-staging-layer-live-hot stg))
  (def gfreq  (:- (vector-ref (pre-wired-transient-staging-ghost-freq-vec stg) li) :s32vector))
  (def dtv-l  (:- (vector-ref (pre-wired-transient-staging-decode-touch-vec stg) li) :s32vector))
  (def wtc-l  (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
  (def wte-l  (:- (vector-ref (pre-wired-transient-staging-wave-touch-ep-vec stg) li) :s32vector))
  (def phv-l  (:- (vector-ref (pre-wired-transient-staging-prefill-hist-vec stg) li) :s32vector))
  (def wseq   (pre-wired-transient-staging-wave-seq stg))
  (def bcap   (fxmax 0 (fxmin (pre-wired-transient-staging-base-core-cap stg) cap)))
  (def pf?    (and (not fused-spine?) (or is-prefill? (fx> batch 16))))
  (def sbw    (pre-wired-transient-staging-shift-boost-waves stg))
  (def boost? (and (not pf?) (fx> sbw 0)))
  (def hyst   (cond
                (boost? +default-shift-promote-hyst+)
                ((and (not pf?) (fx= batch 1))
                 (fxmax +hc-min-promotion-hyst+
                        (:- (.@ WaveExecutionGovernorSpec. decode-hot-core-min-hyst) :fixnum)))
                (else
                 (fxmax (pre-wired-transient-staging-promote-hyst stg)
                        (fxmax +hc-min-promotion-hyst+ (fx+ +eg-decode-freq-boost+ 2))))))
  (def max-wp (if boost? +default-shift-wave-promotes+ +hc-max-promotes-per-wave+))
  (def (raw-count e)
    (if (pair? freq-alist) (let (pr (assv e freq-alist)) (if pr (fxmax 1 (cdr pr)) 1)) 1))
  (def need-age? #f)
  (def res-e  [])
  (def miss-e [])
  (def lslab       (pre-wired-transient-staging-lumi-slab stg))
  (def bind-plans  [])
  (def unbind-sl   [])
  (def trans-e     [])
  (def reserved    [])
  (def layer-prom  0)
  (def layer-fills 0)
  (def live-n      (s32vector-ref live-v li))
  (def vfn         (pre-wired-transient-staging-scope-victim-eval-fn stg))
  (def mfn         (pre-wired-transient-staging-scope-slot-mutated-fn stg))
  (when pf? (set! (pre-wired-transient-staging-prefill-pending? stg) #t))
  (when (and boost? (fx= li 0))
    (set! (pre-wired-transient-staging-shift-boost-waves stg) (fx- sbw 1)))
  ;; Pass 1: Pin all Tier-1 & Elastic Surge hits first and record prompt histogram.
  (for-each
    (lambda (e)
      (def raw-c (raw-count e))
      (def s     (s32vector-ref e2s e))
      (when pf? (s32vector-set! phv-l e (fxmin 65535 (fx+ (s32vector-ref phv-l e) raw-c))))
      (cond
        ((fx>= s 0)
         (let ()
           (def sl  (:- (vector-ref slots s) pre-wired-pool-slot))
           (def tk  (fx+ (pre-wired-pool-state-tick-counter pool) 1))
           (def inc (eg-wave-freq-increment pf? batch raw-c))
           (def nf  (fxmin +eg-slot-freq-cap+ (fx+ (pre-wired-pool-slot-freq sl) inc)))
           (set! (pre-wired-pool-state-tick-counter pool) tk)
           (set! (pre-wired-pool-state-hits pool) (fx+ (pre-wired-pool-state-hits pool) 1))
           (set! (pre-wired-pool-state-hot-hits pool) (fx+ (pre-wired-pool-state-hot-hits pool) 1))
           (set! (pre-wired-pool-slot-freq sl) nf)
           (set! (pre-wired-pool-slot-last-used-tick sl) tk)
           (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
           (unless pf? (s32vector-set! dtv-l e 1))
           (when (fx>= nf +eg-slot-aging-threshold+) (set! need-age? #t))
           (set! res-e (cons e res-e))))
        ((fx>= (lumi-nocache-slab-lookup-surge-slot lslab li e) 0)
         ;; Elastic Surge resident hit: zero NVMe reads, zero Tier-2 staging.
         (set! (pre-wired-pool-state-hits pool) (fx+ (pre-wired-pool-state-hits pool) 1))
         (set! (pre-wired-pool-state-hot-hits pool) (fx+ (pre-wired-pool-state-hot-hits pool) 1))
         (unless pf? (s32vector-set! dtv-l e 1))
         (set! res-e (cons e res-e)))
        (else
         (set! (pre-wired-pool-state-misses pool) (fx+ (pre-wired-pool-state-misses pool) 1))
         (set! miss-e (cons e miss-e)))))
    ordered-eids)
  (when need-age? (%age-layer-slots! stg slots cap))
  ;; Pass 2: Classify cold misses into free fills, hysteresis promotions, or transient bypass.
  (for-each
    (lambda (e)
      (def raw-c (raw-count e))
      (def inc   (eg-wave-freq-increment pf? batch raw-c))
      (def gf    (fxmin +eg-slot-freq-cap+ (fx+ (s32vector-ref gfreq e) inc)))
      (s32vector-set! gfreq e gf)
      (when (and (not pf?) (not (fx= (s32vector-ref wte-l e) wseq)))
        (s32vector-set! wte-l e wseq)
        (s32vector-set! wtc-l e (fxmin 255 (fx+ (s32vector-ref wtc-l e) 1))))
      (let (free-s (if (if pf?
                         (ect-moe-prefill-active-free-fill-ok?
                           #t raw-c live-n cap layer-fills
                           (pre-wired-transient-staging-evict-cold-mmap? stg))
                         (and (slab-mid-decode-free-fill-admissible?
                                defer-evict-to-quiescent? #f live-n cap (s32vector-ref wtc-l e))
                              (ect-moe-active-wave-free-fill-ok? #f live-n cap layer-fills)))
                     (%find-free-slot slots bcap cap reserved) -1))
        (if (fx>= free-s 0)
          (let ()
            (def sl (:- (vector-ref slots free-s) pre-wired-pool-slot))
            (def tk (fx+ (pre-wired-pool-state-tick-counter pool) 1))
            (set! (pre-wired-pool-state-tick-counter pool) tk)
            (set! (pre-wired-pool-slot-expert-id sl) e)
            (set! (pre-wired-pool-slot-freq sl) (fxmax 4 gf))
            (set! (pre-wired-pool-slot-last-used-tick sl) tk)
            (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
            (set! (pre-wired-pool-slot-hot? sl) #t)
            (unless pf? (s32vector-set! dtv-l e 1))
            (s32vector-set! e2s e free-s)
            (s32vector-set! gfreq e 0)
            (set! layer-fills (fx+ layer-fills 1))
            (set! live-n (fx+ live-n 1))
            (s32vector-set! live-v li live-n)
            (s32vector-set! hcnts li live-n)
            (set! (pre-wired-transient-staging-hot-core-fills stg)
              (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
            (when mfn (mfn li free-s -1 e pf?))
            (set! reserved (cons free-s reserved))
            (set! bind-plans (cons (cons e free-s) bind-plans))
            (set! res-e (cons e res-e)))
          (let-values (((vic vf) (%find-coldest-quiesced-slot
                                   li (pre-wired-transient-staging-n-layers stg)
                                   slots dtv-l phv-l (pre-wired-pool-state-tick-counter pool)
                                   pf? bcap cap wave-ep comp reserved vfn)))
            (def vic-sl  (and (fx>= vic 0) (:- (vector-ref slots vic) pre-wired-pool-slot)))
            (def vic-e   (if vic-sl (pre-wired-pool-slot-expert-id vic-sl) -1))
            (def vic-dt? (and (fx>= vic-e 0) (not (fx= (s32vector-ref dtv-l vic-e) 0))))
            (def hc-act  (%decide-victim-action
                           stg li e pf? boost? defer-evict-to-quiescent? batch vic vic-sl vic-dt?
                           bcap cap layer-prom max-wp (s32vector-ref wtc-l e) gf vf hyst comp wave-ep))
            (when (and pf? (fx< vic 0))
              (set! (pre-wired-transient-staging-prefill-shielded stg)
                (fx+ (pre-wired-transient-staging-prefill-shielded stg) 1)))
            (if (eq? hc-act 'promote-replace)
              (let ()
                (def sl    (:- vic-sl pre-wired-pool-slot))
                (def old-e (pre-wired-pool-slot-expert-id sl))
                (def ogpu  (pre-wired-pool-slot-last-gpu-epoch sl))
                (def tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                (set! (pre-wired-pool-state-tick-counter pool) tk)
                (when (fx> ogpu (pre-wired-pool-state-max-copied-slot-gpu-epoch pool))
                  (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch pool) ogpu))
                (when (fx>= old-e 0)
                  (s32vector-set! e2s old-e -1)
                  (set! (pre-wired-pool-state-evictions pool)
                    (fx+ (pre-wired-pool-state-evictions pool) 1)))
                (set! (pre-wired-pool-slot-expert-id sl) e)
                (set! (pre-wired-pool-slot-freq sl) (fxmax 2 gf))
                (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                (set! (pre-wired-pool-slot-pinned-wave-epoch sl) wave-ep)
                (set! (pre-wired-pool-slot-hot? sl) #t)
                (unless pf? (s32vector-set! dtv-l e 1))
                (s32vector-set! e2s e vic)
                (s32vector-set! gfreq e 0)
                (s32vector-set! wtc-l e 0)
                (set! layer-prom (fx+ layer-prom 1))
                (set! (pre-wired-transient-staging-wave-promotes stg)
                  (fx+ (pre-wired-transient-staging-wave-promotes stg) 1))
                (set! (pre-wired-transient-staging-hot-core-promotes stg)
                  (fx+ (pre-wired-transient-staging-hot-core-promotes stg) 1))
                (when mfn (mfn li vic old-e e pf?))
                (set! reserved (cons vic reserved))
                (set! unbind-sl (cons vic unbind-sl))
                (set! bind-plans (cons (cons e vic) bind-plans))
                (set! res-e (cons e res-e)))
              (begin
                (unless pf?
                  (set! (pre-wired-transient-staging-hc-cap-bypassed stg)
                    (fx+ (pre-wired-transient-staging-hc-cap-bypassed stg) 1)))
                (set! trans-e (cons e trans-e))))))))
    (reverse miss-e))
  (values (reverse res-e) (reverse trans-e) (reverse bind-plans) (reverse unbind-sl)))

