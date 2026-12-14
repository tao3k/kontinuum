;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature:
;;;   Escape-Velocity Residual Compaction x Autonomous Cold-Tail VPT Residency
;;;   x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine
;;;   (`runtime/emmu-kv/escape-residency-wave.ss`, open-cardinality semantic naming).
;;;
;;; Strictly ZERO sibling static imports (`runtime/emmu-kv/*` isolation), ZERO
;;; hardcoded model names or layer counts, and exact 1:1 mirror of pure-C11
;;; contract `csrc/include/kont_emmu_escape_residency_bridge.h`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)

(export +erw-cap-escape-compact+
        +erw-cap-auto-tier-residency+
        +erw-cap-causal-firewall+
        +erw-cap-tdp-qos-pacing+
        +erw-cap-closed-loop-wave+
        +erw-cap-all+
        +erw-max-draft-window+
        +erw-bps-scale+
        +erw-max-gain-bps+
        +erw-min-avail-floor-mib+
        +erw-max-tenant-domain+
        +erw-res-steady-full+
        +erw-res-migrate-cold+
        +erw-res-steady-tiered+
        +erw-res-restore-full+
        +erw-res-suspend-host+
        +erw-fw-clear+
        +erw-fw-quarantined+
        +erw-fw-act-keep+
        +erw-fw-act-trip+
        +erw-fw-act-reset+
        +erw-tdp-qos-efficiency-bg+
        +erw-tdp-qos-utility-paced+
        +erw-tdp-qos-interactive-p+
        EscapeResidencyPolicy
        EscapeResidencyPolicy?
        EscapeResidencyPolicy-allow-plane-b?
        EscapeResidencyPolicy-allow-plane-a?
        EscapeResidencyPolicy-draft-window
        EscapeResidencyPolicy-auto-tier-requested?
        EscapeResidencyPolicy-tier-trigger-avail-mib
        EscapeResidencyPolicy-min-avail-floor-mib
        EscapeResidencyPolicy-min-hot-floor
        EscapeResidencyPolicy-reserve-p-cores-for-os?
        EscapeResidencyPolicy-zero-penalty-ctx-tokens
        EscapeResidencyPolicy-hard-ceiling-ctx-tokens
        EscapeResidencyPolicy-min-router-mass-bps
        EscapeResidencyPolicy-min-dn-energy-mass-bps
        EscapeResidencyPolicy-enable-active-shared?
        EscapeResidencyPolicy-enable-spine-pure?
        EscapeResidencyPolicy-req-k-min
        EscapeResidencyPolicy-audit-exact?
        CausalFirewallState
        CausalFirewallState?
        CausalFirewallState-tenant-domain
        CausalFirewallState-quarantined?
        CausalFirewallState-trip-count
        CausalFirewallState-reset-count
        escape-residency-wave-caps
        emmu-has-escape-residency-wave?
        erw-valid-tenant-domain?
        make-escape-residency-policy
        make-causal-firewall-state
        step-causal-firewall!
        plan-residency-action
        plan-escape-compaction
        select-tdp-qos-tier
        compute-effective-task-tok-s
        plan-escape-residency-wave
        execute-escape-residency-ring!
        execute-escape-residency-full-wave!)

(def +erw-cap-escape-compact+      1)
(def +erw-cap-auto-tier-residency+ 2)
(def +erw-cap-causal-firewall+     4)
(def +erw-cap-tdp-qos-pacing+      8)
(def +erw-cap-closed-loop-wave+    16)
(def +erw-cap-all+                 31)

(def +erw-max-draft-window+        63)
(def +erw-bps-scale+               10000)
(def +erw-max-gain-bps+            10000000)
(def +erw-min-avail-floor-mib+     2048)
(def +erw-max-tenant-domain+       #xFFFFFFFF)

(def +erw-res-steady-full+         0)
(def +erw-res-migrate-cold+        1)
(def +erw-res-steady-tiered+       2)
(def +erw-res-restore-full+        3)
(def +erw-res-suspend-host+        4)

(def +erw-fw-clear+                0)
(def +erw-fw-quarantined+          1)

(def +erw-fw-act-keep+             0)
(def +erw-fw-act-trip+             1)
(def +erw-fw-act-reset+            2)

(def +erw-tdp-qos-efficiency-bg+   0)
(def +erw-tdp-qos-utility-paced+   1)
(def +erw-tdp-qos-interactive-p+   2)

(defstruct EscapeResidencyPolicy
  (allow-plane-b?
   allow-plane-a?
   draft-window
   auto-tier-requested?
   tier-trigger-avail-mib
   min-avail-floor-mib
   min-hot-floor
   reserve-p-cores-for-os?
   zero-penalty-ctx-tokens
   hard-ceiling-ctx-tokens
   min-router-mass-bps
   min-dn-energy-mass-bps
   enable-active-shared?
   enable-spine-pure?
   req-k-min
   audit-exact?)
  transparent: #t)

(defstruct CausalFirewallState
  (tenant-domain
   quarantined?
   trip-count
   reset-count)
  transparent: #t)

(def (escape-residency-wave-caps)
  (:- (erw-cap-mask) :fixnum))

(def (emmu-has-escape-residency-wave?)
  (= (bitwise-and (escape-residency-wave-caps) +erw-cap-all+) +erw-cap-all+))

(def (erw-valid-tenant-domain? tenant)
  (and (integer? tenant)
       (exact? tenant)
       (>= tenant 1)
       (<= tenant +erw-max-tenant-domain+)))

(def (make-escape-residency-policy
      allow-plane-b?:          (allow-b? #t)
      allow-plane-a?:          (allow-a? #t)
      draft-window:            (draft-w 16)
      auto-tier-requested?:    (auto-tier? #f)
      tier-trigger-avail-mib:  (tier-trig 10240)
      min-avail-floor-mib:     (min-avail 2048)
      min-hot-floor:           (min-hot 4)
      reserve-p-cores-for-os?: (res-p? #t)
      zero-penalty-ctx-tokens: (zp-ctx 32768)
      hard-ceiling-ctx-tokens: (hc-ctx 131072)
      min-router-mass-bps:     (mrmass 7500)
      min-dn-energy-mass-bps:  (mdmass 7500)
      enable-active-shared?:   (ash? #t)
      enable-spine-pure?:      (spp? #t)
      req-k-min:               (req-kmin 2)
      audit-exact?:            (audit? #f))
  (when (or (not (integer? draft-w)) (< draft-w 1) (> draft-w +erw-max-draft-window+))
    (error "invalid draft-window [1..63]" draft-w))
  (when (or (not (integer? min-avail)) (< min-avail +erw-min-avail-floor-mib+))
    (error "min-avail-floor-mib below desktop smoothness floor" min-avail))
  (when (or (not (integer? tier-trig)) (< tier-trig min-avail))
    (error "tier-trigger-avail-mib must be >= min-avail-floor-mib" tier-trig min-avail))
  (when (or (not (integer? min-hot)) (< min-hot 1))
    (error "min-hot-floor must be >= 1" min-hot))
  (when (or (not (integer? zp-ctx)) (not (integer? hc-ctx)) (<= zp-ctx 0) (<= hc-ctx zp-ctx))
    (error "invalid context ceiling bounds" zp-ctx hc-ctx))
  (when (or (not (integer? mrmass)) (< mrmass 5000) (> mrmass +erw-bps-scale+))
    (error "invalid min-router-mass-bps [5000..10000]" mrmass))
  (when (or (not (integer? mdmass)) (< mdmass 5000) (> mdmass +erw-bps-scale+))
    (error "invalid min-dn-energy-mass-bps [5000..10000]" mdmass))
  (when (or (not (integer? req-kmin)) (< req-kmin 1))
    (error "req-k-min must be >= 1" req-kmin))
  (make-EscapeResidencyPolicy
    (if allow-b? #t #f)
    (if allow-a? #t #f)
    draft-w
    (if auto-tier? #t #f)
    tier-trig
    min-avail
    min-hot
    (if res-p? #t #f)
    zp-ctx
    hc-ctx
    mrmass
    mdmass
    (if ash? #t #f)
    (if spp? #t #f)
    req-kmin
    (if audit? #t #f)))

(def (make-causal-firewall-state tenant-domain)
  (when (not (erw-valid-tenant-domain? tenant-domain))
    (error "invalid tenant-domain for causal firewall" tenant-domain))
  (make-CausalFirewallState tenant-domain #f 0 0))

;; Deterministic Anti-Trap Causal Firewall state transition (mirrors kont_erw_firewall_step).
(def (step-causal-firewall! fw action verified-recovery? dred-clean?)
  (when (not (CausalFirewallState? fw))
    (error "expected CausalFirewallState" fw))
  (let ((ten (CausalFirewallState-tenant-domain fw)))
    (when (not (erw-valid-tenant-domain? ten))
      (error "invalid tenant-domain in firewall state" ten))
    (cond
     ((eq? action 'trip)
      (set! (CausalFirewallState-quarantined? fw) #t)
      (set! (CausalFirewallState-trip-count fw) (+ (CausalFirewallState-trip-count fw) 1))
      `((quarantined? . #t)
        (trip-count . ,(CausalFirewallState-trip-count fw))
        (reset-count . ,(CausalFirewallState-reset-count fw))
        (transition-ok? . #t)))
     ((eq? action 'reset)
      (if (and verified-recovery? dred-clean?)
        (begin
          (set! (CausalFirewallState-quarantined? fw) #f)
          (set! (CausalFirewallState-reset-count fw) (+ (CausalFirewallState-reset-count fw) 1))
          `((quarantined? . #f)
            (trip-count . ,(CausalFirewallState-trip-count fw))
            (reset-count . ,(CausalFirewallState-reset-count fw))
            (transition-ok? . #t)))
        (begin
          (set! (CausalFirewallState-quarantined? fw) #t)
          `((quarantined? . #t)
            (trip-count . ,(CausalFirewallState-trip-count fw))
            (reset-count . ,(CausalFirewallState-reset-count fw))
            (transition-ok? . #f)))))
     ((eq? action 'keep)
      `((quarantined? . ,(CausalFirewallState-quarantined? fw))
        (trip-count . ,(CausalFirewallState-trip-count fw))
        (reset-count . ,(CausalFirewallState-reset-count fw))
        (transition-ok? . #t)))
     (else
      (error "invalid causal firewall action" action)))))

(def (%residency-action-sym code)
  (cond
   ((= code +erw-res-migrate-cold+)  'migrate-cold)
   ((= code +erw-res-steady-tiered+) 'steady-tiered)
   ((= code +erw-res-restore-full+)  'restore-full)
   ((= code +erw-res-suspend-host+)  'suspend-host)
   (else                             'steady-full)))

(def (%tdp-qos-sym code)
  (cond
   ((= code +erw-tdp-qos-efficiency-bg+) 'efficiency-bg)
   ((= code +erw-tdp-qos-utility-paced+) 'utility-paced)
   (else                                 'interactive-p)))

;; Autonomous Live-UMA Tiered VPT Residency Selector (exact 1:1 mirror of C11 contract).
(def (plan-residency-action audit-exact? firewall-quarantined?
                            os-pressure-level live-avail-mib
                            min-avail-floor-mib tier-trigger-avail-mib
                            cold-tier-active? auto-tier-requested?
                            n-experts n-hot-pinned min-hot-floor bank-count)
  (let ((eff-floor (max +erw-min-avail-floor-mib+ min-avail-floor-mib)))
    (cond
     ((or audit-exact? firewall-quarantined?)
      (if cold-tier-active? 'restore-full 'steady-full))
     ((or (>= os-pressure-level 2) (< live-avail-mib eff-floor))
      'suspend-host)
     (cold-tier-active?
      'steady-tiered)
     ((and (or (>= os-pressure-level 1)
               (< live-avail-mib tier-trigger-avail-mib)
               auto-tier-requested?)
           (> n-experts 1)
           (>= min-hot-floor 1)
           (>= n-hot-pinned min-hot-floor)
           (< n-hot-pinned n-experts)
           (>= bank-count 2))
      'migrate-cold)
     (else 'steady-full))))

;; Verified Escape-Velocity Residual Token Compaction (exact 1:1 mirror of C11 contract).
(def (plan-escape-compaction tenant-domain total-task-tokens
                             cand-think-elide cand-jump-fwd
                             allow-plane-b? allow-plane-a?
                             verified-milestone? dred-clean? draft-window
                             audit-exact? firewall-quarantined?)
  (when (not (erw-valid-tenant-domain? tenant-domain))
    (error "invalid tenant-domain for escape compaction" tenant-domain))
  (when (or (not (integer? total-task-tokens)) (<= total-task-tokens 0))
    (error "total-task-tokens must be >= 1" total-task-tokens))
  (let* ((safe?  (and (not audit-exact?) (not firewall-quarantined?) dred-clean?))
         (can-b? (and allow-plane-b? safe? verified-milestone?))
         (can-a? (and allow-plane-a? safe?
                      (integer? draft-window)
                      (>= draft-window 1)
                      (<= draft-window +erw-max-draft-window+)))
         (raw-el (if can-b? (max 0 cand-think-elide) 0))
         (raw-jf (if can-a? (max 0 cand-jump-fwd) 0))
         (saved  (+ raw-el raw-jf))
         (resid  (if (>= saved total-task-tokens) 1 (- total-task-tokens saved)))
         (max-sv (- total-task-tokens 1))
         (eff-el (if (>= saved total-task-tokens) (min raw-el max-sv) raw-el))
         (eff-jf (if (>= saved total-task-tokens) (- max-sv eff-el) raw-jf))
         (gain   (min +erw-max-gain-bps+ (quotient (* total-task-tokens +erw-bps-scale+) resid))))
    `((plane-b-admitted? . ,can-b?)
      (plane-a-admitted? . ,can-a?)
      (think-elided-tokens . ,eff-el)
      (jump-fwd-tokens . ,eff-jf)
      (residual-tokens . ,resid)
      (escape-gain-bps . ,gain))))

;; Power-Proportional TDP QoS Tier Selector (exact 1:1 mirror of kont_hetero_select_tdp_qos_tier).
(def (select-tdp-qos-tier cpu-stage-us ema-gpu-us reserve-p-cores-for-os?)
  (cond
   ((<= ema-gpu-us 0) 'utility-paced)
   ((and reserve-p-cores-for-os? (<= cpu-stage-us ema-gpu-us)) 'efficiency-bg)
   ((<= cpu-stage-us (+ ema-gpu-us (quotient ema-gpu-us 2))) 'utility-paced)
   (else 'interactive-p)))

;; Honest Dual-Metric Effective Task-Token Throughput Scaling.
(def (compute-effective-task-tok-s raw-neural-tok-s total-task-tokens residual-tokens)
  (cond
   ((or (<= residual-tokens 0) (<= total-task-tokens 0) (<= raw-neural-tok-s 0)) 0)
   ((>= residual-tokens total-task-tokens) raw-neural-tok-s)
   (else (quotient (* raw-neural-tok-s total-task-tokens) residual-tokens))))

;; Full Closed-Loop Planner combining Residency + Escape Velocity + Firewall + TDP QoS.
(def (plan-escape-residency-wave policy tenant-domain
                                 n-experts n-hot-pinned bank-count
                                 cold-tier-active?
                                 total-task-tokens cand-think-elide cand-jump-fwd
                                 verified-milestone? dred-clean?
                                 firewall-quarantined?
                                 live-avail-mib os-pressure-level
                                 cpu-stage-us ema-gpu-us)
  (when (not (EscapeResidencyPolicy? policy))
    (error "expected EscapeResidencyPolicy" policy))
  (when (not (erw-valid-tenant-domain? tenant-domain))
    (error "invalid tenant-domain" tenant-domain))
  (let* ((req-audit? (EscapeResidencyPolicy-audit-exact? policy))
         (eff-audit? (or req-audit? firewall-quarantined?))
         (res-act    (plan-residency-action
                       req-audit? firewall-quarantined?
                       os-pressure-level live-avail-mib
                       (EscapeResidencyPolicy-min-avail-floor-mib policy)
                       (EscapeResidencyPolicy-tier-trigger-avail-mib policy)
                       cold-tier-active?
                       (EscapeResidencyPolicy-auto-tier-requested? policy)
                       n-experts n-hot-pinned
                       (EscapeResidencyPolicy-min-hot-floor policy)
                       bank-count))
         (esc        (plan-escape-compaction
                       tenant-domain total-task-tokens
                       cand-think-elide cand-jump-fwd
                       (EscapeResidencyPolicy-allow-plane-b? policy)
                       (EscapeResidencyPolicy-allow-plane-a? policy)
                       verified-milestone? dred-clean?
                       (EscapeResidencyPolicy-draft-window policy)
                       req-audit? firewall-quarantined?))
         (admit?     (not (eq? res-act 'suspend-host)))
         (qos        (select-tdp-qos-tier
                       cpu-stage-us ema-gpu-us
                       (EscapeResidencyPolicy-reserve-p-cores-for-os? policy)))
         (post-cold? (cond
                      (eff-audit? #f)
                      ((eq? res-act 'migrate-cold) #t)
                      ((eq? res-act 'restore-full) #f)
                      (else cold-tier-active?))))
    `((tenant-domain . ,tenant-domain)
      (admit-accel-wave? . ,admit?)
      (residency-action . ,res-act)
      (post-cold-tier-active? . ,post-cold?)
      (effective-audit-exact? . ,eff-audit?)
      (firewall-quarantined? . ,(if firewall-quarantined? #t #f))
      (tdp-qos-tier . ,qos)
      (plane-b-admitted? . ,(cdr (assq 'plane-b-admitted? esc)))
      (plane-a-admitted? . ,(cdr (assq 'plane-a-admitted? esc)))
      (think-elided-tokens . ,(cdr (assq 'think-elided-tokens esc)))
      (jump-fwd-tokens . ,(cdr (assq 'jump-fwd-tokens esc)))
      (residual-tokens . ,(cdr (assq 'residual-tokens esc)))
      (escape-gain-bps . ,(cdr (assq 'escape-gain-bps esc))))))

;; Live Metal 3 Closed-Loop Ring Execution (autonomous VPT migration + rollback + Escape).
(def (execute-escape-residency-ring!
      engine-handle x-f32 toks-u32 doms-u32 pols-u64 spine-u32 surp-f32
      n-waves n-banks n-reqs seq-len layer-start layer-count
      tenant-domain policy
      y-out-f32
      total-task-tokens:     (tot-toks 256)
      cand-think-elide:      (cand-el 144)
      cand-jump-fwd:         (cand-jf 64)
      verified-milestone?:   (ver-ms? #t)
      dred-clean?:           (dred? #t)
      firewall-quarantined?: (fw-q? #f)
      n-hot-experts:         (n-hot 8)
      l-ctx-tokens:          (l-ctx 65536)
      wave-surprisal-bps:    (surp-bps 1500)
      shallow-layers:        (shallow 2)
      mid-end-layer:         (mid-end 10)
      min-survival-bps:      (min-surv 2500)
      sink-tokens:           (sink 4)
      tail-tokens:           (tail 16)
      waves-fused:           (wf 4)
      group-cap:             (gcap 256)
      bypass-tau-bps:        (btau 3000)
      tau-fold-bps:          (ftau 1500)
      flags:                 (flags 503)
      min-pyramid-b-uniq:    (min-pb 32)
      conv-skip-tau-bps:     (ctau 200)
      conv-max-skip-streak:  (cstrk 2)
      graded-k-ceil-bps:     (gceil 8500)
      graded-k-floor:        (gfloor 2)
      dn-block-energy-mass:  (dmass 8500)
      dn-min-active-blocks:  (dminb 1)
      override-uma?:         (ovr-uma? #f)
      override-avail-mib:    (ovr-avail 12000)
      override-pressure:     (ovr-press 0)
      base-epoch:            (epoch 1))
  (when (not (erw-valid-tenant-domain? tenant-domain))
    (error "invalid tenant-domain" tenant-domain))
  (when (not (EscapeResidencyPolicy? policy))
    (error "expected EscapeResidencyPolicy" policy))
  (let* ((eff-flags (if (EscapeResidencyPolicy-audit-exact? policy)
                      (bitwise-ior flags 8)
                      flags))
         (cfg (u32vector
                n-waves n-banks n-reqs seq-len layer-start layer-count
                shallow mid-end min-surv sink tail wf gcap btau ftau eff-flags
                tenant-domain n-hot min-pb ctau cstrk l-ctx gceil gfloor dmass dminb
                (if (EscapeResidencyPolicy-enable-active-shared? policy) 1 0)
                (if (EscapeResidencyPolicy-enable-spine-pure? policy) 1 0)
                (EscapeResidencyPolicy-req-k-min policy)
                surp-bps
                (EscapeResidencyPolicy-zero-penalty-ctx-tokens policy)
                (EscapeResidencyPolicy-hard-ceiling-ctx-tokens policy)
                (EscapeResidencyPolicy-min-router-mass-bps policy)
                (EscapeResidencyPolicy-min-dn-energy-mass-bps policy)))
         (erw (u32vector
                tot-toks cand-el cand-jf
                (if (EscapeResidencyPolicy-allow-plane-b? policy) 1 0)
                (if (EscapeResidencyPolicy-allow-plane-a? policy) 1 0)
                (if ver-ms? 1 0)
                (if dred? 1 0)
                (EscapeResidencyPolicy-draft-window policy)
                (if fw-q? 1 0)
                (if (EscapeResidencyPolicy-auto-tier-requested? policy) 1 0)
                (EscapeResidencyPolicy-tier-trigger-avail-mib policy)
                (EscapeResidencyPolicy-min-hot-floor policy)
                (if ovr-uma? 1 0)
                ovr-avail
                ovr-press
                (if (EscapeResidencyPolicy-reserve-p-cores-for-os? policy) 1 0)))
         (f8  (make-f64vector 8 0.0))
         (u20 (make-u32vector 20 0))
         (rc  (erw-execute-closed-loop!
                engine-handle x-f32 toks-u32 doms-u32 pols-u64 spine-u32 surp-f32
                cfg erw epoch y-out-f32 f8 u20)))
    `((rc . ,rc)
      (ok? . ,(= rc 0))
      (gpu-ms . ,(f64vector-ref f8 0))
      (wall-ms . ,(f64vector-ref f8 1))
      (raw-neural-tok-s . ,(f64vector-ref f8 2))
      (saved-act-mib . ,(f64vector-ref f8 3))
      (effective-task-tok-s . ,(f64vector-ref f8 4))
      (migration-gpu-ms . ,(f64vector-ref f8 5))
      (ram-savings-pct . ,(f64vector-ref f8 6))
      (escape-multiplier-x . ,(f64vector-ref f8 7))
      (b-logical . ,(u32vector-ref u20 0))
      (b-unique . ,(u32vector-ref u20 1))
      (b-final . ,(u32vector-ref u20 2))
      (prot-bypass . ,(u32vector-ref u20 3))
      (unprot-bypass . ,(u32vector-ref u20 4))
      (nan-count . ,(u32vector-ref u20 5))
      (pyramid-active? . ,(not (= (u32vector-ref u20 6) 0)))
      (use-active-shared? . ,(not (= (u32vector-ref u20 11) 0)))
      (use-spine-pure? . ,(not (= (u32vector-ref u20 12) 0)))
      (eff-router-mass-bps . ,(u32vector-ref u20 13))
      (eff-k-min . ,(u32vector-ref u20 14))
      (residency-action . ,(%residency-action-sym (u32vector-ref u20 15)))
      (effective-audit-exact? . ,(not (= (u32vector-ref u20 16) 0)))
      (think-elided-tokens . ,(u32vector-ref u20 17))
      (jump-fwd-tokens . ,(u32vector-ref u20 18))
      (residual-tokens . ,(u32vector-ref u20 19))
      (q2-active-after? . ,(not (= (erw-engine-q2-active engine-handle) 0))))))

;; Full End-to-End Closed-Loop Silicon Wave: Metal 3 Autonomous Residency Ring +
;; ARM64 I8MM Q6_K Sparse LM-Head + Surgical CEGAR!
(def (execute-escape-residency-full-wave!
      engine-handle head-handle x-f32 toks-u32 doms-u32 pols-u64 spine-u32 surp-f32
      cand-ids-u32 n-waves n-banks n-reqs seq-len layer-start layer-count
      tenant-domain policy
      y-out-f32
      total-task-tokens:     (tot-toks 256)
      cand-think-elide:      (cand-el 144)
      cand-jump-fwd:         (cand-jf 64)
      verified-milestone?:   (ver-ms? #t)
      dred-clean?:           (dred? #t)
      firewall-quarantined?: (fw-q? #f)
      n-hot-experts:         (n-hot 8)
      l-ctx-tokens:          (l-ctx 65536)
      wave-surprisal-bps:    (surp-bps 1500)
      flags:                 (flags 503)
      k-top:                 (k-top 2)
      margin-tau-milli:      (marg-tau 250)
      softcap:               (softcap 0.0)
      base-epoch:            (epoch 1))
  (let ((ring (execute-escape-residency-ring!
                engine-handle x-f32 toks-u32 doms-u32 pols-u64 spine-u32 surp-f32
                n-waves n-banks n-reqs seq-len layer-start layer-count
                tenant-domain policy y-out-f32
                total-task-tokens: tot-toks
                cand-think-elide: cand-el
                cand-jump-fwd: cand-jf
                verified-milestone?: ver-ms?
                dred-clean?: dred?
                firewall-quarantined?: fw-q?
                n-hot-experts: n-hot
                l-ctx-tokens: l-ctx
                wave-surprisal-bps: surp-bps
                flags: flags
                base-epoch: epoch)))
    (if (not (cdr (assq 'ok? ring)))
      ring
      (let* ((cc    (u32vector-length cand-ids-u32))
             (aud?  (cdr (assq 'effective-audit-exact? ring)))
             (t1-id (make-u32vector n-reqs 0))
             (t1-s  (make-f32vector n-reqs 0.0))
             (t2-s  (make-f32vector n-reqs 0.0))
             (dmask (make-u32vector 8 0))
             (f3    (make-f64vector 3 0.0))
             (u4    (make-u32vector 4 0))
             (hcfg  (u32vector n-reqs seq-len tenant-domain cc k-top marg-tau (if aud? 1 0)))
             (hrc   (e2e-proj-sparse!
                      head-handle y-out-f32 doms-u32 cand-ids-u32
                      hcfg softcap t1-id t1-s t2-s dmask f3 u4))
             (w-ms  (cdr (assq 'wall-ms ring)))
             (h-ms  (f64vector-ref f3 0))
             (tot-m (+ w-ms h-ms))
             (bl    (cdr (assq 'b-logical ring)))
             (raw-e2e (if (> tot-m 1e-6) (/ (* bl n-waves 1000.0) tot-m) 0.0))
             (emult (cdr (assq 'escape-multiplier-x ring)))
             (eff-e2e (* raw-e2e emult)))
        (append ring
                `((head-rc . ,hrc)
                  (head-ok? . ,(= hrc 0))
                  (lmhead-ms . ,h-ms)
                  (full-wall-ms . ,tot-m)
                  (full-raw-e2e-tok-s . ,raw-e2e)
                  (full-effective-task-tok-s . ,eff-e2e)
                  (head-bw-cut-x . ,(f64vector-ref f3 1))
                  (head-dirty-count . ,(u32vector-ref u4 0))
                  (head-clean-count . ,(u32vector-ref u4 1))
                  (head-nan-count . ,(u32vector-ref u4 2))
                  (head-isa-mode . ,(u32vector-ref u4 3))
                  (top1-ids-u32 . ,t1-id)))))))
