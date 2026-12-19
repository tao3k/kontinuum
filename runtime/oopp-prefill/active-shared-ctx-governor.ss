;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Parameterized POO Policy for:
;;;   - REQ-EMMU-80: Convergence-Compacted Active-Token Shared Expert,
;;;                  Spine-Pure Disjoint Group Partitioning, and
;;;                  Spine-Immune Joint Convergence-Mass Routing
;;;   - REQ-EMMU-81: Zero-Penalty Context Ceiling Governor
;;;                  (Continuous Regime & Retention Control across
;;;                   L_ctx, wave_surprisal_bps, live_avail_mib, and OS pressure)
;;;
;;; Strictly platform-agnostic & open-cardinality semantic naming:
;;;   - Completely decoupled from low-level native bindings and serving layers.
;;;   - Extensible POO prototype slots without closed-cardinality labels.

(import :clan/poo/object)

(export ActiveSharedSpinePurePolicy.
        ZeroPenaltyCtxCeilingGovernor.
        plan-active-shared-spine-pure
        evaluate-zero-penalty-ctx-governor)

(.def ActiveSharedSpinePurePolicy.
  bps-scale: 10000
  min-router-mass-bps: 5000
  min-warmup-layers: 1
  max-group-cap: 256
  active-tile-tokens: 64
  .cfg-valid?:
    (lambda (pol batch-tokens top-k router-mass-bps group-cap
                 enable-active-sh? enable-spine-pure? audit-exact?)
      (and (>= batch-tokens 1)
           (>= top-k 1)
           (>= router-mass-bps (.@ pol min-router-mass-bps))
           (<= router-mass-bps (.@ pol bps-scale))
           (>= group-cap 1)
           (<= group-cap (.@ pol max-group-cap))
           (or (not audit-exact?)
               (and (not enable-active-sh?)
                    (= router-mass-bps (.@ pol bps-scale))))
           (boolean? enable-spine-pure?)))
  .effective-router-mass-bps:
    (lambda (pol configured-mass-bps layer-idx is-spine? audit-exact?)
      (if (or audit-exact? is-spine? (< layer-idx (.@ pol min-warmup-layers)))
        (.@ pol bps-scale)
        (if (or (< configured-mass-bps (.@ pol min-router-mass-bps))
                (>= configured-mass-bps (.@ pol bps-scale)))
          (.@ pol bps-scale)
          configured-mass-bps)))
  .partition-expert:
    (lambda (pol total-tokens spine-tokens group-cap)
      (if (or (<= total-tokens 0) (<= group-cap 0))
        (.o spine-groups: 0 non-spine-groups: 0
            spine-tokens: 0 non-spine-tokens: 0
            tainted-non-spine-groups: 0)
        (let* ((sp (min spine-tokens total-tokens))
               (ns (- total-tokens sp))
               (sg (if (= sp 0) 0 (quotient (+ sp (- group-cap 1)) group-cap)))
               (ng (if (= ns 0) 0 (quotient (+ ns (- group-cap 1)) group-cap))))
          (.o spine-groups: sg
              non-spine-groups: ng
              spine-tokens: sp
              non-spine-tokens: ns
              tainted-non-spine-groups: 0)))))

(.def ZeroPenaltyCtxCeilingGovernor.
  bps-scale: 10000
  min-retention-floor-bps: 2500
  min-avail-floor-mib: 2048
  max-span-tokens: 262144
  zero-penalty-ctx-tokens: 32768
  hard-ceiling-ctx-tokens: 131072
  eff-host-ctx-limit: 8192
  min-retention-bps: 2500
  surprisal-full-bps: 8000
  min-live-avail-mib: 4096
  min-router-mass-bps: 7500
  min-dn-energy-mass-bps: 7500
  .cfg-valid?:
    (lambda (gov)
      (let ((zp (.@ gov zero-penalty-ctx-tokens))
            (hc (.@ gov hard-ceiling-ctx-tokens))
            (mr (.@ gov min-retention-bps))
            (sf (.@ gov surprisal-full-bps))
            (ma (.@ gov min-live-avail-mib))
            (ec (.@ gov eff-host-ctx-limit))
            (rm (.@ gov min-router-mass-bps))
            (dm (.@ gov min-dn-energy-mass-bps)))
        (and (> zp 0)
             (> hc zp)
             (<= (- hc zp) (.@ gov max-span-tokens))
             (>= mr (.@ gov min-retention-floor-bps))
             (<= mr (.@ gov bps-scale))
             (> sf 0)
             (<= sf (.@ gov bps-scale))
             (>= ma (.@ gov min-avail-floor-mib))
             (<= ec zp)
             (>= rm 5000) (<= rm (.@ gov bps-scale))
             (>= dm 5000) (<= dm (.@ gov bps-scale)))))
  .evaluate:
    (lambda (gov ctx-tokens wave-surprisal-bps live-avail-mib os-pressure-level audit-exact?)
      (unless (and (.call ZeroPenaltyCtxCeilingGovernor. .cfg-valid? gov)
                   (>= ctx-tokens 0)
                   (>= wave-surprisal-bps 0)
                   (<= wave-surprisal-bps (.@ gov bps-scale))
                   (>= live-avail-mib 0)
                   (>= os-pressure-level 0))
        (error "ZeroPenaltyCtxCeilingGovernor: invalid telemetry or configuration"))
      (let* ((bps (.@ gov bps-scale))
             (zp (.@ gov zero-penalty-ctx-tokens))
             (hc (.@ gov hard-ceiling-ctx-tokens))
             (mr (.@ gov min-retention-bps))
             (sf (.@ gov surprisal-full-bps))
             (ma (.@ gov min-live-avail-mib))
             (ec (.@ gov eff-host-ctx-limit))
             (rm-min (.@ gov min-router-mass-bps))
             (dm-min (.@ gov min-dn-energy-mass-bps))
             (admit? (and (= os-pressure-level 0) (>= live-avail-mib ma)))
             (regime (cond
                       ((not admit?) 'efficiency-host)
                       ((and (<= ctx-tokens ec) (< wave-surprisal-bps sf)) 'efficiency-host)
                       ((<= ctx-tokens zp) 'performance-host)
                       (else 'pyramid-accel))))
        (if audit-exact?
          (.o exec-regime: regime
              retention-bps: bps
              active-shared-enabled?: #f
              spine-pure-enabled?: #t
              router-mass-bps: bps
              dn-energy-mass-bps: bps
              admit-accel-wave?: admit?)
          (let* ((ret-bps
                   (if (<= ctx-tokens zp)
                     bps
                     (let* ((span-ctx (- hc zp))
                            (over (min (- ctx-tokens zp) span-ctx))
                            (drop-span (- bps mr))
                            (ctx-drop (quotient (* over drop-span) span-ctx))
                            (base-ret (- bps ctx-drop))
                            (eff-surp (min wave-surprisal-bps sf))
                            (deficit (- bps base-ret))
                            (lift (quotient (* deficit eff-surp) sf)))
                       (min bps (max mr (+ base-ret lift))))))
                 (r-drop (- bps ret-bps))
                 (r-mass (max rm-min (- bps (quotient (* r-drop (- bps rm-min)) bps))))
                 (d-mass (max dm-min (- bps (quotient (* r-drop (- bps dm-min)) bps)))))
            (.o exec-regime: regime
                retention-bps: ret-bps
                active-shared-enabled?: #t
                spine-pure-enabled?: #t
                router-mass-bps: r-mass
                dn-energy-mass-bps: d-mass
                admit-accel-wave?: admit?))))))

(def (plan-active-shared-spine-pure (batch-tokens : :fixnum)
                                    (top-k : :fixnum)
                                    (router-mass-bps-in : :fixnum)
                                    (group-cap : :fixnum)
                                    (enable-active-sh-in? : :boolean)
                                    (enable-spine-pure-in? : :boolean)
                                    (audit-exact? : :boolean)
                                    (pol ActiveSharedSpinePurePolicy.))
  (let* ((eff-active-sh? (and (not audit-exact?) enable-active-sh-in?))
         (eff-mass (if audit-exact? (.@ pol bps-scale) router-mass-bps-in)))
    (unless (.call ActiveSharedSpinePurePolicy. .cfg-valid?
                   pol batch-tokens top-k eff-mass group-cap
                   eff-active-sh? enable-spine-pure-in? audit-exact?)
      (error "plan-active-shared-spine-pure: contract violation"))
    (.o active-shared-enabled?: eff-active-sh?
        spine-pure-enabled?: enable-spine-pure-in?
        effective-router-mass-bps: eff-mass
        spine-always-dense?: #t
        warmup-always-dense?: #t)))

(def (evaluate-zero-penalty-ctx-governor (ctx-tokens : :fixnum)
                                         (wave-surprisal-bps : :fixnum)
                                         (live-avail-mib : :fixnum)
                                         (os-pressure-level : :fixnum)
                                         (audit-exact? : :boolean)
                                         (gov ZeroPenaltyCtxCeilingGovernor.))
  (.call ZeroPenaltyCtxCeilingGovernor. .evaluate
         gov ctx-tokens wave-surprisal-bps live-avail-mib os-pressure-level audit-exact?))
