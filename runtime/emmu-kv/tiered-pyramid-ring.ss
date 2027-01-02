;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tiered Q4_K / Q2_EMMU On-GPU Requantized Pyramidal Mega-Wave x 0-ULP Merkle
;;; x Open N-Bank Disjoint Async Ring (`runtime/emmu-kv/tiered-pyramid-ring.ss`,
;;; `ADR-0111` x `REQ-EMMU-68..71`).
;;;
;;; Pure Hexagonal Yuanxu DI:
;;;   - Zero hardcoded model names or layer counts.
;;;   - Zero static imports of unselected sibling `./runtime/` modules.
;;;   - Unifies On-GPU `Q4_K -> Q2_EMMU` cold-tail requantization (`-39.3%` RAM,
;;;     atomic VPT bank flip), `O(B)` Half-Core Radix Pyramidal Compaction
;;;     (`100% -> 50% -> 25%` bounded by `sink + tail + P_uniq`), `0-ULP` Merkle
;;;     Compaction (`B_logical <= 4,096 -> B_unique`), Monotone Spine-Join,
;;;     Online GPU ExFold + Serpentine SLC, and Open `N`-Bank (`N in [2..4]`) Ring.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)

(export +tpr-cap-on-gpu-q2-requant+
        +tpr-cap-pyramid-merkle+
        +tpr-cap-open-nbank-ring+
        +tpr-cap-audit-q4k-lock+
        tiered-pyramid-ring-caps
        emmu-has-tiered-pyramid-ring?
        tiered-pyramid-ring-engine
        tiered-pyramid-ring-engine?
        tiered-pyramid-ring-engine-n-layers
        tiered-pyramid-ring-engine-n-experts
        tiered-pyramid-ring-engine-hidden-dim
        tiered-pyramid-ring-engine-sparse-ffn-dim
        tiered-pyramid-ring-engine-shared-ffn-dim
        tiered-pyramid-ring-engine-max-batch
        tiered-pyramid-ring-engine-top-k
        tiered-pyramid-ring-engine-n-banks
        open-tiered-pyramid-ring-engine!
        close-tiered-pyramid-ring-engine!
        tpr-requant-report
        tpr-requant-report?
        tpr-requant-report-gpu-ms
        tpr-requant-report-ram-savings-pct
        tpr-requant-report-full-q4k-bytes
        tpr-requant-report-tiered-bytes
        requant-tiered-vpt-cold-to-q2!
        restore-tiered-vpt-full-q4k!
        tpr-ring-exec-result
        tpr-ring-exec-result?
        tpr-ring-exec-result-total-gpu-ms
        tpr-ring-exec-result-wall-ms
        tpr-ring-exec-result-eff-tok-per-sec
        tpr-ring-exec-result-b-logical
        tpr-ring-exec-result-b-unique
        tpr-ring-exec-result-b-final-layer
        tpr-ring-exec-result-prot-bypasses
        tpr-ring-exec-result-unprot-bypasses
        tpr-ring-exec-result-nan-count
        execute-tiered-pyramid-megawave-ring!)

(def +tpr-cap-on-gpu-q2-requant+ 1)
(def +tpr-cap-pyramid-merkle+    2)
(def +tpr-cap-open-nbank-ring+   4)
(def +tpr-cap-audit-q4k-lock+    8)

(def (tiered-pyramid-ring-caps) => :fixnum
  (:- (tpr-cap-mask) :fixnum))

(def (emmu-has-tiered-pyramid-ring?) => :boolean
  (= (bitwise-and (tiered-pyramid-ring-caps) 15) 15))

(defstruct tiered-pyramid-ring-engine
  (handle-box
   (n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (hidden-dim     : :fixnum)
   (sparse-ffn-dim : :fixnum)
   (shared-ffn-dim : :fixnum)
   (max-batch      : :fixnum)
   (top-k          : :fixnum)
   (n-banks        : :fixnum))
  transparent: #t)

(def (open-tiered-pyramid-ring-engine! (n-layers : :fixnum)
                                       (n-experts : :fixnum)
                                       (hidden-dim : :fixnum)
                                       (sparse-ffn-dim : :fixnum)
                                       (shared-ffn-dim : :fixnum)
                                       (max-batch : :fixnum)
                                       (top-k : :fixnum)
                                       (n-banks : :fixnum := 2)
                                       (ram-budget-mib : :fixnum := 512)
                                       (min-headroom-mib : :fixnum := 2048))
  (let ((h (tpr-open
             n-layers n-experts hidden-dim sparse-ffn-dim shared-ffn-dim
             max-batch top-k n-banks ram-budget-mib min-headroom-mib)))
    (if (= h 0)
      #f
      (make-tiered-pyramid-ring-engine
        (make-atomic-box h) n-layers n-experts hidden-dim sparse-ffn-dim shared-ffn-dim
        max-batch top-k n-banks))))

(def (close-tiered-pyramid-ring-engine! (eng :~ tiered-pyramid-ring-engine?)) => :void
  (let* ((bx (tiered-pyramid-ring-engine-handle-box eng))
         (h  (atomic-box-swap! bx 0 (memory-order acquire-release))))
    (when (and (integer? h) (> h 0))
      (tpr-close! h))))

(defstruct tpr-requant-report
  ((gpu-ms          : :flonum)
   (ram-savings-pct : :flonum)
   (full-q4k-bytes  : :integer)
   (tiered-bytes    : :integer))
  transparent: #t)

(def (requant-tiered-vpt-cold-to-q2! (eng :~ tiered-pyramid-ring-engine?)
                                     (n-hot-experts : :fixnum := 12))
  (let ((h (atomic-box-ref (tiered-pyramid-ring-engine-handle-box eng) (memory-order acquire))))
    (if (= h 0)
      #f
      (let ((f2 (make-f64vector 2 0.0))
            (u2 (make-u64vector 2 0)))
        (let ((ok (tpr-requant-q2! h n-hot-experts f2 u2)))
          (if (fx= ok 1)
            (make-tpr-requant-report
              (f64vector-ref f2 0) (f64vector-ref f2 1)
              (u64vector-ref u2 0) (u64vector-ref u2 1))
            #f))))))

(def (restore-tiered-vpt-full-q4k! (eng :~ tiered-pyramid-ring-engine?)) => :boolean
  (let ((h (atomic-box-ref (tiered-pyramid-ring-engine-handle-box eng) (memory-order acquire))))
    (and (> h 0) (fx= (tpr-restore-q4k! h) 1))))

(defstruct tpr-ring-exec-result
  ((total-gpu-ms    : :flonum)
   (wall-ms         : :flonum)
   (eff-tok-per-sec : :flonum)
   (b-logical       : :fixnum)
   (b-unique        : :fixnum)
   (b-final-layer   : :fixnum)
   (prot-bypasses   : :fixnum)
   (unprot-bypasses : :fixnum)
   (nan-count       : :fixnum))
  transparent: #t)

(def (execute-tiered-pyramid-megawave-ring!
       (eng :~ tiered-pyramid-ring-engine?)
       (n-waves : :fixnum)
       (n-banks : :fixnum)
       (x-logical :~ f32vector?)
       (tokens :~ u32vector?)
       (req-domains :~ u32vector?)
       (req-policy-seals :~ u64vector?)
       (logical-spine-bits :~ u32vector?)
       (logical-surprisal :~ f32vector?)
       (y-final-out :~ f32vector?)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (layer-start : :fixnum)
       (layer-count : :fixnum)
       (tenant-domain : :fixnum)
       base-epoch:        (base-epoch : :integer := 0)
       shallow-layers:    (shallow-layers : :fixnum := 4)
       mid-end-layer:     (mid-end-layer : :fixnum := 10)
       min-survival-bps:  (min-surv-bps : :fixnum := 2500)
       sink-tokens:       (sink-tokens : :fixnum := 16)
       local-tail-tokens: (tail-tokens : :fixnum := 16)
       waves-fused:       (waves-fused : :fixnum := 4)
       group-cap:         (group-cap : :fixnum := 256)
       bypass-tau-bps:    (bypass-tau-bps : :fixnum := 0)
       tau-fold-bps:      (tau-fold-bps : :fixnum := 0)
       merkle-compact?:   (merkle? : :boolean := #t)
       serpentine-slc?:   (serp? : :boolean := #t)
       ws-shuf?:          (shuf? : :boolean := #t)
       audit-exact?:      (audit-exact? : :boolean := #f)
       online-exfold?:    (online-exfold? : :boolean := #f)
       n-hot-experts:     (n-hot : :fixnum := 12))
  (let ((h (atomic-box-ref (tiered-pyramid-ring-engine-handle-box eng) (memory-order acquire))))
    (if (= h 0)
      #f
      (let* ((flags (+ (if merkle? 1 0)
                       (if serp? 2 0)
                       (if shuf? 4 0)
                       (if audit-exact? 8 0)
                       (if online-exfold? 16 0)))
             (cfg   (make-u32vector 18 0))
             (f3    (make-f64vector 3 0.0))
             (u6    (make-u32vector 6 0)))
        (u32vector-set! cfg 0  n-waves)
        (u32vector-set! cfg 1  n-banks)
        (u32vector-set! cfg 2  n-reqs)
        (u32vector-set! cfg 3  seq-len)
        (u32vector-set! cfg 4  layer-start)
        (u32vector-set! cfg 5  layer-count)
        (u32vector-set! cfg 6  shallow-layers)
        (u32vector-set! cfg 7  mid-end-layer)
        (u32vector-set! cfg 8  min-surv-bps)
        (u32vector-set! cfg 9  sink-tokens)
        (u32vector-set! cfg 10 tail-tokens)
        (u32vector-set! cfg 11 waves-fused)
        (u32vector-set! cfg 12 group-cap)
        (u32vector-set! cfg 13 bypass-tau-bps)
        (u32vector-set! cfg 14 tau-fold-bps)
        (u32vector-set! cfg 15 flags)
        (u32vector-set! cfg 16 tenant-domain)
        (u32vector-set! cfg 17 n-hot)
        (let ((ok (tpr-execute-ring!
                    h x-logical tokens req-domains req-policy-seals
                    logical-spine-bits logical-surprisal cfg base-epoch
                    y-final-out f3 u6)))
          (if (fx= ok 1)
            (make-tpr-ring-exec-result
              (f64vector-ref f3 0) (f64vector-ref f3 1) (f64vector-ref f3 2)
              (u32vector-ref u6 0) (u32vector-ref u6 1) (u32vector-ref u6 2)
              (u32vector-ref u6 3) (u32vector-ref u6 4) (u32vector-ref u6 5))
            #f))))))
