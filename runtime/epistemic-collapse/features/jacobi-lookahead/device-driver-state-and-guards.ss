;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver-state-and-guards
;;;
;;; State struct (`jacobi-device-driver`), causal-cone zero-drop certification,
;;; continuous bounded logit-space escape/ban guards, 4-state LM-head pruner ROI
;;; calibration, and Shannon MTP ROI governance — re-exported transparently by
;;; `device-driver.ss`.

(import :std/sync/concurrent
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        (only-in :tao3k/kontinuum/std/decoding/objects kv-regime-b1-recal-required?)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-split-ind-batch-ready?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-surge-dflash-policy
                 esd-mtp-preserve-ewma-on-begin-turn?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/calibrated-pruner-and-resident-dflash-policy
                 zpr-pruner-calibrated-entropy-bits)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/entropy-backoff-sanctity-policy
                 ebc-pruner-roofline-survivor-admissible?)
        "../../speculative-roi-gate.ss"
        "types.ss"
        "decode-optimality-policy.ss"
        "engine.ss")

(export
  (struct-out jacobi-device-driver)
  create-jacobi-device-driver
  moe-causal-cone-zero-drop-mask
  jacobi-device-read-moe-row-stats!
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
  jacobi-device-b1-pruner-cert-admissible?
  jacobi-dual-sensor-poll-outcome
  jacobi-device-pruner-wave-nonce
  jacobi-device-poll-pruner-margin!
  %prog-b1-pruner-cert-admissible?
  jacobi-device-direct-b1-pruner-admitted?
  jacobi-device-pruner-for-b1
  pruner-full-vocab-overflow-fast-reject?
  jacobi-device-observe-b1-pruner-us!
  %observe-b1-us!
  jacobi-device-reset-mtp-roi-gate!
  jacobi-device-begin-turn-mtp-roi-gate!
  jacobi-device-set-b1-presync-fn!
  jacobi-device-set-b1-cooldown-stash-fn!
  jacobi-device-set-non-mtp-postsync-fn!
  jacobi-device-set-non-mtp-post-cooldown-stash-fn!
  jacobi-device-set-save-snap-on-commit!
  jacobi-device-save-snap-on-commit?
  jacobi-ro-gdn-linear-ple-admissible?
  jacobi-mtp-roi-admit-policy?
  jacobi-device-mtp-roi-admit?
  jacobi-device-mtp-observe!
  jacobi-device-mtp-adaptive-width
  jacobi-device-mtp-in-cooldown?
  jacobi-device-mtp-sync-overram-infeasible!
  %damp-lm-block-tok)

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
   (mtp-delta-den-ewma : :flonum)
   (mtp-entry-num-ewma : :flonum)
   (mtp-marg-num-ewma  : :flonum)
   ;; `SMH-8b`: Separate empirical per-width `B = 2` / `B = 3` cost ratios (bp vs `base-b1-us`).
   (mtp-b2-cost-bp-ewma : :flonum)
   (mtp-b3-cost-bp-ewma : :flonum)
   (mtp-b3-obs?         : :boolean)
   ;; Scale-invariant direct per-width wave latency (us) & accepted yield (milli-tok) EWMAs.
   (mtp-w2-us-ewma      : :flonum)
   (mtp-w3-us-ewma      : :flonum)
   (mtp-w4-us-ewma      : :flonum)
   (mtp-e2-m-ewma       : :flonum)
   (mtp-e3-m-ewma       : :flonum)
   (mtp-e4-m-ewma       : :flonum)
   ;; `SMH-4b`: KV-regime calibration position & 1-wave recalibration barrier.
   (b1-cal-pos         : :fixnum)
   (b1-recal-pending?  : :boolean))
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
      0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 #f 0.0 0.0 0.0 0.0 0.0 0.0 -1 #f)))

;; Pure Causal-Cone Zero-Drop MoE Certification predicate (Lean Theorem 40 + `[RED-NEG 41]`):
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

(def (jacobi-device-set-soft-ban-toks! (drv : jacobi-device-driver)
                                       (ban-toks : :list)
                                       (delta : :flonum := 3.0)) => :void
  (using (d drv :- jacobi-device-driver)
    (set! d.soft-ban-toks (if (pair? ban-toks) ban-toks '()))
    (set! d.soft-damping-delta (flmax 0.0 (flmin 14.0 (exact->inexact delta)))))
  (void))

(def (jacobi-device-set-post-close-ban-toks! (drv : jacobi-device-driver)
                                             (ban-toks : :list)) => :void
  (set! (jacobi-device-driver-post-close-ban-toks drv) (if (pair? ban-toks) ban-toks '()))
  (void))

(def (jacobi-device-set-eos-exclude-toks! (drv : jacobi-device-driver)
                                          (eos-toks : :list)) => :void
  (set! (jacobi-device-driver-escape-eos-exclude-toks drv) (if (pair? eos-toks) eos-toks '()))
  (void))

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

(def (jacobi-device-hard-escape-active? (drv : jacobi-device-driver)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (or (fx>= d.escape-force-tok 0) (fx> d.escape-ban-ttl 0) (%eos-barrier-active? d))))

(def (jacobi-device-escape-active? (drv : jacobi-device-driver)) => :boolean
  (jacobi-device-hard-escape-active? drv))

;; Zero-overhead post-prediction guard for `pure-b1?` fast paths (`< 10 ns` on healthy tokens):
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

(def (jacobi-device-b1-pruner-cert-admissible?
       (has-slab-driver? : :boolean)
       (cert-kind : :symbol)) => :boolean
  (or (not has-slab-driver?)
      (eq? cert-kind 'bounded-kl)))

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

(def (jacobi-device-poll-pruner-margin! (drv : jacobi-device-driver)
                                        (last-nonce : :fixnum := 0))
  (using (d drv :- jacobi-device-driver)
    (let* ((has-p? (exact-lmhead-pruner? d.pruner-opt))
           (cur    (if has-p? (exact-lmhead-pruner-wave-nonce (:- d.pruner-opt exact-lmhead-pruner)) 0))
           (kind   (jacobi-dual-sensor-poll-outcome #f has-p? cur last-nonce)))
      (if (eq? kind 'pruner-margin)
        (let* ((mrg (exact-lmhead-pruner-last-margin (:- d.pruner-opt exact-lmhead-pruner) 0))
               (h   (zpr-pruner-calibrated-entropy-bits mrg)))
          (values #t h mrg cur))
        (values #f 0.0 0.0 last-nonce)))))

(def (%prog-b1-pruner-cert-admissible? prog) => :boolean
  (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
    (jacobi-device-b1-pruner-cert-admissible?
      (and pdrv #t)
      (if pdrv (pre-wired-expert-slab-driver-cert-kind pdrv) 'bounded-kl))))

(def (jacobi-device-direct-b1-pruner-admitted? (eligible? : :boolean)
                                               (state : :fixnum)
                                               (roi-ok? : :boolean)) => :boolean
  (and eligible?
       (or (fx= state 1)
           (fx= state 2)
           (and (fx>= state 3) roi-ok?))))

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
             (full-ovf? (and used-prn?
                             (or (pruner-full-vocab-overflow-fast-reject? ovf? surv vsz)
                                 (not (ebc-pruner-roofline-survivor-admissible? ovf? surv vsz)))))
             (w-i (fxmax 1 (inexact->exact (round w-us)))))
        (cond
          ((and (fx= d.pruner-roi-state 0) (not used-prn?))
           (set! d.pruner-native-us w-i)
           (set! d.pruner-roi-state 1))
          ((and (or (fx= d.pruner-roi-state 1) (fx= d.pruner-roi-state 2)) full-ovf?)
           (set! d.pruner-roi-ok? #f)
           (set! d.pruner-roi-state 3))
          ((and (fx>= d.pruner-roi-state 3) d.pruner-roi-ok? full-ovf?)
           (set! d.pruner-roi-ok? #f))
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
          (set! d.b1-cal? #t)))
      (set! d.b1-recal-pending? #f)
      (set! d.b1-cal-pos (if d.prog (:- (gpu-prog-pos d.prog) :fixnum) 0))))
  (void))

(def (jacobi-device-reset-mtp-roi-gate! (drv : jacobi-device-driver)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-reset! d.mtp-roi-gate))
  (void))

(def (jacobi-device-begin-turn-mtp-roi-gate!
       (drv : jacobi-device-driver)
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (peer-skip-rem : :fixnum)
       (cur-pos : :fixnum := -1)
       (pressure-level : :fixnum := 0)
       (swapout-pps : :fixnum := 0)) => :void
  (using (d drv :- jacobi-device-driver)
    (let* ((eff-pos (if (fx>= cur-pos 0) cur-pos (if d.prog (:- (gpu-prog-pos d.prog) :fixnum) -1)))
           (recal?  (and (fx>= eff-pos 0)
                         (kv-regime-b1-recal-required? d.b1-cal? d.b1-cal-pos eff-pos)))
           (keep?   (esd-mtp-preserve-ewma-on-begin-turn?
                      residency-improved? recal? pressure-level swapout-pps)))
      (when recal?
        (set! d.b1-cal? #f)
        (set! d.b1-recal-pending? #t))
      (set! d.mtp-passed-ewma 0.0)
      (set! d.mtp-tested-ewma 0.0)
      (set! d.mtp-delta-num-ewma 0.0)
      (set! d.mtp-delta-den-ewma 0.0)
      (set! d.mtp-entry-num-ewma 0.0)
      (set! d.mtp-marg-num-ewma 0.0)
      (unless keep?
        (set! d.mtp-b2-cost-bp-ewma 0.0)
        (set! d.mtp-b3-cost-bp-ewma 0.0)
        (set! d.mtp-b3-obs? #f)
        (set! d.mtp-w2-us-ewma 0.0)
        (set! d.mtp-w3-us-ewma 0.0)
        (set! d.mtp-w4-us-ewma 0.0)
        (set! d.mtp-e2-m-ewma 0.0)
        (set! d.mtp-e3-m-ewma 0.0)
        (set! d.mtp-e4-m-ewma 0.0))
      (speculative-roi-gate-begin-turn-with-peer! d.mtp-roi-gate over-ram? residency-improved? peer-skip-rem)))
  (void))

(def (jacobi-device-set-b1-presync-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-b1-presync-fn! (jacobi-device-driver-planner drv) fn-opt))

(def (jacobi-device-set-b1-cooldown-stash-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-b1-cooldown-stash-fn! (jacobi-device-driver-planner drv) fn-opt))

(def (jacobi-device-set-non-mtp-postsync-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-non-mtp-postsync-fn! (jacobi-device-driver-planner drv) fn-opt))

(def (jacobi-device-set-non-mtp-post-cooldown-stash-fn! (drv : jacobi-device-driver) fn-opt) => :boolean
  (jacobi-planner-set-non-mtp-post-cooldown-stash-fn! (jacobi-device-driver-planner drv) fn-opt))

(def (jacobi-ro-gdn-linear-ple-admissible?
       (has-rec? : :boolean) (eff-n : :fixnum)
       (has-ple? : :boolean) (is-tree? : :boolean)) => :boolean
  (and has-rec?
       (fx> eff-n 1)
       (if has-ple?
         (and (fx<= eff-n 8) (not is-tree?))
         (fx<= eff-n 16))))

(def (jacobi-mtp-roi-admit-policy?
       (b1-cal? : :boolean) (mtp-aligned? : :boolean) (skip-rem : :fixnum)
       (recal-pending? : :boolean := #f)) => :boolean
  (and (not recal-pending?) (or b1-cal? mtp-aligned?) (fx= skip-rem 0)))

(def (jacobi-device-mtp-roi-admit? (drv : jacobi-device-driver) (mtp-aligned? : :boolean := #f)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (and (not d.b1-recal-pending?)
         (speculative-roi-gate-admit? d.mtp-roi-gate (or d.b1-cal? mtp-aligned?)))))

(def (jacobi-device-mtp-observe! (drv : jacobi-device-driver) (n-acc : :fixnum)
                                 (verify-us : :flonum) (cold-tape? : :boolean)
                                 (draft-us : :flonum := 0.0)
                                 (proposed-width : :fixnum := 4)
                                 (transient-miss-burst? : :boolean := #f)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-observe!
      d.mtp-roi-gate #t n-acc draft-us verify-us 0.0 d.base-b1-us cold-tape? d.b1-cal? proposed-width transient-miss-burst?)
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
        ;; Always record scale-invariant direct per-width wave latencies (us) & empirical yields (milli-tok),
        ;; rejecting cold-fill / OS-contention spikes (`> 180 ms`) via `OAL-4` so `mtp_w2_us` never inverts.
        (when (not cold-tape?)
          (let* ((d-us    (flmax 0.0 draft-us))
                 (v-us    (flmax 0.0 verify-us))
                 (w-us    (flmax 1.0 (flmin 2000000.0 (fl+ d-us v-us))))
                 (acc-m   (fl* 1000.0 (exact->inexact n-acc))))
            (when (fl<= w-us 180000.0)
              (cond
                ((fx= dr 1)
                 (set! d.mtp-w2-us-ewma
                   (if (fl<= d.mtp-w2-us-ewma 0.0) w-us
                     (fl+ (fl* 0.75 d.mtp-w2-us-ewma) (fl* 0.25 w-us))))
                 (set! d.mtp-e2-m-ewma
                   (if (fl<= d.mtp-e2-m-ewma 0.0) acc-m
                     (fl+ (fl* 0.75 d.mtp-e2-m-ewma) (fl* 0.25 acc-m)))))
                ((fx= dr 2)
                 (set! d.mtp-w3-us-ewma
                   (if (fl<= d.mtp-w3-us-ewma 0.0) w-us
                     (fl+ (fl* 0.75 d.mtp-w3-us-ewma) (fl* 0.25 w-us))))
                 (set! d.mtp-e3-m-ewma
                   (if (fl<= d.mtp-e3-m-ewma 0.0) acc-m
                     (fl+ (fl* 0.75 d.mtp-e3-m-ewma) (fl* 0.25 acc-m)))))
                (else
                 (set! d.mtp-w4-us-ewma
                   (if (fl<= d.mtp-w4-us-ewma 0.0) w-us
                     (fl+ (fl* 0.75 d.mtp-w4-us-ewma) (fl* 0.25 w-us))))
                 (set! d.mtp-e4-m-ewma
                   (if (fl<= d.mtp-e4-m-ewma 0.0) acc-m
                     (fl+ (fl* 0.75 d.mtp-e4-m-ewma) (fl* 0.25 acc-m))))))
              (when (and (not d.b1-cal?) (fl> d.mtp-w2-us-ewma 0.0) (fl> d.mtp-w3-us-ewma 0.0))
                (set! d.mtp-marg-num-ewma (flmax 0.0 (fl- d.mtp-w3-us-ewma d.mtp-w2-us-ewma)))
                (set! d.mtp-entry-num-ewma d.mtp-w2-us-ewma)))))
        (when (and (not cold-tape?) d.b1-cal? (fl> d.base-b1-us 1.0))
          (let* ((dr-fl     (exact->inexact dr))
                 (d-us      (flmax 0.0 draft-us))
                 (v-us      (flmax 0.0 verify-us))
                 (wave-us   (fl+ d-us v-us))
                 (marg-us   (flmax 0.0 (fl/ (fl- wave-us d.base-b1-us) dr-fl)))
                 (clamped   (flmin marg-us (fl* 2.0 d.base-b1-us)))
                 ;; Exact latency-conserving affine decomposition (`entry + dr * marg == draft + ver-extra`):
                 ;; separates fixed `B > 1` entry overhead from marginal per-draft cost inside the `M = 4` tile quantum.
                 (ver-extra (flmax 0.0 (fl- v-us d.base-b1-us)))
                 (entry-us  (flmin (fl* 2.0 d.base-b1-us) (fl* (fl/ 2.0 3.0) ver-extra)))
                 (aff-m-us  (flmin (fl* 2.0 d.base-b1-us)
                              (fl+ (fl/ d-us dr-fl) (fl/ ver-extra (fl* 3.0 dr-fl))))))
            (if (fl<= d.mtp-delta-den-ewma 0.0)
              (begin
                (set! d.mtp-delta-num-ewma clamped)
                (set! d.mtp-delta-den-ewma d.base-b1-us)
                (set! d.mtp-entry-num-ewma entry-us)
                (set! d.mtp-marg-num-ewma aff-m-us))
              (begin
                (set! d.mtp-delta-num-ewma (fl+ (fl* 0.75 d.mtp-delta-num-ewma) (fl* 0.25 clamped)))
                (set! d.mtp-delta-den-ewma (fl+ (fl* 0.75 d.mtp-delta-den-ewma) (fl* 0.25 d.base-b1-us)))
                (set! d.mtp-entry-num-ewma (fl+ (fl* 0.75 d.mtp-entry-num-ewma) (fl* 0.25 entry-us)))
                (set! d.mtp-marg-num-ewma  (fl+ (fl* 0.75 d.mtp-marg-num-ewma)  (fl* 0.25 aff-m-us)))))
            ;; `SMH-8b`: Record exact empirical per-width cost ratio (`10000 * wave-us / base-b1-us`)
            ;; separately for `B = 2` (`dr = 1`) and `B = 3` (`dr = 2`, normalized if `dr > 2`).
            (let ((c-bp (flmax 10001.0 (flmin 40000.0 (fl* 10000.0 (fl/ wave-us d.base-b1-us))))))
              (if (fx= dr 1)
                (set! d.mtp-b2-cost-bp-ewma
                  (if (fl<= d.mtp-b2-cost-bp-ewma 0.0) c-bp
                    (fl+ (fl* 0.75 d.mtp-b2-cost-bp-ewma) (fl* 0.25 c-bp))))
                (let* ((norm-c3 (if (fx= dr 2) c-bp
                                  (flmax 10001.0
                                    (fl+ 10000.0 (fl* (fl- c-bp 10000.0) (fl/ 2.0 dr-fl)))))))
                  (set! d.mtp-b3-cost-bp-ewma
                    (if (not d.mtp-b3-obs?) norm-c3
                      (fl+ (fl* 0.75 d.mtp-b3-cost-bp-ewma) (fl* 0.25 norm-c3))))
                  (set! d.mtp-b3-obs? #t)))))))))
  (void))

(def (jacobi-device-mtp-adaptive-width
       (drv : jacobi-device-driver)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum := 3)
       (split-ind-batch-ready? : :boolean := #f)) => :fixnum
  (using (d drv :- jacobi-device-driver)
    (if (fl<= d.mtp-tested-ewma 0.5)
      (shannon-mtp-initial-seed-width hw-cap max-rollout split-ind-batch-ready?)
      (let* ((p-bp     (fxmax 0 (fxmin 10000 (inexact->exact (round (fl* 10000.0 (fl/ d.mtp-passed-ewma d.mtp-tested-ewma)))))))
             (w-opt    (cond
                         ((and split-ind-batch-ready? (fl> d.mtp-w2-us-ewma 0.0))
                          (let ((e2 (if (fl> d.mtp-e2-m-ewma 0.0) (fxmax 1 (inexact->exact (round d.mtp-e2-m-ewma))) 0))
                                (e3 (if (fl> d.mtp-e3-m-ewma 0.0) (fxmax 1 (inexact->exact (round d.mtp-e3-m-ewma))) 0))
                                (e4 (if (fl> d.mtp-e4-m-ewma 0.0) (fxmax 1 (inexact->exact (round d.mtp-e4-m-ewma))) 0))
                                (t2 (fxmax 1 (inexact->exact (round d.mtp-w2-us-ewma))))
                                (t3 (if (fl> d.mtp-w3-us-ewma 0.0) (fxmax 1 (inexact->exact (round d.mtp-w3-us-ewma))) 0))
                                (t4 (if (fl> d.mtp-w4-us-ewma 0.0) (fxmax 1 (inexact->exact (round d.mtp-w4-us-ewma))) 0)))
                            (shannon-mtp-adaptive-verify-width-direct-us
                              p-bp e2 e3 e4 t2 t3 t4 hw-cap max-rollout)))
                         (split-ind-batch-ready?
                          (let ((c2-bp (if (fl> d.mtp-b2-cost-bp-ewma 0.0)
                                         (fxmax 10001 (fxmin 40000 (inexact->exact (round d.mtp-b2-cost-bp-ewma))))
                                         13500))
                                (c3-bp (if d.mtp-b3-obs?
                                         (fxmax 10001 (fxmin 40000 (inexact->exact (round d.mtp-b3-cost-bp-ewma))))
                                         18500)))
                            (shannon-mtp-adaptive-verify-width-piecewise
                              p-bp c2-bp c3-bp hw-cap max-rollout d.mtp-b3-obs?)))
                         (else
                          (let ((delta-bp (if (fl> d.mtp-delta-den-ewma 1.0)
                                            (fxmax 500 (fxmin 10000 (inexact->exact (round (fl* 10000.0 (fl/ d.mtp-delta-num-ewma d.mtp-delta-den-ewma))))))
                                            2800)))
                            (shannon-mtp-adaptive-verify-width p-bp delta-bp hw-cap max-rollout))))))
        (fxmin (fxmax 1 hw-cap) (fxmax (fxmin 2 hw-cap) w-opt))))))

(def +jacobi-save-snap-on-commit+ (make-concurrent-table 16 eq? eq?-hash))

(def (jacobi-device-set-save-snap-on-commit! (drv : jacobi-device-driver) (on? : :boolean)) => :void
  (if on?
    (concurrent-table-set! +jacobi-save-snap-on-commit+ drv #t)
    (concurrent-table-delete! +jacobi-save-snap-on-commit+ drv))
  (void))

(def (jacobi-device-save-snap-on-commit? (drv : jacobi-device-driver)) => :boolean
  (and (concurrent-table-ref +jacobi-save-snap-on-commit+ drv #f) #t))

(def (jacobi-device-mtp-in-cooldown? (drv : jacobi-device-driver)) => :boolean
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-in-cooldown? d.mtp-roi-gate)))

(def (jacobi-device-mtp-sync-overram-infeasible! (drv : jacobi-device-driver) (backoff-waves : :fixnum)) => :void
  (using (d drv :- jacobi-device-driver)
    (speculative-roi-gate-sync-overram-infeasible! d.mtp-roi-gate backoff-waves))
  (void))

;; Continuous Bounded Logit-Space Repetition Damping:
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
