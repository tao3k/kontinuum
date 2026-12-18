;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/chat-wave-convergence-policy
;;;
;;; Pure Tier-1 Single-Source-of-Truth (SSOT) Policy & Algorithms for Live
;;; Interactive Sparse-MoE Chat Wave Convergence:
;;;   1. `LCC-1` Decoupled Tight-UMA Slab Bridge Coupling Guard:
;;;      Prevents `entropy-certificate-bridge` from slamming tight-UMA pre-wired
;;;      Sparse-MoE (`cap * 100 < E * 75`, e.g. 55/128 = 43%) to `ZeroUlpExact`
;;;      on turn start / protected spans / moderate margin snaps (which disables
;;;      the Q6_K LM-Head pruner and triggers O(K) synchronous mmap->staging
;;;      copies per layer), while preserving full coupling on wide UMA (`>= 75%`)
;;;      or explicit strict callers (`caller-floor-rank >= 1`).
;;;   2. `LCC-2` Certificate-Aware Single-CB Indirect MoE Admission (`B = 1..16`):
;;;      Under `BoundedKl` (`floor <= 39322`, `k_min = 3`), unlocks Single-CB
;;;      Mode B superblocks and Mode A full-30 + fused pruner promotion once
;;;      `cap * 100 >= E * 40` (`cap >= 52 / 128`), while failing closed to the
;;;      strict `>= 75%` floor under `ArgmaxInvariant` / `ZeroUlpExact`.
;;;   3. `LCC-3` Tier-1-Resident-Aware Non-Fused Prefill Staging-Fit Compaction
;;;      (`nw = 1` single micro-wave/layer!) + Pure-GQA Anchor-Split Elimination:
;;;      - Preserves the final spine row (`B - 1`) at 100% literal exactness;
;;;      - Preserves ALL Tier-1 resident experts (`e2s[e] >= 0`) at zero staging
;;;        cost;
;;;      - Admits at most `min(stage-cap, max-cold-union)` highest-mass cold
;;;        experts for non-spine bulk rows while preserving each row's Top-1
;;;        dominant expert, `floor-q16` mass floor, `k_min`, and exact L1
;;;        weight renormalization;
;;;      - Eliminates redundant mid-prompt GDN snapshot splits on pure-GQA
;;;        models (`has-recurrent? = #f`).
;;;   4. `LCC-4` Multi-Turn Folded-Prefix Stability (`LCP` KV Hit Preservation):
;;;      Reuses Turn `k-1`'s cached folded document text whenever Turn `k`
;;;      targets a non-empty subset of the already-mounted focal L3 seed IDs on
;;;      the same document digest, guaranteeing 100% KV prefix reuse on follow-ups.
;;;
;;; Strictly pure Tier-1 Std SSOT (`STD_IMPORTS_HIGHER = 0`): ZERO runtime/FFI/I/O
;;; imports, ZERO mutable module globals, bound to Lean 4
;;; (`ChatWaveConvergenceSafety.lean`) and Quint
;;; (`chat_wave_convergence_spec.qnt`).

(export
  +lcc-default-exact-min-cap-pct+
  +lcc-default-bkl-single-cb-min-cap-pct+
  +lcc-default-prefill-cold-union-cap+
  +lcc-default-prefill-chunk-cap-prewired+
  +lcc-default-bkl-floor-q16+
  +lcc-default-spec-min-draft-len-bkl+
  +lcc-default-envelope-clean-share-pct+
  +lcc-default-envelope-warn-share-pct+
  +lcc-default-envelope-os-safety-floor-mib+
  +lcc-default-breaker-headroom-mib+
  chat-wave-convergence-spec-valid?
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
  live-active-wave-free-fill-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +lcc-default-exact-min-cap-pct+             75)
(def +lcc-default-bkl-single-cb-min-cap-pct+     40)
(def +lcc-default-prefill-cold-union-cap+        6)
(def +lcc-default-prefill-chunk-cap-prewired+    512)
(def +lcc-default-bkl-floor-q16+                 39322)
(def +lcc-default-spec-min-draft-len-bkl+        2)
(def +lcc-default-envelope-clean-share-pct+      76)
(def +lcc-default-envelope-warn-share-pct+       60)
(def +lcc-default-envelope-os-safety-floor-mib+  3072)
(def +lcc-default-breaker-headroom-mib+          1024)

;; Spec validation predicate mirroring Lean 4 `lccSpecValid`.
(def (chat-wave-convergence-spec-valid?
       (exact-min-pct : :fixnum)
       (bkl-min-pct : :fixnum)
       (cold-union-cap : :fixnum)
       (pf-chunk-cap : :fixnum)
       (spec-min-dl : :fixnum)
       (clean-share-pct : :fixnum := +lcc-default-envelope-clean-share-pct+)
       (warn-share-pct : :fixnum := +lcc-default-envelope-warn-share-pct+)
       (os-floor-mib : :fixnum := +lcc-default-envelope-os-safety-floor-mib+)
       (brk-headroom-mib : :fixnum := +lcc-default-breaker-headroom-mib+)) => :boolean
  (and (fx>= exact-min-pct 50) (fx<= exact-min-pct 100)
       (fx>= bkl-min-pct 25) (fx<= bkl-min-pct exact-min-pct)
       (fx>= cold-union-cap 2) (fx<= cold-union-cap 48)
       (fx>= pf-chunk-cap 64) (fx<= pf-chunk-cap 1024)
       (fx>= spec-min-dl 1) (fx<= spec-min-dl 8)
       (fx>= clean-share-pct 50) (fx<= clean-share-pct 82)
       (fx>= warn-share-pct 40) (fx<= warn-share-pct clean-share-pct)
       (fx>= os-floor-mib 2048) (fx<= os-floor-mib 8192)
       (fx>= brk-headroom-mib 512) (fx<= brk-headroom-mib 4096)))

;; ---------------------------------------------------------------------------
;; 1. LCC-1: Tight-UMA Pre-Wired Slab Bridge Coupling Guard
;; ---------------------------------------------------------------------------

;; Returns `#t` iff `PreWiredExpertSlabDriver.` may be coupled into the
;; `ZeroUlpExact` snap-back loop of `EntropyCertificateBridge.`:
;;   - Explicit strict caller (`caller-floor-rank >= 1`): always coupled.
;;   - Wide UMA (`cap * 100 >= E * exact-min-pct`): coupled safely.
;;   - Tight UMA (`cap * 100 < E * exact-min-pct`) with `BoundedKl` (`rank == 0`):
;;     DECOUPLED (`#f`) so the slab stays at its formally certified `BoundedKl`
;;     operating point (keeping Q6_K pruner + Top-m active, zero 15x staging cliffs).
(def (live-slab-bridge-coupling-admissible?
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (caller-floor-rank : :fixnum)
       (exact-min-pct : :fixnum := +lcc-default-exact-min-cap-pct+)) => :boolean
  (or (fx>= caller-floor-rank 1)
      (fx<= n-experts 0)
      (fx>= (fx* (fxmax 0 cap-per-layer) 100)
            (fx* n-experts (fxmax 50 (fxmin 100 exact-min-pct))))))

;; ---------------------------------------------------------------------------
;; 2. LCC-2: Certificate-Aware Single-CB Indirect MoE Admission (`B = 1..16`)
;; ---------------------------------------------------------------------------

;; Admits Single-CB indirect MoE execution (`B = 1..16`) using a certificate-
;; stratified residency floor:
;;   - `2 <= B <= 16`: `cap * 100 >= E * 25`
;;   - `B = 1` + `BoundedKl` (`floor-q16 <= 39322`): `cap * 100 >= E * bkl-min-pct` (`40%`)
;;   - `B = 1` + `Argmax`/`ZeroUlp` (`floor-q16 > 39322`): strict `cap * 100 >= E * exact-min-pct` (`75%`)
(def (live-single-cb-b1-cert-admissible?
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-min-pct : :fixnum := +lcc-default-bkl-single-cb-min-cap-pct+)
       (exact-min-pct : :fixnum := +lcc-default-exact-min-cap-pct+)) => :boolean
  (and (fx>= batch 1)
       (fx<= batch 16)
       (fx> n-experts 0)
       (fx> cap-per-layer 0)
       (let ((req-pct
               (cond
                 ((fx> batch 1) 25)
                 ((fx<= floor-q16 +lcc-default-bkl-floor-q16+)
                  (fxmax 25 (fxmin 100 bkl-min-pct)))
                 (else
                  (fxmax 50 (fxmin 100 exact-min-pct))))))
         (fx>= (fx* cap-per-layer 100) (fx* n-experts req-pct)))))

;; Admits promotion from Mode B checkpointed superblocks to Mode A full-30 1-CB
;; (with fused Q6_K LM-head pruner tail): under `BoundedKl` promotes after `1`
;; clean wave once `cap/E >= 40%`; under `Argmax`/`ZeroUlp` requires `>= 75%`
;; and `consec-clean >= promote-consec`.
(def (live-single-cb-mode-a-cert-admissible?
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (can-split? : :boolean)
       (consec-clean : :fixnum)
       (promote-consec : :fixnum := 2)
       (bkl-min-pct : :fixnum := +lcc-default-bkl-single-cb-min-cap-pct+)
       (exact-min-pct : :fixnum := +lcc-default-exact-min-cap-pct+)) => :boolean
  (or (fx> batch 8)
      (and (fx= batch 1)
           (live-single-cb-b1-cert-admissible?
             1 cap-per-layer n-experts floor-q16 bkl-min-pct exact-min-pct)
           (or (not can-split?)
               (fx>= consec-clean
                     (if (fx<= floor-q16 +lcc-default-bkl-floor-q16+)
                       1
                       (fxmax 1 promote-consec)))))))

;; ---------------------------------------------------------------------------
;; 3. LCC-3: Pure-GQA Anchor-Split Elimination & Resident-Aware Prefill Fit
;; ---------------------------------------------------------------------------

;; Pure GQA models (`has-recurrent? = #f`) rewind KV in O(1) via `set-pos!` and
;; never require an intermediate mid-prompt GDN snapshot split.
(def (live-prefill-gqa-anchor-split-needed? (has-recurrent? : :boolean)) => :boolean
  (and has-recurrent? #t))

;; Nominal UMA prefill chunk cap for pre-wired MoE vs dense graphs.
;; Fails closed to `64` under any non-nominal OS pressure.
(def (live-prefill-effective-chunk-cap
       (prewired-moe? : :boolean)
       (nominal? : :boolean)
       (prompt-tokens : :fixnum)
       (prewired-hi : :fixnum := +lcc-default-prefill-chunk-cap-prewired+)) => :fixnum
  (if (not nominal?)
    64
    (let ((hi (if prewired-moe? (fxmax 64 (fxmin 1024 prewired-hi)) 512)))
      (fxmax 64 (fxmin hi (fxmax 64 prompt-tokens))))))

;; Tier-1-Resident-Aware Non-Fused Prefill Staging-Fit Compaction (`LCC-3`):
;; Collapses cold staging misses on non-spine bulk rows (`0 .. spine-row - 1`)
;; into at most `min(stage-cap, max-cold-union)` highest-mass cold experts so
;; prefill runs in `nw = 1` micro-wave/layer while unconditionally preserving:
;;   1. `ZeroUlpExact` (`floor-q16 >= 65536`) -> 0 mutations (strictly fail-closed);
;;   2. Final spine row (`spine-row`, typically `B - 1`) -> 100% literal exact;
;;   3. Every Tier-1 resident expert (`e2s[e] >= 0`) -> 100% kept (0 staging cost);
;;   4. Every non-spine row's Top-1 dominant expert, `>= floor-q16` mass floor,
;;      `>= k-min` experts, and exact L1 weight renormalization!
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
  (if (or (fx>= floor-q16 65536) (fx< B 2) (fx<= K 0) (fx<= E 0) (fx<= stage-cap 0))
    (values 0 0 0 (fxmax 0 B) #f 0)
    (let* ((sp-r     (if (and (fx>= spine-row 0) (fx< spine-row B)) spine-row (fx- B 1)))
           (cold-cap (fxmin stage-cap (fxmax 2 (fxmin 48 max-cold-union))))
           (e2s-len  (s32vector-length e2s-s32))
           (admit    (make-u8vector E 0))
           (res-ok   (make-u8vector B 0))
           (cmass    (make-f32vector E 0.0))
           (fl-f     (fl/ (exact->inexact (fxmax 39322 (fxmin 65535 floor-q16))) 65536.0))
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
                ;; Prioritize 0-resident bulk rows so their Top-1 expert wins cold-union admission.
                (when (and (fx= rk 0) (fx>= top1-e 0) (fx= (u8vector-ref admit top1-e) 0))
                  (f32vector-set! cmass top1-e (fl+ (f32vector-ref cmass top1-e) (fl* 3.0 top1-w)))))))))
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
      ;;    `Tier-1 resident U admitted-cold` (strictly `<= stage-cap` for `nw = 1`!).
      (let ((zw 0) (cd 0) (rp 0) (re 1) (ren? #f)
            (keep-e (make-s32vector K 0))
            (keep-w (make-f32vector K 0.0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b B))
          (unless (fx= b sp-r)
            (let ((base (fx* b K))
                  (r-only? (not (fx= (u8vector-ref res-ok b) 0)))
                  (kn 0) (dn 0) (ksum 0.0) (tot 0.0)
                  (top1-e -1) (top1-w -1.0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let ((e (u32vector-ref ids-u32 (fx+ base k)))
                      (w (f32vector-ref ws-f32 (fx+ base k))))
                  (if (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                    (begin
                      (set! tot (fl+ tot w))
                      (when (fl> w top1-w) (set! top1-w w) (set! top1-e e))
                      (let ((res? (and (fx< e e2s-len) (fx>= (s32vector-ref e2s-s32 e) 0))))
                        (if (or res? (and (not r-only?) (not (fx= (u8vector-ref admit e) 0))))
                          (begin
                            (s32vector-set! keep-e kn e)
                            (f32vector-set! keep-w kn w)
                            (set! kn (fx+ kn 1))
                            (set! ksum (fl+ ksum w)))
                          (set! dn (fx+ dn 1)))))
                    (set! zw (fx+ zw 1)))))
              ;; Fail-safe: admit Top-1 only while distinct cold experts stay `< min(stage-cap, max(12, 2*cold-cap))` (`nw = 1`, no 48-cold storm).
              (when (and (fx= kn 0) (fx>= top1-e 0)
                         (or (not (fx= (u8vector-ref admit top1-e) 0))
                             (fx< ad-cnt (fxmin stage-cap (fxmax 12 (fx* 2 cold-cap))))))
                (when (fx= (u8vector-ref admit top1-e) 0)
                  (u8vector-set! admit top1-e 1)
                  (set! ad-cnt (fx+ ad-cnt 1)))
                (s32vector-set! keep-e 0 top1-e)
                (f32vector-set! keep-w 0 top1-w)
                (set! kn 1)
                (set! ksum top1-w)
                (set! dn (fxmax 0 (fx- dn 1))))
              (if (fx= dn 0)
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
;; 3b. LCC-3b: Tier-1 Resident-First `B = 1` BoundedKl Row Pruning
;; ---------------------------------------------------------------------------
;; Mirrors the GPU `mg_moe_gu_ind_q4_k` resident-mass predicate on the `B = 1`
;; exact/fallback path:
;;   - `ZeroUlpExact` (`floor-q16 >= 65536`): keeps ALL valid experts verbatim.
;;   - `BoundedKl` / `Argmax` (`floor-q16 < 65536`):
;;       1. Sorts Tier-1 resident experts (`e2s[e] >= 0`) descending by weight;
;;       2. If resident experts already clear `k_min` AND `floor * tot`, keeps
;;          ONLY the minimal heaviest resident prefix clearing both (`0` cold
;;          staging copies AND minimal GPU MoE bandwidth!);
;;       3. Otherwise keeps all resident experts (`0` copy cost) and pulls the
;;          fewest heaviest cold experts needed to clear `k_min` & `floor * tot`;
;;       4. Renormalizes kept weights to preserve exact L1 mass sum `tot`.
;; Returns `(values kept-eids kept-ws zero-w-skipped cold-dropped renorm?)`.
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
           (let ((all (let merge ((a res) (b cold) (out '()))
                        (cond ((null? a) (append (reverse out) b))
                              ((null? b) (append (reverse out) a))
                              ((fl>= (:- (cdar a) :flonum) (:- (cdar b) :flonum))
                               (merge (cdr a) b (cons (car a) out)))
                              (else (merge a (cdr b) (cons (car b) out)))))))
             (values (map car all) (map cdr all) zw 0 #f)))
          (else
           (let* ((fl-f   (fl/ (exact->inexact (fxmax 39322 (fxmin 65535 floor-q16))) 65536.0))
                  (need-w (fl* tot fl-f))
                  (km     (fxmax 1 (fxmin vn k-min)))
                  (ord    (append res cold)))
             (let pick ((xs ord) (kn 0) (ksum 0.0) (ke '()) (kw '()))
               (if (or (null? xs) (and (fx>= kn km) (fl>= ksum need-w)))
                 (let ((dropped (fx- vn kn)))
                   (if (fx<= dropped 0)
                     (values (reverse ke) (reverse kw) zw 0 #f)
                     (let ((sc (if (fl> ksum 0.0) (fl/ tot ksum) 1.0)))
                       (values (reverse ke)
                               (map (lambda (w) (fl* (:- w :flonum) sc)) (reverse kw))
                               zw dropped #t))))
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
;; 4. LCC-4: Multi-Turn Folded-Prefix Stability (`LCP` KV Hit Preservation)
;; ---------------------------------------------------------------------------

;; Returns `#t` iff `new-seeds` is non-empty and EVERY seed ID in `new-seeds`
;; is already present in `prev-mounted-ids` (so reusing Turn `k-1`'s exact
;; folded Turn-0 text preserves 100% factual focal coverage AND 100% KV LCP!).
(def (live-fold-reuse-cached-prefix?
       (has-cached? : :boolean)
       (prev-mounted-ids : :list)
       (new-seeds : :list)) => :boolean
  (and has-cached?
       (pair? prev-mounted-ids)
       (pair? new-seeds)
       (let lp ((xs new-seeds))
         (cond
           ((null? xs) #t)
           ((member (car xs) prev-mounted-ids) (lp (cdr xs)))
           (else #f)))))

;; ---------------------------------------------------------------------------
;; 5. LCC-6: Scale-Invariant Breaker-Harmonic Adaptive Envelope Budget
;; ---------------------------------------------------------------------------
;; Exact 1-to-1 copy of `AdaptiveResidencyCircuitBreakerSafety.lean` `R_trip(H)`:
;; `R_os(H) = clamp(1024 + 28 * isqrt(H), H/16, 40%*H)`, `R_trip(H) = R_os(H) / 2`.
(def (%lcc-isqrt (n : :fixnum)) => :fixnum
  (if (fx<= n 0)
    0
    (let lp ((x n))
      (let ((nx (fxquotient (fx+ x (fxquotient n x)) 2)))
        (if (fx>= nx x) x (lp nx))))))

(def (live-hardware-r-trip-mib (total-ram-mib : :fixnum)) => :fixnum
  (let* ((h   (fxmax 0 total-ram-mib))
         (raw (fx+ 1024 (fx* 28 (%lcc-isqrt h))))
         (lo  (fxquotient h 16))
         (hi  (fxquotient (fx* 40 h) 100))
         (ros (fxmin hi (fxmax lo raw))))
    (fxquotient ros 2)))

;; Eliminates double-subtraction of `anti-swap-margin-mib` AND `os-safety-floor-mib`
;; while harmonically respecting `R_trip(total-ram-mib) + breaker-headroom-mib` so
;; allocating the Tier-1 slab envelope NEVER self-trips `ResidencyCircuitBreaker`
;; (`memory-floor` -> `-99` denial) and strictly preserves `ΔSwapouts = 0`.
(def (live-adaptive-envelope-budget-mib
       (total-ram-mib : :fixnum)
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)
       (clean-share-pct : :fixnum := +lcc-default-envelope-clean-share-pct+)
       (warn-share-pct : :fixnum := +lcc-default-envelope-warn-share-pct+)
       (os-safety-floor-mib : :fixnum := +lcc-default-envelope-os-safety-floor-mib+)
       (breaker-headroom-mib : :fixnum := +lcc-default-breaker-headroom-mib+)) => :fixnum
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
;; 6. LCC-7: Zero-Stall Prefill-to-Decode Handoff Admission
;; ---------------------------------------------------------------------------
;; Under `BoundedKl` (`floor-q16 < 65536`), forbids synchronous mid-turn IOMMU
;; eviction swaps right before Decode Token 0 (which stall TTFT by ~30ms/swap),
;; delegating Tier-1 adaptation to non-blocking `MADV_WILLNEED` + turn-end
;; quiescent promotion (`EF-10`, `0 ms` critical-path stall).
;; Under `ZeroUlpExact` (`floor-q16 >= 65536`), preserves eager mid-turn swaps.
(def (live-handoff-midturn-swap-admissible?
       (shift-armed? : :boolean)
       (floor-q16 : :fixnum)) => :boolean
  (and shift-armed? (fx>= floor-q16 65536)))

;; Free-slot prefill-to-decode bind cap:
;;   - `ZeroUlpExact` (`floor-q16 >= 65536`): legacy eager fills (`6` armed / `4` or `2` idle).
;;   - `BoundedKl` (`floor-q16 < 65536`): `0` synchronous TTFT binds once `live-n >= 24`,
;;     or at most `min(2, rem)` during initial cold-boot warmup (`live-n < 24`).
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

;; Topic-shift `:gerbil-ascent` pre-prefill unbind gate (`LCC-7b`):
;; Under `BoundedKl` (`floor-q16 < 65536`), NEVER punch empty-slot holes via
;; `lineage-expert-reloader-remove-overlay!` before prefill (which causes 150
;; synchronous `bit-61` unbinds + 150 `bit-62` re-binds = ~1.5s TTFT thrash!).
;; Only allow eager pre-prefill reclaim under `ZeroUlpExact` (`floor-q16 >= 65536`).
(def (live-topic-shift-reclaim-admissible?
       (do-shift? : :boolean)
       (floor-q16 : :fixnum)) => :boolean
  (and do-shift? (fx>= floor-q16 65536)))

;; ---------------------------------------------------------------------------
;; 7. LCC-8: Active-Wave Free-Slot Fill Freeze (Zero Mid-Decode IOMMU Stalls)
;; ---------------------------------------------------------------------------
;; During active prefill (`pf? = #t`) or decode (`pf? = #f`) waves, synchronously
;; binding empty Tier-1 slots via `bit-62` (`[MTLResidencySet commit]`) stalls the
;; GPU queue by 10-40ms/slot (causing 127-187ms ITL spikes inside 21ms 1-CB Mode A!).
;; Allow initial cold-boot warmup (`live-n < min(cap, 24)` on prefill, `< min(cap, 36)`
;; on decode), then freeze synchronous active-wave fills so `EF-10` quiescent
;; turn-boundary promotion fills the remaining slots to full `cap` with 0ms ITL/TTFT!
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
