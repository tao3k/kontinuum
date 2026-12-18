;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/wave-residency-convergence
;;;
;;; Pure Tier-1 Single-Source-of-Truth (SSOT) Algorithms for Sparse-MoE Wave
;;; Residency Convergence, Staging-Fit Compaction & Breaker-Harmonic Envelopes:
;;;   1. Tight-UMA Slab Bridge Coupling Guard:
;;;      Prevents `entropy-certificate-bridge` from slamming tight-UMA pre-wired
;;;      Sparse-MoE (`cap * 100 < E * exact-min-pct`) to `ZeroUlpExact` when
;;;      `caller-floor-rank == 0`, while preserving full coupling on wide UMA
;;;      or explicit strict callers (`caller-floor-rank >= 1`).
;;;   2. Certificate-Aware Single-CB Indirect MoE Admission (`B = 1..16`):
;;;      Under `BoundedKl` (`floor <= 39322`, `k_min = 3`), admits Single-CB
;;;      Mode B superblocks and Mode A promotion once `cap * 100 >= E * bkl-min-pct`,
;;;      while failing closed to `exact-min-pct` under `ArgmaxInvariant` / `ZeroUlpExact`.
;;;   3. Tier-1-Resident-Aware Prefill Staging-Fit Compaction & `B = 1` Pruning:
;;;      Preserves the final spine row at 100% literal exactness, preserves all
;;;      Tier-1 resident experts (`e2s[e] >= 0`) at zero staging cost, admits
;;;      bounded highest-mass cold experts with exact L1 weight renormalization,
;;;      and eliminates redundant mid-prompt recurrent splits on pure-GQA models.
;;;   4. Multi-Turn Folded-Prefix Subset Stability (`LCP` KV Hit Preservation):
;;;      O(M + N) hash-indexed subset check (with zero-alloc linear fast path
;;;      for `<= 8` mounted IDs).
;;;   5. Scale-Invariant Breaker-Harmonic Adaptive Envelope & Zero-Stall Handoff:
;;;      Harmonically respects `R_trip(total-ram-mib) + breaker-headroom-mib`
;;;      and gates mid-turn IOMMU swaps / active-wave free-slot fills.
;;;
;;; Strictly pure Tier-1 Std SSOT (`STD_IMPORTS_HIGHER = 0`): ZERO runtime/FFI/I/O
;;; imports, ZERO mutable module globals, ZERO workload-specific presets (moved
;;; to declarative `profiles/inference/` JSON prototypes). Synchronized with
;;; `docs/40-49-specs/41.04-emmu-wave-scheduler-and-hetero-pipeline.org` and
;;; `docs/30-39-architecture/31.02-constitutional-four-laws-and-fractal-tile-solver.org`.

(import (only-in :clan/poo/object .def .ref .slot? force-object object?))

(export
  +wrc-bkl-floor-q16+
  wave-residency-convergence-spec-valid?
  wave-residency-convergence-spec-object-valid?
  wave-residency-convergence-b1-admissible-for-config?
  wave-residency-convergence-compact-for-config!
  live-slab-bridge-coupling-admissible?
  live-single-cb-b1-cert-admissible?
  live-single-cb-mode-a-cert-admissible?
  live-prefill-gqa-anchor-split-needed?
  live-prefill-effective-chunk-cap
  live-prefill-residency-union-compact!
  live-b1-resident-first-prune
  live-fold-reuse-cached-prefix?
  live-hardware-r-trip-mib
  live-adaptive-envelope-budget-mib
  live-handoff-midturn-swap-admissible?
  live-handoff-free-fill-cap
  live-topic-shift-reclaim-admissible?
  live-active-wave-free-fill-admissible?
  WaveResidencyConvergenceContract.
  wave-residency-convergence-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; BoundedKl mass floor in Q16 fixed-point (`round(0.60 * 65536)`).
(def +wrc-bkl-floor-q16+ 39322)

;; Mathematical parameter bounds predicate mirroring Lean 4 `lccSpecValid`.
(def (wave-residency-convergence-spec-valid?
       (exact-min-pct : :fixnum)
       (bkl-min-pct : :fixnum)
       (cold-union-cap : :fixnum)
       (pf-chunk-cap : :fixnum)
       (spec-min-dl : :fixnum)
       (clean-share-pct : :fixnum := 76)
       (warn-share-pct : :fixnum := 60)
       (os-floor-mib : :fixnum := 3072)
       (brk-headroom-mib : :fixnum := 1024)) => :boolean
  (and (fx>= exact-min-pct 50) (fx<= exact-min-pct 100)
       (fx>= bkl-min-pct 25) (fx<= bkl-min-pct exact-min-pct)
       (fx>= cold-union-cap 2) (fx<= cold-union-cap 48)
       (fx>= pf-chunk-cap 64) (fx<= pf-chunk-cap 1024)
       (fx>= spec-min-dl 1) (fx<= spec-min-dl 8)
       (fx>= clean-share-pct 50) (fx<= clean-share-pct 82)
       (fx>= warn-share-pct 40) (fx<= warn-share-pct clean-share-pct)
       (fx>= os-floor-mib 2048) (fx<= os-floor-mib 8192)
       (fx>= brk-headroom-mib 512) (fx<= brk-headroom-mib 4096)))

(def (%wrc-slot-fx obj (slot : :symbol) (default : :fixnum)) => :fixnum
  (if (and (object? obj) (.slot? obj slot))
    (let ((v (.ref obj slot)))
      (if (fixnum? v) (:- v :fixnum) -1))
    default))

;; POO Dynamic-Config object validator: accepts any POO prototype / Dynamic Config
;; snapshot exposing convergence parameters without hardcoding workload defaults.
(def (wave-residency-convergence-spec-object-valid? cfg) => :boolean
  (and (object? cfg)
       (wave-residency-convergence-spec-valid?
         (%wrc-slot-fx cfg 'exact-min-cap-pct 75)
         (%wrc-slot-fx cfg 'bkl-single-cb-min-cap-pct 40)
         (%wrc-slot-fx cfg 'prefill-cold-union-cap 6)
         (%wrc-slot-fx cfg 'prefill-chunk-cap-prewired 512)
         (%wrc-slot-fx cfg 'spec-min-draft-len-bkl 2)
         (%wrc-slot-fx cfg 'envelope-clean-share-pct 76)
         (%wrc-slot-fx cfg 'envelope-warn-share-pct 60)
         (%wrc-slot-fx cfg 'envelope-os-safety-floor-mib 3072)
         (%wrc-slot-fx cfg 'breaker-headroom-mib 1024))))

;; Dynamic-Config-driven Single-CB admission reading live thresholds from a POO config.
(def (wave-residency-convergence-b1-admissible-for-config?
       cfg
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)) => :boolean
  (and (wave-residency-convergence-spec-object-valid? cfg)
       (live-single-cb-b1-cert-admissible?
         batch cap-per-layer n-experts floor-q16
         (%wrc-slot-fx cfg 'bkl-single-cb-min-cap-pct 40)
         (%wrc-slot-fx cfg 'exact-min-cap-pct 75))))

;; Dynamic-Config-driven prefill staging-fit compaction reading `prefill-cold-union-cap`
;; directly from a live POO config snapshot (fail-closed if config is invalid).
(def (wave-residency-convergence-compact-for-config!
       cfg
       (B : :fixnum)
       (K : :fixnum)
       (E : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (e2s-s32 : :s32vector)
       (stage-cap : :fixnum)
       (floor-q16 : :fixnum)
       (k-min : :fixnum)
       (spine-row : :fixnum))
  (if (not (wave-residency-convergence-spec-object-valid? cfg))
    (values 0 0 0 (fxmax 0 B) #f 0)
    (live-prefill-residency-union-compact!
      B K E ids-u32 ws-f32 e2s-s32 stage-cap
      (%wrc-slot-fx cfg 'prefill-cold-union-cap 6)
      floor-q16 k-min spine-row)))

;; ---------------------------------------------------------------------------
;; 1. Tight-UMA Pre-Wired Slab Bridge Coupling Guard
;; ---------------------------------------------------------------------------

(def (live-slab-bridge-coupling-admissible?
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (caller-floor-rank : :fixnum)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (or (fx>= caller-floor-rank 1)
      (fx<= n-experts 0)
      (fx>= (fx* (fxmax 0 cap-per-layer) 100)
            (fx* n-experts (fxmax 50 (fxmin 100 exact-min-pct))))))

;; ---------------------------------------------------------------------------
;; 2. Certificate-Aware Single-CB Indirect MoE Admission (`B = 1..16`)
;; ---------------------------------------------------------------------------

(def (live-single-cb-b1-cert-admissible?
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-min-pct : :fixnum := 40)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (and (fx>= batch 1)
       (fx<= batch 16)
       (fx> n-experts 0)
       (fx> cap-per-layer 0)
       (let ((req-pct
               (cond
                 ((fx> batch 1) 25)
                 ((fx<= floor-q16 +wrc-bkl-floor-q16+)
                  (fxmax 25 (fxmin 100 bkl-min-pct)))
                 (else
                  (fxmax 50 (fxmin 100 exact-min-pct))))))
         (fx>= (fx* cap-per-layer 100) (fx* n-experts req-pct)))))

(def (live-single-cb-mode-a-cert-admissible?
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (can-split? : :boolean)
       (consec-clean : :fixnum)
       (promote-consec : :fixnum := 2)
       (bkl-min-pct : :fixnum := 40)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (or (fx> batch 8)
      (and (fx= batch 1)
           (live-single-cb-b1-cert-admissible?
             1 cap-per-layer n-experts floor-q16 bkl-min-pct exact-min-pct)
           (or (not can-split?)
               (fx>= consec-clean
                     (if (fx<= floor-q16 +wrc-bkl-floor-q16+)
                       1
                       (fxmax 1 promote-consec)))))))

;; ---------------------------------------------------------------------------
;; 3. Pure-GQA Anchor-Split Elimination & Resident-Aware Prefill Fit
;; ---------------------------------------------------------------------------

(def (live-prefill-gqa-anchor-split-needed? (has-recurrent? : :boolean)) => :boolean
  (and has-recurrent? #t))

(def (live-prefill-effective-chunk-cap
       (prewired-moe? : :boolean)
       (nominal? : :boolean)
       (prompt-tokens : :fixnum)
       (prewired-hi : :fixnum := 512)) => :fixnum
  (if (not nominal?)
    64
    (let ((hi (if prewired-moe? (fxmax 64 (fxmin 1024 prewired-hi)) 512)))
      (fxmax 64 (fxmin hi (fxmax 64 prompt-tokens))))))

;; Tier-1-Resident-Aware Non-Fused Prefill Staging-Fit Compaction:
;; Fails closed on ZeroUlpExact (`floor-q16 >= 65536`), invalid dimensions,
;; or truncated input vectors. Enforces Top-1 & bounded-renorm mass safety.
;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (live-prefill-residency-union-compact!
       (B : :fixnum)
       (K : :fixnum)
       (E : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (e2s-s32 : :s32vector)
       (stage-cap : :fixnum)
       (max-cold-union : :fixnum)
       (floor-q16 : :fixnum)
       (k-min : :fixnum)
       (spine-row : :fixnum))
  (if (or (fx>= floor-q16 65536) (fx< B 2) (fx<= K 0) (fx<= E 0) (fx<= stage-cap 0)
          (fx< (u32vector-length ids-u32) (fx* B K))
          (fx< (f32vector-length ws-f32) (fx* B K)))
    (values 0 0 0 (fxmax 0 B) #f 0)
    (let* ((sp-r     (if (and (fx>= spine-row 0) (fx< spine-row B)) spine-row (fx- B 1)))
           (cold-cap (fxmin stage-cap (fxmax 2 (fxmin 48 max-cold-union))))
           (e2s-len  (s32vector-length e2s-s32))
           (admit    (make-u8vector E 0))
           (res-ok   (make-u8vector B 0))
           (cmass    (make-f32vector E 0.0))
           (fl-f     (fl/ (exact->inexact (fxmax +wrc-bkl-floor-q16+ (fxmin 65535 floor-q16))) 65536.0))
           (km-eff   (fxmax 1 (fxmin K k-min)))
           (sp-used  0))
      ;; 1. Mark all experts on spine row `sp-r` as unconditionally admitted (100% exact).
      (let ((sbase (fx* sp-r K)))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let ((e (u32vector-ref ids-u32 (fx+ sbase k)))
                (w (f32vector-ref ws-f32 (fx+ sbase k))))
            (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
              (when (and (or (fx>= e e2s-len) (fx< (s32vector-ref e2s-s32 e) 0))
                         (fx= (u8vector-ref admit e) 0))
                (u8vector-set! admit e 1)
                (set! sp-used (fx+ sp-used 1)))))))
      ;; 2. Resident-mass-first check + cold voting ONLY for deficit bulk rows (`b != sp-r`).
      (do ((b 0 (fx+ b 1))) ((fx>= b B))
        (unless (fx= b sp-r)
          (let ((base (fx* b K)) (tot 0.0) (rsum 0.0) (rk 0))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                    (w (f32vector-ref ws-f32 (fx+ base k))))
                (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                  (set! tot (fl+ tot w))
                  (when (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                    (set! rsum (fl+ rsum w))
                    (set! rk (fx+ rk 1))))))
            (if (and (fx>= rk km-eff) (fl>= rsum (fl* fl-f tot)))
              (u8vector-set! res-ok b 1)
              (let ((top1-e -1) (top1-w -1.0))
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                        (w (f32vector-ref ws-f32 (fx+ base k))))
                    (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                      (when (fl> w top1-w) (set! top1-w w) (set! top1-e e))
                      (when (and (or (fx>= e e2s-len) (fx< (s32vector-ref e2s-s32 e) 0))
                                 (fx= (u8vector-ref admit e) 0))
                        (f32vector-set! cmass e (fl+ (f32vector-ref cmass e) w))))))
                (when (and (fx>= top1-e 0)
                           (or (fx>= top1-e e2s-len) (fx< (s32vector-ref e2s-s32 top1-e) 0))
                           (fx= (u8vector-ref admit top1-e) 0))
                  (f32vector-set! cmass top1-e (fl+ (f32vector-ref cmass top1-e) (fl* (if (fx= rk 0) 3.0 2.0) top1-w)))))))))
      ;; 3. Greedily admit top `(cold-cap - sp-used)` highest-mass cold experts (`O(cold-cap * E)`).
      (let ((rem-slots (fxmax 0 (fx- cold-cap sp-used)))
            (ad-cnt    sp-used))
        (do ((s 0 (fx+ s 1))) ((fx>= s rem-slots))
          (let ((best-e -1) (best-m 0.0))
            (do ((e 0 (fx+ e 1))) ((fx>= e E))
              (when (fx= (u8vector-ref admit e) 0)
                (let ((m (f32vector-ref cmass e)))
                  (when (fl> m best-m)
                    (set! best-m m)
                    (set! best-e e)))))
            (when (fx>= best-e 0)
              (u8vector-set! admit best-e 1)
              (set! ad-cnt (fx+ ad-cnt 1)))))
      ;; 4. Compact each non-spine row: resident-only when `res-ok[b] == 1`, else
      ;;    `Tier-1 resident U admitted-cold`, strictly enforcing `LCC-3e` Top-1 &
      ;;    bounded-renorm mass floor (`ksum >= fl-f * tot`, NEVER 20x tail amplification!).
      (let ((zw 0) (cd 0) (rp 0) (re 1) (ren? #f)
            (keep-e (make-s32vector K 0))
            (keep-w (make-f32vector K 0.0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (unless (fx= b sp-r)
            (let ((base (fx* b K))
                  (r-only? (not (fx= (u8vector-ref res-ok b) 0)))
                  (kn 0) (dn 0) (ksum 0.0) (tot 0.0)
                  (top1-e -1) (top1-w -1.0) (top1-kept? #f))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                      (w (f32vector-ref ws-f32 (fx+ base k))))
                  (if (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (begin
                      (set! tot (fl+ tot w))
                      (let* ((res? (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0)))
                             (keep? (or res? (and (not r-only?) (not (fx= (u8vector-ref admit e) 0))))))
                        (when (fl> w top1-w) (set! top1-w w) (set! top1-e e) (set! top1-kept? keep?))
                        (if keep?
                          (begin
                            (s32vector-set! keep-e kn e)
                            (f32vector-set! keep-w kn w)
                            (set! kn (fx+ kn 1))
                            (set! ksum (fl+ ksum w)))
                          (set! dn (fx+ dn 1)))))
                    (set! zw (fx+ zw 1)))))
              ;; Protect cold Top-1 on deficit rows (`LCC-3e`) whenever staging budget permits.
              (when (and (not r-only?) (not top1-kept?) (fx>= top1-e 0) (fx< kn K)
                         (or (not (fx= (u8vector-ref admit top1-e) 0))
                             (fx< ad-cnt (fxmin stage-cap (fxmax 12 (fx* 2 cold-cap))))))
                (when (fx= (u8vector-ref admit top1-e) 0)
                  (u8vector-set! admit top1-e 1)
                  (set! ad-cnt (fx+ ad-cnt 1)))
                (s32vector-set! keep-e kn top1-e)
                (f32vector-set! keep-w kn top1-w)
                (set! kn (fx+ kn 1))
                (set! ksum (fl+ ksum top1-w))
                (set! top1-kept? #t)
                (set! dn (fxmax 0 (fx- dn 1))))
              ;; Fail-closed to exact row if kept mass still violates `LCC-3e` floor (`scale > 1 / fl-f`).
              (if (or (fx= dn 0) (not (and (fx> kn 0) (fl>= ksum (fl* fl-f tot)))))
                (set! re (fx+ re 1))
                (let ((scale (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                  (set! cd (fx+ cd dn))
                  (set! rp (fx+ rp 1))
                  (set! ren? #t)
                  (do ((k 0 (fx+ k 1))) ((fx>= k K))
                    (if (fx< k kn)
                      (begin
                        (u32vector-set! ids-u32 (fx+ base k) (s32vector-ref keep-e k))
                        (f32vector-set! ws-f32  (fx+ base k) (fl* (f32vector-ref keep-w k) scale)))
                      (begin
                        (u32vector-set! ids-u32 (fx+ base k) E)
                        (f32vector-set! ws-f32  (fx+ base k) 0.0)))))))))
        (values zw cd rp re ren? cd))))))

;; ---------------------------------------------------------------------------
;; 3b. Tier-1 Resident-First `B = 1` BoundedKl Row Pruning
;; ---------------------------------------------------------------------------

(def (live-b1-resident-first-prune
       (eids : :list)
       (wlst : :list)
       (e2s-s32 : :s32vector)
       (floor-q16 : :fixnum)
       (k-min : :fixnum))
  (let* ((e2s-len (s32vector-length e2s-s32))
         (ins-desc
           (lambda (p acc)
             (let ins ((xs acc))
               (if (or (null? xs) (fl>= (:- (cdr p) :flonum) (:- (cdar xs) :flonum)))
                 (cons p xs)
                 (cons (car xs) (ins (cdr xs))))))))
    (let lp ((es eids) (ws wlst) (res '()) (cold '()) (zw 0) (tot 0.0) (vn 0))
      (if (or (null? es) (null? ws))
        (cond
          ((fx<= vn 0) (values '() '() zw 0 #f))
          ((fx>= floor-q16 65536)
           (let merge ((a res) (b cold) (ke '()) (kw '()))
             (cond
               ((null? a)
                (let lp-b ((xs b) (eacc ke) (wacc kw))
                  (if (null? xs)
                    (values (reverse eacc) (reverse wacc) zw 0 #f)
                    (let ((p (car xs)))
                      (lp-b (cdr xs) (cons (car p) eacc) (cons (cdr p) wacc))))))
               ((null? b)
                (let lp-a ((xs a) (eacc ke) (wacc kw))
                  (if (null? xs)
                    (values (reverse eacc) (reverse wacc) zw 0 #f)
                    (let ((p (car xs)))
                      (lp-a (cdr xs) (cons (car p) eacc) (cons (cdr p) wacc))))))
               ((fl>= (:- (cdar a) :flonum) (:- (cdar b) :flonum))
                (let ((p (car a)))
                  (merge (cdr a) b (cons (car p) ke) (cons (cdr p) kw))))
               (else
                (let ((p (car b)))
                  (merge a (cdr b) (cons (car p) ke) (cons (cdr p) kw)))))))
          (else
           (let* ((fl-f   (fl/ (exact->inexact (fxmax +wrc-bkl-floor-q16+ (fxmin 65535 floor-q16))) 65536.0))
                  (need-w (fl* tot fl-f))
                  (km     (fxmax 1 (fxmin vn k-min)))
                  (ord    (append res cold)))
             (let pick ((xs ord) (kn 0) (ksum 0.0) (ke '()) (kw '()))
               (if (or (null? xs) (and (fx>= kn km) (fl>= ksum need-w)))
                 (let ((dropped (fx- vn kn)))
                   (if (fx<= dropped 0)
                     (values (reverse ke) (reverse kw) zw 0 #f)
                     (let ((sc (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                       (let rev-scale ((ws kw) (out '()))
                         (if (null? ws)
                           (values (reverse ke) out zw dropped #t)
                           (rev-scale (cdr ws) (cons (fl* (:- (car ws) :flonum) sc) out)))))))
                 (let ((p (car xs)))
                   (pick (cdr xs) (fx+ kn 1) (fl+ ksum (:- (cdr p) :flonum))
                         (cons (car p) ke) (cons (cdr p) kw))))))))
        (let ((e (car es)) (w (car ws)))
          (if (and (fixnum? e) (fx>= e 0) (flonum? w) (flfinite? w) (fl> w 0.0))
            (let ((p (cons e w)))
              (if (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))
                (lp (cdr es) (cdr ws) (ins-desc p res) cold zw (fl+ tot w) (fx+ vn 1))
                (lp (cdr es) (cdr ws) res (ins-desc p cold) zw (fl+ tot w) (fx+ vn 1))))
            (lp (cdr es) (cdr ws) res cold (fx+ zw 1) tot vn)))))))

;; ---------------------------------------------------------------------------
;; 4. Multi-Turn Folded-Prefix Stability (`LCP` KV Hit Preservation)
;; ---------------------------------------------------------------------------

(def (live-fold-reuse-cached-prefix?
       (has-cached? : :boolean)
       (prev-mounted-ids : :list)
       (new-seeds : :list)) => :boolean
  (and has-cached?
       (pair? prev-mounted-ids)
       (pair? new-seeds)
       ;; Fast zero-alloc linear scan for small mounted sets (<= 8);
       ;; O(M + N) hash-table index for larger mounted sets.
       (let ((small?
               (let chk ((xs prev-mounted-ids) (n 0))
                 (cond ((null? xs) #t)
                       ((fx>= n 8) #f)
                       (else (chk (cdr xs) (fx+ n 1)))))))
         (if small?
           (let lp ((xs new-seeds))
             (cond
               ((null? xs) #t)
               ((member (car xs) prev-mounted-ids) (lp (cdr xs)))
               (else #f)))
           (let ((seen (make-hash-table test: equal?)))
             (for-each (lambda (id) (hash-put! seen id #t)) prev-mounted-ids)
             (let lp ((xs new-seeds))
               (cond
                 ((null? xs) #t)
                 ((hash-get seen (car xs)) (lp (cdr xs)))
                 (else #f))))))))

;; ---------------------------------------------------------------------------
;; 5. Scale-Invariant Breaker-Harmonic Adaptive Envelope Budget
;; ---------------------------------------------------------------------------

(def (%wrc-isqrt (n : :fixnum)) => :fixnum
  (if (fx<= n 0)
    0
    (let lp ((x n))
      (let ((nx (fxquotient (fx+ x (fxquotient n x)) 2)))
        (if (fx>= nx x) x (lp nx))))))

(def (live-hardware-r-trip-mib (total-ram-mib : :fixnum)) => :fixnum
  (let* ((h   (fxmax 0 total-ram-mib))
         (raw (fx+ 1024 (fx* 28 (%wrc-isqrt h))))
         (lo  (fxquotient h 16))
         (hi  (fxquotient (fx* 40 h) 100))
         (ros (fxmin hi (fxmax lo raw))))
    (fxquotient ros 2)))

(def (live-adaptive-envelope-budget-mib
       (total-ram-mib : :fixnum)
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)
       (clean-share-pct : :fixnum := 76)
       (warn-share-pct : :fixnum := 60)
       (os-safety-floor-mib : :fixnum := 3072)
       (breaker-headroom-mib : :fixnum := 1024)) => :fixnum
  (let ((hcap (fxmax 0 host-uma-cap-mib))
        (flr  (fxmax 0 um2a-floor-mib)))
    (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
      (fxmin hcap flr)
      (let* ((eavail   (fxmax 0 effective-avail-mib))
             (r-trip   (live-hardware-r-trip-mib total-ram-mib))
             (brk-res  (fx+ r-trip (fxmax 512 breaker-headroom-mib)))
             (reserve  (fxmax (fxmax 0 anti-swap-margin-mib)
                              (fxmax (fxmax 2048 os-safety-floor-mib) brk-res)))
             (os-bound (fxmax 0 (fx- eavail reserve)))
             (pct      (if (fx<= kernel-pressure 0)
                         (fxmin 82 (fxmax 50 clean-share-pct))
                         (fxmin 70 (fxmax 40 warn-share-pct))))
             (share    (:- (quotient (* eavail pct) 100) :fixnum))
             (target   (fxmax flr (fxmin share os-bound))))
        (fxmin hcap (fxmin os-bound target))))))

;; ---------------------------------------------------------------------------
;; 6. Zero-Stall Prefill-to-Decode Handoff & Active-Wave Free-Slot Freeze
;; ---------------------------------------------------------------------------

(def (live-handoff-midturn-swap-admissible?
       (shift-armed? : :boolean)
       (floor-q16 : :fixnum)) => :boolean
  (and shift-armed? (fx>= floor-q16 65536)))

(def (live-handoff-free-fill-cap
       (shift-armed? : :boolean)
       (floor-q16 : :fixnum)
       (live-n : :fixnum)
       (lcap : :fixnum)) => :fixnum
  (let ((rem (fxmax 0 (fx- lcap live-n))))
    (if (fx>= floor-q16 65536)
      (if shift-armed?
        (fxmin 6 rem)
        (if (fx> rem 6) (fxmin 4 (fx- rem 6)) (fxmin 2 rem)))
      (if (fx< live-n (fxmin lcap 24))
        (fxmin 2 rem)
        0))))

(def (live-topic-shift-reclaim-admissible?
       (do-shift? : :boolean)
       (floor-q16 : :fixnum)) => :boolean
  (and do-shift? (fx>= floor-q16 65536)))

(def (live-active-wave-free-fill-admissible?
       (pf? : :boolean)
       (raw-hits : :fixnum)
       (live-n : :fixnum)
       (cap : :fixnum)
       (probation-reserve : :fixnum)) => :boolean
  (if (not pf?)
    (fx< live-n (fxmin cap 36))
    (let ((warm-floor (fxmin cap 24)))
      (and (fx< live-n warm-floor)
           (fx>= raw-hits 2)
           (fx< live-n (fxmax (fxquotient cap 2) (fx- cap probation-reserve)))))))

(.def (WaveResidencyConvergenceContract. @ [])
  contract-name: 'wave-residency-convergence
  org-spec: "docs/40-49-specs/41.04-emmu-wave-scheduler-and-hetero-pipeline.org"
  spec-valid?: wave-residency-convergence-spec-valid?
  spec-object-valid?: wave-residency-convergence-spec-object-valid?
  b1-admissible-for-config?: wave-residency-convergence-b1-admissible-for-config?
  compact-for-config!: wave-residency-convergence-compact-for-config!
  coupling-admissible?: live-slab-bridge-coupling-admissible?
  single-cb-admissible?: live-single-cb-b1-cert-admissible?
  envelope-budget-mib: live-adaptive-envelope-budget-mib
  fold-reuse?: live-fold-reuse-cached-prefix?)

(force-object WaveResidencyConvergenceContract.)

(def (wave-residency-convergence-sealed?) => :boolean
  (and (object? WaveResidencyConvergenceContract.)
       (wave-residency-convergence-spec-valid? 75 40 6 512 2 76 60 3072 1024)))
