;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 38 (`HC-1a..1e`): Holographic Branch-KV Closure,
;;; Context-Scoped Trace-JIT Co-Routing, Zero-Thrash Rate-Capped MoE Promotion
;;; & High-Occupancy Grouped `Q4_0` Tiling
;;; (`std/lease/holographic-branch-corouting-closure.ss`).
;;;
;;; Pure-Scheme SSOT (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO model/token
;;; hardcodes), 1-to-1 executable reflection of:
;;;   - `dev/proofs/lean/InferenceContextSystem/HolographicBranchCoRoutingClosureSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsHolographicBranchCoRoutingClosureSpec.lean`

(import (only-in :clan/poo/object .o))

(export
  +hc-max-cached-branches+
  +hc-max-cache-bytes+
  +hc-max-promotes-per-layer-wave+
  +hc-max-promotes-per-wave+
  +hc-min-persist-decode-waves+
  +hc-min-promotion-hyst+
  +hc-max-moe-wave-width+
  +hc-max-moe-learn-span+
  +hc-affinity-topk-per-layer+
  +hc-high-occ-warps+
  (struct-out hc-branch-kv-key)
  hc-branch-kv-key=?
  hc-branch-kv-key->string
  hc-branch-cache-lookup-admissible?
  hc-branch-cache-inv?
  hc-branch-cache-plan-lru-evictions
  (struct-out hc-scoped-trace-key)
  hc-scoped-trace-mix-u64
  hc-scoped-trace-lookup-admissible?
  hc-moe-wave-cap
  hc-decide-cold-expert-action
  hc-affinity-trim-topk
  hc-high-occ-row-grid-x
  HolographicBranchCoRoutingClosurePolicy.)

;; ============================================================================
;; 1. Constitutional Constants (`HolographicBranchCoRoutingClosureSafety.lean`)
;; ============================================================================

(def +hc-max-cached-branches+         8)
(def +hc-max-cache-bytes+             268435456) ;; 256 MiB bounded UMA cache ceiling
(def +hc-max-promotes-per-layer-wave+ 1)
(def +hc-max-promotes-per-wave+       4)
(def +hc-min-persist-decode-waves+    2)
(def +hc-min-promotion-hyst+          6)
(def +hc-max-moe-wave-width+          16)
(def +hc-max-moe-learn-span+          15)
(def +hc-affinity-topk-per-layer+     8)
(def +hc-high-occ-warps+              4)

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

;; ============================================================================
;; 2. Theorem `HC-1a`: Epoch-, Fold-Mask-, & Cert-Isolated Multi-Branch KV Cache
;; ============================================================================

(defstruct hc-branch-kv-key
  ((cut-digest       : :integer)
   (fold-mask-digest : :integer)
   (corpus-epoch     : :fixnum)
   (cert-digest      : :integer))
  transparent: #t
  final: #t)

(def (hc-branch-kv-key=? (a : hc-branch-kv-key) (b : hc-branch-kv-key)) => :boolean
  (and (= (hc-branch-kv-key-cut-digest a)       (hc-branch-kv-key-cut-digest b))
       (= (hc-branch-kv-key-fold-mask-digest a) (hc-branch-kv-key-fold-mask-digest b))
       (fx= (hc-branch-kv-key-corpus-epoch a)   (hc-branch-kv-key-corpus-epoch b))
       (= (hc-branch-kv-key-cert-digest a)      (hc-branch-kv-key-cert-digest b))))

(def (hc-branch-kv-key->string (k : hc-branch-kv-key)) => :string
  (string-append
    (number->string (hc-branch-kv-key-cut-digest k) 16) ":"
    (number->string (hc-branch-kv-key-fold-mask-digest k) 16) ":"
    (number->string (hc-branch-kv-key-corpus-epoch k)) ":"
    (number->string (hc-branch-kv-key-cert-digest k) 16)))

;; Exact Lean `hcBranchCacheLookupAdmissible` (`HC-1a` + `RED-NEG-HC-1/2`).
(def (hc-branch-cache-lookup-admissible?
       (stored-key : hc-branch-kv-key)
       (req-key : hc-branch-kv-key)
       (live-epoch : :fixnum)
       (tok-len : :fixnum)) => :boolean
  (and (hc-branch-kv-key=? stored-key req-key)
       (fx= (hc-branch-kv-key-corpus-epoch stored-key) live-epoch)
       (fx> tok-len 0)))

;; Exact Lean `hcBranchCacheInv` (`HC-1a` + `RED-NEG-HC-3`).
(def (hc-branch-cache-inv?
       (live-count : :fixnum) (live-bytes : :integer)
       (max-branches : :fixnum) (max-bytes : :integer)
       (alloc-bundles : :fixnum) (freed-bundles : :fixnum)) => :boolean
  (and (fx>= live-count 0)
       (fx<= live-count max-branches)
       (>= live-bytes 0)
       (<= live-bytes max-bytes)
       (fx= (fx+ freed-bundles live-count) alloc-bundles)))

;; Plan ordered LRU evictions (given `lru-entries` = list of `(id . bytes)` oldest-first)
;; to make room for `add-bytes` under `(max-branches, max-bytes)`.
;; Returns `(values admit? evict-ids remaining-bytes)`.
(def (hc-branch-cache-plan-lru-evictions
       (lru-entries : :list)
       (live-count : :fixnum) (live-bytes : :integer)
       (add-bytes : :integer)
       (max-branches : :fixnum) (max-bytes : :integer))
  (if (or (<= add-bytes 0) (> add-bytes max-bytes) (fx<= max-branches 0))
    (values #f '() live-bytes)
    (let lp ((xs lru-entries) (cnt live-count) (byt live-bytes) (ev '()))
      (if (and (fx<= (fx+ cnt 1) max-branches)
               (<= (+ byt add-bytes) max-bytes))
        (values #t (reverse ev) byt)
        (if (null? xs)
          (values #f (reverse ev) byt)
          (let* ((item (car xs))
                 (eid  (car item))
                 (eb   (cdr item)))
            (lp (cdr xs)
                (fxmax 0 (fx- cnt 1))
                (max 0 (- byt eb))
                (cons eid ev))))))))

;; ============================================================================
;; 3. Theorem `HC-1b`: Context-Scoped Holographic Trace-JIT & `W=16` MoE Unlock
;; ============================================================================

(defstruct hc-scoped-trace-key
  ((corpus-epoch : :fixnum)
   (cut-digest   : :integer)
   (query-digest : :integer)
   (anchor-hash  : :integer))
  transparent: #t
  final: #t)

;; Pure structural 60-bit FNV-1a mix for `(corpus-epoch, cut-digest, query-digest)`.
(def (hc-scoped-trace-mix-u64
       (corpus-epoch : :fixnum) (cut-digest : :integer) (query-digest : :integer)) => :integer
  (let* ((m60 #x0FFFFFFFFFFFFFFF)
         (h0  (bitwise-and (bitwise-xor #x14650FB0739D0383 (abs corpus-epoch)) m60))
         (h1  (bitwise-and (* (bitwise-xor h0 (bitwise-and (abs cut-digest) m60)) 1099511628211) m60))
         (h2  (bitwise-and (* (bitwise-xor h1 (bitwise-and (abs query-digest) m60)) 1099511628211) m60)))
    h2))

;; Exact Lean `hcScopedTraceLookupAdmissible` (`HC-1b` + `RED-NEG-HC-4/5`).
(def (hc-scoped-trace-lookup-admissible?
       (stored : hc-scoped-trace-key)
       (req : hc-scoped-trace-key)
       (live-epoch : :fixnum)) => :boolean
  (and (fx= (hc-scoped-trace-key-corpus-epoch stored) (hc-scoped-trace-key-corpus-epoch req))
       (= (hc-scoped-trace-key-cut-digest stored)     (hc-scoped-trace-key-cut-digest req))
       (= (hc-scoped-trace-key-query-digest stored)   (hc-scoped-trace-key-query-digest req))
       (= (hc-scoped-trace-key-anchor-hash stored)    (hc-scoped-trace-key-anchor-hash req))
       (fx= (hc-scoped-trace-key-corpus-epoch stored) live-epoch)))

;; Exact Lean `hcMoeWaveCap` (`HC-1b`): unlocks `W = 16` on verified scoped hit or hot streak!
(def (hc-moe-wave-cap
       (has-moe? : :boolean)
       (hot-or-scoped-hit? : :boolean)
       (room : :fixnum)) => :fixnum
  (let ((cap (if has-moe?
               (if hot-or-scoped-hit? +hc-max-moe-wave-width+ 8)
               +hc-max-moe-wave-width+)))
    (fxmax 1 (fxmin room cap))))

;; ============================================================================
;; 4. Theorem `HC-1c`: Zero-Thrash Rate-Capped Tier-1 MoE Promotion Gate
;; ============================================================================

;; Exact Lean `hcDecideColdExpertAction` (`HC-1c` + `RED-NEG-HC-6/7/8`).
;; Returns `'fill-free-slot`, `'promote-replace`, or `'stage-transient-bypass`.
(def (hc-decide-cold-expert-action
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (free-slot-available? : :boolean)
       (layer-promotes-so-far : :fixnum)
       (wave-promotes-so-far : :fixnum)
       (distinct-decode-waves : :fixnum)
       (ghost-freq : :fixnum)
       (victim-freq : :fixnum)
       (hyst : :fixnum)
       (victim-last-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)) => :symbol
  (cond
    (free-slot-available? 'fill-free-slot)
    ((and (not is-prefill?)
          (fx<= batch 16)
          (fx< layer-promotes-so-far +hc-max-promotes-per-layer-wave+)
          (fx< wave-promotes-so-far +hc-max-promotes-per-wave+)
          (fx>= distinct-decode-waves +hc-min-persist-decode-waves+)
          (fx>= hyst +hc-min-promotion-hyst+)
          (fx>= ghost-freq (fx+ (fx* 2 victim-freq) hyst))
          (fx<= victim-last-gpu-epoch completed-epoch))
     'promote-replace)
    (else 'stage-transient-bypass)))

;; ============================================================================
;; 5. Theorem `HC-1d`: Bounded Affinity Top-K & `128t NR=1` High-Occupancy Grid
;; ============================================================================

;; Trim and deduplicate a layer's expert affinity list to `<= +hc-affinity-topk-per-layer+`.
(def (hc-affinity-trim-topk
       (eids : :list)
       (k-max : :fixnum := +hc-affinity-topk-per-layer+)) => :list
  (let ((lim (fxmin (fxmax 0 k-max) +hc-affinity-topk-per-layer+)))
    (let lp ((xs eids) (seen '()) (n 0))
      (if (or (null? xs) (fx>= n lim))
        (reverse seen)
        (let ((e (:- (car xs) :fixnum)))
          (if (or (fx< e 0) (memv e seen))
            (lp (cdr xs) seen n)
            (lp (cdr xs) (cons e seen) (fx+ n 1))))))))

;; Exact `grid.x = ceil(rows / 4)` for `128t` (`4` simdgroups, `NR = 1`) grouped `Q4_0`.
(def (hc-high-occ-row-grid-x (rows : :fixnum)) => :fixnum
  (%ceil-div rows +hc-high-occ-warps+))

;; ============================================================================
;; 6. POO Prototype Export
;; ============================================================================

(def HolographicBranchCoRoutingClosurePolicy.
  (.o
    max-cached-branches:         +hc-max-cached-branches+
    max-cache-bytes:             +hc-max-cache-bytes+
    max-promotes-per-layer-wave: +hc-max-promotes-per-layer-wave+
    max-promotes-per-wave:       +hc-max-promotes-per-wave+
    min-persist-decode-waves:    +hc-min-persist-decode-waves+
    min-promotion-hyst:          +hc-min-promotion-hyst+
    max-moe-wave-width:          +hc-max-moe-wave-width+
    max-moe-learn-span:          +hc-max-moe-learn-span+
    affinity-topk-per-layer:     +hc-affinity-topk-per-layer+
    high-occ-warps:              +hc-high-occ-warps+
    branch-lookup-admissible?:   hc-branch-cache-lookup-admissible?
    branch-inv?:                 hc-branch-cache-inv?
    plan-lru-evictions:          hc-branch-cache-plan-lru-evictions
    scoped-trace-mix-u64:        hc-scoped-trace-mix-u64
    scoped-trace-admissible?:    hc-scoped-trace-lookup-admissible?
    moe-wave-cap:                hc-moe-wave-cap
    decide-cold-expert-action:   hc-decide-cold-expert-action
    affinity-trim-topk:          hc-affinity-trim-topk
    high-occ-row-grid-x:         hc-high-occ-row-grid-x))
