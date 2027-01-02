;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shortlist, FR-Spec Tail-Slice, Spine-Tip, Quiescent KV Excision,
;;; Telescoping Calibration, & Dyadic Prewarm Stage-Slot Laws
;;; (`std/decoding/core-laws-kv-and-shortlist.ss`), split from `core-laws.ss`.

(import "types.ss"
        "rules.ss"
        "funcs.ss"
        "syntax.ss")

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

;; Coverage-exact target LM-head shortlist admission.
(decoding-gate-chain target-lmhead-shortlist-coverage-admissible?
  authority:  'coverage-exact-0ulp
  invariants: '(zero-lossy-target-truncation lossless-0ulp)
  inputs:     ((cert-rank : :fixnum)
               (hard-esc? : :boolean)
               (temp-pos? : :boolean)
               (sl-buf-valid? : :boolean)
               (certified-zero-ulp? : :boolean)
               (sl-len : :fixnum)
               (vocab-size : :fixnum))
  rules:
    (((not (or certified-zero-ulp? (>= (* sl-len 3) vocab-size))) => (reject uncertified-lossy-coverage))
     ((fx>= cert-rank 2) => (reject zero-ulp-exact-cert-active))
     (hard-esc? => (reject hard-escape-active))
     (temp-pos? => (reject stochastic-sampling-active))
     ((not sl-buf-valid?) => (reject invalid-shortlist-buffer))
     ((or (fx<= vocab-size 65536) (fx< sl-len 16384) (fx>= sl-len vocab-size)) => (reject vocab-or-shortlist-bounds))
     (else => (allow coverage-exact-shortlist-admitted))))

;; Batch-decoupled target LM-head shortlist admission (`B <= 1` preserves exact pruner).
(decoding-gate-chain target-lmhead-batch-shortlist-admissible?
  authority:  'batch-decoupled-coverage-exact
  invariants: '(b1-pruner-preserved zero-lossy-target-truncation lossless-0ulp)
  inputs:     ((batch-size : :fixnum)
               (cert-rank : :fixnum)
               (hard-esc? : :boolean)
               (temp-pos? : :boolean)
               (sl-buf-valid? : :boolean)
               (certified-zero-ulp? : :boolean)
               (sl-len : :fixnum)
               (vocab-size : :fixnum))
  rules:
    (((fx<= batch-size 1) => (reject b1-exact-bitplane-pruner-dominant))
     ((not (target-lmhead-shortlist-coverage-admissible?
             cert-rank hard-esc? temp-pos? sl-buf-valid? certified-zero-ulp? sl-len vocab-size))
      => (reject coverage-exact-shortlist-rejected))
     (else => (allow batch-shortlist-admitted))))

;; Extended 64-aligned RAM-budget-derived drafter FR-Spec capacity (`<= 131072`).
(def (frspec-adaptive-k-v2
       (vocab-size : :fixnum) (req-k : :fixnum)
       (ram-lim-mb : :fixnum) (base-mb : :fixnum) (hidden-dim : :fixnum)) => :fixnum
  (let* ((raw-cap     (fxmin (fxmax 0 vocab-size)
                             (fxmin 131072 (fxmax 256 (fx* (fxquotient (fxmax 0 req-k) 64) 64)))))
         (aligned-cap (fx* (fxquotient raw-cap 64) 64)))
    (if (or (fx< hidden-dim 64) (fx<= ram-lim-mb base-mb))
      (fxmin aligned-cap 256)
      (let* ((avail-bytes    (* (fx- ram-lim-mb base-mb) 1048576))
             (row-pair-bytes (* (fxquotient hidden-dim 64) 1152 2)))
        (if (<= row-pair-bytes 0)
          aligned-cap
          (let* ((fit-k (* (quotient avail-bytes row-pair-bytes) 64))
                 (eff   (fxmin aligned-cap (fxmin 131072 fit-k))))
            (if (fx>= eff 256) eff (fxmin aligned-cap 256))))))))

;; Rate-limited mid-turn OOV tail-pinning admission.
(def (oov-tail-repack-admissible?
       (has-packed-fr? : :boolean) (tail-slice-supported? : :boolean)
       (prefetch-active? : :boolean) (cooldown-rem : :fixnum)
       (pending-count : :fixnum) (waves-since-repack : :fixnum)) => :boolean
  (and has-packed-fr? tail-slice-supported? (not prefetch-active?)
       (fx= cooldown-rem 0)
       (or (fx>= pending-count 8)
           (and (fx>= pending-count 2) (fx>= waves-since-repack 8)))))

(def (frspec-dynamic-head-size (k-fr : :fixnum)) => :fixnum
  (if (fx>= k-fr 256)
    (fx- k-fr (fxmin 2048 (fxquotient k-fr 8)))
    k-fr))

;; Tile-sliced `(tn-base, grid-x)` FR-Spec packer dispatch plan.
(def (frspec-pack-slice-plan (k-fr : :fixnum) (k-head : :fixnum) (tail-only? : :boolean))
  (let ((kf (fxmax 0 k-fr)))
    (if (and tail-only? (fx> k-head 0) (fx< k-head kf) (fx= (fxmodulo k-head 32) 0))
      (values (fxquotient k-head 32) (fxquotient (fx+ (fx- kf k-head) 31) 32))
      (values 0 (fxquotient (fx+ kf 31) 32)))))

;; Streaming-AST / Suffix spine-tip tail-extension admission.
(decoding-gate-chain spine-tip-extension-admissible?
  authority:  'spine-tip-topology
  invariants: '(zero-gpu-draft-cost bounded-tau-ratio lossless-0ulp)
  inputs:     ((dn : :fixnum)
               (df-cap : :fixnum)
               (tip-idx : :fixnum)
               (ext-len : :fixnum)
               (match-len : :fixnum)
               (tau-base-milli : :fixnum)
               (tau-ext-milli : :fixnum)
               (in-code? : :boolean))
  rules:
    (((or (fx< dn 4) (fx>= dn df-cap) (fx< tip-idx 1) (fx>= tip-idx dn) (fx< ext-len 2))
      => (reject spine-geometry-ineligible))
     ((and (not in-code?) (fx< match-len 4))
      => (reject prose-match-too-short))
     ((or (fx< tau-base-milli 1000) (> (* tau-ext-milli 1000) (* tau-base-milli 1250)))
      => (reject verify-tau-ratio-exceeded))
     (else => (allow spine-tip-extension-admitted))))

(def (spine-tip-extended-nodes (dn : :fixnum) (ext-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (if (fx>= dn df-cap) df-cap (fxmin df-cap (fx+ dn (fxmax 0 ext-len)))))

(def (spine-tip-parent-index (dn : :fixnum) (tip-idx : :fixnum) (i : :fixnum)) => :fixnum
  (if (fx= i 0) tip-idx (fx- (fx+ dn i) 1)))

(def (fresh-turn-calibration-reset-required? (saved-toks : :fixnum) (old-pos : :fixnum)) => :boolean
  (and (fx= saved-toks 0) (fx> old-pos 0)))

(def (kv-regime-contraction-detected? (old-pos : :fixnum) (new-pos : :fixnum)) => :boolean
  (and (fx>= old-pos 512) (fx>= old-pos (fx* 4 (fxmax 1 new-pos)))))

;; Stream-end KV position alignment law.
(def (kv-sync-aligned-pos
       (has-rec? : :boolean) (pos-before : :fixnum)
       (pos-after : :fixnum) (fed-len : :fixnum)) => :fixnum
  (let ((pb (fxmax 0 pos-before)) (pa (fxmax 0 pos-after)) (fl (fxmax 0 fed-len)))
    (if (fx<= pb pa)
      (let ((delta (fx- pa pb)))
        (cond ((fx<= delta fl) pa)
              ((not has-rec?) (fx+ pb fl))
              (else 0)))
      (if (not has-rec?) pa 0))))

;; Preemptible quiescent post-turn thought-KV excision admission law.
;; Enforces circular SWA ring anti-aliasing (`rollback-len < swa-slack` when `swa-slack > 0`)
;; so background excision never rewinds past future-overwritten SWA KV slots.
(def (quiescent-think-excision-admissible?
       (has-rec? : :boolean) (think-toks : :fixnum) (ans-toks : :fixnum)
       (active-turns : :fixnum) (pos-before : :fixnum) (max-seq : :fixnum)
       (slot-matched? : :boolean) (kv-gen-matched? : :boolean)
       swa-slack: (swa-slack : :fixnum := 0)
       rollback-len: (rollback-len : :fixnum := 0)) => :boolean
  (and (not has-rec?) (fx> think-toks 0) (fx>= ans-toks 8)
       (fx= active-turns 0) (fx>= pos-before 0) (fx>= max-seq 64)
       (fx<= (fx+ pos-before ans-toks) (fx- max-seq 64))
       (or (fx<= swa-slack 0) (fx< rollback-len swa-slack))
       slot-matched? kv-gen-matched?))

(def (quiescent-excision-next-done
       (done : :fixnum) (ans-toks : :fixnum) (chunk-cap : :fixnum) (active-turns : :fixnum)) => :fixnum
  (if (or (not (fx= active-turns 0)) (fx<= chunk-cap 0) (fx>= done ans-toks))
    done
    (fxmin ans-toks (fx+ done chunk-cap))))

(def (reasoning-parser-fastpath-admissible?
       (worker-hint-reasoning? : :boolean) (partial-buf-empty? : :boolean)
       (leading-label-done? : :boolean) (has-angle-bracket? : :boolean)) => :boolean
  (and worker-hint-reasoning? partial-buf-empty? leading-label-done? (not has-angle-bracket?)))

(def (horizon-commit-verify-cap (df-vcap : :fixnum) (df-hw : :fixnum)) => :fixnum
  (fxmin (fxmax 0 df-vcap) (fxmax 0 df-hw)))

(def (superstage-fusion-batch-admissible? (B : :fixnum)) => :boolean
  (and (fx>= B 1) (fx<= B 4)))

;; Quantum-amortized effective tau for pre-draft and prefetch entropy caps.
(decoding-law effective-predraft-tau-milli
  stage:      gate
  law:        'AmortizedTauAndMoeForkGateLaw.effectivePredraftTauMilli
  invariants: '(monotone-in-tau2-tau8 narrow-preserves-tau2 steep-wide-fails-closed lossless-0ulp)
  sealed:     ((min-wide-block 8))
  tunable:    ((wide-amort-num 55 (45 75) pct))
  inputs:     ((tau2-milli : :fixnum)
               (tau8-milli : :fixnum)
               (block-size : :fixnum))
  output:     :fixnum
  body:
    (if (and (fx>= block-size min-wide-block) (fx> tau8-milli 0))
      (fxmin tau2-milli (fxquotient (fx* tau8-milli wide-amort-num) 100))
      tau2-milli))

;; Sparse-MoE expert-union-aware speculative tree fork probability floor (milli).
(decoding-law moe-aware-fork-prob-floor-milli
  stage:      topology
  law:        'AmortizedTauAndMoeForkGateLaw.moeAwareForkFloorMilli
  invariants: '(branch-off-reject dense-identity moe-strictly-more-selective monotone-in-p0 lossless-0ulp)
  sealed:     ((reject-floor 1010)
               (hi-p0 920)
               (mid-p0 700))
  tunable:    ((moe-hi-floor  320 (240 450) milli)
               (moe-mid-floor 280 (200 400) milli)
               (moe-lo-floor  260 (180 380) milli))
  inputs:     ((p0-1-milli : :fixnum)
               (allow-branch? : :boolean)
               (is-moe? : :boolean))
  output:     :fixnum
  body:
    (cond
      ((not allow-branch?) reject-floor)
      ((not is-moe?)
       (cond ((fx>= p0-1-milli hi-p0)  160)
             ((fx>= p0-1-milli mid-p0) 120)
             (else                     100)))
      ((fx>= p0-1-milli hi-p0)  moe-hi-floor)
      ((fx>= p0-1-milli mid-p0) moe-mid-floor)
      (else                     moe-lo-floor)))

;; Sparse-MoE expert-union-aware speculative tree fork count cap.
(decoding-law moe-aware-max-forks
  stage:      topology
  law:        'AmortizedTauAndMoeForkGateLaw.moeAwareMaxForks
  invariants: '(branch-off-zero dense-identity antitone-in-p0 b8-spine-ge-7 lossless-0ulp)
  sealed:     ((hi-p0 920)
               (mid-p0 700))
  tunable:    ((moe-mid-forks 1 (0 2) forks)
               (moe-lo-forks  1 (0 2) forks))
  inputs:     ((p0-1-milli : :fixnum)
               (allow-branch? : :boolean)
               (is-moe? : :boolean))
  output:     :fixnum
  body:
    (cond
      ((not allow-branch?) 0)
      ((not is-moe?)
       (cond ((fx>= p0-1-milli hi-p0)  1)
             ((fx>= p0-1-milli mid-p0) 2)
             (else                     3)))
      ((fx>= p0-1-milli hi-p0)  0)
      ((fx>= p0-1-milli mid-p0) moe-mid-forks)
      (else                     moe-lo-forks)))

;; Monotone telescoping stochastic-dominance calibrated expected length (milli-tokens).
(decoding-law telescoping-calibrated-el-milli
  stage:      calibrate
  law:        'TelescopingCalibrationAndLinearTapePrewarmLaw.telescopingCalibratedElMilli
  invariants: '(b1-identity b2-exact-identity first-order-stochastic-dominance low-p1-fail-closed lossless-0ulp)
  sealed:     ((q16-min 65536)
               (cal-b2-max 95027)
               (cal-fr-max 88474)
               (p1-floor-milli 300))
  tunable:    ()
  inputs:     ((raw-el2-milli : :fixnum)
               (raw-el-k-milli : :fixnum)
               (p1-milli : :fixnum)
               (k : :fixnum)
               (cal-b2-q16 : :fixnum)
               (cal-fr-q16 : :fixnum))
  output:     :fixnum
  body:
    (if (fx<= k 1)
      1000
      (let* ((el2    (clamp-fx raw-el2-milli 1000 2000))
             (cap-m  (fx* k 1000))
             (el-k   (clamp-fx raw-el-k-milli el2 cap-m))
             (d1     (fx- el2 1000))
             (d-tail (fx- el-k el2))
             (c-b2   (if (fx< p1-milli p1-floor-milli) q16-min (clamp-fx cal-b2-q16 q16-min cal-b2-max)))
             (c-fr   (if (fx< p1-milli p1-floor-milli) q16-min (clamp-fx cal-fr-q16 q16-min cal-fr-max)))
             (sc     (fx+ 1000 (fx+ (quotient (* d1 c-b2) q16-min) (quotient (* d-tail c-fr) q16-min)))))
        (fxmin cap-m sc))))

(def (effective-stability-cap-n
       (allow-retroactive-trunc? : :boolean) (veto? : :boolean) (n-acc : :fixnum)) => :fixnum
  (if (and allow-retroactive-trunc? veto? (fx> n-acc 1)) 1 n-acc))

(def (paragraph-loop-effective-min-match (base-min : :fixnum) (suffix-has-cjk? : :boolean)) => :fixnum
  (let ((b (fxmax 8 base-min)))
    (if suffix-has-cjk? b (fxmax 24 (fx* 2 b)))))

(def (think-close-by-skeleton-admissible?
       (in-think? : :boolean) (cskel? : :boolean) (next-stalls : :fixnum)) => :boolean
  (and in-think? cskel? (fx>= next-stalls 3)))

(def (%prewarm-small-sub16 (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (fx<= n 8) (fx= n 12) (fx= n 16)) (list n))
    (else (list 8 (fx- n 8)))))

(def (prewarm-aligned-small-delta-chunks (inram-strided? : :boolean) (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (not inram-strided?) (fx>= n 32)) (list n))
    ((fx<= n 16) (%prewarm-small-sub16 n))
    (else (cons 16 (%prewarm-small-sub16 (fx- n 16))))))

(def (dyadic-small-delta-prefill-chunks (inram-strided? : :boolean) (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (not inram-strided?) (fx>= n 32)) (list n))
    (else
     (let* ((r16 (if (fx>= n 16) (fx- n 16) n))
            (r8  (if (fx>= r16 8) (fx- r16 8) r16))
            (r4  (if (fx>= r8 4) (fx- r8 4) r8))
            (r2  (if (fx>= r4 2) (fx- r4 2) r4))
            (out (if (fx>= r2 1) '(1) '()))
            (out (if (fx>= r4 2) (cons 2 out) out))
            (out (if (fx>= r8 4) (cons 4 out) out))
            (out (if (fx>= r16 8) (cons 8 out) out)))
       (if (fx>= n 16) (cons 16 out) out)))))

(def (inram-ind-cache-prefill-width? (inram-strided? : :boolean) (w : :fixnum)) => :boolean
  (and inram-strided?
       (or (fx= w 1) (fx= w 2) (fx= w 4) (fx= w 8) (fx= w 16) (fx= w 32) (fx= w 64))))

(def (inram-ind-cache-b1-pruner-admissible? (inram-strided? : :boolean) (nops : :fixnum)) => :boolean
  (and inram-strided? (fx> nops 1)))

(def (shortlist-prewarm-mode-tag-required? (cs32-active? : :boolean) (pos : :fixnum)) => :boolean
  (and cs32-active? (fx>= pos 128)))

(def (inram-prefill-effective-cert-rank
       (lm? : :boolean) (op-end : :fixnum) (nops : :fixnum) (raw-rank : :fixnum)) => :fixnum
  (if (and (not lm?) (fx= op-end nops)) 2 raw-rank))

(def (inram-ind-cache-prefill-stage-slots (inram-strided? : :boolean)) => :list
  (if inram-strided? '(0 1) '(0)))

(def (inram-prefill-chunk-stage-slot (chunk-idx : :fixnum)) => :fixnum
  (bitwise-and (fxmax 0 chunk-idx) 1))

(def (inram-prefill-slot-closure-complete?
       (inram-strided? : :boolean) (slot0-prewarmed? : :boolean) (slot1-prewarmed? : :boolean)) => :boolean
  (and slot0-prewarmed? (or (not inram-strided?) slot1-prewarmed?)))
