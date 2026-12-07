;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; REQ-IDWR-102: AOT-Compiled Scheme MoE Expert Core Planner, Calibration-Free
;;; Analytic L2-LDA Alignment & Spine Hysteresis LFU Ring
;;; (`server/idwr-mesh/scheme-expert-planner.ss`).
;;;
;;; Moves MoE expert planning, reuse-first cold-tail pruning, analytic L2-LDA
;;; variance-preserving weight scaling, and Spine AnchorFloor/Hysteresis admission
;;; OUT of C (`idwr_spine_lda_planner.h` / `idwr_expert_ring_lfu.c`) into
;;; AOT-compiled Gambit-C Scheme over flat `u32vector`/`f32vector` buffers so C
;;; stays a razor-thin `mmap` + Metal/NEON actuator.

(import (only-in :clan/poo/object .o .ref .+)
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto)

(export ExpertPlannerPolicyContract
        +default-expert-planner-policy+
        +align-none+
        +align-l1-naive+
        +align-l2-lda+
        scheme-plan-moe-wavefront-layer!
        make-scheme-spine-ring
        scheme-spine-ring-layer-eids
        scheme-spine-ring-record-wave!
        scheme-spine-ring-propose-migration!
        scheme-spine-ring-stats)

(def +align-none+     0)
(def +align-l1-naive+ 1)
(def +align-l2-lda+   2)

(def ExpertPlannerPolicyContract
  (Record
    k_max:               [Integer default: 8]
    k_min:               [Integer default: 2]
    tau_milli:           [Integer default: 850]
    max_cold_per_layer:  [Integer default: 6]
    max_spine_per_layer: [Integer default: 4]
    align_mode:          [Integer default: 2]
    hysteresis_cooldown: [Integer default: 4]
    anchor_floor_slots:  [Integer default: 1]))

(def +default-expert-planner-policy+
  (record-defaults ExpertPlannerPolicyContract))

(def (%spine-contains? (spine-eids : :u32vector) (n-spine : :fixnum) (eid : :fixnum))
  (let lp ((i 0))
    (cond
     ((fx>= i n-spine) #f)
     ((fx= (u32vector-ref spine-eids i) eid) #t)
     (else (lp (fx+ i 1))))))

;; AOT-compiled Cost-Aware Reuse-First MoE Wavefront Planner + Calibration-Free
;; Analytic L2-LDA (`alpha = sqrt(sum_full_sq / sum_kept_sq)`).
;;
;; Inputs:
;;   - `wave-tokens`: number of tokens in wavefront `W`
;;   - `spine-eids` (`u32vector`), `n-spine`: Tier-0 resident spine experts for layer `L`
;;   - `eids-in` (`u32vector`, `W * k-max`), `wts-in` (`f32vector`, `W * k-max`)
;;   - `policy`: POO object satisfying `ExpertPlannerPolicyContract`
;; Outputs (written in-place into caller-owned zero-alloc buffers):
;;   - `out-ids` (`u32vector`, `W * k-max`), `out-wts` (`f32vector`, `W * k-max`)
;;   - `out-cold` (`u32vector`, cap `>= max-cold`)
;; Returns `(values n-cold-admitted k-dispatch io-pruned-slots max-l2-alpha)`.
(def (scheme-plan-moe-wavefront-layer! (wave-tokens : :fixnum)
                                       (spine-eids : :u32vector)
                                       (n-spine : :fixnum)
                                       (eids-in : :u32vector)
                                       (wts-in : :f32vector)
                                       (out-ids : :u32vector)
                                       (out-wts : :f32vector)
                                       (out-cold : :u32vector)
                                       (policy : :t := +default-expert-planner-policy+))
  (let* ((k-max      (.ref policy 'k_max))
         (k-min      (.ref policy 'k_min))
         (tau        (fl/ (exact->inexact (.ref policy 'tau_milli)) 1000.0))
         (cap-cold   (.ref policy 'max_cold_per_layer))
         (align-mode (.ref policy 'align_mode))
         ;; Aggregate wavefront router mass M(e) for non-spine candidate experts.
         (cand-eids  (make-u32vector 256 0))
         (cand-mass  (make-f32vector 256 0.0))
         (n-cand     0))
    ;; Pass 1: Accumulate wavefront router mass for every non-spine expert.
    (let wlp ((t 0))
      (when (fx< t wave-tokens)
        (let ((base (fx* t k-max)))
          (let klp ((k 0))
            (when (fx< k k-max)
              (let ((eid (u32vector-ref eids-in (fx+ base k)))
                    (wt  (f32vector-ref wts-in  (fx+ base k))))
                (when (and (fl> wt 0.0) (not (%spine-contains? spine-eids n-spine eid)))
                  (let flp ((c 0))
                    (cond
                     ((fx= c n-cand)
                      (when (fx< n-cand 256)
                        (u32vector-set! cand-eids n-cand eid)
                        (f32vector-set! cand-mass n-cand wt)
                        (set! n-cand (fx+ n-cand 1))))
                     ((fx= (u32vector-ref cand-eids c) eid)
                      (f32vector-set! cand-mass c (fl+ (f32vector-ref cand-mass c) wt)))
                     (else (flp (fx+ c 1)))))))
              (klp (fx+ k 1)))))
        (wlp (fx+ t 1))))
    ;; Pass 2: Partial selection sort of top `<= cap-cold` non-spine experts by descending mass.
    (let ((n-cold (if (fx< n-cand cap-cold) n-cand cap-cold)))
      (let slp ((i 0))
        (when (fx< i n-cold)
          (let ((best i)
                (bm   (f32vector-ref cand-mass i)))
            (let jlp ((j (fx+ i 1)))
              (when (fx< j n-cand)
                (let ((mj (f32vector-ref cand-mass j)))
                  (when (or (fl> mj bm)
                            (and (fl= mj bm)
                                 (fx< (u32vector-ref cand-eids j) (u32vector-ref cand-eids best))))
                    (set! best j)
                    (set! bm mj)))
                (jlp (fx+ j 1))))
            (when (not (fx= best i))
              (let ((te (u32vector-ref cand-eids i))
                    (tm (f32vector-ref cand-mass i)))
                (u32vector-set! cand-eids i (u32vector-ref cand-eids best))
                (f32vector-set! cand-mass i (f32vector-ref cand-mass best))
                (u32vector-set! cand-eids best te)
                (f32vector-set! cand-mass best tm)))
            (u32vector-set! out-cold i (u32vector-ref cand-eids i)))
          (slp (fx+ i 1))))
      ;; Pass 3: Per-token reuse-first admission, cumulative mass early-cut, & L2-LDA scaling.
      (let ((k-disp    0)
            (io-pruned 0)
            (max-alpha 1.0))
        (let tlp ((t 0))
          (when (fx< t wave-tokens)
            (let ((base    (fx* t k-max))
                  (kept    0)
                  (sum-f1  0.0)
                  (sum-f2  0.0)
                  (sum-k1  0.0)
                  (sum-k2  0.0)
                  (cum-m   0.0))
              ;; Compute full-K norms first for exact L2-LDA variance preservation.
              (let nlp ((k 0))
                (when (fx< k k-max)
                  (let ((w (f32vector-ref wts-in (fx+ base k))))
                    (when (fl> w 0.0)
                      (set! sum-f1 (fl+ sum-f1 w))
                      (set! sum-f2 (fl+ sum-f2 (fl* w w)))))
                  (nlp (fx+ k 1))))
              ;; Admit spine hits free + admitted cold experts up to mass threshold `tau`.
              (let klp ((k 0))
                (when (fx< k k-max)
                  (let* ((eid (u32vector-ref eids-in (fx+ base k)))
                         (w   (f32vector-ref wts-in  (fx+ base k)))
                         (in-sp? (%spine-contains? spine-eids n-spine eid))
                         (in-cd? (and (not in-sp?) (%spine-contains? out-cold n-cold eid)))
                         (admit? (and (fl> w 0.0)
                                      (or in-sp? in-cd?)
                                      (or (fx< kept k-min) (fl< cum-m tau)))))
                    (if admit?
                      (begin
                        (u32vector-set! out-ids (fx+ base kept) eid)
                        (f32vector-set! out-wts (fx+ base kept) w)
                        (set! kept   (fx+ kept 1))
                        (set! sum-k1 (fl+ sum-k1 w))
                        (set! sum-k2 (fl+ sum-k2 (fl* w w)))
                        (set! cum-m  (if (fl> sum-f1 0.0) (fl/ sum-k1 sum-f1) 1.0)))
                      (set! io-pruned (fx+ io-pruned 1))))
                  (klp (fx+ k 1))))
              ;; Pad remaining slots with 0 weight.
              (let plp ((k kept))
                (when (fx< k k-max)
                  (u32vector-set! out-ids (fx+ base k) 0)
                  (f32vector-set! out-wts (fx+ base k) 0.0)
                  (plp (fx+ k 1))))
              ;; Apply Calibration-Free Analytic L2-LDA or L1-naive alignment.
              (let ((alpha
                      (cond
                       ((and (fx= align-mode +align-l2-lda+) (fl> sum-k2 1e-12) (fl> sum-f2 0.0))
                        (flsqrt (fl/ sum-f2 sum-k2)))
                       ((and (fx= align-mode +align-l1-naive+) (fl> sum-k1 1e-12) (fl> sum-f1 0.0))
                        (fl/ sum-f1 sum-k1))
                       (else 1.0))))
                (when (fl> alpha max-alpha) (set! max-alpha alpha))
                (when (not (fl= alpha 1.0))
                  (let alp ((k 0))
                    (when (fx< k kept)
                      (f32vector-set! out-wts (fx+ base k)
                                      (fl* (f32vector-ref out-wts (fx+ base k)) alpha))
                      (alp (fx+ k 1))))))
              (when (fx> kept k-disp) (set! k-disp kept)))
            (tlp (fx+ t 1))))
        (values n-cold k-disp io-pruned max-alpha)))))

;; ============================================================================
;; Spine Hysteresis & LFU Ring Governor (Pure Scheme Control Plane)
;; ============================================================================

(defstruct spine-ring
  (n-layers max-spine anchor-slots cooldown epoch
   spine-eids spine-admit-epoch lfu-counts
   migrations-proposed hysteresis-skips)
  final: #t)

(def (make-scheme-spine-ring (n-layers : :fixnum)
                             (initial-eids-per-layer : :vector)
                             (policy : :t := +default-expert-planner-policy+))
  (let* ((max-sp  (.ref policy 'max_spine_per_layer))
         (anchors (.ref policy 'anchor_floor_slots))
         (cd      (.ref policy 'hysteresis_cooldown))
         (seids   (make-vector n-layers #f))
         (aep     (make-vector n-layers #f))
         (lfu     (make-vector n-layers #f)))
    (let lp ((l 0))
      (when (fx< l n-layers)
        (let* ((init-row (vector-ref initial-eids-per-layer l))
               (row      (make-u32vector max-sp 0))
               (cnt      (min max-sp (u32vector-length init-row))))
          (let ilp ((s 0))
            (when (fx< s cnt)
              (u32vector-set! row s (u32vector-ref init-row s))
              (ilp (fx+ s 1))))
          (vector-set! seids l row)
          (vector-set! aep   l (make-u32vector max-sp 0))
          (vector-set! lfu   l (make-u32vector 512 0)))
        (lp (fx+ l 1))))
    (make-spine-ring n-layers max-sp anchors cd 0 seids aep lfu 0 0)))

(def (scheme-spine-ring-layer-eids (sr : spine-ring) (layer : :fixnum))
  (vector-ref (spine-ring-spine-eids sr) layer))

;; Record expert hits from a wavefront in O(W * K) fixnum increments.
(def (scheme-spine-ring-record-wave! (sr : spine-ring) (layer : :fixnum)
                                     (eids : :u32vector) (count : :fixnum))
  (let ((lfu (vector-ref (spine-ring-lfu-counts sr) layer)))
    (spine-ring-epoch-set! sr (fx+ (spine-ring-epoch sr) 1))
    (let lp ((i 0))
      (when (fx< i count)
        (let ((e (u32vector-ref eids i)))
          (when (fx< e 512)
            (u32vector-set! lfu e (fx+ (u32vector-ref lfu e) 1))))
        (lp (fx+ i 1))))))

;; Propose a Spine migration for `layer`: enforces AnchorFloor immutability
;; (`slot >= anchor-slots`) + hysteresis cooldown (`epoch - admit_epoch >= cooldown`).
;; Returns `(cons victim-slot candidate-eid)` or `#f` (no migration / skipped).
(def (scheme-spine-ring-propose-migration! (sr : spine-ring) (layer : :fixnum)
                                           (candidate-eid : :fixnum)
                                           (emergency? : :boolean := #f))
  (let* ((row     (vector-ref (spine-ring-spine-eids sr) layer))
         (aep     (vector-ref (spine-ring-spine-admit-epoch sr) layer))
         (lfu     (vector-ref (spine-ring-lfu-counts sr) layer))
         (max-sp  (spine-ring-max-spine sr))
         (anchors (spine-ring-anchor-slots sr))
         (cd      (spine-ring-cooldown sr))
         (ep      (spine-ring-epoch sr)))
    (if (or (%spine-contains? row max-sp candidate-eid) (fx>= anchors max-sp))
      #f
      (let ((cand-hits (if (fx< candidate-eid 512) (u32vector-ref lfu candidate-eid) 0))
            (best-slot -1)
            (best-hits #x7fffffff))
        (let lp ((s anchors))
          (when (fx< s max-sp)
            (let* ((e (u32vector-ref row s))
                   (h (if (fx< e 512) (u32vector-ref lfu e) 0)))
              (when (fx< h best-hits)
                (set! best-hits h)
                (set! best-slot s)))
            (lp (fx+ s 1))))
        (cond
         ((fx< best-slot 0) #f)
         ((and (not emergency?) (fx<= cand-hits best-hits)) #f)
         ((and (not emergency?) (fx< (fx- ep (u32vector-ref aep best-slot)) cd))
          (spine-ring-hysteresis-skips-set! sr (fx+ (spine-ring-hysteresis-skips sr) 1))
          #f)
         (else
          (u32vector-set! row best-slot candidate-eid)
          (u32vector-set! aep best-slot ep)
          (spine-ring-migrations-proposed-set! sr (fx+ (spine-ring-migrations-proposed sr) 1))
          (cons best-slot candidate-eid)))))))

(def (scheme-spine-ring-stats (sr : spine-ring))
  (values (spine-ring-epoch sr)
          (spine-ring-migrations-proposed sr)
          (spine-ring-hysteresis-skips sr)))
