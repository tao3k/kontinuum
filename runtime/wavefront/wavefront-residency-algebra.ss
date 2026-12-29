;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra
;;;
;;; Unified Epistemic-Collapse MoE Residency Algebra driven by L1 Dynamic Config
;;; (`EpistemicCollapseThinkOoppSpec.` + `RateDistortionContractMixin.`) and pure Tier-1 `Std.Lease`
;;; algebraic laws (`std/lease/slab-residency-single-cb-closure.ss`):
;;;   1. Top-1-Protected Resident-First `B = 1` Pruning (`ect-moe-b1-prune-row`)
;;;   2. Scale-Invariant Resident-Aware Top-1-Protected FPV Query-Prefix Compaction
;;;      (`ect-moe-fpv-prefix-compact!`)
;;;   3. Low-Residency Context-Mount KV-Sanctity Union Gate
;;;   4. Live-Hot `e2addr_gu` Admission & Token-Level Net-Sync-Savings Mode-B ROI
;;;   5. Headroom-Aware Quiescent Free-Fill & Large-GGUF Anti-Swap Reserve

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/objects RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-effective-k-min)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-superblock-layers)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-b1-resident-first-prune)
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec))

(export
  ect-moe-b1-prune-row
  ect-moe-spec-row-resident-prune
  ect-moe-decode-wave-freeride-recover!
  ect-moe-fpv-compact-eligible?
  ect-moe-fpv-prefix-compact!
  ect-moe-prefill-union-compact-ok?
  ect-moe-b1-single-cb-live-hot-ok?
  ect-moe-mode-b-token-roi-step
  ect-moe-mode-b-adaptive-span
  ect-moe-quiescent-free-fill-cap
  ect-moe-large-model-reserve-mib
  ect-moe-over-ram-cold-evict?
  ect-moe-cold-mmap-dontneed-required?
  ect-moe-over-ram-cap-clamp
  ect-moe-premount-target-fill-cap
  ect-moe-premount-deficit-slots
  ect-moe-sediment-persist-topk
  ect-moe-stage-chunk-preadvise?
  ect-moe-active-wave-free-fill-ok?
  ect-moe-rebalance-cooldown-ok?
  ect-moe-default-refine-ok?
  ect-moe-premount-ascent-reclaim-ok?
  ect-moe-inram-aware-premount-fill-cap
  ect-moe-rebalance-single-cb-floor-cap
  ect-moe-demand-backed-premount-reclaim-cap
  ect-moe-reconcile-sync-bind-cap
  ect-moe-lineage-mutate-admissible?
  ect-moe-reconcile-bind-matched-advise-cap
  ect-moe-scheduled-prewarm-advise-cap
  ect-moe-reconcile-fast-skip-ok?
  ect-moe-shannon-k-min
  ect-moe-cold-probe-batch-cap
  ect-moe-prefill-active-free-fill-ok?
  ect-moe-prefill-handoff-free-fill-cap
  ect-moe-inram-shared-chunk-ok?
  ect-moe-split-ind-max-layer-misses
  WavefrontResidencyAlgebra.)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cert-kind->rank ck) => :fixnum
  (cond ((eq? ck 'zero-ulp-exact) 2)
        ((eq? ck 'argmax-invariant) 1)
        (else 0)))

;; 1. Top-1-Protected Resident-First `B = 1` Pruning.
;; Returns `(values kept-eids kept-ws zero-w-skipped cold-dropped renorm?)`.
(def (ect-moe-b1-prune-row
       cert-kind (raw-floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum) (K : :fixnum)
       (eids : :list) (wlst : :list) (e2s-s32 : :s32vector))
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (let-values (((fl-eff top1-prot?)
                  (slab-b1-effective-floor-and-top1
                    (%cert-kind->rank cert-kind) raw-floor-q16 cap E
                    (:- (.@ sp think-bkl-min-cap-pct) :fixnum)
                    (:- (.@ sp b1-low-res-bkl-floor-q16) :fixnum)
                    (:- (.@ sp b1-top1-protect-below-cap-pct) :fixnum))))
      (let ((k-min (ect-moe-shannon-k-min K fl-eff)))
        (if (or (not top1-prot?) (fx>= fl-eff 65536))
          (live-b1-resident-first-prune eids wlst e2s-s32 fl-eff k-min)
          (let* ((e2s-len (s32vector-length e2s-s32))
                 (ins-desc
                   (lambda (p acc)
                     (let ins ((xs acc))
                       (if (or (null? xs) (fl>= (:- (cdr p) :flonum) (:- (cdar xs) :flonum)))
                         (cons p xs)
                         (cons (car xs) (ins (cdr xs))))))))
            ;; Scan valid entries and identify global Top-1 heaviest expert first.
            (let lp ((es eids) (ws wlst) (valid '()) (zw 0) (tot 0.0) (vn 0) (t1-p #f) (t1-w -1.0))
              (if (or (null? es) (null? ws))
                (if (fx<= vn 0)
                  (values '() '() zw 0 #f)
                  (let split ((xs valid) (res '()) (cold '()))
                    (if (null? xs)
                      ;; Under Over-RAM `BoundedKl`, align the cold-DMA stopping threshold with
                      ;; `mg_moe_split_ind_plan` (`60%` mass, `k >= 3`) while strictly keeping
                      ;; Top-1 and 100% of free Tier-1 resident experts (`<= 1.67x` renorm).
                      (let* ((over-bkl? (and (eq? cert-kind 'bounded-kl) (fx< raw-floor-q16 52429)
                                             (fx> E 0) (fx< (fx* (fxmax 0 cap) 100) (fx* E 75))))
                             (fl-stop   (if over-bkl? (fxmin fl-eff 39322) fl-eff))
                             (fl-f      (fl/ (exact->inexact (fxmax 39322 (fxmin 65535 fl-stop))) 65536.0))
                             (need-w    (fl* tot fl-f))
                             (km-base   (if over-bkl? (fxmin k-min 3) k-min))
                             (km        (fxmax 1 (fxmin vn km-base)))
                             ;; Zero-Byte Tier-1 Free-Ride Preservation (`freeride_recovery_zero_extra_cold_dma`):
                             ;; ALWAYS keep Top-1 AND EVERY already-resident Tier-1 expert (`0` cold DMA bytes!)
                             ;; before deciding whether any cold expert is needed to meet `need-w` & `km`.
                             (free-ps   (if t1-p (cons t1-p res) res)))
                        (let seed ((fs free-ps) (kn 0) (ksum 0.0) (ke '()) (kw '()))
                          (if (pair? fs)
                            (let ((p (car fs)))
                              (seed (cdr fs) (fx+ kn 1) (fl+ ksum (:- (cdr p) :flonum))
                                    (cons (car p) ke) (cons (cdr p) kw)))
                            (let pick ((ys cold) (kn kn) (ksum ksum) (ke ke) (kw kw))
                              (if (or (null? ys) (and (fx>= kn km) (fl>= ksum need-w)))
                                (let ((dropped (fx- vn kn)))
                                  (if (fx<= dropped 0)
                                    (values (reverse ke) (reverse kw) zw 0 #f)
                                    (let ((sc (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                                      (values (reverse ke)
                                              (map (lambda (w) (fl* (:- w :flonum) sc)) (reverse kw))
                                              zw dropped #t))))
                                (let ((p (car ys)))
                                  (pick (cdr ys) (fx+ kn 1) (fl+ ksum (:- (cdr p) :flonum))
                                        (cons (car p) ke) (cons (cdr p) kw))))))))
                      (let ((p (car xs)))
                        (if (eq? p t1-p)
                          (split (cdr xs) res cold)
                          (let ((e (:- (car p) :fixnum)))
                            (if (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                              (split (cdr xs) (ins-desc p res) cold)
                              (split (cdr xs) res (ins-desc p cold)))))))))
                (let ((e (car es)) (w (car ws)))
                  (if (and (fixnum? e) (fx>= e 0) (flonum? w) (flfinite? w) (fl> w 0.0))
                    (let ((p (cons e w)))
                      (if (fl> w t1-w)
                        (lp (cdr es) (cdr ws) (cons p valid) zw (fl+ tot w) (fx+ vn 1) p w)
                        (lp (cdr es) (cdr ws) (cons p valid) zw (fl+ tot w) (fx+ vn 1) t1-p t1-w)))
                    (lp (cdr es) (cdr ws) valid (fx+ zw 1) tot vn t1-p t1-w)))))))))))

;; 1a-ii. Speculative-Row Zero-Cold-Amplification Parity:
;; Under `BoundedKl` (`raw-floor-q16 < 52429`) on decode speculative rows `b >= 1`,
;; keeps ALL Tier-1 resident routed experts (`0` cold DMA!) whenever `res_k >= 1`
;; (matching GPU `Split-Ind` `C4` 1:1), falling back to `top1` strictly when `res_k == 0`.
;; Followed by `ect-moe-decode-wave-freeride-recover!` which free-rides Row 0's cold union `C_0`.
(def (ect-moe-spec-row-resident-prune
       (eids : :list) (wlst : :list) (e2s-s32 : :s32vector))
  (let ((e2s-len (s32vector-length e2s-s32)))
    (let lp ((es eids) (ws wlst) (zw 0) (vn 0) (tot 0.0)
             (re '()) (rw '()) (rsum 0.0) (rn 0) (t1-e -1) (t1-w -1.0))
      (if (or (null? es) (null? ws))
        (cond
          ((fx<= vn 0) (values '() '() zw 0 #f))
          ((fx> rn 0)
           (let ((dropped (fx- vn rn)))
             (if (fx<= dropped 0)
               (values (reverse re) (reverse rw) zw 0 #f)
               (let ((sc (if (fl> rsum 0.0) (fl/ tot rsum) 1.0)))
                 (values (reverse re)
                         (map (lambda (w) (fl* (:- w :flonum) sc)) (reverse rw))
                         zw dropped #t)))))
          (else
           (let ((dropped (fxmax 0 (fx- vn 1))))
             (values (list t1-e) (list tot) zw dropped (fx> dropped 0)))))
        (let ((e (car es)) (w (car ws)))
          (if (and (fixnum? e) (fx>= e 0) (flonum? w) (flfinite? w) (fl> w 0.0))
            (let* ((res? (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0)))
                   (nt1e (if (fl> w t1-w) e t1-e))
                   (nt1w (if (fl> w t1-w) w t1-w)))
              (lp (cdr es) (cdr ws) zw (fx+ vn 1) (fl+ tot w)
                  (if res? (cons e re) re)
                  (if res? (cons w rw) rw)
                  (if res? (fl+ rsum w) rsum)
                  (if res? (fx+ rn 1) rn)
                  nt1e nt1w))
            (lp (cdr es) (cdr ws) (fx+ zw 1) vn tot re rw rsum rn t1-e t1-w)))))))

;; 1b. Zero-Byte Over-RAM Decode Wave-Union Free-Ride Mass Recovery
;; (`AboveShannonFrechetHorizonMtpCoherenceAndFreerideLaw.lean` Theorems 10-12):
;; After per-row decode pruning selects the minimal cold set `C_l = Union_b (Kept(b) \ Tier1)`,
;; recovers EVERY originally routed expert of row `b` that is ALREADY in `Tier1 U C_l`!
;; Guarantees:
;;   - `0` extra cold-expert DMA reads (`C_l` is strictly invariant!),
;;   - `recoveredMass(b) >= prunedMass(b)` for every row `b`,
;;   - `0-ULP` exact unrenormalized restoration whenever `Routed(b) ⊆ Tier1 U C_l`.
;; Returns `(values total-dropped rows-pruned rows-exact any-renorm?)`.
(def (ect-moe-decode-wave-freeride-recover!
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (orig-ids : :u32vector) (orig-ws : :f32vector)
       (ids-u32 : :u32vector) (ws-f32 : :f32vector)
       (e2s-s32 : :s32vector))
  (let* ((e2s-len (s32vector-length e2s-s32))
         (admit   (make-u8vector (fxmax 1 E) 0))
         (tot-p   (fx* B K)))
    ;; 1. Collect exact admitted cold wave union `C_l` already paid by the batch (`0` new cold experts!).
    (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
      (let ((e (u32vector-ref ids-u32 i))
            (w (f32vector-ref ws-f32 i)))
        (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0)
                   (or (fx>= e e2s-len) (fx< (s32vector-ref e2s-s32 e) 0)))
          (u8vector-set! admit e 1))))
    ;; 2. Recover every originally routed expert in `Tier1 U C_l` for every row `b`.
    (let ((cd 0) (rp 0) (re 0) (ren? #f))
      (do ((b 0 (fx+ b 1))) ((fx>= b B) (values cd rp re ren?))
        (let ((base (fx* b K)) (vn 0) (kn 0) (tot 0.0) (ksum 0.0))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let ((e (u32vector-ref orig-ids (fx+ base k)))
                  (w (f32vector-ref orig-ws (fx+ base k))))
              (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                (set! vn (fx+ vn 1))
                (set! tot (fl+ tot w))
                (when (or (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                          (not (fx= (u8vector-ref admit e) 0)))
                  (set! kn (fx+ kn 1))
                  (set! ksum (fl+ ksum w))))))
          (let ((drop (fxmax 0 (fx- vn kn))))
            (set! cd (fx+ cd drop))
            (if (fx= drop 0)
              (begin
                (set! re (fx+ re 1))
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (u32vector-set! ids-u32 (fx+ base k) (u32vector-ref orig-ids (fx+ base k)))
                  (f32vector-set! ws-f32 (fx+ base k) (f32vector-ref orig-ws (fx+ base k)))))
              (let ((sc (if (fl> ksum 0.0) (fl/ tot ksum) 1.0))
                    (wi 0))
                (set! rp (fx+ rp 1))
                (set! ren? #t)
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (let ((e (u32vector-ref orig-ids (fx+ base k)))
                        (w (f32vector-ref orig-ws (fx+ base k))))
                    (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0)
                               (or (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                                   (not (fx= (u8vector-ref admit e) 0))))
                      (u32vector-set! ids-u32 (fx+ base wi) e)
                      (f32vector-set! ws-f32 (fx+ base wi) (fl* w sc))
                      (set! wi (fx+ wi 1)))))
                (do ((k wi (fx+ k 1))) ((fx>= k K))
                  (u32vector-set! ids-u32 (fx+ base k) E)
                  (f32vector-set! ws-f32 (fx+ base k) 0.0))))))))))

;; 2. Scale-Invariant Resident-Aware Top-1-Protected FPV Query-Prefix Compaction.
;; Strictly leaves `sp-row`, `sp-row - 1`, and any verify suffix `b > sp-row` 100% exact,
;; while protecting EVERY non-spine row's Top-1 expert and ALL Tier-1 resident experts,
;; capping new non-spine cold experts to `<= ect-fpv-effective-cold-cap` (`nw = 1`!).
(def (ect-moe-fpv-compact-eligible?
       (fused? : :boolean) (alpha-q16 : :fixnum) (B : :fixnum)
       (cap : :fixnum) (E : :fixnum) (stage-cap : :fixnum) (sp-row : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (and (fx> sp-row 1)
         (slab-fpv-tight-compact-admissible?
           fused? alpha-q16 B cap E stage-cap
           (:- (.@ sp fpv-tight-max-cap-pct) :fixnum)
           (:- (.@ sp fpv-cold-union-cap) :fixnum)))))

;; Returns `(values zw cd rp re ren? cd)`.
(def (ect-moe-fpv-prefix-compact!
       (pool : pre-wired-pool-state) (li : :fixnum)
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (ids-u32 : :u32vector) (ws-f32 : :f32vector)
       (stage-cap : :fixnum) (sp-row : :fixnum))
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (ccfg  (:- (.@ sp fpv-cold-union-cap) :fixnum))
         (pf-fl (:- (.@ sp fpv-prefix-floor-q16) :fixnum))
         (e2s      (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (e2s-len  (s32vector-length e2s))
         (cold-cap (slab-fpv-effective-cold-cap stage-cap ccfg))
         (fl-f     (fl/ (exact->inexact (fxmax 39322 (fxmin 65535 pf-fl))) 65536.0))
         (k-min    (ect-moe-shannon-k-min K pf-fl))
         (end-b    (fx- sp-row 1)) ;; protects `sp-row - 1` and `sp-row` at 100% exact!
         (admit    (make-u8vector E 0))
         (cmass    (make-f32vector E 0.0))
         (row-t1   (make-s32vector end-b -1)))
        ;; Mark spine & adjacent-spine (`sp-row - 1 .. sp-row`) cold experts already paid as admitted!
        (do ((b end-b (fx+ b 1))) ((fx>= b B))
          (let ((base (fx* b K)))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                    (w (f32vector-ref ws-f32 (fx+ base k))))
                (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0)
                           (or (fx>= e e2s-len) (fx< (s32vector-ref e2s e) 0)))
                  (u8vector-set! admit e 1))))))
        ;; Pass 1: Identify each prefix row's Top-1 expert & accumulate cold mass for non-top1 cold slots.
        (do ((b 0 (fx+ b 1))) ((fx>= b end-b))
          (let ((base (fx* b K)) (tot 0.0) (rsum 0.0) (t1-e -1) (t1-w -1.0) (t1-res? #f))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                    (w (f32vector-ref ws-f32 (fx+ base k))))
                (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                  (let ((res? (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0))))
                    (set! tot (fl+ tot w))
                    (when res? (set! rsum (fl+ rsum w)))
                    (when (fl> w t1-w) (set! t1-w w) (set! t1-e e) (set! t1-res? res?))))))
            (s32vector-set! row-t1 b t1-e)
            (let ((base-m (if (and (fx>= t1-e 0) (not t1-res?)) (fl+ rsum t1-w) rsum)))
              (when (fl< base-m (fl* fl-f tot))
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                        (w (f32vector-ref ws-f32 (fx+ base k))))
                    (when (and (fx>= e 0) (fx< e E) (not (fx= e t1-e)) (flfinite? w) (fl> w 0.0)
                               (or (fx>= e e2s-len) (fx< (s32vector-ref e2s e) 0))
                               (fx= (u8vector-ref admit e) 0))
                      (f32vector-set! cmass e (fl+ (f32vector-ref cmass e) w)))))))))
        ;; Pass 2: Greedily admit top `cold-cap` highest-mass non-spine cold experts.
        (do ((s 0 (fx+ s 1))) ((fx>= s cold-cap))
          (let ((best-e -1) (best-m 0.0))
            (do ((e 0 (fx+ e 1))) ((fx>= e E))
              (when (fx= (u8vector-ref admit e) 0)
                (let ((m (f32vector-ref cmass e)))
                  (when (fl> m best-m) (set! best-m m) (set! best-e e)))))
            (when (fx>= best-e 0) (u8vector-set! admit best-e 1))))
        ;; Pass 3: Compact rows `[0 .. end-b - 1]` preserving `{top1} U resident U admitted-cold`
        ;; with `>= fl-f * tot` floor and exact L1 renormalization (`Σ w' == tot`).
        (let ((zw 0) (cd 0) (rp 0) (re (fx- B end-b)) (ren? #f)
              (ke (make-s32vector K 0)) (kw (make-f32vector K 0.0))
              (de (make-s32vector K 0)) (dw (make-f32vector K 0.0)))
          (do ((b 0 (fx+ b 1))) ((fx>= b end-b))
            (let ((base (fx* b K)) (t1-e (s32vector-ref row-t1 b))
                  (tot 0.0) (ksum 0.0) (kn 0) (dn 0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                      (w (f32vector-ref ws-f32 (fx+ base k))))
                  (if (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (begin
                      (set! tot (fl+ tot w))
                      (let ((keep? (or (fx= e t1-e)
                                       (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0))
                                       (not (fx= (u8vector-ref admit e) 0)))))
                        (if keep?
                          (begin (s32vector-set! ke kn e) (f32vector-set! kw kn w)
                                 (set! kn (fx+ kn 1)) (set! ksum (fl+ ksum w)))
                          (begin (s32vector-set! de dn e) (f32vector-set! dw dn w)
                                 (set! dn (fx+ dn 1))))))
                    (set! zw (fx+ zw 1)))))
              ;; Backfill heaviest dropped cold slot(s) if needed to satisfy `fl-f * tot` or `k-min`.
              (let ((need-w (fl* fl-f tot))
                    (km-eff (fxmin (fx+ kn dn) k-min)))
                (let bf ()
                  (when (and (fx> dn 0) (or (fx< kn km-eff) (fl< ksum need-w)))
                    (let ((bi -1) (bw -1.0))
                      (do ((j 0 (fx+ j 1))) ((fx>= j dn))
                        (let ((w (f32vector-ref dw j)))
                          (when (fl> w bw) (set! bw w) (set! bi j))))
                      (when (fx>= bi 0)
                        (s32vector-set! ke kn (s32vector-ref de bi))
                        (f32vector-set! kw kn bw)
                        (set! kn (fx+ kn 1)) (set! ksum (fl+ ksum bw))
                        (set! dn (fx- dn 1))
                        (when (fx< bi dn)
                          (s32vector-set! de bi (s32vector-ref de dn))
                          (f32vector-set! dw bi (f32vector-ref dw dn)))
                        (bf))))))
              (if (fx= dn 0)
                (set! re (fx+ re 1))
                (let ((sc (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                  (set! cd (fx+ cd dn))
                  (set! rp (fx+ rp 1))
                  (set! ren? #t)
                  (do ((k 0 (fx+ k 1))) ((fx>= k K))
                    (if (fx< k kn)
                      (begin (u32vector-set! ids-u32 (fx+ base k) (s32vector-ref ke k))
                             (f32vector-set! ws-f32  (fx+ base k) (fl* (f32vector-ref kw k) sc)))
                      (begin (u32vector-set! ids-u32 (fx+ base k) E)
                             (f32vector-set! ws-f32  (fx+ base k) 0.0))))))))
          (values zw cd rp re ren? cd))))

;; 3. Non-fused context-mount union compaction residency-ratio gate.
(def (ect-moe-prefill-union-compact-ok?
       (pf? : :boolean) (B : :fixnum) (fl-eff : :fixnum)
       (cap : :fixnum) (live-hot : :fixnum) (E : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-prefill-union-compact-admissible?
      pf? B fl-eff cap live-hot E
      (:- (.@ sp prefill-union-min-cap-pct) :fixnum)
      (:- (.@ sp prefill-union-min-live-pct) :fixnum))))

;; 4. Live-populated `e2addr_gu` admission gate for `B = 1` Single-CB / Mode-B.
;; Normalizes raw `BoundedKl` floor (`< 52429`, e.g. `45430`) to `39322` matching `expert-slab-ind-try-submit!`.
(def (ect-moe-b1-single-cb-live-hot-ok?
       (B : :fixnum) (live-hot : :fixnum) (cap : :fixnum) (E : :fixnum) (raw-fl : :fixnum)) => :boolean
  (let* ((sp     (current-epistemic-collapse-think-oopp-spec))
         (fl-eff (if (fx< raw-fl 52429) 39322 raw-fl)))
    (slab-b1-single-cb-live-hot-admissible?
      B live-hot cap E fl-eff
      (:- (.@ sp short-fpv-bkl-floor-q16) :fixnum)
      (:- (.@ sp b1-single-cb-min-live-hot-pct) :fixnum)
      (:- (.@ sp think-exact-min-cap-pct) :fixnum))))

;; 5. Token-level Mode-B Net-Sync-Savings ROI update.
(def (ect-moe-mode-b-token-roi-step
       (cur-roi : :fixnum) (n-layers : :fixnum)
       (sb-hits : :fixnum) (layer-misses : :fixnum) (exact-tail-layers : :fixnum))
  (slab-mode-b-token-roi-next cur-roi n-layers sb-hits layer-misses exact-tail-layers 8))

;; 5b. ROI-adaptive Mode-B superblock span (`3 -> 6 -> 10` layers/CB as live ROI confirms hits).
(def (ect-moe-mode-b-adaptive-span
       (cap : :fixnum) (E : :fixnum) (roi-score : :fixnum) (n-layers : :fixnum)) => :fixnum
  (let* ((sp   (current-epistemic-collapse-think-oopp-spec))
         (base (wave-gov-single-cb-superblock-layers cap E)))
    (slab-mode-b-adaptive-superblock-layers
      base roi-score n-layers
      (:- (.@ sp mode-b-widen-roi-tier1) :fixnum)
      (:- (.@ sp mode-b-widen-roi-tier2) :fixnum)
      (:- (.@ sp mode-b-max-span-layers) :fixnum))))

;; 6. Headroom-bounded Dynamic-Config quiescent free-slot fill cap per layer (`dSwapouts = 0`).
;; Uses `quiescent-free-fill-headroom-floor-mib` for already-budgeted Tier-1 slots
;; while strictly forbidding any fill under OS pressure (`prs > 0`) or swap (`swp > 0`).
(def (ect-moe-quiescent-free-fill-cap
       (default-max : :fixnum) (n-layers : :fixnum) (slice-bytes : :integer)
       (slack-div-opt #f)) => :fixnum
  (let* ((sp   (current-epistemic-collapse-think-oopp-spec))
         (dcap (fxmax default-max (:- (.@ sp quiescent-free-fill-max-per-layer) :fixnum)))
         (tel  (host-os-detailed-memory-telemetry))
         (av   (host-memory-telemetry-effective-avail-mib tel))
         (prs  (host-memory-telemetry-kernel-pressure-level tel))
         (swp  (host-memory-telemetry-swapout-pages-per-s tel))
         (flr  (:- (.@ sp quiescent-free-fill-headroom-floor-mib) :fixnum))
         (sdiv (if (and (fixnum? slack-div-opt) (fx>= (:- slack-div-opt :fixnum) 2))
                 (:- slack-div-opt :fixnum)
                 (:- (.@ sp premount-slack-divisor) :fixnum)))
         (trb  (* (:- (.@ sp premount-tight-round-mib) :fixnum) 1048576))
         (tcap (:- (.@ sp premount-tight-max-cap) :fixnum)))
    (slab-headroom-safe-fill-cap av flr prs swp n-layers slice-bytes dcap sdiv trb tcap)))

;; 7. Tiered Near-RAM vs Deep Over-RAM anti-swap mmap page-cache headroom reserve.
(def (ect-moe-large-model-reserve-mib
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-bytes : :integer)
       (total-ram-mib : :fixnum) (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec))
        (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576))))
    (slab-tiered-over-ram-mmap-reserve-mib
      tot-b total-ram-mib
      (:- (.@ sp large-model-mmap-reserve-mib) :fixnum)
      (:- (.@ sp over-ram-mmap-reserve-mib) :fixnum))))

;; 8. Strict interior-page `MADV_DONTNEED` cold-staging eviction gate for large/over-RAM models.
(def (ect-moe-over-ram-cold-evict?
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-bytes : :integer)
       (dense-kv-mib : :fixnum := 0)) => :boolean
  (let* ((sp   (current-epistemic-collapse-think-oopp-spec))
         (tel  (host-os-detailed-memory-telemetry))
         (tram (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576))))
    (slab-over-ram-cold-evict-admissible?
      tot-b tram (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))

;; Dynamic pressure-gated `MADV_DONTNEED` check preserving clean VNODE
;; page cache on calm Near-RAM (`model < 90% RAM`, `press = 0`, `swp = 0`, `avail >= floor-mib`).
(def (ect-moe-cold-mmap-dontneed-required?
       (total-model-bytes : :integer)
       (floor-mib : :fixnum := 2048)
       (deep-over-ram-pct : :fixnum := 90)) => :boolean
  (let ((tel (host-os-detailed-memory-telemetry)))
    (slab-cold-mmap-dontneed-required?
      total-model-bytes
      (host-memory-telemetry-total-ram-mib tel)
      (host-memory-telemetry-effective-avail-mib tel)
      floor-mib
      (host-memory-telemetry-kernel-pressure-level tel)
      (host-memory-telemetry-swapout-pages-per-s tel)
      deep-over-ram-pct)))
(def (ect-moe-over-ram-cap-clamp
       (raw-cap : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (n-layers : :fixnum) (slice-bytes : :integer)
       (total-ram-mib : :fixnum) (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let ((sp    (current-epistemic-collapse-think-oopp-spec))
        (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576))))
    (slab-tiered-over-ram-cap-clamp
      raw-cap n-experts top-k tot-b total-ram-mib
      (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum)
      (:- (.@ sp near-ram-max-cap-pct) :fixnum)
      (:- (.@ sp over-ram-max-cap-pct) :fixnum))))

;; 10. Full-envelope cross-session pre-mount target fill cap (in-RAM full hydrate vs large/over-RAM tight cap).
(def (ect-moe-premount-target-fill-cap
       (dyn-fill-cap : :fixnum) (cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-bytes : :integer)
       (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576))))
    (slab-premount-target-fill-cap
      dyn-fill-cap
      (:- (.@ sp premount-full-envelope-fill-cap) :fixnum)
      (:- (.@ sp over-ram-premount-max-cap) :fixnum)
      cap tot-b tram
      (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))

;; 10b. Live-`hot0` silence-warm premount deficit (`SMH-2a`, `ectMoePremountDeficitSlots`):
;; computes exact free-dynamic slots needed to lift live `hot0` to `min(cap - reserve, ceil(E * tgt / 100))`
;; with strictly `0` evictions and `>= reserve` dynamic slots preserved!
(def (ect-moe-premount-deficit-slots
       (hot0 : :fixnum) (cap : :fixnum) (n-experts : :fixnum)
       (target-pct : :fixnum := 40) (reserve : :fixnum := 16)) => :fixnum
  (let* ((h0   (fxmax 0 hot0))
         (c0   (fxmax 0 cap))
         (e0   (fxmax 0 n-experts))
         (res  (fxmax 0 reserve))
         (tgt  (fxquotient (fx+ (fx* e0 (fxmax 0 target-pct)) 99) 100))
         (mhot (fxmax 0 (fx- c0 res)))
         (goal (fxmin mhot tgt)))
    (fxmax 0 (fx- goal h0))))

;; 11. Dynamic-Config sediment persistence top-K per layer for full warm restart hydration.
(def (ect-moe-sediment-persist-topk) => :fixnum
  (:- (.@ (current-epistemic-collapse-think-oopp-spec) sediment-persist-topk-per-layer) :fixnum))

;; 12. Batch-parallel `MADV_WILLNEED` pre-advise admission for multi-expert cold staging chunks.
(def (ect-moe-stage-chunk-preadvise? (chunk-count : :fixnum) (stage-cap : :fixnum)) => :boolean
  (slab-stage-chunk-preadvise-admissible? chunk-count stage-cap))

;; 13. Bounded active-wave free-slot fill across full budgeted Tier-1 `[0 .. cap - 1]`.
(def (ect-moe-active-wave-free-fill-ok?
       (is-prefill? : :boolean) (live-n : :fixnum) (cap : :fixnum) (wave-fills : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-active-wave-free-fill-admissible?
      is-prefill? live-n cap wave-fills
      (:- (.@ sp active-wave-free-fill-per-layer) :fixnum))))

;; 14. Entropy rebalance anti-thrash cooldown & sample-delta gate (Lean 4 `DHT-1`).
(def (ect-moe-rebalance-cooldown-ok?
       (tot-samples : :fixnum) (last-rebalance-samples : :fixnum) (min-samples : :fixnum)
       (turn-seq : :fixnum) (last-rebalance-turn : :fixnum) (rebalance-count : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-rebalance-cooldown-admissible?
      tot-samples last-rebalance-samples min-samples turn-seq last-rebalance-turn
      (:- (.@ sp rebalance-cooldown-turns) :fixnum) rebalance-count)))

;; 15. Cross-scope DefaultCore refine anti-thrash gate (Lean 4 `DHT-2`).
(def (ect-moe-default-refine-ok?
       (obs-scopes : :fixnum) (last-refined-scopes : :fixnum) (min-support : :fixnum)
       (turn-seq : :fixnum) (last-refine-turn : :fixnum)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-default-refine-admissible?
      obs-scopes last-refined-scopes min-support turn-seq last-refine-turn
      (:- (.@ sp refine-cooldown-turns) :fixnum))))

;; 16. Pre-mount `:gerbil-ascent` reclaim gate decoupled from fill headroom (Lean 4 `DHT-3`).
(def (ect-moe-premount-ascent-reclaim-ok?
       (prev-digest : :integer) (inc-digest : :integer) (stale-in-cut : :fixnum)
       (max-reclaim : :fixnum) (min-free-slots : :fixnum)
       (has-external-defeats? : :boolean) (has-shadowed-defeats? : :boolean)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-premount-ascent-reclaim-admissible?
      prev-digest inc-digest stale-in-cut max-reclaim min-free-slots
      (:- (.@ sp premount-reclaim-pressure-floor) :fixnum)
      has-external-defeats? has-shadowed-defeats?)))

;; 17. In-RAM vs over-RAM aware zero-swapout pre-mount fill cap (Lean 4 `DHT-4`).
(def (ect-moe-inram-aware-premount-fill-cap
       (avail-mib : :fixnum) (pressure-level : :fixnum) (swapout-rate : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-bytes : :integer)
       (target-cap : :fixnum) (dense-kv-mib : :fixnum := 0) (floor-override-opt #f)) => :fixnum
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576)))
         (oflr  (if (fixnum? floor-override-opt)
                  (:- floor-override-opt :fixnum)
                  (:- (.@ sp premount-headroom-floor-mib) :fixnum)))
         (iflr  (if (fixnum? floor-override-opt)
                  (fxmin (:- floor-override-opt :fixnum) (:- (.@ sp inram-premount-headroom-floor-mib) :fixnum))
                  (:- (.@ sp inram-premount-headroom-floor-mib) :fixnum))))
    (slab-inram-aware-premount-fill-cap
      avail-mib iflr oflr pressure-level swapout-rate n-layers slice-bytes target-cap
      (:- (.@ sp inram-premount-slack-divisor) :fixnum)
      (:- (.@ sp premount-slack-divisor) :fixnum)
      (* (:- (.@ sp premount-tight-round-mib) :fixnum) 1048576)
      (:- (.@ sp premount-tight-max-cap) :fixnum)
      tot-b tram
      (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))

;; 18. Single-CB floor-preserving entropy rebalance lower bound (Lean 4 `DHT-5`).
(def (ect-moe-rebalance-single-cb-floor-cap
       (base-cap : :fixnum) (n-experts : :fixnum) (min-layer-cap : :fixnum)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-rebalance-single-cb-floor-cap
      base-cap n-experts min-layer-cap
      (:- (.@ sp b1-single-cb-min-live-hot-pct) :fixnum))))

;; 19. Demand-backed zero-hole pre-mount reclaim cap (Lean 4 `DHT-6`).
(def (ect-moe-demand-backed-premount-reclaim-cap
       (max-reclaim : :fixnum) (free-slots : :fixnum)
       (incoming-need : :fixnum) (defeated-need : :fixnum)) => :fixnum
  (slab-demand-backed-premount-reclaim-cap max-reclaim free-slots incoming-need defeated-need))

;; 20. Bounded synchronous reconcile bind cap with `MADV_WILLNEED` spillover (Lean 4 `DHT-7`).
(def (ect-moe-reconcile-sync-bind-cap
       (desired-misses : :fixnum) (n-layers : :fixnum) (n-experts : :fixnum)
       (slice-bytes : :integer) (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576)))
         (over? (and (fx> tram 0)
                     (>= (* tot-b 100)
                         (* tram 1048576 (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))))
    (slab-reconcile-sync-bind-cap
      desired-misses
      (:- (.@ sp reconcile-sync-bind-max-per-layer) :fixnum)
      (:- (.@ sp over-ram-reconcile-sync-bind-max-per-layer) :fixnum)
      over?)))

;; 21. Single-authority exclusion of duplicate Tier-1 mutation (Lean 4 `DHT-8a`).
(def (ect-moe-lineage-mutate-admissible? (temporal-reconciled-this-turn? : :boolean)) => :boolean
  (slab-lineage-mutate-admissible? temporal-reconciled-this-turn?))

;; 22. Bind-matched reconcile advise cap: zero unbound or over-RAM sync `madvise` (Lean 4 `DHT-9`).
(def (ect-moe-reconcile-bind-matched-advise-cap
       (bound-count : :fixnum) (n-layers : :fixnum) (n-experts : :fixnum)
       (slice-bytes : :integer) (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576)))
         (over? (and (fx> tram 0)
                     (>= (* tot-b 100)
                         (* tram 1048576 (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))))
    (slab-reconcile-bind-matched-advise-cap
      bound-count over?
      (:- (.@ sp reconcile-advise-max-per-layer) :fixnum)
      (:- (.@ sp over-ram-reconcile-advise-max-per-layer) :fixnum))))

;; 23. Scheduled-scope prewarm advise cap bounded on over-RAM models (Lean 4 `DHT-9`).
(def (ect-moe-scheduled-prewarm-advise-cap
       (requested-max : :fixnum) (n-layers : :fixnum) (n-experts : :fixnum)
       (slice-bytes : :integer) (dense-kv-mib : :fixnum := 0)) => :fixnum
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* (fxmax 0 dense-kv-mib) 1048576)))
         (over? (and (fx> tram 0)
                     (>= (* tot-b 100)
                         (* tram 1048576 (:- (.@ sp over-ram-cold-evict-min-pct) :fixnum))))))
    (slab-scheduled-prewarm-advise-cap
      requested-max over?
      (:- (.@ sp over-ram-scheduled-advise-max-per-layer) :fixnum))))

;; 24. Idempotent same-cut reconcile direct path admission (Lean 4 `DHT-10`).
(def (ect-moe-reconcile-fast-skip-ok?
       (same-key? : :boolean) (scope-state-dirty? : :boolean)
       (prev-zero-drift? : :boolean) (prev-zero-bloat? : :boolean)
       (prev-pending-binds : :fixnum)) => :boolean
  (slab-reconcile-fast-skip-admissible?
    same-key? scope-state-dirty? prev-zero-drift? prev-zero-bloat? prev-pending-binds))

;; 25. Shannon adaptive `K`-collapse minimum experts under `BoundedKl` (Lean 4 `DHT-11`).
(def (ect-moe-shannon-k-min (top-k : :fixnum) (floor-q16 : :fixnum)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-shannon-bkl-k-min top-k floor-q16 (:- (.@ sp bkl-shannon-k-min) :fixnum))))

;; 26. MoE `B > 1` cold-probe batch cap from Dynamic Config (Lean 4 `DHT-12`).
(def (ect-moe-cold-probe-batch-cap (has-moe? : :boolean)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-moe-cold-probe-batch-cap has-moe? (:- (.@ sp moe-cold-probe-batch-cap) :fixnum))))

;; 27. Full-envelope prefill/decode zero-eviction free-fill gate (Lean 4 `DHT-13a`/`DHT-15`).
(def (ect-moe-prefill-active-free-fill-ok?
       (is-prefill? : :boolean) (raw-hits : :fixnum)
       (live-n : :fixnum) (cap : :fixnum) (layer-fills : :fixnum)
       (over-ram? : :boolean := #f)) => :boolean
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-prefill-active-free-fill-admissible?
      is-prefill? raw-hits live-n cap
      (:- (.@ sp prefill-handoff-reserve-slots) :fixnum)
      layer-fills
      (if is-prefill?
        (if over-ram?
          (:- (.@ sp over-ram-prefill-handoff-max-per-layer) :fixnum)
          (:- (.@ sp prefill-active-free-fill-max-per-layer) :fixnum))
        (:- (.@ sp active-wave-free-fill-per-layer) :fixnum)))))

;; 28. Full-envelope Prefill -> Decode handoff free-fill cap (Lean 4 `DHT-13b`/`DHT-15`).
(def (ect-moe-prefill-handoff-free-fill-cap
       (live-n : :fixnum) (cap : :fixnum) (over-ram? : :boolean := #f)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-prefill-handoff-free-fill-cap
      live-n cap
      (:- (.@ sp prefill-handoff-reserve-slots) :fixnum)
      (:- (.@ sp prefill-handoff-free-fill-max-per-layer) :fixnum)
      over-ram?
      (:- (.@ sp over-ram-prefill-handoff-max-per-layer) :fixnum))))

;; 29. In-RAM shared non-dedicated mmap-chunk full-slab admission (Lean 4 `DHT-14` + `PB-1`):
;; Admits clean read-only file-backed full-slab residency when total footprint fits within
;; the static total-RAM ceiling (`<= in-ram-shared-chunk-max-pct%`), kernel pressure == 0,
;; swapout == 0, AND live headroom covers the active clean working set (`45%` of `tot-m`,
;; floor `dense-kv-mib`), preserving 1-CB on healthy shared-desktop hosts while fail-closing
;; on Over-RAM models (`Qwen4-35B` on `32 GiB`), active pressure, or severe RAM starvation!
(def (ect-moe-inram-shared-chunk-ok?
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-bytes : :integer)
       (dense-kv-mib : :fixnum := 0) (press-opt #f) (swp-opt #f)) => :boolean
  (let* ((sp    (current-epistemic-collapse-think-oopp-spec))
         (tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (eav   (host-memory-telemetry-effective-avail-mib tel))
         (press (if (fixnum? press-opt) (:- press-opt :fixnum) (host-memory-telemetry-kernel-pressure-level tel)))
         (swp   (if (fixnum? swp-opt) (:- swp-opt :fixnum) (host-memory-telemetry-swapout-pages-per-s tel)))
         (dkv   (fxmax 0 dense-kv-mib))
         (tot-b (+ (* n-layers n-experts slice-bytes) (* dkv 1048576)))
         (tot-m (:- (quotient (+ tot-b 1048575) 1048576) :fixnum))
         (act-m (fxmax dkv (:- (quotient (+ (* tot-m 45) 99) 100) :fixnum))))
    (and (fx= press 0)
         (fx= swp 0)
         (slab-inram-shared-chunk-admissible?
           tot-b tram (:- (.@ sp in-ram-shared-chunk-max-pct) :fixnum) press swp)
         (or (fx<= eav 0)
             (fx<= act-m (fx+ eav dkv))))))

;; 30. Layer-proportional Split-Ind per-wave rollback tolerance from Dynamic Config.
(def (ect-moe-split-ind-max-layer-misses (m : :fixnum) (raw-mm : :fixnum)) => :fixnum
  (let ((sp (current-epistemic-collapse-think-oopp-spec)))
    (slab-split-ind-proportional-max-misses m raw-mm (:- (.@ sp split-ind-max-layer-misses) :fixnum))))

(.def (WavefrontResidencyAlgebra. self [RateDistortionContractMixin.])
  feature-name:                'wavefront-residency-algebra
  implementation-name:         'top1-protected-fpv-compact-and-live-hot-mode-b-residency
  b1-prune-row:                ect-moe-b1-prune-row
  fpv-prefix-compact!:         ect-moe-fpv-prefix-compact!
  prefill-union-compact-ok?:   ect-moe-prefill-union-compact-ok?
  b1-single-cb-live-hot-ok?:   ect-moe-b1-single-cb-live-hot-ok?
  mode-b-token-roi-step:       ect-moe-mode-b-token-roi-step
  mode-b-adaptive-span:        ect-moe-mode-b-adaptive-span
  quiescent-free-fill-cap:     ect-moe-quiescent-free-fill-cap
  large-model-reserve-mib:     ect-moe-large-model-reserve-mib
  over-ram-cold-evict?:        ect-moe-over-ram-cold-evict?
  over-ram-cap-clamp:          ect-moe-over-ram-cap-clamp
  premount-target-fill-cap:    ect-moe-premount-target-fill-cap
  premount-deficit-slots:      ect-moe-premount-deficit-slots
  sediment-persist-topk:       ect-moe-sediment-persist-topk
  stage-chunk-preadvise?:      ect-moe-stage-chunk-preadvise?
  active-wave-free-fill-ok?:   ect-moe-active-wave-free-fill-ok?
  rebalance-cooldown-ok?:      ect-moe-rebalance-cooldown-ok?
  default-refine-ok?:          ect-moe-default-refine-ok?
  premount-ascent-reclaim-ok?: ect-moe-premount-ascent-reclaim-ok?
  inram-premount-fill-cap:     ect-moe-inram-aware-premount-fill-cap
  rebalance-single-cb-floor:   ect-moe-rebalance-single-cb-floor-cap
  demand-backed-reclaim-cap:   ect-moe-demand-backed-premount-reclaim-cap
  reconcile-sync-bind-cap:     ect-moe-reconcile-sync-bind-cap
  lineage-mutate-ok?:          ect-moe-lineage-mutate-admissible?
  bind-matched-advise-cap:     ect-moe-reconcile-bind-matched-advise-cap
  scheduled-advise-cap:        ect-moe-scheduled-prewarm-advise-cap
  reconcile-fast-skip-ok?:     ect-moe-reconcile-fast-skip-ok?
  shannon-k-min:               ect-moe-shannon-k-min
  cold-probe-batch-cap:        ect-moe-cold-probe-batch-cap
  prefill-active-free-fill?:   ect-moe-prefill-active-free-fill-ok?
  prefill-handoff-fill-cap:    ect-moe-prefill-handoff-free-fill-cap
  inram-shared-chunk-ok?:      ect-moe-inram-shared-chunk-ok?
  split-ind-max-layer-misses:  ect-moe-split-ind-max-layer-misses)
