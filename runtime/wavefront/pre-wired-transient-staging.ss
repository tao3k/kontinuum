;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Eviction Two-Tier Hot-Core × Pre-Wired Shared Transient Staging Ring &
;;; Bounded `L -> L+1` `MADV_WILLNEED` Co-Router Pre-Advisor
;;; (`runtime/wavefront/pre-wired-transient-staging.ss`).
;;;
;;; Core struct, lifecycle, indirect dispatch, packing, and envelope helpers live
;;; in `pre-wired-transient-staging-core.ss` (re-exported identically below).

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
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-worker-fanout actor-staging-copy-inner-stripes
                 actor-staging-direct-nocache-vm-map-free?
                 +actor-staging-nvme-stripe-bytes+ actor-staging-stripe-count)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count)
        (only-in "./actor-staging-overlap.ss" actor-staging-overlap-dispatch!)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        "device-program.ss"
        "wavefront-residency-algebra.ss"
        "expert-slab-hot-reload.ss"
        "pre-wired-transient-staging-core.ss")

(export
  (import: "./pre-wired-transient-staging-core.ss")
  expert-slab-b1-safe-floor-q16
  pre-wired-transient-plan-layer-wave!
  pre-wired-transient-stage-chunk!
  pre-wired-transient-mark-stage-submitted!
  pre-wired-transient-advise-next-layer!
  pre-wired-transient-collect-next-layer-advises!
  pre-wired-transient-snapshot-affinity
  pre-wired-transient-prewarm-affinity!)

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
       (stg : pre-wired-transient-staging)
       (pf? : :boolean) (boost? : :boolean) (defer-evict? : :boolean)
       (batch : :fixnum) (vic : :fixnum) vic-sl (vic-dt? : :boolean)
       (bcap : :fixnum) (cap : :fixnum) (layer-prom : :fixnum) (max-wp : :fixnum)
       (dwaves : :fixnum) (gf : :fixnum) (vf : :fixnum) (hyst : :fixnum)
       (comp : :fixnum) (wave-ep : :fixnum))
  (def b1-max (:- (.@ WaveExecutionGovernorSpec. b1-max-promotes-per-wave) :fixnum))
  (def b1-min (:- (.@ WaveExecutionGovernorSpec. b1-promote-min-dwaves) :fixnum))
  (def wprom  (pre-wired-transient-staging-wave-promotes stg))
  (cond
    ((or defer-evict? (not vic-sl)) 'stage-transient-bypass)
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
  (when pf? (set! (pre-wired-transient-staging-prefill-pending? stg) #t))
  (when (and boost? (fx= li 0))
    (set! (pre-wired-transient-staging-shift-boost-waves stg) (fx- sbw 1)))
  ;; Pass 1: Pin all Tier-1 hits first and record prompt histogram.
  (for-each
    (lambda (e)
      (def raw-c (raw-count e))
      (def s     (s32vector-ref e2s e))
      (when pf? (s32vector-set! phv-l e (fxmin 65535 (fx+ (s32vector-ref phv-l e) raw-c))))
      (if (fx>= s 0)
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
          (set! res-e (cons e res-e)))
        (begin
          (set! (pre-wired-pool-state-misses pool) (fx+ (pre-wired-pool-state-misses pool) 1))
          (set! miss-e (cons e miss-e)))))
    ordered-eids)
  (when need-age? (%age-layer-slots! stg slots cap))
  ;; Pass 2: Classify cold misses into free fills, hysteresis promotions, or transient bypass.
  (def bind-plans [])
  (def unbind-sl  [])
  (def trans-e    [])
  (def reserved   [])
  (def layer-prom  0)
  (def layer-fills 0)
  (def live-n     (s32vector-ref live-v li))
  (def vfn        (pre-wired-transient-staging-scope-victim-eval-fn stg))
  (def mfn        (pre-wired-transient-staging-scope-slot-mutated-fn stg))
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
                           stg pf? boost? defer-evict-to-quiescent? batch vic vic-sl vic-dt?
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

;; Stage `<= stage-cap` transient cold experts into the pre-wired shared staging slab.
(def (pre-wired-transient-stage-chunk!
       (stg : pre-wired-transient-staging)
       (gu-base-off : :integer)
       (dn-base-off : :integer)
       (chunk-eids : :list)
       (completed-epoch : :fixnum)
       layer-idx: (layer-idx : :fixnum := -1)) => :s32vector
  (def prog (pre-wired-transient-staging-prog stg))
  (def mi   (pre-wired-transient-staging-mmap-idx stg))
  (def sgu  (pre-wired-transient-staging-stage-gu-buf stg))
  (def sdn  (pre-wired-transient-staging-stage-dn-buf stg))
  (def gs   (pre-wired-transient-staging-gu-stride stg))
  (def ds   (pre-wired-transient-staging-dn-stride stg))
  (def fgs  (if (fx>= layer-idx 0) (pre-wired-transient-layer-gu-stride stg layer-idx) gs))
  (def fds  (if (fx>= layer-idx 0) (pre-wired-transient-layer-dn-stride stg layer-idx) ds))
  (def sc   (pre-wired-transient-staging-stage-cap stg))
  (def E    (pre-wired-transient-staging-n-experts stg))
  (def e2s  (pre-wired-transient-staging-stage-e2s stg))
  (def cnt  (length chunk-eids))
  (unless (belady-staging-write-safe?
            cnt sc (pre-wired-transient-staging-last-stage-gpu-ep stg) completed-epoch)
    (error "pre-wired-transient-stage-chunk!: BE-1b staging WAR race or overflow"
           cnt sc (pre-wired-transient-staging-last-stage-gpu-ep stg) completed-epoch))
  (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! e2s e -1))
  (when (fx> cnt 0)
    (let ()
      (def ev?     (or (fx> cnt 8) (pre-wired-transient-staging-cold-dontneed? stg)))
      (def direct? (actor-staging-direct-nocache-vm-map-free? ev? #t))
      (def eids    (make-vector cnt 0))
      (def procs   (fxmax 1 (host-os-port-processor-count)))
      (def stripes (actor-staging-copy-inner-stripes (max fgs fds)))
      (def eff-w   (actor-staging-worker-fanout cnt procs stripes ev?))
      (let fill ((xs chunk-eids) (s 0))
        (when (pair? xs)
          (let (e (:- (car xs) :fixnum))
            (vector-set! eids s e)
            (s32vector-set! e2s e s)
            (fill (cdr xs) (fx+ s 1)))))
      (if direct?
        (let ()
          (def st-sz  +actor-staging-nvme-stripe-bytes+)
          (def ng     (actor-staging-stripe-count fgs st-sz))
          (def nd     (actor-staging-stripe-count fds st-sz))
          (def tks    (make-s32vector (fxmax 1 (fx* cnt (fx+ ng nd))) -1))
          (def n-tks  0)
          (do ((s 0 (fx+ s 1))) ((fx>= s cnt))
            (let (e (:- (vector-ref eids s) :fixnum))
              (set! n-tks (gpu-prog-copy-mmap-stripes-async!
                            prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs tks n-tks st-sz))
              (set! n-tks (gpu-prog-copy-mmap-stripes-async!
                            prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds tks n-tks st-sz))))
          (when (fx> n-tks 0)
            (let (arc (gpu-prog-await-async-io-tickets! prog tks n-tks))
              (unless (fx= arc 0)
                (error "pre-wired-transient-stage-chunk!: async direct staging failed"
                       layer-idx n-tks arc)))))
        (let ()
          (def (stage-slot! s)
            (def e   (:- (vector-ref eids s) :fixnum))
            (def rc1 (gpu-prog-copy-mmap-to-buf! prog mi (+ gu-base-off (* e fgs)) sgu (* s gs) fgs ev?))
            (def rc2 (gpu-prog-copy-mmap-to-buf! prog mi (+ dn-base-off (* e fds)) sdn (* s ds) fds ev?))
            (when (or (not (fx= rc1 0)) (not (fx= rc2 0)))
              (error "pre-wired-transient-stage-chunk!: mmap-to-buf staging copy failed" e s rc1 rc2)))
          (actor-staging-overlap-dispatch!
            #f cnt
            (lambda (_tid _scratch lo hi)
              (let lp ((s lo)) (when (fx< s hi) (stage-slot! s) (lp (fx+ s 1)))))
            ev? eff-workers: eff-w)))
      ;; Invalidate ring metadata for overwritten slots and record them as used.
      (let ()
        (def rl  (pre-wired-transient-staging-ring-slot-layer stg))
        (def re  (pre-wired-transient-staging-ring-slot-eid stg))
        (def rc  (pre-wired-transient-staging-ring-slot-credits stg))
        (def rl2 (pre-wired-transient-staging-ring-le2s stg))
        (def ru  (pre-wired-transient-staging-ring-used-slots stg))
        (do ((s 0 (fx+ s 1))) ((fx>= s cnt))
          (let ((ol (s32vector-ref rl s)) (oe (s32vector-ref re s)))
            (when (and (fx>= ol 0) (fx< ol (vector-length rl2)) (fx>= oe 0))
              (let (ov (:- (vector-ref rl2 ol) :s32vector))
                (when (and (fx< oe (s32vector-length ov)) (fx= (s32vector-ref ov oe) s))
                  (s32vector-set! ov oe -1)))))
          (s32vector-set! rl s -1)
          (s32vector-set! re s -1)
          (s32vector-set! rc s 0)
          (s32vector-set! ru s s))
        (set! (pre-wired-transient-staging-ring-used-cnt stg) cnt))
      (set! (pre-wired-transient-staging-stage-copies stg)
        (fx+ (pre-wired-transient-staging-stage-copies stg) cnt))))
  e2s)

(def (pre-wired-transient-mark-stage-submitted!
       (stg : pre-wired-transient-staging) (submit-ep : :fixnum)) => :void
  (when (fx> submit-ep (pre-wired-transient-staging-last-stage-gpu-ep stg))
    (set! (pre-wired-transient-staging-last-stage-gpu-ep stg) submit-ep))
  (let (ucnt (pre-wired-transient-staging-ring-used-cnt stg))
    (when (fx> ucnt 0)
      (let ()
        (def us (pre-wired-transient-staging-ring-used-slots stg))
        (def ep (pre-wired-transient-staging-ring-slot-gpu-ep stg))
        (do ((i 0 (fx+ i 1))) ((fx>= i ucnt))
          (let (s (s32vector-ref us i))
            (when (and (fx>= s 0) (fx< s (s32vector-length ep))
                       (fx> submit-ep (s32vector-ref ep s)))
              (s32vector-set! ep s submit-ep))))
        (set! (pre-wired-transient-staging-ring-used-cnt stg) 0))))
  (void))

;; Non-blocking `L -> L+1` bounded `MADV_WILLNEED` pre-advisor (`<= prefetch-k`, `0` evictions).
(def (pre-wired-transient-advise-next-layer!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (li : :fixnum) (top1-eid : :fixnum)
       (next-gu-path : :string) (next-gu-base : :integer)
       (next-dn-path : :string) (next-dn-base : :integer)
       (extra-advise-fn #f)) => :fixnum
  (def prog  (pre-wired-transient-staging-prog stg))
  (def pk    (pre-wired-transient-staging-prefetch-k stg))
  (def nli   (fx+ li 1))
  (def gs    (pre-wired-transient-layer-gu-stride stg nli))
  (def ds    (pre-wired-transient-layer-dn-stride stg nli))
  (def preds (if (and (fx>= top1-eid 0) (fx< nli (pre-wired-transient-staging-n-layers stg)))
               (pre-wired-pool-corouter-predict pool li top1-eid) []))
  (def seen  (pre-wired-transient-staging-advised-seen-u8 stg))
  (def E     (pre-wired-transient-staging-n-experts stg))
  (let lp ((xs preds) (issued 0))
    (if (or (null? xs) (fx>= issued pk))
      issued
      (let* ((e (:- (car xs) :fixnum)) (idx (fx+ (fx* nli E) e)))
        (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                (and (fx>= idx 0) (fx< idx (u8vector-length seen))
                     (not (fx= (u8vector-ref seen idx) 0))))
          (lp (cdr xs) issued)
          (begin
            (when (and (fx>= idx 0) (fx< idx (u8vector-length seen)))
              (u8vector-set! seen idx 1))
            (gpu-prog-advise-file-range! prog next-gu-path (+ next-gu-base (* e gs)) gs)
            (gpu-prog-advise-file-range! prog next-dn-path (+ next-dn-base (* e ds)) ds)
            (when extra-advise-fn (extra-advise-fn nli e))
            (set! (pre-wired-transient-staging-madvise-prefetches stg)
              (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
            (lp (cdr xs) (fx+ issued 1))))))))

;; Pure single-threaded collector returning immutable `#(path off len)` advise descriptors.
(def (pre-wired-transient-collect-next-layer-advises!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (li : :fixnum) (top1-eid : :fixnum)
       (next-gu-path : :string) (next-gu-base : :integer)
       (next-dn-path : :string) (next-dn-base : :integer)
       (next-up-path : :t := #f) (next-up-base : :integer := 0)
       (next-up-stride : :integer := 0)) => :list
  (def pk      (pre-wired-transient-staging-prefetch-k stg))
  (def nli     (fx+ li 1))
  (def gs      (pre-wired-transient-layer-gu-stride stg nli))
  (def ds      (pre-wired-transient-layer-dn-stride stg nli))
  (def preds   (if (and (fx>= top1-eid 0) (fx< nli (pre-wired-transient-staging-n-layers stg)))
                 (pre-wired-pool-corouter-predict pool li top1-eid) []))
  (def seen    (pre-wired-transient-staging-advised-seen-u8 stg))
  (def E       (pre-wired-transient-staging-n-experts stg))
  (def has-up? (and (string? next-up-path)
                    (fx> (string-length (:- next-up-path :string)) 0)
                    (> next-up-stride 0)))
  (let lp ((xs preds) (issued 0) (acc []))
    (if (or (null? xs) (fx>= issued pk))
      (reverse acc)
      (let* ((e (:- (car xs) :fixnum)) (idx (fx+ (fx* nli E) e)))
        (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                (and (fx>= idx 0) (fx< idx (u8vector-length seen))
                     (not (fx= (u8vector-ref seen idx) 0))))
          (lp (cdr xs) issued acc)
          (begin
            (when (and (fx>= idx 0) (fx< idx (u8vector-length seen)))
              (u8vector-set! seen idx 1))
            (set! (pre-wired-transient-staging-madvise-prefetches stg)
              (fx+ (pre-wired-transient-staging-madvise-prefetches stg) 1))
            (let* ((a1 (cons (vector next-gu-path (+ next-gu-base (* e gs)) gs) acc))
                   (a2 (cons (vector next-dn-path (+ next-dn-base (* e ds)) ds) a1))
                   (a3 (if has-up?
                         (cons (vector (:- next-up-path :string)
                                       (+ next-up-base (* e next-up-stride)) next-up-stride) a2)
                         a2)))
              (lp (cdr xs) (fx+ issued 1) a3))))))))

;; Capture compact Top-K decode-affinity expert signature per layer (`<= 8` / layer).
(def (pre-wired-transient-snapshot-affinity
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)) => :vector
  (def nl  (pre-wired-transient-staging-n-layers stg))
  (def E   (pre-wired-transient-staging-n-experts stg))
  (def out (make-vector nl []))
  (do ((li 0 (fx+ li 1))) ((fx>= li nl) out)
    (let ()
      (def gfreq (:- (vector-ref (pre-wired-transient-staging-ghost-freq-vec stg) li) :s32vector))
      (def wtc   (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
      (def pairs [])
      (do ((e 0 (fx+ e 1))) ((fx>= e E))
        (let (w (fx+ (s32vector-ref gfreq e) (fx* 4 (s32vector-ref wtc e))))
          (when (and (fx> w 0) (fx< (pre-wired-pool-lookup-slot pool li e) 0))
            (set! pairs (cons (cons e w) pairs)))))
      (vector-set! out li
        (hc-affinity-trim-topk (map car (pre-wired-transient-sort-freq-desc pairs))
                               +hc-affinity-topk-per-layer+)))))

;; Non-blocking early-layer (`0..3`, `<= 2` experts/layer) page-cache pre-warming.
(def (pre-wired-transient-prewarm-affinity!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (gu-paths : :vector) (gu-bases : :vector)
       (dn-paths : :vector) (dn-bases : :vector)
       (affinity-vec : :vector) (extra-advise-fn #f)) => :fixnum
  (def prog (pre-wired-transient-staging-prog stg))
  (def nl   (fxmin 4 (fxmin (pre-wired-transient-staging-n-layers stg) (vector-length affinity-vec))))
  (def tot  0)
  (do ((li 0 (fx+ li 1))) ((fx>= li nl) tot)
    (let ()
      (def gp (:- (vector-ref gu-paths li) :string))
      (def gb (:- (vector-ref gu-bases li) :integer))
      (def dp (:- (vector-ref dn-paths li) :string))
      (def db (:- (vector-ref dn-bases li) :integer))
      (def gs (pre-wired-transient-layer-gu-stride stg li))
      (def ds (pre-wired-transient-layer-dn-stride stg li))
      (for-each
        (lambda (e)
          (when (fx< (pre-wired-pool-lookup-slot pool li e) 0)
            (gpu-prog-advise-file-range! prog gp (+ gb (* e gs)) gs)
            (gpu-prog-advise-file-range! prog dp (+ db (* e ds)) ds)
            (when extra-advise-fn (extra-advise-fn li e))
            (set! tot (fx+ tot 1))
            (set! (pre-wired-transient-staging-hc-affinity-advises stg)
              (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))))
        (hc-affinity-trim-topk (:- (vector-ref affinity-vec li) :list) 2)))))
