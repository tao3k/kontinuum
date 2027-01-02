;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` DFlash Top-2 Probability-Ranked Multi-Branch
;;; Tree Builder, Fréchet-Coupled Survival, Decoupled Calibration, Hardware-
;;; Quantum Dark-Slot Filling, Hybrid Aux Grafting, & Spine-Tip Extension
;;; (`std/decoding/features/dflash/tree-builder.ss`).
;;;
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO `runtime/`, ZERO `kernel/`,
;;; ZERO `models/`, ZERO `server/`, ZERO C/FFI, ZERO GPU buffer handles.

(import (prefix-in "../../objects.ss" dec.)
        "./tree-calibration.ss")

(export
  rejected-draft-commits-buffer?
  pre-draft-entropy-admissible?
  adaptive-pre-draft-gate-mbits
  adaptive-pre-draft-admissible?
  dual-regime-warm-prime-complete?
  next-emp-p-ewma
  right-censored-emp-p
  marginal-obs-ms
  veto-next-emp-p
  canary-cooldown-cap
  entropy-drop-wakeup?
  linear-cal-el
  width-admissible?
  sunk-cost-width-admissible?
  single-authority-admissible?
  calibrated-diffusion-el
  telescoping-calibrated-el
  update-diffusion-cal-q16
  update-right-censored-cal-q16
  cert-stratified-tau-select
  cert-stratified-tau-update!
  cert-stratified-tau-update
  monotone-tau-triple
  monotone-tau-quad
  adaptive-max-forks
  adaptive-fork-prob-floor
  moe-aware-max-forks
  moe-aware-fork-prob-floor
  quantum-ceiling
  exact-tile-quantum-ceiling
  adaptive-quantum-ratio-bps
  adaptive-quantum-ratio-bps-v2
  quantum-fill-width
  tier-aware-quantum-fill-width
  select-entropy-gated-span
  +frechet-cal-q16-max+
  +cal-b2-q16-init+
  +cal-b2-q16-max+
  effective-cal-q16-cap
  width-aware-cal-q16-cap
  decoupled-cal-select
  update-decoupled-b2-cal-q16
  update-decoupled-frechet-cal-q16
  frechet-coupled-step
  conditional-diffusion-step
  flat-tile-sunk-cost-fill-width
  (struct-out tree-scratch)
  create-tree-scratch
  tree-scratch-admissible?
  build-entropy-tree!
  hybrid-tree-target-cap
  graft-aux-branch!
  find-primary-spine-tip
  extend-spine-with-aux!)


;; Reusable zero-allocation session scratch for `build-entropy-tree!`.
(defstruct tree-scratch
  ((lim-cap   : :fixnum)
   (bd-cap    : :fixnum)
   (cand-toks : :s32vector)
   (cand-pars : :s32vector)
   (pi-sp     : :f64vector)
   (sp-idx    : :s32vector)
   (sp-used   : :u8vector)
   (fk-used   : :u8vector)
   (node-el   : :f64vector)
   (node-br   : :s32vector)
   (last-core-n  : :fixnum)
   (last-core-br : :fixnum)
   (last-core-el : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding/features/dflash#tree-scratch)

(def (create-tree-scratch (lim-cap : :fixnum := 32) (bd-cap : :fixnum := 32)) => tree-scratch
  (let ((lc (fxmax 2 lim-cap))
        (bc (fxmax 2 bd-cap)))
    (make-tree-scratch
      lc bc
      (make-s32vector lc 0)
      (make-s32vector lc -1)
      (make-f64vector bc 1.0)
      (make-s32vector bc -1)
      (make-u8vector bc 0)
      (make-u8vector bc 0)
      (make-f64vector lc 1.0)
      (make-s32vector lc 0)
      1 0 1.0)))

(def (tree-scratch-admissible? (sc-opt : :t) (req-lim : :fixnum) (req-bd : :fixnum)) => :boolean
  (and (tree-scratch? sc-opt)
       (fx> req-lim 0)
       (fx> req-bd 0)
       (fx>= (tree-scratch-lim-cap sc-opt) req-lim)
       (fx>= (tree-scratch-bd-cap sc-opt) req-bd)))

;; Optimal Top-2 Probability-Ranked Multi-Branch Tree Builder.
(def (build-entropy-tree! (anchor-tok : :fixnum)
                          (host-toks : :u32vector)
                          (host-meta : :f32vector)
                          (bd : :fixnum)
                          (out-toks : :s32vector)
                          (out-pars : :s32vector)
                          (cap : :fixnum)
                          (obs-ms : :flonum)
                          (t1-ms : :flonum)
                          (tau-fn : :procedure)
                          (allow-branch? : :boolean := #t)
                          (force-unthrottled? : :boolean := #f)
                          (eps : :flonum := 0.03)
                          (max-obs-frac : :flonum := 0.25)
                          (cal-scale : :flonum := 1.0)
                          (diff-cal-q16 : :fixnum := 65536)
                          (cold-budget-fn #f)
                          (sunk-cost-post-diff? : :boolean := #t)
                          (scratch-opt #f)
                          (emp-p : :flonum := 0.0)
                          (diff-cal-b2-q16 : :fixnum := -1)
                          (is-moe? : :boolean := #f)
                          (resident-zero-miss? : :boolean := #f))
  (let* ((lim   (fxmax 1 (fxmin cap (fxmin (s32vector-length out-toks)
                                           (s32vector-length out-pars)))))
         (t1    (flmax 0.5 t1-ms))
         (c-obs (fl/ (flmax 0.0 obs-ms) t1))
         (eff-b2-cal (if (fx>= diff-cal-b2-q16 +cal-q16-min+)
                       diff-cal-b2-q16
                       diff-cal-q16)))
    (if (or (fx<= lim 1) (fx<= bd 1)
            (and (not force-unthrottled?) (not sunk-cost-post-diff?) (fl> c-obs max-obs-frac)))
      (values 1 0 1.0)
      (let* ((use-sc?   (tree-scratch-admissible? scratch-opt lim bd))
             (cand-toks (if use-sc? (tree-scratch-cand-toks scratch-opt) (make-s32vector lim 0)))
             (cand-pars (if use-sc? (tree-scratch-cand-pars scratch-opt) (make-s32vector lim -1)))
             (pi-sp     (if use-sc? (tree-scratch-pi-sp scratch-opt)     (make-f64vector bd 1.0)))
             (sp-idx    (if use-sc? (tree-scratch-sp-idx scratch-opt)    (make-s32vector bd -1)))
             (sp-used   (if use-sc? (tree-scratch-sp-used scratch-opt)   (make-u8vector bd 0)))
             (fk-used   (if use-sc? (tree-scratch-fk-used scratch-opt)   (make-u8vector bd 0)))
             (node-el   (if use-sc? (tree-scratch-node-el scratch-opt)   (make-f64vector lim 1.0)))
             (node-br   (if use-sc? (tree-scratch-node-br scratch-opt)   (make-s32vector lim 0))))
        (when use-sc?
          (set! (tree-scratch-last-core-n scratch-opt) 1)
          (set! (tree-scratch-last-core-br scratch-opt) 0)
          (set! (tree-scratch-last-core-el scratch-opt) 1.0)
          (do ((i 0 (fx+ i 1))) ((fx>= i lim))
            (s32vector-set! cand-toks i 0)
            (s32vector-set! cand-pars i -1)
            (f64vector-set! node-el i 1.0)
            (s32vector-set! node-br i 0))
          (do ((r 0 (fx+ r 1))) ((fx>= r bd))
            (f64vector-set! pi-sp r 1.0)
            (s32vector-set! sp-idx r -1)
            (u8vector-set! sp-used r 0)
            (u8vector-set! fk-used r 0)))
        (s32vector-set! cand-toks 0 anchor-tok)
        (s32vector-set! cand-pars 0 -1)
        (s32vector-set! sp-idx 0 0)
        (u8vector-set! sp-used 0 1)
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (let* ((p0   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx* r 4)))))
                 (p1   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx+ (fx* r 4) 1)))))
                 (prev (f64vector-ref pi-sp (fx- r 1)))
                 (nxt  (if (fl> emp-p 0.0)
                         (if resident-zero-miss?
                           (conditional-diffusion-step prev p0 p1 emp-p r #t)
                           (frechet-coupled-step prev p0 emp-p))
                         (fl* prev p0))))
            (f64vector-set! pi-sp r nxt)))
        (let* ((p0-1-m    (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))) 1000.0))))
               (max-forks (moe-aware-max-forks p0-1-m allow-branch? is-moe?))
               (p1-floor  (moe-aware-fork-prob-floor p0-1-m allow-branch? is-moe?))
               (added 1) (cum-el 1.0) (br-acc 0))
          (let build ((step 1))
            (when (fx< added lim)
              (let ((best-prob -1.0) (best-kind 0) (best-r -1) (best-par -1) (best-tok -1))
                (do ((r 1 (fx+ r 1))) ((fx>= r bd))
                  (let ((pidx (s32vector-ref sp-idx (fx- r 1))))
                    (when (fx>= pidx 0)
                      (let ((t0 (u32vector-ref host-toks (fx* r 2)))
                            (t1k (u32vector-ref host-toks (fx+ (fx* r 2) 1)))
                            (p1 (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx+ (fx* r 4) 1))))))
                        (when (fx= (u8vector-ref sp-used r) 0)
                          (let ((pr (f64vector-ref pi-sp r)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 1)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t0))))
                        (when (and allow-branch? (fx< br-acc max-forks) (fx= (u8vector-ref fk-used r) 0)
                                   (not (fx= t1k t0)) (fl>= p1 p1-floor))
                          (let ((pr (fl* (f64vector-ref pi-sp (fx- r 1)) p1)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 2)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t1k))))))))
                (when (and (fx> best-kind 0) (fl> best-prob 0.0) (fx>= best-tok 0))
                  (let ((dup? (let dlp ((i (fx+ best-par 1)))
                                (cond ((fx>= i added) #f)
                                      ((and (fx= (s32vector-ref cand-pars i) best-par)
                                            (fx= (s32vector-ref cand-toks i) best-tok)) #t)
                                      (else (dlp (fx+ i 1)))))))
                    (if (or dup?
                            (and (procedure? cold-budget-fn)
                                 (not (cold-budget-fn best-r (fx= best-kind 2) best-prob))))
                      (if (fx= best-kind 1)
                        (u8vector-set! sp-used best-r 1)
                        (u8vector-set! fk-used best-r 1))
                      (begin
                        (s32vector-set! cand-toks added best-tok)
                        (s32vector-set! cand-pars added best-par)
                        (if (fx= best-kind 1)
                          (begin
                            (u8vector-set! sp-used best-r 1)
                            (s32vector-set! sp-idx best-r added))
                          (begin
                            (u8vector-set! fk-used best-r 1)
                            (set! br-acc (fx+ br-acc 1))))
                        (set! cum-el (fl+ cum-el best-prob))
                        (f64vector-set! node-el added cum-el)
                        (s32vector-set! node-br added br-acc)
                        (set! added (fx+ added 1))))
                    (build (fx+ step 1)))))))
          (let-values (((res-n res-br res-el)
                        (if force-unthrottled?
                          (values added (s32vector-ref node-br (fx- added 1))
                                  (f64vector-ref node-el (fx- added 1)))
                          (let* ((min-g   (if sunk-cost-post-diff?
                                            (fl/ (fl+ 1.0 eps) (fl+ 1.0 (flmax 0.0 c-obs)))
                                            (fl+ 1.0 eps)))
                                 (el2-lin (if (fx>= added 2)
                                            (linear-cal-el (f64vector-ref node-el 1) cal-scale)
                                            1.0)))
                            (let lp ((ks '(2 3 4 5 6 7 8 10 12 16))
                                     (best-k 1) (best-g min-g) (best-el 1.0) (best-br 0))
                              (if (null? ks)
                                (begin
                                  (when use-sc?
                                    (set! (tree-scratch-last-core-n scratch-opt) best-k)
                                    (set! (tree-scratch-last-core-br scratch-opt) best-br)
                                    (set! (tree-scratch-last-core-el scratch-opt) best-el))
                                  (let* ((m8-lim (fxmin added 8))
                                         (m8-k   (if (and (fx>= best-k 3) (fx< best-k m8-lim))
                                                   (let ((tb-m (inexact->exact (round (fl* (flmax 1.0 (:- (tau-fn best-k) :flonum)) 1000.0))))
                                                         (t8-m (inexact->exact (round (fl* (flmax 1.0 (:- (tau-fn m8-lim) :flonum)) 1000.0)))))
                                                     (dec.core-calibrated-m8-fill-width best-k added tb-m t8-m))
                                                   best-k)))
                                    (if (fx> m8-k best-k)
                                      (values m8-k (s32vector-ref node-br (fx- m8-k 1)) (f64vector-ref node-el (fx- m8-k 1)))
                                      (let ((q-ceil (quantum-ceiling best-k added)))
                                        (if (and (fx>= best-k 3) (fx> q-ceil best-k) (fx<= q-ceil added))
                                          (let* ((p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                                 (el-b   (telescoping-calibrated-el el2-lin (linear-cal-el best-el cal-scale) p1-m best-k emp-p eff-b2-cal diff-cal-q16))
                                                 (el-cr  (f64vector-ref node-el (fx- q-ceil 1)))
                                                 (el-c   (telescoping-calibrated-el el2-lin (linear-cal-el el-cr cal-scale) p1-m q-ceil emp-p eff-b2-cal diff-cal-q16))
                                                 (tau-b  (flmax 1.0 (:- (tau-fn best-k) :flonum)))
                                                 (tau-c  (flmax 1.0 (:- (tau-fn q-ceil) :flonum)))
                                                 (rbps   (adaptive-quantum-ratio-bps-v2 best-k q-ceil))
                                                 (fk     (quantum-fill-width
                                                           best-k added
                                                           (inexact->exact (round (fl* tau-b 1000.0)))
                                                           (inexact->exact (round (fl* tau-c 1000.0)))
                                                           (inexact->exact (round (fl* el-b 1000.0)))
                                                           (inexact->exact (round (fl* el-c 1000.0)))
                                                           (inexact->exact (round (fl* (flmax 0.0 c-obs) 1000.0)))
                                                           rbps)))
                                            (if (fx= fk q-ceil)
                                              (values q-ceil (s32vector-ref node-br (fx- q-ceil 1)) el-cr)
                                              (let ((eq-ceil (exact-tile-quantum-ceiling best-k added)))
                                                (if (and (fx> eq-ceil best-k) (fx< eq-ceil q-ceil) (fx<= eq-ceil added))
                                                  (let* ((el-er (f64vector-ref node-el (fx- eq-ceil 1)))
                                                         (el-e  (telescoping-calibrated-el el2-lin (linear-cal-el el-er cal-scale) p1-m eq-ceil emp-p eff-b2-cal diff-cal-q16))
                                                         (tau-e (flmax 1.0 (:- (tau-fn eq-ceil) :flonum))))
                                                    (if (and (fl<= tau-e (fl* tau-b 1.08))
                                                             (fl> (fl* el-e (fl+ tau-b (flmax 0.0 c-obs)))
                                                                  (fl* el-b (fl+ tau-e (flmax 0.0 c-obs)))))
                                                      (values eq-ceil (s32vector-ref node-br (fx- eq-ceil 1)) el-er)
                                                      (values best-k best-br best-el)))
                                                  (let* ((ft-w (if resident-zero-miss?
                                                                 (flat-tile-sunk-cost-fill-width
                                                                   #t best-k added
                                                                   (inexact->exact (round (fl* tau-b 1000.0)))
                                                                   (inexact->exact (round (fl* tau-c 1000.0)))
                                                                   (inexact->exact (round (fl* el-b 1000.0)))
                                                                   (inexact->exact (round (fl* el-c 1000.0)))
                                                                   (inexact->exact (round (fl* (flmax 0.0 c-obs) 1000.0))))
                                                                 best-k)))
                                                    (if (fx> ft-w best-k)
                                                      (values ft-w (s32vector-ref node-br (fx- ft-w 1)) (f64vector-ref node-el (fx- ft-w 1)))
                                                      (values best-k best-br best-el)))))))
                                          (values best-k best-br best-el))))))
                                (let ((k (:- (car ks) :fixnum)))
                                  (if (or (fx<= k 1) (fx> k added))
                                    (lp (cdr ks) best-k best-g best-el best-br)
                                    (let* ((el-raw (f64vector-ref node-el (fx- k 1)))
                                           (p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                           (el-lin (linear-cal-el el-raw cal-scale))
                                           (el-k   (telescoping-calibrated-el el2-lin el-lin p1-m k emp-p eff-b2-cal diff-cal-q16))
                                           (br-k   (s32vector-ref node-br (fx- k 1)))
                                           (tau-b  (flmax 1.0 (:- (tau-fn k) :flonum)))
                                           (gain   (fl/ el-k (fl+ tau-b c-obs)))
                                           (adm?   (if sunk-cost-post-diff?
                                                     (sunk-cost-width-admissible? el-k tau-b c-obs eps (flmax 1.50 max-obs-frac))
                                                     (width-admissible? el-k tau-b c-obs eps max-obs-frac))))
                                      (if (and adm? (fl> gain best-g))
                                        (lp (cdr ks) k gain el-raw br-k)
                                        (lp (cdr ks) best-k best-g best-el best-br)))))))))))
            (when (rejected-draft-commits-buffer? res-n)
              (do ((i 0 (fx+ i 1))) ((fx>= i res-n))
                (s32vector-set! out-toks i (s32vector-ref cand-toks i))
                (s32vector-set! out-pars i (s32vector-ref cand-pars i))))
            (values res-n res-br res-el)))))))

;; Zero-Cost Dark-Slot Hybrid Tree Target Cap.
(def (hybrid-tree-target-cap
       (df-n : :fixnum)
       (aux-draft-len : :fixnum)
       (cap : :fixnum)) => :fixnum
  (let ((c (fxmax 1 cap))
        (d (fxmax 1 df-n)))
    (cond
      ((or (fx<= aux-draft-len 0) (fx<= c 1)) (fxmin d c))
      ((fx<= d 1) (fxmin c (fx+ 1 aux-draft-len)))
      ((and (fx<= d 4) (fx>= aux-draft-len 3) (fx>= c 8)) (fxmin c 8))
      (else
       (let ((tile-ceil (cond ((fx= d 2) 2)
                              ((fx<= d 4) 4)
                              ((fx<= d 8) 8)
                              (else 16))))
         (fxmin c (fxmax d tile-ceil)))))))

;; Topological Zero-Cost Hybrid Tree Union (`T_out = T_df U C_aux`).
(def (graft-aux-branch!
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (df-n : :fixnum)
       (df-br : :fixnum)
       (aux-toks : :s32vector)
       (aux-pars : :s32vector)
       (aux-n : :fixnum)
       (cap : :fixnum))
  (let* ((buf-lim  (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))
         (eff-cap  (fxmin cap buf-lim))
         (aux-dlen (fxmax 0 (fx- aux-n 1)))
         (tgt-cap  (hybrid-tree-target-cap df-n aux-dlen eff-cap)))
    (if (or (fx<= aux-n 1) (fx<= df-n 0) (fx>= df-n tgt-cap))
      (values df-n df-br 0)
      (let* ((a-lim   (fxmin aux-n (fxmin (s32vector-length aux-toks) (s32vector-length aux-pars))))
             (idx-map (make-s32vector a-lim -1))
             (cur-n   df-n)
             (cur-br  df-br)
             (grafted 0))
        (s32vector-set! idx-map 0 0)
        (let lp ((i 1))
          (if (or (fx>= i a-lim) (fx>= cur-n tgt-cap))
            (values cur-n cur-br grafted)
            (let* ((ap  (s32vector-ref aux-pars i))
                   (mp  (if (and (fx>= ap 0) (fx< ap i)) (s32vector-ref idx-map ap) -1))
                   (tok (s32vector-ref aux-toks i)))
              (if (or (fx< mp 0) (fx>= mp cur-n) (fx< tok 0))
                (lp (fx+ i 1))
                (let ((existing (let find ((j (fx+ mp 1)))
                                  (cond ((fx>= j cur-n) -1)
                                        ((and (fx= (s32vector-ref out-pars j) mp)
                                              (fx= (s32vector-ref out-toks j) tok))
                                         j)
                                        (else (find (fx+ j 1)))))))
                  (if (fx>= existing 0)
                    (begin
                      (s32vector-set! idx-map i existing)
                      (lp (fx+ i 1)))
                    (let ((has-child? (let hc ((j (fx+ mp 1)))
                                        (cond ((fx>= j cur-n) #f)
                                              ((fx= (s32vector-ref out-pars j) mp) #t)
                                              (else (hc (fx+ j 1)))))))
                      (s32vector-set! out-toks cur-n tok)
                      (s32vector-set! out-pars cur-n mp)
                      (s32vector-set! idx-map i cur-n)
                      (set! cur-n (fx+ cur-n 1))
                      (set! grafted (fx+ grafted 1))
                      (when has-child? (set! cur-br (fx+ cur-br 1)))
                      (lp (fx+ i 1)))))))))))))

;; Find deepest primary-spine tip node `(tip-idx, prev-tok, tip-tok)` in O(dn).
(def (find-primary-spine-tip (out-toks : :s32vector)
                             (out-pars : :s32vector)
                             (dn : :fixnum))
  (let ((lim (fxmin dn (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
    (if (fx<= lim 1)
      (values -1 -1 -1)
      (let ((depths (make-s32vector lim 0))
            (best-i 0)
            (best-d 0))
        (do ((i 1 (fx+ i 1))) ((fx>= i lim))
          (let ((p (s32vector-ref out-pars i)))
            (when (and (fx>= p 0) (fx< p i))
              (let ((d (fx+ 1 (s32vector-ref depths p))))
                (s32vector-set! depths i d)
                (when (fx> d best-d)
                  (set! best-d d)
                  (set! best-i i))))))
        (if (fx<= best-i 0)
          (values -1 -1 -1)
          (let ((par (s32vector-ref out-pars best-i)))
            (values best-i
                    (if (and (fx>= par 0) (fx< par lim)) (s32vector-ref out-toks par) -1)
                    (s32vector-ref out-toks best-i))))))))

;; Zero-GPU Streaming-AST / Suffix Spine-Tip Tail-Extension.
(def (extend-spine-with-aux!
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (dn : :fixnum)
       (tip-idx : :fixnum)
       (ext-toks : :s32vector)
       (ext-len : :fixnum)
       (match-len : :fixnum)
       (df-cap : :fixnum)
       (tau-base-milli : :fixnum)
       (tau-ext-milli : :fixnum)
       (in-code? : :boolean))
  (let* ((buf-lim (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))
         (eff-cap (fxmin df-cap buf-lim))
         (elen    (fxmin ext-len (s32vector-length ext-toks))))
    (if (not (dec.spine-tip-extension-admissible?
               dn eff-cap tip-idx elen match-len tau-base-milli tau-ext-milli in-code?))
      (values dn 0)
      (let* ((target-n (dec.spine-tip-extended-nodes dn elen eff-cap))
             (to-add   (fxmax 0 (fx- target-n dn)))
             (t0       (if (fx> to-add 0) (s32vector-ref ext-toks 0) -1))
             (dup0?    (and (fx>= t0 0)
                            (let dlp ((j (fx+ tip-idx 1)))
                              (cond ((fx>= j dn) #f)
                                    ((and (fx= (s32vector-ref out-pars j) tip-idx)
                                          (fx= (s32vector-ref out-toks j) t0)) #t)
                                    (else (dlp (fx+ j 1))))))))
        (if (or (fx<= to-add 0) (fx< t0 0) dup0?)
          (values dn 0)
          (let lp ((i 0) (cur-n dn))
            (if (fx>= i to-add)
              (values cur-n (fx- cur-n dn))
              (let ((tk (s32vector-ref ext-toks i)))
                (if (fx< tk 0)
                  (values cur-n (fx- cur-n dn))
                  (begin
                    (s32vector-set! out-toks cur-n tk)
                    (s32vector-set! out-pars cur-n (dec.spine-tip-parent-index dn tip-idx i))
                    (lp (fx+ i 1) (fx+ cur-n 1))))))))))))
