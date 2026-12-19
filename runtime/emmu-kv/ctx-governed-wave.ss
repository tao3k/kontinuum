;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature:
;;;   Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
;;;   x Live Native Mach UMA Pressure Sensor x Governed Online EMA Dispatch
;;;   (`runtime/emmu-kv/ctx-governed-wave.ss`, open-cardinality semantic naming).
;;;
;;; Strictly ZERO sibling static imports (`runtime/emmu-kv/*` isolation), ZERO
;;; hardcoded model names or layer counts, and exact 1:1 mirror of pure-C11
;;; contract `csrc/include/kont_emmu_ctx_governed_wave_bridge.h`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler :std/sync/atomic)

(export +cgw-cap-active-shared+
        +cgw-cap-spine-pure+
        +cgw-cap-joint-mass-kmin+
        +cgw-cap-ctx-ceiling-gov+
        +cgw-cap-uma-probe+
        +cgw-cap-all+
        +cgw-max-tenant-domain+
        +cgw-bps-scale+
        +cgw-min-router-mass-bps+
        +cgw-min-retention-floor-bps+
        +cgw-min-avail-floor-mib+
        +cgw-max-span-tokens+
        +cgw-regime-efficiency-host+
        +cgw-regime-performance-host+
        +cgw-regime-pyramid-accel+
        CtxGovernedWavePolicy
        CtxGovernedWavePolicy?
        CtxGovernedWavePolicy-zero-penalty-ctx-tokens
        CtxGovernedWavePolicy-hard-ceiling-ctx-tokens
        CtxGovernedWavePolicy-eff-core-ctx-limit
        CtxGovernedWavePolicy-min-retention-bps
        CtxGovernedWavePolicy-surprisal-full-bps
        CtxGovernedWavePolicy-min-live-avail-mib
        CtxGovernedWavePolicy-min-router-mass-bps
        CtxGovernedWavePolicy-min-dn-energy-mass-bps
        CtxGovernedWavePolicy-enable-active-shared?
        CtxGovernedWavePolicy-enable-spine-pure?
        CtxGovernedWavePolicy-req-k-min
        CtxGovernedWavePolicy-conv-skip-tau-bps
        CtxGovernedWavePolicy-conv-max-skip-streak
        CtxGovernedWavePolicy-graded-k-ceil-bps
        CtxGovernedWavePolicy-graded-k-floor
        CtxGovernedWavePolicy-dn-block-energy-mass-bps
        CtxGovernedWavePolicy-dn-min-active-blocks
        CtxGovernedWavePolicy-enable-compact-act?
        CtxGovernedWavePolicy-audit-exact?
        ctx-governed-wave-caps
        emmu-has-ctx-governed-wave?
        probe-uma-headroom
        valid-tenant-domain?
        compose-effective-k-min
        make-ctx-governed-wave-policy
        plan-ctx-governed-wave
        select-governed-ema-dispatch
        execute-ctx-governed-ring!
        execute-ctx-governed-full-wave! ctx-governed-wave-fault-count reset-ctx-governed-wave-fault-count!)
(def *ctx-governed-wave-fault-count* (make-atomic-fxbox 0)) (def (ctx-governed-wave-fault-count) => :fixnum (atomic-fxbox-ref *ctx-governed-wave-fault-count* (memory-order acquire))) (def (reset-ctx-governed-wave-fault-count!) => :void (atomic-fxbox-set! *ctx-governed-wave-fault-count* 0 (memory-order release)) (void)) (def (%ctx-governed-wave-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *ctx-governed-wave-fault-count* 1 (memory-order relaxed)) 0) (def (%ctx-governed-wave-record-fault-neg1! _e) => :fixnum (atomic-fxbox-fetch-add! *ctx-governed-wave-fault-count* 1 (memory-order relaxed)) -1)

(def +cgw-cap-active-shared+        1)
(def +cgw-cap-spine-pure+           2)
(def +cgw-cap-joint-mass-kmin+      4)
(def +cgw-cap-ctx-ceiling-gov+      8)
(def +cgw-cap-uma-probe+      16)
(def +cgw-cap-all+                 31)
(def +cgw-max-tenant-domain+ 4294967295)

(def +cgw-bps-scale+            10000)
(def +cgw-min-router-mass-bps+   5000)
(def +cgw-min-retention-floor-bps+ 2500)
(def +cgw-min-avail-floor-mib+   2048)
(def +cgw-max-span-tokens+     262144)

(def +cgw-regime-efficiency-host+  'efficiency-host)
(def +cgw-regime-performance-host+ 'performance-host)
(def +cgw-regime-pyramid-accel+    'pyramid-accel)

(def (%cgw-clamp x lo hi)
  (cond ((< x lo) lo) ((> x hi) hi) (else x)))

(def (ctx-governed-wave-caps)
  (let ((raw (with-catch %ctx-governed-wave-record-fault-zero! (lambda () (cgw-cap-mask)))))
    (:- (if (fixnum? raw) raw 0) :fixnum)))

(def (emmu-has-ctx-governed-wave?)
  (= (bitwise-and (ctx-governed-wave-caps) +cgw-cap-all+) +cgw-cap-all+))

(def (valid-tenant-domain? tenant)
  (and (integer? tenant)
       (exact? tenant)
       (>= tenant 1)
       (<= tenant +cgw-max-tenant-domain+)))

(def (probe-uma-headroom)
  (let* ((out (make-u32vector 3 0))
         (rc  (with-catch %ctx-governed-wave-record-fault-neg1! (lambda () (host-probe-uma-headroom! out)))))
    (if (= rc 0)
        (list (cons 'ok? #t)
              (cons 'live-avail-mib (u32vector-ref out 0))
              (cons 'total-ram-mib (u32vector-ref out 1))
              (cons 'os-pressure-level (u32vector-ref out 2)))
        (list (cons 'ok? #f)
              (cons 'live-avail-mib 0)
              (cons 'total-ram-mib 0)
              (cons 'os-pressure-level 2)))))

(defstruct CtxGovernedWavePolicy
  (zero-penalty-ctx-tokens
   hard-ceiling-ctx-tokens
   eff-core-ctx-limit
   min-retention-bps
   surprisal-full-bps
   min-live-avail-mib
   min-router-mass-bps
   min-dn-energy-mass-bps
   enable-active-shared?
   enable-spine-pure?
   req-k-min
   conv-skip-tau-bps
   conv-max-skip-streak
   graded-k-ceil-bps
   graded-k-floor
   dn-block-energy-mass-bps
   dn-min-active-blocks
   enable-compact-act?
   audit-exact?)
  transparent: #t)

(def (make-ctx-governed-wave-policy
       zero-penalty-ctx-tokens: (zp : :fixnum := 32768)
       hard-ceiling-ctx-tokens: (hc : :fixnum := 131072)
       eff-core-ctx-limit: (ec : :fixnum := 8192)
       min-retention-bps: (mret : :fixnum := 2500)
       surprisal-full-bps: (sfull : :fixnum := 8000)
       min-live-avail-mib: (mavail : :fixnum := 2048)
       min-router-mass-bps: (mrmass : :fixnum := 7500)
       min-dn-energy-mass-bps: (mdmass : :fixnum := 7500)
       enable-active-shared?: (ash? : :boolean := #t)
       enable-spine-pure?: (spp? : :boolean := #t)
       req-k-min: (rkmin : :fixnum := 2)
       conv-skip-tau-bps: (ctau : :fixnum := 150)
       conv-max-skip-streak: (cstr : :fixnum := 3)
       graded-k-ceil-bps: (gceil : :fixnum := 8500)
       graded-k-floor: (gflr : :fixnum := 2)
       dn-block-energy-mass-bps: (dmass : :fixnum := 8500)
       dn-min-active-blocks: (dmin : :fixnum := 1)
       enable-compact-act?: (cact? : :boolean := #t)
       audit-exact?: (audit? : :boolean := #f))
  (let* ((eff-zp (max 1 zp))
         (eff-hc (max (+ eff-zp 1) (min (+ eff-zp +cgw-max-span-tokens+) hc)))
         (eff-ec (%cgw-clamp ec 0 eff-zp))
         (eff-mr (%cgw-clamp mret +cgw-min-retention-floor-bps+ +cgw-bps-scale+))
         (eff-sf (%cgw-clamp sfull 1 +cgw-bps-scale+))
         (eff-ma (max +cgw-min-avail-floor-mib+ mavail))
         (eff-rm (%cgw-clamp mrmass +cgw-min-router-mass-bps+ +cgw-bps-scale+))
         (eff-dm (%cgw-clamp mdmass +cgw-min-router-mass-bps+ +cgw-bps-scale+)))
    (make-CtxGovernedWavePolicy
      eff-zp eff-hc eff-ec eff-mr eff-sf eff-ma eff-rm eff-dm
      ash? spp? (max 1 rkmin)
      (%cgw-clamp ctau 0 +cgw-bps-scale+)
      (%cgw-clamp cstr 1 16)
      (%cgw-clamp gceil 0 +cgw-bps-scale+)
      (max 1 gflr)
      (%cgw-clamp dmass 0 +cgw-bps-scale+)
      (max 1 dmin)
      cact? audit?)))

(def (compose-effective-k-min (top-k : :fixnum)
                              (req-k-min : :fixnum)
                              (eff-router-mass-bps : :fixnum)
                              (audit-exact? : :boolean))
  (cond
   ((<= top-k 0) 0)
   ((or audit-exact? (>= eff-router-mass-bps +cgw-bps-scale+)) top-k)
   (else
    (let ((base-k (%cgw-clamp req-k-min 1 top-k)))
      (if (<= eff-router-mass-bps +cgw-min-router-mass-bps+)
          base-k
          (let* ((span-k (- top-k base-k))
                 (above (- eff-router-mass-bps +cgw-min-router-mass-bps+))
                 (lift-k (quotient (* span-k above) 5000)))
            (%cgw-clamp (+ base-k lift-k) base-k top-k)))))))

(def (plan-ctx-governed-wave
       (pol : CtxGovernedWavePolicy)
       tenant-domain
       (top-k : :fixnum)
       (sparse-ffn-dim : :fixnum)
       (context-tokens : :fixnum)
       (wave-surprisal-bps : :fixnum)
       (live-avail-mib : :fixnum)
       (os-pressure-level : :fixnum)
       group-cap: (gcap : :fixnum := 128))
  (when (not (valid-tenant-domain? tenant-domain))
    (error "plan-ctx-governed-wave: invalid tenant_domain" tenant-domain))
  (when (or (<= top-k 0) (<= sparse-ffn-dim 0) (< context-tokens 0)
            (< wave-surprisal-bps 0) (> wave-surprisal-bps +cgw-bps-scale+)
            (< live-avail-mib 0) (< os-pressure-level 0)
            (< gcap 1) (> gcap 256))
    (error "plan-ctx-governed-wave: invalid telemetry or shape"))
  (let* ((zp    (CtxGovernedWavePolicy-zero-penalty-ctx-tokens pol))
         (hc    (CtxGovernedWavePolicy-hard-ceiling-ctx-tokens pol))
         (ec    (CtxGovernedWavePolicy-eff-core-ctx-limit pol))
         (mr    (CtxGovernedWavePolicy-min-retention-bps pol))
         (sf    (CtxGovernedWavePolicy-surprisal-full-bps pol))
         (ma    (CtxGovernedWavePolicy-min-live-avail-mib pol))
         (rmmin (CtxGovernedWavePolicy-min-router-mass-bps pol))
         (dmmin (CtxGovernedWavePolicy-min-dn-energy-mass-bps pol))
         (audit? (CtxGovernedWavePolicy-audit-exact? pol))
         (cact?  (CtxGovernedWavePolicy-enable-compact-act? pol))
         (admit? (and (= os-pressure-level 0) (>= live-avail-mib ma)))
         (regime (cond
                  ((not admit?) +cgw-regime-efficiency-host+)
                  ((and (<= context-tokens ec) (< wave-surprisal-bps sf))
                   +cgw-regime-efficiency-host+)
                  ((<= context-tokens zp) +cgw-regime-performance-host+)
                  (else +cgw-regime-pyramid-accel+)))
         (ret-bps
          (cond
           (audit? +cgw-bps-scale+)
           ((<= context-tokens zp) +cgw-bps-scale+)
           (else
            (let* ((span-ctx (- hc zp))
                   (over (min span-ctx (- context-tokens zp)))
                   (drop-span (- +cgw-bps-scale+ mr))
                   (ctx-drop (quotient (* over drop-span) span-ctx))
                   (base-ret (- +cgw-bps-scale+ ctx-drop))
                   (eff-surp (min sf wave-surprisal-bps))
                   (deficit (- +cgw-bps-scale+ base-ret))
                   (lift (quotient (* deficit eff-surp) sf)))
              (%cgw-clamp (+ base-ret lift) mr +cgw-bps-scale+)))))
         (r-drop (- +cgw-bps-scale+ ret-bps))
         (gov-rmass
          (if audit?
              +cgw-bps-scale+
              (max rmmin (- +cgw-bps-scale+ (quotient (* r-drop (- +cgw-bps-scale+ rmmin)) +cgw-bps-scale+)))))
         (gov-dmass
          (if audit?
              +cgw-bps-scale+
              (max dmmin (- +cgw-bps-scale+ (quotient (* r-drop (- +cgw-bps-scale+ dmmin)) +cgw-bps-scale+))))))
    (if (not admit?)
        (list (cons 'admit-accel-wave? #f)
              (cons 'exec-regime +cgw-regime-efficiency-host+)
              (cons 'retention-bps ret-bps)
              (cons 'use-active-shared? #f)
              (cons 'use-spine-pure? #f)
              (cons 'eff-router-mass-bps +cgw-bps-scale+)
              (cons 'eff-k-min top-k)
              (cons 'eff-conv-tau-bps 0)
              (cons 'eff-graded-ceil-bps 0)
              (cons 'eff-graded-floor top-k)
              (cons 'eff-dn-mass-bps +cgw-bps-scale+)
              (cons 'use-graded-k? #f)
              (cons 'use-blk-sparse-dn? #f)
              (cons 'active-lever-count 0)
              (cons 'audit-exact? audit?))
        (let* ((req-dm (CtxGovernedWavePolicy-dn-block-energy-mass-bps pol))
               (eff-dm (cond
                        ((or audit? (>= wave-surprisal-bps sf)) +cgw-bps-scale+)
                        ((and (>= req-dm +cgw-min-router-mass-bps+) (< req-dm +cgw-bps-scale+))
                         (max dmmin (min req-dm gov-dmass)))
                        (else gov-dmass)))
               (nblks (quotient sparse-ffn-dim 64))
               (use-dn? (and (not audit?) cact? (> nblks 1)
                             (>= eff-dm +cgw-min-router-mass-bps+) (< eff-dm +cgw-bps-scale+)))
               (eff-ctau (if audit? 0 (CtxGovernedWavePolicy-conv-skip-tau-bps pol)))
               (req-gc (CtxGovernedWavePolicy-graded-k-ceil-bps pol))
               (use-gk? (and (not audit?) (> req-gc 0) (> top-k 1)))
               (eff-gc (if use-gk? req-gc 0))
               (eff-gf (if use-gk? (%cgw-clamp (CtxGovernedWavePolicy-graded-k-floor pol) 1 top-k) top-k))
               (eff-kmin (compose-effective-k-min top-k (CtxGovernedWavePolicy-req-k-min pol) gov-rmass audit?))
               (use-ash? (and (not audit?) cact? (CtxGovernedWavePolicy-enable-active-shared? pol)))
               (use-spp? (and cact? (CtxGovernedWavePolicy-enable-spine-pure? pol)))
               (levers (+ 8 1 1
                          (if cact? 1 0)
                          (if use-gk? 1 0)
                          (if use-dn? 1 0)
                          (if use-ash? 1 0)
                          (if use-spp? 1 0)
                          (if (or (< gov-rmass +cgw-bps-scale+) (< eff-kmin top-k)) 1 0))))
          (list (cons 'admit-accel-wave? #t)
                (cons 'exec-regime regime)
                (cons 'retention-bps ret-bps)
                (cons 'use-active-shared? use-ash?)
                (cons 'use-spine-pure? use-spp?)
                (cons 'eff-router-mass-bps gov-rmass)
                (cons 'eff-k-min eff-kmin)
                (cons 'eff-conv-tau-bps eff-ctau)
                (cons 'eff-graded-ceil-bps eff-gc)
                (cons 'eff-graded-floor eff-gf)
                (cons 'eff-dn-mass-bps eff-dm)
                (cons 'use-graded-k? use-gk?)
                (cons 'use-blk-sparse-dn? use-dn?)
                (cons 'active-lever-count levers)
                (cons 'audit-exact? audit?))))))

(def (select-governed-ema-dispatch (admit-accel-wave? : :boolean)
                                   (ema-gpu-us : :fixnum)
                                   (ema-lmhead-us : :fixnum)
                                   (ema-spawn-us : :fixnum)
                                   (audit-exact? : :boolean))
  (let* ((inline-us (+ (max 1 ema-gpu-us) (max 0 ema-lmhead-us)))
         (async-us  (+ (max (max 1 ema-gpu-us) (max 0 ema-lmhead-us)) (max 0 ema-spawn-us)))
         (press?    (not admit-accel-wave?))
         (use-async? (and (not press?) (not audit-exact?) (< async-us inline-us)))
         (mode      (if use-async? 'async-overlap 'inline))
         (chosen    (if use-async? async-us inline-us)))
    (list (cons 'dispatch-mode mode)
          (cons 'inline-cost-us inline-us)
          (cons 'async-cost-us async-us)
          (cons 'chosen-cost-us chosen)
          (cons 'forced-inline-by-pressure? press?))))

(def (execute-ctx-governed-ring!
       handle
       (x-logical : :f32vector)
       (tokens : :u32vector)
       (req-domains : :u32vector)
       (req-policy-seals : :u64vector)
       (logical-spine-bits : :u32vector)
       (logical-surprisal : :f32vector)
       (pol : CtxGovernedWavePolicy)
       (n-waves : :fixnum)
       (n-banks : :fixnum)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (layer-start : :fixnum)
       (layer-count : :fixnum)
       (y-final-out : :f32vector)
       tenant-domain: (tenant : :integer := 1)
       shallow-layers: (shallow : :fixnum := 2)
       mid-end-layer: (mid-end : :fixnum := 6)
       min-survival-bps: (min-surv : :fixnum := 2500)
       sink-tokens: (sink : :fixnum := 4)
       tail-tokens: (tail : :fixnum := 16)
       waves-fused: (wf : :fixnum := 1)
       group-cap: (gcap : :fixnum := 128)
       bypass-tau-bps: (btau : :fixnum := 9500)
       tau-fold-bps: (tfold : :fixnum := 8500)
       n-hot-experts: (nhot : :fixnum := 12)
       min-pyramid-b-uniq: (min-pyr-b : :fixnum := 768)
       l-ctx-tokens: (lctx : :fixnum := 64)
       wave-surprisal-bps: (wsurp : :fixnum := 1000)
       enable-merkle?: (merkle? : :boolean := #t)
       enable-serpentine?: (serp? : :boolean := #t)
       enable-ws-shuf?: (shuf? : :boolean := #t)
       enable-online-exfold?: (exf? : :boolean := #t)
       enable-decoupled-dag?: (dag? : :boolean := #t)
       enable-par-zerospill?: (pzs? : :boolean := #t)
       enable-adaptive-crossover?: (adap? : :boolean := #t)
       base-epoch: (ep : :fixnum := 1))
  (when (not (and (integer? handle) (> handle 0)))
    (error "execute-ctx-governed-ring!: invalid handle"))
  (when (not (valid-tenant-domain? tenant))
    (error "execute-ctx-governed-ring!: invalid tenant_domain" tenant))
  (let* ((audit? (CtxGovernedWavePolicy-audit-exact? pol))
         (cact?  (CtxGovernedWavePolicy-enable-compact-act? pol))
         (flags (+ (if merkle? 1 0)
                   (if serp? 2 0)
                   (if shuf? 4 0)
                   (if audit? 8 0)
                   (if exf? 16 0)
                   (if dag? 32 0)
                   (if pzs? 64 0)
                   (if cact? 128 0)
                   (if adap? 256 0)))
         (cfg (make-u32vector 34 0))
         (f64 (make-f64vector 4 0.0))
         (u15 (make-u32vector 15 0)))
    (u32vector-set! cfg 0 n-waves)
    (u32vector-set! cfg 1 n-banks)
    (u32vector-set! cfg 2 n-reqs)
    (u32vector-set! cfg 3 seq-len)
    (u32vector-set! cfg 4 layer-start)
    (u32vector-set! cfg 5 layer-count)
    (u32vector-set! cfg 6 shallow)
    (u32vector-set! cfg 7 mid-end)
    (u32vector-set! cfg 8 min-surv)
    (u32vector-set! cfg 9 sink)
    (u32vector-set! cfg 10 tail)
    (u32vector-set! cfg 11 wf)
    (u32vector-set! cfg 12 gcap)
    (u32vector-set! cfg 13 btau)
    (u32vector-set! cfg 14 tfold)
    (u32vector-set! cfg 15 flags)
    (u32vector-set! cfg 16 tenant)
    (u32vector-set! cfg 17 nhot)
    (u32vector-set! cfg 18 min-pyr-b)
    (u32vector-set! cfg 19 (CtxGovernedWavePolicy-conv-skip-tau-bps pol))
    (u32vector-set! cfg 20 (CtxGovernedWavePolicy-conv-max-skip-streak pol))
    (u32vector-set! cfg 21 lctx)
    (u32vector-set! cfg 22 (CtxGovernedWavePolicy-graded-k-ceil-bps pol))
    (u32vector-set! cfg 23 (CtxGovernedWavePolicy-graded-k-floor pol))
    (u32vector-set! cfg 24 (CtxGovernedWavePolicy-dn-block-energy-mass-bps pol))
    (u32vector-set! cfg 25 (CtxGovernedWavePolicy-dn-min-active-blocks pol))
    (u32vector-set! cfg 26 (if (CtxGovernedWavePolicy-enable-active-shared? pol) 1 0))
    (u32vector-set! cfg 27 (if (CtxGovernedWavePolicy-enable-spine-pure? pol) 1 0))
    (u32vector-set! cfg 28 (CtxGovernedWavePolicy-req-k-min pol))
    (u32vector-set! cfg 29 wsurp)
    (u32vector-set! cfg 30 (CtxGovernedWavePolicy-zero-penalty-ctx-tokens pol))
    (u32vector-set! cfg 31 (CtxGovernedWavePolicy-hard-ceiling-ctx-tokens pol))
    (u32vector-set! cfg 32 (CtxGovernedWavePolicy-min-router-mass-bps pol))
    (u32vector-set! cfg 33 (CtxGovernedWavePolicy-min-dn-energy-mass-bps pol))
    (let ((rc (czw-execute-ring-governed!
                handle x-logical tokens req-domains req-policy-seals
                logical-spine-bits logical-surprisal cfg ep y-final-out f64 u15)))
      (unless (= rc 0)
        (error "execute-ctx-governed-ring! failed" rc))
      (list (cons 'gpu-ms (f64vector-ref f64 0))
            (cons 'wall-ms (f64vector-ref f64 1))
            (cons 'eff-tok-per-sec (f64vector-ref f64 2))
            (cons 'saved-act-mib (f64vector-ref f64 3))
            (cons 'b-logical (u32vector-ref u15 0))
            (cons 'b-unique (u32vector-ref u15 1))
            (cons 'b-final (u32vector-ref u15 2))
            (cons 'protected-bypassed (u32vector-ref u15 3))
            (cons 'unprotected-bypassed (u32vector-ref u15 4))
            (cons 'nan-inf-count (u32vector-ref u15 5))
            (cons 'pyramid-active? (= (u32vector-ref u15 6) 1))
            (cons 'stage0-tier (u32vector-ref u15 7))
            (cons 'eff-conv-tau-bps (u32vector-ref u15 8))
            (cons 'eff-graded-ceil-bps (u32vector-ref u15 9))
            (cons 'eff-dn-mass-bps (u32vector-ref u15 10))
            (cons 'use-active-shared? (= (u32vector-ref u15 11) 1))
            (cons 'use-spine-pure? (= (u32vector-ref u15 12) 1))
            (cons 'eff-router-mass-bps (u32vector-ref u15 13))
            (cons 'eff-k-min (u32vector-ref u15 14))))))

(def (execute-ctx-governed-full-wave!
       czw-handle
       head-handle
       (x-logical : :f32vector)
       (tokens : :u32vector)
       (req-domains : :u32vector)
       (req-policy-seals : :u64vector)
       (logical-spine-bits : :u32vector)
       (logical-surprisal : :f32vector)
       (union-cands : :u32vector)
       (pol : CtxGovernedWavePolicy)
       (n-waves : :fixnum)
       (n-banks : :fixnum)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (layer-start : :fixnum)
       (layer-count : :fixnum)
       (hidden-dim : :fixnum)
       (y-final-out : :f32vector)
       tenant-domain: (tenant : :integer := 1)
       group-cap: (gcap : :fixnum := 128)
       l-ctx-tokens: (lctx : :fixnum := 64)
       wave-surprisal-bps: (wsurp : :fixnum := 1000)
       margin-tau-milli: (mtau : :fixnum := 250)
       base-epoch: (ep : :fixnum := 1))
  (when (not (and (integer? head-handle) (> head-handle 0)))
    (error "execute-ctx-governed-end2end-wave!: invalid head-handle"))
  (let* ((bb (execute-ctx-governed-ring!
               czw-handle x-logical tokens req-domains req-policy-seals
               logical-spine-bits logical-surprisal pol
               n-waves n-banks n-reqs seq-len layer-start layer-count y-final-out
               tenant-domain: tenant group-cap: gcap l-ctx-tokens: lctx
               wave-surprisal-bps: wsurp base-epoch: ep))
         (n-cands (u32vector-length union-cands))
         (t1-ids (make-u32vector n-reqs 0))
         (t1-s   (make-f32vector n-reqs 0.0))
         (t2-s   (make-f32vector n-reqs 0.0))
         (dmask  (make-u32vector 8 0))
         (hf64   (make-f64vector 3 0.0))
         (hu32   (make-u32vector 4 0))
         (hcfg   (u32vector n-reqs seq-len tenant n-cands 4 mtau
                            (if (CtxGovernedWavePolicy-audit-exact? pol) 1 0)))
         (rc-h   (e2e-proj-sparse!
                   head-handle y-final-out req-domains union-cands hcfg
                   0.0 t1-ids t1-s t2-s dmask hf64 hu32)))
    (unless (= rc-h 0) (error "execute-ctx-governed-full-wave!: sparse head score failed" rc-h))
    (let* ((bb-ms (cdr (assq 'wall-ms bb)))
           (hd-ms (f64vector-ref hf64 0))
           (e2e-ms (+ bb-ms hd-ms))
           (e2e-tps (if (> e2e-ms 1e-6)
                        (/ (* (exact->inexact (* n-reqs seq-len n-waves)) 1000.0) e2e-ms)
                        0.0)))
      (append bb
              (list (cons 'head-ms hd-ms)
                    (cons 'e2e-wall-ms e2e-ms)
                    (cons 'e2e-tok-per-sec e2e-tps)
                    (cons 'dirty-count (u32vector-ref hu32 0))
                    (cons 'clean-frozen (u32vector-ref hu32 1))
                    (cons 'head-nan-count (u32vector-ref hu32 2)))))))
