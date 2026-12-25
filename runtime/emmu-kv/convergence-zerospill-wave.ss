;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Hexagonal Policy Owner for ADR-0112:
;;;   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
;;;   x Zero-Spill Paired-AMX x Compact FP16 Activation Pipe x Autonomous Single-CB
;;;   Cold-Tail VPT Migration x Heterogeneous Context-Ceiling Stage-0 Governor
;;;   (`runtime/emmu-kv/convergence-zerospill-wave.ss`, `Runtime.emmu +convergence-zerospill-wave`).
;;;
;;; Strict Gerbil-Scheme and C Frameworks Separation:
;;;   - ALL policy heuristics, crossover thresholds, audit-exact closure,
;;;     heterogeneous Stage-0 pacing, and capability sealing live in Scheme.
;;;   - C11 bridge (`csrc/core/substrate_convergence_zerospill_wave.c`) is
;;;     stateless mechanism (`policy_bits == 0`).
;;;   - ZERO hardcoded model names or layer counts; ZERO `getenv()`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn))

(export ConvergenceZeroSpillWavePolicy
        make-convergence-zerospill-wave-policy
        convergence-zerospill-wave-policy?
        convergence-zerospill-wave-caps
        plan-convergence-zerospill-wave
        open-convergence-zerospill-wave-engine
        close-convergence-zerospill-wave-engine!
        migrate-cold-tail-online!
        restore-czw-full-q4k!
        execute-convergence-zerospill-wave-ring!
        execute-whole-layer-hetero-convergence-wave!)

(defstruct ConvergenceZeroSpillWavePolicy
  (n-waves n-banks shallow-layers mid-end-layer min-survival-bps
   sink-tokens local-tail-tokens waves-fused group-cap
   bypass-tau-bps tau-fold-bps n-hot-experts min-hot-floor
   min-pyramid-b-uniq conv-skip-tau-bps conv-max-skip-streak
   l-ctx-tokens
   enable-merkle? enable-serpentine? enable-ws-shuf?
   audit-exact? enable-online-exfold?
   enable-decoupled-dag? enable-par-zerospill?
   enable-compact-act? enable-adaptive-crossover?
   ram-budget-mib min-headroom-mib)
  transparent: #t)

(def (make-convergence-zerospill-wave-policy
      n-waves: (n-waves : :fixnum := 4)
      n-banks: (n-banks : :fixnum := 2)
      shallow-layers: (shallow-layers : :fixnum := 4)
      mid-end-layer: (mid-end-layer : :fixnum := 8)
      min-survival-bps: (min-survival-bps : :fixnum := 2500)
      sink-tokens: (sink-tokens : :fixnum := 16)
      local-tail-tokens: (local-tail-tokens : :fixnum := 32)
      waves-fused: (waves-fused : :fixnum := 4)
      group-cap: (group-cap : :fixnum := 256)
      bypass-tau-bps: (bypass-tau-bps : :fixnum := 4000)
      tau-fold-bps: (tau-fold-bps : :fixnum := 9200)
      n-hot-experts: (n-hot-experts : :fixnum := 12)
      min-hot-floor: (min-hot-floor : :fixnum := 8)
      min-pyramid-b-uniq: (min-pyramid-b-uniq : :fixnum := 768)
      conv-skip-tau-bps: (conv-skip-tau-bps : :fixnum := 2500)
      conv-max-skip-streak: (conv-max-skip-streak : :fixnum := 2)
      l-ctx-tokens: (l-ctx-tokens : :fixnum := 16384)
      enable-merkle?: (enable-merkle? : :boolean := #t)
      enable-serpentine?: (enable-serpentine? : :boolean := #t)
      enable-ws-shuf?: (enable-ws-shuf? : :boolean := #t)
      audit-exact?: (audit-exact? : :boolean := #f)
      enable-online-exfold?: (enable-online-exfold? : :boolean := #t)
      enable-decoupled-dag?: (enable-decoupled-dag? : :boolean := #t)
      enable-par-zerospill?: (enable-par-zerospill? : :boolean := #t)
      enable-compact-act?: (enable-compact-act? : :boolean := #t)
      enable-adaptive-crossover?: (enable-adaptive-crossover? : :boolean := #t)
      ram-budget-mib: (ram-budget-mib : :fixnum := 512)
      min-headroom-mib: (min-headroom-mib : :fixnum := 2048))
  (unless (and (>= n-waves 1) (<= n-waves 64))
    (error "make-convergence-zerospill-wave-policy: n-waves must be in 1..64" n-waves))
  (unless (and (>= n-banks 2) (<= n-banks 4))
    (error "make-convergence-zerospill-wave-policy: n-banks must be in 2..4" n-banks))
  (unless (and (>= min-survival-bps 2500) (<= min-survival-bps 10000))
    (error "make-convergence-zerospill-wave-policy: min-survival-bps must be in 2500..10000" min-survival-bps))
  (unless (and (>= conv-skip-tau-bps 0) (<= conv-skip-tau-bps 5000))
    (error "make-convergence-zerospill-wave-policy: conv-skip-tau-bps must be in 0..5000" conv-skip-tau-bps))
  (unless (and (>= conv-max-skip-streak 1) (<= conv-max-skip-streak 3))
    (error "make-convergence-zerospill-wave-policy: conv-max-skip-streak must be in 1..3" conv-max-skip-streak))
  (unless (and (>= n-hot-experts min-hot-floor) (>= min-hot-floor 1))
    (error "make-convergence-zerospill-wave-policy: n-hot-experts must be >= min-hot-floor >= 1"
           n-hot-experts min-hot-floor))
  (make-ConvergenceZeroSpillWavePolicy
   n-waves n-banks shallow-layers mid-end-layer min-survival-bps
   sink-tokens local-tail-tokens waves-fused group-cap
   (if audit-exact? 0 bypass-tau-bps)
   (if audit-exact? 0 tau-fold-bps)
   n-hot-experts min-hot-floor
   min-pyramid-b-uniq
   (if audit-exact? 0 conv-skip-tau-bps)
   conv-max-skip-streak
   l-ctx-tokens
   enable-merkle? enable-serpentine? enable-ws-shuf?
   audit-exact? (and (not audit-exact?) enable-online-exfold?)
   enable-decoupled-dag? enable-par-zerospill?
   enable-compact-act? enable-adaptive-crossover?
   ram-budget-mib min-headroom-mib))

(def (convergence-zerospill-wave-policy? x)
  (ConvergenceZeroSpillWavePolicy? x))

(def (convergence-zerospill-wave-caps)
  (czw-cap-mask))

(def (czw-policy-flags (pol : ConvergenceZeroSpillWavePolicy))
  (+ (if (ConvergenceZeroSpillWavePolicy-enable-merkle? pol) 1 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-serpentine? pol) 2 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-ws-shuf? pol) 4 0)
     (if (ConvergenceZeroSpillWavePolicy-audit-exact? pol) 8 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-online-exfold? pol) 16 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-decoupled-dag? pol) 32 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-par-zerospill? pol) 64 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-compact-act? pol) 128 0)
     (if (ConvergenceZeroSpillWavePolicy-enable-adaptive-crossover? pol) 256 0)))

(def (plan-convergence-zerospill-wave
      (pol : ConvergenceZeroSpillWavePolicy)
      (b-unique : :fixnum)
      (layer-count : :fixnum)
      (hidden-dim : :fixnum)
      (tenant-domain : :fixnum))
  (unless (> tenant-domain 0)
    (error "plan-convergence-zerospill-wave: tenant-domain must be > 0" tenant-domain))
  (let* ((audit? (ConvergenceZeroSpillWavePolicy-audit-exact? pol))
         (adapt? (ConvergenceZeroSpillWavePolicy-enable-adaptive-crossover? pol))
         (min-b  (ConvergenceZeroSpillWavePolicy-min-pyramid-b-uniq pol))
         (force-flat? (or audit? (and adapt? (< b-unique min-b))))
         (par-zs? (and (ConvergenceZeroSpillWavePolicy-enable-par-zerospill? pol)
                       (>= hidden-dim 64) (= (modulo hidden-dim 64) 0)))
         (compact? (and par-zs? (ConvergenceZeroSpillWavePolicy-enable-compact-act? pol)))
         (eff-tau (if (or audit? (not compact?)) 0
                      (ConvergenceZeroSpillWavePolicy-conv-skip-tau-bps pol)))
         (saved-bytes (if compact? (* layer-count b-unique hidden-dim 4) 0)))
    (list (cons 'audit-exact? audit?)
          (cons 'pyramid-enabled? (and (not force-flat?) (> layer-count 1)))
          (cons 'adaptive-flat-bypass? (and (not audit?) adapt? (< b-unique min-b)))
          (cons 'par-zerospill? par-zs?)
          (cons 'compact-act-pipe? compact?)
          (cons 'eff-conv-tau-bps eff-tau)
          (cons 'saved-act-write-bytes saved-bytes)
          (cons 'n-banks (ConvergenceZeroSpillWavePolicy-n-banks pol))
          (cons 'n-waves (ConvergenceZeroSpillWavePolicy-n-waves pol)))))

(def (open-convergence-zerospill-wave-engine
      (n-layers : :fixnum)
      (n-experts : :fixnum)
      (hidden-dim : :fixnum)
      (sparse-ffn-dim : :fixnum)
      (shared-ffn-dim : :fixnum)
      (max-batch : :fixnum)
      (top-k : :fixnum)
      (pol : ConvergenceZeroSpillWavePolicy))
  (let ((h (czw-open
            n-layers n-experts hidden-dim sparse-ffn-dim shared-ffn-dim
            max-batch top-k
            (ConvergenceZeroSpillWavePolicy-n-banks pol)
            (ConvergenceZeroSpillWavePolicy-ram-budget-mib pol)
            (ConvergenceZeroSpillWavePolicy-min-headroom-mib pol))))
    (when (= h 0)
      (error "open-convergence-zerospill-wave-engine: native open failed (check RAM headroom/dims)"))
    h))

(def (close-convergence-zerospill-wave-engine! handle)
  (when (and (integer? handle) (> handle 0))
    (czw-close! handle)))

(def (migrate-cold-tail-online!
      handle
      (pol : ConvergenceZeroSpillWavePolicy))
  (when (ConvergenceZeroSpillWavePolicy-audit-exact? pol)
    (error "migrate-cold-tail-online!: strictly forbidden in Audit-Exact mode"))
  (let ((out-f64 (make-f64vector 2 0.0))
        (out-u64 (make-u64vector 3 0)))
    (let ((rc (czw-migrate-cold!
               handle
               (ConvergenceZeroSpillWavePolicy-n-hot-experts pol)
               (ConvergenceZeroSpillWavePolicy-min-hot-floor pol)
               0
               out-f64 out-u64)))
      (unless (= rc 0)
        (error "migrate-cold-tail-online!: native single-CB migration failed" rc))
      (list (cons 'single-cb-gpu-ms (f64vector-ref out-f64 0))
            (cons 'ram-savings-pct (f64vector-ref out-f64 1))
            (cons 'full-q4k-bytes (u64vector-ref out-u64 0))
            (cons 'tiered-bytes (u64vector-ref out-u64 1))
            (cons 'migrated-experts (u64vector-ref out-u64 2))))))

(def (restore-czw-full-q4k! handle)
  (let ((rc (czw-restore-q4k! handle)))
    (unless (= rc 0)
      (error "restore-czw-full-q4k!: restore failed" rc))
    #t))

(def (execute-convergence-zerospill-wave-ring!
      handle
      (x-logical : :f32vector)
      (tokens : :u32vector)
      (req-domains : :u32vector)
      (req-policy-seals : :u64vector)
      (logical-spine-bits : :u32vector)
      (logical-surprisal : :f32vector)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (layer-start : :fixnum)
      (layer-count : :fixnum)
      (tenant-domain : :fixnum)
      (base-epoch : :fixnum)
      (pol : ConvergenceZeroSpillWavePolicy))
  (let* ((hdim (czw-hdim handle))
         (b-log (* n-reqs seq-len))
         (y-out (make-f32vector (* b-log hdim) 0.0))
         (out-f64 (make-f64vector 4 0.0))
         (out-u32 (make-u32vector 9 0))
         (cfg (u32vector
               (ConvergenceZeroSpillWavePolicy-n-waves pol)
               (ConvergenceZeroSpillWavePolicy-n-banks pol)
               n-reqs seq-len layer-start layer-count
               (ConvergenceZeroSpillWavePolicy-shallow-layers pol)
               (ConvergenceZeroSpillWavePolicy-mid-end-layer pol)
               (ConvergenceZeroSpillWavePolicy-min-survival-bps pol)
               (ConvergenceZeroSpillWavePolicy-sink-tokens pol)
               (ConvergenceZeroSpillWavePolicy-local-tail-tokens pol)
               (ConvergenceZeroSpillWavePolicy-waves-fused pol)
               (ConvergenceZeroSpillWavePolicy-group-cap pol)
               (ConvergenceZeroSpillWavePolicy-bypass-tau-bps pol)
               (ConvergenceZeroSpillWavePolicy-tau-fold-bps pol)
               (czw-policy-flags pol)
               tenant-domain
               (ConvergenceZeroSpillWavePolicy-n-hot-experts pol)
               (ConvergenceZeroSpillWavePolicy-min-pyramid-b-uniq pol)
               (ConvergenceZeroSpillWavePolicy-conv-skip-tau-bps pol)
               (ConvergenceZeroSpillWavePolicy-conv-max-skip-streak pol)
               (ConvergenceZeroSpillWavePolicy-l-ctx-tokens pol)))
         (rc (czw-execute-ring!
              handle x-logical tokens req-domains req-policy-seals
              logical-spine-bits logical-surprisal cfg base-epoch
              y-out out-f64 out-u32)))
    (unless (= rc 0)
      (error "execute-convergence-zerospill-wave-ring!: native ring exec failed" rc))
    (list (cons 'y-out y-out)
          (cons 'total-gpu-ms (f64vector-ref out-f64 0))
          (cons 'wall-ms (f64vector-ref out-f64 1))
          (cons 'eff-tok-per-sec (f64vector-ref out-f64 2))
          (cons 'saved-act-mib (f64vector-ref out-f64 3))
          (cons 'b-logical (u32vector-ref out-u32 0))
          (cons 'b-unique (u32vector-ref out-u32 1))
          (cons 'b-final-layer (u32vector-ref out-u32 2))
          (cons 'prot-bypasses (u32vector-ref out-u32 3))
          (cons 'unprot-bypasses (u32vector-ref out-u32 4))
          (cons 'nan-count (u32vector-ref out-u32 5))
          (cons 'pyramid-active (= (u32vector-ref out-u32 6) 1))
          (cons 'stage0-tier (u32vector-ref out-u32 7))
          (cons 'eff-conv-tau-bps (u32vector-ref out-u32 8)))))

(def (execute-whole-layer-hetero-convergence-wave!
      handle
      (x-logical : :f32vector)
      (tokens : :u32vector)
      (req-domains : :u32vector)
      (req-policy-seals : :u64vector)
      (logical-spine-bits : :u32vector)
      (logical-surprisal : :f32vector)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (layer-start : :fixnum)
      (layer-count : :fixnum)
      (tenant-domain : :fixnum)
      (base-epoch : :fixnum)
      (pol : ConvergenceZeroSpillWavePolicy)
      (stage0-fn #f))
  (let* ((stage0-done (make-atomic-fxbox 0))
         (stage0-th
          (host-thread-spawn
           (lambda ()
             (let loop ((i 0))
               (when (< i n-reqs)
                 (when stage0-fn (stage0-fn i))
                 (atomic-fxbox-fetch-add! stage0-done 1 (memory-order relaxed))
                 (loop (+ i 1)))))))
         (gpu-res
          (execute-convergence-zerospill-wave-ring!
           handle x-logical tokens req-domains req-policy-seals
           logical-spine-bits logical-surprisal
           n-reqs seq-len layer-start layer-count
           tenant-domain base-epoch pol)))
    (host-thread-join! stage0-th)
    (append gpu-res (list (cons 'stage0-reqs-completed (atomic-fxbox-ref stage0-done (memory-order acquire)))))))
