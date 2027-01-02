;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 37: Expert-Grouped Q4_0 Weight-Reuse MoE Tiling,
;;; Decode-Priority Hot-Core Aging, Suffix-Polymorphic Multi-Fact Skeleton
;;; Drafting, Anti-Shadowing Federation & EOS-Truncated Wave Convergence
;;; (`std/lease/expert-grouped-decode-convergence.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `dev/proofs/lean/InferenceContextSystem/ExpertGroupedDecodeConvergenceSafety.lean`
;;;     (Theorems `EG-1a..1e` & `[RED-NEG-EG-1..8]`, `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsExpertGroupedDecodeConvergenceSpec.lean`
;;;     -> `ics_expert_grouped_decode_convergence_spec.qnt` (`9/9` PASS).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO FFI, ZERO raw sync).

(import (only-in :clan/poo/object .def))

(export
  +eg-group-tile-max-tokens+
  +eg-group-slice-experts+
  +eg-max-top-k-supported+
  +eg-prefill-freq-cap+
  +eg-decode-freq-boost+
  +eg-slot-freq-cap+
  +eg-slot-aging-threshold+
  +eg-shallow-suffix-max-len+
  +eg-shallow-suffix-max-depth+
  +eg-gossip-min-k-anonymity+
  eg-ceil-div
  eg-expert-weight-passes
  eg-grouped-weight-passes
  eg-total-active-pairs
  eg-pack-tile-meta
  eg-build-group-tile-plan!
  eg-grouped-tile-plan-valid?
  eg-wave-freq-increment
  eg-age-slot-freq
  eg-decode-priority-can-promote?
  eg-mid-phrase-match-valid?
  eg-arbitrate-anti-shadowing
  eg-eos-truncated-wave-width
  eg-local-trace-jit-promote-allowed?
  eg-gossip-frame-export-allowed?
  eg-system-certified?
  ExpertGroupedDecodePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +eg-group-tile-max-tokens+     8)
(def +eg-group-slice-experts+       8)
(def +eg-max-top-k-supported+       8)
(def +eg-prefill-freq-cap+          1)
(def +eg-decode-freq-boost+         4)
(def +eg-slot-freq-cap+           255)
(def +eg-slot-aging-threshold+     64)
(def +eg-shallow-suffix-max-len+    3)
(def +eg-shallow-suffix-max-depth+  2)
(def +eg-gossip-min-k-anonymity+    8)

;; ============================================================================
;; 1. `EG-1a`: Expert-Grouped `Q4_0` Weight-Reuse Tiling Conservation & Packing
;; ============================================================================

(def (eg-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

;; Exact DRAM weight passes for an expert assigned `m` active `(b, k)` slots.
(def (eg-expert-weight-passes (m : :fixnum) (tile-max : :fixnum := +eg-group-tile-max-tokens+)) => :fixnum
  (eg-ceil-div m tile-max))

;; Total grouped DRAM weight passes across a list of per-expert slot multiplicities.
(def (eg-grouped-weight-passes (counts : :list) (tile-max : :fixnum := +eg-group-tile-max-tokens+)) => :fixnum
  (let lp ((xs counts) (acc 0))
    (if (null? xs) acc
      (lp (cdr xs) (fx+ acc (eg-expert-weight-passes (:- (car xs) :fixnum) tile-max))))))

;; Total active `(b, k)` slots (`W_unpacked` under legacy unpacked `8slice_batch`).
(def (eg-total-active-pairs (counts : :list)) => :fixnum
  (let lp ((xs counts) (acc 0))
    (if (null? xs) acc
      (lp (cdr xs) (fx+ acc (:- (car xs) :fixnum))))))

;; Pack one register tile descriptor into a single `u32`:
;;   bits [0..2]:   `sl` in `0..7` (expert slice index within the 8-slice group)
;;   bits [3..5]:   `cnt - 1` in `0..7` (`1 <= cnt <= 8` assigned `(b, k)` pairs)
;;   bits [8..31]:  `off` in `tile_bks` (24-bit unsigned start offset)
(def (eg-pack-tile-meta (sl : :fixnum) (cnt : :fixnum) (off : :fixnum)) => :fixnum
  (fxior (fxand sl 7)
         (fxarithmetic-shift-left (fxand (fx- cnt 1) 7) 3)
         (fxarithmetic-shift-left off 8)))

;; Build disjoint, exact-coverage grouped register tiles for one `<= 8`-expert group.
;; Inputs:
;;   - `group-eids`: list of `<= 8` unique expert IDs in this slice (`sl = 0..ng-1`)
;;   - `ids-u32`: router expert IDs `[0 .. tot-p - 1]` (pruned/absent marked `>= E`)
;;   - `tot-p`: `B * K`
;;   - `E`: total experts
;;   - `gmap`: scratch `s32vector(E)` (caller-owned; overwritten cleanly per group)
;;   - `out-meta`: destination `u32vector` receiving packed tile metadata starting at `meta-base`
;;   - `out-bks`: destination `u32vector` receiving packed `bk` indices starting at `bks-base`
;;   - `out-valid`: optional `u32vector(tot-p)` where each emitted `bk` is marked `1`
;; Returns `(values n-tiles emitted-pairs max-tile-len)`.
(def (eg-build-group-tile-plan!
       (group-eids : :list)
       (ids-u32 : :u32vector)
       (tot-p : :fixnum)
       (E : :fixnum)
       (gmap : :s32vector)
       (out-meta : :u32vector)
       (meta-base : :fixnum)
       (out-bks : :u32vector)
       (bks-base : :fixnum)
       (out-valid : :t := #f)
       (tile-max : :fixnum := 4))
  (let ((n-sl (length group-eids))
        (tmax (fxmax 1 (fxmin +eg-group-tile-max-tokens+ tile-max))))
    (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! gmap e -1))
    (let ml ((es group-eids) (sl 0))
      (when (and (pair? es) (fx< sl +eg-group-slice-experts+))
        (let ((eid (:- (car es) :fixnum)))
          (when (and (fx>= eid 0) (fx< eid E))
            (s32vector-set! gmap eid sl)))
        (ml (cdr es) (fx+ sl 1))))
    (let ((buckets (make-vector +eg-group-slice-experts+ '()))
          (counts  (make-s32vector +eg-group-slice-experts+ 0)))
      ;; Reverse scan so cons yields strict ascending `bk` order inside every expert bucket!
      (do ((bk (fx- tot-p 1) (fx- bk 1))) ((fx< bk 0))
        (let ((eid (u32vector-ref ids-u32 bk)))
          (when (and (fx>= eid 0) (fx< eid E))
            (let ((sl (s32vector-ref gmap eid)))
              (when (and (fx>= sl 0) (fx< sl +eg-group-slice-experts+))
                (vector-set! buckets sl (cons bk (vector-ref buckets sl)))
                (s32vector-set! counts sl (fx+ (s32vector-ref counts sl) 1))
                (when (u32vector? out-valid)
                  (u32vector-set! (:- out-valid :u32vector) bk 1)))))))
      (let ((m-idx meta-base)
            (b-idx bks-base)
            (emitted 0)
            (max-tl 0))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl n-sl))
          (let lp ((rem (vector-ref buckets sl)))
            (when (pair? rem)
              (let ((tile-off (fx- b-idx bks-base)))
                (let take ((cur rem) (k 0))
                  (if (or (null? cur) (fx>= k tmax))
                    (begin
                      (u32vector-set! out-meta m-idx (eg-pack-tile-meta sl k tile-off))
                      (set! m-idx (fx+ m-idx 1))
                      (set! emitted (fx+ emitted k))
                      (when (fx> k max-tl) (set! max-tl k))
                      (lp cur))
                    (begin
                      (u32vector-set! out-bks b-idx (:- (car cur) :fixnum))
                      (set! b-idx (fx+ b-idx 1))
                      (take (cdr cur) (fx+ k 1)))))))))
        (values (fx- m-idx meta-base) emitted max-tl)))))

;; Bit-identical to Lean 4 `groupedTilePlanValid`.
(def (eg-grouped-tile-plan-valid?
       (batch : :fixnum)
       (top-k : :fixnum)
       (active-pairs : :fixnum)
       (emitted-pairs : :fixnum)
       (duplicate-pairs : :fixnum)
       (max-tile-len : :fixnum)
       (ym-part-cap-floats : :integer)
       (hidden-dim : :fixnum)
       (ordered-k-reduce? : :boolean)) => :boolean
  (and (fx>= batch 2)
       (fx>= top-k 1)
       (fx<= top-k +eg-max-top-k-supported+)
       (fx<= active-pairs (fx* batch top-k))
       (fx= emitted-pairs active-pairs)
       (fx= duplicate-pairs 0)
       (fx<= max-tile-len +eg-group-tile-max-tokens+)
       (<= (* batch top-k hidden-dim) ym-part-cap-floats)
       ordered-k-reduce?))

;; ============================================================================
;; 2. `EG-1b`: Decode-Priority Hot-Core Aging & Prefill-Pollution Shield
;; ============================================================================

;; Bit-identical to Lean 4 `waveFreqIncrement`.
(def (eg-wave-freq-increment (is-prefill? : :boolean) (batch : :fixnum) (raw-count : :fixnum)) => :fixnum
  (if (or is-prefill? (fx> batch 16))
    (fxmin (fxmax 1 raw-count) +eg-prefill-freq-cap+)
    (fx+ +eg-decode-freq-boost+ (fxmax 1 raw-count))))

;; Bit-identical to Lean 4 `ageSlotFreq`.
(def (eg-age-slot-freq (freq : :fixnum)) => :fixnum
  (if (fx<= freq 0) 0 (fxmax 1 (fxarithmetic-shift-right freq 1))))

;; Bit-identical to Lean 4 `decodePriorityCanPromote`.
(def (eg-decode-priority-can-promote?
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (victim-decode-touched? : :boolean)
       (cand-freq : :fixnum)
       (victim-freq : :fixnum)
       (promote-hyst : :fixnum)
       (victim-gpu-epoch : :fixnum)
       (completed-epoch : :fixnum)
       (victim-pinned? : :boolean)) => :boolean
  (if (and (or is-prefill? (fx> batch 16)) victim-decode-touched?)
    #f
    (and (fx>= cand-freq (fx+ victim-freq (fxmax 1 promote-hyst)))
         (fx<= victim-gpu-epoch completed-epoch)
         (not victim-pinned?))))

;; ============================================================================
;; 3. `EG-1c`, `EG-1d`, `EG-1e`: Mid-Phrase, Anti-Shadowing, EOS Cap & Local Promote
;; ============================================================================

;; Bit-identical to Lean 4 `midPhraseMatchValid`.
(def (eg-mid-phrase-match-valid? (match-idx : :fixnum) (phrase-len : :fixnum)) => :boolean
  (and (fx>= phrase-len 2)
       (fx>= match-idx 0)
       (fx< (fx+ match-idx 1) phrase-len)))

;; Bit-identical to Lean 4 `arbitrateAntiShadowing`.
(def (eg-arbitrate-anti-shadowing
       (tj-len : :fixnum)
       (sx-len : :fixnum)
       (sx-match-depth : :fixnum)
       (fact-len : :fixnum)) => :symbol
  (cond
    ((fx> tj-len 1) 'trace-jit)
    ((fx<= sx-len 1) (if (fx> fact-len 1) 'fact-skeleton 'none))
    ((and (fx<= sx-len +eg-shallow-suffix-max-len+)
          (fx<= sx-match-depth +eg-shallow-suffix-max-depth+)
          (fx> fact-len sx-len))
     'fact-skeleton)
    (else 'suffix)))

;; Bit-identical to Lean 4 `eosTruncatedWaveWidth`.
(def (eg-eos-truncated-wave-width (wave-cap : :fixnum) (draft-len : :fixnum) eos-idx-opt) => :fixnum
  (if (and (fixnum? eos-idx-opt)
           (fx>= (:- eos-idx-opt :fixnum) 0)
           (fx< (:- eos-idx-opt :fixnum) draft-len))
    (fxmin wave-cap (fx+ (:- eos-idx-opt :fixnum) 2))
    (fxmin wave-cap (fx+ 1 draft-len))))

;; Bit-identical to Lean 4 `localTraceJitPromoteAllowed`.
(def (eg-local-trace-jit-promote-allowed?
       (temp-zero? : :boolean)
       (zero-ulp-verified? : :boolean)
       (verified-hits : :fixnum)
       (local-promote-hits : :fixnum)) => :boolean
  (and temp-zero?
       zero-ulp-verified?
       (fx>= local-promote-hits 1)
       (fx>= verified-hits local-promote-hits)))

;; Bit-identical to Lean 4 `gossipFrameExportAllowed`.
(def (eg-gossip-frame-export-allowed?
       (model-fp-match? : :boolean)
       (k-anonymity : :fixnum)
       (min-k : :fixnum := +eg-gossip-min-k-anonymity+)) => :boolean
  (and model-fp-match?
       (fx>= min-k +eg-gossip-min-k-anonymity+)
       (fx>= k-anonymity min-k)))

;; Composite Law 37 Certification Oracle (`EG-1a..1e`).
(def (eg-system-certified?
       (tile-plan-ok? : :boolean)
       (fact-wave-ok? : :boolean)
       (prefill-evicted-dec : :fixnum)
       (pw1c-war-race-err : :fixnum)
       (shallow-shadow-err : :fixnum)
       (post-eos-junk-toks : :fixnum)
       (gossip-low-k-leak : :fixnum)
       (unverified-local : :fixnum)) => :boolean
  (and tile-plan-ok?
       fact-wave-ok?
       (fx= prefill-evicted-dec 0)
       (fx= pw1c-war-race-err 0)
       (fx= shallow-shadow-err 0)
       (fx= post-eos-junk-toks 0)
       (fx= gossip-low-k-leak 0)
       (fx= unverified-local 0)))

(.def (ExpertGroupedDecodePolicy. self [])
  role:                   'law-thirty-seven-expert-grouped-decode-convergence-policy
  group-tile-max-tokens:  +eg-group-tile-max-tokens+
  prefill-freq-cap:       +eg-prefill-freq-cap+
  decode-freq-boost:      +eg-decode-freq-boost+
  slot-aging-threshold:   +eg-slot-aging-threshold+
  shallow-suffix-max-len: +eg-shallow-suffix-max-len+
  gossip-min-k:           +eg-gossip-min-k-anonymity+
  expert-weight-passes:   eg-expert-weight-passes
  grouped-weight-passes:  eg-grouped-weight-passes
  build-group-tile-plan!: eg-build-group-tile-plan!
  tile-plan-valid?:       eg-grouped-tile-plan-valid?
  wave-freq-increment:    eg-wave-freq-increment
  age-slot-freq:          eg-age-slot-freq
  can-promote?:           eg-decode-priority-can-promote?
  arbitrate-anti-shadow:  eg-arbitrate-anti-shadowing
  eos-truncated-width:    eg-eos-truncated-wave-width
  local-promote-allowed?: eg-local-trace-jit-promote-allowed?
  gossip-export-allowed?: eg-gossip-frame-export-allowed?
  system-certified?:      eg-system-certified?)
