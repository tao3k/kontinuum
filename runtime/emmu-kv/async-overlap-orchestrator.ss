;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Actor-Fanout Zero-Bubble Ping-Pong Dual-Engine Overlap &
;;; Hysteresis-Guarded EMMU KV Tier Migration Orchestrator
;;; (`runtime/emmu-kv/async-overlap-orchestrator.ss`, ADR-0104).
;;;
;;; Layer Rank 2 (strictly above `runtime/substrate-bridge` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;; Strictly ZERO `:t`/`:Any`, ZERO blocking thread sleeps, ZERO env overrides.

(import
 :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor)

(export emmu-pingpong-overlap-plan
        make-emmu-pingpong-overlap-plan
        emmu-pingpong-overlap-plan?
        emmu-pingpong-overlap-plan-batch-size
        emmu-pingpong-overlap-plan-split-pos
        emmu-pingpong-overlap-plan-n-layers
        emmu-pingpong-overlap-plan-wave-domain
        emmu-pingpong-overlap-plan-emmu-slices
        emmu-pingpong-overlap-plan-ffn-slices
        emmu-pingpong-overlap-plan-workers
        emmu-tier-hysteresis-policy
        make-emmu-tier-hysteresis-policy
        emmu-tier-hysteresis-policy?
        emmu-tier-hysteresis-policy-promote-bps
        emmu-tier-hysteresis-policy-demote-bps
        emmu-tier-hysteresis-policy-cooldown-waves
        emmu-tier-hysteresis-policy-max-hot-interior
        compile-emmu-pingpong-overlap-plan/caps
        compile-emmu-pingpong-overlap-plan
        compile-emmu-tier-hysteresis-policy
        decide-emmu-block-tier-migration
        migrate-emmu-block-tier!
        execute-emmu-pingpong-unified-steal-fanout!
        execute-emmu-pingpong-async-engine-fanout!)

(defstruct emmu-pingpong-overlap-plan
  ((batch-size  : :fixnum)
   (split-pos   : :fixnum)
   (n-layers    : :fixnum)
   (wave-domain : :fixnum)
   (emmu-slices : :fixnum)
   (ffn-slices  : :fixnum)
   (workers     : :fixnum))
  final: #t)

(defstruct emmu-tier-hysteresis-policy
  ((promote-bps      : :fixnum)
   (demote-bps       : :fixnum)
   (cooldown-waves   : :fixnum)
   (max-hot-interior : :fixnum))
  final: #t)

(def (compile-emmu-pingpong-overlap-plan/caps (caps : substrate-caps)
                                              (batch-size : :fixnum)
                                              (split-pos : :fixnum)
                                              (n-layers : :fixnum)
                                              (wave-domain : :fixnum)
                                              (req-domains : :u32vector)
                                              (emmu-slices : :fixnum)
                                              (ffn-slices : :fixnum)
                                              (desired-workers : :fixnum := 0)) => emmu-pingpong-overlap-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-pingpong-overlap-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 2) (fx<= batch-size 64)
               (fx>= split-pos 1) (fx< split-pos batch-size)
               (fx>= n-layers 1)
               (fx> wave-domain 0)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx>= emmu-slices 1) (fx>= ffn-slices 1))
    (error "compile-emmu-pingpong-overlap-plan/caps: invalid ping-pong micro-batch split"
           batch-size split-pos n-layers wave-domain emmu-slices ffn-slices))
  ;; Fail-closed Weaver tenant check across ALL requests in both micro-batches
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-pingpong-overlap-plan/caps: cross-tenant Weaver violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (tot     (fx+ emmu-slices ffn-slices))
         (workers (fxmin tot
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr))))
    (make-emmu-pingpong-overlap-plan
      batch-size split-pos n-layers wave-domain emmu-slices ffn-slices workers)))

(def (compile-emmu-pingpong-overlap-plan (batch-size : :fixnum)
                                         (split-pos : :fixnum)
                                         (n-layers : :fixnum)
                                         (wave-domain : :fixnum)
                                         (req-domains : :u32vector)
                                         (emmu-slices : :fixnum)
                                         (ffn-slices : :fixnum)
                                         (desired-workers : :fixnum := 0)) => emmu-pingpong-overlap-plan
  (compile-emmu-pingpong-overlap-plan/caps (active-substrate-caps)
                                           batch-size split-pos n-layers wave-domain
                                           req-domains emmu-slices ffn-slices desired-workers))

(def (compile-emmu-tier-hysteresis-policy (promote-bps : :fixnum)
                                          (demote-bps : :fixnum)
                                          (cooldown-waves : :fixnum)
                                          (max-hot-interior : :fixnum)) => emmu-tier-hysteresis-policy
  (unless (and (fx> promote-bps demote-bps)
               (fx>= demote-bps 0)
               (fx<= promote-bps 10000)
               (fx>= cooldown-waves 0)
               (fx>= max-hot-interior 0))
    (error "compile-emmu-tier-hysteresis-policy: invalid hysteresis deadband or bounds"
           promote-bps demote-bps cooldown-waves max-hot-interior))
  (make-emmu-tier-hysteresis-policy promote-bps demote-bps cooldown-waves max-hot-interior))

;; Exact Scheme policy mirror of proved Lean 4 + CBMC hysteresis decision contract.
(def (decide-emmu-block-tier-migration (policy : emmu-tier-hysteresis-policy)
                                       (cur-tier : :fixnum)
                                       (blk : :fixnum)
                                       (n-blocks : :fixnum)
                                       (n-sink : :fixnum)
                                       (n-local : :fixnum)
                                       (attn-mass-bps : :fixnum)
                                       (elapsed-waves : :fixnum)
                                       (hot-interior-cnt : :fixnum)) => :symbol
  (using (pol policy :- emmu-tier-hysteresis-policy)
    (cond
     ((or (fx<= n-blocks 0) (fx< blk 0) (fx>= blk n-blocks)
          (fx< cur-tier 0) (fx> cur-tier +emmu-kv-tier-q4-warm+))
      'noop)
     ((fx< elapsed-waves pol.cooldown-waves)
      'noop)
     ((fx= cur-tier +emmu-kv-tier-q4-warm+)
      (if (and (fx>= attn-mass-bps pol.promote-bps)
               (fx< hot-interior-cnt pol.max-hot-interior))
        'promote-q8
        'noop))
     (else
      ;; Red-Team sink & local blocks NEVER offload to Q4_WARM!
      (if (or (fx< blk n-sink) (fx>= (fx+ blk n-local) n-blocks))
        'noop
        (if (fx<= attn-mass-bps pol.demote-bps)
          'offload-q4
          'noop))))))

(def (migrate-emmu-block-tier! (blk-dom-u32 : :u32vector)
                               (blk-seq-u32 : :u32vector)
                               (blk-tier-u8 : :u8vector)
                               (k8-u8 : :u8vector)
                               (k8-scales : :f32vector)
                               (v8-u8 : :u8vector)
                               (v8-scales : :f32vector)
                               (k4-u8 : :u8vector)
                               (k4-scales : :f32vector)
                               (v4-u8 : :u8vector)
                               (v4-scales : :f32vector)
                               (kv-head : :fixnum)
                               (blk : :fixnum)
                               (n-kv-heads : :fixnum)
                               (n-blocks : :fixnum)
                               (blk-tokens : :fixnum)
                               (head-dim : :fixnum)
                               (wave-domain : :fixnum)
                               (n-sink : :fixnum)
                               (n-local : :fixnum)
                               (target-tier : :fixnum)) => :boolean
  (let ((ok (emmu-migrate-block-tier!
              blk-dom-u32 blk-seq-u32 blk-tier-u8
              k8-u8 k8-scales v8-u8 v8-scales
              k4-u8 k4-scales v4-u8 v4-scales
              kv-head blk n-kv-heads n-blocks blk-tokens head-dim
              wave-domain n-sink n-local target-tier)))
    (unless (fx= ok 1)
      (error "migrate-emmu-block-tier!: fail-closed C Seqlock tier migration rejected"
             kv-head blk target-tier wave-domain))
    #t))

;; Unified Chase-Lev Work-Stealing Ping-Pong Overlap:
;;   Runs EMMU(L, MB1) and FFN(L, MB0) inside ONE single Chase-Lev wave of
;;   `(emmu-slices + ffn-slices)` items across all P-cores: zero thread-spawn
;;   overhead, automatic cross-engine work-stealing, and strict 0-ULP equivalence!
;;   - `emmu-slice-fn!` receives `(layer mb-id slice-idx)` where `mb-id` is `0` or `1`
;;   - `ffn-slice-fn!`  receives `(layer mb-id slice-idx)` where `mb-id` is `0` or `1`
(def (execute-emmu-pingpong-unified-steal-fanout! (plan : emmu-pingpong-overlap-plan)
                                               (slab-pool : worker-slab-pool)
                                               (emmu-slice-fn! : :procedure)
                                               (ffn-slice-fn! : :procedure)) => :fixnum
  (using (p plan :- emmu-pingpong-overlap-plan)
    (let ((nl    p.n-layers)
          (es    p.emmu-slices)
          (fs    p.ffn-slices)
          (tot   (fx+ p.emmu-slices p.ffn-slices))
          (w     p.workers))
      ;; Prologue: Layer 0, MB0 EMMU
      (dynamic-wave-execute-fanout!
        es slab-pool
        (lambda (_wid _slab sidx) (emmu-slice-fn! 0 0 sidx))
        (fxmin es w) 1)
      ;; Zero-Bubble Interior Ping-Pong Stages (`2 * N - 1` overlapped stages!)
      (let lp ((L 0 :- :fixnum))
        (when (fx< L nl)
          ;; Stage A: EMMU(L, MB1) || FFN(L, MB0) in ONE unified Chase-Lev wave!
          (dynamic-wave-execute-fanout!
            tot slab-pool
            (lambda (_wid _slab idx)
              (if (fx< idx es)
                (emmu-slice-fn! L 1 idx)
                (ffn-slice-fn! L 0 (fx- idx es))))
            w 1)
          ;; Stage B: if next layer exists, EMMU(L+1, MB0) || FFN(L, MB1) in ONE wave!
          (let ((L1 (fx+ L 1)))
            (when (fx< L1 nl)
              (dynamic-wave-execute-fanout!
                tot slab-pool
                (lambda (_wid _slab idx)
                  (if (fx< idx es)
                    (emmu-slice-fn! L1 0 idx)
                    (ffn-slice-fn! L 1 (fx- idx es))))
                w 1)))
          (lp (fx+ L 1))))
      ;; Epilogue: Final Layer (nl - 1), MB1 FFN
      (dynamic-wave-execute-fanout!
        fs slab-pool
        (lambda (_wid _slab sidx) (ffn-slice-fn! (fx- nl 1) 1 sidx))
        (fxmin fs w) 1)
      (fx- (fx* 2 nl) 1))))

;; True Heterogeneous Dual-Engine Async Overlap (`dynamic-wave-execute-async!` || GPU-VPT):
;;   Submits CPU-EMMU slices asynchronously onto the Actor-Fanout Chase-Lev pool while
;;   simultaneously executing the external GPU-VPT/FFN command callback on the caller thread!
(def (execute-emmu-pingpong-async-engine-fanout! (plan : emmu-pingpong-overlap-plan)
                                              (slab-pool : worker-slab-pool)
                                              (cpu-emmu-slice-fn! : :procedure)
                                              (gpu-ffn-wave-fn! : :procedure)) => :fixnum
  (using (p plan :- emmu-pingpong-overlap-plan)
    (let ((nl p.n-layers)
          (es p.emmu-slices)
          (w  p.workers))
      ;; Prologue: Layer 0, MB0 CPU-EMMU
      (dynamic-wave-execute-fanout!
        es slab-pool
        (lambda (_wid _slab sidx) (cpu-emmu-slice-fn! 0 0 sidx))
        (fxmin es w) 1)
      (let lp ((L 0 :- :fixnum))
        (when (fx< L nl)
          ;; Stage A: Async CPU-EMMU(L, MB1) || GPU-VPT FFN(L, MB0)
          (let ((h (dynamic-wave-execute-async!
                     es slab-pool
                     (lambda (_wid _slab sidx) (cpu-emmu-slice-fn! L 1 sidx))
                     (fxmin es w) 1)))
            (gpu-ffn-wave-fn! L 0)
            (dynamic-wave-await! h))
          ;; Stage B: Async CPU-EMMU(L+1, MB0) || GPU-VPT FFN(L, MB1)
          (let ((L1 (fx+ L 1)))
            (when (fx< L1 nl)
              (let ((h (dynamic-wave-execute-async!
                         es slab-pool
                         (lambda (_wid _slab sidx) (cpu-emmu-slice-fn! L1 0 sidx))
                         (fxmin es w) 1)))
                (gpu-ffn-wave-fn! L 1)
                (dynamic-wave-await! h))))
          (lp (fx+ L 1))))
      ;; Epilogue: Final Layer, MB1 GPU-VPT FFN
      (gpu-ffn-wave-fn! (fx- nl 1) 1)
      (fx- (fx* 2 nl) 1))))
