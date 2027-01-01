;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Step Execution Phase Helpers for `EpistemicWaveDriver.` (`pb-session-step!`):
;;;   1. `pb-step-exec-r1-forced!`       — Regime 1 hard-certified R1 forced stride
;;;                                        (optional fused suffix-tree tail & shortlist);
;;;   2. `pb-step-exec-r1-shortlist!`    — Regime 1b GPU-native hard closed-set shortlist;
;;;   3. `pb-step-propose-dflash-wave!`  — DFlash multi-drafter disjoint grafting &
;;;                                        streaming-AST spine-tip extension;
;;;   4. `pb-step-propose-mtp-wave!`     — Neural MTP + zero-GPU aux wave unification.

(import (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-mtp-rollout-cap)
        :tao3k/kontinuum/std/contracts/objects
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (only-in :tao3k/kontinuum/std/decoding/funcs apply-feature-law)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
                 pre-wired-expert-slab-driver-split-ind-batch-ready?
                 pre-wired-expert-slab-driver-live-entropy-mbits
                 pre-wired-expert-slab-driver-res-mass-floor-q16
                 pre-wired-expert-slab-driver-pool
                 pre-wired-expert-slab-driver-staging)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-state-n-experts)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging? pre-wired-transient-staging-lumi-slab
                 pre-wired-transient-layer-live-hot)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab-surge-live-at)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "../../eagle-tree-draft-engine.ss"
        "../../dflash-block-drafter.ss"
        "../../speculative-roi-gate.ss"
        "../structural-grammar/types.ss"
        "../structural-grammar/engine.ss"
        "../structural-grammar/streaming-ast-drafter.ss"
        (only-in "../structural-grammar/core-ir.ss" soft-shadow-bypass-dflash-admissible?)
        "types.ss"
        "engine.ss"
        "device-driver.ss"
        "collapse-frontier-cache.ss"
        "suffix-tree-drafter.ss"
        "./tree-grammar-session.ss")

(export
  pb-step-exec-r1-forced!
  pb-step-exec-r1-shortlist!
  pb-step-propose-dflash-wave!
  pb-step-propose-mtp-wave!)

(declare (block) (standard-bindings) (extended-bindings))

;; Regime 1: Hard-Certified Zero-DRAM `R1` Forced Stride (optionally fused
;; with a speculative suffix-tree tail in ONE GPU wave, or coalesced CPU span).
(def (pb-step-exec-r1-forced! (s : epistemic-wave-session)
                              d prog tenc
                              (cur-tok : :fixnum)
                              (out-accepted : :s32vector)
                              (r1-k : :fixnum)
                              (room : :fixnum)
                              (wave-cap : :fixnum)
                              (has-r? : :boolean)
                              ring (tlen : :fixnum)
                              (t0 : :flonum))
  (using (s :- epistemic-wave-session)
    (pb-session-flush! s)
    (let-values (((fn spec-n br-n)
                  (if (and (fx< r1-k room) (fx< (fx+ 1 r1-k) wave-cap))
                    (build-fused-r1-suffix-tree!
                      s.suffix-drv ring tlen cur-tok s.r1-probe-buf r1-k
                      s.v-toks-buf s.v-pars-buf wave-cap has-r?)
                    (values 0 0 0))))
      (if (fx> spec-n 0)
        ;; Fused single-wave `R1` forced prefix + speculative suffix tree.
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
        ;; Coalesce all consecutive R1 forced segments in pure CPU before ONE GPU sync.
        (begin
          (s32vector-set! s.r1-sync-buf 0 cur-tok)
          (let* ((tot-k
                   (let lp-r1 ((acc-k 0) (seg-k r1-k))
                     (do ((i 0 (fx+ i 1))) ((fx>= i seg-k))
                       (let ((ft (s32vector-ref s.r1-probe-buf i)))
                         (s32vector-set! s.r1-sync-buf (fx+ acc-k (fx+ i 1)) ft)
                         (s32vector-set! out-accepted (fx+ acc-k i) ft)
                         (when s.grammar-opt (StructuralGrammarOracleIface-advance-token! s.grammar-opt ft))))
                     (let* ((nk      (fx+ acc-k seg-k))
                            (remk    (fxmin (fx- 63 nk) (fx- room nk)))
                            (last-ft (s32vector-ref s.r1-probe-buf (fx- seg-k 1)))
                            (k2      (if (and s.grammar-opt (fx> remk 0))
                                       (fxmax 0 (fxmin remk
                                                       (:- (StructuralGrammarOracleIface-probe-forced-span!
                                                             s.grammar-opt last-ft s.r1-probe-buf remk)
                                                           :fixnum)))
                                       0)))
                       (if (fx> k2 0) (lp-r1 nk k2) nk))))
                 (acc-done?  (and s.grammar-raw-opt (lr-structural-oracle-accepted? s.grammar-raw-opt)))
                 (want-lm?   (and (fx< tot-k room) (not acc-done?)))
                 (sync-n     (if want-lm? (fx+ tot-k 1) tot-k))
                 (lazy-done? (and (not want-lm?) acc-done?))
                 (n-cl       (if (and want-lm? s.grammar-raw-opt (fx>= s.r1-mask-buf-id 0))
                               (lr-structural-oracle-probe-strict-closed-set! s.grammar-raw-opt s.r1-closed-s32 64)
                               0))
                 (nt         (cond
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
                  (if lazy-done?
                    (eagle-engine-invalidate-taps! s.eagle-opt)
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
                                     (else 'r1-forced)))))))))))

;; Regime 1b: GPU-Native Hard Closed-Set `R1` Shortlist (`|O(C)| > 1`).
(def (pb-step-exec-r1-shortlist! (s : epistemic-wave-session)
                                 d prog tenc
                                 (cur-tok : :fixnum)
                                 (out-accepted : :s32vector)
                                 (n-cl-direct : :fixnum)
                                 (t0 : :flonum))
  (using (s :- epistemic-wave-session)
    (pb-session-flush! s)
    (%pb-upload-r1-shortlist! s prog n-cl-direct)
    (let ((p-r1 (jacobi-device-driver-planner d)))
      (sync-or-stash-mtp-b1-pre! p-r1 d (and (jacobi-lookahead-planner-sub-ms-slot-opt p-r1) #t) cur-tok))
    (let* ((seed s.step-seed)
           (rc   (dynamic-wind
                   (lambda () (graph-tape-set-shortlist! tenc s.r1-mask-buf-id n-cl-direct))
                   (lambda () (gpu-prog-run-step! prog tenc cur-tok 0.0 seed s.meta4 #f))
                   (lambda () (graph-tape-clear-shortlist! tenc)))))
      (set! s.step-seed (fx+ seed 1))
      (if (or (not (fx= rc 0)) (fx> (u32vector-ref s.meta4 1) 0))
        (values 0 1 'r1-shortlist-error)
        (let ((nt   (u32vector-ref s.meta4 0))
              (w-us (flmax 1.0 (fl- (%now-us) t0))))
          (s32vector-set! out-accepted 0 nt)
          (when s.eagle-opt (eagle-engine-set-win-slot! s.eagle-opt 0))
          (when s.dflash-opt (dflash-engine-commit-wave! s.dflash-opt 1 '#s32(0) nt))
          (%pb-record-emitted! s cur-tok out-accepted 1)
          (jacobi-device-observe-external-tokens! d cur-tok out-accepted 1 w-us)
          (set! s.r1-closed-masked-steps (fx+ s.r1-closed-masked-steps 1))
          (set! s.total-waves (fx+ s.total-waves 1))
          (set! s.total-tokens (fx+ s.total-tokens 1))
          (values 1 0 'r1-closed-shortlist))))))

;; DFlash multi-drafter disjoint grafting, soft-grammar/streaming-AST preemption,
;; fallback arbitration, and spine-tip extension (`0-ULP` GPU verified).
(def (pb-step-propose-dflash-wave! (s : epistemic-wave-session)
                                   prog (cur-tok : :fixnum) (room : :fixnum)
                                   (has-m? : :boolean) dec-cfg
                                   (df-on? : :boolean) (df-pf-hit? : :boolean) (df-cd? : :boolean)
                                   (df-vcap : :fixnum) (df-hw : :fixnum) (df-smin : :fixnum)
                                   (df-br? : :boolean) (df-em : :fixnum)
                                   ec-aux (ec-n : :fixnum) (ec-br : :fixnum)
                                   fed-aux fed-win (fed-n : :fixnum) (fed-br : :fixnum)
                                   pf-branches)
  (using (s :- epistemic-wave-session)
    (let* ((aux-ok?    (or (not has-m?) (%pb-sx-roi-admit? s)))
           (raw-df-cap (fxmin (fxmin df-vcap df-hw) room))
           (tau8-m     (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 8) 1000.0))))
           (tau16-m    (inexact->exact (round (fl* (dflash-engine-tau-for-width s.dflash-opt 16) 1000.0))))
           (base-el-m  (fxmax 1500 (inexact->exact (round (fl* (flmax 1.5 (dflash-block-engine-last-el s.dflash-opt)) 1000.0)))))
           (tail-gain  (dec.dflash-horizon-tail-gain-milli df-em))
           (cliff-cap  (if dec-cfg
                         (:- (apply-feature-law dec.DflashDecodingProto.
                                                'tile-cliff-verify-cap
                                                dec-cfg raw-df-cap base-el-m tail-gain tau8-m tau16-m)
                             :fixnum)
                         (dec.tile-cliff-verify-cap raw-df-cap base-el-m tail-gain tau8-m tau16-m)))
           (df-ir?     (or (not has-m?)
                           (let ((pd (and prog (pre-wired-expert-slab-driver-for-prog prog))))
                             (and (pre-wired-expert-slab-driver? pd)
                                  (or (pre-wired-expert-slab-driver-inram-strided? pd)
                                      (pre-wired-expert-slab-driver-surge-dflash-fastpath? pd))))))
           (sw-rdy?    (and df-ir?
                            (or (not has-m?)
                                (let ((pd (and prog (pre-wired-expert-slab-driver-for-prog prog))))
                                  (and (pre-wired-expert-slab-driver? pd)
                                       (pre-wired-expert-slab-driver-inram-strided? pd)
                                       (fx< (pre-wired-expert-slab-driver-res-mass-floor-q16 pd) 65536))))))
           (df-cap     (dflash-decoupled-verify-cap
                         df-ir?
                         (dflash-block-engine-block-size s.dflash-opt)
                         raw-df-cap cliff-cap))
           (sw-cap     (if sw-rdy?
                         (fxmin (s32vector-length s.v-toks-buf) (fxmin 32 room))
                         df-cap))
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
               (let-values (((dn dbr del) (dflash-engine-propose-tree! s.dflash-opt cur-tok s.v-toks-buf s.v-pars-buf df-cap df-br? #f sw-cap)))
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
                     (let* ((aux-extra
                              (let alp ((bs aux-branches) (acc 0))
                                (if (null? bs) acc
                                  (alp (cdr bs) (fx+ acc (fxmax 0 (fx- (collapse-aux-branch-len (car bs)) 1)))))))
                            (graft-cap
                              (if (and (pair? aux-branches) sw-rdy? (fx> aux-extra 0))
                                (fxmax df-cap
                                       (fxmin (s32vector-length s.v-toks-buf)
                                              (ewm.superwave-hybrid-tree-cap #t #t en0 aux-extra room)))
                                df-cap)))
                       (if (and (pair? aux-branches) (fx< en0 graft-cap))
                         (let-values (((hn hbr _gn)
                                       (collapse-frontier-graft-multi-aux!
                                         s.frontier-cache s.v-toks-buf s.v-pars-buf
                                         en0 dbr aux-branches graft-cap)))
                           (values hn hbr 0 'dflash))
                         (values en0 dbr 0 'dflash))))))))))))))

;; Neural MTP + Zero-GPU `StreamingAst`/`Episode`/`Suffix`/`Frontier` unification.
(def (pb-step-propose-mtp-wave! (s : epistemic-wave-session)
                                d prog slot (cur-tok : :fixnum) (room : :fixnum)
                                (has-r? : :boolean) (has-m? : :boolean)
                                ring (tlen : :fixnum)
                                ec-aux fed-aux pf-branches)
  (using (s :- epistemic-wave-session)
    (let* ((pdrv-m     (and prog (pre-wired-expert-slab-driver-for-prog prog)))
           (over-m?    (and (pre-wired-expert-slab-driver? pdrv-m)
                            (not (pre-wired-expert-slab-driver-inram-strided? pdrv-m))))
           (spl-m?     (and (pre-wired-expert-slab-driver? pdrv-m)
                            (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv-m)))
           (hw-zb-cap  (if has-r? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+))
           (verify-cap (.call RateDistortionContractMixin. wavefront-verify-width-cap
                              has-r? spl-m? (not over-m?) room hw-zb-cap))
           (soft-gk    (if (and s.grammar-opt (not s.grammar-hard-r1?) (fx> verify-cap 3))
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
           (ast-aux    (if (and s.streaming-ast-opt (fx> verify-cap 2))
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
           (values gn 0 gn 'other 0.0 #f)))
        ((and ast-aux (fx>= (collapse-aux-branch-len ast-aux) 5))
         (let ((an (fxmin verify-cap (collapse-aux-branch-len ast-aux))))
           (do ((i 0 (fx+ i 1))) ((fx>= i an))
             (s32vector-set! s.v-toks-buf i (s32vector-ref (collapse-aux-branch-toks ast-aux) i))
             (s32vector-set! s.v-pars-buf i (s32vector-ref (collapse-aux-branch-pars ast-aux) i)))
           (values an 0 an 'other 0.0 #f)))
        (else
         (let* ((tm-d0    (%now-us))
                (draft-hw (if (and has-m? has-r? over-m? spl-m?)
                            (fxmin 4 verify-cap)
                            (mtp-overram-verify-cap has-m? has-r? over-m? verify-cap)))
                (h-live   (if (pre-wired-expert-slab-driver? pdrv-m)
                            (pre-wired-expert-slab-driver-live-entropy-mbits pdrv-m) -1))
                (raw-fl-m (if (pre-wired-expert-slab-driver? pdrv-m)
                            (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv-m) 39322))
                (cfg-roll (fxmax 2 (active-headroom-mtp-rollout-cap)))
                (eff-roll (overram-split-ind-effective-rollout-cap has-m? has-r? over-m? spl-m? cfg-roll))
                (raw-roll (cond ((not (and has-m? over-m?)) (fxmax 3 cfg-roll))
                                ((and spl-m? (fx< h-live 0)) (fxmin eff-roll 2))
                                (else (:- (.call RateDistortionContractMixin. mtp-rollout-cap
                                                 raw-fl-m (fx>= h-live 0) h-live eff-roll) :fixnum))))
                (pool-m   (and (pre-wired-expert-slab-driver? pdrv-m)
                               (pre-wired-expert-slab-driver-pool pdrv-m)))
                (n-exp-m  (if (pre-wired-pool-state? pool-m)
                            (pre-wired-pool-state-n-experts (:- pool-m pre-wired-pool-state))
                            0))
                (stg-m    (and (pre-wired-expert-slab-driver? pdrv-m)
                               (pre-wired-expert-slab-driver-staging pdrv-m)))
                (hot0-m   (if (pre-wired-transient-staging? stg-m)
                            (pre-wired-transient-layer-live-hot stg-m 0)
                            0))
                (sg-liv-m (if (pre-wired-transient-staging? stg-m)
                            (lumi-nocache-slab-surge-live-at
                              (pre-wired-transient-staging-lumi-slab stg-m) 0)
                            0))
                (eff-l-m  (ewm.srm-effective-residency hot0-m sg-liv-m n-exp-m))
                (ent-roll (if (and has-m? has-r?)
                            (ewm.esd-surge-mtp-rollout-cap
                              over-m? spl-m? eff-roll raw-roll sg-liv-m eff-l-m n-exp-m)
                            (overram-split-ind-mtp-active-rollout-floor
                              has-m? has-r? over-m? spl-m? eff-roll raw-roll)))
                (mcap     (jacobi-device-mtp-adaptive-width d draft-hw ent-roll spl-m?))
                (want-n   (fxmax 0 (fxmin 4 (fx- mcap 1))))
                (s-tmp    (if (fx> want-n 0) (make-s32vector want-n 0) '#s32()))
                (sn       (if (fx> want-n 0)
                            (fxmax 0 (fxmin want-n (:- (SubMsDraftSlotIface-propose-lookahead! slot cur-tok s-tmp want-n) :fixnum)))
                            0))
                (draft-us (flmax 0.0 (fl- (%now-us) tm-d0))))
           (if (not (eq? (mtp-effective-draft-source sn (fx+ 1 sn)) 'mtp))
             (values 1 0 0 'none draft-us #f)
             (let ((vn (fx+ 1 sn)))
               (s32vector-set! s.v-toks-buf 0 cur-tok)
               (s32vector-set! s.v-pars-buf 0 -1)
               (do ((i 0 (fx+ i 1))) ((fx>= i sn))
                 (s32vector-set! s.v-toks-buf (fx+ i 1) (s32vector-ref s-tmp i))
                 (s32vector-set! s.v-pars-buf (fx+ i 1) i))
               (let* ((en0
                        (if (and s.streaming-ast-opt (fx>= vn 2) (fx< vn verify-cap))
                          (let-values (((tip-i tip-prev tip-tok) (dflash-find-primary-spine-tip s.v-toks-buf s.v-pars-buf vn)))
                            (if (fx>= tip-i 1)
                              (let-values (((etv elen _eml _inc?) (streaming-ast-drafter-propose-from-pair! s.streaming-ast-opt tip-prev tip-tok (fx- verify-cap vn))))
                                (let ((add-n (if (s32vector? etv) (.call RateDistortionContractMixin. wavefront-spine-tail-extend-count vn elen verify-cap) 0)))
                                  (when (fx> add-n 0)
                                    (let lp-ext ((i 0) (par tip-i))
                                      (when (fx< i add-n)
                                        (let ((dst (fx+ vn i)))
                                          (s32vector-set! s.v-toks-buf dst (s32vector-ref etv i))
                                          (s32vector-set! s.v-pars-buf dst par)
                                          (lp-ext (fx+ i 1) dst)))))
                                  (fx+ vn add-n)))
                              vn))
                          vn))
                      (en1 (if (and (fx>= en0 2) (fx< en0 verify-cap) (pair? mtp-aux-branches))
                             (collapse-extend-linear-spine-from-aux! s.frontier-cache s.v-toks-buf s.v-pars-buf en0 mtp-aux-branches (fxmin 6 verify-cap) (if (and over-m? has-m?) 4 0))
                             en0))
                      (en2 (if (and (fx>= en1 2) (fx< en1 (fxmin 6 verify-cap)))
                             (suffix-drafter-extend-linear-tip! s.suffix-drv ring tlen s.v-toks-buf s.v-pars-buf en1 6 verify-cap 3)
                             en1)))
                 (if (and (overram-linear-mtp-aux-graft-admissible? over-m? has-r? has-m?)
                          (pair? mtp-aux-branches)
                          (fx> (.call RateDistortionContractMixin. wavefront-aux-graft-budget en2 verify-cap) 0))
                   (let-values (((hn hbr _gn) (collapse-frontier-graft-multi-aux! s.frontier-cache s.v-toks-buf s.v-pars-buf en2 0 mtp-aux-branches verify-cap)))
                     (values hn hbr 0 'mtp draft-us #t))
                   (values en2 0 0 'mtp draft-us #t)))))))))))
