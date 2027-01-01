;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure POO Policy Prototypes & Planners for Plane-2 OOPP Prefill
;;; (`runtime/oopp-prefill/policies.ss`, extracted from `objects.ss` per Vyzo `26.02`).
;;;
;;; Owns superwave hetero ping-pong, epistemic shared-only bypass, online ExFold
;;; centroid & SLC affinity policies, zero-penalty context governor, and
;;; layer-stationary megawave / serpentine SLC scheduling.

(import :clan/poo/object)

(declare (block) (standard-bindings) (extended-bindings))

(export OoppSuperwaveHeteroPolicy.
        plan-oopp-hetero-pingpong
        OoppEpistemicBypassPolicy.
        select-epistemic-bypass-k
        compute-adaptive-survival-bps
        OnlineExFoldCentroidPolicy.
        SlcHotExpertAffinityPolicy.
        ZeroPenaltyContextGovernor.
        plan-zero-penalty-context-regime
        MegaWaveAmortizationPolicy.
        SerpentineSlcSchedulePolicy.
        plan-megawave-slc-dispatch)

;;; Parameterized Super-Wave & Heterogeneous CPU-P-Core || GPU-MoE Ping-Pong Policy
;;; (`REQ-EMMU-58..59`, `ADR-0097`, `ADR-0104`, `ADR-0106`).
;;; All tile dimensions & wave limits are first-class POO profile slots extensible
;;; via `.cc` for desktop, server, or edge profiles (zero hardcoded numeric names).
(.def OoppSuperwaveHeteroPolicy.
  max-superwave-batch: 1024
  max-superwave-pairs: 8192
  router-tile-m: 128
  router-tile-n: 32
  router-tile-k: 32
  group-cap: 128
  min-pingpong-slots: 2
  max-pingpong-slots: 8
  .slots-disjoint?:
    (lambda (cpu-slot gpu-slot n-slots)
      (and (>= n-slots min-pingpong-slots) (<= n-slots max-pingpong-slots)
           (>= cpu-slot 0) (< cpu-slot n-slots)
           (>= gpu-slot 0) (< gpu-slot n-slots)
           (not (= cpu-slot gpu-slot))))
  .epoch-window-safe?:
    (lambda (wave-epoch committed-epoch n-slots)
      (and (>= n-slots min-pingpong-slots) (<= n-slots max-pingpong-slots)
           (>= wave-epoch committed-epoch)
           (< (- wave-epoch committed-epoch) n-slots))))

(def (plan-oopp-hetero-pingpong (bt : :fixnum)
                                (tk : :fixnum)
                                (ns : :fixnum := 2)
                                (we : :fixnum := 0)
                                (policy OoppSuperwaveHeteroPolicy.))
  (let ((max-b (.@ policy max-superwave-batch))
        (max-p (.@ policy max-superwave-pairs))
        (min-s (.@ policy min-pingpong-slots))
        (max-s (.@ policy max-pingpong-slots))
        (rtm   (.@ policy router-tile-m))
        (rtk   (.@ policy router-tile-k))
        (gcap  (.@ policy group-cap)))
    (unless (and (fx> bt 0) (fx<= bt max-b)
                 (fx> tk 0) (fx<= (fx* bt tk) max-p)
                 (fx>= ns min-s) (fx<= ns max-s)
                 (fx>= we 0))
      (error "Invalid OoppSuperwaveHeteroPolicy bounds" bt tk ns we max-b max-p))
    (let ((gs (modulo we ns))
          (cs (modulo (+ we 1) ns)))
      (unless (.call policy .slots-disjoint? cs gs ns)
        (error "Heterogeneous ping-pong slot collision" cs gs ns))
      (.o batch-tokens: bt
          top-k: tk
          n-slots: ns
          wave-epoch: we
          gpu-slot: gs
          cpu-slot: cs
          router-tile-m: rtm
          router-tile-k: rtk
          group-cap: gcap))))

;;; Epistemic Shared-Only Bypass (`K_eff = 0`, `OOPP-4`) & Entropy-Adaptive
;;; Survival Controller (`OOPP-2`, `REQ-EMMU-62..63`):
;;;   - Protected Spine / Sink / Local-Tail tokens are strictly immune (`k >= k-min-protected >= 1`).
;;;   - Audit-0ULP (`bypass-tau-bps = 0`) globally disables bypass.
;;;   - Division-free 8-octant monotone adaptive survival (`>= 1500 bps` hard floor).
(.def OoppEpistemicBypassPolicy.
  bypass-tau-bps: 2000
  k-min-protected: 2
  k-min-normal: 2
  k-max: 8
  min-survival-bps: 2500
  max-survival-bps: 10000
  hard-floor-bps: 1500
  .surprisal-octant:
    (lambda (surp-bps)
      (if (fx<= surp-bps 0) 0 (fxmin 8 (fxquotient surp-bps 1250))))
  .select-k:
    (lambda (policy is-protected? surprisal-bps)
      (let* ((km (.@ policy k-max))
             (bt (.@ policy bypass-tau-bps))
             (ep (fxmin (fxmax 1 (.@ policy k-min-protected)) km))
             (en (fxmin (fxmax 1 (.@ policy k-min-normal)) km)))
        (cond
         ((fx<= km 0) 0)
         (is-protected? ep)
         ((and (fx> bt 0) (fx<= bt 10000) (fx>= surprisal-bps 0) (fx< surprisal-bps bt)) 0)
         (else en))))
  .adaptive-survival-bps:
    (lambda (policy wave-surprisal-bps)
      (let* ((hf (.@ policy hard-floor-bps))
             (lo (min (max (.@ policy min-survival-bps) hf) 10000))
             (hi (max lo (min (.@ policy max-survival-bps) 10000)))
             (oct (.call OoppEpistemicBypassPolicy. .surprisal-octant wave-surprisal-bps)))
        (+ lo (arithmetic-shift (* (- hi lo) oct) -3)))))

(def (select-epistemic-bypass-k (is-protected? : :boolean)
                                (surprisal-bps : :fixnum)
                                (policy OoppEpistemicBypassPolicy.))
  => :fixnum
  (.call OoppEpistemicBypassPolicy. .select-k policy is-protected? surprisal-bps))

(def (compute-adaptive-survival-bps (wave-surprisal-bps : :fixnum)
                                    (policy OoppEpistemicBypassPolicy.))
  => :fixnum
  (.call OoppEpistemicBypassPolicy. .adaptive-survival-bps policy wave-surprisal-bps))

;;; Online Adaptive GPU ExFold Router-Centroid Self-Learning (`REQ-EMMU-64`),
;;; Cross-Wave Hot-Expert SLC Affinity Pinning & Zero-Penalty Context Ceiling
;;; Governor (`REQ-EMMU-65`):
;;;   - Parameterized POO policies with zero hardcoded numeric namespaces.
;;;   - Steplessly governs `(L_ctx, wave-surprisal-bps, live-avail-mib, pressure-level)`
;;;     across `E-Core (~1.2 W) / Utility (~3 W) / P-Core` and `OOPP-2 25%..100%`.
(.def OnlineExFoldCentroidPolicy.
  min-cos-bps: 8500
  max-fanin: 4
  .loss-bps:
    (lambda (cos-sim-bps)
      (if (>= cos-sim-bps 10000) 0 (- 10000 (max 0 cos-sim-bps))))
  .admit-fold?:
    (lambda (policy src dst n-experts cos-sim-bps dst-slc-hot? fanin-used)
      (let ((mc (.@ policy min-cos-bps))
            (mf (.@ policy max-fanin)))
        (and (> n-experts 0) (<= n-experts 512)
             (>= src 0) (< src n-experts)
             (>= dst 0) (< dst n-experts)
             (not (= src dst))
             dst-slc-hot?
             (> mc 0) (<= mc 10000)
             (>= cos-sim-bps mc) (<= cos-sim-bps 10000)
             (> mf 0) (<= mf 8) (>= fanin-used 0) (< fanin-used mf)))))

(.def SlcHotExpertAffinityPolicy.
  slc-total-mib: 24
  slc-budget-mib: 18
  expert-kib: 1536
  require-headroom?: #t
  .max-pinned-experts:
    (lambda (policy)
      (let* ((tot-kib (* (.@ policy slc-total-mib) 1024))
             (bud-kib (* (.@ policy slc-budget-mib) 1024))
             (ek (.@ policy expert-kib)))
        (if (and (> ek 0) (> bud-kib 0) (<= bud-kib tot-kib)
                 (or (not (.@ policy require-headroom?)) (< bud-kib tot-kib)))
          (min 512 (quotient bud-kib ek))
          0)))
  .budget-ok?:
    (lambda (policy n-pinned)
      (let* ((tot-kib (* (.@ policy slc-total-mib) 1024))
             (bud-kib (* (.@ policy slc-budget-mib) 1024))
             (ek (.@ policy expert-kib)))
        (and (> n-pinned 0) (<= n-pinned 512) (> ek 0)
             (> bud-kib 0) (<= bud-kib tot-kib)
             (or (not (.@ policy require-headroom?)) (< bud-kib tot-kib))
             (<= (* n-pinned ek) bud-kib)))))

(.def ZeroPenaltyContextGovernor.
  gdn-ecore-base-us: 94880
  gdn-pcore-base-us: 35080
  attn-ecore-slope-us-per-k: 420
  attn-pcore-slope-us-per-k: 124
  kv-kib-per-k-tokens-full: 10240
  live-avail-kv-share-pct: 20
  slc-policy: SlcHotExpertAffinityPolicy.
  bypass-policy: OoppEpistemicBypassPolicy.
  .plan-regime:
    (lambda (gov ck wsb lam plvl gfu)
      (let* ((bp (.@ gov bypass-policy))
             (sp (.@ gov slc-policy))
             (raw-surv (.call OoppEpistemicBypassPolicy. .adaptive-survival-bps bp wsb))
             ;; Clamp survival down cleanly toward 25% hard floor under memory pressure or low live-avail
             (mem-cap-surv
               (cond
                ((eq? plvl 'critical) 2500)
                ((or (eq? plvl 'warn) (< lam 8192)) (min raw-surv 3750))
                (else raw-surv)))
             (eff-surv (max 2500 mem-cap-surv))
             ;; Scale attention slope linearly with survival ratio vs 25% baseline
             (surv-mult-q2 (max 1 (quotient eff-surv 2500)))
             (ecore-us (+ (.@ gov gdn-ecore-base-us)
                          (* (.@ gov attn-ecore-slope-us-per-k) ck surv-mult-q2)))
             (pcore-us (+ (.@ gov gdn-pcore-base-us)
                          (* (.@ gov attn-pcore-slope-us-per-k) ck surv-mult-q2)))
             (qos-tier
               (cond
                ((and (<= ecore-us gfu) (not (eq? plvl 'critical))) 'efficiency-background)
                ((<= pcore-us gfu) 'utility-paced)
                (else 'interactive-performance)))
             (eff-stage0-us (if (eq? qos-tier 'efficiency-background) ecore-us pcore-us))
             (hidden? (<= eff-stage0-us gfu))
             (spc (.call SlcHotExpertAffinityPolicy. .max-pinned-experts sp)))
        (.o ctx-k-tokens: ck
            survival-bps: eff-surv
            cpu-qos-tier: qos-tier
            estimated-stage0-us: eff-stage0-us
            gpu-ffn-us: gfu
            stage0-hidden?: hidden?
            slc-pin-cap: spc))))

(def (plan-zero-penalty-context-regime (ctx-k-tokens : :fixnum)
                                       (wave-surprisal-bps : :fixnum)
                                       (live-avail-mib : :fixnum)
                                       (pressure-level : :symbol)
                                       (gpu-ffn-us : :fixnum)
                                       (gov ZeroPenaltyContextGovernor.))
  (unless (and (fx> ctx-k-tokens 0) (fx<= ctx-k-tokens 2048)
               (fx>= wave-surprisal-bps 0) (fx>= live-avail-mib 0) (fx> gpu-ffn-us 0))
    (error "plan-zero-penalty-context-regime: invalid bounds"
           ctx-k-tokens wave-surprisal-bps live-avail-mib gpu-ffn-us))
  (.call ZeroPenaltyContextGovernor. .plan-regime gov
         ctx-k-tokens wave-surprisal-bps live-avail-mib pressure-level gpu-ffn-us))

;;; Layer-Stationary Weight-Amortized Mega-Wave Execution (`REQ-EMMU-66`),
;;; Adaptive Multi-Tile Weight-Pinned Bucket Promotion & Serpentine Cross-Wave
;;; SLC Hot-Boundary Scheduling (`REQ-EMMU-67`):
;;;   - Strictly semantic parameterized POO prototypes (zero numeric suffixes).
;;;   - Dynamically fuses `1..4` token waves into one layer-stationary weight
;;;     sweep whenever live OS headroom & pressure permit, falling back cleanly
;;;     to `waves-fused = 1` under memory pressure (`warn`/`critical`).
(.def MegaWaveAmortizationPolicy.
  base-wave-tokens: 1024
  max-waves-fused: 4
  standard-group-cap: 128
  multitile-group-cap: 256
  max-groups-cap: 512
  max-workspace-mib: 256
  min-live-headroom-mib: 4096
  .estimate-workspace-mib:
    (lambda (pol bt tk hd fd)
      (let* ((pairs (* bt tk))
             (tok-kib (+ 1 (* bt (+ (quotient hd 64) (quotient (+ fd 511) 512)))))
             (pair-kib (+ 1 (* pairs (quotient (+ hd fd 511) 512)))))
        (quotient (+ tok-kib pair-kib 1023) 1024)))
  .group-bound:
    (lambda (ne pairs cap)
      (+ ne (quotient pairs cap)))
  .choose-waves-fused:
    (lambda (pol prompt-toks tk ne hd fd lam plvl)
      (let* ((base (.@ pol base-wave-tokens))
             (maxw (.@ pol max-waves-fused))
             (mws  (.@ pol max-workspace-mib))
             (mhd  (.@ pol min-live-headroom-mib))
             (mgc  (.@ pol max-groups-cap))
             (mtc  (.@ pol multitile-group-cap))
             (want (min maxw (max 1 (quotient (+ prompt-toks (- base 1)) base)))))
        (if (or (eq? plvl 'warn) (eq? plvl 'critical) (< lam mhd))
          1
          (let lp ((w want))
            (if (<= w 1)
              1
              (let* ((bt (* w base))
                     (ws (.call MegaWaveAmortizationPolicy. .estimate-workspace-mib pol bt tk hd fd))
                     (gb (.call MegaWaveAmortizationPolicy. .group-bound ne (* bt tk) mtc)))
                (if (and (<= ws mws) (<= ws (- lam mhd)) (<= gb mgc))
                  w
                  (lp (quotient w 2))))))))))

(.def SerpentineSlcSchedulePolicy.
  enable-serpentine?: #t
  promote-multitile?: #t
  enable-register-shuffle?: #t
  .phase-for-expert:
    (lambda (is-slc-hot? wave-parity)
      (let ((hb (if is-slc-hot? 1 0))
            (pb (modulo wave-parity 2)))
        (if (= hb pb) 0 1)))
  .adaptive-bucket:
    (lambda (group-toks max-group-cap)
      (cond
       ((<= group-toks 4)   0)
       ((<= group-toks 8)   1)
       ((<= group-toks 16)  2)
       ((<= group-toks 32)  3)
       ((<= group-toks 64)  4)
       ((or (<= group-toks 128) (< max-group-cap 256)) 5)
       (else 6))))

(def (plan-megawave-slc-dispatch (prompt-tokens : :fixnum)
                                 (top-k : :fixnum)
                                 (n-experts : :fixnum)
                                 (hidden-dim : :fixnum)
                                 (ffn-dim : :fixnum)
                                 (live-avail-mib : :fixnum)
                                 (pressure-level : :symbol)
                                 (wave-parity : :fixnum)
                                 (mw-pol MegaWaveAmortizationPolicy.)
                                 (slc-pol SerpentineSlcSchedulePolicy.))
  (unless (and (fx> prompt-tokens 0) (fx> top-k 0) (fx<= top-k 16)
               (fx> n-experts 0) (fx<= n-experts 512)
               (fx> hidden-dim 0) (fx> ffn-dim 0) (fx>= live-avail-mib 0))
    (error "plan-megawave-slc-dispatch: invalid dimensions"
           prompt-tokens top-k n-experts hidden-dim ffn-dim live-avail-mib))
  (let* ((wf (.call MegaWaveAmortizationPolicy. .choose-waves-fused
                    mw-pol prompt-tokens top-k n-experts hidden-dim ffn-dim live-avail-mib pressure-level))
         (bt (* wf (.@ mw-pol base-wave-tokens)))
         (promo? (and (.@ slc-pol promote-multitile?) (>= bt 2048)))
         (gcap (if promo? (.@ mw-pol multitile-group-cap) (.@ mw-pol standard-group-cap)))
         (nbkt (if promo? 7 6))
         (wsm  (.call MegaWaveAmortizationPolicy. .estimate-workspace-mib mw-pol bt top-k hidden-dim ffn-dim))
         (hph  (.call SerpentineSlcSchedulePolicy. .phase-for-expert #t wave-parity))
         (cph  (.call SerpentineSlcSchedulePolicy. .phase-for-expert #f wave-parity)))
    (.o waves-fused: wf
        mega-batch-tokens: bt
        group-cap: gcap
        adaptive-buckets: nbkt
        workspace-mib: wsm
        weight-reuse-gain-bps: (* wf 10000)
        serpentine-enabled?: (.@ slc-pol enable-serpentine?)
        hot-expert-phase: hph
        cold-expert-phase: cph
        multitile-promoted?: promo?
        register-shuffle?: (.@ slc-pol enable-register-shuffle?))))
