;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/wave-execution-governor-serving-policy
;;;
;;; Serving-Plane Dense Arena, Non-Blocking Natural-Fork, Residency-Invariant
;;; Shannon Row Pruning, OOPP Chunk Cap, & Quiescent Promotion Policy Laws.
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): pure deterministic decision
;;; algebra, zero I/O, zero C/FFI, re-exported canonically by
;;; `wave-execution-governor-policy.ss`.

(export
  +weg-default-dense-arena-headroom-floor-mib+
  +weg-default-dense-arena-max-idle-swap-mib+
  +weg-default-natural-fork-prewired-min-cap+
  +weg-default-prewired-decode-min-cert-rank+
  +weg-default-warm-hotcore-calib-tokens+
  wave-gov-serving-accel-spec-bounds-valid?
  wave-gov-dense-arena-admissible?
  wave-gov-natural-fork-dispatch-admissible?
  wave-gov-decode-caller-floor-rank
  wave-gov-pdrv-effective-cert-rank
  wave-gov-warm-hotcore-calibration-admissible?
  wave-gov-residency-invariant-row-prune
  wave-gov-residency-invariant-collapse-cert-rank
  wave-gov-oopp-prefill-chunk-cap
  wave-gov-quiescent-promote-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +weg-default-dense-arena-headroom-floor-mib+ 4096)
(def +weg-default-dense-arena-max-idle-swap-mib+ 12288)
(def +weg-default-natural-fork-prewired-min-cap+    40)
(def +weg-default-prewired-decode-min-cert-rank+     1)
(def +weg-default-warm-hotcore-calib-tokens+        48)

(def (wave-gov-serving-accel-spec-bounds-valid?
       (dense-arena-floor-mib : :fixnum)
       (dense-arena-max-idle-swap-mib : :fixnum)
       (natural-fork-prewired-min-cap : :fixnum)
       (prewired-decode-min-cert-rank : :fixnum)) => :boolean
  (and (fx>= dense-arena-floor-mib 2048)
       (fx<= dense-arena-floor-mib 8192)
       (fx>= dense-arena-max-idle-swap-mib 4096)
       (fx<= dense-arena-max-idle-swap-mib 16384)
       (fx>= natural-fork-prewired-min-cap 32)
       (fx<= natural-fork-prewired-min-cap 128)
       (fx>= prewired-decode-min-cert-rank 1)
       (fx<= prewired-decode-min-cert-rank 2)))

;; Healthy-UMA dense packed weight-arena & megakernel admission:
;; admits dense `Q4_0_GPU` + `PersistentMegakernel` packing iff non-MoE, not yet
;; attached, quiescent (`active-turns == 0`), `pressure == 0`, `avail >= est + floor`,
;; and `swap-used < max-idle-swap`.
(def (wave-gov-dense-arena-admissible?
       (has-moe? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum := +weg-default-dense-arena-headroom-floor-mib+)
       (swap-used-mb : :fixnum := 0)
       (pressure-level : :fixnum := 0)
       (max-idle-swap-mb : :fixnum := +weg-default-dense-arena-max-idle-swap-mib+)) => :boolean
  (let ((flr (fxmax 2048 (fxmin 8192 floor-ram-mb)))
        (swm (fxmax 4096 (fxmin 16384 max-idle-swap-mb))))
    (and (not has-moe?)
         (not arena-attached?)
         allow-sync-pack?
         (fx= active-turns 0)
         (fx> est-pack-mb 0)
         (fx= pressure-level 0)
         (fx>= avail-ram-mb (fx+ est-pack-mb flr))
         (fx< swap-used-mb swm))))

;; Non-blocking, envelope-safe parallel multi-cone dispatch gate.
(def (wave-gov-natural-fork-dispatch-admissible?
       (turn-admissible? : :boolean)
       (compiler-ready? : :boolean)
       (prewired-moe? : :boolean)
       (env-cap : :fixnum)
       (pressure-level : :fixnum)
       (min-prewired-cap : :fixnum := +weg-default-natural-fork-prewired-min-cap+)) => :boolean
  (and turn-admissible?
       compiler-ready?
       (or (not prewired-moe?)
           (and (fx= pressure-level 0)
                (fx>= env-cap (fxmax 32 (fxmin 128 min-prewired-cap)))))))

;; Deterministic decode caller-floor certificate rank.
(def (wave-gov-decode-caller-floor-rank
       (prewired-moe? : :boolean)
       (caller-floor-rank : :fixnum)
       (min-prewired-rank : :fixnum := +weg-default-prewired-decode-min-cert-rank+)) => :fixnum
  (let ((c (fxmax 0 (fxmin 2 caller-floor-rank)))
        (m (fxmax 1 (fxmin 2 min-prewired-rank))))
    (if prewired-moe? (fxmax c m) c)))

;; Pre-wired Sparse-MoE slab driver effective certificate rank.
(def (wave-gov-pdrv-effective-cert-rank
       (floor-rank : :fixnum)
       (high-surprisal? : :boolean)) => :fixnum
  (cond
    ((fx>= floor-rank 2) 2)
    ((fx= floor-rank 1)  1)
    (high-surprisal?     1)
    (else                0)))

;; Quiescent `/v1/models/warm` Hot-Core Zipfian calibration gate.
(def (wave-gov-warm-hotcore-calibration-admissible?
       (prewired-moe? : :boolean)
       (was-warm? : :boolean)
       (active-turns : :fixnum)
       (live-hot-slots : :fixnum)
       (pressure-level : :fixnum)
       (calib-tokens : :fixnum := +weg-default-warm-hotcore-calib-tokens+)) => :boolean
  (and prewired-moe?
       (not was-warm?)
       (fx= active-turns 0)
       (fx= live-hot-slots 0)
       (fx= pressure-level 0)
       (fx>= calib-tokens 16)
       (fx<= calib-tokens 64)))

;; Cache-Residency-Invariant Shannon Rate-Distortion Top-M Row Cutoff:
;; pure function of `(eids, ws, floor-q16, k-min)` with zero dependence on Tier-1
;; cache contents, conserving exact L1 mass (`sum(w') == sum(w)`).
(def (%weg-insert-desc (pr : :pair) (xs : :list)) => :list
  (if (or (null? xs) (fl>= (:- (cdr pr) :flonum) (:- (cdar xs) :flonum)))
    (cons pr xs)
    (cons (car xs) (%weg-insert-desc pr (cdr xs)))))

(def (wave-gov-residency-invariant-row-prune
       (eids : :list) (ws : :list) (floor-q16 : :fixnum) (k-min : :fixnum))
  (let lp ((es eids) (wl ws) (valid '()) (zw 0) (tot 0.0))
    (if (or (null? es) (null? wl))
      (let* ((ord (reverse valid))
             (nv  (length ord))
             (km  (fxmax 1 (fxmin nv k-min))))
        (cond
          ((or (fx<= nv 0) (fl<= tot 0.0)) (values '() '() zw 0 #f))
          ((or (fx>= floor-q16 65536) (fx<= nv km))
           (values (map car ord) (map cdr ord) zw 0 (fx> zw 0)))
          (else
           (let* ((sorted (let slp ((r ord) (acc '())) (if (null? r) acc (slp (cdr r) (%weg-insert-desc (car r) acc)))))
                  (tgt    (fl* tot (fl/ (exact->inexact (fxmax 1 floor-q16)) 65536.0))))
             (let klp ((r sorted) (k 0) (ks 0.0) (ke '()) (kw '()))
               (if (or (null? r) (and (fx>= k km) (fl>= ks tgt)))
                 (let* ((cd (fx- nv k)) (sc (if (fl> ks 0.0) (fl/ tot ks) 1.0))
                        (rn? (or (fx> cd 0) (fx> zw 0)))
                        (fk  (reverse ke))
                        (fw  (if (fx> cd 0) (map (lambda (w) (fl* (:- w :flonum) sc)) (reverse kw)) (reverse kw))))
                   (values fk fw zw cd rn?))
                 (klp (cdr r) (fx+ k 1) (fl+ ks (:- (cdar r) :flonum)) (cons (caar r) ke) (cons (cdar r) kw))))))))
      (let ((e (car es)) (w (car wl)))
        (if (and (fixnum? e) (fx>= e 0) (flonum? w) (flfinite? w) (fl> w 0.0))
          (lp (cdr es) (cdr wl) (cons (cons e w) valid) zw (fl+ tot w))
          (lp (cdr es) (cdr wl) valid (fx+ zw 1) tot))))))

;; Residency-invariant collapse certificate rank.
(def (wave-gov-residency-invariant-collapse-cert-rank
       (prewired-moe? : :boolean)
       (residency-invariant-prune? : :boolean)
       (caller-floor-rank : :fixnum)
       (min-prewired-rank : :fixnum := +weg-default-prewired-decode-min-cert-rank+)) => :fixnum
  (if (and prewired-moe? residency-invariant-prune?)
    (fxmax 0 (fxmin 2 caller-floor-rank))
    (wave-gov-decode-caller-floor-rank prewired-moe? caller-floor-rank min-prewired-rank)))

;; UMA-bounded OOPP prefill chunk cap.
(def (wave-gov-oopp-prefill-chunk-cap
       (prewired-moe? : :boolean)
       (nominal? : :boolean)
       (prompt-tokens : :fixnum)) => :fixnum
  (if (not nominal?)
    64
    (let ((hi (if prewired-moe? 256 512)))
      (fxmax 64 (fxmin hi (fxmax 64 prompt-tokens))))))

;; Quiescent turn-boundary Tier-1 Hot-Core promotion gate.
(def (wave-gov-quiescent-promote-admissible?
       (prewired-moe? : :boolean)
       (active-turns : :fixnum)
       (pressure-level : :fixnum)) => :boolean
  (and prewired-moe? (fx= active-turns 0) (fx= pressure-level 0)))
