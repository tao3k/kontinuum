;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Workload-Agnostic Inference Wave Execution Governor Policy
;;; (`std/algorithms/wave-execution-governor-policy.ss`).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/quint/wave_execution_governor_spec.qnt`
;;;   - `dev/proofs/lean/WaveExecutionGovernorSafety.lean`
;;;     (`WEG-1..WEG-8` + `[RED-NEG-WEG-1..6]`, `0 sorry`, `0 axiom`)
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): pure deterministic decision
;;; algebra + declarative POO policy object (`WaveExecutionGovernorPolicy.`),
;;; zero workload/endpoint/strategy-name hardcoding, zero I/O, zero C/FFI.

(import (only-in :clan/poo/object .def force-object)
        "wave-execution-governor-serving-policy.ss")

(export
  +weg-default-prewarm-max-batch-prewired+
  +weg-default-prewarm-max-batch-monolithic+
  +weg-default-tape-cache-min-entries+
  +weg-default-tape-cache-entries-per-layer+
  +weg-default-stream-fork-probe-max-tokens+
  +weg-default-prefill-corouted-max-batch+
  +weg-default-moe-no-mtp-min-draft-len+
  +weg-default-moe-no-mtp-max-tau-milli+
  +weg-default-envelope-clean-share-nominal-pct+
  +weg-default-envelope-clean-share-warn-pct+
  +weg-default-envelope-os-safety-floor-mib+
  +weg-default-envelope-burst-normal+
  +weg-default-envelope-burst-warn+
  +weg-default-single-cb-mode-b-min-cap-pct+
  +weg-default-prefill-cold-union-max-slots+
  +weg-default-prefill-probation-reserve-slots+
  +weg-default-decode-hot-core-min-hyst+
  +weg-default-b1-max-promotes-per-wave+
  +weg-default-b1-promote-min-dwaves+
  +weg-default-dense-arena-headroom-floor-mib+
  +weg-default-dense-arena-max-idle-swap-mib+
  +weg-default-natural-fork-prewired-min-cap+
  +weg-default-prewired-decode-min-cert-rank+
  +weg-default-warm-hotcore-calib-tokens+
  wave-gov-spec-bounds-valid?
  wave-gov-envelope-spec-bounds-valid?
  wave-gov-serving-accel-spec-bounds-valid?
  wave-gov-dense-arena-admissible?
  wave-gov-natural-fork-dispatch-admissible?
  wave-gov-decode-caller-floor-rank
  wave-gov-pdrv-effective-cert-rank
  wave-gov-warm-hotcore-calibration-admissible?
  wave-gov-residency-invariant-row-prune
  wave-gov-residency-invariant-collapse-cert-rank
  wave-gov-oopp-prefill-chunk-cap
  wave-gov-quiescent-promote-admissible?
  wave-gov-adaptive-envelope-budget-mib
  wave-gov-envelope-burst-factor
  wave-gov-adaptive-envelope-cap
  wave-gov-prefill-staging-union-cap
  wave-gov-cold-prefill-prune-batch!
  wave-gov-b1-promotion-admissible?
  wave-gov-single-cb-superblock-layers
  wave-gov-single-cb-max-layer-misses
  wave-gov-q4gpu-arena-min-batch
  wave-gov-snapshot-kv-coherent?
  wave-gov-holographic-moe-admissible?
  wave-gov-prewarm-mode
  wave-gov-prewarm-batch-cap
  wave-gov-tape-cache-target
  wave-gov-prefill-cert-rank
  wave-gov-is-prefill-wave?
  wave-gov-prefill-staging-fit-spine
  wave-gov-trigger-a-load-heavy?
  wave-gov-trigger-b-probe-budget
  wave-gov-trigger-b-load-heavy?
  wave-gov-moe-spec-wave-admissible?
  WaveExecutionGovernorPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +weg-default-prewarm-max-batch-prewired+    64)
(def +weg-default-prewarm-max-batch-monolithic+ 512)
(def +weg-default-tape-cache-min-entries+       256)
(def +weg-default-tape-cache-entries-per-layer+  64)
(def +weg-default-stream-fork-probe-max-tokens+  96)
(def +weg-default-prefill-corouted-max-batch+    16)
(def +weg-default-moe-no-mtp-min-draft-len+       4)
(def +weg-default-moe-no-mtp-max-tau-milli+    2200)
(def +weg-default-envelope-clean-share-nominal-pct+ 60)
(def +weg-default-envelope-clean-share-warn-pct+    55)
(def +weg-default-envelope-os-safety-floor-mib+   4096)
(def +weg-default-envelope-burst-normal+             8)
(def +weg-default-envelope-burst-warn+               6)
(def +weg-default-single-cb-mode-b-min-cap-pct+     25)
(def +weg-default-prefill-cold-union-max-slots+     16)
(def +weg-default-prefill-probation-reserve-slots+   2)
(def +weg-default-decode-hot-core-min-hyst+         12)
(def +weg-default-b1-max-promotes-per-wave+          0)
(def +weg-default-b1-promote-min-dwaves+             6)

;; ---------------------------------------------------------------------------
;; 1. JSON-Prototype Parameter Admissibility (`WEG-1` & `[RED-NEG-WEG-6]`)
;; ---------------------------------------------------------------------------

(def (wave-gov-spec-bounds-valid?
       (prewired-cap : :fixnum)
       (mono-cap : :fixnum)
       (min-tape-entries : :fixnum)
       (entries-per-layer : :fixnum)
       (probe-max-tokens : :fixnum)
       (corouted-max-batch : :fixnum)
       (moe-min-draft-len : :fixnum)
       (moe-max-tau-milli : :fixnum)) => :boolean
  (and (fx>= prewired-cap 16)
       (fx<= prewired-cap 64)
       (fx>= mono-cap prewired-cap)
       (fx<= mono-cap 512)
       (fx>= min-tape-entries 256)
       (fx>= entries-per-layer 32)
       (fx<= entries-per-layer 256)
       (fx>= probe-max-tokens 16)
       (fx<= probe-max-tokens 256)
       (fx>= corouted-max-batch 8)
       (fx<= corouted-max-batch 32)
       (fx>= moe-min-draft-len 3)
       (fx<= moe-min-draft-len 16)
       (fx>= moe-max-tau-milli 1200)
       (fx<= moe-max-tau-milli 2400)))

;; ---------------------------------------------------------------------------
;; 2. Prewarm Mode, Scratch Cap & Tape-Cache Sizing (`WEG-2`, `[RED-NEG-WEG-4]`)
;; ---------------------------------------------------------------------------

;; Pre-wired Sparse-MoE drivers dispatch per-layer sub-ranges, never monolithic
;; whole-program `0..nops` tapes; prewarming monolithic tapes wastes UMA & PSOs.
(def (wave-gov-prewarm-mode (prewired-moe? : :boolean)) => :symbol
  (if prewired-moe? 'prewired-subranges 'monolithic-full))

;; Bound prewarm scratch batch capacity strictly to `prewired-cap` (<= 64) on
;; pre-wired MoE so prewarm never bloats scratch to 512 and shrinks `cap-per-layer`.
(def (wave-gov-prewarm-batch-cap
       (prewired-moe? : :boolean)
       (full-splitk? : :boolean)
       (current-cap : :fixnum)
       (max-width : :fixnum)
       (prewired-cap : :fixnum := +weg-default-prewarm-max-batch-prewired+)
       (mono-cap : :fixnum := +weg-default-prewarm-max-batch-monolithic+)) => :fixnum
  (let* ((pw-lim (fxmin 64 (fxmax 16 prewired-cap)))
         (mn-lim (fxmin 512 (fxmax pw-lim mono-cap)))
         (cur    (fxmax 1 current-cap))
         (mw     (fxmax 1 max-width)))
    (if prewired-moe?
      pw-lim
      (fxmax (if full-splitk? mn-lim pw-lim) (fxmax cur mw)))))

;; Guarantee tape cache holds all `n-layers * entries-per-layer` sub-range entries
;; without triggering `hash-clear!` eviction thrashing inside an active wave sequence.
(def (wave-gov-tape-cache-target
       (n-layers : :fixnum)
       (min-entries : :fixnum := +weg-default-tape-cache-min-entries+)
       (entries-per-layer : :fixnum := +weg-default-tape-cache-entries-per-layer+)) => :fixnum
  (let ((nl  (fxmax 0 n-layers))
        (me  (fxmax 256 min-entries))
        (epl (fxmax 32 entries-per-layer)))
    (fxmax me (fx* nl epl))))

;; ---------------------------------------------------------------------------
;; 3. Pre-Prefill Certificate Ordering & Wave Phase Classification (`WEG-3..4`)
;; ---------------------------------------------------------------------------

;; Resolve pre-prefill certificate rank in `{-1 = unchanged, 0 = bounded-kl,
;; 1 = argmax-invariant, 2 = zero-ulp-exact}` strictly from the caller's
;; continuous `InformationCertificate.` floor rank (ZERO strategy-name hardcodes!).
(def (wave-gov-prefill-cert-rank
       (prewired-moe? : :boolean)
       (caller-floor-rank : :fixnum)) => :fixnum
  (if (not prewired-moe?)
    -1
    (cond
      ((fx>= caller-floor-rank 2) 2)
      ((fx= caller-floor-rank 1)  1)
      (else                       0))))

;; Any non-fused wave with `run-lmhead? == #f` (including short prompts `B in [2..16]`)
;; or `B > corouted-max-batch` is classified as a prefill wave.
(def (wave-gov-is-prefill-wave?
       (fused? : :boolean)
       (run-lmhead? : :boolean)
       (batch : :fixnum)
       (corouted-max-batch : :fixnum := +weg-default-prefill-corouted-max-batch+)) => :boolean
  (and (not fused?)
       (fx>= batch 1)
       (or (not run-lmhead?)
           (fx> batch (fxmax 1 corouted-max-batch)))))

;; Return protected final-row spine index `B - 1` when `ND-4c` layer-union
;; staging-fit is admissible on a non-fused prefill wave; `-1` otherwise
;; (unconditionally `-1` under `ZeroUlpExactCert.` where `alpha-q16 <= 0`).
(def (wave-gov-prefill-staging-fit-spine
       (fused? : :boolean)
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (alpha-q16 : :fixnum)) => :fixnum
  (if (and (not fused?) is-prefill? (fx>= batch 2) (fx> alpha-q16 0))
    (fx- batch 1)
    -1))

;; ---------------------------------------------------------------------------
;; 4. Zero-Load Lazy Module Admission Guard (`WEG-5` & `[RED-NEG-WEG-3]`)
;; ---------------------------------------------------------------------------

;; Trigger A loads heavy M-Cone modules ONLY when the turn is admissible AND
;; the prompt passes the O(n) zero-load enumeration pre-filter.
(def (wave-gov-trigger-a-load-heavy?
       (turn-admissible? : :boolean)
       (prompt-might-enumerate? : :boolean)) => :boolean
  (and turn-admissible? prompt-might-enumerate?))

;; Trigger B probe budget is computed purely from the JSON-Prototype constant
;; (`0` dynamic module loads on cold first request!).
(def (wave-gov-trigger-b-probe-budget
       (turn-admissible? : :boolean)
       (max-tokens : :fixnum)
       (spec-probe-max : :fixnum := +weg-default-stream-fork-probe-max-tokens+)) => :fixnum
  (if (and turn-admissible? (fx> max-tokens 1) (fx> spec-probe-max 0))
    (fxmin spec-probe-max (fxquotient max-tokens 2))
    0))

;; Trigger B stream observer loads heavy M-Cone modules ONLY on newline boundaries
;; when accumulated output passes the zero-load headings pre-filter.
(def (wave-gov-trigger-b-load-heavy?
       (enabled? : :boolean)
       (has-newline? : :boolean)
       (stream-might-have-headings? : :boolean)) => :boolean
  (and enabled? has-newline? stream-might-have-headings?))

;; ---------------------------------------------------------------------------
;; 5. Sparse-MoE Maxwell's Demon Speculative Wave ROI Gate (`WEG-6`, `RED-NEG-5`)
;; ---------------------------------------------------------------------------

;; On Sparse-MoE models WITHOUT a native MTP head (and without a Trace-JIT hit),
;; admit `B > 1` suffix waves ONLY when BOTH `raw-draft-len >= min-draft-len`
;; AND live observed relative wave latency `obs-tau-milli <= max-tau-milli`.
(def (wave-gov-moe-spec-wave-admissible?
       (raw-batch : :fixnum)
       (raw-draft-len : :fixnum)
       (has-moe? : :boolean)
       (has-mtp? : :boolean)
       (used-trace-jit? : :boolean)
       (obs-tau-milli : :fixnum)
       (min-draft-len : :fixnum := +weg-default-moe-no-mtp-min-draft-len+)
       (max-tau-milli : :fixnum := +weg-default-moe-no-mtp-max-tau-milli+)) => :boolean
  (or (fx<= raw-batch 1)
      used-trace-jit?
      (not has-moe?)
      has-mtp?
      (and (fx>= raw-draft-len (fxmax 3 min-draft-len))
           (fx> obs-tau-milli 0)
           (fx<= obs-tau-milli (fxmin 2400 (fxmax 1200 max-tau-milli))))))

;; ---------------------------------------------------------------------------
;; 6. Non-Double-Counting Adaptive MoE Envelope, Prefill Union Cap & Mode-B SB
;;    (`WEG-9..WEG-11`, `[RED-NEG-WEG-7..9]`)
;; ---------------------------------------------------------------------------

(def (wave-gov-envelope-spec-bounds-valid?
       (nom-pct : :fixnum)
       (warn-pct : :fixnum)
       (os-safety-floor-mib : :fixnum)
       (scb-min-cap-pct : :fixnum)
       (prefill-cold-union-max : :fixnum)
       (decode-hot-core-min-hyst : :fixnum)) => :boolean
  (and (fx>= nom-pct 40)
       (fx<= nom-pct 65)
       (fx>= warn-pct 35)
       (fx<= warn-pct nom-pct)
       (fx>= os-safety-floor-mib 2048)
       (fx<= os-safety-floor-mib 8192)
       (fx>= scb-min-cap-pct 10)
       (fx<= scb-min-cap-pct 50)
       (fx>= prefill-cold-union-max 8)
       (fx<= prefill-cold-union-max 48)
       (fx>= decode-hot-core-min-hyst 2)
       (fx<= decode-hot-core-min-hyst 16)))

;; Non-double-counting live UMA envelope budget (`WEG-9`):
;; `effective-avail-mib` from host VM telemetry ALREADY excludes compressed VM
;; pages (`total = free + inactive + active + wired + compressor`). Subtracting
;; `compressor - total/8` a second time collapses Tier-1 cap below the Belady
;; cliff and triggers a page-cache thrashing loop (`50+` cold copies/token).
;; Fail-closed to `min(host-uma-cap, um2a-floor)` under `pressure >= 2` or
;; `swapout-rate > 0`; under calm/warn with `swapout-rate == 0`, strictly honors
;; BOTH `clean * pct / 100` AND `clean - os-safety-floor-mib`.
(def (wave-gov-adaptive-envelope-budget-mib
       (effective-avail-mib : :fixnum)
       (anti-swap-margin-mib : :fixnum)
       (host-uma-cap-mib : :fixnum)
       (um2a-floor-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)
       (nom-pct : :fixnum := +weg-default-envelope-clean-share-nominal-pct+)
       (warn-pct : :fixnum := +weg-default-envelope-clean-share-warn-pct+)
       (os-safety-floor-mib : :fixnum := +weg-default-envelope-os-safety-floor-mib+)) => :fixnum
  (let ((hcap (fxmax 0 host-uma-cap-mib))
        (flr  (fxmax 0 um2a-floor-mib)))
    (if (or (fx>= kernel-pressure 2) (fx> swapout-rate 0))
      (fxmin hcap flr)
      (let* ((clean    (fxmax 0 (fx- effective-avail-mib (fxmax 0 anti-swap-margin-mib))))
             (pct      (if (fx<= kernel-pressure 0)
                         (fxmin 65 (fxmax 40 nom-pct))
                         (fxmin 60 (fxmax 35 warn-pct))))
             (share    (:- (quotient (* clean pct) 100) :fixnum))
             (os-bound (fxmax flr (fx- clean (fxmax 2048 os-safety-floor-mib))))
             (target   (fxmax flr (fxmin share os-bound))))
        (fxmin hcap (fxmin clean target))))))

;; Clean-pressure adaptive MoE Hot-Core burst multiplier (`WEG-16`):
;; matches `FusedHotCorePreWiredPoolPolicy.` (`8` clean, `6` warn, `1` fail-closed
;; on critical kernel pressure `>= 2` or any active swapout `> 0`).
(def (wave-gov-envelope-burst-factor
       (kernel-pressure : :fixnum)
       (swapout-rate : :fixnum)
       (burst-normal : :fixnum := +weg-default-envelope-burst-normal+)
       (burst-warn : :fixnum := +weg-default-envelope-burst-warn+)) => :fixnum
  (let* ((bn (fxmax 4 (fxmin 8 burst-normal)))
         (bw (fxmax 2 (fxmin bn burst-warn))))
    (cond
      ((or (fx>= kernel-pressure 2) (fx> swapout-rate 0)) 1)
      ((fx= kernel-pressure 1) bw)
      (else bn))))

;; Adaptive per-layer Tier-1 expert slot cap strictly fitting inside `budget`.
(def (wave-gov-adaptive-envelope-cap
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (slice-bytes : :integer)
       (dense-kv-mib : :fixnum)
       (staging-mib : :fixnum)
       (budget-mib : :fixnum)
       (kernel-pressure : :fixnum := 0)
       (swapout-rate : :fixnum := 0)
       (burst-normal : :fixnum := +weg-default-envelope-burst-normal+)
       (burst-warn : :fixnum := +weg-default-envelope-burst-warn+)) => :fixnum
  (let ((base-mib (fx+ (fxmax 0 dense-kv-mib) (fxmax 0 staging-mib))))
    (cond
      ((or (fx<= n-layers 0) (fx<= top-k 0) (<= slice-bytes 0) (fx>= top-k n-experts)) 0)
      ((fx<= budget-mib base-mib) 0)
      (else
       (let* ((rem-mib    (fx- budget-mib base-mib))
              (layer-cost (* n-layers slice-bytes))
              (budget-cap (quotient (* rem-mib 1048576) layer-cost))
              (burst      (wave-gov-envelope-burst-factor
                            kernel-pressure swapout-rate burst-normal burst-warn))
              (upper      (fxmin n-experts (fx* top-k burst)))
              (clamped    (min upper budget-cap)))
         (if (< clamped top-k) 0 (:- clamped :fixnum)))))))

;; Bounded cold-expert staging union cap for non-fused, non-`ZeroUlpExact`
;; prefill waves (`WEG-10`): unconditionally returns full `staging-cap` under
;; `ZeroUlpExact` (`alpha-q16 <= 0`), fused FPV, or decode waves; otherwise
;; bounds per-layer cold union to `min(staging-cap, max(8, max-cold-union))`
;; so final spine row `B - 1` stays 100% exact without 48-expert/layer staging storms.
(def (wave-gov-prefill-staging-union-cap
       (fused? : :boolean)
       (is-prefill? : :boolean)
       (staging-cap : :fixnum)
       (alpha-q16 : :fixnum)
       (max-cold-union : :fixnum := +weg-default-prefill-cold-union-max-slots+)) => :fixnum
  (if (or fused? (not is-prefill?) (fx<= alpha-q16 0))
    (fxmax 0 staging-cap)
    (fxmin (fxmax 0 staging-cap) (fxmax 8 (fxmin 48 max-cold-union)))))

;; Cold-start non-fused prefill union fitter (`WEG-10b`):
;; When Tier-1 Hot-Core is still cold (`4 * live-hot < 3 * env-cap`) under
;; `BoundedKl`/`Argmax` (`alpha-q16 > 0`), sheds lowest-mass tail experts on
;; non-spine prefix rows (`b < spine-row`) so unique cold experts fit inside
;; `target-union` (typically `max(env-cap, prefill-cold-union-max)`), while
;; unconditionally preserving:
;;   1. Final spine row `spine-row` (`B - 1`) at 100% literal exactness;
;;   2. Every non-spine row's Top-1 dominant expert (`argmax_k w_k`);
;;   3. Every non-spine row's `>= 75%` (`49152/65536`) mass floor & `k >= 3`,
;;      with exact L1 mass renormalization;
;;   4. `ZeroUlpExact` (`alpha-q16 <= 0`): ZERO mutations (`(values 0 #f 0)`).
(def (wave-gov-cold-prefill-prune-batch!
       (B : :fixnum) (K : :fixnum) (E : :fixnum)
       (ids-u32 : :u32vector) (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum) (spine-row : :fixnum) (target-union : :fixnum))
  (if (or (fx<= alpha-q16 0) (fx< B 2) (fx<= K 0) (fx<= E 0)
          (fx< spine-row 0) (fx>= spine-row B) (fx<= target-union 0))
    (values 0 #f 0)
    (let* ((st-v   (make-s32vector E 0))   ;; 0=absent, 1=sheddable, 2=protected
           (mass-v (make-f32vector E 0.0))
           (orig-v (make-f32vector B 0.0))
           (cur-v  (make-f32vector B 0.0))
           (cnt-v  (make-s32vector B 0))
           (t1-v   (make-s32vector B -1))
           (mod-v  (make-vector B #f))
           (k-min  (fxmin K 3)))
      (do ((b 0 (fx+ b 1))) ((fx>= b B))
        (let ((base (fx* b K)) (os 0.0) (c 0) (t1k -1) (t1w -1.0))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let* ((idx (fx+ base k)) (e (u32vector-ref ids-u32 idx)) (w (f32vector-ref ws-f32 idx)))
              (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                (set! os (fl+ os w)) (set! c (fx+ c 1))
                (when (fl> w t1w) (set! t1w w) (set! t1k k)))))
          (f32vector-set! orig-v b os) (f32vector-set! cur-v b os)
          (s32vector-set! cnt-v b c)   (s32vector-set! t1-v b t1k)
          (let ((prot-row? (fx= b spine-row)))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let* ((idx (fx+ base k)) (e (u32vector-ref ids-u32 idx)) (w (f32vector-ref ws-f32 idx)))
                (when (and (fx>= e 0) (fx< e E) (flfinite? w) (fl> w 0.0))
                  (if (or prot-row? (fx= k t1k))
                    (s32vector-set! st-v e 2)
                    (begin
                      (when (fx= (s32vector-ref st-v e) 0) (s32vector-set! st-v e 1))
                      (f32vector-set! mass-v e (fl+ (f32vector-ref mass-v e) w))))))))))
      (let ((u-tot 0) (cands '()))
        (do ((e 0 (fx+ e 1))) ((fx>= e E))
          (let ((s (s32vector-ref st-v e)))
            (when (fx> s 0)
              (set! u-tot (fx+ u-tot 1))
              (when (fx= s 1) (set! cands (cons (cons e (f32vector-ref mass-v e)) cands))))))
        (if (or (fx<= u-tot target-union) (null? cands))
          (values 0 #f 0)
          (let* ((need   (fx- u-tot target-union))
                 (sorted (let lp ((r cands) (acc '()))
                           (if (null? r) acc
                             (lp (cdr r)
                                 (let ins ((p (car r)) (ys acc))
                                   (if (or (null? ys) (fl< (cdr p) (cdr (car ys)))
                                           (and (fl= (cdr p) (cdr (car ys))) (fx< (car p) (car (car ys)))))
                                     (cons p ys)
                                     (cons (car ys) (ins p (cdr ys)))))))))
                 (shed-e 0) (drop-n 0))
            (let slp ((xs sorted))
              (when (and (pair? xs) (fx< shed-e need))
                (let* ((eid (:- (caar xs) :fixnum))
                       (ok? (let rchk ((b 0))
                              (cond
                                ((fx>= b B) #t)
                                ((fx= b spine-row) (rchk (fx+ b 1)))
                                (else
                                 (let ((base (fx* b K)) (t1k (s32vector-ref t1-v b)) (dw 0.0) (dc 0))
                                   (do ((k 0 (fx+ k 1))) ((fx>= k K))
                                     (let ((idx (fx+ base k)))
                                       (when (and (not (fx= k t1k)) (fx= (u32vector-ref ids-u32 idx) eid))
                                         (set! dw (fl+ dw (f32vector-ref ws-f32 idx)))
                                         (set! dc (fx+ dc 1)))))
                                   (if (fx= dc 0)
                                     (rchk (fx+ b 1))
                                     (let ((orig (f32vector-ref orig-v b))
                                           (rem  (fl- (f32vector-ref cur-v b) dw))
                                           (rc   (fx- (s32vector-ref cnt-v b) dc)))
                                       (if (and (fx>= rc k-min) (fl> orig 1e-12) (fl>= rem (fl* 0.75 orig)))
                                         (rchk (fx+ b 1))
                                         #f)))))))))
                  (when ok?
                    (do ((b 0 (fx+ b 1))) ((fx>= b B))
                      (unless (fx= b spine-row)
                        (let ((base (fx* b K)) (t1k (s32vector-ref t1-v b)))
                          (do ((k 0 (fx+ k 1))) ((fx>= k K))
                            (let ((idx (fx+ base k)))
                              (when (and (not (fx= k t1k)) (fx= (u32vector-ref ids-u32 idx) eid))
                                (let ((w (f32vector-ref ws-f32 idx)))
                                  (u32vector-set! ids-u32 idx E)
                                  (f32vector-set! ws-f32 idx 0.0)
                                  (f32vector-set! cur-v b (fl- (f32vector-ref cur-v b) w))
                                  (s32vector-set! cnt-v b (fx- (s32vector-ref cnt-v b) 1))
                                  (vector-set! mod-v b #t)
                                  (set! drop-n (fx+ drop-n 1)))))))))
                    (set! shed-e (fx+ shed-e 1)))
                  (slp (cdr xs)))))
            (when (fx> shed-e 0)
              (do ((b 0 (fx+ b 1))) ((fx>= b B))
                (when (vector-ref mod-v b)
                  (let* ((base (fx* b K)) (orig (f32vector-ref orig-v b)) (cur (f32vector-ref cur-v b))
                         (sc   (if (fl> cur 1e-12) (fl/ orig cur) 1.0)))
                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                      (let* ((idx (fx+ base k)) (w (f32vector-ref ws-f32 idx)))
                        (when (fl> w 0.0) (f32vector-set! ws-f32 idx (fl* w sc)))))))))
            (values drop-n (fx> shed-e 0) shed-e)))))))

;; Rate-cap `B = 1` Tier-1 `bit-61`/`bit-62` IOMMU promotions (`WEG-11b`):
;; prevents synchronous `[MTLResidencySet commit]` stalls (`10-30 ms` each)
;; from firing multiple times per decode token on transient cold misses.
(def (wave-gov-b1-promotion-admissible?
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (wave-promotes : :fixnum)
       (dwaves : :fixnum)
       (max-b1-promotes : :fixnum := +weg-default-b1-max-promotes-per-wave+)
       (min-b1-dwaves : :fixnum := +weg-default-b1-promote-min-dwaves+)) => :boolean
  (if (or is-prefill? (not (fx= batch 1)))
    #t
    (and (fx< wave-promotes (fxmax 0 (fxmin 4 max-b1-promotes)))
         (fx>= dwaves (fxmax 2 (fxmin 8 min-b1-dwaves))))))

;; Expected-waste-optimal Mode-B `save-x[li]` Single-CB superblock span (`WEG-17`):
;;   - `>= 75%` residency: 10-layer superblocks (`3x10L`, rare misses)
;;   - `55%..74%` residency: 5-layer superblocks (`6x5L`)
;;   - `< 55%` partial residency (`25%..54%`): 3-layer superblocks (`10x3L`, cuts
;;     wasted speculative layers per miss by `4.5x` vs `10L`).
(def (wave-gov-single-cb-superblock-layers
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)) => :fixnum
  (cond
    ((and (fx> n-experts 0) (fx>= (fx* cap-per-layer 100) (fx* n-experts 75))) 10)
    ((and (fx> n-experts 0) (fx>= (fx* cap-per-layer 100) (fx* n-experts 55))) 5)
    (else 3)))

;; Mode-B Single-CB per-token exact-fallback bailout threshold (`WEG-17`):
;; strictly bounded in `[3, 5]` (`4` on 30-layer models when residency >= 60%,
;; `3` under tighter residency) so cold miss storms switch cleanly to the
;; overlapped exact pipeline instead of executing 10 serial GPU-CPU sync + blit
;; rollbacks per token.
(def (wave-gov-single-cb-max-layer-misses
       (n-layers : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)) => :fixnum
  (if (and (fx> n-experts 0) (fx>= (fx* cap-per-layer 100) (fx* n-experts 60)))
    (fxmax 3 (fxmin 5 (fxquotient (fxmax 0 n-layers) 7)))
    3))

;; Dense `Q4GpuWeightArena` minimum batch threshold (`WEG-18`):
;; on recurrent dense `Q4_0` models (e.g., GDN hybrids), native `Q4_0` `B = 1`
;; GEMV outperforms transposed `Q4_0_GPU` while `B >= 2` benefits from K-major
;; MMA tiles; returns `2` for recurrent dense models and `1` otherwise.
(def (wave-gov-q4gpu-arena-min-batch
       (has-recurrent? : :boolean)
       (has-moe? : :boolean)) => :fixnum
  (if (and has-recurrent? (not has-moe?)) 2 1))

;; Recurrent snapshot KV-coherence guard (`WEG-19`):
;; A GDN-only snapshot slot at `slot-len` is safe to restore ONLY when the live
;; global KV cache prefix matches all `slot-len` tokens (`live-ok?` and
;; `0 < slot-len <= live-lcp`). Restoring a slot whose tail was overwritten in
;; global KV by an intervening turn causes silent cross-turn KV corruption.
(def (wave-gov-snapshot-kv-coherent?
       (live-ok? : :boolean)
       (live-lcp : :fixnum)
       (slot-len : :fixnum)) => :boolean
  (and live-ok?
       (fx> slot-len 0)
       (fx<= slot-len live-lcp)))

;; Monolithic Holographic MoE co-router admission guard (`WEG-20`):
;; Pre-wired Sparse-MoE drivers natively own Two-Tier Belady + GPU Single-CB
;; co-routing; attaching legacy monolithic `HolographicRouterTap` +
;; `HolographicMoeCoRouter` post-op hooks on pre-wired MoE emits dead router
;; dispatches with zero pruned experts and MUST fail closed (`#f`).
(def (wave-gov-holographic-moe-admissible?
       (has-moe? : :boolean)
       (prewired-moe? : :boolean)
       (already-attached? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (floor-ram-mb : :fixnum)
       (total-buf-bytes : :fixnum)) => :boolean
  (and has-moe?
       (not prewired-moe?)
       (not already-attached?)
       (fx= active-turns 0)
       (fx>= floor-ram-mb 0)
       (fx>= avail-ram-mb (fx+ floor-ram-mb 512))
       (fx> total-buf-bytes 0)
       (fx<= total-buf-bytes 65536)))

;; ---------------------------------------------------------------------------
;; 7. Serving-Plane Acceleration & Residency-Invariant Laws
;;    (implemented in `wave-execution-governor-serving-policy.ss`, re-exported above)
;; ---------------------------------------------------------------------------

;; Declarative POO Policy Prototype (mirroring Lean 4 `WaveExecutionGovernorSafety`).
(.def WaveExecutionGovernorPolicy.
  policy-id:                       'wave-execution-governor-policy
  spec-bounds-valid?:              wave-gov-spec-bounds-valid?
  envelope-spec-bounds-valid?:     wave-gov-envelope-spec-bounds-valid?
  serving-accel-spec-bounds-valid?: wave-gov-serving-accel-spec-bounds-valid?
  dense-arena-admissible?:         wave-gov-dense-arena-admissible?
  natural-fork-dispatch-admissible?: wave-gov-natural-fork-dispatch-admissible?
  decode-caller-floor-rank:        wave-gov-decode-caller-floor-rank
  residency-invariant-collapse-cert-rank: wave-gov-residency-invariant-collapse-cert-rank
  oopp-prefill-chunk-cap:          wave-gov-oopp-prefill-chunk-cap
  quiescent-promote-admissible?:   wave-gov-quiescent-promote-admissible?
  pdrv-effective-cert-rank:        wave-gov-pdrv-effective-cert-rank
  warm-hotcore-calibration-admissible?: wave-gov-warm-hotcore-calibration-admissible?
  residency-invariant-row-prune:   wave-gov-residency-invariant-row-prune
  prewarm-mode:                    wave-gov-prewarm-mode
  prewarm-batch-cap:               wave-gov-prewarm-batch-cap
  tape-cache-target:               wave-gov-tape-cache-target
  prefill-cert-rank:               wave-gov-prefill-cert-rank
  is-prefill-wave?:                wave-gov-is-prefill-wave?
  prefill-staging-fit-spine:       wave-gov-prefill-staging-fit-spine
  prefill-staging-union-cap:       wave-gov-prefill-staging-union-cap
  adaptive-envelope-budget-mib:    wave-gov-adaptive-envelope-budget-mib
  envelope-burst-factor:           wave-gov-envelope-burst-factor
  adaptive-envelope-cap:           wave-gov-adaptive-envelope-cap
  single-cb-superblock-layers:     wave-gov-single-cb-superblock-layers
  single-cb-max-layer-misses:      wave-gov-single-cb-max-layer-misses
  q4gpu-arena-min-batch:           wave-gov-q4gpu-arena-min-batch
  snapshot-kv-coherent?:           wave-gov-snapshot-kv-coherent?
  holographic-moe-admissible?:     wave-gov-holographic-moe-admissible?
  trigger-a-load-heavy?:           wave-gov-trigger-a-load-heavy?
  trigger-b-probe-budget:          wave-gov-trigger-b-probe-budget
  trigger-b-load-heavy?:           wave-gov-trigger-b-load-heavy?
  moe-spec-wave-admissible?:       wave-gov-moe-spec-wave-admissible?)

(force-object WaveExecutionGovernorPolicy.)
